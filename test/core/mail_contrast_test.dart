import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart';
import 'package:mail_client/core/mail_contrast.dart';

void main() {
  Element clear(String html) {
    final box = parse('<div id="box">$html</div>').getElementById('box')!;
    clearUp(box);
    return box;
  }

  // The last colour the element with [id] gets for [name].
  String? said(Element box, String id, [String name = 'color']) {
    String? found;
    for (final part
        in (box.querySelector('#$id')!.attributes['style'] ?? '').split(';')) {
      final [key, ...value] = part.split(':');
      if (key.trim() == name) found = value.join(':').trim();
    }
    return found;
  }

  double ratio(String? a, String? b) => contrast(inkOf(a!)!, inkOf(b!)!);

  test('reads colours in every way mails write them', () {
    const red = (r: 1.0, g: 0.0, b: 0.0, a: 1.0);
    for (final way in [
      '#f00',
      '#FF0000',
      '#ff0000ff',
      'red',
      'rgb(255, 0, 0)',
      'rgb(100%, 0%, 0%)',
      'hsl(0, 100%, 50%)',
      'hsla(360, 100%, 50%, 1)',
    ]) {
      expect(inkOf(way), red, reason: way);
    }
    expect(inkOf('rgba(255, 0, 0, 0.5)')!.a, 0.5);
    expect(inkOf('hsl(120, 100%, 25%)')!.g, closeTo(0.5, 0.01));
    expect(inkOf('hsl(240, 100%, 50%)'), (r: 0.0, g: 0.0, b: 1.0, a: 1.0));
    expect(inkOf('transparent')!.a, 0);
    expect(inkOf('currentColor', red), red);
    for (final no in [
      '',
      '#12345',
      '#ggg',
      'inherit',
      'rgb(1)',
      'calc(1, 2, 3)',
    ]) {
      expect(inkOf(no), isNull, reason: no);
    }
  });

  test('leaves words alone that are clear', () {
    final box = clear('<p id="a" style="color: #333">1</p><p id="b">2</p>');
    expect(box.querySelector('#a')!.attributes['style'], 'color: #333');
    expect(box.querySelector('#b')!.attributes['style'], isNull);
  });

  test('makes faint words darker in their own hue', () {
    final box = clear('<p id="a" style="color: #ff6600">1</p>');
    final ink = inkOf(said(box, 'a')!)!;
    expect(ratio(said(box, 'a'), 'white'), inInclusiveRange(7, 7.5));
    expect(ink.g / ink.r, closeTo(0.4, 0.02));
    expect(ink.b, 0);
  });

  test('makes faint words lighter on a dark ground', () {
    final box = clear(
      '<div style="background: url(a.png) #222"><p id="a"'
      ' style="color: #777">1</p></div>',
    );
    expect(ratio(said(box, 'a'), '#222'), inInclusiveRange(7, 7.5));
  });

  test('a button between light and dark moves as its words need it', () {
    final box = clear(
      '''
<div id="blue" style="background-color: #1a73e8"><b><a id="a" style="color: #fff">1</a></b></div>
<div id="grey" style="background-color: #808080">2</div>
<div id="empty" style="background-color: #808080"><p style="background: red">3</p></div>''',
    );
    expect(
      ratio(said(box, 'blue', 'background-color'), '#fff'),
      inInclusiveRange(7, 7.5),
    );
    expect(said(box, 'a'), '#fff');
    expect(
      ratio(said(box, 'grey', 'background-color'), '#000'),
      inInclusiveRange(7, 7.5),
    );
    expect(
      ratio(said(box, 'grey', 'background-color'), said(box, 'grey')),
      greaterThanOrEqualTo(7),
    );
    expect(said(box, 'empty', 'background-color'), '#808080');
  });

  test('words without a colour of their own follow the ground', () {
    final box = clear('''
<div id="a" style="background-color: black">1
<div id="b" style="background-color: white">2</div></div>''');
    expect(ratio(said(box, 'a'), 'black'), greaterThanOrEqualTo(7));
    // What the black one needed does not reach the white one inside.
    expect(
      ratio(said(box, 'b') ?? said(box, 'a'), 'white'),
      greaterThanOrEqualTo(7),
    );
  });

  test('sees through a ground and words that are not solid', () {
    final box = clear(
      '<div style="background-color: rgba(0, 0, 0, 0.9)"><p id="a"'
      ' style="color: rgba(255, 255, 255, 0.4)">1</p></div> '
      '<p id="b" style="background-color: transparent">2</p>',
    );
    expect(ratio(said(box, 'a'), '#1a1a1a'), greaterThanOrEqualTo(7));
    expect(said(box, 'b'), isNull);
  });

  test('knows the colours of old mails', () {
    final box = clear(
      '<table id="t" bgcolor="#000000"><tr><td>1</td></tr></table> '
      '<font id="f" color="#aaaaaa">2</font> '
      '<mark><i id="m" style="color: #cccc00">3</i></mark>',
    );
    expect(ratio(said(box, 't'), 'black'), greaterThanOrEqualTo(7));
    expect(ratio(said(box, 'f'), 'white'), greaterThanOrEqualTo(7));
    expect(ratio(said(box, 'm'), '#ff0'), greaterThanOrEqualTo(7));
  });
}
