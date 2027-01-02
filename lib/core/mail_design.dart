/// Prepares the design of an HTML mail for drawing. Mail programs differ in
/// what they understand, so senders write the design twice: on the elements,
/// and in style sheets with rules for small screens. What the sheets say ends
/// up on the elements here.
library;

import 'package:csslib/parser.dart' as css;
import 'package:csslib/visitor.dart' as css;
import 'package:html/dom.dart';
import 'package:html/parser.dart';
import 'package:mail_client/core/mail_contrast.dart';
import 'package:mail_client/core/models.dart';

// The styles of one element. The last one said is the last one here.
typedef _Look = Map<String, String>;

final _said = RegExp(
  r"""([\w-]+)\s*:\s*((?:[^;"'(]|"[^"]*"|'[^']*'|\([^)]*\))*)""",
);
final _important = RegExp(r'\s*!\s*important\s*$', caseSensitive: false);
final _number = RegExp(r'^\s*(\d+(?:\.\d+)?)\s*(px|%)?\s*$');

/// Whether [message] has a layout of its own. Without a table it is just text.
bool hasDesign(MailMessage message) =>
    parse(message.html).querySelector('table') != null;

/// The HTML of [message] for a page [width] wide, with all styles on the
/// elements and the measures of tables and pictures in `data-` attributes.
String designOf(MailMessage message, {required double width}) {
  final page = parse(message.html);
  final looks = _looks(page, [
    for (final sheet in page.querySelectorAll('style'))
      ..._rules(sheet.text, width),
  ]);
  for (final junk in page.querySelectorAll('style, script, title, template')) {
    junk.remove();
  }
  for (final MapEntry(key: element, value: look) in looks.entries) {
    // What only the list of mails should show, or only other programs.
    if (look['display'] == 'none' || _pixels(look['max-height']) == 0) {
      element.remove();
    }
  }
  page.querySelectorAll('tr').forEach((row) => _stack(row, looks));
  for (final table in page.querySelectorAll('table')) {
    _table(table, looks);
  }
  for (final picture in page.querySelectorAll('img')) {
    _measure(picture, looks[picture]!, const {
      'width': 'data-width',
      'height': 'data-height',
      'max-width': 'data-most',
    });
    // Its hint would open when the picture is held.
    picture.attributes.remove('title');
  }
  for (final MapEntry(key: element, value: look) in looks.entries) {
    // The package that draws it only knows the number.
    if (look['font-weight']?.toLowerCase() == 'normal') {
      look['font-weight'] = '400';
    }
    element.attributes['style'] = [
      for (final MapEntry(:key, :value) in look.entries) '$key: $value',
    ].join('; ');
  }
  final body = page.body!;
  // Without its element the body would lose its own design.
  final box = Element.tag('div')..attributes.addAll(body.attributes);
  if (body.attributes['bgcolor'] case final color?) {
    box.attributes['style'] =
        'background-color: $color; ${body.attributes['style']}';
  }
  body.reparentChildren(box);
  clearUp(box);
  return box.outerHtml;
}

typedef _Rule = ({css.Selector selector, List<css.Declaration> says});

Iterable<_Rule> _rules(String sheet, double width) sync* {
  yield* _open(css.parse(sheet, errors: []).topLevels, width);
}

Iterable<_Rule> _open(List<css.TreeNode> nodes, double width) sync* {
  for (final node in nodes) {
    if (node is css.MediaDirective) {
      if (node.mediaQueries.any((query) => _fits(query, width))) {
        yield* _open(node.rules, width);
      }
    } else if (node is css.RuleSet) {
      final says = [
        for (final said in node.declarationGroup.declarations)
          if (said is css.Declaration) said,
      ];
      for (final selector in node.selectorGroup!.selectors) {
        yield (selector: selector, says: says);
      }
    }
  }
}

// Whether the rules behind [query] are for a page [width] wide.
bool _fits(css.MediaQuery query, double width) {
  final type = query.hasMediaType ? query.mediaType.toLowerCase() : 'all';
  if (type != 'all' && type != 'screen') return false;
  if (query.hasUnary && query.unary.toLowerCase() == 'not') return false;
  return query.expressions.every((expression) {
    final size = expression.exprs.expressions.firstOrNull;
    if (size is! css.LengthTerm) return false;
    final limit = size.value as num;
    return switch (expression.mediaFeature.toLowerCase()) {
      'max-width' || 'max-device-width' => width <= limit,
      'min-width' || 'min-device-width' => width >= limit,
      _ => false,
    };
  });
}

Map<Element, _Look> _looks(Document page, List<_Rule> rules) {
  final found = <Element, List<({int weight, String text})>>{};
  for (final (:selector, :says) in rules) {
    final List<Element> elements;
    try {
      elements = page.querySelectorAll(selector.span!.text);
    } on Object {
      continue; // ":hover" and the like never hold here.
    }
    final rule = (
      weight: _weight(selector),
      text: says.map((said) => said.span.text).join(';'),
    );
    for (final element in elements) {
      (found[element] ??= []).add(rule);
    }
  }
  return {
    for (final element in page.querySelectorAll('*'))
      element: _look(element, found[element] ?? const []),
  };
}

