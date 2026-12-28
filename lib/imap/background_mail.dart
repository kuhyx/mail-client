import 'dart:isolate';

import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/imap/imap_backend.dart';

typedef _Order = (SendPort, Future<Object?> Function(MailBackend mail));

/// A Gmail mailbox in an isolate of its own: taking a mail with large files
/// apart would halt the screen for seconds on a phone.
class BackgroundMail implements MailBackend {
  new _(this._orders);

  final SendPort _orders;

  /// Lends the mailbox that [open] makes to [work], and closes it after that.
  static Future<T> use<T>(
    ImapBackend Function() open,
    Future<T> Function(MailBackend mail) work,
  ) async {
    final hello = ReceivePort();
    final isolate = await Isolate.spawn(_serve, (hello.sendPort, open));
    final mail = BackgroundMail._(await hello.first as SendPort);
    try {
      return await work(mail);
    } finally {
      await mail._ask((mail) => (mail as ImapBackend).close());
      isolate.kill();
    }
  }

  static void _serve((SendPort, ImapBackend Function()) start) {
    final (hello, open) = start;
    final mail = open();
    final orders = ReceivePort();
    hello.send(orders.sendPort);
    orders.listen((order) async {
      final (answer, work) = order as _Order;
      try {
        answer.send((await work(mail), null));
      } on Object catch (error) {
        answer.send((null, error));
      }
    });
  }

  // [work] must not mention this object: it goes to the other isolate.
  Future<T> _ask<T>(Future<T> Function(MailBackend mail) work) async {
    final answer = ReceivePort();
    _orders.send((answer.sendPort, work));
    final (result, error) = await answer.first as (Object?, Object?);
    if (error != null) Error.throwWithStackTrace(error, StackTrace.current);
    return result as T;
  }

  @override
  Future<List<MailSummary>> list(Folder folder, {int page = 0}) =>
      _ask((mail) => mail.list(folder, page: page));

  @override
  Future<MailMessage> read(String id) => _ask((mail) => mail.read(id));

  @override
  Future<void> markRead(String id) => _ask((mail) => mail.markRead(id));

  @override
  Future<void> star(List<String> ids, {required bool on}) =>
      _ask((mail) => mail.star(ids, on: on));

  @override
  Future<List<String>> move(List<String> ids, Place place) =>
      _ask((mail) => mail.move(ids, place));

  @override
  Future<AttachedFile> attachment(String id, int index) =>
      _ask((mail) => mail.attachment(id, index));

  @override
  Future<T> inOneGo<T>(Future<T> Function(MailBackend mail) work) => work(this);

  @override
  Future<void> send(Draft draft) => _ask((mail) => mail.send(draft));
}
