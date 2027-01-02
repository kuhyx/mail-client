import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:design_system/design_system.dart' show AppTap;
import 'package:design_system/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/main.dart';
import 'package:mail_client/proton/proton_login.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_pdf.dart';
import '../support/fakes.dart';

const a = 'a@x.pl';
const b = 'b@x.pl';

/// The font the app is drawn in. The test's own font has no bold: the engine
/// fattens it past its box, where the contrast sample takes the smear for the
/// background.
Future<void> _loadRoboto() async {
  final dir =
      '${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/artifacts/material_fonts';
  final loader = FontLoader('Roboto');
  for (final weight in ['Regular', 'Medium', 'Bold']) {
    final bytes = File('$dir/Roboto-$weight.ttf').readAsBytes();
    loader.addFont(bytes.then(ByteData.sublistView));
  }
  await loader.load();
}

void main() {
  late FakeWorld world;
  setUpAll(_loadRoboto);

  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> start(
    WidgetTester tester,
    List<String> emails, {
    double width = 400,
    void Function()? prepare,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 850);
    addTearDown(tester.view.reset);
    world = await FakeWorld.of(emails);
    for (final email in emails) {
      final unread = line(email, '1', unread: true, starred: true);
      world.backends[email]!
        ..pages[Folder.inbox] = [
          [unread, line(email, '2', minute: -9)],
          [line(email, '3', minute: -20)],
        ]
        ..messages['1'] = MailMessage(
          summary: unread,
          cc: const [Address('cy@x.pl')],
          html: 'Hi <a href="https://example.com/">bank</a>',
          attachments: const [
            Attachment('note.txt'),
            Attachment('bill.zip'),
            Attachment('scan.pdf'),
            Attachment('broken.pdf'),
          ],
        )
        ..files['1'] = [
          AttachedFile('note.txt', utf8.encode('A made-up note.')),
          AttachedFile('bill.zip', Uint8List.fromList([80, 75, 0])),
          AttachedFile('scan.pdf', Uint8List.fromList([2])),
          AttachedFile('broken.pdf', Uint8List.fromList([255])),
        ]
        ..messages['2'] = MailMessage(
          summary: line(email, '2', minute: -9),
          html:
              '<table width="600" bgcolor="#ffffff"><tr> '
              '<td style="color:#999999">Faint offer</td> '
              '<td><a href="https://example.com/">See it</a></td> '
              '</tr></table>',
        );
    }
    FakePdf(tester);
    // Android's job that finishes waiting changes.
    const jobs = MethodChannel('mail_client/waiting');
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(jobs, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(jobs, null));
    prepare?.call();
    await tester.pumpWidget(MailApp(services: world.services));
    await frames(tester);
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await frames(tester);
  }

  Future<void> press(WidgetTester tester, String tooltip) async {
    await tester.tap(find.byTooltip(tooltip).first);
    await frames(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await frames(tester);
  }

  testWidgets('list, selection, menu and removal', (tester) async {
    await start(tester, [a, b]);
    await expectWcagAaa(tester);
    await tester.tap(find.byType(Checkbox).first);
    await frames(tester);
    await expectWcagAaa(tester);
    await press(tester, 'Clear');
    await press(tester, 'Menu');
    // The menu is an overlay, not a route: the check would measure the button
    // under it against the menu.
    await expectWcagAaa(
      tester,
      except: {
        find.byType(FloatingActionButton):
            'covered by the open menu; measured in the states before',
      },
    );
    if (find.byTooltip('Remove $a').evaluate().isEmpty) {
      await press(tester, 'Menu');
    }
    await press(tester, 'Remove $a');
    await expectWcagAaa(tester);
  });

  testWidgets('wide window', (tester) async {
    await start(tester, [a], width: 1280);
    await expectWcagAaa(tester);
    await tap(tester, 'Subject 1');
    await expectWcagAaa(tester);
  });

  testWidgets('empty folder, failure and offline', (tester) async {
    await start(tester, [a], prepare: () => world.backends[a]!.pages.clear());
    await expectWcagAaa(tester);
    world.backends[a]!.failure = const MailException('The server is down.');
    await press(tester, 'Refresh');
    await expectWcagAaa(tester);
    world.connect(on: false);
    await press(tester, 'Refresh');
    await expectWcagAaa(tester);
  });

  testWidgets('waiting changes', (tester) async {
    await start(tester, [a]);
    world.connect(on: false);
    await tester.drag(
      find.byKey(const ValueKey((a, '1'))),
      const Offset(-300, 0),
    );
    await frames(tester);
    // A toast keeps the ink of the theme it was shown in (design_system),
    // and the check changes the theme.
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
        .removeCurrentSnackBar();
    await frames(tester);
    await expectWcagAaa(tester);
    await tap(tester, 'Show');
    await expectWcagAaa(tester);
    world.backends[a]!.failure = const MailException('Refused.');
    await tester.pump(const Duration(minutes: 2));
    await frames(tester);
    await expectWcagAaa(tester);
  });

  testWidgets('a message, its files and a link', (tester) async {
    await start(tester, [a]);
    await tap(tester, 'Subject 1');
    await expectWcagAaa(tester);
    await tap(tester, 'bank');
    await expectWcagAaa(tester);
    await tap(tester, 'Cancel');
    // The title over a preview opens the file; bill.zip has none.
    for (final name in ['note.txt', 'scan.pdf', 'broken.pdf']) {
      await tester.ensureVisible(find.text(name));
      await frames(tester);
      await tap(tester, name);
      await expectWcagAaa(tester);
      if (name == 'scan.pdf') {
        // One page, large enough to zoom into.
        await tester.tap(
          find.byWidgetPredicate((w) => w is AppTap && w.label == 'Page 1'),
        );
        await frames(tester);
        await expectWcagAaa(tester);
        await back(tester);
      }
      await back(tester);
    }
  });

  testWidgets('a link grows as the text around it, once', (tester) async {
    await start(tester, [a]);
    for (final (subject, words) in [
      ('Subject 1', 'bank'),
      ('Subject 2', 'See it'),
    ]) {
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tap(tester, subject);
      double height() =>
          tester.getRect(find.text(words, findRichText: true)).height;
      final small = height();
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await frames(tester);
      expect(height() / small, closeTo(2, 0.3), reason: words);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await back(tester);
    }
  });

  testWidgets('a designed message and one that is gone', (tester) async {
    await start(tester, [a]);
    await tap(tester, 'Subject 2');
    await expectWcagAaa(tester);
    await back(tester);
    world.backends[a]!.messages.remove('2');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MailApp(services: world.services));
    await frames(tester);
    world.backends[a]!.failure = const MailException('This is gone.');
    await tap(tester, 'Subject 1');
    await expectWcagAaa(tester);
  });

  testWidgets('a message as shops write them', (tester) async {
    await start(tester, [a]);
    final old = world.backends[a]!.messages['2']!;
    world.backends[a]!.messages['2'] = MailMessage(
      summary: old.summary,
      html: '''
<style>.small { font-size: 11px; color: #aaa } .small a { color: #aaa }</style>
<body bgcolor="#f4f4f4"><center>
<table width="600" bgcolor="#ffffff" cellpadding="0" cellspacing="0">
<tr><td style="background: url(top.png) #e60023; padding: 20px">
<h1 style="color: #ffffff">Winter sale</h1></td></tr>
<tr><td>Hello, <font color="#ff9900">only today</font>: see
<a href="https://x.pl/1" style="color: #ff9900">coats</a>,
<a href="https://x.pl/2" style="color: #1a73e8; text-decoration: none">hats</a>
and <a href="https://x.pl/3">shoes</a>.</td></tr>
<tr><td align="center"><table><tr><td bgcolor="#1a73e8">
<a href="https://x.pl/4" style="color: #fff">Buy now</a></td></tr></table>
</td></tr>
<tr><td><table width="100%"><tr>
<td width="50%"><b style="color: #888">Coat</b><br>120 PLN</td>
<td width="50%"><b style="color: #888">Hat</b><br>40 PLN</td></tr></table></td>
</tr>
<tr bgcolor="#333333"><td class="small">You get this because you once bought
something. <a href="https://x.pl/5">Stop these</a> |
<a href="https://x.pl/6">Privacy</a></td></tr>
</table></center></body>''',
    );
    await tap(tester, 'Subject 2');
    await expectWcagAaa(tester);
  });

  testWidgets('what Claude says', (tester) async {
    final answer = Completer<Object?>();
    await start(tester, [
      a,
    ], prepare: () => world.claude = (ask, _) => answer.future);
    await tap(tester, 'Subject 1');
    await press(tester, 'Claude');
    await expectWcagAaa(tester);
    answer.complete({
      'verdict': 'act',
      'answer': 'Pay the bill by Friday.',
      'steps': ['Open the bank.', 'Send 120 PLN.'],
      'summary': 'A made-up bill.',
    });
    await frames(tester);
    await expectWcagAaa(tester);
  });

  testWidgets('Claude fails', (tester) async {
    await start(
      tester,
      [a],
      prepare: () =>
          world.claude = (ask, _) async =>
              throw const MailException('Claude is not signed in.'),
    );
    await tap(tester, 'Subject 1');
    await press(tester, 'Claude');
    await expectWcagAaa(tester);
  });

  testWidgets('writing', (tester) async {
    await start(tester, [a, b]);
    await tap(tester, 'Write');
    await expectWcagAaa(tester);
    await press(tester, 'From');
    await expectWcagAaa(tester);
    if (find.text(b).evaluate().isEmpty) await press(tester, 'From');
    await tap(tester, b);
    await tap(tester, 'Send');
    await expectWcagAaa(tester);
    await tester.enterText(find.byType(TextField).first, 'z@x.pl');
    await frames(tester);
    await back(tester);
    await expectWcagAaa(tester);
    await tap(tester, 'Keep');
    world.backends[b]!.failure = const MailException('The server said no.');
    await tap(tester, 'Send');
    await expectWcagAaa(tester);
  });

  testWidgets('adding accounts', (tester) async {
    await start(tester, []);
    await expectWcagAaa(tester);
    await tap(tester, 'Add');
    await expectWcagAaa(tester);
    await tap(tester, 'Proton');
    await expectWcagAaa(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Address'), b);
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'pw');
    world.onSignIn = (email, password, ask) async {
      await ask(PuzzleQuestion(Uri.parse('https://verify.proton.me/?x=1')));
      await ask(const CodeQuestion());
      await ask(const MailboxPasswordQuestion());
      throw const MailException('Sign-in cancelled.');
    };
    await tap(tester, 'Add');
    await expectWcagAaa(tester);
    await tap(tester, 'Continue');
    await expectWcagAaa(tester);
    await tap(tester, 'Continue');
    await expectWcagAaa(tester);
    await tap(tester, 'Continue');
    await expectWcagAaa(tester);
  });

  testWidgets('a broken keyring', (tester) async {
    await start(tester, [], prepare: () => world.store.value = 'broken');
    await expectWcagAaa(tester);
  });
}
