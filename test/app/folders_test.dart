import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/home_page.dart';
import 'package:mail_client/app/message_list.dart';
import 'package:mail_client/app/reader.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/mailbox_app.dart';

const a = 'a@x.pl';

void main() {
  final box = MailboxApp();
  final MailboxApp(:start, :tap, :press, :mail) = box;

  Future<void> show(WidgetTester tester, String folder) async {
    await press(tester, 'Menu');
    await tap(tester, folder);
  }

  Future<void> swipe(WidgetTester tester, String id, double by) async {
    await tester.drag(find.byKey(ValueKey((a, id))), Offset(by, 0));
    await tester.pumpAndSettle();
  }

  Finder inRow(String id, String tooltip) => find.descendant(
    of: find.descendant(
      of: find.byType(MessageList),
      matching: find.byKey(ValueKey((a, id))),
    ),
    matching: find.byTooltip(tooltip),
  );

  /// The star button of the selection bar; the rows have their own.
  Future<void> bar(WidgetTester tester, String tooltip) async {
    await tester.tap(
      find.descendant(
        // The page's buttons float in the corner, in a Wrap.
        of: find.byType(Wrap),
        matching: find.byTooltip(tooltip),
      ),
    );
    await tester.pumpAndSettle();
  }

  // One message in each folder but the inbox.
  Future<FakeBackend> folders() async {
    await mail([a]);
    final backend = box.world.backends[a]!;
    for (final folder in Folder.values) {
      if (folder == Folder.inbox) continue;
      final only = line(a, folder.name, starred: folder == Folder.starred);
      backend.pages[folder] = [
        [only],
      ];
      backend.messages[folder.name] = MailMessage(summary: only);
    }
    return backend;
  }

  testWidgets('shows each folder', (tester) async {
    await folders();
    await start(tester);
    for (final (title, id) in [
      ('Starred', 'starred'),
      ('Sent', 'sent'),
      ('Archive', 'archive'),
      ('Spam', 'spam'),
      ('Trash', 'trash'),
      ('Inbox', '1'),
    ]) {
      await show(tester, title);
      expect(find.widgetWithText(MessageList, title), findsOneWidget);
      expect(find.text('Subject $id'), findsOneWidget);
      expect(find.textContaining('To: '), findsNWidgets(id == 'sent' ? 1 : 0));
      // The services hide the stars of spam and removed mail.
      final stars = id != 'spam' && id != 'trash';
      final star = id == 'starred' ? 'Unstar' : 'Star';
      expect(inRow(id, star), stars ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('moves mail back to the inbox', (tester) async {
    final backend = await folders();
    await start(tester);
    await show(tester, 'Archive');
    await swipe(tester, 'archive', 300);
    expect(backend.moved[Place.inbox], ['archive']);
    expect(find.text('Restored'), findsOneWidget);
    await tap(tester, 'Undo');
    expect(backend.moved[Place.archive], ['archive']);

    await show(tester, 'Spam');
    await tap(tester, 'Subject spam');
    expect(find.byTooltip('Archive'), findsNothing);
    expect(find.byTooltip('Star'), findsNothing);
    await press(tester, 'Restore');
    expect(find.byType(Reader), findsNothing);
    expect(backend.moved[Place.inbox], ['archive', 'spam']);

    await show(tester, 'Trash');
    // It is there already.
    await swipe(tester, 'trash', -300);
    expect(backend.moved[Place.trash], isNull);
    await press(tester, 'All');
    expect(find.byTooltip('Delete'), findsNothing);
    expect(find.byTooltip('Star'), findsNothing);
    await press(tester, 'Restore');
    expect(backend.moved[Place.inbox], ['archive', 'spam', 'trash']);
    expect(find.text('Empty'), findsOneWidget);

    // A swipe could mean the star or the message.
    await show(tester, 'Starred');
    await swipe(tester, 'starred', -300);
    await swipe(tester, 'starred', 300);
    expect(backend.moved[Place.trash], isNull);
    expect(find.text('Subject starred'), findsOneWidget);
  });

  testWidgets('gives stars in the list and takes them back', (tester) async {
    final backend = await folders();
    await start(tester);
    await tester.tap(inRow('2', 'Star'));
    await tester.pumpAndSettle();
    expect(backend.stars, [('2', true)]);
    expect(find.byType(Reader), findsNothing);
    expect(inRow('2', 'Unstar'), findsOneWidget);

    backend.failure = const MailException('down');
    await tester.tap(inRow('2', 'Unstar'));
    await tester.pumpAndSettle();
    expect(find.text('down'), findsOneWidget);
    expect(inRow('2', 'Unstar'), findsOneWidget);
    backend.failure = null;

    await show(tester, 'Starred');
    expect(find.text('Subject 2'), findsOneWidget);
    await tester.tap(inRow('2', 'Unstar'));
    await tester.pumpAndSettle();
    // It stays for a moment, in case that was a slip.
    await tester.tap(inRow('2', 'Star'));
    await tester.pumpAndSettle();
    expect(backend.stars, [('2', true), ('2', false), ('2', true)]);
    await tester.tap(inRow('2', 'Unstar'));
    await tester.pumpAndSettle();
    await press(tester, 'Refresh');
    expect(find.text('Subject 2'), findsNothing);
  });

  testWidgets('gives a star to all selected messages', (tester) async {
    final backend = await folders();
    await start(tester);
    await tester.tap(inRow('1', 'Star'));
    await tester.pumpAndSettle();
    await press(tester, 'All');
    final title = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text('2'), matching: find.byType(RichText)),
    );
    expect(title.didExceedMaxLines, isFalse);
    // One of them has none yet.
    await bar(tester, 'Star');
    expect(find.text('Inbox'), findsOneWidget);
    expect(find.byTooltip('Unstar'), findsNWidgets(2));
    await press(tester, 'All');
    await bar(tester, 'Unstar');
    expect(find.byTooltip('Star'), findsNWidgets(2));
    expect(backend.stars.sublist(1), [
      ('1', true),
      ('2', true),
      ('1', false),
      ('2', false),
    ]);
  });

  testWidgets('stars the open message', (tester) async {
    final backend = await folders();
    await start(tester);
    await tap(tester, 'Subject 1');
    await press(tester, 'Star');
    expect(backend.stars, [('1', true)]);
    expect(find.byTooltip('Unstar'), findsOneWidget);
    backend.failure = const MailException('down');
    await press(tester, 'Unstar');
    expect(find.text('down'), findsOneWidget);
    expect(find.byTooltip('Unstar'), findsOneWidget);
    backend.failure = null;
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // It leaves the list, but stays open and can have its star back.
    await show(tester, 'Starred');
    await tap(tester, 'Subject 1');
    await press(tester, 'Unstar');
    await tester.pump(refreshEvery);
    await tester.pumpAndSettle();
    await press(tester, 'Star');
    expect(find.byTooltip('Unstar'), findsOneWidget);
    expect(backend.stars.sublist(1), [('1', false), ('1', true)]);
  });

  testWidgets('shows the star of the list beside it too', (tester) async {
    await folders();
    await start(tester, width: 1200);
    await tap(tester, 'Subject 1');
    await tester.tap(inRow('1', 'Star'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Unstar'), findsNWidgets(2));
  });
}
