import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/web_picture.dart';

/// So many of the newest messages of an account come over any network; the
/// older ones only when that is no burden.
const int newestMessages = 2 * pageSize;

/// What the older messages of an account may take per day. Google locks an
/// account out for more than 2500 MB, counting all devices together.
const int bytesPerDay = 1000 * 1000 * 1000;

// What cannot be had may be there later, and three in a row are more likely a
// service that has had enough.
const _tryLater = Duration(hours: 6);
const _breather = Duration(minutes: 30);
const _enough = 3;

// Names of empty files beside a message. All of it is here; or some picture on
// the web was not to be had, which is tried once more another day.
const _whole = 'whole';
const _tried = 'tried';

/// Messages and their files: from this device, or else from the server and
/// kept on this device from then on.
class SavedMail {
  /// Keeps in the store what the mailboxes hand out.
  ///
  /// [bulk] tells whether the network and the disk have room for all the old
  /// mail, and [web] gets a picture.
  new(
    this._store,
    this._backend, {
    this.bulk = _always,
    this.web = fetchPicture,
    this.now = DateTime.now,
  });

  static Future<bool> _always() async => true;

  final MailStore _store;
  final MailBackend Function(String email) _backend;

  /// Whether old mail may be downloaded now.
  final Future<bool> Function() bulk;

  /// Gets a picture on the web.
  final Future<Uint8List> Function(Uri source) web;

  /// The clock.
  final DateTime Function() now;

  final _messages = <(String, String), Future<MailMessage>>{};
  final _files = <(String, String, int), Future<AttachedFile>>{};

  // What [download] should still look at, by account, while it runs.
  final _wanted = <String, Iterator<(int, MailSummary)>>{};
  final _downloads = <String, Future<void>>{};

  // What it need not look at again.
  final _settled = <(String, String)>{};

  // When a message, or an account, may be tried again.
  final _later = <(String, String), DateTime>{};
  final _rests = <String, DateTime>{};

  // Changes when an account is removed: what comes in later is not kept.
  final _stays = <String, Object>{};

  Object _stay(String account) => _stays[account] ??= Object();

  // Whoever asks while the same thing is on its way waits for that.
  static Future<T> _once<K, T>(
    Map<K, Future<T>> running,
    K key,
    Future<T> Function() get,
  ) => running[key] ??= get().whenComplete(() {
    unawaited(running.remove(key));
  });

  /// The message behind [line].
  Future<MailMessage> message(MailSummary line) =>
      _message(line, () => _backend(line.account));

  Future<MailMessage> _message(MailSummary line, MailBackend Function() mail) =>
      _once(_messages, line.key, () async {
        final kept = await _store.message(line);
        if (kept != null) return kept;
        final stay = _stay(line.account);
        final message = await mail().read(line.id);
        if (stay == _stays[line.account]) {
          await _store.keepMessage(line, message);
          await _count(line.account, message.text.length + message.html.length);
        }
        return message;
      });

  static String _fileName(int index) => 'file-$index';

  /// One file of the message [line]; [index] counts its attachments.
  Future<AttachedFile> file(MailSummary line, int index) =>
      _file(line, index, () => _backend(line.account));

  Future<AttachedFile> _file(
    MailSummary line,
    int index,
    MailBackend Function() mail,
  ) => _once(_files, (line.account, line.id, index), () async {
    final kept = await _store.file(line, _fileName(index));
    if (kept != null) {
      final names = (await message(line)).attachments;
      return AttachedFile(names[index].name, kept);
    }
    final stay = _stay(line.account);
    final file = await mail().attachment(line.id, index);
    if (stay == _stays[line.account]) {
      await _store.keepFile(line, _fileName(index), file.bytes);
      // Files travel as text, four letters for three bytes.
      await _count(line.account, file.bytes.length * 4 ~/ 3);
    }
    return file;
  });

  static String _pictureName(Uri source) =>
      'picture-${sha1.convert(utf8.encode('$source'))}';

  /// The picture at [source] on the web, which the message [line] shows;
  /// [fetch] gets it when it is not here.
  Future<Uint8List> picture(
    MailSummary line,
    Uri source,
    Future<Uint8List> Function() fetch,
  ) async {
    final name = _pictureName(source);
    final kept = await _store.file(line, name);
    if (kept != null) return kept;
    final stay = _stay(line.account);
    final bytes = await fetch();
    if (stay == _stays[line.account]) {
      await _store.keepFile(line, name, bytes);
    }
    return bytes;
  }

