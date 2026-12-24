import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/home_page.dart';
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

    await tap(tester, 'Reply all');
    expect(find.text('cy@x.pl'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('body')), 'Fine.');
    await tap(tester, 'Send');
    final sent = world.backends[a]!.sent.single;
    expect(sent.subject, 'Re: Subject 1');
    expect(sent.body, 'Fine.');
    expect(sent.replyTo?.summary.id, '1');
    expect(find.text('Sent.'), findsOneWidget);
    await tap(tester, 'Reply');
    expect(find.text('cy@x.pl'), findsNothing);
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
    expect(find.text('Reply all'), findsNothing);
    final reader = tester.getRect(find.byType(Reader));
    expect(reader.top, tester.getRect(find.byType(AppBar)).bottom);
    expect(reader.bottom, 900);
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
    await tap(tester, 'Delete');
    expect(find.byType(Reader), findsNothing);
    expect(find.text('Subject 1'), findsNothing);
    expect(find.text('Message moved to the trash.'), findsOneWidget);
    await tap(tester, 'Undo');
    expect(moved[Place.inbox], ['1']);
    await tester.pumpWidget(const SizedBox());
    await start(tester, width: 1200);
    await tap(tester, 'Subject 1');
    await tap(tester, 'Archive');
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
    Future<void> press(String tooltip) async {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey((b, '2'))));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await press('Clear selection');
    await tester.longPress(find.byKey(const ValueKey((b, '2'))));
    await tester.pumpAndSettle();
    await press('Archive selected');
    expect(world.backends[b]!.moved[Place.archive], ['2']);
    // A double tap must not hit another button.
    final place = tester.getCenter(find.byTooltip('Select all'));
    await press('Select all');
    expect(find.text('3 selected'), findsOneWidget);
    expect(tester.getCenter(find.byTooltip('Select all')), place);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Inbox'), findsOneWidget);
    await press('Select all');
    await press('Delete selected');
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
