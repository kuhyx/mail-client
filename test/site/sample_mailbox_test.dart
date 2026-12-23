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
