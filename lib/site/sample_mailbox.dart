import 'dart:convert';

import 'package:enough_mail/enough_mail.dart' show MediaType;
import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/secret_store.dart';
import 'package:mail_client/core/services.dart';

const _home = 'ola@example.com';
const _work = 'ola.nowak@example.org';

// Browsers give a page about 5 MB of storage.
const _mostBytes = 1000000;

/// Services on a made-up mailbox, for the browser: a web page cannot reach
/// mail servers. Everything stays in [store].
Services sampleServices(SecretStore store) {
  final mailbox = _Mailbox(store);
  return Services(
    Accounts(const _FixedAccounts()),
    open: (account) => _SampleBackend(mailbox, account.email),
    canChangeAccounts: false,
  );
}

class _FixedAccounts implements SecretStore {
  const new();

  @override
  Future<String?> read() async => jsonEncode([
    for (final (kind, email) in const [
      (AccountKind.gmail, _home),
      (AccountKind.proton, _work),
    ])
      Account(kind: kind, email: email, secrets: const {}).toJson(),
  ]);

  @override
  Future<void> write(String value) =>
      throw const MailException('The sample accounts are fixed.');
}

/// The mail of both accounts, as JSON.
class _Mailbox {
  new(this._store);

  final SecretStore _store;

  late final Future<List<Map<String, dynamic>>> mails = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final saved = await _store.read();
    if (saved != null) {
      return (jsonDecode(saved) as List).cast<Map<String, dynamic>>();
    }
    final now = DateTime.now();
    final mails = <Map<String, dynamic>>[];
    for (final (index, mail) in _firstMails.indexed) {
      final (account, folder, from, subject, text) = mail;
      _add(
        mails,
        account: account,
        folder: folder,
        from: from,
        to: [Address(account)],
        subject: subject,
        text: text,
        date: now.subtract(Duration(minutes: 3 + 400 * index)),
        unread: index < 2,
      );
    }
    return mails;
  }

  /// Puts [draft] in Sent, and in the inbox of each sample account it is for.
  Future<void> send(String sender, Draft draft) async {
    final size = draft.attachments.fold(0, (sum, f) => sum + f.bytes.length);
    if (size > _mostBytes) {
      throw const MailException(
        'The sample mailbox takes files up to 1 MB. The app takes more.',
      );
    }
    final all = await mails;
    for (final (account, folder) in [
      (sender, Folder.sent),
      for (final account in const [_home, _work])
        if (draft.recipients.contains(account)) (account, Folder.inbox),
    ]) {
      _add(
        all,
        account: account,
        folder: folder,
        from: Address(sender),
        to: draft.to,
        cc: draft.cc,
        subject: draft.subject,
        text: draft.body,
        date: DateTime.now(),
        unread: folder == Folder.inbox,
        files: draft.attachments,
      );
    }
    await save();
  }

  Future<void> save() async => await _store.write(jsonEncode(await mails));

  static void _add(
    List<Map<String, dynamic>> mails, {
    required String account,
    required Folder folder,
    required Address from,
    required List<Address> to,
    required String subject,
    required String text,
    required DateTime date,
    required bool unread,
    List<Address> cc = const [],
    List<AttachedFile> files = const [],
  }) => mails.add({
    ...MailSummary(
      account: account,
      // Deleted mail stays in the list, so the count is a new id each time.
      id: '${mails.length}',
      from: from,
      to: to,
      subject: subject,
      date: date,
      unread: unread,
    ).toJson(),
    'folder': folder.name,
    'cc': _texts(cc),
    'text': text,
    'files': [
      for (final file in files)
        {'name': file.name, 'bytes': base64.encode(file.bytes)},
    ],
  });
}

List<String> _texts(List<Address> addresses) => [
  for (final address in addresses) '$address',
];

List<Address> _addresses(Object? texts) =>
    parseAddresses((texts! as List).join(','));

class _SampleBackend implements MailBackend {
  new(this._mailbox, this._email);

  final _Mailbox _mailbox;
  final String _email;

  Future<Map<String, dynamic>> _find(String id) async =>
      (await _mailbox.mails).firstWhere((mail) => mail['id'] == id);

  MailSummary _summary(Map<String, dynamic> mail) => MailSummary(
    account: _email,
    id: mail['id'] as String,
    from: _addresses([mail['from']]).single,
    to: _addresses(mail['to']),
    subject: mail['subject'] as String,
    date: DateTime.parse(mail['date'] as String).toLocal(),
    unread: mail['unread'] as bool,
    starred: _starred(mail),
  );

