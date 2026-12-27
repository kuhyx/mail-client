import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/message_files.dart';
import 'package:mail_client/core/body_text.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

void main() {
  test('fetches nothing more once the message is closed', () async {
    final gate = Completer<void>();
    final fetched = <int>[];
    final files = MessageFiles(
      MailMessage(
        summary: line('a@x.pl', '1'),
        attachments: const [Attachment('a'), Attachment('b')],
      ),
      (index) async {
        fetched.add(index);
        await gate.future;
        return AttachedFile('$index', Uint8List(3));
      },
      keep: (_, fetch) => fetch(),
    );
    final first = files.later(0);
    final second = files.later(1);
    await pumpEventQueue();
    files.close();
    final closed = expectLater(second, throwsA(isA<MailException>()));
    gate.complete();
    expect((await first).name, '0');
    await closed;
    expect(fetched, [0]);
  });

  test('finds the file behind an address', () {
    final files = MessageFiles(
      MailMessage(
        summary: line('a@x.pl', '1'),
        attachments: const [
          Attachment('a'),
          Attachment('b', contentId: 'b c@x'),
          Attachment('c', contentId: 'c%FF'),
        ],
      ),
      (_) => throw UnimplementedError(),
      keep: (_, _) => throw UnimplementedError(),
    );
    int? at(String source) => files.indexOf(Picture(Uri.parse(source)));
    expect(at('cid:b%20c@x'), 1);
    expect(at('cid:c%FF'), 2);
    expect(at('cid:'), isNull);
    expect(at('cid:other'), isNull);
    expect(at('https://x.pl/b'), isNull);
  });
}
