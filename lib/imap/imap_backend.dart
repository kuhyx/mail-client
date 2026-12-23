import 'dart:async';
import 'dart:io';

import 'package:enough_mail/enough_mail.dart' as em;
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';

/// Gmail over IMAP and SMTP.
///
/// Each call opens its own connection and closes it again. That costs a
/// moment but never leaves a dead connection behind when a phone sleeps.
class ImapBackend implements MailBackend {
  /// [account] needs the secret `password`. The secrets `imap`, `smtp` (both
  /// `host:port`) and `plain` point it at a test server.
  new(this.account, {this.patience = const Duration(seconds: 60)});

  /// The account to open.
  final Account account;

  /// How long one call may take.
  final Duration patience;

  bool get _secure => account.secrets['plain'] != 'yes';

  (String, int) _server(String key, String fallback) {
    final parts = (account.secrets[key] ?? fallback).split(':');
    return (parts[0], int.parse(parts[1]));
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action().timeout(patience);
    } on em.ImapException catch (error) {
      throw MailException('${account.email}: ${error.message}');
    } on em.SmtpException catch (error) {
      throw MailException('${account.email}: ${error.message}');
    } on TimeoutException {
      throw MailException('${account.email}: the server does not answer.');
    } on IOException {
      throw MailException('${account.email}: the server cannot be reached.');
    }
  }

  Future<T> _imap<T>(Future<T> Function(em.ImapClient client) action) =>
      _guard(() async {
        final client = em.ImapClient();
        final (host, port) = _server('imap', 'imap.gmail.com:993');
        await client.connectToServer(host, port, isSecure: _secure);
        try {
          await _login(client);
          return await action(client);
        } finally {
          await client.disconnect();
        }
      });

  Future<void> _login(em.ImapClient client) async {
    try {
      await client.login(account.email, account.secrets['password']!);
    } on em.ImapException {
      throw MailException(
        '${account.email}: Gmail refused the password. It has to be an app '
        'password from myaccount.google.com/apppasswords.',
      );
    }
  }

  Future<em.Mailbox> _open(em.ImapClient client, Folder folder) async {
    if (folder == Folder.inbox) return await client.selectInbox();
    // The name of the folder depends on the language, its flag does not.
    final boxes = await client.listMailboxes(recursive: true);
    final sent = boxes.where((box) => box.isSent).firstOrNull;
    if (sent == null) {
      throw MailException(
        '${account.email}: there is no folder for sent mail.',
      );
    }
    return await client.selectMailbox(sent);
  }

  (Folder, int) _parse(String id) {
    final match = RegExp(r'^(inbox|sent):(\d+)$').firstMatch(id);
    if (match == null) throw MailException('"$id" is not a message id.');
    return (Folder.values.byName(match[1]!), int.parse(match[2]!));
  }

  @override
  Future<List<MailSummary>> list(Folder folder, {int page = 0}) => _imap((
    client,
  ) async {
    final box = await _open(client, folder);
    final end = box.messagesExists - page * pageSize;
    if (end < 1) return [];
    final start = end > pageSize ? end - pageSize + 1 : 1;
    final result = await client.fetchMessages(
      em.MessageSequence.fromRange(start, end),
      '(UID FLAGS ENVELOPE)',
    );
    return [
      for (final message in result.messages.reversed) _summary(folder, message),
    ];
  });

  MailSummary _summary(Folder folder, em.MimeMessage message) {
    final from = _addresses(message.from);
    return MailSummary(
      account: account.email,
      id: '${folder.name}:${message.uid}',
      from: from.isEmpty ? const Address('', 'Unknown sender') : from.first,
      to: _addresses(message.to),
      subject: message.decodeSubject() ?? '',
      date: message.decodeDate() ?? DateTime.fromMillisecondsSinceEpoch(0),
      // Flags ignore case (RFC 9051); the package's isSeen does not.
      unread: !(message.flags ?? const []).any(
        (flag) => flag.toLowerCase() == r'\seen',
      ),
    );
  }

  List<Address> _addresses(List<em.MailAddress>? list) => [
    for (final a in list ?? const <em.MailAddress>[])
      Address(a.email, a.personalName ?? ''),
  ];

  @override
  Future<MailMessage> read(String id) => _imap((client) async {
    final (folder, uid) = _parse(id);
    await _open(client, folder);
    final result = await client.uidFetchMessage(uid, '(UID FLAGS BODY.PEEK[])');
    final message = result.messages.firstOrNull;
    if (message == null) {
      throw MailException('${account.email}: this message is gone.');
    }
    return MailMessage(
      summary: _summary(folder, message),
      cc: _addresses(message.cc),
      replyTo: _addresses(message.replyTo),
      text: message.decodeTextPlainPart() ?? '',
      html: message.decodeTextHtmlPart() ?? '',
      attachments: [
        for (final info in message.findContentInfo())
          info.fileName ?? 'unnamed file',
      ],
      messageId: message.getHeaderValue('message-id') ?? '',
      references: message.getHeaderValue('references') ?? '',
    );
  });

  @override
  Future<void> markRead(String id) => _imap((client) async {
    final (folder, uid) = _parse(id);
    await _open(client, folder);
    await client.uidMarkSeen(em.MessageSequence.fromId(uid, isUid: true));
  });

  @override
  Future<void> send(Draft draft) => _guard(() async {
    final client = em.SmtpClient('localhost');
    final (host, port) = _server('smtp', 'smtp.gmail.com:465');
    await client.connectToServer(host, port, isSecure: _secure);
    try {
      await client.ehlo();
      await client.authenticate(account.email, account.secrets['password']!);
      await client.sendMessage(buildMime(account.email, draft));
    } finally {
      await client.disconnect();
    }
  });
}

/// The message as it goes over the wire.
em.MimeMessage buildMime(String from, Draft draft) {
  List<em.MailAddress> convert(List<Address> list) => [
    for (final a in list) em.MailAddress(a.name, a.email),
  ];
  final builder =
      em.MessageBuilder.prepareMessageWithMediaType(
          em.MediaSubtype.textPlain,
          transferEncoding: em.TransferEncoding.automatic,
        )
        ..from = [em.MailAddress('', from)]
        ..to = convert(draft.to)
        ..cc = convert(draft.cc)
        ..subject = draft.subject
        ..text = draft.body;
  final parent = draft.replyTo;
  if (parent != null && parent.messageId.isNotEmpty) {
    builder
      ..setHeader('In-Reply-To', parent.messageId)
      ..setHeader(
        'References',
        '${parent.references} ${parent.messageId}'.trim(),
      );
  }
  return builder.buildMimeMessage();
}
