import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mail_client/app/designed_mail.dart';
import 'package:mail_client/app/file_view.dart';
import 'package:mail_client/app/home_page.dart';
import 'package:mail_client/app/message_body.dart';
import 'package:mail_client/app/message_files.dart';
import 'package:mail_client/core/body_text.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_pdf.dart';
import '../support/fake_picker.dart';
import '../support/fakes.dart';

const a = 'a@x.pl';

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const Color(0xffff0000), BlendMode.src);
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  late FakeWorld world;
  late FakeBackend backend;
  late Uint8List photo;
  late Uint8List speck;
  final junk = Uint8List.fromList([1, 2, 3]);
  final web = <String, Uint8List>{};
  final asked = <String>[];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    photo = await _png(80, 40);
    speck = await _png(1, 1);
  });

  setUp(() async {
    web.clear();
    asked.clear();
    world = await FakeWorld.of([a]);
    backend = world.backends[a]!
      ..pages[Folder.inbox] = [
        [line(a, '1')],
      ];
  });

  void mail(String html, List<(Attachment, Uint8List)> files) {
    backend
      ..messages['1'] = MailMessage(
        summary: line(a, '1'),
        html: html,
        attachments: [for (final (file, _) in files) file],
      )
      ..files['1'] = [
        for (final (file, bytes) in files) AttachedFile(file.name, bytes),
      ];
  }

  // Pictures decode outside of the test's own time.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.tap(what);
    await settle(tester);
  }

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(services: world.services, openLink: (_) async => true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Subject 1'));
    await settle(tester);
  }

  // Runs [body] with a web made of [web].
  Future<void> online(Future<void> Function() body) =>
      http.runWithClient(body, () {
        return MockClient((request) async {
          asked.add('${request.url}');
          final bytes = web['${request.url}'];
          return bytes == null
              ? http.Response('', 404)
              : http.Response.bytes(bytes, 200);
        });
      });

  Finder picture(String label) => find.byWidgetPredicate(
    (widget) => widget is MailPicture && widget.label == label,
  );
  Finder image(String label) =>
      find.descendant(of: picture(label), matching: find.byType(Image));

  testWidgets('shows pictures inside the text', (tester) async {
    mail(
      '''
<p>Hello</p>
<img src="cid:logo%40x" width="60" height="50" alt="Logo">
<a href="https://a.pl/"><img src="http://x.pl/shop.png" alt="Shop"></a>
<img src="data:image/png;base64,${base64Encode(photo)}" width="700"
 alt="Wide">
<img src="https://x.pl/speck.png" alt="Speck">
<img src="https://x.pl/junk.png" alt="Junk">
<img src="https://x.pl/gone.png" alt="Gone">
<img src="cid:lost" alt="Lost">''',
      [
        (
          const Attachment('logo.png', type: 'image/png', contentId: 'logo@x'),
          photo,
        ),
      ],
    );
    web['https://x.pl/shop.png'] = photo;
    web['https://x.pl/speck.png'] = speck;
    web['https://x.pl/junk.png'] = junk;
    await online(() => open(tester));

    expect(tester.getSize(image('Logo')), const Size(60, 50));
    expect(tester.getSize(image('Shop')), const Size(80, 40));
    // Never wider than the text.
    expect(tester.getSize(image('Wide')).width, 384);
    expect(tester.getSize(picture('Speck')), Size.zero);
    for (final label in ['Junk', 'Gone', 'Lost']) {
      expect(image(label), findsNothing);
      expect(find.text(label), findsOneWidget);
    }
    expect(asked, [
      'https://x.pl/shop.png',
      'https://x.pl/speck.png',
      'https://x.pl/junk.png',
      'https://x.pl/gone.png',
    ]);
    // What the text shows needs no button.
    expect(find.text('Save logo.png'), findsNothing);
    expect(find.byType(FilePreview), findsNothing);

    await tap(tester, picture('Shop'));
    expect(find.text('https://a.pl/'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    // Without a link or a file it is shown large.
    await tap(tester, picture('Wide'));
    expect(find.byType(FilePage), findsNothing);
    expect(find.byType(AppPhotoViewer), findsOneWidget);
    await tap(tester, find.byTooltip('Close'));

    final picker = FakePicker();
    await tap(tester, picture('Logo'));
    expect(find.text('logo.png'), findsOneWidget);
    await tap(tester, find.byTooltip('Save'));
    expect(picker.saved.single.bytes, photo);
    expect(backend.fetched, [0]);
  });

  // Holds [what] and gives the size of the picture that opens.
  Future<Size> hold(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.longPress(what);
    await settle(tester);
    final large = find.descendant(
      of: find.byType(AppPhotoViewer),
      matching: find.byType(Image),
    );
    final size = tester.getRect(large).size;
    await tap(tester, find.byTooltip('Close'));
    expect(large, findsNothing);
    return size;
  }

  testWidgets('a held picture fills the screen', (tester) async {
    mail(
      '<a href="https://a.pl/"><img src="https://x.pl/qr.png" alt="QR"></a>',
      [(const Attachment('photo.png', type: 'image/png'), photo)],
    );
    web['https://x.pl/qr.png'] = photo;
    await online(() => open(tester));
    // 80 px and the room around them are as wide as the screen.
    final whole = moreOrLessEquals(400 * 80 / 112);
    expect((await hold(tester, picture('QR'))).width, whole);
    expect(
      (await hold(
        tester,
        find.descendant(
          of: find.byType(FilePreview),
          matching: find.byType(Image),
        ),
      )).width,
      whole,
    );
    expect(find.text('https://a.pl/'), findsNothing);
  });

  testWidgets('shows a design with its pictures', (tester) async {
    mail(
      '''
<table width="100%"><tr>
<td><img src="cid:qr" width="50" height="50" alt="QR"></td>
<td><a href="https://a.pl/"><img src="https://x.pl/shop.png" alt="Shop"></a>
</td>
<td><img src="https://x.pl/star.png" alt="Star"></td>
</tr><tr>
<td><img src="https://x.pl/speck.png" width="1" height="1" alt="Speck"></td>
<td><img alt="Nothing"><img src="file:///a.png" alt="Mine"><img src="https://x.pl/gone.png" alt="Gone"></td>
<td><a href="https://b.pl/">Rules</a> <a href="javascript:x()">Trick</a></td>
</tr></table>''',
      [(const Attachment('qr.png', type: 'image/png', contentId: 'qr'), photo)],
    );
    web['https://x.pl/shop.png'] = photo;
    web['https://x.pl/star.png'] = photo;
    await online(() => open(tester));

    expect(find.byType(DesignedMail), findsOneWidget);
    expect(tester.getSize(image('QR')), const Size(50, 50));
    // The mail says nothing about this one.
    expect(tester.getSize(image('Shop')), const Size(80, 40));
    expect(find.textContaining('Nothing', findRichText: true), findsOneWidget);
    expect(find.text('Mine'), findsOneWidget);
    expect(find.text('Gone'), findsOneWidget);
    // Nobody hears of the pixel.
    expect(asked, [
      'https://x.pl/shop.png',
      'https://x.pl/star.png',
      'https://x.pl/gone.png',
    ]);

    await hold(tester, picture('QR'));
    await hold(tester, picture('Shop'));
    await tap(tester, picture('Shop'));
    expect(find.text('https://a.pl/'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    await tap(tester, picture('Star'));
    expect(find.byType(AppPhotoViewer), findsOneWidget);
    await tap(tester, find.byTooltip('Close'));

    await tester.tapOnText(find.textRange.ofSubstring('Trick'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tapOnText(find.textRange.ofSubstring('Rules'));
    await settle(tester);
    expect(find.text('https://b.pl/'), findsOneWidget);
    await tap(tester, find.text('Cancel'));

    await tap(tester, picture('QR'));
    expect(find.byType(FilePage), findsOneWidget);
  });

  testWidgets('falls back to the words when a picture is broken', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MailPicture(
          picture: Picture(Uri.parse('cid:a')),
          bytes: Future.syncValue(junk),
          standIn: const Text('words'),
          label: 'words',
        ),
      ),
    );
    await settle(tester);
    expect(find.text('words'), findsOneWidget);
  });

  testWidgets('shows files below the text', (tester) async {
    final pdf = FakePdf(tester);
    mail('Hello', [
      (const Attachment('photo.png', type: 'image/png'), photo),
      (const Attachment('huge.png', type: 'image/png', size: 20000000), photo),
      (const Attachment('ticket.pdf', type: 'application/pdf'), _pages(3)),
      (const Attachment('notes.txt', type: 'text/plain'), _letters(5000)),
      (const Attachment('bill.zip', type: 'application/zip'), junk),
      (const Attachment('junk.png', type: 'image/png'), junk),
      (const Attachment('junk.pdf', type: 'application/pdf'), _pages(255)),
    ]);
    await open(tester);
    Finder preview(String name) => find.byWidgetPredicate(
      (widget) => widget is FilePreview && widget.name == name,
    );
    Finder sorry(Finder where) => find.descendant(
      of: where,
      matching: find.textContaining('cannot be shown here'),
    );

    for (final name in ['photo.png', 'ticket.pdf', 'notes.txt']) {
      expect(preview(name), findsOneWidget);
      expect(sorry(preview(name)), findsNothing);
    }
    expect(sorry(preview('junk.png')), findsOneWidget);
    expect(sorry(preview('junk.pdf')), findsOneWidget);
    expect(preview('huge.png'), findsNothing);
    expect(preview('bill.zip'), findsNothing);
    expect(find.text('Save bill.zip'), findsOneWidget);
    expect(find.text('Open'), findsNWidgets(6));
    expect(find.textContaining('Save the file to read'), findsOneWidget);
    // One after the other, and only what is shown.
    expect(backend.fetched, [0, 2, 3, 5, 6]);
    expect(pdf.drawn, [(0, 149), (0, 1238)]);

    // All pages of a PDF, each as large as wanted.
    pdf.drawn.clear();
    await tap(tester, preview('ticket.pdf'));
    // The list only grows once the page before is drawn.
    for (var i = 0; i < 2; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -2000));
      await settle(tester);
    }
    expect(pdf.drawn.map((d) => d.$1).toSet(), {0, 1, 2});
    // The end stays in view: pages do not change their height while they load.
    pdf.drawn.clear();
    await tester.tap(find.byKey(const ValueKey(2)));
    await settle(tester);
    expect(find.text('Page 3'), findsOneWidget);
    expect(pdf.drawn, [(2, 149), (2, 2476)]);
    await tester.pageBack();
    await settle(tester);
    await tester.pageBack();
    await settle(tester);

    await tap(tester, preview('notes.txt'));
    expect(find.byType(SelectableText), findsOneWidget);
    expect(find.text('n' * 5000), findsOneWidget);
    await tester.pageBack();
    await settle(tester);

    // The second "Open" belongs to the picture that was too large to fetch.
    await tap(tester, find.text('Open').at(1));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(backend.fetched, [0, 2, 3, 5, 6, 1]);
    await tester.pageBack();
    await settle(tester);

    for (final name in ['junk.png', 'junk.pdf']) {
      await tap(tester, preview(name));
      expect(sorry(find.byType(FilePage)), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
    }
  });

  testWidgets('keeps posters small', (tester) async {
    final pdf = FakePdf(tester)..size = const Size(100, 10000);
    mail('', [
      (const Attachment('long.pdf', type: 'application/pdf'), _pages(1)),
    ]);
    await open(tester);
    // Four times as high as a page is wide.
    expect(pdf.drawn.last, (0, 50));
  });

  testWidgets('says why a file does not come and tries again', (tester) async {
    mail('Hello', [(const Attachment('photo.png', type: 'image/png'), photo)]);
    final there = backend.files.remove('1')!;
    await open(tester);
    expect(find.text('This is gone.'), findsOneWidget);
    backend.files['1'] = there;
    await tap(tester, find.text('Open'));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(backend.fetched, [0, 0]);
  });

  test('fetches nothing more once the message is closed', () async {
    final gate = Completer<void>();
    final fetched = <int>[];
    final files = MessageFiles(
      MailMessage(
        summary: line(a, '1'),
        attachments: const [Attachment('a'), Attachment('b')],
      ),
      (index) async {
        fetched.add(index);
        await gate.future;
        return AttachedFile('$index', junk);
      },
    );
    final first = files.later(0);
    final second = files.later(1);
    await pumpEventQueue();
    files.close();
    final closed = expectLater(second, throwsA(isA<MailException>()));
    gate.complete();
    expect((await first).name, '0');
    await closed;
    expect(fetched, [0]);
  });

  test('finds the file behind an address', () {
    final files = MessageFiles(
      MailMessage(
        summary: line(a, '1'),
        attachments: const [
          Attachment('a'),
          Attachment('b', contentId: 'b c@x'),
          Attachment('c', contentId: 'c%FF'),
        ],
      ),
      (_) => throw UnimplementedError(),
    );
    int? at(String source) => files.indexOf(Picture(Uri.parse(source)));
    expect(at('cid:b%20c@x'), 1);
    expect(at('cid:c%FF'), 2);
    expect(at('cid:'), isNull);
    expect(at('cid:other'), isNull);
    expect(at('https://x.pl/b'), isNull);
  });
}

Uint8List _pages(int count) => Uint8List.fromList([count]);

Uint8List _letters(int count) => utf8.encode('n' * count);
