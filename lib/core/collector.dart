import 'dart:async';

import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/feed.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/saved_mail.dart';

// How long a list that is not on screen counts as new.
const _fresh = Duration(minutes: 10);

// What another device changed is mostly here; all pages are compared once a
// day.
const _pagesPerStart = 10;

// Writing down a long list takes a while, so not after every page.
const _pagesPerNote = 20;

// A service that refuses to go on is left alone for a while.
const _breather = Duration(minutes: 30);

/// The folders that come to the device as a whole. The others are read page by
/// page, when somebody looks at them.
const List<Folder> wholeFolders = [Folder.inbox, Folder.sent];

// In the notes of an account: the day each folder was compared as a whole.
const _swept = 'swept';

/// Brings whole mailboxes to this device, in the background: first the lists
/// of [wholeFolders], then the messages with their files.
class Collector {
  /// Fills what `feed` returns, which is null for an account that is gone,
  /// from what `mail` opens. `onNews` is called when a list has changed, and
  /// when no more changes are on their way.
  new(
    this._store,
    this._saved, {
    required this._feed,
    required this._mail,
    required this._onNews,
  });

  final MailStore _store;
  final SavedMail _saved;
  final Feed? Function(String email, Folder folder) _feed;
  final MailBackend Function(String email) _mail;
  final void Function() _onNews;

  final _looks = <String, Future<void>>{};
  final _rests = <String, DateTime>{};

  // The messages that were left after deleting the others, as a hash.
  final _pruned = <String, int>{};

  /// Whether lists are on their way.
  bool get looking => _looks.isNotEmpty;

  /// Gets what is missing of the account [email], as far as that is possible
  /// now. Whatever fails is tried again by a later call.
  Future<void> collect(String email) async {
    // New mail does not wait for the end of a long list.
    final first = _download(email);
    await (_looks[email] ??= _look(email).whenComplete(() {
      unawaited(_looks.remove(email));
      _onNews();
    }));
    await _prune(email);
    await _download(email);
    await first;
  }

  /// Writes down the list [feed] of [email].
  Future<void> keep(String email, Feed feed) async {
    // Not when the account was removed meanwhile.
    if (_feed(email, feed.folder) != feed) return;
    final list = (lines: feed.lines, more: feed.more);
    await _store.keepList(email, feed.folder, list);
  }

  /// The server made [change], so the lists can say so from now on.
  void apply(Change change) {
    for (final feed in _feeds(change.account, Folder.values)) {
      feed.apply(change);
      unawaited(keep(change.account, feed));
    }
  }

  /// How many messages the lists of [email] have, and how many of them are
  /// here with all their files.
  Future<Map<String, int>> count(String email) async {
    final lines = _lines(email);
    return {'messages': lines.length, 'here': await _saved.count(lines)};
  }

  List<Feed> _feeds(String email, [List<Folder> folders = wholeFolders]) => [
    for (final folder in folders) ?_feed(email, folder),
  ];

  // Of all these folders, newest first.
  List<MailSummary> _lines(
    String email, [
    List<Folder> folders = wholeFolders,
  ]) =>
      [for (final feed in _feeds(email, folders)) ...feed.lines]
        ..sort((a, b) => b.date.compareTo(a.date));

  Future<void> _download(String email) async {
    try {
      await _saved.download(email, _lines(email));
    } on Object {
      // Opening a message tells what is wrong.
      return;
    }
  }

  // Deletes what left the mailbox. While a list has an open end nobody knows
  // what belongs to it. What was opened in one of the other folders stays as
  // long as it is in the list there.
  Future<void> _prune(String email) async {
    final feeds = _feeds(email);
    if (feeds.isEmpty || feeds.any((feed) => feed.more)) return;
    final lines = _lines(email, Folder.values);
    final now = Object.hashAll([for (final line in lines) line.key]);
    if (_pruned[email] == now) return;
    _pruned[email] = now;
    await _saved.prune(email, lines);
  }

  Future<void> _look(String email) async {
    if (_rests[email]?.isAfter(_saved.now()) ?? false) return;
    try {
      await _compare(email);
    } on OfflineException {
      return;
    } on Object {
      _rests[email] = _saved.now().add(_breather);
    }
  }

  Future<void> _compare(String email) async {
    final today = '${_saved.now()}'.substring(0, 10);
    final days = {...?await _store.note(email, _swept)};
    final bulk = await _saved.bulk();
    bool old(Feed feed) =>
        feed.loading == null &&
        !(feed.checked?.add(_fresh).isAfter(_saved.now()) ?? false);
    bool whole(Feed feed) =>
        bulk && (feed.more || days[feed.folder.name] != today);
    bool due(Feed feed) => old(feed) || !feed.swept || whole(feed);

    final feeds = _feeds(email).where(due).toList();
    if (feeds.isEmpty) return;
    await _mail(email).inOneGo((mail) async {
      for (final feed in feeds) {
        Future<List<MailSummary>> fetch(int page) {
          if (_feed(email, feed.folder) != feed) {
            throw const OfflineException('The account is gone.');
          }
          return mail.list(feed.folder, page: page);
        }

        if (old(feed)) {
          await _refresh(feed, fetch);
          await keep(email, feed);
        }
        final all = whole(feed);
        if (feed.swept && !all) continue;
        await feed.sweep(
          (page) async {
            if (page % _pagesPerNote == 0) await keep(email, feed);
            return await fetch(page);
          },
          pages: all ? null : _pagesPerStart,
          onNews: _onNews,
        );
        await keep(email, feed);
        if (!all) continue;
        days[feed.folder.name] = today;
        await _store.keepNote(email, _swept, days);
      }
    });
  }

  // Whoever waits for the list does not hear of a failure: the next look at
  // that folder does.
  Future<void> _refresh(Feed feed, FetchPage fetch) async {
    final done = Completer<void>();
    feed.loading = done.future;
    try {
      await feed.refresh(fetch);
    } finally {
      feed.loading = null;
      done.complete();
      _onNews();
    }
  }
}
