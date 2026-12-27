import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/saved_mail.dart';

import '../support/fakes.dart';

const a = 'a@x.pl';
const offline = OfflineException('No connection.');

void main() {
  late MailStore store;
  late FakeBackend backend;
  late SavedMail saved;

  AttachedFile file(String name) =>
      AttachedFile(name, Uint8List.fromList(name.codeUnits));

  setUp(() {
    store = MemoryMailStore();
    backend = FakeBackend();
    saved = SavedMail(store, (_) => backend);
    for (final id in ['1', '2', '3']) {
      final names = ['$id-a', '$id-b'];
      backend
        ..messages[id] = MailMessage(
          summary: line(a, id),
          attachments: names.map(Attachment.new).toList(),
        )
        ..files[id] = names.map(file).toList();
    }
  });

  test('has downloaded messages and files without a connection', () async {
    final lines = [line(a, '1'), line(a, '2')];
    await saved.download(a, lines);
    backend.failure = offline;
    for (final mail in [saved, SavedMail(store, (_) => backend)]) {
      expect((await mail.message(lines.first)).summary.id, '1');
      final second = await mail.file(lines.last, 1);
      expect(second.name, '2-b');
      expect(second.bytes, file('2-b').bytes);
    }
    await expectLater(
      saved.message(line(a, '3')),
      throwsA(isA<OfflineException>()),
    );
  });

  test('downloads everything once', () async {
    final lines = [line(a, '1'), line(a, '2')];
    // Opened by the user before.
    await saved.file(lines.first, 0);
    final gate = backend.gate = Completer();
    final running = saved.download(a, lines);
    // The list is longer by now, and the user opens one as well.
    await saved.download(a, [...lines, line(a, '3')]);
    final opened = saved.message(lines.first);
    gate.complete();
    await running;
    expect((await opened).summary.id, '1');
    expect(backend.fetched, [0, 1, 0, 1, 0, 1]);
    await saved.download(a, lines);
    await SavedMail(store, (_) => backend).download(a, lines);
    expect(backend.fetched, hasLength(6));
  });

  test('goes on after what cannot be had, and stops offline', () async {
    backend.messages.remove('1');
    final lines = [line(a, '1'), line(a, '2')];
    await saved.download(a, lines);
    expect(await store.message(lines.first), isNull);
    expect(await store.message(lines.last), isNotNull);

    backend.failure = offline;
    await saved.download(a, [line(a, '3')]);
    expect(await store.message(line(a, '3')), isNull);
    backend.failure = null;
    await saved.download(a, [line(a, '3')]);
    expect(await store.message(line(a, '3')), isNotNull);
  });

  test('keeps the pictures of a message', () async {
    var fetched = 0;
    Future<Uint8List> fetch() async => Uint8List(++fetched);
    final one = line(a, '1');
    final address = Uri.parse('https://x.pl/a.png');
    expect(await saved.picture(one, address, fetch), hasLength(1));
    expect(await saved.picture(one, address, fetch), hasLength(1));
    final other = Uri.parse('https://x.pl/b.png');
    expect(await saved.picture(one, other, fetch), hasLength(2));
  });

  test('drops what is no longer listed and gets it anew', () async {
    final lines = [line(a, '1'), line(a, '2')];
    await saved.download(a, lines);
    await saved.prune(a, [lines.last]);
    expect(await store.message(lines.first), isNull);
    expect(await store.message(lines.last), isNotNull);
    await saved.download(a, lines);
    expect(await store.message(lines.first), isNotNull);
  });

  test('keeps nothing that comes in for a removed account', () async {
    final one = line(a, '1');
    await saved.message(one);
    final gate = backend.gate = Completer();
    final work = [
      saved.download(a, [line(a, '2')]),
      saved.file(one, 0),
      saved.picture(one, Uri.parse('https://x.pl/a.png'), () async {
        await gate.future;
        return Uint8List(1);
      }),
    ];
    await pumpEventQueue();
    await saved.forget(a);
    gate.complete();
    await Future.wait(work);
    expect(await store.message(line(a, '2')), isNull);
    expect(await store.message(one), isNull);
    expect(await store.hasFile(one, 'file-0'), isFalse);
  });
}
