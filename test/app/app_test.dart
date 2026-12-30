import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/home_page.dart';
import 'package:mail_client/app/reader.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/main.dart' as app;
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/mailbox_app.dart';

const a = 'a@x.pl';
const b = 'b@x.pl';

void main() {
  final box = MailboxApp();
  final MailboxApp(:start, :tap, :press, :mail) = box;

  testWidgets('starts on Android with an empty keystore', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterSecureStorage.setMockInitialValues({});
    app.main();
    await tester.pumpAndSettle();
    expect(find.text('Add account'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('offers to try again when the keyring fails', (tester) async {
    await mail([]);
    box.world.store.value = 'broken';
    await start(tester);
    box.world.store.value = null;
    await tap(tester, 'Try again');
    expect(find.text('Add account'), findsOneWidget);
  });

  testWidgets('marks unread messages with a dot too', (tester) async {
    await mail([a]);
    await start(tester);
    Finder dot(String id) => find.descendant(
      of: find.byKey(ValueKey((a, id))),
      matching: find.byIcon(Icons.circle),
    );
    expect(dot('1'), findsOneWidget);
    expect(dot('2'), findsNothing);
    await tap(tester, 'Subject 1');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(dot('1'), findsNothing);
  });

  testWidgets('shows both panes on a wide window', (tester) async {
    await mail([a]);
    box.world.backends[a]!.messages['2'] = MailMessage(
      summary: line(a, '2', subject: ' '),
    );
    await start(tester, width: 1200);
    expect(find.text('Pick a message.'), findsOneWidget);
    await tap(tester, 'Subject 2');
    expect(find.text('(empty message)'), findsOneWidget);
    expect(find.byTooltip('Reply all'), findsNothing);
    final reader = tester.getRect(find.byType(Reader));
    expect(reader.top, tester.getRect(find.byType(AppBar).last).bottom);
    expect(reader.bottom, 900);
    // The page behind has the menu; the message has no page to go back to.
    expect(find.byTooltip('Open navigation menu'), findsOneWidget);
    await tap(tester, 'Subject 1');
    expect(find.textContaining('bill.zip'), findsOneWidget);
  });

  testWidgets('deletes and archives the open message', (tester) async {
    await mail([a]);
    final moved = box.world.backends[a]!.moved;
    await start(tester);
    await tap(tester, 'Subject 1');
    await press(tester, 'Delete');
    expect(find.byType(Reader), findsNothing);
    expect(find.text('Subject 1'), findsNothing);
    expect(find.text('Message moved to the trash.'), findsOneWidget);
    await tap(tester, 'Undo');
    expect(moved[Place.inbox], ['1']);
    await tester.pumpWidget(const SizedBox());
    await start(tester, width: 1200);
    await tap(tester, 'Subject 1');
    await press(tester, 'Archive');
    expect(moved[Place.archive], ['1']);
    expect(find.text('Pick a message.'), findsOneWidget);
  });

  testWidgets('swipes left to delete and right to archive', (tester) async {
    await mail([a]);
    final backend = box.world.backends[a]!;
    await start(tester);
    Future<void> swipe(String id, double by) async {
      await tester.drag(find.byKey(ValueKey((a, id))), Offset(by, 0));
      await tester.pumpAndSettle();
    }

    backend.failure = const MailException('down');
    await swipe('1', -300);
    expect(find.text('Subject 1'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    backend.failure = null;
    await swipe('1', -300);
    expect(backend.moved, {
      Place.trash: ['1'],
    });
    backend.failure = const MailException('down');
    await tap(tester, 'Undo');
    expect(find.text('down'), findsWidgets);
    backend.failure = null;
    await swipe('2', 300);
    expect(backend.moved[Place.archive], ['2']);
    expect(find.text('Message archived.'), findsOneWidget);
  });

  testWidgets('moves all selected messages at once', (tester) async {
    await mail([a, b]);
    await start(tester);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('1 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey((b, '2'))));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('2 selected'), findsOneWidget);
    await press(tester, 'Clear selection');
    await tester.longPress(find.byKey(const ValueKey((b, '2'))));
    await tester.pumpAndSettle();
    await press(tester, 'Archive selected');
    expect(box.world.backends[b]!.moved[Place.archive], ['2']);
    // A double tap must not hit another button.
    final place = tester.getCenter(find.byTooltip('Select all'));
    await press(tester, 'Select all');
    expect(find.bySemanticsLabel('3 selected'), findsOneWidget);
    expect(tester.getCenter(find.byTooltip('Select all')), place);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsOneWidget);
    await press(tester, 'Select all');
    await press(tester, 'Delete selected');
    expect(box.world.backends[a]!.moved[Place.trash], ['1', '2']);
    expect(find.text('3 messages moved to the trash.'), findsOneWidget);
    expect(find.text('No messages.'), findsOneWidget);
  });

  testWidgets('shows folders, accounts, problems and older mail', (
    tester,
  ) async {
    await mail([a, b]);
    box.world.backends[b]!.failure = const MailException('down');
    box.world.backends[a]!.pages[Folder.sent] = [
      // More than what comes without asking.
      for (var page = 0; page < 10; page++)
        [
          for (var i = page * pageSize; i < (page + 1) * pageSize; i++)
            line(a, 's$i', minute: -i, to: const [Address('z@x.pl', 'Zoe')]),
        ],
      [line(a, 'oldest', minute: -999)],
    ];
    box.world.roomy = false;
    await start(tester);
    expect(find.textContaining('down'), findsOneWidget);
    box.world.backends[b]!.failure = null;
    await tap(tester, 'Try again');
    expect(find.textContaining('down'), findsNothing);

    Future<void> menu(String entry) async {
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tap(tester, entry);
    }

    await menu(b);
    expect(find.text('Inbox · $b'), findsOneWidget);
    await menu('All accounts');
    await menu('Sent');
    expect(find.text('To: Zoe'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Load older messages'), 5000);
    await tap(tester, 'Load older messages');
    await tester.scrollUntilVisible(find.text('Subject oldest'), 500);

    await menu(b);
    expect(find.text('No messages.'), findsOneWidget);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove $b'));
    await tester.pumpAndSettle();
    await tap(tester, 'Cancel');
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove $b'));
    await tester.pumpAndSettle();
    await tap(tester, 'Remove');
    expect(await box.world.accounts.load(), hasLength(1));
  });

  testWidgets('fetches new mail by itself', (tester) async {
    await mail([a]);
    await start(tester);
    box.world.backends[a]!.pages[Folder.inbox] = [
      [line(a, 'fresh')],
    ];
    await tester.pump(refreshEvery);
    await tester.pumpAndSettle();
    expect(find.text('Subject fresh'), findsOneWidget);
  });
}
