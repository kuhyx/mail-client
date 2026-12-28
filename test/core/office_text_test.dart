import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/office_text.dart';

/// A zip file with these [files].
Uint8List zipOf(Map<String, String> files) {
  final archive = Archive();
  files.forEach(
    (name, text) => archive.addFile(ArchiveFile.string(name, text)),
  );
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  test('reads a Word file with its table, without deleted words', () {
    final text = officeText(
      zipOf({
        'word/document.xml': '''
<w:document xmlns:w="w"><w:body>
<w:p><w:r><w:t>Zapłać do</w:t><w:tab/><w:t>5 stycznia</w:t><w:br/><w:delText>1 maja</w:delText></w:r></w:p>
<w:tbl><w:tr>
<w:tc><w:p><w:r><w:t>Kwota</w:t></w:r></w:p></w:tc>
<w:tc><w:p><w:r><w:t>120 zł</w:t></w:r></w:p></w:tc>
</w:tr></w:tbl></w:body></w:document>''',
        'word/styles.xml': '<w:styles xmlns:w="w">no</w:styles>',
      }),
    );
    expect(text, 'Zapłać do\t5 stycznia\n\nKwota \t120 zł \t\n');
  });

  test('reads an OpenDocument file', () {
    final text = officeText(
      zipOf({
        'content.xml': '''
<o:d xmlns:o="o" xmlns:t="t"><t:h>Umowa</t:h>
<t:p>do<t:s/>jutra</t:p></o:d>''',
      }),
    );
    expect(text, 'Umowa\ndo jutra\n');
  });

  test('reads the rows of an Excel file and explains its dates', () {
    final text = officeText(
      zipOf({
        'xl/sharedStrings.xml': '''
<sst xmlns="s"><si><t>Termin</t></si><si><r><t>Kwo</t></r><r><t>ta</t></r></si></sst>''',
        'xl/worksheets/sheet1.xml': '''
<worksheet xmlns="s"><sheetData>
<row><c t="s"><v>0</v></c><c t="s"><v>1</v></c></row>
<row><c><v>46392</v></c><c t="inlineStr"><is><t>120</t></is></c></row>
</sheetData></worksheet>''',
      }),
    );
    expect(text, contains('days since 1899-12-30'));
    expect(text, endsWith('Termin\tKwota\n46392\t120'));
  });

  test('gives up on other, broken and huge files', () {
    expect(officeText(zipOf({'bill.txt': 'Pay.'})), isNull);
    expect(officeText(zipOf({'content.xml': '<open>'})), isNull);
    expect(officeText(utf8.encode('PK but no zip')), isNull);
    expect(officeText(zipOf({'content.xml': ' ' * 50000001})), isNull);
  });
}
