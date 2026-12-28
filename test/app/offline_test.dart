import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/compose_page.dart';
import 'package:mail_client/app/home_page.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/mailbox_app.dart';

const a = 'a@x.pl';

void main() {
  final box = MailboxApp();
  final MailboxApp(:start, :tap, :press, :mail) = box;

  // Closes the app.
  Future<void> close(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  Future<void> later(WidgetTester tester) async {
    await tester.pump(retryEvery);
    await tester.pumpAndSettle();
  }

  Future<void> write(WidgetTester tester, String to) async {
    await tap(tester, 'Write');
    await tester.enterText(find.widgetWithText(TextField, 'To').first, to);
    await tap(tester, 'Send');
  }

  testWidgets('reads, moves and sends without a connection', (tester) async {
    await mail([a]);
    final backend = box.world.backends[a]!;
    await start(tester);
    await close(tester);
    box.world.connect(on: false);
    await start(tester);
    expect(find.textContaining('Saved mail is shown.'), findsOneWidget);
    expect(find.text('Show'), findsNothing);

    await tap(tester, 'Subject 1');
    expect(find.textContaining('bill.zip'), findsOneWidget);
    await press(tester, 'Archive');
    expect(
      find.text('Message will be archived once you are online.'),
      findsOneWidget,
    );
    expect(find.text('Subject 1'), findsNothing);
    expect(find.textContaining('1 change will be made'), findsOneWidget);
    await write(tester, 'zoe@x.pl');
    expect(find.text('The mail goes out once you are online.'), findsOneWidget);
    expect(find.textContaining('2 changes will be made'), findsOneWidget);
    await tap(tester, 'Show');
    expect(find.text('Archive'), findsOneWidget);
    expect(find.text('Subject 1'), findsOneWidget);
    expect(find.textContaining('To: zoe@x.pl'), findsOneWidget);

    box.world.connect(on: true);
    await later(tester);
    expect(find.text('Nothing waits any more.'), findsOneWidget);
    expect(backend.moved[Place.archive], ['1']);
    expect(backend.sent, hasLength(1));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('No connection'), findsNothing);
  });

  testWidgets('gives up what waits, but not the text of a mail', (
    tester,
  ) async {
    await mail([a]);
    final backend = box.world.backends[a]!;
    await start(tester);
    box.world.connect(on: false);
    await tap(tester, 'Subject 1');
    await press(tester, 'Delete');
    await write(tester, 'zoe@x.pl');
    await tap(tester, 'Show');
    expect(find.text('Move to the trash'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(find.text('Move to the trash'), findsNothing);
    await tap(tester, 'Edit');
    expect(find.byType(ComposePage), findsOneWidget);
    expect(find.text('zoe@x.pl'), findsOneWidget);
    // Leaving asks first: this is the only copy.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await close(tester);
    box.world.connect(on: true);
    await start(tester);
    expect(backend.sent, isEmpty);
    expect(backend.moved, isEmpty);
    expect(find.text('Subject 1'), findsOneWidget);
  });

  testWidgets('says when it is too late to give up', (tester) async {
    await mail([a]);
    final backend = box.world.backends[a]!;
    await start(tester);
    box.world.connect(on: false);
    await write(tester, 'zoe@x.pl');
    await tap(tester, 'Show');
    // On its way right now.
    final gate = backend.gate = Completer();
    box.world.connect(on: true);
    await tester.pump(retryEvery);
    await tap(tester, 'Edit');
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('It was done just now.'), findsOneWidget);
    expect(backend.sent, hasLength(1));
    expect(find.byType(ComposePage), findsNothing);
  });

  testWidgets('lets the user decide about what the server refused', (
    tester,
  ) async {
    await mail([a]);
    final backend = box.world.backends[a]!;
    await start(tester);
    box.world.connect(on: false);
    await write(tester, 'zoe@x.pl');
    backend.failure = const MailException('No such address.');
    await later(tester);
    expect(find.textContaining('1 change could not be made.'), findsOneWidget);
    await tap(tester, 'Show');
    expect(find.text('No such address.'), findsOneWidget);
    backend.failure = null;
    await tap(tester, 'Try again');
    expect(backend.sent, hasLength(1));
    expect(find.text('Nothing waits any more.'), findsOneWidget);
  });

  testWidgets('shows stars and moves that wait', (tester) async {
    await mail([a]);
    final backend = box.world.backends[a]!;
    backend.pages[Folder.spam] = [
      [line(a, 'bad')],
    ];
    await start(tester);
    await press(tester, 'Open navigation menu');
    await tap(tester, 'Spam');
    await press(tester, 'Select all');
    await press(tester, 'Move selected to inbox');
    box.world.connect(on: false);
    await tap(tester, 'Undo');
    await press(tester, 'Open navigation menu');
    await tap(tester, 'Inbox');
    Future<void> star(String tooltip) async {
      await tester.tap(find.byTooltip(tooltip).last);
      await tester.pumpAndSettle();
    }

    await star('Star');
    await tap(tester, 'Show');
    expect(find.text('Move back'), findsOneWidget);
    expect(find.text('Star'), findsOneWidget);
    expect(find.text('Subject 2'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    box.world.connect(on: true);
    await later(tester);
    expect(backend.moved[Place.spam], ['bad']);
    expect(backend.stars, [('2', true)]);
    box.world.connect(on: false);
    await star('Remove star');
    await tap(tester, 'Show');
    expect(find.text('Remove star'), findsOneWidget);
  });

  testWidgets('undoes a move once there is a connection', (tester) async {
    await mail([a]);
    final backend = box.world.backends[a]!;
    await start(tester);
    await tap(tester, 'Subject 1');
    await press(tester, 'Delete');
    box.world.connect(on: false);
    await tap(tester, 'Undo');
    expect(find.text('This is undone once you are online.'), findsOneWidget);
    await tap(tester, 'Show');
    expect(find.text('Move to inbox'), findsOneWidget);
    box.world.connect(on: true);
    await later(tester);
    expect(backend.moved[Place.inbox], ['1']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Subject 1'), findsOneWidget);
  });

  testWidgets('says that a removed account loses what waits', (tester) async {
    await mail([a]);
    await start(tester);
    box.world.connect(on: false);
    await write(tester, 'zoe@x.pl');
    await press(tester, 'Open navigation menu');
    await press(tester, 'Remove $a');
    expect(find.textContaining('still waits'), findsOneWidget);
    await tap(tester, 'Remove');
    expect(await box.world.accounts.load(), isEmpty);
  });

  testWidgets('has Android finish the work of a closed app', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    const channel = MethodChannel('mail_client/waiting');
    final messenger = tester.binding.defaultBinaryMessenger;
    final asked = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      asked.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    // What a job does; whether something is left.
    Future<Object?> job([String work = 'finish']) async {
      final answer = messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(work)),
        null,
      );
      await tester.pumpAndSettle();
      return channel.codec.decodeEnvelope((await answer)!);
    }

    await mail([a]);
    await start(tester);
    expect(asked, isEmpty);
    box.world.connect(on: false);
    await write(tester, 'zoe@x.pl');
    await tap(tester, 'Subject 1');
    await press(tester, 'Archive');
    expect(asked, ['schedule']);
    expect(await job(), isTrue);
    box.world.connect(on: true);
    expect(await job(), isFalse);
    expect(box.world.backends[a]!.sent, hasLength(1));
    expect(box.world.backends[a]!.moved[Place.archive], ['1']);
    expect(asked, ['schedule']);

    // The other job is for new mail.
    final news = line(a, '3', minute: 9);
    final backend = box.world.backends[a]!;
    backend.pages[Folder.inbox]!.first.insert(0, news);
    backend.messages['3'] = MailMessage(summary: news);
    expect(await job('collect'), isNull);
    expect(await box.world.mail.message(news), isNotNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
