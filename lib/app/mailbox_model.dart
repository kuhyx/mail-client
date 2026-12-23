import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/services.dart';

// What is loaded of one folder of one account.
class _Feed {
  new(this.folder);

  final Folder folder;
  List<MailSummary> lines = [];
  int pages = 0;
  bool more = true;
  Future<void>? loading;
  String? problem;
}

/// What came of moving messages: how many moved, what went wrong, and how to
/// move them back, if the service can.
typedef Moved = ({int count, String? problem, Future<void> Function()? undo});

/// The state behind the screens: accounts and their messages, merged.
class MailboxModel extends ChangeNotifier {
  /// Reads the accounts from [services] in [start].
  new(this.services);

  /// Accounts and ways to open them.
  final Services services;

  final _feeds = <(String, Folder), _Feed>{};
  final _backends = <String, MailBackend>{};

  // On their way to another place, by [MailSummary.key].
  final _moving = <(String, String)>{};

  // Moved away. A list that was on its way at that time
  // still holds them.
  final _gone = <(String, String)>{};
  Future<void>? _reading;
  bool _closed = false;

  /// The configured accounts.
  List<Account> accounts = [];

  /// Whether [accounts] has been read.
  bool ready = false;

  /// Why the accounts cannot be read, if so.
  String? storeProblem;

  /// The folder on screen.
  Folder folder = Folder.inbox;

  /// The one account on screen, or null for all.
  String? only;

  Iterable<(String, _Feed)> get _shown => [
    for (final account in accounts)
      if (only == null || only == account.email)
        (
          account.email,
          _feeds.putIfAbsent((account.email, folder), () => _Feed(folder)),
        ),
  ];

  /// Whether messages are on their way.
  bool get loading => _shown.any((entry) => entry.$2.loading != null);

  /// Failures by account.
  Map<String, String> get problems => {
    for (final (email, feed) in _shown) email: ?feed.problem,
  };

  /// Whether [more] can bring older messages.
  bool get hasMore => _shown.any((e) => e.$2.more && e.$2.lines.isNotEmpty);

  /// The messages on screen, newest first.
  ///
  /// Accounts reach back differently far, so the list stops where the first
  /// of them has more to load; otherwise older pages would fill in above.
  List<MailSummary> get messages {
    DateTime? limit;
    for (final (_, feed) in _shown) {
      if (!feed.more || feed.lines.isEmpty) continue;
      final oldest = feed.lines.last.date;
      if (limit == null || oldest.isAfter(limit)) limit = oldest;
    }
    return [
      for (final (_, feed) in _shown)
        for (final line in feed.lines)
          if (!_moving.contains(line.key) &&
              (limit == null || !line.date.isBefore(limit)))
            line,
    ]..sort((a, b) => b.date.compareTo(a.date));
  }

  /// Reads the accounts and the newest messages.
  ///
  /// Also for coming back to the screen: accounts may have arrived from the
  /// PC, or changed on the command line.
  Future<void> start() async {
    await (_reading ??= _readAccounts().whenComplete(() => _reading = null));
    await refresh();
  }

  Future<void> _readAccounts() async {
    try {
      for (final account in await services.takeHandover()) {
        _forget(account.email);
      }
      accounts = await services.accounts.load();
      if (accounts.every((account) => account.email != only)) only = null;
      storeProblem = null;
    } on Object catch (error) {
      storeProblem = problemText(error);
    }
    ready = true;
    _changed();
  }

  /// Fetches the newest messages of what is on screen.
  Future<void> refresh() => _load((email, feed) async {
    final fresh = await _backend(email).list(feed.folder);
    final full = fresh.length == pageSize;
    final ids = {for (final line in fresh) line.id};
    feed
      ..more = full && (feed.pages == 0 || feed.more)
      ..lines = _sorted([
        ...fresh,
        if (full)
          for (final line in feed.lines)
            if (!ids.contains(line.id) && line.date.isBefore(fresh.last.date))
              line,
      ]);
    // Not simply 1: a message may have been deleted meanwhile.
    if (feed.pages == 0) feed.pages = feed.lines.length ~/ pageSize;
  });

  /// Fetches the next older page of what is on screen.
  Future<void> more() => _load((email, feed) async {
    if (!feed.more) return;
    final older = await _backend(email).list(feed.folder, page: feed.pages);
    // New mail pushes known messages onto the next page.
    final ids = {for (final line in feed.lines) line.id};
    feed
      ..pages += 1
      ..more = older.length == pageSize
      ..lines = _sorted([
        ...feed.lines,
        for (final line in older)
          if (!ids.contains(line.id)) line,
      ]);
  });

