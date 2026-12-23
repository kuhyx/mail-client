import 'package:dart_pg/dart_pg.dart';
import 'package:enough_mail/enough_mail.dart' show ContentInfo, MimeMessage;
import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/proton/proton_api.dart';
import 'package:mail_client/proton/proton_crypto.dart';
import 'package:mail_client/proton/proton_login.dart';

/// Proton Mail through its own API, decrypted on this device.
class ProtonBackend implements MailBackend {
  /// [account] comes from [protonLogin]; renewed tokens go to the accounts.
  new(
    this.account,
    Accounts accounts, {
    ProtonApi? api,
    this.offload = inIsolate,
  }) : _api =
           api ??
           ProtonApi(
             host: account.secrets['host'] ?? protonHost,
             session: sessionOf(account),
             keeper: AccountSession(accounts, account.email),
           );

  /// The account to open.
  final Account account;

  /// Where the cryptography runs.
  final Offload offload;

  final ProtonApi _api;
  final _unlocked = <String, Future<List<PrivateKey>>>{};
  Future<(List<String>, List<Map<String, dynamic>>)>? _keyring;

  @override
  Future<List<MailSummary>> list(Folder folder, {int page = 0}) async {
    final answer = await _api.call(
      'POST',
      '/mail/v4/messages',
      headers: {'x-http-method-override': 'GET'},
      body: {
        'LabelID': folder == Folder.inbox ? '0' : '7',
        'Page': page,
        'PageSize': pageSize,
        'Sort': 'Time',
        'Desc': 1,
      },
    );
    return [
      for (final json in (answer['Messages'] as List?) ?? const [])
        _summary(json as Map<String, dynamic>),
    ];
  }

  MailSummary _summary(Map<String, dynamic> json) => MailSummary(
    account: account.email,
    id: json['ID'] as String,
    from: _person(json['Sender']),
    to: _people(json['ToList']),
    subject: json['Subject'] as String,
    date: DateTime.fromMillisecondsSinceEpoch((json['Time'] as int) * 1000),
    unread: json['Unread'] == 1,
  );

  Address _person(Object? json) => switch (json) {
    {'Address': final String email, 'Name': final String name} => Address(
      email,
      // Proton repeats the address where there is no name.
      name == email ? '' : name,
    ),
    _ => const Address('', 'Unknown sender'),
  };

  List<Address> _people(Object? json) => [
    for (final person in (json as List?) ?? const []) _person(person),
  ];

  @override
  Future<MailMessage> read(String id) async {
    final path = '/mail/v4/messages/${Uri.encodeComponent(id)}';
    final json =
        (await _api.call('GET', path))['Message'] as Map<String, dynamic>;
    final keys = await _keys(json['AddressID'] as String);
    final armored = json['Body'] as String;
    final body = await offload(_decrypting(armored, keys));
    final type = json['MIMEType'] as String;
    // PGP/MIME mail from outside arrives as one encrypted MIME tree.
    final mime = type.startsWith('multipart/')
        ? MimeMessage.parseFromText(body)
        : null;
    final externalId = json['ExternalID'] as String? ?? '';
    return MailMessage(
      summary: _summary(json),
      cc: _people(json['CCList']),
      replyTo: _people(json['ReplyTos']),
      text: mime != null
          ? mime.decodeTextPlainPart() ?? ''
          : type == 'text/plain'
          ? body
          : '',
      html: mime != null
          ? mime.decodeTextHtmlPart() ?? ''
          : type == 'text/html'
          ? body
          : '',
      attachments: [
        for (final file in (json['Attachments'] as List?) ?? const [])
          (file as Map)['Name'] as String,
        for (final info in mime?.findContentInfo() ?? const <ContentInfo>[])
          info.fileName ?? 'unnamed file',
      ],
      messageId: externalId.isEmpty ? '' : '<$externalId>',
    );
  }

  @override
  Future<void> markRead(String id) => _api.call(
    'PUT',
    '/mail/v4/messages/read',
    body: {
      'IDs': [id],
    },
  );

