import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/file_kind.dart';
import 'package:mail_client/core/models.dart';

void main() {
  test('knows what the app can show', () {
    for (final (name, type, kind) in [
      ('a', 'image/png', FileKind.picture),
      ('a', 'IMAGE/JPEG', FileKind.picture),
      ('a', 'application/pdf', FileKind.pdf),
      ('a', 'text/plain', FileKind.text),
      ('a', 'text/html', null),
      ('a', 'text/calendar', null),
      ('a.png', 'application/zip', null),
      // Some programs do not say, or call everything a stream of bytes.
      ('a.jpg', '', FileKind.picture),
      ('a.pdf', 'application/octet-stream', FileKind.pdf),
      ('a', '', null),
    ]) {
      expect(kindOf(Attachment(name, type: type)), kind, reason: '$name $type');
    }
  });
}
