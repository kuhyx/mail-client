import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:enough_mail/enough_mail.dart' as em;
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/imap/attachments.dart';
import 'package:mail_client/imap/background_mail.dart';

// So much of "All Mail" is searched at first; most lists are full after that.
const _firstLook = 1000;

/// Gmail over IMAP and SMTP.
///
/// Each call opens its own connection and closes it again. That costs a
/// moment but never leaves a dead connection behind when a phone sleeps. Only
/// what is done [inOneGo] shares one: Gmail limits how often one signs in.
class ImapBackend implements MailBackend {
  /// [account] needs the secret `password`. The secrets `imap`, `smtp` (both
  /// `host:port`) and `plain` point it at a test server.
  new(this.account, {this.patience = const Duration(seconds: 60)})
    : _stays = false;

  new _lasting(this.account, this.patience) : _stays = true;

  /// The account to open.
  final Account account;

  /// How long one call may take; ten times as long when files are involved.
  final Duration patience;

  // The message read last. Its files are asked for next, one by one, and each
  // would otherwise fetch the whole message again.
  (String, em.MimeMessage)? _last;

  // Whether the connection stays open for the next call, and which one it is,
  // with the folder open in it.
  final bool _stays;
  em.ImapClient? _client;
  Place? _opened;

  bool get _secure => account.secrets['plain'] != 'yes';

  (String, int) _server(String key, String fallback) {
    final parts = (account.secrets[key] ?? fallback).split(':');
    return (parts[0], int.parse(parts[1]));
  }

  Future<T> _guard<T>(Future<T> Function() action, {bool files = false}) async {
    try {
      return await action().timeout(files ? patience * 10 : patience);
    } on em.ImapException catch (error) {
      throw _failure(error.message);
    } on em.SmtpException catch (error) {
      throw _failure(error.message);
    } on TimeoutException {
      throw OfflineException('${account.email}: the server does not answer.');
    } on IOException {
      throw OfflineException('${account.email}: the server cannot be reached.');
    }
  }

  MailException _failure(String? message) => _isLost(message)
      ? OfflineException('${account.email}: the connection was lost.')
      : MailException('${account.email}: $message');

  // The package reports a connection that ended like an answer of the server.
  static bool _isLost(String? message) => _lost.hasMatch(message ?? '');
  static final _lost = RegExp(
    '^(connection (lost|error|closed)|unable to send command|timeout|'
    'client disconnected)',
    caseSensitive: false,
  );

  Future<T> _imap<T>(
    Future<T> Function(em.ImapClient client) action, {
    bool files = false,
  }) async {
    final client = _client ?? em.ImapClient();
    var fine = false;
    try {
      final result = await _guard(files: files, () async {
        if (!client.isLoggedIn) {
          _opened = null;
          final (host, port) = _server('imap', 'imap.gmail.com:993');
          await client.connectToServer(host, port, isSecure: _secure);
          await _login(client);
        }
        return await action(client);
      });
      fine = true;
      return result;
    } finally {
      _client = _stays && fine ? client : null;
      if (_client == null) await _hangUp(client);
    }
  }

  // Failing at that is no news about what was asked for.
  Future<void> _hangUp(em.ImapClient? client) async {
    _opened = null;
    try {
      await client?.disconnect();
    } on Object {
      return;
    }
  }

  @override
  Future<T> inOneGo<T>(Future<T> Function(MailBackend mail) work) =>
      BackgroundMail.use(_staying(account, patience), work);

  /// Ends the connection that stayed open.
  Future<void> close() => _hangUp(_client);

  static ImapBackend Function() _staying(Account account, Duration patience) =>
      () => ImapBackend._lasting(account, patience);

  Future<void> _login(em.ImapClient client) async {
    try {
      await client.login(account.email, account.secrets['password']!);
    } on em.ImapException catch (error) {
      if (_isLost(error.message)) rethrow;
      throw MailException(
        '${account.email}: Gmail refused the password. It has to be an app '
        'password from myaccount.google.com/apppasswords.',
      );
    }
  }

  Future<em.Mailbox> _open(em.ImapClient client, Place place) async {
    final box = place == Place.inbox
        ? await client.selectInbox()
        : await client.selectMailbox(await _find(client, place));
    if (_stays) _opened = place;
    return box;
  }

