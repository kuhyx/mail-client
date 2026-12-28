import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/outbox.dart';

import '../support/fakes.dart';

const a = 'a@x.pl';
const b = 'b@x.pl';
const offline = OfflineException('No connection.');

// Cannot keep changes, like a full disk.
class _FullStore extends MemoryMailStore {
  @override
  Future<void> keepChange(Change change) async => throw StateError('full');
}

void main() {
  late MailStore store;
  late Map<String, FakeBackend> backends;
  late List<Change> done;
  late int news;

  Outbox open() => Outbox(
    store,
    (email) => backends[email]!,
    onDone: done.add,
    onNews: () => news++,
  );

  setUp(() {
    store = MemoryMailStore();
    backends = {a: FakeBackend(), b: FakeBackend()};
    done = [];
    news = 0;
  });

  SendChange mail([String subject = 'Hi']) =>
      SendChange(a, Draft(to: const [Address(b)], subject: subject, body: ''));

  test('makes a change at once when there is a connection', () async {
    final outbox = open();
    final change = ReadChange(line(a, '1'));
    await outbox.add(change);
    expect(backends[a]!.marked, ['1']);
    expect(done, [change]);
    expect(change.done, isTrue);
    expect(outbox.waiting, isEmpty);
    expect(await store.changes(a), isEmpty);
    expect(news, isPositive);
  });

  test('keeps changes until there is a connection, in order', () async {
    backends[a]!.failure = offline;
    final first = open();
    await first.add(mail('one'));
    expect(first.offline, {a});
    await first.add(mail('two'));
    await first.add(MoveChange([line(a, '1')], Place.trash));
    // Another account has a connection.
    await first.add(MoveChange([line(b, '1')], Place.trash));
    expect(backends[b]!.moved[Place.trash], ['1']);
    expect(first.waiting, hasLength(3));

    // The app is closed; the next one takes them up.
    backends[a] = FakeBackend();
    done.clear();
    final next = open();
    await next.restore(a);
    await next.restore(a);
    expect(next.waiting, hasLength(3));
    await next.online(a);
    expect(backends[a]!.sent.map((mail) => mail.subject), ['one', 'two']);
    expect(done.last, isA<MoveChange>());
    expect(next.waiting, isEmpty);
    expect(await store.changes(a), isEmpty);
  });

  test('gives stars and takes them', () async {
    final outbox = open();
    await outbox.add(StarChange([line(a, '1'), line(a, '2')], on: true));
    await outbox.add(StarChange([line(a, '2')], on: false));
    expect(backends[a]!.stars, [('1', true), ('2', true), ('2', false)]);
    expect(outbox.waiting, isEmpty);
  });

  test('does not hold up the user while there is no connection', () async {
    final outbox = open();
    backends[a]!.failure = offline;
    await outbox.add(mail('one'));
    // The next try never ends.
    backends[a]!.gate = Completer();
    await outbox.add(mail('two'));
    expect(outbox.waiting, hasLength(2));
  });

  test('asks the user about what the server refused', () async {
    final outbox = open();
    backends[a]!.failure = const MailException('No such address.');
    final refused = mail('refused');
    await outbox.add(refused);
    expect(refused.problem, 'No such address.');
    // A message that stays unread bothers nobody.
    await outbox.add(ReadChange(line(a, '1')));
    expect(outbox.waiting, [refused]);
    expect(done, isEmpty);

    backends[a]!.failure = null;
    // The next ones do not wait for it.
    await outbox.add(mail('next'));
    expect(backends[a]!.sent.single.subject, 'next');
    await outbox.retry(refused);
    expect(backends[a]!.sent.last.subject, 'refused');
    expect(outbox.waiting, isEmpty);
  });

  test('does not send a mail twice when the app was closed', () async {
    backends[a]!.gate = Completer();
    final first = open();
    unawaited(first.add(mail()));
    await pumpEventQueue();

    backends[a] = FakeBackend();
    final next = open();
    await next.restore(a);
    await next.online(a);
    expect(backends[a]!.sent, isEmpty);
    final change = next.waiting.single;
    expect(change.problem, contains(lookIntoSent));
    await next.retry(change);
    expect(backends[a]!.sent, hasLength(1));
  });

  test('gives up a change, unless it is made already', () async {
    final outbox = open();
    backends[a]!.failure = offline;
    final (one, two) = (mail('one'), mail('two'));
    await outbox.add(one);
    await outbox.add(two);
    expect(await outbox.cancel(one), isTrue);
    expect(outbox.waiting, [two]);
    expect(await store.changes(a), [two]);

    backends[a]!
      ..failure = null
      ..gate = Completer();
    unawaited(outbox.online(a));
    await pumpEventQueue();
    final late = outbox.cancel(two);
    backends[a]!.gate!.complete();
    expect(await late, isFalse);
    expect(backends[a]!.sent, hasLength(1));

    // Given up while its connection was lost: it stays away.
    backends[a]!.gate = Completer();
    final three = mail('three');
    unawaited(outbox.add(three));
    await pumpEventQueue();
    backends[a]!.failure = offline;
    final gone = outbox.cancel(three);
    backends[a]!.gate!.complete();
    expect(await gone, isTrue);
    expect(outbox.waiting, isEmpty);
    expect(await store.changes(a), isEmpty);
  });

  test('does not promise what it cannot keep', () async {
    store = _FullStore();
    final outbox = open();
    await expectLater(outbox.add(mail()), throwsStateError);
    expect(outbox.waiting, isEmpty);
    expect(backends[a]!.sent, isEmpty);
  });

  test('forgets an account, also in the middle of its work', () async {
    final outbox = open();
    backends[a]!.gate = Completer();
    unawaited(outbox.add(mail()));
    await pumpEventQueue();
    outbox.forget(a);
    await store.forget(a);
    backends[a]!
      ..failure = offline
      ..gate!.complete();
    await pumpEventQueue();
    expect(outbox.waiting, isEmpty);
    expect(await store.changes(a), isEmpty);
  });
}
