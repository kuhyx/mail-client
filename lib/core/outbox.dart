import 'dart:async';

import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/services.dart';

/// Brings changes to the servers, those of one account in the order they were
/// made, and keeps them until then.
class Outbox {
  /// `onDone` hears of every change a server made, `onNews` of anything else
  /// that is different now.
  new(
    this._store,
    this._backend, {
    required this._onDone,
    required this._onNews,
  });

  final MailStore _store;
  final MailBackend Function(String email) _backend;
  final void Function(Change change) _onDone;
  final void Function() _onNews;

  final _queues = <String, List<Change>>{};
  final _running = <String, Future<void>>{};

  /// The accounts whose server could not be reached the last time.
  final offline = <String>{};

  /// What the servers do not know yet.
  List<Change> get waiting => [for (final queue in _queues.values) ...queue];

  /// Takes up what [account] left behind when the app was closed.
  Future<void> restore(String account) async {
    if (_queues.containsKey(account)) return;
    final queue = _queues[account] = [];
    final kept = await _store.changes(account);
    for (final change in kept) {
      if (change is SendChange && change.started) {
        change.problem ??=
            'The app was closed while it sent this mail. $lookIntoSent';
      }
    }
    queue.insertAll(0, kept);
  }

  /// Keeps [change] and makes it.
  ///
  /// Afterwards it is done, or has a problem, or waits for a connection. When
  /// there was none the last time, this does not wait for another try.
  Future<void> add(Change change) async {
    final queue = (_queues[change.account] ??= [])..add(change);
    _onNews();
    try {
      await _store.keepChange(change);
    } on Object {
      queue.remove(change);
      _onNews();
      rethrow;
    }
    final attempt = drain(change.account);
    if (!offline.contains(change.account)) await attempt;
  }

  /// The server of [account] answered: makes the changes that waited for it.
  Future<void> online(String account) {
    offline.remove(account);
    return drain(account);
  }

  /// Makes the changes of [account], as far as there is a connection.
  Future<void> drain(String account) => _running[account] ??= _drain(account);

  Future<void> _drain(String account) async {
    // Lets [drain] note that this runs, before it can be over.
    await Future<void>.value();
    try {
      var change = _next(account);
      while (change != null) {
        await _attempt(change);
        offline.remove(account);
        change = _next(account);
      }
    } on OfflineException {
      offline.add(account);
    } finally {
      // No gap after the last look for work: what is added now runs anew.
      unawaited(_running.remove(account));
      _onNews();
    }
  }

  Change? _next(String account) =>
      _queues[account]?.where((change) => change.problem == null).firstOrNull;

  Future<void> _attempt(Change change) async {
    try {
      await _make(change);
      change.done = true;
    } on OfflineException {
      rethrow;
    } on Object catch (error) {
      change.problem = problemText(error);
    }
    // A message that stays unread is no reason to bother anybody.
    if (!change.done && change is! ReadChange) return await _note(change);
    _queues[change.account]?.remove(change);
    if (change.done) _onDone(change);
    _onNews();
    await _store.dropChange(change);
  }

  Future<void> _make(Change change) async {
    final backend = _backend(change.account);
    switch (change) {
      case ReadChange(:final line):
        await backend.markRead(line.id);
      case StarChange(:final lines, :final on):
        await backend.star([for (final line in lines) line.id], on: on);
      case MoveChange(:final ids, :final place):
        change.there = await backend.move(ids, place);
      case SendChange(:final draft):
        change.started = true;
        await _store.keepChange(change);
        try {
          await backend.send(draft);
        } on OfflineException {
          change.started = false;
          await _note(change);
          rethrow;
        }
    }
  }

  // The change itself is safe already, this is only how it stands. It may
  // also be cancelled by now.
  Future<void> _note(Change change) async {
    if (!waiting.contains(change)) return;
    await _store.keepChange(change).onError<Object>((_, _) {});
  }

  /// Gives up [change]; false when it was too late for that.
  Future<bool> cancel(Change change) async {
    // Nobody knows about a change that is on its way.
    while (_next(change.account) == change &&
        _running.containsKey(change.account)) {
      await _running[change.account];
    }
    if (change.done) return false;
    _queues[change.account]?.remove(change);
    _onNews();
    await _store.dropChange(change);
    return true;
  }

  /// Makes [change] in spite of its problem.
  Future<void> retry(Change change) async {
    change.problem = null;
    if (change is SendChange) change.started = false;
    _onNews();
    await _note(change);
    await drain(change.account);
  }

  /// Gives up everything of [account].
  void forget(String account) {
    _queues.remove(account);
    offline.remove(account);
  }
}
