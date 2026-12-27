import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';

/// Asks the server for one page of a folder.
typedef FetchPage = Future<List<MailSummary>> Function(int page);

// So many pages are read at once to find out what is new; whatever is older
// than that comes back page by page.
const _pagesOfNews = 5;

/// What is loaded of one folder of one account.
class Feed {
  /// Starts with what this device [kept], if anything.
  new(this.folder, [SavedList? kept])
    : _lines = kept?.lines ?? [],
      more = kept?.more ?? true {
    _pages = _lines.length ~/ pageSize;
  }

  /// The folder.
  final Folder folder;

  /// Whether the server has older messages.
  bool more;

  /// Runs while the server is asked.
  Future<void>? loading;

  /// Why the server gave no list, if so.
  String? problem;

  List<MailSummary> _lines;
  late int _pages;

  // Whether the server was asked since the app was started.
  bool _fresh = false;

  /// The messages, newest first.
  List<MailSummary> get lines => _lines;

  set lines(List<MailSummary> lines) {
    _lines = [...lines]..sort((a, b) => b.date.compareTo(a.date));
    // Not counted while loading: when messages leave, the rest moves up, and
    // the last page has to be asked for again.
    _pages = _lines.length ~/ pageSize;
  }

  /// Gets the newest messages with [fetch].
  Future<void> refresh(FetchPage fetch) async {
    final known = {for (final line in lines) line.id};
    // What was kept may have changed on another device since.
    final again = _fresh ? 1 : _pages;
    final news = <String, MailSummary>{};
    var full = true;
    var meets = known.isEmpty;
    for (
      var page = 0;
      full && (page == 0 || page < again || !meets && page < _pagesOfNews);
      page++
    ) {
      final found = await fetch(page);
      full = found.length == pageSize;
      meets = meets || found.any((line) => known.contains(line.id));
      for (final line in found) {
        news.putIfAbsent(line.id, () => line);
      }
    }
    final oldest = full ? news.values.last.date : null;
    _fresh = true;
    more = full && (!meets || _pages == 0 || more);
    lines = [
      ...news.values,
      // Without a common line there may be others in between.
      if (oldest != null && meets)
        for (final line in lines)
          if (!news.containsKey(line.id) && line.date.isBefore(oldest)) line,
    ];
  }

  /// Gets the next older page with [fetch].
  Future<void> older(FetchPage fetch) async {
    if (!more) return;
    final page = _pages;
    final found = await fetch(page);
    // New mail pushes known messages onto the next page.
    final ids = {for (final line in lines) line.id};
    lines = [
      ...lines,
      for (final line in found)
        if (!ids.contains(line.id)) line,
    ];
    more = found.length == pageSize;
    _pages = page + 1;
  }
}