  /// Gets the messages behind [lines], newest first, with all their files and
  /// pictures, one after the other.
  ///
  /// Stops without a connection, and before the older messages when they have
  /// to wait. When it runs already it goes on with these [lines].
  Future<void> download(String account, List<MailSummary> lines) {
    _wanted[account] = lines.indexed.iterator;
    return _downloads[account] ??= _download(account).whenComplete(() {
      unawaited(_downloads.remove(account));
      _wanted.remove(account);
    });
  }

  Future<void> _download(String account) async {
    if (_rests[account]?.isAfter(now()) ?? false) return;
    var next = await _next(account);
    if (next == null) return;
    await _backend(account).inOneGo((mail) async {
      final failed = <MailSummary>[];
      while (next != null) {
        final (index, line) = next!;
        if (index >= newestMessages && !await _hasRoom(account)) return;
        try {
          await _complete(line, mail);
          failed.clear();
          _settled.add(line.key);
        } on OfflineException {
          return;
        } on Object {
          // Whoever opens it is told why.
          failed.add(line);
          _later[line.key] = now().add(_tryLater);
          if (failed.length == _enough) {
            _rests[account] = now().add(_breather);
            return;
          }
        }
        next = await _next(account);
      }
    });
  }

  /// How many of the messages behind [lines] are here with all their files.
  Future<int> count(List<MailSummary> lines) async {
    var count = 0;
    for (final line in lines) {
      if (await _store.hasFile(line, _whole)) count++;
    }
    return count;
  }

  // The first message that is not all here.
  Future<(int, MailSummary)?> _next(String account) async {
    for (var looks = 1; ; looks++) {
      // After a start this goes through thousands; the screen comes first.
      if (looks % 50 == 0) await Future<void>.delayed(Duration.zero);
      final wanted = _wanted[account];
      if (wanted == null || !wanted.moveNext()) return null;
      final (_, line) = wanted.current;
      if (_settled.contains(line.key)) continue;
      if (_later[line.key]?.isAfter(now()) ?? false) continue;
      final found = wanted.current;
      if (!await _store.hasFile(line, _whole)) return found;
      _settled.add(line.key);
    }
  }

  String get _today => '${now()}'.substring(0, 10);

  Future<int> _spent(String account) async =>
      switch (await _store.note(account, 'spent')) {
        {'day': final String day, 'bytes': final int bytes}
            when day == _today =>
          bytes,
        _ => 0,
      };

  Future<void> _count(String account, int bytes) async => await _store.keepNote(
    account,
    'spent',
    {'day': _today, 'bytes': await _spent(account) + bytes},
  );

  Future<bool> _hasRoom(String account) async =>
      await _spent(account) < bytesPerDay && await bulk();

  Future<void> _complete(MailSummary line, MailBackend mail) async {
    final stay = _stay(line.account);
    // The account may be removed at any time.
    bool stays() => stay == _stays[line.account];
    final message = await _message(line, () => mail);
    for (var index = 0; index < message.attachments.length; index++) {
      if (!stays()) return;
      if (await _store.hasFile(line, _fileName(index))) continue;
      await _file(line, index, () => mail);
    }
    var all = true;
    for (final source in await webPictures(message)) {
      if (!stays()) return;
      if (await _store.hasFile(line, _pictureName(source))) continue;
      try {
        await picture(line, source, () => web(source));
      } on Object {
        all = false;
      }
    }
    if (!stays()) return;
    final done = all || await _store.hasFile(line, _tried);
    await _store.keepFile(line, done ? _whole : _tried, Uint8List(0));
  }

  /// Deletes all messages of [account] but those behind [lines].
  Future<void> prune(String account, List<MailSummary> lines) {
    final keys = {for (final line in lines) line.key};
    _settled.removeWhere((key) => key.$1 == account && !keys.contains(key));
    return _store.prune(account, lines);
  }

  /// Deletes everything of [account].
  Future<void> forget(String account) {
    _stays.remove(account);
    _wanted.remove(account);
    _rests.remove(account);
    _later.removeWhere((key, _) => key.$1 == account);
    _settled.removeWhere((key) => key.$1 == account);
    return _store.forget(account);
  }
}
