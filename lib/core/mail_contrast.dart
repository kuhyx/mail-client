/// Makes the words of a designed mail stand out from what is behind them:
/// 7:1, the strictest contrast of WCAG 2.2. Colours keep their hue.
library;

import 'dart:math';

import 'package:csslib/parser.dart' as css;
import 'package:csslib/visitor.dart' as css;
import 'package:html/dom.dart';

/// The contrast all words get. A bit over 7, as colours are whole numbers.
const _least = 7.1;

// A background between these can hold neither black nor white words at 7:1.
const double _dark = 1.05 / _least - 0.05;
const double _light = 0.05 * _least - 0.05;

final _part = RegExp(r'(\d*\.?\d+)(%)?');

/// Red, green, blue and how solid it is, each from 0 to 1.
typedef Ink = ({double r, double g, double b, double a});

const Ink _white = (r: 1, g: 1, b: 1, a: 1);

/// Changes the colours in [box], whose styles are all on its elements, where
/// its words are hard to read on a white page with words in [ink].
void clearUp(Element box, {String ink = '#202124'}) {
  final words = inkOf(ink)!;
  _walk(box, words, words, _white);
}

// Around [element] the sender wants words in [meant] and gets them in [shown],
// on [behind].
void _walk(Element element, Ink meant, Ink shown, Ink behind) {
  final own = _color(element, meant);
  final words = own ?? meant;
  var ground = behind;
  if (_ground(element, words) case final said? when said.a > 0) {
    ground = _over(said, behind);
    final light = _luminance(ground);
    if (light > _dark && light < _light) {
      // Words decide which way: a blue button with white ones gets darker.
      final first = _firstWords(element, words);
      if (first != null) {
        final darker = _luminance(_over(first, ground)) > light;
        ground = _shift(ground, darker ? _dark : _light, darker: darker);
        _say(element, 'background-color', ground);
      }
    }
  }
  final clear = _clear(words, ground);
  if (clear != (own ?? shown)) _say(element, 'color', clear);
  for (final child in element.children) {
    _walk(child, words, clear, ground);
  }
}

// The colour of the first words on the background of [element] itself.
Ink? _firstWords(Element element, Ink words) {
  for (final node in element.nodes) {
    if (node is Text && node.text.trim().isNotEmpty) return words;
    if (node is! Element || (_ground(node, words)?.a ?? 0) > 0) continue;
    final found = _firstWords(node, _color(node, words) ?? words);
    if (found != null) return found;
  }
  return null;
}

Ink? _color(Element element, Ink around) =>
    _said(element, const ['color'], around) ??
    (element.localName == 'font'
        ? inkOf(element.attributes['color'] ?? '', around)
        : null);

Ink? _ground(Element element, Ink around) =>
    _said(element, const ['background', 'background-color'], around) ??
    inkOf(element.attributes['bgcolor'] ?? '', around) ??
    (element.localName == 'mark' ? inkOf('#ff0') : null);

// The last colour that the style of [element] gives to one of [names].
Ink? _said(Element element, List<String> names, Ink around) {
  final style = element.attributes['style'];
  if (style == null) return null;
  Ink? found;
  for (final (name, expressions) in _styles(style)) {
    if (!names.contains(name)) continue;
    for (final expression in expressions) {
      found = _ink(expression, around) ?? found;
    }
  }
  return found;
}

/// Reads a [color] as a style sheet says it, or null. `currentcolor` is
/// [around].
Ink? inkOf(String color, [Ink? around]) {
  for (final (_, expressions) in _styles('color: $color')) {
    for (final expression in expressions) {
      if (_ink(expression, around) case final ink?) return ink;
    }
  }
  return null;
}

Iterable<(String, List<css.Expression>)> _styles(String style) sync* {
  // The same way the package that draws the mail reads it.
  final sheet = css.parse('*{$style}', errors: []);
  for (final rule in sheet.topLevels.whereType<css.RuleSet>()) {
    for (final said in rule.declarationGroup.declarations) {
      if (said is! css.Declaration) continue;
      if (said.expression case final css.Expressions all) {
        yield (said.property.toLowerCase(), all.expressions);
      }
    }
  }
}

