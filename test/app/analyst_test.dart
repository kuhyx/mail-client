import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/analyst.dart';
import 'package:mail_client/app/message_files.dart';
import 'package:mail_client/core/analysis.dart';
import 'package:mail_client/core/claude.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/mailbox_app.dart';

const a = 'a@x.pl';

Map<String, Object> _answer(String verdict, {List<String> steps = const []}) =>
    {
      'verdict': verdict,
      'answer': 'The answer.',
      'steps': steps,
      'summary': steps.isEmpty ? '' : 'The rest.',
    };

/// A picture, with [size] bytes in all: what follows its end does no harm.
Future<Uint8List> _png(int size) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xffff0000), .src);
  final image = await recorder.endRecording().toImage(80, 40);
  final data = await image.toByteData(format: .png);
  return Uint8List(size)..setAll(0, data!.buffer.asUint8List());
}

void main() {
  final box = MailboxApp();
  final MailboxApp(:start, :tap, :press, :mail) = box;
  const button = 'Ask Claude: do I need to do anything?';

  testWidgets('Claude says what to do about a mail', (tester) async {
    await mail([a]);
    final asked = <ClaudeAsk>[];
    final answer = Completer<Object?>();
    box.world
      ..backends[a]!.files['1'] = [
        AttachedFile('bill.zip', Uint8List.fromList([80, 75, 0])),
      ]
      ..claude = (ask, _) {
        asked.add(ask);
        return answer.future;
      };
    await start(tester);
    await tap(tester, 'Subject 1');
    await tester.tap(find.byTooltip(button));
    await tester.pump();
    expect(find.text('Claude is reading the mail …'), findsOneWidget);

    // It goes on while the mail is closed.
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    answer.complete(_answer('act', steps: ['Pay 120 PLN', 'Reply']));
    await tester.pumpAndSettle();
    await tap(tester, 'Subject 1');
    expect(find.text('You need to do something'), findsOneWidget);
    expect(
      find.textContaining(
        'The answer.\n\n1. Pay 120 PLN\n2. Reply\n\nThe rest.\n\n'
        'Not read: bill.zip.\n',
      ),
      findsOneWidget,
    );
    expect(asked.single.prompt, contains('Hi bank <https://evil.pl/>'));
    expect(asked.single.prompt, contains('cannot read it: bill.zip'));

    await press(tester, 'Close the answer');
    expect(find.text('You need to do something'), findsNothing);
  });

  testWidgets('tells mails apart that want nothing', (tester) async {
    await mail([a]);
    box.world.backends[a]!.messages['1'] = MailMessage(
      summary: line(a, '1'),
      text: 'Hi',
    );
    var verdict = '';
    box.world.claude = (_, _) async => _answer(verdict);
    await start(tester);
    await tap(tester, 'Subject 1');
    for (final (next, title) in [
      ('nothing', 'Nothing to do'),
      ('maybe', 'You may need to do something'),
    ]) {
      verdict = next;
      await press(tester, button);
      expect(find.text(title), findsOneWidget);
      await press(tester, 'Close the answer');
    }
  });

  testWidgets('says why there is no answer, and tries again', (tester) async {
    await mail([a]);
    box.world.backends[a]!.messages['1'] = MailMessage(
      summary: line(a, '1'),
      text: 'Hi',
    );
    var tries = 0;
    box.world.claude = (_, _) async => tries++ == 0
        ? throw const MailException('Your plan is used up.')
        : _answer('nothing');
    await start(tester);
    await tap(tester, 'Subject 1');
    await press(tester, button);
    expect(find.text('Claude did not answer'), findsOneWidget);
    expect(find.text('Your plan is used up.'), findsOneWidget);
    await tap(tester, 'Try again');
    expect(find.text('Nothing to do'), findsOneWidget);
  });

  testWidgets('stops when told to', (tester) async {
    await mail([a]);
    box.world.backends[a]!.messages['1'] = MailMessage(
      summary: line(a, '1'),
      text: 'Hi',
    );
    var stopped = 0;
    box.world.claude = (_, stop) async {
      await stop;
      stopped++;
      throw const MailException('Stopped.');
    };
    await start(tester);
    await tap(tester, 'Subject 1');
    await tester.tap(find.byTooltip(button));
    await tester.pump();
    await press(tester, 'Stop Claude');
    expect(stopped, 1);
    expect(find.textContaining('Claude'), findsNothing);

    await tester.tap(find.byTooltip(button));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(stopped, 2);
  });

  testWidgets('has no button where there is no Claude', (tester) async {
    await mail([a]);
    await start(tester);
    await tap(tester, 'Subject 1');
    expect(find.byTooltip(button), findsNothing);
  });

  group('without a screen', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    test('Claude gets the pictures that lie on the web', () async {
      final photo = await _png(10000);
      final logo = await _png(9999);
      final asked = <ClaudeAsk>[];
      final analyst = Analyst((ask, _) async {
        asked.add(ask);
        return _answer('nothing');
      });
      addTearDown(analyst.dispose);
      final head = line(a, '1');
      Future<void> read(String html) => analyst.read(
        head,
        MessageFiles(
          MailMessage(
            summary: head,
            html: html,
            attachments: const [
              Attachment('a.txt'),
              Attachment('in.png', contentId: 'in'),
            ],
          ),
          (index) async =>
              AttachedFile('$index.txt', utf8.encode('File $index')),
          keep: (source, _) async => switch (source.path) {
            '/photo' => photo,
            '/logo' => logo,
            _ => throw const MailException('This is gone.'),
          },
        ),
      );
      await read(
        [
          for (final source in [
            'https://x.pl/photo',
            'https://x.pl/photo',
            'https://x.pl/logo',
            'cid:in',
            'https://x.pl/gone',
          ])
            '<img src="$source">',
        ].join(),
      );
      expect(asked.single.files.map((file) => file.name), [
        '1-0.txt',
        '2-1.txt',
        '3-picture in the text.png',
      ]);
      expect(analyst.of(head)!.analysis!.notRead, ['1 picture']);

      await read(
        '<img src="https://x.pl/1"><img src="https://x.pl/2"> ${'long ' * 50000}',
      );
      expect(analyst.of(head)!.analysis!.notRead, [
        '2 pictures',
        'the end of the text',
      ]);
      expect(analyst.of(head)!.analysis!.verdict, Verdict.nothing);
    });

    test('nobody asks for a mail that was closed meanwhile', () async {
      var asked = 0;
      final analyst = Analyst((_, _) async => asked++);
      final head = line(a, '1');
      final gate = Completer<AttachedFile>();
      final reading = analyst.read(
        head,
        MessageFiles(
          MailMessage(summary: head, attachments: const [Attachment('a')]),
          (_) => gate.future,
          keep: (_, fetch) => fetch(),
        ),
      );
      analyst
        ..close(head)
        ..dispose();
      gate.complete(AttachedFile('a', Uint8List(0)));
      await reading;
      expect(asked, 0);
    });
  });
}
