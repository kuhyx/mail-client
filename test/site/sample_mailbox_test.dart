import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/device_store.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/services.dart';
import 'package:mail_client/main_site.dart' as site;
import 'package:mail_client/site/sample_mailbox.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Services open() => sampleServices(const KeystoreStore('sample'));

  test('delivers between the sample accounts and survives a reload', () async {
    final services = open();
    final [home, work] = await services.accounts.load();
    await services
        .open(home)
        .send(
          Draft(
            to: [Address(work.email, 'Ola Nowak'), const Address('b@x.pl')],
            cc: [Address(home.email)],
            subject: 'Keys',
            body: 'On the table.',
          ),
        );

    final again = open();
    final sent = await again.open(home).list(Folder.sent);
    expect(sent.single.to.map((a) => a.label), ['Ola Nowak', 'b@x.pl']);
    expect(sent.single.unread, isFalse);
    expect((await again.open(home).list(Folder.inbox)).first.subject, 'Keys');
    final line = (await again.open(work).list(Folder.inbox)).first;
    expect(line.unread, isTrue);
    final message = await again.open(work).read(line.id);
    expect(message.text, 'On the table.');
    expect(message.cc.single.email, home.email);
    expect(await again.open(work).list(Folder.inbox, page: 1), isEmpty);

    await again.open(work).markRead(line.id);
    final last = (await open().open(work).list(Folder.inbox)).first;
    expect(last.unread, isFalse);
  });

  test('carries small files and deletes mail', () async {
    final [home, _] = await open().accounts.load();
    final backend = open().open(home);
    Draft draft(int size) => Draft(
      to: [Address(home.email)],
      subject: 'File',
      body: '',
      attachments: [AttachedFile('a.bin', Uint8List(size))],
    );
    await expectLater(
      backend.send(draft(1000001)),
      throwsA(isA<MailException>()),
    );
    await backend.send(draft(3));

    final again = open().open(home);
    final line = (await again.list(Folder.inbox)).first;
    expect((await again.read(line.id)).attachments.single.name, 'a.bin');
    expect((await again.attachment(line.id, 0)).bytes, [0, 0, 0]);

    await again.move([line.id], Place.trash);
    await again.move([line.id], Place.inbox);
    expect((await again.read(line.id)).attachments.single.name, 'a.bin');
    await again.move([line.id], Place.trash);
    final other = (await again.list(Folder.inbox)).first;
    await again.move([other.id], Place.archive);
    expect((await again.read(line.id)).attachments, isEmpty);
    final left = await open().open(home).list(Folder.inbox);
    expect(left.map((l) => l.id), isNot(contains(line.id)));
  });

  test('has the other folders, and stars', () async {
    final [home, _] = await open().accounts.load();
    final backend = open().open(home);
    final kept = (await backend.list(Folder.archive)).single;
    final junk = (await backend.list(Folder.spam)).single;
    expect(await backend.list(Folder.starred), isEmpty);
    expect(await backend.list(Folder.trash), isEmpty);
    await backend.star([kept.id, junk.id], on: true);

    final again = open().open(home);
    final line = (await again.list(Folder.starred)).single;
    expect(line.id, kept.id);
    expect(line.starred, isTrue);
    await again.star([line.id], on: false);
    expect(await again.list(Folder.starred), isEmpty);
    await again.move([junk.id], Place.trash);
    expect((await again.list(Folder.trash)).single.id, junk.id);
  });

  test('keeps the sample accounts fixed', () async {
    final accounts = open().accounts;
    final [home, _] = await accounts.load();
    await expectLater(
      accounts.remove(home.email),
      throwsA(isA<MailException>()),
    );
  });

  testWidgets('opens on mail, without account settings', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    site.main();
    await tester.pumpAndSettle();
    expect(find.text('Welcome to the sample mailbox'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    expect(find.text('All accounts'), findsOneWidget);
    expect(find.text('Add account'), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });
}
