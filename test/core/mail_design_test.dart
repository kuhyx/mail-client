import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart';
import 'package:mail_client/core/mail_design.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

void main() {
  MailMessage mail(String html) =>
      MailMessage(summary: line('a@x.pl', '1'), html: html);
  Document design(String html, {double width = 400}) =>
      parse(designOf(mail(html), width: width));
  // The styles of the element with [id].
  Map<String, String> look(Document page, String id) => {
    for (final said in page.getElementById(id)!.attributes['style']!.split(';'))
      if (said.split(': ') case [final name, final value]) name.trim(): value,
  };

  test('only a mail with a table has a design', () {
    expect(hasDesign(mail('<p>Hello</p>')), isFalse);
    expect(hasDesign(mail('<table><tr><td>Hello</table>')), isTrue);
  });

  test('puts the style sheets on the elements', () {
    final page = design('''
<style>
@font-face { font-family: X; src: url(x.woff) }
p { color: maroon; margin: 0 !important }
p { font-size: 12px }
#own { color: darkgreen }
.big { color: navy; font-size: 20px }
p:hover { color: black }
</style>
<p id="own" class="big" style="margin: 9px">1</p>
<p id="plain">2</p>
<a id="link" href="https://a.pl/">3</a><a id="name">4</a>''');
    expect(look(page, 'own'), {
      'color': 'darkgreen',
      'font-size': '20px',
      'margin': '0',
    });
    expect(look(page, 'plain')['color'], 'maroon');
    expect(look(page, 'link')['text-decoration'], 'underline');
    expect(look(page, 'name'), isEmpty);
    expect(page.querySelector('style'), isNull);
  });

  test('says normal letters the way the drawing understands it', () {
    final page = design('''
<table><tr><th><p id="thin" style="font-weight:Normal">1</p>
<p id="bold" style="font-weight:bold">2</p></th></tr></table>''');
    expect(look(page, 'thin')['font-weight'], '400');
    expect(look(page, 'bold')['font-weight'], 'bold');
  });

  test('takes the rules for the width of the page', () {
    const html = '''
<style>
@media only screen and (max-width: 480px) { p { color: maroon } }
@media (min-width: 481px) { p { color: navy } }
@media print { p { margin: 1px } }
@media not screen { p { margin: 2px } }
@media (orientation: landscape) { p { margin: 3px } }
@media (min-resolution: 2dppx) { p { margin: 4px } }
@media (height: 5px) { p { margin: 5px } }
</style><p id="p">1</p>''';
    expect(look(design(html), 'p'), {'color': 'maroon'});
    expect(look(design(html, width: 900), 'p'), {'color': 'navy'});
  });

  test('drops what is not meant to be seen', () {
    final page = design(
      '<p style="display:none">a</p><p style="max-height:0px">b</p><p>c</p>',
    );
    expect(page.body!.text.trim(), 'c');
  });

  test('keeps the look of the page itself', () {
    final page = design(
      '<body bgcolor="#eeeeee" style="color: maroon">a</body>',
    );
    expect(
      page.querySelector('div')!.attributes['style'],
      'background-color: #eeeeee; color: maroon',
    );
  });

  test('gives cells what the table and the row say', () {
    final page = design('''
<table cellpadding="5" border="1" cellspacing="3" width="300">
<tr bgcolor="#ffcccc" valign="top" height="50" style="color: navy; border: 0">
<td id="a" width="36">1</td>
<td id="b" bgcolor="#ccffcc" valign="bottom" style="width: 33%">2</td>
</tr></table>''');
    final table = page.querySelector('table')!.attributes;
    expect(table['data-spacing'], '3.0');
    expect(table['data-width'], '300.0');
    expect(look(page, 'a'), {
      'padding': '5.0px',
      'border': '1px solid #808080',
      'background-color': '#ffcccc',
      'vertical-align': 'top',
      'color': 'navy',
      'display': 'block',
    });
    expect(look(page, 'b')['background-color'], '#ccffcc');
    expect(look(page, 'b')['vertical-align'], 'bottom');
    expect(page.getElementById('a')!.attributes['data-width'], '36');
    expect(page.getElementById('a')!.attributes['data-height'], '50');
    expect(page.getElementById('b')!.attributes['data-width'], '33%');
  });

  test('has no room between collapsed cells', () {
    final page = design(
      '<table style="border-collapse: collapse"><tr><td>1</table>',
    );
    expect(page.querySelector('table')!.attributes['data-spacing'], '0');
  });

  test('puts cells that are blocks below each other', () {
    final page = design('''
<style>@media (max-width: 480px) { .half { display: block } }</style>
<table><tr><td class="half">1</td><td class="half" colspan="2">2</td></tr>
</table>''');
    final rows = rowsOf(page.querySelector('table')!);
    expect(rows.map((row) => row.text), ['1', '2']);
    expect(rows.first.children.single.attributes['colspan'], '3');
  });

  test('an align around a table moves the table, not its text', () {
    final page = design('''
<table align="right" id="right"><tr><td>1</td></tr></table>
<center><table id="center"><tr><td align="center">
<table id="inner"><tr><td>2</td></tr></table></td></tr></table></center>
<div style="text-align: center">
<table id="styled"><tr><td>3</td></tr></table></div>''');
    expect(look(page, 'right')['margin-left'], 'auto');
    expect(look(page, 'right')['margin-right'], isNull);
    for (final id in ['center', 'inner']) {
      expect(look(page, id)['text-align'], 'start');
      expect(look(page, id)['margin-right'], 'auto');
    }
    expect(look(page, 'styled')['text-align'], isNull);
    expect(look(page, 'styled')['margin-left'], isNull);
  });

  test('measures pictures', () {
    final page = design(
      '<img src="a.png" title="A" width="600" height="150" '
      'style="width: 100%; height: auto; max-width: 300px">',
    );
    expect(page.querySelector('img')!.attributes, {
      'src': 'a.png',
      'data-width': '100%',
      'data-most': '300',
      'style': '',
    });
  });
}