  @override
  Future<void> send(Draft draft) async {
    final recipients = <String, String?>{
      for (final email in draft.recipients) email: await _publicKey(email),
    };
    final (_, addresses) = await _loadKeyring();
    final own = addresses.firstWhere(
      (a) => (a['Email'] as String).toLowerCase() == account.email,
      orElse: () => addresses.first,
    );
    final key = (await _keys(own['ID'] as String)).first;
    final (stored, package) = await offload(
      _encrypting(draft.body, key, recipients),
    );

    List<Map<String, String>> convert(List<Address> list) => [
      for (final a in list) {'Name': a.name, 'Address': a.email},
    ];
    final parent = draft.replyTo?.summary.id;
    final created = await _api.call(
      'POST',
      '/mail/v4/messages',
      body: {
        'Message': {
          'Subject': draft.subject,
          'Sender': {'Name': own['DisplayName'] ?? '', 'Address': own['Email']},
          'ToList': convert(draft.to),
          'CCList': convert(draft.cc),
          'BCCList': const <Object>[],
          'Body': stored,
          'MIMEType': 'text/plain',
          'Unread': 0,
        },
        'AttachmentKeyPackets': const <Object>[],
        'Action': 0,
        'ParentID': ?parent,
      },
    );
    final id = (created['Message'] as Map)['ID'] as String;
    await _api.call(
      'POST',
      '/mail/v4/messages/${Uri.encodeComponent(id)}',
      body: {
        'Packages': [package],
      },
    );
  }

  Future<String?> _publicKey(String email) async {
    final answer = await _api.call(
      'GET',
      '/core/v4/keys?Email=${Uri.encodeQueryComponent(email)}',
    );
    final keys = answer['Keys'] as List?;
    // Type 1 is a Proton address; anything else gets ordinary mail.
    if (answer['RecipientType'] != 1 || keys == null || keys.isEmpty) {
      return null;
    }
    return (keys.first as Map)['PublicKey'] as String;
  }

  Future<List<PrivateKey>> _keys(String addressId) =>
      _remember(_unlocked, addressId, () async {
        final (userKeys, addresses) = await _loadKeyring();
        final address = addresses.firstWhere(
          (a) => a['ID'] == addressId,
          orElse: () => throw const MailException(
            'This message belongs to an address that is gone.',
          ),
        );
        final locked = [
          for (final key in address['Keys'] as List)
            (
              armored: (key as Map)['PrivateKey'] as String,
              token: key['Token'] as String?,
            ),
        ];
        final passphrase = account.secrets['passphrase']!;
        return await offload(_unlocking(userKeys, locked, passphrase));
      });

  Future<(List<String>, List<Map<String, dynamic>>)> _loadKeyring() =>
      _keyring ??= _fetchKeyring().onError<Object>((error, trace) {
        _keyring = null;
        Error.throwWithStackTrace(error, trace);
      });

  Future<(List<String>, List<Map<String, dynamic>>)> _fetchKeyring() async {
    final user = (await _api.call('GET', '/core/v4/users'))['User'] as Map;
    final addresses =
        (await _api.call('GET', '/core/v4/addresses'))['Addresses'] as List;
    return (
      [
        for (final key in user['Keys'] as List)
          (key as Map)['PrivateKey'] as String,
      ],
      addresses.cast<Map<String, dynamic>>(),
    );
  }
}

// Made here rather than inline: see [Offload].
String Function() _decrypting(String armored, List<PrivateKey> keys) =>
    () => decryptText(armored, keys);

(String, Map<String, dynamic>) Function() _encrypting(
  String text,
  PrivateKey key,
  Map<String, String?> recipients,
) =>
    () => (encryptText(text, key), buildPackage(text, key, recipients));

List<PrivateKey> Function() _unlocking(
  List<String> userKeys,
  List<LockedKey> addressKeys,
  String passphrase,
) =>
    () => unlockKeys(
      userKeys: userKeys,
      addressKeys: addressKeys,
      passphrase: passphrase,
    );

// Keeps the result of [make], but not its failures.
Future<T> _remember<T>(
  Map<String, Future<T>> cache,
  String key,
  Future<T> Function() make,
) => cache[key] ??= make().onError<Object>((error, trace) {
  cache.remove(key)?.ignore();
  Error.throwWithStackTrace(error, trace);
});

/// The tokens inside the secrets of [account].
ProtonSession sessionOf(Account account) => ProtonSession(
  uid: account.secrets['uid']!,
  access: account.secrets['access']!,
  refresh: account.secrets['refresh']!,
);

/// Keeps the tokens of one account in the stored accounts.
class AccountSession implements SessionKeeper {
  /// Works on the account called [email].
  new(this._accounts, this.email);

  final Accounts _accounts;

  /// The account's address.
  final String email;

  @override
  Future<ProtonSession> read() async => sessionOf(await _accounts.find(email));

  @override
  Future<void> write(ProtonSession session) async {
    final account = await _accounts.find(email);
    await _accounts.save(
      account.withSecrets({...account.secrets, ...sessionSecrets(session)}),
    );
  }
}
