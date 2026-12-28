import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_client/app/analyst.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/collector.dart';
import 'package:mail_client/core/feed.dart';
import 'package:mail_client/core/merged.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/outbox.dart';
import 'package:mail_client/core/saved_mail.dart';
import 'package:mail_client/core/services.dart';

/// What came of moving messages: how many moved, how many will once there is a
/// connection, what went wrong, and how to move them back, if the service can.
/// That tells whether they are back; if not, it waits for a connection.
typedef Moved = ({
  int count,
  int waiting,
  String? problem,
  Future<bool> Function()? undo,
});

/// The state behind the screens: accounts and their messages, merged.
class MailboxModel extends ChangeNotifier {
  /// Reads the accounts from [services] in [start].
  new(this.services);

  /// Accounts and ways to open them.
  final Services services;

  /// Claude, where there is one.
  late final Analyst? analyst = switch (services.claude) {
    final claude? => Analyst(claude),
    _ => null,
  };

  final _feeds = <(String, Folder), Feed>{};
  final _backends = <String, MailBackend>{};
  late final _saved = SavedMail(
    services.store,
    _backend,
    bulk: services.bulk,
    web: services.web,
  );
  late final _collector = Collector(
    services.store,
    _saved,
    feed: (email, folder) => _feeds[(email, folder)],
    mail: _backend,
    onNews: _news,
  );
  late final _outbox = Outbox(
    services.store,
    _backend,
    onDone: _done,
    onNews: _changed,
  );

  // Whoever made these is still waiting to hear what came of them.
  final _watched = <Change>{};

  // Moved away, by the folder they left. A list that was on its way at that
  // time still holds them.
  final _gone = <(Folder, (String, String))>{};
  Future<void>? _reading;
  bool _closed = false;
  late final Future<void> _alone = services.lock.hold();

  // Kept until something changes: every drawing of the screen asks for them.
  List<MailSummary>? _messages;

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

  Iterable<(String, Feed)> get _shown => [
    for (final account in accounts)
      if (only == null || only == account.email)
        (
          account.email,
          _feeds.putIfAbsent((account.email, folder), () => Feed(folder)),
        ),
  ];

  /// Whether messages are on their way.
  bool get loading => _shown.any((entry) => entry.$2.loading != null);

  /// Failures by account.
  Map<String, String> get problems => {
    for (final (email, feed) in _shown) email: ?feed.problem,
  };

  /// Whether a server could not be reached, so that saved mail is shown.
  bool get offline => _shown.any((e) => _outbox.offline.contains(e.$1));

  /// What waits for a connection, or for a decision of the user, oldest first.
  List<Change> get waiting => [
    for (final change in _outbox.waiting)
      if (change is! ReadChange &&
          !_watched.contains(change) &&
          (change.problem != null || _outbox.offline.contains(change.account)))
        change,
  ];

  /// Whether [more] can bring older messages.
  bool get hasMore => _shown.any((e) => e.$2.more && e.$2.lines.isNotEmpty);

  /// The messages on screen, newest first.
  List<MailSummary> get messages =>
      _messages ??= mergedMessages(_shown, _outbox.waiting);

