import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

const a = 'a@x.pl';
const b = 'b@x.pl';
const draft = Draft(to: [Address(b)], subject: 'Hi', body: 'text');

class _FullStore extends MemoryMailStore {
  @override
  Future<void> keepChange(Change change) async => throw StateError('full');
}

void main() {
  late FakeWorld world;
  late MailboxModel model;
  late FakeBackend one;
  late FakeBackend two;

  // Closes the app, if it is open, and opens it again.
  Future<void> start() async {
    model = MailboxModel(world.services);
    await model.start();
    await pumpEventQueue();
  }

  setUp(() async {
    world = await FakeWorld.of([a, b]);
    one = world.backends[a]!;
    two = world.backends[b]!;
    final first = line(a, '1', minute: 9, unread: true);
    one
      ..pages[Folder.inbox] = [
        [first, line(a, '2', minute: 8)],
      ]
      ..messages['1'] = MailMessage(
        summary: first,
        text: 'Hello',
        attachments: const [Attachment('a.txt')],
      )
      ..files['1'] = [AttachedFile('a.txt', Uint8List(3))];
    two.pages[Folder.inbox] = [
      [line(b, '7', minute: 7)],
    ];
  });

  List<String> ids() => [for (final line in model.messages) line.id];

  test('shows mail and files of the last time without a connection', () async {
    await start();
    world.connect(on: false);
    await start();
    expect(ids(), ['1', '2', '7']);
    expect(model.offline, isTrue);
    expect(model.problems, isEmpty);
    expect((await model.open(model.messages.first)).text, 'Hello');
    expect((await model.attachment(line(a, '1', minute: 9), 0)).bytes, [
      0,
      0,
      0,
    ]);
    expect(model.messages.first.unread, isFalse);
    // Reading is nothing to tell the user about.
    expect(model.waiting, isEmpty);

    world.connect(on: true);
    await model.retry();
    await pumpEventQueue();
    expect(one.marked, ['1']);
    expect(model.offline, isFalse);
  });

  test('makes changes later, also after a restart', () async {
    await start();
    world.connect(on: false);
    final moved = await model.move(model.messages.take(2).toList(), .archive);
    expect((moved.count, moved.waiting, moved.problem), (0, 2, null));
    expect(await model.send(b, draft), isFalse);
    expect(ids(), ['7']);
    expect(model.waiting.map((change) => change.account), [a, b]);

    await start();
    expect(ids(), ['7']);
    expect(model.waiting, hasLength(2));
    await model.retry();
    expect(model.waiting, hasLength(2));

    world.connect(on: true);
    await model.retry();
    await pumpEventQueue();
    expect(one.moved[Place.archive], ['1', '2']);
    expect(two.sent.single.subject, 'Hi');
    expect(model.waiting, isEmpty);
    expect(ids(), ['7']);
    // Nothing is made twice.
    await start();
    expect(two.sent, hasLength(1));
    // Asks nobody while there is a connection.
    one.failure = const MailException('down');
    await model.retry();
    expect(model.problems, isEmpty);
  });

  test('undoes a move without a connection', () async {
    await start();
    world.connect(on: false);
    final waits = await model.move([model.messages.first], Place.trash);
    expect(ids(), ['2', '7']);
    expect(await waits.undo!(), isTrue);
    expect(ids(), ['1', '2', '7']);
    expect(model.waiting, isEmpty);

    // Made with a connection, undone without.
    world.connect(on: true);
    await model.retry();
    await pumpEventQueue();
    final made = await model.move([model.messages.first], Place.trash);
    expect(made.count, 1);
    world.connect(on: false);
    expect(await made.undo!(), isFalse);
    expect(model.waiting, hasLength(1));
    world.connect(on: true);
    await model.retry();
    await pumpEventQueue();
    expect(ids(), ['1', '2', '7']);
  });

  test('keeps a refused change for the user to decide', () async {
    await start();
    world.connect(on: false);
    await model.move([model.messages.last], Place.trash);
    await model.send(a, draft);
    world.connect(on: true);
    two.failure = const MailException('No.');
    one.failure = const MailException('No.');
    await model.retry();
    await pumpEventQueue();
    // What did not move is in the list again.
    expect(ids(), contains('7'));
    expect(model.waiting.map((change) => change.problem), ['No.', 'No.']);
    world.connect(on: true);
    final [send, move] = model.waiting;
    await model.insist(send);
    expect(one.sent, hasLength(1));
    expect(await model.cancel(move), isTrue);
    expect(model.waiting, isEmpty);
    expect(two.moved, isEmpty);
  });

  test('says at once when a change cannot be kept', () async {
    world.mail = _FullStore();
    await start();
    world.connect(on: false);
    await expectLater(model.send(a, draft), throwsA(isA<MailException>()));
    expect(model.waiting, isEmpty);
  });

  test('finds all mail that came since the last time', () async {
    List<MailSummary> page(int newest) => [
      for (var i = 0; i < pageSize; i++)
        line(a, 'n${newest - i}', minute: newest - i),
    ];
    one.pages[Folder.inbox] = [page(1000), page(970)];
    await start();
    // Two pages of news, then what is known.
    one.pages[Folder.inbox] = [page(1060), page(1030), page(1000), page(970)];
    await start();
    expect(ids().take(90), [for (var i = 1060; i > 970; i--) 'n$i']);
    // So much that the known mail is out of reach at first: no gap in the
    // list, and the rest follows.
    one.pages[Folder.inbox] = [
      for (var newest = 2000; newest > 1700; newest -= 30) page(newest),
    ];
    await start();
    expect(ids().where((id) => id.startsWith('n')), hasLength(300));
    expect(model.hasMore, isFalse);
  });

  test('has mail that was never on screen without a connection', () async {
    MailMessage message(MailSummary line) =>
        MailMessage(summary: line, text: 'Text ${line.id}');
    final old = line(a, 'old', minute: -99);
    final sent = line(b, 'sent');
    one.pages[Folder.inbox] = [
      [for (var i = 0; i < pageSize; i++) line(a, '$i', minute: -i)],
      [old],
    ];
    for (final line in one.pages[Folder.inbox]!.expand((page) => page)) {
      one.messages[line.id] = message(line);
    }
    two
      ..pages[Folder.sent] = [
        [sent],
      ]
      ..messages['sent'] = message(sent);
    model = MailboxModel(world.services);
    await model.start();
    await model.show(Folder.inbox, only: a);
    await model.collect();
    world.connect(on: false);
    await start();
    expect(ids(), contains('old'));
    expect((await model.open(old)).text, 'Text old');
    await model.show(Folder.sent, only: b);
    expect(ids(), ['sent']);
    expect((await model.open(sent)).text, 'Text sent');
  });

  test('forgets a removed account with all it kept', () async {
    await start();
    world.connect(on: false);
    await model.send(a, draft);
    await model.remove(a);
    expect(model.waiting, isEmpty);
    expect(await world.mail.changes(a), isEmpty);
    expect(await world.mail.list(a, Folder.inbox), isNull);

    // The command line does the same, while the app is open.
    await model.send(b, draft);
    await world.accounts.remove(b);
    await world.mail.forget(b);
    await model.start();
    expect(model.waiting, isEmpty);
    expect(model.offline, isFalse);
  });

  test('stars wait for a connection too', () async {
    one.pages[Folder.starred] = [];
    await start();
    world.connect(on: false);
    await model.refresh();
    final first = model.messages.first;
    expect(await model.star([first], on: true), isNull);
    expect(model.messages.map((line) => line.starred), [true, false, false]);
    await model.show(Folder.starred);
    expect(ids(), ['1']);
    expect(model.waiting.single, isA<StarChange>());
    expect(await model.star([first], on: false), isNull);
    expect(model.messages.single.starred, isFalse);
    expect(await model.star([first], on: true), isNull);

    // Also when the app was closed meanwhile.
    await start();
    expect(model.messages.first.starred, isTrue);
    world.connect(on: true);
    await model.retry();
    await pumpEventQueue();
    expect(one.stars, [('1', true), ('1', false), ('1', true)]);
    expect(model.waiting, isEmpty);
    await model.show(Folder.starred);
    expect(ids(), ['1']);
  });
}
