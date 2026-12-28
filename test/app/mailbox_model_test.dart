import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

const a = 'a@x.pl';
const b = 'b@x.pl';

void main() {
  late FakeWorld world;
  late MailboxModel model;
  late FakeBackend one;
  late FakeBackend two;

  setUp(() async {
    world = await FakeWorld.of([a, b]);
    model = MailboxModel(world.services);
    one = world.backends[a]!;
    two = world.backends[b]!;
  });

  List<String> ids() => [for (final line in model.messages) line.id];

  // A full page whose newest message is at minute [newest].
  List<MailSummary> page(String account, int newest) => [
    for (var i = 0; i < pageSize; i++)
      line(account, '${newest - i}', minute: newest - i),
  ];

  test('merges accounts and stops where one has more to load', () async {
    one.pages[Folder.inbox] = [page(a, 1000), page(a, 970)];
    two.pages[Folder.inbox] = [
      [line(b, 'new', minute: 999), line(b, 'old')],
    ];
    await model.start();
    expect(ids().take(3), unorderedEquals(['1000', '999', 'new']));
    expect(ids(), isNot(contains('old')));
    expect(model.hasMore, isTrue);
    await model.more();
    await model.more();
    expect(model.hasMore, isFalse);
    expect(ids(), hasLength(62));
    expect(ids().last, 'old');
    await model.more();
    expect(ids(), hasLength(62));
  });

  test('stops at the account that reaches back the least', () async {
    one.pages[Folder.inbox] = [page(a, 1000)];
    two.pages[Folder.inbox] = [page(b, 1010)];
    await model.start();
    // Until 981, the end of what the second account has loaded.
    expect(ids(), hasLength(pageSize + 20));
    expect(ids().last, '981');
  });

  test('keeps older pages on refresh and drops what is gone', () async {
    one.pages[Folder.inbox] = [page(a, 1000), page(a, 970)];
    await model.start();
    // Two new messages push known ones onto the next page.
    one.pages[Folder.inbox] = [page(a, 1002), page(a, 972)];
    await model.more();
    expect(ids().toSet(), hasLength(ids().length));
    expect(ids().last, '943');
    await model.refresh();
    expect(ids(), hasLength(60));
    expect(ids().first, '1002');
    one.pages[Folder.inbox] = [
      [line(a, 'last')],
    ];
    await model.refresh();
    expect(ids(), ['last']);
    expect(model.hasMore, isFalse);
  });

  test('shows failures per account and recovers', () async {
    one.failure = const MailException('down');
    two
      ..pages[Folder.inbox] = [
        [line(b, '1')],
      ]
      ..failure = StateError('odd');
    await model.start();
    expect(model.problems[a], 'down');
    expect(model.problems[b], contains('unexpected'));
    two.failure = null;
    await model.refresh();
    expect(model.problems.keys, [a]);
    expect(ids(), ['1']);
  });

  test('loads each account once at a time', () async {
    await model.start();
    one.gate = Completer();
    final first = model.refresh();
    expect(model.loading, isTrue);
    await model.refresh();
    expect(model.loading, isTrue);
    one.gate!.complete();
    await first;
    expect(model.loading, isFalse);
  });

  test('marks opened messages as read', () async {
    final unread = line(a, '1', unread: true);
    one.pages[Folder.inbox] = [
      [unread, line(a, '2')],
    ];
    one.messages['1'] = MailMessage(summary: unread);
    await model.start();
    one.gate = Completer()..complete();
    await model.open(unread);
    await pumpEventQueue();
    expect(one.marked, ['1']);
    expect(model.messages.any((line) => line.unread), isFalse);

    // A failure to mark is no reason to hide the message.
    one.pages[Folder.inbox] = [
      [unread],
    ];
    await model.refresh();
    final opening = model.open(unread).then((message) {
      one.failure = const MailException('down');
      return message;
    });
    expect((await opening).summary.id, '1');
    await pumpEventQueue();
    expect(model.problems, isEmpty);
  });

  test('moves messages, fills the gap and undoes it', () async {
    one.pages[Folder.inbox] = [
      page(a, 1000),
      page(a, 970),
      [line(a, '940', minute: 940)],
    ];
    await model.start();
    // A list asked for before the move does not bring the line back.
    final gate = one.gate = Completer();
    final late = model.refresh();
    one.gate = null;
    final first = line(a, '1000');
    final moved = await model.move([first], Place.trash);
    expect(moved.count, 1);
    expect(ids(), isNot(contains('1000')));
    // The rest has moved up by one; none may be skipped.
    gate.complete();
    await late;
    expect(ids(), isNot(contains('1000')));
    await pumpEventQueue();
    expect(ids(), contains('970'));
    await model.more();
    expect(ids(), containsAll(['999', '970', '969', '940']));

    // Also right when a list from before the undo is still on its way.
    final gate2 = one.gate = Completer();
    unawaited(model.refresh());
    one.gate = null;
    final undone = moved.undo!();
    await pumpEventQueue();
    gate2.complete();
    expect(await undone, isTrue);
    await pumpEventQueue();
    expect(ids(), contains('1000'));
    expect(one.moved[Place.inbox], ['1000']);
  });

  test('fetches the files of a message', () async {
    await model.start();
    final file = AttachedFile('b.txt', Uint8List(1));
    one.files['1'] = [AttachedFile('a.txt', Uint8List(0)), file];
    expect(await model.attachment(line(a, '1'), 1), file);
  });

  test('switches folders and accounts, sends, removes and adds', () async {
    one.pages[Folder.sent] = [
      [line(a, 's')],
    ];
    await model.start();
    await model.show(Folder.sent, only: a);
    expect(ids(), ['s']);
    const draft = Draft(to: [Address(b)], subject: 'x', body: 'y');
    await model.send(a, draft);
    expect(one.sent, [draft]);

    await model.remove(a);
    expect(model.only, isNull);
    expect(model.accounts.single.email, b);
    expect(await world.accounts.load(), hasLength(1));
    await model.added(account(a));
    expect(model.accounts, hasLength(2));
  });

  test('takes over accounts from the PC, also while it runs', () async {
    world.handed = [account('c@x.pl')];
    await Future.wait([model.start(), model.start()]);
    expect(model.accounts.map((a) => a.email), [a, b, 'c@x.pl']);

    // A new session for a known account replaces the mailbox opened before.
    world.handed = [
      account(a).withSecrets({'password': 'new'}),
    ];
    world.backends[a] = FakeBackend()
      ..pages[Folder.inbox] = [
        [line(a, 'fresh')],
      ];
    await model.start();
    expect(ids(), ['fresh']);
    expect(model.accounts.first.secrets['password'], 'new');
    expect(await world.accounts.load(), hasLength(3));
  });

  test('notices what the command line removed', () async {
    await model.start();
    await model.show(Folder.inbox, only: a);
    await world.accounts.remove(a);
    await model.start();
    expect(model.only, isNull);
    expect(model.accounts.single.email, b);
  });

  test('reports an unreadable store and survives being closed', () async {
    world.store.value = 'broken';
    await model.start();
    expect(model.ready, isTrue);
    expect(model.storeProblem, contains('unexpected'));
    final late = model.start();
    model.dispose();
    await late;
  });

  group('stars and the other folders', () {
    late MailSummary first;
    late MailSummary other;

    setUp(() async {
      first = line(a, '1', minute: 9);
      other = line(b, '2', minute: 8);
      one.pages
        ..[Folder.inbox] = [
          [first],
        ]
        ..[Folder.starred] = [];
      two.pages
        ..[Folder.inbox] = [
          [other],
        ]
        ..[Folder.starred] = [];
      await model.start();
      await pumpEventQueue();
    });

    test('gives stars at once and lists what has one', () async {
      final gate = one.gate = Completer();
      final star = model.star([first, other], on: true);
      expect(model.messages.map((line) => line.starred), [true, true]);
      expect(model.latest(first).starred, isTrue);
      gate.complete();
      expect(await star, isNull);
      expect(model.messages.map((line) => line.starred), [true, true]);

      await model.show(Folder.starred);
      expect(ids(), ['1', '2']);
      // A slip can be put right: it stays until the next look.
      expect(await model.star([first], on: false), isNull);
      expect(model.messages.map((line) => line.starred), [false, true]);
      await model.refresh();
      expect(ids(), ['2']);
      expect(model.latest(first), first);
      expect(one.stars, [('1', true), ('1', false)]);
    });

    test('takes a star back that the server refused', () async {
      one.failure = const MailException('Not today.');
      expect(await model.star([first, other], on: true), 'Not today.');
      expect(model.messages.map((line) => line.starred), [false, true]);
      expect(model.waiting, isEmpty);
    });

    test('a list on its way does not lose a new star', () async {
      final gate = one.gate = Completer();
      final list = model.refresh();
      final star = model.star([first], on: true);
      gate.complete();
      await Future.wait([list, star]);
      await pumpEventQueue();
      expect(model.latest(first).starred, isTrue);
    });

    test('a message leaves the folders where it is called otherwise', () async {
      final here = line(a, 'inbox:1', mark: '<1@x>', starred: true);
      one.pages
        ..[Folder.inbox] = [
          [here],
        ]
        ..[Folder.starred] = [
          [line(a, 'archive:7', mark: '<1@x>', starred: true)],
        ];
      await model.show(Folder.starred, only: a);
      expect(ids(), ['archive:7']);
      await model.show(Folder.inbox, only: a);
      await model.move([here], Place.trash);
      // Starred was not asked for again yet.
      one.gate = Completer();
      unawaited(model.show(Folder.starred, only: a));
      expect(ids(), isEmpty);
      one.gate!.complete();
      await pumpEventQueue();
    });

    test('brings mail back from the trash, and there again', () async {
      await model.move([first], Place.trash);
      one.pages[Folder.trash] = [
        [first],
      ];
      await model.show(Folder.trash);
      expect(ids(), ['1']);
      final moved = await model.move(model.messages, Place.inbox);
      expect(ids(), isEmpty);
      await model.show(Folder.inbox);
      expect(ids(), ['1', '2']);
      await model.show(Folder.trash);
      expect(await moved.undo!(), isTrue);
      await pumpEventQueue();
      expect(ids(), ['1']);
    });

    test('nobody knows where starred mail came from', () async {
      await model.star([first], on: true);
      await model.show(Folder.starred);
      final moved = await model.move(model.messages, Place.trash);
      expect(moved.count, 1);
      expect(moved.undo, isNull);
      expect(ids(), isEmpty);
    });

    test('starts again from the first page of a long folder', () async {
      one.pages[Folder.trash] = [page(a, 1000), page(a, 970)];
      await model.show(Folder.trash);
      await model.more();
      expect(ids(), hasLength(60));
      await model.show(Folder.inbox);
      // An old one is deleted for good meanwhile.
      one.pages[Folder.trash]!.last.removeAt(3);
      await model.show(Folder.trash);
      expect(ids(), hasLength(30));
      await model.more();
      expect(ids(), hasLength(59));
    });

    test('spam does not hear that somebody reads it', () async {
      final source = Uri.parse('https://x.pl/a.png');
      Future<Uint8List> fetch() async => Uint8List(2);
      expect(await model.picture(first, source, fetch), hasLength(2));
      await model.show(Folder.spam);
      await expectLater(
        model.picture(other, source, () => fail('Spam asked for a picture.')),
        throwsA(isA<MailException>()),
      );
    });
  });
}
