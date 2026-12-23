/// Turns message bodies into plain text with links, for the screen and the
/// command line. Remote images and scripts have no way to run here.
library;

import 'dart:math';

import 'package:html/dom.dart';
import 'package:html/parser.dart';
import 'package:mail_client/core/models.dart';

/// A stretch of text, with the page it links to if any.
class TextPart {
  /// Bundles [text] with its [link].
  const new(this.text, [this.link]);

  /// What to show.
  final String text;

  /// Where it leads, or null.
  final Uri? link;
}

/// The body of [message] in reading order.
List<TextPart> bodyParts(MailMessage message) {
  // Mail ends its lines with CRLF.
  final text = message.text.replaceAll('\r\n', '\n').trim();
  if (text.isNotEmpty) return _linkify(text);
  final writer = _Writer();
  _walk(parse(message.html).body!, writer, null);
  return writer.parts;
}

/// The body of [message] as one text; links follow their label in brackets.
String bodyText(MailMessage message) => [
  for (final part in bodyParts(message))
    if (part.link == null || part.text == '${part.link}')
      part.text
    else
      '${part.text} <${part.link}>',
].join();

final _url = RegExp(r'https?://[^\s<>"]+');
final _tail = RegExp(r"[.,;:!?'\]}]+$");

List<TextPart> _linkify(String text) {
  final parts = <TextPart>[];
  var end = 0;
  for (final match in _url.allMatches(text)) {
    var url = match[0]!.replaceFirst(_tail, '');
    // A closing bracket belongs to the sentence unless the page has one too.
    if (url.endsWith(')') && !url.contains('(')) {
      url = url.substring(0, url.length - 1);
    }
    final link = Uri.tryParse(url);
    if (link == null) continue;
    if (match.start > end) {
      parts.add(TextPart(text.substring(end, match.start)));
    }
    parts.add(TextPart(url, link));
    end = match.start + url.length;
  }
  if (end < text.length) parts.add(TextPart(text.substring(end)));
  return parts;
}

const _ignored = {'script', 'style', 'head', 'title', 'template'};
const _paragraphs = {
  ...{'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'blockquote'},
  ...{'pre', 'table', 'hr'},
};
const _lines = {
  ...{'div', 'tr', 'li', 'section', 'article', 'header', 'footer'},
};
final _hidden = RegExp(r'display\s*:\s*none');

void _walk(Node node, _Writer writer, Uri? link) {
  if (node is Text) {
    writer.write(node.text, link);
    return;
  }
  if (node is! Element) return;
  final name = node.localName;
  if (_ignored.contains(name)) return;
  if (_hidden.hasMatch(node.attributes['style'] ?? '')) return;
  if (name == 'br') return writer.newLine();

  final gap = _paragraphs.contains(name) ? 2 : (_lines.contains(name) ? 1 : 0);
  writer.gap(gap);
  if (name == 'li') writer.write('• ', null);
  if (name == 'pre') {
    for (final line in node.text.split('\n')) {
      writer
        ..write(line, link)
        ..newLine();
    }
  } else {
    final target = name == 'a' ? _target(node) : link;
    final before = writer.parts.length;
    for (final child in node.nodes) {
      _walk(child, writer, target);
    }
    // A linked picture would vanish together with its link.
    if (name == 'a' && target != null && writer.parts.length == before) {
      final label = node.querySelector('img')?.attributes['alt'] ?? '';
      writer.write(label.trim().isEmpty ? '[picture]' : label, target);
    }
  }
  if (name == 'td' || name == 'th') writer.write(' ', null);
  writer.gap(gap);
}

Uri? _target(Element anchor) {
  final link = Uri.tryParse(anchor.attributes['href']?.trim() ?? '');
  const allowed = {'http', 'https', 'mailto'};
  return link != null && allowed.contains(link.scheme) ? link : null;
}

// Collapses white space the way a browser does.
class _Writer {
  final parts = <TextPart>[];
  int _breaks = 0;
  bool _space = false;

  static final _invisible = RegExp('[\u200b\u200c\u034f\u00ad\ufeff]');
  static final _spaces = RegExp('[ \t\r\n\f\u00a0]+');

  void gap(int breaks) => _breaks = max(_breaks, breaks);

  void newLine() => _breaks++;

  void write(String raw, Uri? link) {
    final text = raw.replaceAll(_invisible, '').replaceAll(_spaces, ' ');
    if (text.startsWith(' ')) _space = true;
    final word = text.trim();
    if (word.isEmpty) return;
    if (parts.isNotEmpty) {
      if (_breaks > 0) {
        parts.add(TextPart('\n' * min(_breaks, 2)));
      } else if (_space) {
        parts.add(const TextPart(' '));
      }
    }
    if (link == null) {
      parts.addAll(_linkify(word));
    } else {
      parts.add(TextPart(word, link));
    }
    _breaks = 0;
    _space = text.endsWith(' ');
  }
}
