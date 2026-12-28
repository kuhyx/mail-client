import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/readable_files.dart';

import 'office_text_test.dart' show zipOf;

AttachedFile _file(String name, List<int> bytes) =>
    AttachedFile(name, Uint8List.fromList(bytes));

void main() {
  test('names each file by what it is', () async {
    final (:files, :unreadable) = await readableFiles([
      _file('../-bill.PDF', latin1.encode('%PDF-1.4')),
      _file('scan', latin1.encode('\u0089PNG\r\n')),
      _file('photo.png', [0xff, 0xd8, 0xff, 0xe0]),
      _file('a.gif', latin1.encode('GIF89a')),
      _file('b.webp', latin1.encode('RIFF1234WEBPVP8 ')),
      _file('data.csv', utf8.encode('a;ż')),
      _file('x.docx', zipOf({'content.xml': '<a>Hi</a>'})),
      _file('bill.zip', zipOf({'a.txt': 'a'})),
      _file('run.exe', [77, 90, 0, 0]),
      _file('${'ą' * 200}\ud800.txt', []),
    ]);
    expect(files.map((file) => file.name), [
      '1--bill.PDF',
      '2-scan.png',
      '3-photo.png.jpg',
      '4-a.gif',
      '5-b.webp',
      '6-data.csv.txt',
      '7-x.docx.txt',
      '10-${'ą' * 55}\ufffd.txt',
    ]);
    expect(utf8.decode(files[5].bytes), 'a;ż');
    expect(utf8.decode(files[6].bytes), 'Hi');
    expect(unreadable, ['bill.zip', 'run.exe']);
  });

  test('breaks long lines and does big files aside', () async {
    final (:files, unreadable: _) = await readableFiles([
      _file('a.txt', utf8.encode('a' * 200000)),
    ]);
    final lines = utf8.decode(files.single.bytes).trim().split('\n');
    expect(lines, hasLength(200));
    expect(lines.first, 'a' * 1000);
  });
}
