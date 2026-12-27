import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';

/// Messages and their files: from this device, or else from the server and
/// kept on this device from then on.
class SavedMail {
  /// Keeps in the store what the mailboxes hand out.
  new(this._store, this._backend);

  final MailStore _store;
  final MailBackend Function(String email) _backend;

  final _messages = <(String, String), Future<MailMessage>>{};
  final _files = <(String, String, int), Future<AttachedFile>>{};

  // What [download] should get, by account, while it runs.
  final _wanted = <String, List<MailSummary>>{};

  // What it need not look at again: it is here, or cannot be had.
  final _settled = <(String, String)>{};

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
      _once(_messages, line.key, () async {
        final kept = await _store.message(line);
        if (kept != null) return kept;
        final stay = _stay(line.account);
        final message = await _backend(line.account).read(line.id);
        if (stay == _stays[line.account]) {
          await _store.keepMessage(line, message);
        }
        return message;
      });

  static String _fileName(int index) => 'file-$index';

  /// One file of the message [line]; [index] counts its attachments.
  Future<AttachedFile> file(MailSummary line, int index) =>
      _once(_files, (line.account, line.id, index), () async {
        final kept = await _store.file(line, _fileName(index));
        if (kept != null) {
          final names = (await message(line)).attachments;
          return AttachedFile(names[index].name, kept);
        }
        final stay = _stay(line.account);
        final file = await _backend(line.account).attachment(line.id, index);
        if (stay == _stays[line.account]) {
          await _store.keepFile(line, _fileName(index), file.bytes);
        }
        return file;
      });

  /// The picture at [source] on the web, which the message [line] shows;
  /// [fetch] gets it when it is not here.
  Future<Uint8List> picture(
    MailSummary line,
    Uri source,
    Future<Uint8List> Function() fetch,
  ) async {
    final name = 'picture-${sha1.convert(utf8.encode('$source'))}';
    final kept = await _store.file(line, name);
    if (kept != null) return kept;
    final stay = _stay(line.account);
    final bytes = await fetch();
    if (stay == _stays[line.account]) {
      await _store.keepFile(line, name, bytes);
    }
    return bytes;
  }

  /// Gets the messages behind [lines] with all their files, one after the
  /// other, until there is no connection.
  ///
  /// Pictures on the web are left out: fetching them tells the sender that
  /// the mail was opened.
  Future<void> download(String account, List<MailSummary> lines) async {
    final running = _wanted.containsKey(account);
    _wanted[account] = lines;
    if (running) return;
    try {
      var line = _next(account);
      while (line != null) {
        await _complete(line);
        _settled.add(line.key);
        line = _next(account);
      }
    } on OfflineException {
      return;
    } finally {
      _wanted.remove(account);
    }
  }

  MailSummary? _next(String account) => _wanted[account]
      ?.where((line) => !_settled.contains(line.key))
      .firstOrNull;

  Future<void> _complete(MailSummary line) async {
    try {
      final files = (await message(line)).attachments.length;
      for (var index = 0; index < files; index++) {
        if (await _store.hasFile(line, _fileName(index))) continue;
        await file(line, index);
      }
    } on OfflineException {
      rethrow;
    } on Object {
      return; // Whoever opens it is told why.
    }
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
    _settled.removeWhere((key) => key.$1 == account);
    return _store.forget(account);
  }
}
