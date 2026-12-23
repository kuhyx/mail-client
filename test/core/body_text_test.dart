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
}
