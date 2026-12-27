import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:mail_client/core/body_text.dart';
import 'package:mail_client/core/models.dart';

/// No honest picture in a mail is larger.
const int largestPicture = 10 << 20;

// Longer ones take a phone so long to read that the screen halts.
const _longHtml = 20000;

/// Gets the picture at [source]; who serves it learns nothing but the address
/// and that somebody asked.
Future<Uint8List> fetchPicture(Uri source) async {
  final client = http.Client();
  try {
    return await _fetch(client, source).timeout(const Duration(seconds: 30));
  } finally {
    client.close();
  }
}

Future<Uint8List> _fetch(http.Client client, Uri source) async {
  final response = await client.send(http.Request('GET', source));
  if (response.statusCode != 200) {
    throw MailException('$source: error ${response.statusCode}.');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final part in response.stream) {
    bytes.add(part);
    if (bytes.length > largestPicture) {
      throw MailException('$source is too large for a picture.');
    }
  }
  return bytes.takeBytes();
}

/// The addresses of the pictures on the web which [message] shows.
Future<Set<Uri>> webPictures(MailMessage message) async =>
    message.html.length > _longHtml
    ? await _aside(message)
    : _picturesOf(message);

Future<Set<Uri>> _aside(MailMessage message) =>
    Isolate.run(() => _picturesOf(message));

Set<Uri> _picturesOf(MailMessage message) => {
  if (message.html.isNotEmpty)
    for (final part in screenParts(message))
      if (part.picture case final picture?)
        if (picture.source.isScheme('https')) picture.source,
};
