import 'package:enough_mail/enough_mail.dart' as em;
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/imap/attachments.dart';

void main() {
  test('says when an attachment has no content', () {
    final message = em.MimeMessage()
      ..addPart(
        em.MimePart()
          ..setHeader('Content-Disposition', 'attachment; filename="lost.pdf"'),
      );
    expect(attachmentNames(message), ['lost.pdf']);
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
