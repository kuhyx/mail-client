import 'dart:math';

import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';

/// Asks the server for one page of a folder.
typedef FetchPage = Future<List<MailSummary>> Function(int page);

// So many pages are read at once to find out what is new; whatever is older
// than that comes back page by page.
const _pagesOfNews = 5;

Set<String> _idsOf(Iterable<MailSummary> lines) => {
  for (final line in lines) line.id,
};

Set<(String, String)> _sameOf(Iterable<MailSummary> lines) => {
  for (final line in lines) line.same,
};

/// What is loaded of one folder of one account.
///
/// A page is a piece of the server's list without holes, so what is missing in
/// the middle of it is gone there too.
class Feed {
  /// Starts with what this device [kept], if anything.
  new(this.folder, [SavedList? kept])
    : lines = kept?.lines ?? [],
      more = kept?.more ?? true;

  /// The clock.
  DateTime Function() now = DateTime.now;

  /// The folder.
  final Folder folder;

  /// Whether the server has older messages.
  bool more;

  /// Runs while the server is asked.
  Future<void>? loading;

  /// Why the server gave no list, if so.
  String? problem;

  /// When the server was last asked for what is new.
  DateTime? checked;

  /// Whether the older pages were compared with the server since the app was
  /// started.
  bool swept = false;

  /// The messages in the order of the server. That is mostly newest first, but
  /// an old message that was moved here lately comes early too.
  List<MailSummary> lines;

  /// Forgets all but the first page. That is for a list nobody compares in the
  /// background: what left the later pages would stay here for good.
  void restart() {
    if (loading != null || lines.length <= pageSize) return;
    lines = [...lines.take(pageSize)];
    more = true;
  }

  /// Gets the newest messages with [fetch].
  Future<void> refresh(FetchPage fetch) async {
    final known = _idsOf(lines);
    final news = <String, MailSummary>{};
    var full = true;
    var meets = known.isEmpty;
    for (
      var page = 0;
      full && (page == 0 || !meets && page < _pagesOfNews);
      page++
    ) {
      final found = await fetch(page);
      full = found.length == pageSize;
      meets = meets || found.any((line) => known.contains(line.id));
      for (final line in found) {
        news.putIfAbsent(line.id, () => line);
      }
    }
    final last = lines.lastIndexWhere((line) => news.containsKey(line.id));
    lines = [
      ...news.values,
      // Without a common line there may be others in between.
      if (full && last >= 0) ...lines.skip(last + 1),
    ];
    more = full && (last < 0 || more);
    checked = now();
  }

  /// Gets the next older page with [fetch].
  Future<void> older(FetchPage fetch) async {
    final before = lines.length;
    // New mail pushes known messages onto the next page, or onto all of it.
    for (
      var page = before ~/ pageSize;
      more && lines.length <= before;
      page++
    ) {
      final found = await fetch(page);
      final ids = _idsOf(lines);
      lines = [
        ...lines,
        for (final line in found)
          if (!ids.contains(line.id)) line,
      ];
      more = found.length == pageSize;
    }
  }

  /// Goes through the pages after the first, for what is missing here and for
  /// what was changed on another device: through the first [pages], or all.
  ///
  /// Runs beside the other methods. [onNews] is called when [lines] changed.
  Future<void> sweep(
    FetchPage fetch, {
    required void Function() onNews,
    int? pages,
  }) async {
    var page = 1;
    var above = _idsOf(lines.take(pageSize));
    var at = above.length;
    var full = more || lines.length >= pageSize;
    while (full && (pages == null || page < pages)) {
      final found = await fetch(page);
      final left = at - _endOf(above);
      if (left > 0) {
        // Messages left meanwhile, so others have moved up a page.
        at -= left;
        page = max(1, page - (left / pageSize).ceil());
        continue;
      }
      full = found.length == pageSize;
      final ids = _idsOf(found);
      // Known lines between the page before and this one are gone, or have
      // moved up onto that page.
      final stay = at < _startOf(ids, at, full: full)
          ? _idsOf(await fetch(page - 1))
          : const <String>{};
      // From here on nobody else changes the lines.
      final before = lines;
      at = _endOf(above);
      final first = _startOf(ids, at, full: full);
      lines = [
        ...before.take(min(at, first)),
        if (at < first)
          for (final line in before.sublist(at, first))
            if (stay.contains(line.id)) line,
        ...found,
        if (full) ...before.skip(max(_endOf(ids), at)),
      ];
      if (!full) more = false;
      if (_differ(before, lines)) onNews();
      above = ids;
      at = _endOf(ids);
      page++;
    }
    swept = true;
  }

  /// Shows what the server did.
  void apply(Change change) {
    switch (change) {
      case ReadChange(line: MailSummary(:final same)):
        lines = [
          for (final line in lines)
            if (line.same == same) line.asRead() else line,
        ];
      case StarChange(lines: final changed, :final on):
        final these = _sameOf(changed);
        final known = _sameOf(lines);
        lines = [
          if (on && folder == Folder.starred)
            for (final line in changed)
              if (!known.contains(line.same)) line.withStar(on: true),
          // Without its star a message stays in this list until the next look
          // at the server, so that a slip can be put right.
          for (final line in lines)
            if (these.contains(line.same)) line.withStar(on: on) else line,
        ];
      case MoveChange(lines: final moved) when change.leaves(folder):
        final gone = _sameOf(moved);
        lines = [
          for (final line in lines)
            if (!gone.contains(line.same)) line,
        ];
      case _:
    }
  }

  // Behind the last of the lines with [ids].
  int _endOf(Set<String> ids) =>
      lines.lastIndexWhere((line) => ids.contains(line.id)) + 1;

  // Where the page with [ids] starts here, if the one before ends at [at].
  // Behind the last page there is nothing.
  int _startOf(Set<String> ids, int at, {required bool full}) {
    final first = lines.indexWhere((line) => ids.contains(line.id));
    if (first >= 0) return first;
    return full ? at : lines.length;
  }

  static bool _differ(List<MailSummary> a, List<MailSummary> b) {
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].unread != b[i].unread ||
          a[i].starred != b[i].starred) {
        return true;
      }
    }
    return false;
  }
}
