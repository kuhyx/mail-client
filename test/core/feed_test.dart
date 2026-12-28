import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/feed.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

/// A folder on a server, newest first.
class _Server {
  new(int count)
    : lines = [for (var i = count; i > 0; i--) line('a@b.c', '$i', minute: i)];

  List<MailSummary> lines;
  final asked = <int>[];

  /// Runs before the page with this number is read, once.
  final before = <int, void Function()>{};

  Future<List<MailSummary>> page(int page) async {
    asked.add(page);
    before.remove(page)?.call();
    return [...lines.skip(page * pageSize).take(pageSize)];
  }

  void remove(Iterable<String> ids) =>
      lines = [...lines.where((line) => !ids.contains(line.id))];
}

List<String> _ids(Iterable<MailSummary> lines) => [
  for (final line in lines) line.id,
];

void main() {
  late _Server server;
  late Feed feed;
  late int news;

  Future<void> sweep([int? pages]) =>
      feed.sweep(server.page, pages: pages, onNews: () => news++);

  Future<void> all(int count) async {
    server = _Server(count);
    feed = Feed(Folder.inbox);
    news = 0;
    await feed.refresh(server.page);
    await sweep();
    server.asked.clear();
    news = 0;
  }

  void same() => expect(_ids(feed.lines), _ids(server.lines));

  test('brings all pages in the background', () async {
    server = _Server(100);
    feed = Feed(Folder.inbox);
    news = 0;
    await feed.refresh(server.page);
    expect(feed.lines, hasLength(30));
    expect(feed.more, isTrue);
    await sweep();
    same();
    expect(feed.more, isFalse);
    expect(server.asked, [0, 1, 2, 3]);
    expect(news, 3);
  });

  test('ends at a last page that is just full', () async {
    await all(60);
    same();
    expect(feed.more, isFalse);
  });

  test('looks at the first page only for what is new', () async {
    await all(100);
    server.lines = [line('a@b.c', 'new', minute: 101), ...server.lines];
    await feed.refresh(server.page);
    expect(server.asked, [0]);
    same();
    expect(feed.more, isFalse);
  });

  test('goes by the order of the server, not by the dates', () async {
    await all(100);
    // An old message was moved back to the inbox.
    server.lines = [line('a@b.c', 'old', minute: -500), ...server.lines];
    server.lines.insert(29, line('a@b.c', 'older', minute: -900));
    await feed.refresh(server.page);
    same();
    await sweep();
    same();
  });

  test('sees in the background what another device did', () async {
    await all(100);
    server
      ..remove(['95', '50', '49', '3'])
      ..lines = [
        for (final line in server.lines)
          if (line.id == '20')
            MailSummary(
              account: line.account,
              id: line.id,
              from: line.from,
              to: line.to,
              subject: line.subject,
              date: line.date,
              unread: true,
            )
          else
            line,
      ];
    await feed.refresh(server.page);
    await sweep();
    same();
    expect(feed.lines.singleWhere((line) => line.id == '20').unread, isTrue);
  });

  test('says only when there is something to see', () async {
    await all(100);
    await sweep();
    expect(server.asked, [1, 2, 3]);
    expect(news, 0);
  });

  test('can keep to the first pages when all is known', () async {
    await all(200);
    await sweep(3);
    expect(server.asked, [1, 2]);
    same();
  });

  test('goes to the end while something is missing', () async {
    server = _Server(200);
    feed = Feed(Folder.inbox);
    news = 0;
    await feed.refresh(server.page);
    await sweep();
    expect(server.asked.last, 6);
    same();
  });

  test('asks again before it drops what is missing between pages', () async {
    await all(120);
    // The first line of page 1 is gone, so nothing on page 1 tells that.
    server.remove(['90']);
    await feed.refresh(server.page);
    await sweep();
    same();
  });

  test('keeps what moves up a page meanwhile', () async {
    await all(120);
    // Seen from page 2 on, line 60 has gone to page 1, which is done.
    server.before[2] = () => server.remove(['100']);
    await feed.refresh(server.page);
    await sweep();
    expect(_ids(feed.lines), contains('60'));
    await feed.refresh(server.page);
    await sweep();
    same();
  });

  test('misses nothing when the user moves messages meanwhile', () async {
    server = _Server(120);
    feed = Feed(Folder.inbox);
    news = 0;
    await feed.refresh(server.page);
    server.before[2] = () {
      server.remove(['100', '99']);
      feed.lines = [...server.lines.take(58)];
    };
    await sweep();
    same();
  });

  test('goes on when the user moves a whole page away', () async {
    server = _Server(120);
    feed = Feed(Folder.inbox);
    news = 0;
    await feed.refresh(server.page);
    var calls = 0;
    await feed.sweep(
      server.page,
      onNews: () {
        if (calls++ > 0) return;
        server.lines = server.lines.sublist(60);
        feed.lines = [];
      },
    );
    await feed.refresh(server.page);
    await sweep();
    same();
  });

  test('empties when the server is empty', () async {
    await all(60);
    server.lines = [];
    await feed.refresh(server.page);
    expect(feed.lines, isEmpty);
    expect(feed.more, isFalse);
  });

  test('a gap is filled in the background', () async {
    await all(60);
    server.lines = [
      for (var i = 400; i > 60; i--) line('a@b.c', '$i', minute: i),
      ...server.lines,
    ];
    await feed.refresh(server.page);
    expect(server.asked, [0, 1, 2, 3, 4]);
    expect(feed.more, isTrue);
    await sweep();
    same();
  });

  test('drops the end when the server has less', () async {
    await all(100);
    server.lines = server.lines.sublist(0, 60);
    await feed.refresh(server.page);
    await sweep();
    same();
  });

  test('is right in the end, whatever happens meanwhile', () async {
    for (var seed = 0; seed < 300; seed++) {
      final random = Random(seed);
      server = _Server(random.nextInt(200));
      feed = Feed(Folder.inbox);
      news = 0;
      var fresh = 0;
      Future<List<MailSummary>> page(int page) {
        final some = [
          for (final line in server.lines)
            if (random.nextInt(40) == 0) line.id,
        ];
        switch (random.nextInt(6)) {
          case 0: // Another device.
            server.remove(some);
          case 1: // The user.
            server.remove(some);
            feed.lines = [
              for (final line in feed.lines)
                if (!some.contains(line.id)) line,
            ];
          case 2:
            server.lines.insert(0, line('a@b.c', 'new ${fresh++}'));
        }
        return server.page(page);
      }

      await feed.refresh(page);
      await feed.sweep(page, onNews: () {});
      await feed.refresh(page);
      await feed.sweep(page, onNews: () {});
      expect(
        _ids(feed.lines).toSet(),
        hasLength(feed.lines.length),
        reason: '$seed',
      );
      await feed.refresh(server.page);
      await sweep();
      expect(_ids(feed.lines), _ids(server.lines), reason: '$seed');
    }
  });

  test('sees a star another device gave', () async {
    await all(100);
    server.lines[50] = server.lines[50].withStar(on: true);
    await sweep();
    expect(feed.lines[50].starred, isTrue);
    expect(news, 1);
  });

  test('knows a message by its mark in every folder', () {
    final here = line('a@b.c', 'inbox:1', unread: true, mark: '<1@x>');
    final there = line('a@b.c', 'archive:7', unread: true, mark: '<1@x>');
    final other = line('a@b.c', 'inbox:7', unread: true, mark: '<7@x>');
    feed = Feed(Folder.inbox)
      ..lines = [here, other]
      ..apply(ReadChange(there))
      ..apply(StarChange([there], on: true));
    expect(feed.lines.map((line) => line.unread), [false, true]);
    expect(feed.lines.map((line) => line.starred), [true, false]);
    feed.apply(MoveChange([there], Place.trash));
    expect(feed.lines, [other]);
  });

  test('starred mail is there at once, and a slip can be put right', () {
    final one = line('a@b.c', '1');
    feed = Feed(Folder.starred)
      ..lines = [line('a@b.c', '2', starred: true)]
      ..apply(StarChange([one], on: true));
    expect(_ids(feed.lines), ['1', '2']);
    expect(feed.lines.first.starred, isTrue);
    feed.apply(StarChange([one], on: false));
    expect(_ids(feed.lines), ['1', '2']);
    expect(feed.lines.first.starred, isFalse);
    feed.apply(StarChange([one], on: true));
    expect(_ids(feed.lines), ['1', '2']);

    // Other folders do not get it.
    final inbox = Feed(Folder.inbox)..apply(StarChange([one], on: true));
    expect(inbox.lines, isEmpty);
  });

  test('a message leaves only the folders it is no longer in', () {
    Set<Folder> left(Place place) => {
      for (final folder in Folder.values)
        if (MoveChange([line('a@b.c', '1')], place).leaves(folder)) folder,
    };
    const all = {...Folder.values};
    expect(left(Place.trash), all.difference({Folder.trash}));
    expect(left(Place.spam), all.difference({Folder.spam}));
    expect(left(Place.inbox), {Folder.archive, Folder.spam, Folder.trash});
    expect(left(Place.archive), {Folder.inbox, Folder.spam, Folder.trash});
    expect(left(Place.sent), {Folder.trash});
  });

  test('starts again from the first page', () async {
    server = _Server(100);
    feed = Feed(Folder.trash);
    await feed.refresh(server.page);
    feed.restart();
    expect(feed.lines, hasLength(30));
    await feed.older(server.page);
    feed
      ..loading = Future.value()
      ..restart();
    expect(feed.lines, hasLength(60));
    feed
      ..loading = null
      ..more = false
      ..restart();
    expect(feed.lines, hasLength(30));
    expect(feed.more, isTrue);
  });

  test('older pages come one by one', () async {
    server = _Server(70);
    feed = Feed(Folder.inbox);
    await feed.refresh(server.page);
    server.lines = [line('a@b.c', 'new', minute: 101), ...server.lines];
    await feed.older(server.page);
    expect(feed.lines, hasLength(59));
    await feed.older(server.page);
    expect(feed.more, isFalse);
    await feed.older(server.page);
    expect(server.asked, [0, 1, 1, 2]);
    expect(feed.lines, hasLength(70));
  });
}