  // The name of a folder depends on the language, its flag does not.
  Future<em.Mailbox> _find(em.ImapClient client, Place place) async {
    final (flag, kind) = switch (place) {
      Place.inbox => (em.MailboxFlag.inbox, 'new'),
      Place.sent => (em.MailboxFlag.sent, 'sent'),
      // Gmail's archive is "All Mail", which holds the inbox too.
      Place.archive => (em.MailboxFlag.all, 'archived'),
      Place.spam => (em.MailboxFlag.junk, 'spam'),
      Place.trash => (em.MailboxFlag.trash, 'deleted'),
    };
    final boxes = await client.listMailboxes(recursive: true);
    return boxes.where((box) => box.hasFlag(flag)).firstOrNull ??
        (throw MailException(
          '${account.email}: there is no folder for $kind mail.',
        ));
  }

  (Place, int) _parse(String id) {
    final match = RegExp(r'^([a-z]+):(\d+)$').firstMatch(id);
    final place = Place.values.asNameMap()[match?[1]];
    if (place == null) throw MailException('"$id" is not a message id.');
    return (place, int.parse(match![2]!));
  }

  @override
  Future<List<MailSummary>> list(Folder folder, {int page = 0}) => _imap((
    client,
  ) async {
    // Gmail has a folder for starred mail too, but a message leaves it with
    // its star, and then its id there would lead nowhere.
    final (place, search) = switch (folder) {
      Folder.starred => (Place.archive, 'FLAGGED'),
      Folder.archive => (Place.archive, 'X-GM-RAW "in:archive -in:sent"'),
      _ => (Place.values.byName(folder.name), null),
    };
    final box = await _open(client, place);
    final em.MessageSequence these;
    if (search != null) {
      final found = await _search(client, box.messagesExists, search, page);
      if (found.isEmpty) return [];
      these = em.MessageSequence.fromIds(found);
    } else {
      final end = box.messagesExists - page * pageSize;
      if (end < 1) return [];
      these = em.MessageSequence.fromRange(max(1, end - pageSize + 1), end);
    }
    final result = await client.fetchMessages(these, '(UID FLAGS ENVELOPE)');
    return [
      for (final message in result.messages.reversed) _summary(place, message),
    ];
  });

  // The numbers of the messages on this [page] of what [search] finds, oldest
  // first. The newest of all [count] messages are looked at first: going
  // through a whole mailbox takes the server long.
  Future<List<int>> _search(
    em.ImapClient client,
    int count,
    String search,
    int page,
  ) async {
    var found = <int>[];
    var end = count;
    var look = _firstLook;
    while (end > 0 && found.length < (page + 1) * pageSize) {
      final start = max(1, end - look + 1);
      final result = await client.searchMessages(
        searchCriteria: '$start:$end $search',
      );
      found = [...?result.matchingSequence?.toList(), ...found]..sort();
      end = start - 1;
      look *= 8;
    }
    final last = max(0, found.length - page * pageSize);
    return found.sublist(max(0, last - pageSize), last);
  }

  MailSummary _summary(Place place, em.MimeMessage message) {
    final from = _addresses(message.from);
    // Flags ignore case (RFC 9051); the package's isSeen does not.
    final flags = {
      for (final flag in message.flags ?? const <String>[]) flag.toLowerCase(),
    };
    return MailSummary(
      account: account.email,
      id: '${place.name}:${message.uid}',
      from: from.isEmpty ? const Address('', 'Unknown sender') : from.first,
      to: _addresses(message.to),
      subject: message.decodeSubject() ?? '',
      date: message.decodeDate() ?? DateTime.fromMillisecondsSinceEpoch(0),
      unread: !flags.contains(r'\seen'),
      starred: flags.contains(r'\flagged'),
      mark: message.getHeaderValue('message-id') ?? '',
    );
  }

  List<Address> _addresses(List<em.MailAddress>? list) => [
    for (final a in list ?? const <em.MailAddress>[])
      Address(a.email, a.personalName ?? ''),
  ];

  @override
  Future<MailMessage> read(String id) => _imap(files: true, (client) async {
    final message = await _fetch(client, id);
    _last = (id, message);
    return MailMessage(
      summary: _summary(_parse(id).$1, message),
      cc: _addresses(message.cc),
      replyTo: _addresses(message.replyTo),
      text: message.decodeTextPlainPart() ?? '',
      html: message.decodeTextHtmlPart() ?? '',
      attachments: attachmentsOf(message),
      messageId: message.getHeaderValue('message-id') ?? '',
      references: message.getHeaderValue('references') ?? '',
    );
  });