  /// [line] as it is on screen now, or as it was when it is not there.
  MailSummary latest(MailSummary line) =>
      messages.where((other) => other.same == line.same).firstOrNull ?? line;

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
      await _alone;
      for (final account in await services.takeHandover()) {
        _forget(account.email);
      }
      final found = await services.accounts.load();
      await Future.wait([for (final account in found) _restore(account.email)]);
      // The command line removes accounts too.
      for (final Account(:email) in accounts) {
        if (found.every((account) => account.email != email)) _drop(email);
      }
      accounts = found;
      if (accounts.every((account) => account.email != only)) only = null;
      storeProblem = null;
    } on Object catch (error) {
      storeProblem = problemText(error);
    }
    ready = true;
    _changed();
  }

  // Puts back what this device kept of the account [email].
  Future<void> _restore(String email) async {
    await _outbox.restore(email);
    for (final folder in Folder.values) {
      if (_feeds.containsKey((email, folder))) continue;
      final kept = await services.store.list(email, folder);
      _feeds[(email, folder)] = Feed(folder, kept);
    }
  }

  /// Fetches the newest messages of what is on screen.
  Future<void> refresh() => _load((feed, fetch) => feed.refresh(fetch));

  /// Fetches the next older page of what is on screen.
  Future<void> more() => _load((feed, fetch) => feed.older(fetch));

  Future<void> _load(Future<void> Function(Feed, FetchPage) work) async {
    final waiting = [
      for (final (email, feed) in _shown)
        if (feed.loading == null) feed.loading = _loadOne(email, feed, work),
    ];
    _changed();
    await Future.wait(waiting);
    // Those on screen are looked after as soon as their list is there.
    for (final Account(:email) in accounts) {
      if (only != null && only != email) unawaited(_collector.collect(email));
    }
  }

  Future<void> _loadOne(
    String email,
    Feed feed,
    Future<void> Function(Feed, FetchPage) work,
  ) async {
    try {
      await work(feed, (page) => _backend(email).list(feed.folder, page: page));
      if (_gone.isNotEmpty) feed.lines = _here(feed);
      feed.problem = null;
      unawaited(_collector.keep(email, feed));
      unawaited(_outbox.online(email));
      unawaited(_collector.collect(email));
    } on OfflineException {
      feed.problem = null;
      _outbox.offline.add(email);
    } on Object catch (error) {
      feed.problem = problemText(error);
    }
    feed.loading = null;
    _news();
  }

  // Lists have changed.
  void _news() {
    if (_gone.isNotEmpty) {
      for (final feed in _feeds.values) {
        feed.lines = _here(feed);
      }
    }
    // Lists from now on are right, also about a message that was restored.
    if (!_collector.looking &&
        _feeds.values.every((feed) => feed.loading == null)) {
      _gone.clear();
    }
    _changed();
  }

  /// Gets all mail to this device, as far as that is possible now.
  Future<void> collect() async {
    await finish();
    await Future.wait([
      for (final account in accounts) _collector.collect(account.email),
    ]);
  }

  /// Tries again what found no connection.
  Future<void> retry() async {
    final away = [
      for (final account in accounts)
        if (_outbox.offline.contains(account.email)) account.email,
    ];
    if (away.isEmpty) return;
    await Future.wait(away.map(_outbox.drain));
    await refresh();
  }

  /// Makes all that waits, as far as there is a connection; whether some of
  /// it still waits for one.
  Future<bool> finish() async {
    await start();
    await Future.wait([
      for (final account in accounts) _outbox.drain(account.email),
    ]);
    return _outbox.waiting.any((change) => change.problem == null);
  }

  List<MailSummary> _here(Feed feed) => [
    for (final line in feed.lines)
      if (!_gone.contains((feed.folder, line.same))) line,
  ];

  // Kept open: a Proton mailbox remembers its unlocked keys.
  MailBackend _backend(String email) => _backends[email] ??= services.open(
    accounts.firstWhere((account) => account.email == email),
  );

  /// Puts [folder] of the account [only], or of all, on screen.
  Future<void> show(Folder folder, {String? only}) {
    this.folder = folder;
    this.only = only;
    if (!wholeFolders.contains(folder)) {
      for (final (_, feed) in _shown) {
        feed.restart();
      }
    }
    return refresh();
  }

  /// Fetches a whole message and marks it as read.
  Future<MailMessage> open(MailSummary line) async {
    final message = await _saved.message(line);
    // Whether that is noted or not is no reason to bother anybody.
    if (line.unread) _outbox.add(ReadChange(line)).ignore();
    return message;
  }

  // The server made [change].
  void _done(Change change) {
    if (change is MoveChange) {
      for (final folder in Folder.values) {
        final these = [for (final line in change.lines) (folder, line.same)];
        change.leaves(folder) ? _gone.addAll(these) : _gone.removeAll(these);
      }
    }
    _collector.apply(change);
    // A star needs no new list, but one on its way does not have it yet.
    if (change is MoveChange || change is StarChange && loading) {
      unawaited(_refetch());
    }
  }

  // Makes [change] while the user looks on. When it is refused they are told
  // here and now, with the result, so it need not be kept.
  Future<String?> _attempt(Change change) async {
    _watched.add(change);
    try {
      await _outbox.add(change);
      final problem = change.problem;
      if (problem != null) await _outbox.cancel(change);
      return problem;
    } on Object catch (error) {
      return problemText(error);
    } finally {
      _watched.remove(change);
      _changed();
    }
  }

  // One list for each account.
  static Iterable<List<MailSummary>> _byAccount(List<MailSummary> lines) => [
    for (final email in {for (final line in lines) line.account})
      [
        for (final line in lines)
          if (line.account == email) line,
      ],
  ];

  /// Gives [lines] a star, or takes it from them; says what went wrong, if so.
  Future<String?> star(List<MailSummary> lines, {required bool on}) async =>
      _join(
        await Future.wait([
          for (final these in _byAccount(lines))
            _attempt(StarChange(these, on: on)),
        ]),
      );

  /// Moves [lines] out of the folder on screen to [place].
  ///
  /// They leave the list at once, and come back when it fails.
  Future<Moved> move(List<MailSummary> lines, Place place) async {
    // Starred mail is in some other folder; nobody told which one.
    final origin = Place.values.asNameMap()[folder.name];
    final moves = [
      for (final these in _byAccount(lines)) MoveChange(these, place),
    ];
    final problems = await Future.wait(moves.map(_attempt));
    final made = [
      for (final (index, move) in moves.indexed)
        if (problems[index] == null) move,
    ];
    int count({required bool done}) => made
        .where((move) => move.done == done)
        .fold(0, (sum, move) => sum + move.lines.length);
    return (
      count: count(done: true),
      waiting: count(done: false),
      problem: _join(problems),
      undo:
          origin == null ||
              made.every((move) => move.done && move.there.isEmpty)
          ? null
          : () => _moveBack(made, origin),
    );
  }

  static String? _join(List<String?> problems) =>
      problems.nonNulls.isEmpty ? null : problems.nonNulls.join(' ');

  Future<bool> _moveBack(List<MoveChange> moves, Place origin) async {
    var back = true;
    Future<String?> one(MoveChange move) async {
      if (await _outbox.cancel(move) || move.there.isEmpty) return null;
      final change = MoveChange.back(move, origin);
      final problem = await _attempt(change);
      back = back && change.done;
      return problem;
    }

    final problem = _join(await Future.wait(moves.map(one)));
    if (problem != null) throw MailException(problem);
    return back;
  }

  /// Gives up a change that waits; false when it was too late for that.
  Future<bool> cancel(Change change) => _outbox.cancel(change);

  /// Makes a change in spite of its problem.
  Future<void> insist(Change change) => _outbox.retry(change);

  // Lists on their way are out of date, and refresh() would settle for them.
  Future<void> _refetch() async {
    await Future.wait([for (final (_, feed) in _shown) ?feed.loading]);
    await refresh();
  }

  /// Fetches one file of the message [line]; [index] counts its names.
  Future<AttachedFile> attachment(MailSummary line, int index) =>
      _saved.file(line, index);

  /// The picture at [source] on the web, which the message [line] shows;
  /// [fetch] gets it when it is not on this device. Asking for one tells the
  /// sender that somebody reads the mail, so spam gets none.
  Future<Uint8List> picture(
    MailSummary line,
    Uri source,
    Future<Uint8List> Function() fetch,
  ) async => folder == Folder.spam
      ? throw const MailException('Spam shows no pictures from the web.')
      : await _saved.picture(line, source, fetch);

  /// Sends [draft] from the account [email]; false when it goes out later,
  /// once there is a connection.
  Future<bool> send(String email, Draft draft) async {
    final change = SendChange(email, draft);
    final problem = await _attempt(change);
    if (problem != null) throw MailException(problem);
    return change.done;
  }

  /// Takes over an account that was just stored.
  Future<void> added(Account account) async {
    _forget(account.email);
    await _restore(account.email);
    accounts = [...accounts, account];
    await refresh();
  }

  /// Forgets the account [email], also what waits for a connection.
  Future<void> remove(String email) async {
    await services.accounts.remove(email);
    _drop(email);
    if (only == email) only = null;
    _changed();
    await _saved.forget(email);
  }

  void _drop(String email) {
    _forget(email);
    _outbox.forget(email);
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
    _messages = null;
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    analyst?.dispose();
    super.dispose();
  }
}
