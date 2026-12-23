import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/add_account_page.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/main.dart';
import 'package:mail_client/proton/proton_login.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_picker.dart';
import '../support/fakes.dart';

const a = 'a@x.pl';
const b = 'b@x.pl';

void main() {
  late FakeWorld world;

  Future<void> start(WidgetTester tester, List<String> emails) async {
    world = await FakeWorld.of(emails);
    await tester.pumpWidget(MailApp(services: world.services));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  group('writing', () {
    testWidgets('sends from the chosen account', (tester) async {
      await start(tester, [a, b]);
      await tap(tester, 'Write');
      await tap(tester, a);
      await tap(tester, b);
      await tap(tester, 'Send');
      expect(find.text('Say who gets it.'), findsOneWidget);
      await tester.enterText(field('To'), 'nobody');
      await tap(tester, 'Send');
      expect(find.text('"nobody" is not a mail address.'), findsOneWidget);
      await tester.enterText(field('To'), 'z@x.pl');
      await tester.enterText(field('Cc'), 'Cy <c@x.pl>');
      await tester.enterText(field('Subject'), ' Hello ');
      await tester.enterText(find.byKey(const ValueKey('body')), 'Text');

      final gate = world.backends[b]!.gate = Completer();
      await tester.tap(find.text('Send'));
      await tester.pump();
      expect(find.text('Sending…'), findsOneWidget);
      // Neither a second press nor leaving disturbs a message on its way.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Sending…'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Sent.'), findsOneWidget);
      final draft = world.backends[b]!.sent.single;
      expect(draft.subject, 'Hello');
      expect(draft.recipients, ['z@x.pl', 'c@x.pl']);
      expect(world.backends[a]!.sent, isEmpty);
    });

    testWidgets('attaches files', (tester) async {
      final picker = FakePicker();
      AttachedFile file(String name) => AttachedFile(name, Uint8List(3));
      await start(tester, [a]);
      await tap(tester, 'Write');
      final attach = find.byTooltip('Attach files');
      Future<void> pick() async {
        await tester.tap(attach);
        await tester.pumpAndSettle();
      }

      await pick();
      picker.failure = Exception('no dialog');
      await pick();
      expect(find.textContaining('no dialog'), findsOneWidget);
      picker
        ..failure = null
        ..picks = [file('a.png'), file('b.pdf')];
      await pick();
      expect(find.textContaining('no dialog'), findsNothing);
      await tester.tap(find.byTooltip('Remove a.png'));
      await tester.pumpAndSettle();
      expect(find.text('a.png'), findsNothing);

      // Sending waits until the file is there.
      await tester.enterText(field('To'), 'z@x.pl');
      picker
        ..picks = [file('slow.zip')]
        ..gate = Completer();
      await tester.tap(attach);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tap(tester, 'Send');
      expect(world.backends[a]!.sent, isEmpty);
      picker.gate!.complete();
      await tester.pumpAndSettle();
      await tap(tester, 'Send');
      final sent = world.backends[a]!.sent.single;
      expect(sent.attachments.map((f) => f.name), ['b.pdf', 'slow.zip']);
    });

    testWidgets('asks before throwing attached files away', (tester) async {
      final picker = FakePicker()..picks = [AttachedFile('a', Uint8List(1))];
      await start(tester, [a]);
      await tap(tester, 'Write');
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'Throw away');
      expect(find.text('Write'), findsOneWidget);

      // Closing the page while the dialog is open is fine too.
      await tap(tester, 'Write');
      picker.gate = Completer();
      await tester.tap(find.byTooltip('Attach files'));
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      picker.gate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('keeps the text when sending fails', (tester) async {
      await start(tester, [a]);
      await tap(tester, 'Write');
      await tester.enterText(field('To'), 'z@x.pl');
      world.backends[a]!.failure = const MailException('down');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pumpAndSettle();
      expect(find.text('down'), findsOneWidget);
      expect(find.text('z@x.pl'), findsOneWidget);
    });

    testWidgets('asks before throwing a message away', (tester) async {
      await start(tester, [a]);
      await tap(tester, 'Write');
      await tester.enterText(field('Subject'), 'Precious');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'Keep writing');
      expect(find.text('Precious'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'Throw away');
      expect(find.text('Write'), findsOneWidget);
    });

    testWidgets('survives the window closing during a failure', (tester) async {
      await start(tester, [a]);
      await tap(tester, 'Write');
      await tester.enterText(field('To'), 'z@x.pl');
      final backend = world.backends[a]!;
      final gate = backend.gate = Completer();
      await tester.tap(find.text('Send'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      backend.failure = const MailException('down');
      gate.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('adding', () {
    final opened = <String>[];

    // Links go through the plugin, whose channel answers here.
    void catchLinks(WidgetTester tester) {
      opened.clear();
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(channel, (call) async {
          opened.add((call.arguments as Map)['url'] as String);
          return true;
        });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    testWidgets('adds a Gmail account', (tester) async {
      catchLinks(tester);
      await start(tester, []);
      await tap(tester, 'Add account');
      await tap(tester, 'Make an app password');
      expect(opened, ['$appPasswordsPage']);
      await tap(tester, 'Add');
      expect(find.text('Enter a mail address.'), findsOneWidget);
      await tester.enterText(field('Address'), 'New@x.pl');
      await tester.enterText(field('App password'), 'abcd efgh');
      final gate = (world.backends['new@x.pl'] = FakeBackend()).gate =
          Completer();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('Signing in…'), findsOneWidget);
      // The keyboard's own button works while the other one is off.
      tester.widget<TextField>(field('App password')).onSubmitted!('');
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('No messages.'), findsOneWidget);
      final account = (await world.accounts.load()).single;
      expect(account.secrets['password'], 'abcdefgh');
    });

    testWidgets('answers what Proton asks', (tester) async {
      catchLinks(tester);
      await start(tester, [a]);
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tap(tester, 'Add account');
      await tap(tester, 'Proton');
      await tester.enterText(field('Address'), b);
      await tester.enterText(field('Password'), 'pw');

      final answers = <String?>[];
      world.onSignIn = (email, password, ask) async {
        expect((email, password), (b, 'pw'));
        for (final question in [
          PuzzleQuestion(Uri.parse('https://verify.proton.me/?x=1')),
          const CodeQuestion(),
          const MailboxPasswordQuestion(),
        ]) {
          final answer = await ask(question);
          answers.add(answer);
          if (answer == null) throw const MailException('Sign-in cancelled.');
        }
        return account(email, AccountKind.proton);
      };
      final dialog = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );

      await tap(tester, 'Add');
      await tap(tester, 'Cancel');
      expect(find.text('Sign-in cancelled.'), findsOneWidget);
      await tap(tester, 'Add');
      await tap(tester, 'Open puzzle');
      expect(opened, ['https://verify.proton.me/?x=1']);
      await tap(tester, 'Continue');
      await tap(tester, 'Cancel');
      await tap(tester, 'Add');
      await tap(tester, 'Continue');
      expect(find.text('Code from your authenticator app'), findsOneWidget);
      await tester.enterText(dialog, '123456');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Mailbox password'), findsOneWidget);
      await tester.enterText(dialog, 'second');
      await tap(tester, 'Continue');
      expect(answers, [null, '', null, '', '123456', 'second']);
      expect(await world.accounts.load(), hasLength(2));
    });

    testWidgets('forgets a sign-in whose page is gone', (tester) async {
      await start(tester, []);
      Future<void> leaveDuring(Future<Account> Function(Ask ask) work) async {
        final gate = Completer<void>();
        world.onSignIn = (_, _, ask) async {
          await gate.future;
          return await work(ask);
        };
        await tap(tester, 'Add account');
        await tap(tester, 'Proton');
        await tester.enterText(field('Address'), b);
        await tester.enterText(field('Password'), 'pw');
        await tester.tap(find.text('Add'));
        await tester.pump();
        await tester.pageBack();
        await tester.pumpAndSettle();
        gate.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      String? answer = 'none yet';
      await leaveDuring((ask) async {
        answer = await ask(const CodeQuestion());
        throw const MailException('Sign-in cancelled.');
      });
      expect(answer, isNull);
      expect(await world.accounts.load(), isEmpty);

      // One that still succeeds is stored, so it has to show up as well.
      await leaveDuring(
        (_) => world.services.addAccount(
          kind: AccountKind.gmail,
          email: b,
          password: 'pw',
          ask: (_) async => null,
        ),
      );
      expect(find.text('No messages.'), findsOneWidget);
    });
  });

  testWidgets('looks for new mail when it comes back', (tester) async {
    await start(tester, [a]);
    world.backends[a]!.pages[Folder.inbox] = [
      [line(a, 'fresh')],
    ];
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
    expect(find.text('Subject fresh'), findsOneWidget);
  });
}