  Future<void> _load(Future<void> Function(String, _Feed) fetch) async {
    final waiting = [
      for (final (email, feed) in _shown)
        if (feed.loading == null) feed.loading = _loadOne(email, feed, fetch),
    ];
    _changed();
    await Future.wait(waiting);
  }

  Future<void> _loadOne(
    String email,
    _Feed feed,
    Future<void> Function(String, _Feed) fetch,
  ) async {
    try {
      await fetch(email, feed);
      feed.problem = null;
    } on Object catch (error) {
      feed.problem = problemText(error);
    }
    feed.loading = null;
    // Lists from now on are right, also about a message that was restored.
    if (_feeds.values.every((feed) => feed.loading == null)) _gone.clear();
    _changed();
  }

  List<MailSummary> _sorted(List<MailSummary> lines) => lines
    ..removeWhere((line) => _gone.contains(line.key))
    ..sort((a, b) => b.date.compareTo(a.date));

  // Kept open: a Proton mailbox remembers its unlocked keys.
  MailBackend _backend(String email) => _backends[email] ??= services.open(
    accounts.firstWhere((account) => account.email == email),
  );

  /// Puts [folder] of the account [only], or of all, on screen.
  Future<void> show(Folder folder, {String? only}) {
    this.folder = folder;
    this.only = only;
    return refresh();
  }

  /// Fetches a whole message and marks it as read.
  Future<MailMessage> open(MailSummary line) async {
    final message = await _backend(line.account).read(line.id);
    if (line.unread) unawaited(_markRead(line));
    return message;
  }

  Future<void> _markRead(MailSummary line) async {
    try {
      await _backend(line.account).markRead(line.id);
    } on Object {
      return; // It stays bold, and the next opening tries again.
    }
    for (final feed in _feeds.values) {
      feed.lines = [
        for (final other in feed.lines)
          if (other.account == line.account && other.id == line.id)
            other.asRead()
          else
            other,
      ];
    }
    _changed();
  }

  /// Moves [lines] out of the folder on screen to [place].
  ///
  /// They leave the list at once, and come back when it fails.
  Future<Moved> move(List<MailSummary> lines, Place place) async {
    final origin = Place.values.byName(folder.name);
    final keys = {for (final line in lines) line.key};
    _moving.addAll(keys);
    _changed();
    final there = <String, List<String>>{};
    final problems = <String>[];
    var count = 0;
    Future<void> moveOf(String email) async {
      final ids = [
        for (final line in lines)
          if (line.account == email) line.id,
      ];
      try {
        final moved = await _backend(email).move(ids, place);
        if (moved.isNotEmpty) there[email] = moved;
        count += ids.length;
        _gone.addAll([for (final id in ids) (email, id)]);
      } on Object catch (error) {
        problems.add(problemText(error));
      }
    }

    await Future.wait({for (final line in lines) line.account}.map(moveOf));
    for (final feed in _feeds.values) {
      final before = feed.lines.length;
      feed.lines = _sorted([...feed.lines]);
      if (feed.lines.length == before) continue;
      // The rest moves up, so the last page has to be asked for again.
      feed.pages = feed.lines.length ~/ pageSize;
    }
    _moving.removeAll(keys);
    _changed();
    unawaited(_refetch());
    return (
      count: count,
      problem: problems.isEmpty ? null : problems.join(' '),
      undo: there.isEmpty ? null : () => _moveBack(there, origin, keys),
    );
  }

  Future<void> _moveBack(
    Map<String, List<String>> there,
    Place origin,
    Set<(String, String)> keys,
  ) async {
    try {
      await Future.wait([
        for (final MapEntry(key: email, value: ids) in there.entries)
          _backend(email).move(ids, origin),
      ]);
    } finally {
      _gone.removeAll(keys);
      await _refetch();
    }
  }

  // Lists on their way are out of date, and refresh() would settle for them.
  Future<void> _refetch() async {
    await Future.wait([for (final (_, feed) in _shown) ?feed.loading]);
    await refresh();
  }

  /// Fetches one file of the message [line]; [index] counts its names.
  Future<AttachedFile> attachment(MailSummary line, int index) =>
      _backend(line.account).attachment(line.id, index);

  /// Sends [draft] from the account [email].
  Future<void> send(String email, Draft draft) => _backend(email).send(draft);

  /// Takes over an account that was just stored.
  Future<void> added(Account account) {
    _forget(account.email);
    accounts = [...accounts, account];
    return refresh();
  }

  /// Forgets the account [email].
  Future<void> remove(String email) async {
    await services.accounts.remove(email);
    _forget(email);
    if (only == email) only = null;
    _changed();
  }

  void _forget(String email) {
    accounts = [
      for (final account in accounts)
        if (account.email != email) account,
    ];
    _backends.remove(email);
    _feeds.removeWhere((key, _) => key.$1 == email);
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
