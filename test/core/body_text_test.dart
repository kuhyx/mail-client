import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/body_text.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

MailMessage _mail({String text = '', String html = ''}) =>
    MailMessage(summary: line('a@x.pl', '1'), text: text, html: html);

String _html(String html) => bodyText(_mail(html: html));

void main() {
  test('finds links in plain text and leaves punctuation outside', () {
    final parts = bodyParts(
      _mail(
        text:
            'See https://a.pl/x. (Or http://b.pl/y) '
            'https://c.pl/z_(q) end https://[bad',
      ),
    );
    expect(parts.map((p) => p.link).nonNulls.map((u) => '$u'), [
      'https://a.pl/x',
      'http://b.pl/y',
      'https://c.pl/z_(q)',
    ]);
    expect(parts.map((p) => p.text).join(), contains('end https://[bad'));
    expect(bodyParts(_mail(text: 'https://a.pl')).single.text, 'https://a.pl');
  });

  test('prefers the plain text and copes with no body', () {
    expect(bodyText(_mail(text: 'plain', html: '<p>rich</p>')), 'plain');
    expect(bodyText(_mail()), '');
    // Mail ends its lines with CRLF.
    expect(bodyText(_mail(text: 'one\r\n\r\ntwo\r\n')), 'one\n\ntwo');
  });

  test('lays HTML out as text', () {
    expect(
      _html('<p>One\n two</p><p>Three<br>four</p>'),
      'One two\n\nThree\nfour',
    );
    expect(_html('<div>a</div><div><br></div><div>b</div>'), 'a\n\nb');
    expect(
      _html('<ul><li>x</li><li>y</li></ul>'),
      '•x\n•y'.replaceAll('•', '• '),
    );
    expect(_html('<table><tr><td>a</td><td>b</td></tr></table>'), 'a b');
    expect(_html('<pre>one\ntwo</pre>'), 'one\ntwo');
    expect(_html('<b>bo</b>ld&nbsp;\u200btext<!-- no -->'), 'bold text');
  });

  test('drops scripts, styles and hidden text', () {
    expect(
      _html(
        '<style>p{}</style><script>x()</script>'
        '<div style="display: none">preview</div>shown',
      ),
      'shown',
    );
  });

  test('keeps the targets of links', () {
    expect(_html('<a href="https://a.pl/">here</a>'), 'here <https://a.pl/>');
    expect(_html('<a href="javascript:x()">no</a>'), 'no');
    expect(_html('<a>none</a>'), 'none');
    expect(
      _html('<a href="https://a.pl/"><img alt="Shop"></a>'),
      'Shop <https://a.pl/>',
    );
    expect(
      _html('<a href="https://a.pl/"><img></a>'),
      '[picture] <https://a.pl/>',
    );
  });

  group('for the screen', () {
    List<Picture> pictures(String html) => [
      for (final part in screenParts(_mail(html: html))) ?part.picture,
    ];

    test('keeps pictures in their place, with their links', () {
      final parts = screenParts(
        _mail(
          text: 'plain',
          html: '''
<p>Hi <img src="cid:logo@x" alt=" Logo "></p>
<a href="https://a.pl/"><img src="http://x.pl/a.png"></a>''',
        ),
      );
      expect(parts.map((p) => (p.text, '${p.link}', '${p.picture?.source}')), [
        ('Hi', 'null', 'null'),
        (' ', 'null', 'null'),
        ('Logo', 'null', 'cid:logo@x'),
        ('\n\n', 'null', 'null'),
        // Never over an open line.
        ('[picture]', 'https://a.pl/', 'https://x.pl/a.png'),
      ]);
    });

    test('prefers the plain text when there is no picture', () {
      const html = '<b>rich</b><img src="file:///etc/passwd"><img>';
      final parts = screenParts(_mail(text: 'plain', html: html));
      expect(parts.single.text, 'plain');
    });

    test('leaves out what only reports back or makes room', () {
      expect(
        pictures('''
<img src="https://x.pl/1" width="1" height="1">
<img src="https://x.pl/2" style="width: 0px">
<img src="https://x.pl/3" height="2">
<img src="https://x.pl/4" style="display:none">
<div style="display:none"><img src="https://x.pl/5"></div>'''),
        isEmpty,
      );
    });

    test('reads sizes; the style wins over the attribute', () {
      final sizes = pictures(
        '''
<img src="cid:a" width="40" height="20.5">
<img src="cid:b" width="40" style="max-width:9px; width: 30px">
<img src="cid:c" width="100%" height="auto">''',
      ).map((p) => (p.width, p.height));
      expect(sizes, [(40, 20.5), (30, null), (null, null)]);
    });

    test('puts pictures on the colour the sender meant', () {
      final colours = pictures(
        '''
<img src="cid:a">
<table bgcolor="#102030"><tr><td><img src="cid:b"></td>
<td style="background: #Fa0 none"><img src="cid:c"></td>
<td style="color: red; background-color: rgb(1, 2, 999)">
<img src="cid:d"></td>
<td bgcolor="nonsense"><img src="cid:e"></td></tr></table>''',
      ).map((p) => p.background);
      expect(colours, [
        0xffffffff,
        0xff102030,
        0xffffaa00,
        0xff0102ff,
        0xff102030,
      ]);
    });
  });
}
