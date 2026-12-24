import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/home_page.dart';
import 'package:mail_client/app/message_body.dart';
import 'package:mail_client/app/reader.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/main.dart' as app;
import 'package:material_ui/material_ui.dart';

import '../support/fake_picker.dart';
import '../support/fakes.dart';

const a = 'a@x.pl';
const b = 'b@x.pl';

void main() {
  late FakeWorld world;
  final opened = <Uri>[];
  var linkWorks = true;

  Future<void> start(WidgetTester tester, {double width = 400}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 900);
    addTearDown(tester.view.reset);
    opened.clear();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: HomePage(
          services: world.services,
          openLink: (link) async {
            opened.add(link);
            return linkWorks;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String tooltip) async {
    await tester.tap(find.byTooltip(tooltip));
    await tester.pumpAndSettle();
  }

  Future<void> mail(List<String> emails) async {
    world = await FakeWorld.of(emails);
    for (final email in emails) {
      final unread = line(email, '1', unread: true);
      world.backends[email]!
        ..pages[Folder.inbox] = [
          [unread, line(email, '2', minute: -9)],
        ]
        ..messages['1'] = MailMessage(
          summary: unread,
          cc: const [Address('cy@x.pl')],
          html: 'Hi <a href="https://evil.pl/">bank</a>',
          attachments: const [Attachment('bill.zip')],
        );
    }
  }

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
    world.store.value = 'broken';
    await start(tester);
    world.store.value = null;
    await tap(tester, 'Try again');
    expect(find.text('Add account'), findsOneWidget);
  });

  testWidgets('reads a message on a phone and answers it', (tester) async {
    await mail([a, b]);
    await start(tester);
    expect(find.text('Ann'), findsNWidgets(4));
    expect(find.text(a), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey((a, '1'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('bill.zip'), findsOneWidget);
    expect(world.backends[a]!.marked, ['1']);

    await press(tester, 'Reply all');
    expect(find.text('cy@x.pl'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('body')), 'Fine.');
    await tap(tester, 'Send');
    final sent = world.backends[a]!.sent.single;
    expect(sent.subject, 'Re: Subject 1');
    expect(sent.body, 'Fine.');
    expect(sent.replyTo?.summary.id, '1');
    expect(find.text('Sent.'), findsOneWidget);
    await press(tester, 'Reply');
    expect(find.text('cy@x.pl'), findsNothing);
  });

  testWidgets('leaves the screen of a phone to the mail', (tester) async {
    await mail([a]);
    world.backends[a]!.messages['1'] = MailMessage(
      summary: line(a, '1'),
      cc: const [Address('cy@x.pl')],
      text: 'One\n\nTwo\n \n\n\nThree',
      attachments: const [Attachment('bill.zip'), Attachment('b.zip')],
    );
    await start(tester);
    // The gesture bar of the phone.
    tester.view.padding = const FakeViewPadding(top: 50, bottom: 20);
    await tap(tester, 'Subject 1');

    // Below the status bar: one slim row, then the subject, then the mail.
    final body = tester.getRect(find.byType(MessageBody));
    expect(tester.getRect(find.byType(AppBar)).bottom, 90);
    expect(tester.getRect(find.text('Subject 1')).top, 90);
    expect(body.top, 114);
    expect((body.left, body.right), (8, 392));
    expect(find.byType(Divider), findsNothing);
    // Three lines of 20 and two gaps of half a line.
    expect(body.height, 80);
    // The files come after the text.
    expect(tester.getRect(find.text('Save bill.zip')).top, greaterThan(194));

    // Sender and time stand in the bar; a tap shows the rest.
    expect(find.textContaining('Ann · '), findsOneWidget);
    expect(find.textContaining(' · 2 files'), findsOneWidget);
    expect(find.text('ann@x.pl'), findsOneWidget);
    expect(find.textContaining('Cc: cy@x.pl'), findsNothing);
    await press(tester, 'Sender and recipients');
    expect(
      find.textContaining('From: Ann <ann@x.pl>\nTo: $a\nCc: cy@x.pl\n'),
      findsOneWidget,
    );
    await press(tester, 'Sender and recipients');
    expect(find.textContaining('Cc: cy@x.pl'), findsNothing);
  });

  testWidgets('fits its bar into a narrow phone with large text', (
    tester,
  ) async {
    await mail([a]);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await start(tester, width: 320);
    await tap(tester, 'Subject 1');
    expect(find.byTooltip('Reply all'), findsOneWidget);
    expect(tester.getSize(find.byType(AppBar)).height, 40);
    expect(tester.takeException(), isNull);
  });

  // With Android's bold text setting every line is bold.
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

  testWidgets('shows where a link leads before opening it', (tester) async {
    await mail([a]);
    await start(tester);
    await tap(tester, 'Subject 1');
    Future<void> tapLink() async {
      final body = tester
          .stateList<EditableTextState>(find.byType(EditableText))
          .map((state) => state.renderEditable)
          .last;
      final at = body.plainText.indexOf('bank');
      final box = body
          .getBoxesForSelection(
            TextSelection(baseOffset: at, extentOffset: at + 4),
          )
          .single
          .toRect();
      await tester.tapAt(body.localToGlobal(box.center));
      await tester.pumpAndSettle();
    }

    await tapLink();
    expect(find.text('https://evil.pl/'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(opened, isEmpty);
    await tapLink();
    await tap(tester, 'Open');
    expect(opened, [Uri.parse('https://evil.pl/')]);
    linkWorks = false;
    addTearDown(() => linkWorks = true);
    await tapLink();
    await tap(tester, 'Open');
    expect(find.textContaining('No app on this device'), findsOneWidget);
  });

  testWidgets('shows both panes on a wide window', (tester) async {
    await mail([a]);
    world.backends[a]!.messages['2'] = MailMessage(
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

  testWidgets('retries a message that fails to load', (tester) async {
    await mail([a]);
    final backend = world.backends[a]!;
    await start(tester);
    final message = backend.messages.remove('1')!;
    await tap(tester, 'Subject 1');
    expect(find.text('This is gone.'), findsOneWidget);
    // Nothing to answer or to move yet.
    await press(tester, 'Reply');
    await press(tester, 'Delete');
    expect(find.text('This is gone.'), findsOneWidget);
    expect(backend.moved, isEmpty);
    backend.messages['1'] = message;
    await tap(tester, 'Try again');
    expect(find.textContaining('bill.zip'), findsOneWidget);
  });

  testWidgets('saves the files of a message', (tester) async {
    await mail([a]);
    final picker = FakePicker();
    world.backends[a]!.files['1'] = [
      AttachedFile('../bill.zip', Uint8List.fromList([1, 2])),
    ];
    await start(tester);
    await tap(tester, 'Subject 1');
    final backend = world.backends[a]!..failure = const MailException('down');
    await tap(tester, 'Save bill.zip');
    expect(find.textContaining('down'), findsOneWidget);
    backend.failure = null;
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    await tap(tester, 'Save bill.zip');
    expect(find.text('Saved.'), findsOneWidget);
    expect(picker.saved.single.name, 'bill.zip');
    expect(picker.saved.single.bytes, [1, 2]);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();

    picker.saves = false;
    await tap(tester, 'Save bill.zip');
    expect(find.byType(SnackBar), findsNothing);
    expect(picker.saved, hasLength(1));
    // Once after the failure, not once per save.
    expect(backend.fetched, [0, 0]);
  });

  testWidgets('deletes and archives the open message', (tester) async {
    await mail([a]);
    final moved = world.backends[a]!.moved;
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
    final backend = world.backends[a]!;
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
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey((b, '2'))));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await press(tester, 'Clear selection');
    await tester.longPress(find.byKey(const ValueKey((b, '2'))));
    await tester.pumpAndSettle();
    await press(tester, 'Archive selected');
    expect(world.backends[b]!.moved[Place.archive], ['2']);
    // A double tap must not hit another button.
    final place = tester.getCenter(find.byTooltip('Select all'));
    await press(tester, 'Select all');
    expect(find.text('3 selected'), findsOneWidget);
    expect(tester.getCenter(find.byTooltip('Select all')), place);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsOneWidget);
    await press(tester, 'Select all');
    await press(tester, 'Delete selected');
    expect(world.backends[a]!.moved[Place.trash], ['1', '2']);
    expect(find.text('3 messages moved to the trash.'), findsOneWidget);
    expect(find.text('No messages.'), findsOneWidget);
  });

  testWidgets('shows folders, accounts, problems and older mail', (
    tester,
  ) async {
    await mail([a, b]);
    world.backends[b]!.failure = const MailException('down');
    world.backends[a]!.pages[Folder.sent] = [
      [
        for (var i = 0; i < pageSize; i++)
          line(a, 's$i', minute: -i, to: const [Address('z@x.pl', 'Zoe')]),
      ],
      [line(a, 'oldest', minute: -99)],
    ];
    await start(tester);
    expect(find.textContaining('down'), findsOneWidget);
    world.backends[b]!.failure = null;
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
    await tester.scrollUntilVisible(find.text('Load older messages'), 500);
    await tap(tester, 'Load older messages');
    await tester.scrollUntilVisible(find.text('Subject oldest'), 500);

    await menu(b);
    expect(find.text('No messages.'), findsOneWidget);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove $b'));
    await tester.pumpAndSettle();
    await tap(tester, 'Cancel');
    await tester.tap(find.byTooltip('Remove $b'));
    await tester.pumpAndSettle();
    await tap(tester, 'Remove');
    expect(await world.accounts.load(), hasLength(1));
  });

  testWidgets('fetches new mail by itself', (tester) async {
    await mail([a]);
    await start(tester);
    world.backends[a]!.pages[Folder.inbox] = [
      [line(a, 'fresh')],
    ];
    await tester.pump(refreshEvery);
    await tester.pumpAndSettle();
    expect(find.text('Subject fresh'), findsOneWidget);
  });
}
