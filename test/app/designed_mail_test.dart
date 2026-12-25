import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/designed_mail.dart';
import 'package:mail_client/app/mail_widgets.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';

void main() {
  final links = <String>[];

  // Every picture is 60 x 40 by itself.
  Future<void> show(WidgetTester tester, String html, {double width = 416}) {
    links.clear();
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 900);
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DesignedMail(
              message: MailMessage(summary: line('a@x.pl', '1'), html: html),
              picture: (img, _) => SizedBox(
                key: ValueKey(img.attributes['alt']!),
                width: 60,
                height: 40,
              ),
              onLink: links.add,
            ),
          ),
        ),
      ),
    );
  }

  Rect picture(WidgetTester tester, String label) =>
      tester.getRect(find.byKey(ValueKey(label)));
  Rect text(WidgetTester tester, String words) =>
      tester.getRect(find.text(words, findRichText: true));

  testWidgets('puts a ticket where its sender put it', (tester) async {
    await show(tester, '''
<table width="100%" cellpadding="0" cellspacing="0"><tr>
<td width="30%" align="center" rowspan="2">
<img src="cid:qr" width="100" height="100" alt="QR"></td>
<td width="70%" valign="top">Debiut</td></tr>
<tr><td align="right">D6, D7</td></tr>
<tr><td colspan="2"><a href="https://a.pl/">The rules</a></td></tr>
</table>''');
    // 400 px are left between the edges: 120 for the code.
    expect(picture(tester, 'QR').size, const Size(100, 100));
    expect(picture(tester, 'QR').left, 18);
    expect(text(tester, 'Debiut').left, 128);
    expect(text(tester, 'Debiut').top, 8);
    expect(text(tester, 'D6, D7').right, 408);
    expect(
      text(tester, 'The rules').top,
      greaterThanOrEqualTo(picture(tester, 'QR').bottom),
    );
    await tester.tapOnText(find.textRange.ofSubstring('The rules'));
    expect(links, ['https://a.pl/']);
  });

  testWidgets('gives pictures the size the mail asks for', (tester) async {
    await show(tester, '''
<table width="100%" cellpadding="0" cellspacing="0">
<tr><td><img src="cid:a" alt="own"></td></tr>
<tr><td><img src="cid:a" alt="large" width="800" height="200"></td></tr>
<tr><td><img src="cid:a" alt="share" style="width: 50%"></td></tr>
<tr><td><img src="cid:a" alt="most" width="800" style="width: 100%; max-width: 300px">
</td></tr>
<tr><td align="right"><img src="cid:a" alt="right" width="100" height="10"></td></tr>
<tr><td><img src="cid:a" alt="speck" width="1" height="1"></td></tr>
</table>''');
    expect(picture(tester, 'own').size, const Size(60, 40));
    expect(picture(tester, 'large').size, const Size(400, 100));
    expect(picture(tester, 'share').size, const Size(200, 40));
    expect(picture(tester, 'most').size, const Size(300, 40));
    expect(picture(tester, 'right').right, 408);
    expect(find.byKey(const ValueKey('speck')), findsNothing);
  });

  testWidgets('shows a logo beside empty columns whole', (tester) async {
    await show(tester, '''
<table width="100%" cellpadding="0" cellspacing="0"><tr>
<th width="25%"><table cellpadding="0" cellspacing="0"><tr>
<td style="padding: 0 5px"><img src="cid:a" alt="logo" width="202" height="24"></td>
</tr></table></th>
<th width="25%"><table width="100%"><tr><td></td></tr></table></th>
<th width="50%">Hi</th></tr></table>''');
    expect(picture(tester, 'logo').size, const Size(202, 24));
    expect(text(tester, 'Hi').right, lessThanOrEqualTo(408));
  });

  testWidgets('a picture stands on the line of the text', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            PictureSize(width: 10, height: 100, child: SizedBox()),
            PictureSize(width: 80, height: 20, child: SizedBox()),
          ],
        ),
      ),
    );
    final small = find.byType(PictureSize).last;
    expect(tester.getRect(small).bottom, 100);
    final box = tester.renderObject<RenderBox>(small);
    expect(box.getMinIntrinsicHeight(40), 10);
    expect(box.getMaxIntrinsicHeight(40), 10);
  });

  testWidgets('shows a design that is too wide smaller', (tester) async {
    String signs(int count) =>
        '''
<table cellpadding="0" cellspacing="0"><tr>
${[for (var i = 0; i < count; i++) '<td><img src="cid:a" alt="$i" width="64" height="64"></td>'].join()}
</tr></table>''';
    await show(tester, signs(8));
    expect(picture(tester, '7').right, moreOrLessEquals(408));
    expect(picture(tester, '0').width, moreOrLessEquals(50));
    // Never so small that nobody can read it: the columns shrink instead.
    await show(tester, signs(20));
    expect(picture(tester, '19').right, moreOrLessEquals(408));
    // A wider page has room for all of it.
    await show(tester, signs(8), width: 900);
    expect(picture(tester, '0').width, 64);
  });

  testWidgets('puts flexible boxes beside or below each other', (tester) async {
    await show(tester, '''
<table width="100%"><tr><td>
<div style="display: flex; justify-content: space-between; align-items: center">
<div>one</div><div>two<br>lines</div></div>
<div style="display: flex; flex-direction: column">
<div>three</div><div>four</div></div></td></tr></table>''');
    final [one, two, three, four] = [
      for (final words in ['one', 'two\nlines', 'three', 'four'])
        text(tester, words),
    ];
    expect(one.left, 11);
    expect(two.right, 405);
    expect(one.center.dy, two.center.dy);
    expect(three.top, greaterThanOrEqualTo(two.bottom));
    expect(four.top, greaterThanOrEqualTo(three.bottom));
  });

  testWidgets('leaves out what it cannot draw', (tester) async {
    await show(tester, '''
<table><tr><td style="background-image: url(https://x.pl/a.png)">
One</td></tr>
</table>''');
    expect(text(tester, 'One').left, 11);
    expect(find.byType(Image), findsNothing);
  });
}
