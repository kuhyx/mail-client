import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/collector.dart';
import 'package:mail_client/core/feed.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/saved_mail.dart';

import '../support/fakes.dart';

const a = 'a@x.pl';

class _CountingStore extends MemoryMailStore {
  int lists = 0;
  int prunes = 0;

  @override
  Future<void> keepList(String account, Folder folder, SavedList list) {
    lists++;
    return super.keepList(account, folder, list);
  }

  @override
  Future<void> prune(String account, Iterable<MailSummary> lines) {
    prunes++;
    return super.prune(account, lines);
  }
}

class _Mailbox extends FakeBackend {
  final asked = <(Folder, int)>[];

  /// What a page brings about.
  void Function(int page)? onPage;

  @override
  Future<List<MailSummary>> list(Folder folder, {int page = 0}) {
    asked.add((folder, page));
    if (folder == Folder.inbox) onPage?.call(page);
    return super.list(folder, page: page);
  }
}

void main() {
  late _CountingStore store;
  late _Mailbox backend;
  late Map<Folder, Feed> feeds;
  late DateTime now;
  late bool bulk;
  late int news;
  late Collector collector;

  // Starts the app anew.
  void open() {
    feeds = {
      for (final folder in Folder.values) folder: Feed(folder)..now = () => now,
    };
    final saved = SavedMail(
      store,
      (_) => backend,
      bulk: () async => bulk,
      web: (_) async => Uint8List(0),
      now: () => now,
    );
    collector = Collector(
      store,
      saved,
      feed: (_, folder) => feeds[folder],
      mail: (_) => backend,
      onNews: () => news++,
    );
  }

  // Fills the inbox with [count] messages, newest first.
  void fill(int count) {
    final lines = [for (var i = 0; i < count; i++) line(a, '$i', minute: -i)];
    backend.pages[Folder.inbox] = [
      for (var at = 0; at < count; at += pageSize)
        lines.sublist(at, (at + pageSize).clamp(0, count)),
    ];
    for (final line in lines) {
      backend.messages[line.id] = MailMessage(summary: line, text: line.id);
    }
  }

  Future<int> saved() async {
    var count = 0;
    for (final line in backend.pages[Folder.inbox]!.expand((page) => page)) {
      if (await store.message(line) != null) count++;
    }
    return count;
  }

  setUp(() {
    store = _CountingStore();
    backend = _Mailbox();
    // Noon, so that a few minutes later is still the same day.
    now = DateTime(2026, 12, 1, 12);
    bulk = true;
    news = 0;
    open();
  });

  test('brings the whole mailbox here', () async {
    fill(100);
    backend.pages[Folder.sent] = [
      [line(a, 's')],
    ];
    backend.messages['s'] = MailMessage(summary: line(a, 's'));
    await collector.collect(a);
    expect(feeds[Folder.inbox]!.lines, hasLength(100));
    expect((await store.list(a, Folder.inbox))!.lines, hasLength(100));
    expect((await store.list(a, Folder.inbox))!.more, isFalse);
    expect(await saved(), 100);
    expect(await store.message(line(a, 's')), isNotNull);
    expect(news, greaterThan(0));
    expect(collector.looking, isFalse);

    // All of it is known by now.
    backend.asked.clear();
    await collector.collect(a);
    expect(backend.asked, isEmpty);
    expect(store.prunes, 1);
  });

  test('keeps what was opened in the other folders', () async {
    fill(2);
    final old = line(a, 'old');
    final starred = line(a, 'far', starred: true);
    backend.pages[Folder.archive] = [
      [old],
    ];
    feeds[Folder.archive]!.lines = [old];
    feeds[Folder.starred]!.lines = [starred];
    await store.keepMessage(old, MailMessage(summary: old));
    final lost = line(a, 'lost');
    await store.keepMessage(lost, MailMessage(summary: lost));
    await collector.collect(a);
    // Nobody asks for all of these folders, or for messages nobody opened.
    expect(backend.asked.map((page) => page.$1).toSet(), {...wholeFolders});
    expect(await collector.count(a), {'messages': 2, 'here': 2});
    expect(store.prunes, 1);
    expect(await store.message(old), isNotNull);
    expect(await store.message(starred), isNull);
    expect(await store.message(lost), isNull);
  });

  test('looks for news now and then, and at all pages once a day', () async {
    fill(400);
    await collector.collect(a);
    backend.asked.clear();
    now = now.add(const Duration(minutes: 11));
    await collector.collect(a);
    expect(backend.asked, [(Folder.inbox, 0), (Folder.sent, 0)]);

    backend.asked.clear();
    now = now.add(const Duration(days: 1));
    await collector.collect(a);
    expect(backend.asked, contains((Folder.inbox, 13)));
  });

  test('leaves the old mail for a better network', () async {
    fill(400);
    bulk = false;
    await collector.collect(a);
    expect(feeds[Folder.inbox]!.lines, hasLength(300));
    expect(await saved(), newestMessages);
    // Nobody knows what is on the other pages.
    expect(store.prunes, 0);

    backend.asked.clear();
    await collector.collect(a);
    expect(backend.asked, isEmpty);

    bulk = true;
    await collector.collect(a);
    expect(await saved(), 400);
  });

  test('deletes what left the mailbox', () async {
    fill(2);
    await collector.collect(a);
    final gone = backend.pages[Folder.inbox]!.first.removeLast();
    now = now.add(const Duration(minutes: 11));
    await collector.collect(a);
    expect(await store.message(gone), isNull);
    expect(await saved(), 1);
  });

  test('writes a long list down on the way', () async {
    fill(21 * pageSize);
    var kept = 0;
    backend.onPage = (page) {
      if (page == 20) kept = store.lists;
      if (page == 20) backend.failure = const OfflineException('No line.');
    };
    await collector.collect(a);
    expect(kept, 2);
    expect((await store.list(a, Folder.inbox))!.lines, hasLength(600));

    // The next call goes on.
    backend
      ..onPage = null
      ..failure = null;
    await collector.collect(a);
    expect(feeds[Folder.inbox]!.lines, hasLength(630));
  });

  test('leaves a service alone that refuses', () async {
    fill(40);
    backend.failure = const MailException('Too much.');
    await collector.collect(a);
    expect(feeds[Folder.inbox]!.loading, isNull);
    backend
      ..failure = null
      ..asked.clear();
    await collector.collect(a);
    expect(backend.asked, isEmpty);
    now = now.add(const Duration(minutes: 31));
    await collector.collect(a);
    expect(feeds[Folder.inbox]!.lines, hasLength(40));
  });

  test('stops when the account is removed', () async {
    fill(400);
    backend.onPage = (page) {
      if (page == 2) feeds.clear();
    };
    await collector.collect(a);
    expect(backend.asked.last, (Folder.inbox, 2));
  });

  test('gives up without a mailbox', () async {
    final lost = Collector(
      store,
      SavedMail(store, (_) => throw StateError('gone')),
      feed: (_, folder) => feeds[folder]!..lines = [line(a, '1')],
      mail: (_) => throw StateError('gone'),
      onNews: () => news++,
    );
    await lost.collect(a);
    expect(news, 1);
  });

  test('looks at an account once at a time', () async {
    fill(40);
    final gate = backend.gate = Completer();
    final both = [collector.collect(a), collector.collect(a)];
    await pumpEventQueue();
    expect(collector.looking, isTrue);
    gate.complete();
    await Future.wait(both);
    expect(backend.asked, hasLength(backend.asked.toSet().length));
  });
}
