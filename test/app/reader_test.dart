import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/message_body.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_picker.dart';
import '../support/fakes.dart';
import '../support/mailbox_app.dart';

const a = 'a@x.pl';
const b = 'b@x.pl';

void main() {
  final box = MailboxApp();
  final MailboxApp(:start, :tap, :press, :mail) = box;

  testWidgets('reads a message on a phone and answers it', (tester) async {
    await mail([a, b]);
    await start(tester);
    expect(find.text('Ann'), findsNWidgets(4));
    expect(find.text(a), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey((a, '1'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('bill.zip'), findsOneWidget);
    expect(box.world.backends[a]!.marked, ['1']);

    await press(tester, 'Everyone');
    expect(find.text('cy@x.pl'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('body')), 'Fine.');
    await tap(tester, 'Send');
    final sent = box.world.backends[a]!.sent.single;
    expect(sent.subject, 'Re: Subject 1');
    expect(sent.body, 'Fine.');
    expect(sent.replyTo?.summary.id, '1');
    expect(find.text('Sent'), findsOneWidget);
    await press(tester, 'Reply');
    expect(find.text('cy@x.pl'), findsNothing);
  });

  testWidgets('leaves the screen of a phone to the mail', (tester) async {
    await mail([a]);
    box.world.backends[a]!.messages['1'] = MailMessage(
      summary: line(a, '1'),
      cc: const [Address('cy@x.pl')],
      text: 'One\n\nTwo\n \n\n\nThree',
      attachments: const [Attachment('bill.zip'), Attachment('b.zip')],
    );
    await start(tester);
    // The gesture bar of the phone.
    tester.view.padding = const FakeViewPadding(top: 50, bottom: 20);
    await tap(tester, 'Subject 1');

    // Right below the status bar: one row, then the subject, then the mail.
    final body = tester.getRect(find.byType(MessageBody));
    expect(tester.getRect(find.textContaining('Ann · ')).top, 50);
    // The star is as high as a finger, so the subject stands in its middle.
    expect(tester.getRect(find.byTooltip('Star')).height, 48);
    expect(tester.getRect(find.text('Subject 1')).top, 99);
    expect(body.top, 137);
    // A design has the whole width; text keeps away from the edges.
    expect((body.left, body.right), (0, 400));
    final text = tester.getRect(find.textContaining('Three'));
    expect((text.left, text.right), (8, 392));
    expect(find.byType(Divider), findsNothing);
    // Three lines of 20 and two gaps of half a line.
    expect(body.height, 80);
    // The files come after the text.
    expect(tester.getRect(find.text('Save bill.zip')).top, greaterThan(210));

    // Sender and time stand first; a tap shows the rest.
    expect(find.textContaining('Ann · '), findsOneWidget);
    expect(find.textContaining(' · 2 files'), findsOneWidget);
    expect(find.text('ann@x.pl'), findsOneWidget);
    expect(find.textContaining('Cc: cy@x.pl'), findsNothing);
    await press(tester, 'Details');
    expect(
      find.textContaining('From: Ann <ann@x.pl>\nTo: $a\nCc: cy@x.pl\n'),
      findsOneWidget,
    );
    await press(tester, 'Details');
    expect(find.textContaining('Cc: cy@x.pl'), findsNothing);
  });

  testWidgets('fits its buttons into a narrow phone with large text', (
    tester,
  ) async {
    await mail([a]);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await start(tester, width: 320);
    await tap(tester, 'Subject 1');
    expect(find.byTooltip('Everyone'), findsOneWidget);
    for (final tooltip in ['Everyone', 'Reply', 'Archive', 'Delete']) {
      final button = tester.getRect(find.byTooltip(tooltip));
      expect(button.left, greaterThanOrEqualTo(0));
      expect(button.right, lessThanOrEqualTo(320));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps Send above the keyboard', (tester) async {
    await mail([a]);
    await start(tester);
    await tap(tester, 'Subject 1');
    await press(tester, 'Reply');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Send')).bottom, lessThanOrEqualTo(600));
  });

  // With Android's bold text setting every line is bold.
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
    expect(box.opened, isEmpty);
    await tapLink();
    await tap(tester, 'Open');
    expect(box.opened, [Uri.parse('https://evil.pl/')]);
    box.linkWorks = false;
    addTearDown(() => box.linkWorks = true);
    await tapLink();
    await tap(tester, 'Open');
    expect(find.text('Unsupported'), findsOneWidget);
  });

  testWidgets('retries a message that fails to load', (tester) async {
    await mail([a]);
    final backend = box.world.backends[a]!;
    final message = backend.messages.remove('1')!;
    await start(tester);
    await tap(tester, 'Subject 1');
    expect(find.text('This is gone.'), findsOneWidget);
    // Nothing to answer or to move yet.
    await press(tester, 'Reply');
    await press(tester, 'Delete');
    expect(find.text('This is gone.'), findsOneWidget);
    expect(backend.moved, isEmpty);
    backend.messages['1'] = message;
    await tap(tester, 'Retry');
    expect(find.textContaining('bill.zip'), findsOneWidget);
  });

  testWidgets('saves the files of a message', (tester) async {
    await mail([a]);
    final picker = FakePicker();
    final backend = box.world.backends[a]!;
    await start(tester);
    await tap(tester, 'Subject 1');
    backend
      ..files['1'] = [
        AttachedFile('../bill.zip', Uint8List.fromList([1, 2])),
      ]
      ..failure = const MailException('down');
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
    // To keep it, for the first tap, and once after that; not once per save.
    expect(backend.fetched, [0, 0, 0]);
  });
}
