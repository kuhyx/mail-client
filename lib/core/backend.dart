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

  /// Moves the message to the trash, where the service keeps it for a while.
  Future<void> delete(String id);

  /// Fetches one file of the message; [index] counts its attachment names.
  Future<AttachedFile> attachment(String id, int index);

  /// Sends [draft] from this account.
  Future<void> send(Draft draft);
}
