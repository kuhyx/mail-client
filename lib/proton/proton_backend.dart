import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_pg/dart_pg.dart';
import 'package:enough_mail/enough_mail.dart' show MediaType, MimeMessage;
import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/imap/attachments.dart';
import 'package:mail_client/proton/proton_api.dart';
import 'package:mail_client/proton/proton_crypto.dart';
import 'package:mail_client/proton/proton_login.dart';

typedef _Opened = ({
  Map<String, dynamic> json,
  List<PrivateKey> keys,
  String body,
  MimeMessage? mime,
});

// Proton has labels in place of folders, and a star is one of them.
const _starLabel = '10';

String _labelOf(Folder folder) => switch (folder) {
  Folder.inbox => '0',
  Folder.starred => _starLabel,
  Folder.sent => '7',
  Folder.archive => '6',
  Folder.spam => '4',
  Folder.trash => '3',
};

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

  // The message read last: its files are asked for next, one by one.
  (String, _Opened)? _last;

  @override
  Future<List<MailSummary>> list(Folder folder, {int page = 0}) async {
    final answer = await _api.call(
      'POST',
      '/mail/v4/messages',
      headers: {'x-http-method-override': 'GET'},
      body: {
        'LabelID': _labelOf(folder),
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
    starred: (json['LabelIDs'] as List?)?.contains(_starLabel) ?? false,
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

  Future<(Map<String, dynamic>, List<PrivateKey>)> _fetch(String id) async {
    final path = '/mail/v4/messages/${Uri.encodeComponent(id)}';
    final json =
        (await _api.call('GET', path))['Message'] as Map<String, dynamic>;
    return (json, await _keys(json['AddressID'] as String));
  }

  // The decrypted body. PGP/MIME mail from outside arrives as one encrypted
  // MIME tree; it is taken apart as well.
  Future<(String, MimeMessage?)> _body(
    Map<String, dynamic> json,
    List<PrivateKey> keys,
  ) async {
    final body = await offload(_decrypting(json['Body'] as String, keys));
    final isTree = (json['MIMEType'] as String).startsWith('multipart/');
    return (body, isTree ? MimeMessage.parseFromText(body) : null);
  }

  Future<_Opened> _openMessage(String id) async {
    final (json, keys) = await _fetch(id);
    final (body, mime) = await _body(json, keys);
    return (json: json, keys: keys, body: body, mime: mime);
  }

  @override
  Future<MailMessage> read(String id) async {
    final opened = await _openMessage(id);
    _last = (id, opened);
    final (:json, keys: _, :body, :mime) = opened;
    final type = json['MIMEType'] as String;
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
        for (final file in _files(json))
          Attachment(
            _fileName(file),
            type: file['MIMEType'] as String? ?? '',
            contentId: _contentId(file['Headers']),
            size: file['Size'] as int? ?? 0,
          ),
        if (mime != null) ...attachmentsOf(mime),
      ],
      messageId: externalId.isEmpty ? '' : '<$externalId>',
    );
  }

  List<Map<String, dynamic>> _files(Map<String, dynamic> json) =>
      ((json['Attachments'] as List?) ?? const []).cast<Map<String, dynamic>>();

  @override
  Future<AttachedFile> attachment(String id, int index) async {
    final (:json, :keys, body: _, :mime) = switch (_last) {
      (final last, final opened) when last == id => opened,
      _ => await _openMessage(id),
    };
    final files = _files(json);
    if (index >= files.length) {
      return attachmentAt(mime ?? MimeMessage(), index - files.length);
    }
    final file = files[index];
    final data = await _api.download(
      '/mail/v4/attachments/${Uri.encodeComponent(file['ID'] as String)}',
    );
    final packets = base64.decode(file['KeyPackets'] as String);
    return AttachedFile(
      _fileName(file),
      await offload(_opening(packets, data, keys)),
    );
  }

  @override
  Future<List<String>> move(List<String> ids, Place place) async {
    await _label('label', _labelOf(Folder.values.byName(place.name)), ids);
    return ids;
  }

  @override
  Future<void> star(List<String> ids, {required bool on}) =>
      _label(on ? 'label' : 'unlabel', _starLabel, ids);

  Future<void> _label(String what, String label, List<String> ids) async {
    // Proton takes 150 at a time.
    for (var at = 0; at < ids.length; at += 100) {
      await _api.call(
        'PUT',
        '/mail/v4/messages/$what',
        body: {'LabelID': label, 'IDs': ids.skip(at).take(100).toList()},
      );
    }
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
  Future<T> inOneGo<T>(Future<T> Function(MailBackend mail) work) => work(this);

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
    final (stored, sealed) = await offload(_sealing(draft, key));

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
    final files = {
      for (final (index, file) in sealed.indexed)
        await _upload(id, draft.attachments[index].name, file): file.keyPackets,
    };
    final package = await offload(_packing(draft.body, key, recipients, files));
    try {
      await _api.call(
        'POST',
        '/mail/v4/messages/${Uri.encodeComponent(id)}',
        body: {
          'Packages': [package],
        },
      );
    } on OfflineException catch (error) {
      throw MailException('${error.message} $lookIntoSent');
    }
  }

  // Proton leaves the marker of an encoded name (RFC 2231) in place.
  static String _fileName(Map<String, dynamic> file) =>
      (file['Name'] as String).replaceFirst(_marker, '');
  static final _marker = RegExp("^utf-8''", caseSensitive: false);

  // A header that appears twice comes as a list.
  static String _contentId(Object? headers) => switch (headers) {
    {'content-id': final String id} => plainContentId(id),
    {'content-id': [final String id, ...]} => plainContentId(id),
    _ => '',
  };

  // Puts one file next to the draft [message]; returns the file's id.
  Future<String> _upload(String message, String name, SealedFile file) async {
    final answer = await _api.call(
      'POST',
      '/mail/v4/attachments',
      body: FormBody(
        {
          'MessageID': message,
          'Filename': name,
          'MIMEType': MediaType.guessFromFileName(name).text,
          'Disposition': 'attachment',
          'ContentID': '',
        },
        {
          'KeyPackets': file.keyPackets,
          'DataPacket': file.data,
          'Signature': file.signature,
        },
      ),
    );
    return (answer['Attachment'] as Map)['ID'] as String;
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

Uint8List Function() _opening(
  Uint8List keyPackets,
  Uint8List data,
  List<PrivateKey> keys,
) =>
    () => openFile(keyPackets, data, keys);

(String, List<SealedFile>) Function() _sealing(Draft draft, PrivateKey key) =>
    () => (
      encryptText(draft.body, key),
      [for (final file in draft.attachments) sealFile(file.bytes, key)],
    );

Map<String, dynamic> Function() _packing(
  String text,
  PrivateKey key,
  Map<String, String?> recipients,
  Map<String, Uint8List> files,
) =>
    () => buildPackage(text, key, recipients, files: files);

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