Ink? _ink(css.Expression said, Ink? around) {
  if (said is css.HexColorTerm) return _hex(said.text);
  if (said is css.FunctionTerm) return _function(said);
  if (said is css.LiteralTerm) {
    return switch (said.text.toLowerCase()) {
      'currentcolor' => around,
      'transparent' => (r: 0, g: 0, b: 0, a: 0),
      _ => null,
    };
  }
  return null;
}

Ink? _hex(String text) {
  final long = text.length < 6
      ? [for (final digit in text.split('')) '$digit$digit'].join()
      : text;
  final number = int.tryParse(long, radix: 16);
  if (number == null || (long.length != 6 && long.length != 8)) return null;
  final all = long.length == 6 ? number << 8 | 0xff : number;
  double part(int shift) => (all >> shift & 0xff) / 255;
  return (r: part(24), g: part(16), b: part(8), a: part(0));
}

Ink? _function(css.FunctionTerm said) {
  final parts = _part.allMatches(said.span!.text).toList();
  if (parts.length < 3) return null;
  double part(int i, double whole) {
    final value = double.parse(parts[i].group(1)!);
    return (value / (parts[i].group(2) == '%' ? 100 : whole)).clamp(0, 1);
  }

  final a = parts.length > 3 ? part(3, 1) : 1.0;
  return switch (said.text.toLowerCase()) {
    'rgb' ||
    'rgba' => (r: part(0, 255), g: part(1, 255), b: part(2, 255), a: a),
    'hsl' || 'hsla' => _fromHsl(
      double.parse(parts[0].group(1)!) % 360 / 60,
      part(1, 100),
      part(2, 100),
      a,
    ),
    _ => null,
  };
}

Ink _fromHsl(double sixth, double saturation, double lightness, double a) {
  final reach = saturation * min(lightness, 1 - lightness);
  double part(int start) {
    final at = (start + sixth * 2) % 12;
    return lightness - reach * max(-1, min(at - 3, min(9 - at, 1)));
  }

  return (r: part(0), g: part(8), b: part(4), a: a);
}

Ink _over(Ink top, Ink below) {
  double mix(double a, double b) => a * top.a + b * (1 - top.a);
  return (
    r: mix(top.r, below.r),
    g: mix(top.g, below.g),
    b: mix(top.b, below.b),
    a: 1,
  );
}

double _luminance(Ink ink) {
  double line(double part) => part <= 0.04045
      ? part / 12.92
      : pow((part + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * line(ink.r) + 0.7152 * line(ink.g) + 0.0722 * line(ink.b);
}

/// How much [a] stands out from [b]: 1 to 21.
double contrast(Ink a, Ink b) {
  final (one, two) = (_luminance(a), _luminance(b));
  return (max(one, two) + 0.05) / (min(one, two) + 0.05);
}

// [words], or a shade of them that is clear on [ground].
Ink _clear(Ink words, Ink ground) {
  final solid = _over(words, ground);
  if (contrast(solid, ground) >= 7) return words;
  final light = _luminance(ground);
  return light >= _light
      ? _shift(solid, (light + 0.05) / _least - 0.05, darker: true)
      : _shift(solid, (light + 0.05) * _least - 0.05, darker: false);
}

// [ink] mixed with just so much black or white that its luminance passes
// [goal]. Mixing keeps the hue.
Ink _shift(Ink ink, double goal, {required bool darker}) {
  final end = darker ? 0.0 : 1.0;
  Ink mixed(double share) => _over((r: end, g: end, b: end, a: share), ink);
  var (low, high) = (0.0, 1.0);
  for (var i = 0; i < 12; i++) {
    final middle = (low + high) / 2;
    final light = _luminance(mixed(middle));
    (darker ? light <= goal : light >= goal) ? high = middle : low = middle;
  }
  return mixed(high);
}

void _say(Element element, String name, Ink ink) {
  final hex = [
    for (final part in [ink.r, ink.g, ink.b])
      (part * 255).round().toRadixString(16).padLeft(2, '0'),
  ].join();
  final style = element.attributes['style'] ?? '';
  element.attributes['style'] = [
    if (style.isNotEmpty) style,
    '$name: #$hex',
  ].join('; ');
}
