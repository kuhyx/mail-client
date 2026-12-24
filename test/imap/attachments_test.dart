import 'dart:convert';

import 'package:enough_mail/enough_mail.dart' as em;
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/imap/attachments.dart';

// A letter with a logo in its text, a file "inline" the way Apple Mail sends
// it, two texts as files and a whole message.
const _tree = '''
Content-Type: multipart/mixed; boundary=a

--a
Content-Type: multipart/related; boundary=b

--b
Content-Type: text/html

<img src="cid:Logo@x">
--b
Content-Type: image/png
Content-Transfer-Encoding: base64
Content-ID: <Logo@x>

AQID
--b--
--a
Content-Type: application/pdf; name=ticket.pdf
Content-Disposition: inline; filename=ticket.pdf
Content-Transfer-Encoding: base64

BA==
--a
Content-Type: text/plain; name=notes.txt

hello
--a
Content-Type: text/plain
Content-Disposition: attachment

nameless
--a
Content-Type: message/rfc822

Subject: Inner
Content-Type: multipart/mixed; boundary=c

--c
Content-Type: text/plain

words
--c
Content-Type: image/png; name=inner.png
Content-Transfer-Encoding: base64

BQ==
--c--
--a--
''';

void main() {
  test('finds files that are not marked as attached', () {
    final message = em.MimeMessage.parseFromText(
      _tree.replaceAll('\n', '\r\n'),
    );
    expect(attachmentsOf(message).map((f) => (f.name, f.type, f.contentId)), [
      ('unnamed file', 'image/png', 'Logo@x'),
      ('ticket.pdf', 'application/pdf', ''),
      ('notes.txt', 'text/plain', ''),
      ('unnamed file', 'text/plain', ''),
      ('unnamed file', 'message/rfc822', ''),
    ]);
    expect(attachmentAt(message, 0).bytes, [1, 2, 3]);
    expect(attachmentAt(message, 1).bytes, [4]);
    final inner = utf8.decode(attachmentAt(message, 4).bytes);
    expect(inner, allOf(contains('Subject: Inner'), contains('words')));
  });

  test('says when an attachment has no content', () {
    final message = em.MimeMessage()
      ..addPart(
        em.MimePart()
          ..setHeader('Content-Disposition', 'attachment; filename="lost.pdf"'),
      );
    expect(attachmentsOf(message).single.name, 'lost.pdf');
    expect(
      () => attachmentAt(message, 0),
      throwsA(
        isA<MailException>().having(
          (e) => e.message,
          'message',
          '"lost.pdf" cannot be read.',
        ),
      ),
    );
  });
}