  Future<em.MimeMessage> _fetch(em.ImapClient client, String id) async {
    final (place, uid) = _parse(id);
    if (_opened != place) await _open(client, place);
    final result = await client.uidFetchMessage(uid, '(UID FLAGS BODY.PEEK[])');
    return result.messages.firstOrNull ??
        (throw MailException('${account.email}: this message is gone.'));
  }

  @override
  Future<AttachedFile> attachment(String id, int index) async {
    if (_last case (final last, final message) when last == id) {
      return attachmentAt(message, index);
    }
    return await _imap(files: true, (client) async {
      final message = await _fetch(client, id);
      _last = (id, message);
      return attachmentAt(message, index);
    });
  }

  List<(Place, em.MessageSequence)> _byPlace(List<String> ids) {
    final uids = <Place, List<int>>{};
    for (final (place, uid) in ids.map(_parse)) {
      (uids[place] ??= []).add(uid);
    }
    return [
      for (final MapEntry(key: place, value: list) in uids.entries)
        (place, em.MessageSequence.fromIds(list, isUid: true)),
    ];
  }

  @override
  Future<void> star(List<String> ids, {required bool on}) =>
      _imap((client) async {
        for (final (place, these) in _byPlace(ids)) {
          await _open(client, place);
          on
              ? await client.uidMarkFlagged(these)
              : await client.uidMarkUnflagged(these);
        }
      });

  @override
  Future<List<String>> move(List<String> ids, Place place) => _imap((
    client,
  ) async {
    final sorted = _byPlace(ids);
    final target = await _find(client, place);
    final moved = <String>[];
    for (final (from, these) in sorted) {
      await _open(client, from);
      // Nothing leaves "All Mail" but for the trash and spam.
      final stays = place != Place.trash && place != Place.spam;
      final result = from == Place.archive && stays
          ? await client.uidCopy(these, targetMailbox: target)
          : await client.uidMove(these, targetMailbox: target);
      final there = result.responseCodeCopyUid?.targetSequence.toList();
      moved.addAll([for (final uid in there ?? <int>[]) '${place.name}:$uid']);
    }
    return moved;
  });

  @override
  Future<void> markRead(String id) => _imap((client) async {
    final (place, uid) = _parse(id);
    await _open(client, place);
    await client.uidMarkSeen(em.MessageSequence.fromId(uid, isUid: true));
  });

  @override
  Future<void> send(Draft draft) async {
    var leaving = false;
    var late = false;
    try {
      await _guard(files: draft.attachments.isNotEmpty, () async {
        final client = em.SmtpClient('localhost');
        final (host, port) = _server('smtp', 'smtp.gmail.com:465');
        await client.connectToServer(host, port, isSecure: _secure);
        try {
          await client.ehlo();
          await client.authenticate(
            account.email,
            account.secrets['password']!,
          );
          // Whoever was told that this failed will send it once more.
          if (late) return;
          leaving = true;
          await client.sendMessage(buildMime(account.email, draft));
        } finally {
          await client.disconnect();
        }
      });
    } on OfflineException catch (error) {
      late = true;
      if (!leaving) rethrow;
      throw MailException('${error.message} $lookIntoSent');
    }
  }
}

/// The message as it goes over the wire.
em.MimeMessage buildMime(String from, Draft draft) {
  List<em.MailAddress> convert(List<Address> list) => [
    for (final a in list) em.MailAddress(a.name, a.email),
  ];
  final em.MessageBuilder builder;
  if (draft.attachments.isEmpty) {
    builder = em.MessageBuilder.prepareMessageWithMediaType(
      em.MediaSubtype.textPlain,
      transferEncoding: em.TransferEncoding.automatic,
    )..text = draft.body;
  } else {
    builder = em.MessageBuilder.prepareMultipartMixedMessage()
      ..addTextPlain(draft.body);
    for (final file in draft.attachments) {
      builder.addBinary(
        file.bytes,
        em.MediaType.guessFromFileName(file.name),
        filename: file.name,
      );
    }
  }
  builder
    ..from = [em.MailAddress('', from)]
    ..to = convert(draft.to)
    ..cc = convert(draft.cc)
    ..subject = draft.subject;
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
