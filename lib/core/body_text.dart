/// Turns message bodies into plain text with links, for the screen and the
/// command line. Scripts have no way to run here.
library;

import 'dart:math';

import 'package:html/dom.dart';
import 'package:html/parser.dart';
import 'package:mail_client/core/models.dart';

/// A stretch of text, with the page it links to if any.
class TextPart {
  /// Bundles [text] with its [link].
  const new(this.text, [this.link, this.picture]);

  /// What to show.
  final String text;

  /// Where it leads, or null.
  final Uri? link;

  /// The picture to show here; [text] then stands in for it.
  final Picture? picture;
}

/// A picture inside an HTML body.
class Picture {
  /// [width] and [height] are null where the sender leaves them open.
  const new(this.source, {this.width, this.height, this.background = _white});

  /// A `cid:`, `data:` or `https:` address.
  final Uri source;

  /// The wanted width in pixels.
  final double? width;

  /// The wanted height in pixels.
  final double? height;

  /// The colour the sender put behind it, as 0xAARRGGBB. Many logos are dark
  /// on nothing and would vanish on a dark screen.
  final int background;
}

const _white = 0xffffffff;

/// The body of [message] for the screen: with its pictures, if it has any.
List<TextPart> screenParts(MailMessage message) {
  final writer = _Writer(pictures: true);
  _walk(parse(message.html).body!, writer, null);
  final hasPictures = writer.parts.any((part) => part.picture != null);
  return hasPictures ? writer.parts : bodyParts(message);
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
  if (name == 'img' && writer.pictures) {
    final picture = pictureOf(node);
    if (picture != null) {
      writer.show(picture, node.attributes['alt']?.trim() ?? '', link);
    }
    return;
  }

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
    final target = name == 'a' ? linkOf(node.attributes['href']) : link;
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

/// The page behind [href], or null when it is not for a browser or a mail app.
Uri? linkOf(String? href) {
  final link = Uri.tryParse(href?.trim() ?? '');
  const allowed = {'http', 'https', 'mailto'};
  return link != null && allowed.contains(link.scheme) ? link : null;
}

/// The picture in [img], or null when there is nothing to see in it.
Picture? pictureOf(Element img) {
  final source = Uri.tryParse(img.attributes['src']?.trim() ?? '');
  const allowed = {'cid', 'data', 'http', 'https'};
  if (source == null || !allowed.contains(source.scheme)) return null;
  final width = _pixels(img, 'width');
  final height = _pixels(img, 'height');
  // These only tell the sender that the message was opened, or make room.
  if ((width ?? 9) <= 2 || (height ?? 9) <= 2) return null;
  Element? behind = img;
  int? background;
  while (behind != null && background == null) {
    background = _background(behind);
    behind = behind.parent;
  }
  return Picture(
    source.scheme == 'http' ? source.replace(scheme: 'https') : source,
    width: width,
    height: height,
    background: background ?? _white,
  );
}

// The style wins over the attribute; shares of the page are left open.
double? _pixels(Element img, String side) {
  final style = RegExp('(?:^|[;\\s])$side\\s*:\\s*([^;]+)')
      .firstMatch(img.attributes['style'] ?? '');
  final value = (style?[1] ?? img.attributes[side] ?? '').trim();
  final number = RegExp(r'^(\d+(?:\.\d+)?)(?:px)?$').firstMatch(value);
  return number == null ? null : double.parse(number[1]!);
}

int? _background(Element node) {
  final style = RegExp(r'background(?:-color)?\s*:\s*([^;]+)')
      .firstMatch(node.attributes['style'] ?? '');
  final value = style?[1] ?? node.attributes['bgcolor'] ?? '';
  final hex = RegExp(r'#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b').firstMatch(value);
  if (hex != null) {
    final short = hex[1]!.length == 3;
    final digits = short ? hex[1]!.split('').map((d) => d * 2).join() : hex[1]!;
    return 0xff000000 | int.parse(digits, radix: 16);
  }
  final rgb = RegExp(r'rgb\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})\s*\)')
      .firstMatch(value);
  if (rgb == null) return null;
  final [r, g, b] = [for (var i = 1; i <= 3; i++) min(int.parse(rgb[i]!), 255)];
  return 0xff000000 | r << 16 | g << 8 | b;
}

// Collapses white space the way a browser does.
class _Writer {
  new({this.pictures = false});

  final bool pictures;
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
    _separate();
    if (link == null) {
      parts.addAll(_linkify(word));
    } else {
      parts.add(TextPart(word, link));
    }
    _space = text.endsWith(' ');
  }

  void show(Picture picture, String alt, Uri? link) {
    _separate();
    parts.add(TextPart(alt.isEmpty ? '[picture]' : alt, link, picture));
  }

  void _separate() {
    if (parts.isNotEmpty) {
      if (_breaks > 0) {
        parts.add(TextPart('\n' * min(_breaks, 2)));
      } else if (_space) {
        parts.add(const TextPart(' '));
      }
    }
    _breaks = 0;
    _space = false;
  }
}
