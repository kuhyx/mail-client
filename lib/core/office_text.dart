import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

// A small file can unpack to more than there is memory.
const _mostUnpacked = 50000000;

final _pages = RegExp(
  r'^(word/(header\d*|document|footnotes|footer\d*)\.xml'
  r'|ppt/slides/slide\d+\.xml|content\.xml)$',
);
final _sheet = RegExp(r'^xl/worksheets/[^/]+\.xml$');

/// The words of the Word, Excel, PowerPoint or OpenDocument file [bytes], or
/// null when it is none or broken.
String? officeText(Uint8List bytes) {
  try {
    final files = ZipDecoder().decodeBytes(bytes).files;
    if (files.fold(0, (sum, file) => sum + file.size) > _mostUnpacked) {
      return null;
    }
    XmlDocument read(ArchiveFile file) =>
        XmlDocument.parse(utf8.decode(file.readBytes()!));
    List<ArchiveFile> named(RegExp name) => [
      for (final file in files)
        if (name.hasMatch(file.name)) file,
    ];

    final texts = [
      for (final page in named(_pages))
        (StringBuffer()..writeAll(_words(read(page)))).toString(),
    ];
    final sheets = named(_sheet);
    if (sheets.isNotEmpty) {
      final shared = [
        for (final file in named(RegExp(r'^xl/sharedStrings\.xml$')))
          for (final entry in read(file).rootElement.childElements)
            _textIn(entry),
      ];
      texts.add('A date can stand here as a number: days since 1899-12-30.');
      for (final sheet in sheets) {
        texts.add(_rows(read(sheet), shared));
      }
    }
    return texts.isEmpty ? null : texts.join('\n\n');
  } on Object {
    // Whatever a stranger's file does to the parsers, it is not readable.
    return null;
  }
}

String _textIn(XmlElement element) => [
  for (final text in element.findAllElements('t', namespaceUri: '*'))
    text.innerText,
].join();

String _rows(XmlDocument sheet, List<String> shared) => [
  for (final row in sheet.findAllElements('row', namespaceUri: '*'))
    [for (final cell in row.childElements) _cell(cell, shared)].join('\t'),
].join('\n');

String _cell(XmlElement cell, List<String> shared) {
  final value = cell.getElement('v', namespaceUri: '*')?.innerText;
  if (value == null) return _textIn(cell);
  return cell.getAttribute('t') == 's' ? shared[int.parse(value)] : value;
}

// Deleted words, and commands to the program.
const _unseen = {'delText', 'instrText'};

/// The words under [node] in order, with a tab after each cell of a table and
/// a new line after each row or paragraph.
Iterable<String> _words(XmlNode node, {bool inCell = false}) sync* {
  if (node is XmlText) {
    // Line breaks between the elements are not part of the text.
    if (!node.value.contains('\n') || node.value.trim().isNotEmpty) {
      yield node.value;
    }
    return;
  }
  final name = node is XmlElement ? node.localName : '';
  if (_unseen.contains(name)) return;
  final cell = name == 'tc' || name == 'table-cell';
  for (final child in node.children) {
    yield* _words(child, inCell: inCell || cell);
  }
  yield switch (name) {
    'tab' => '\t',
    's' => ' ',
    'br' || 'line-break' || 'tr' || 'table-row' => '\n',
    'p' || 'h' => inCell ? ' ' : '\n',
    _ => cell ? '\t' : '',
  };
}