_Look _look(Element element, List<({int weight, String text})> rules) {
  // Later wins among equals, and sort() does not keep their order.
  final sorted = rules.indexed.toList()
    ..sort((a, b) {
      final byWeight = a.$2.weight.compareTo(b.$2.weight);
      return byWeight != 0 ? byWeight : a.$1.compareTo(b.$1);
    });
  final look = <String, String>{
    if (element.localName == 'a' && element.attributes['href'] != null) ...{
      'color': '#0842a0',
      'text-decoration': 'underline',
    },
  };
  final last = <(String, String)>[];
  void say(String name, String value) => look
    ..remove(name)
    ..[name] = value;
  final texts = [
    for (final (_, rule) in sorted) rule.text,
    element.attributes['style'] ?? '',
  ];
  for (final match in texts.expand(_said.allMatches)) {
    final name = match.group(1)!.toLowerCase();
    final value = match.group(2)!.trim();
    final plain = value.replaceFirst(_important, '');
    plain == value ? say(name, value) : last.add((name, plain));
  }
  for (final (name, value) in last) {
    say(name, value);
  }
  return look;
}

int _weight(css.Selector selector) {
  var weight = 0;
  for (final part in selector.simpleSelectorSequences) {
    weight += switch (part.simpleSelector) {
      css.IdSelector() => 10000,
      css.ElementSelector() => 1,
      _ => 100,
    };
  }
  return weight;
}

double? _pixels(String? size) {
  final match = _number.firstMatch(size ?? '');
  return match == null || match.group(2) == '%'
      ? null
      : double.parse(match.group(1)!);
}

// Moves sizes to where the drawing looks for them, and nobody else.
void _measure(Element element, _Look look, Map<String, String> names) {
  for (final MapEntry(key: side, value: name) in names.entries) {
    final own = element.attributes.remove(side);
    final size = _number.firstMatch(look.remove(side) ?? own ?? '');
    if (size == null) continue;
    final unit = size.group(2) == '%' ? '%' : '';
    element.attributes[name] = '${size.group(1)}$unit';
  }
  look
    ..remove('min-width')
    ..remove('min-height');
}

/// The nearest table around [element], or null.
Element? tableAround(Element element) {
  var around = element.parent;
  while (around != null && around.localName != 'table') {
    around = around.parent;
  }
  return around;
}

/// The rows of [table] itself, without those of tables inside.
List<Element> rowsOf(Element table) => [
  for (final row in table.querySelectorAll('tr'))
    if (tableAround(row) == table) row,
];

// Cells that are blocks go below each other: a row each.
void _stack(Element row, Map<Element, _Look> looks) {
  final cells = row.children;
  if (!cells.any((cell) => looks[cell]!['display'] == 'block')) return;
  final columns = cells.fold(
    0,
    (sum, cell) => sum + (int.tryParse(cell.attributes['colspan'] ?? '') ?? 1),
  );
  final parent = row.parentNode!;
  for (final cell in cells) {
    cell.attributes['colspan'] = '$columns';
    final line = row.clone(false)..append(cell);
    looks[line] = {...looks[row]!};
    parent.insertBefore(line, row);
  }
  looks.remove(row);
  row.remove();
}

void _table(Element table, Map<Element, _Look> looks) {
  final look = looks[table]!..['display'] = 'table';
  final attributes = table.attributes;
  final padding = _pixels(attributes.remove('cellpadding')) ?? 1;
  final border = _pixels(attributes.remove('border')) ?? 0;
  final collapsed = look['border-collapse'] == 'collapse';
  final spacing =
      _pixels(look['border-spacing']) ??
      _pixels(attributes['cellspacing']) ??
      2;
  attributes['data-spacing'] = '${collapsed ? 0 : spacing}';
  final width = _pixels(look['width'] ?? attributes['width']);
  if (width != null) attributes['data-width'] = '$width';
  _place(table, looks);
  for (final row in rowsOf(table)) {
    final behind = looks[row]!;
    final color = row.attributes.remove('bgcolor');
    final height = behind.remove('height') ?? row.attributes['height'];
    final valign = row.attributes['valign'] ?? row.parent!.attributes['valign'];
    for (final cell in row.children) {
      final own = looks[cell]!;
      looks[cell] = {
        'padding': '${padding}px',
        if (border > 0) 'border': '1px solid #808080',
        'background-color': ?color,
        'vertical-align': ?valign,
        // The same colours twice are harmless; a border would show.
        for (final MapEntry(:key, :value) in behind.entries)
          if (!key.startsWith('border')) key: value,
        'height': ?height,
        if (cell.attributes.remove('bgcolor') case final color?) ...{
          'background-color': color,
        },
        if (cell.attributes.remove('valign') case final valign?) ...{
          'vertical-align': valign,
        },
        ...own,
        'display': 'block',
      };
      _measure(cell, looks[cell]!, const {
        'width': 'data-width',
        'height': 'data-height',
        'max-width': 'data-most',
      });
    }
    behind.clear();
  }
}

// An `align` around a table moves the table; only a style reaches its text.
void _place(Element table, Map<Element, _Look> looks) {
  final look = looks[table]!;
  var side = table.attributes.remove('align');
  for (
    var around = table.parent;
    around != null && !look.containsKey('text-align');
    around = around.parent
  ) {
    if (looks[around]?['text-align'] != null) break;
    final align = around.localName == 'center'
        ? 'center'
        : around.attributes['align'];
    if (align == null) continue;
    look['text-align'] = 'start';
    side ??= align;
  }
  final free = [
    if (side == 'center' || side == 'right') 'margin-left',
    if (side == 'center') 'margin-right',
  ];
  if (free.isEmpty) return;
  looks[table] = {for (final margin in free) margin: 'auto', ...look};
}
