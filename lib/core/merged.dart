import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/feed.dart';
import 'package:mail_client/core/models.dart';

/// The messages of the [shown] feeds, each with its account, newest first.
///
/// Accounts reach back differently far, so the list stops where the first
/// of them has more to load; otherwise older pages would fill in above.
/// The servers may not know yet what is [waiting]; it shows all the same.
List<MailSummary> mergedMessages(
  Iterable<(String, Feed)> shown,
  Iterable<Change> waiting,
) {
  DateTime? limit;
  for (final (_, feed) in shown) {
    if (!feed.more || feed.lines.isEmpty) continue;
    final dates = feed.lines.map((line) => line.date);
    final oldest = dates.reduce((a, b) => a.isBefore(b) ? a : b);
    if (limit == null || oldest.isAfter(limit)) limit = oldest;
  }
  return [
    for (final (email, feed) in shown)
      for (final line in _expected(email, feed, waiting))
        if (limit == null || !line.date.isBefore(limit)) line,
  ]..sort((a, b) => b.date.compareTo(a.date));
}

// The lines of [feed] as they will be.
List<MailSummary> _expected(String email, Feed feed, Iterable<Change> waiting) {
  final expected = Feed(feed.folder, (lines: feed.lines, more: feed.more));
  for (final change in waiting) {
    if (change.account == email && change.problem == null) {
      expected.apply(change);
    }
  }
  return expected.lines;
}
