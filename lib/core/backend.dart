import 'package:mail_client/core/models.dart';

/// How many messages one page of a list holds.
const pageSize = 30;

/// One mailbox, whatever service it lives on.
///
/// Every method throws a [MailException] when the user can do something about
/// the failure.
abstract interface class MailBackend {
  /// One [page] of [folder], newest first. Page 0 is the newest.
  Future<List<MailSummary>> list(Folder folder, {int page = 0});

  /// The whole message. Does not mark it as read.
  Future<MailMessage> read(String id);

  /// Marks the message as read on the server.
  Future<void> markRead(String id);

  /// Gives the messages a star, or takes it from them.
  Future<void> star(List<String> ids, {required bool on});

  /// Moves messages to [place] and returns their ids there, to move them back.
  ///
  /// Empty when the service does not tell the ids.
  Future<List<String>> move(List<String> ids, Place place);

  /// Fetches one file of the message; [index] counts its attachment names.
  Future<AttachedFile> attachment(String id, int index);

  /// Has [work] make many calls, one after the other, with the least trouble
  /// for the service and for whoever uses this mailbox meanwhile.
  Future<T> inOneGo<T>(Future<T> Function(MailBackend mail) work);

  /// Sends [draft] from this account.
  Future<void> send(Draft draft);
}
