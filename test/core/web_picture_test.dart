import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/web_picture.dart';

import '../support/fakes.dart';

void main() {
  final source = Uri.parse('https://x.pl/a.png');

  Future<Uint8List> from(http.Response answer) => http.runWithClient(
    () => fetchPicture(source),
    () => MockClient((_) async => answer),
  );

  test('fetches pictures of a sane size', () async {
    expect(await from(http.Response.bytes([1, 2], 200)), [1, 2]);
    await expectLater(
      from(http.Response('no', 404)),
      throwsA(isA<MailException>()),
    );
    await expectLater(
      from(http.Response.bytes(Uint8List(largestPicture + 1), 200)),
      throwsA(isA<MailException>()),
    );
  });

  test('finds what a message shows, but no pixels that report', () async {
    MailMessage mail(String html) =>
        MailMessage(summary: line('a@x.pl', '1'), html: html);
    const html =
        '<img src="https://x.pl/a.png"> <img src="https://x.pl/a.png"> '
        '<img src="https://x.pl/t.gif" width="1" height="1"> '
        '<img src="cid:c">';
    expect(await webPictures(mail('')), isEmpty);
    expect(await webPictures(mail(html)), {source});
    expect(await webPictures(mail('$html${'long ' * 5000}')), {source});
  });
}