  // Mailboxes saved by an earlier version have no stars.
  bool _starred(Map<String, dynamic> mail) => mail['starred'] == true;

  bool _isIn(Folder folder, Map<String, dynamic> mail) => switch (folder) {
    Folder.starred =>
      _starred(mail) &&
          mail['folder'] != Place.trash.name &&
          mail['folder'] != Place.spam.name,
    _ => mail['folder'] == folder.name,
  };

  // Mailboxes saved by an earlier version have no files.
  List<AttachedFile> _files(Map<String, dynamic> mail) => [
    for (final file in (mail['files'] as List?) ?? const [])
      AttachedFile(
        (file as Map)['name'] as String,
        base64.decode(file['bytes'] as String),
      ),
  ];

  @override
  Future<List<MailSummary>> list(Folder folder, {int page = 0}) async {
    final lines = [
      for (final mail in await _mailbox.mails)
        if (mail['account'] == _email && _isIn(folder, mail)) _summary(mail),
    ]..sort((a, b) => b.date.compareTo(a.date));
    return lines.skip(page * pageSize).take(pageSize).toList();
  }

  @override
  Future<MailMessage> read(String id) async {
    final mail = await _find(id);
    return MailMessage(
      summary: _summary(mail),
      cc: _addresses(mail['cc']),
      text: mail['text'] as String,
      attachments: [
        for (final file in _files(mail))
          Attachment(
            file.name,
            type: MediaType.guessFromFileName(file.name).text,
          ),
      ],
    );
  }

  @override
  Future<AttachedFile> attachment(String id, int index) async =>
      _files(await _find(id))[index];

  @override
  Future<List<String>> move(List<String> ids, Place place) async {
    for (final mail in await _mailbox.mails) {
      if (ids.contains(mail['id'])) {
        mail['folder'] = place.name;
      } else if (mail['folder'] == Place.trash.name) {
        // The browser gives little room: what was deleted before this keeps
        // no files.
        mail.remove('files');
      }
    }
    await _mailbox.save();
    return ids;
  }

  @override
  Future<void> star(List<String> ids, {required bool on}) async {
    for (final id in ids) {
      (await _find(id))['starred'] = on;
    }
    await _mailbox.save();
  }

  @override
  Future<void> markRead(String id) async {
    (await _find(id))['unread'] = false;
    await _mailbox.save();
  }

  @override
  Future<T> inOneGo<T>(Future<T> Function(MailBackend mail) work) => work(this);

  @override
  Future<void> send(Draft draft) => _mailbox.send(_email, draft);
}

const List<(String, Folder, Address, String, String)> _firstMails = [
  (
    _home,
    Folder.inbox,
    Address('hello@example.com', 'Mail'),
    'Welcome to the sample mailbox',
    'All mail here is made up, so you can try everything.\n\n'
        'A web page cannot talk to mail servers. Nothing you send leaves this '
        'browser. Mail to $_home or $_work does arrive here: write one and '
        'look in the inbox.\n\n'
        'The app for Linux and Android works with real Gmail and Proton Mail '
        'accounts:\nhttps://github.com/kuhyx/mail-client\n',
  ),
  (
    _work,
    Folder.inbox,
    Address('marek@example.org', 'Marek Lis'),
    'Room for Tuesday',
    'Hi Ola,\n\nthe big room is taken on Tuesday. Is the small one on the '
        'second floor fine for eight people?\n\nMarek\n',
  ),
  (
    _home,
    Folder.inbox,
    Address('kasia@example.com', 'Kasia'),
    'Lunch on Friday?',
    'Hi,\n\nthe usual place at 13:00? They have a new menu:\n'
        'https://example.com/menu\n\nKasia\n',
  ),
  (
    _home,
    Folder.inbox,
    Address('library@example.com', 'City Library'),
    'Your book is due in three days',
    'Please return "A Field Guide to Clouds" by the end of the week, or '
        'renew it at the desk.\n',
  ),
  (
    _work,
    Folder.inbox,
    Address('it@example.org', 'IT help desk'),
    'Printer on the second floor works again',
    'The part arrived this morning. Thank you for waiting.\n',
  ),
  (
    _home,
    Folder.archive,
    Address('trains@example.com', 'Railway'),
    'Your ticket to Gdynia',
    'Coach 7, seat 41, by the window. Show this mail to the conductor.\n',
  ),
  (
    _home,
    Folder.spam,
    Address('winner@example.net', 'Lucky Draw'),
    'You have won a lawn mower',
    'Send us only your address, your birthday and the name of your cat.\n',
  ),
];
