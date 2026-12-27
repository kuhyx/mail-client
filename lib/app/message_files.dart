import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;
import 'package:mail_client/core/body_text.dart';
import 'package:mail_client/core/mail_design.dart';
import 'package:mail_client/core/models.dart';

/// Gets the picture at the address from this device, or else with the second
/// argument.
typedef KeepPicture = Future<Uint8List> Function(
  Uri source,
  Future<Uint8List> Function() fetch,
);

/// An open message, its files and the pictures in its text.
///
/// Every file is fetched once, however often it is shown or saved.
class MessageFiles {
  /// The second argument gets the file behind an entry of
  /// [MailMessage.attachments]. [_keep] returns a picture on the web, which
  /// the third argument fetches, and may keep it.
  new(this.message, this._fetch, {required this._keep});

  /// The message.
  final MailMessage message;

  final Future<AttachedFile> Function(int index) _fetch;
  final KeepPicture _keep;
  final _files = <int, Future<AttachedFile>>{};
  final _pictures = <Uri, Future<Uint8List?>>{};
  final _web = http.Client();
  Future<void> _queue = Future.value();
  bool _closed = false;

  /// Whether the sender laid the message out, not just wrote it.
  late final bool designed = hasDesign(message);

  /// The body, with pictures.
  late final List<TextPart> parts = screenParts(message);

  // The files that are pictures in the text.
  late final Set<int> _inText = {
    for (final part in parts)
      if (part.picture case final picture?) ?indexOf(picture),
  };

  /// The files the text does not show.
  late final List<(int, Attachment)> rest = [
    for (final (index, file) in message.attachments.indexed)
      if (!_inText.contains(index)) (index, file),
  ];

  /// Which file [picture] is, or null when it is none.
  int? indexOf(Picture picture) {
    if (picture.source.scheme != 'cid') return null;
    final id = _idIn(picture.source);
    if (id.isEmpty) return null;
    final index = message.attachments.indexWhere((f) => f.contentId == id);
    return index < 0 ? null : index;
  }

  static String _idIn(Uri source) {
    try {
      return Uri.decodeComponent(source.path);
    } on FormatException {
      return source.path;
    }
  }

  /// Fetches a file the user asked for. A failure is not kept.
  Future<AttachedFile> file(int index) =>
      _files[index] ??= _fetch(index).onError<Object>((error, trace) {
        _files.remove(index)?.ignore();
        Error.throwWithStackTrace(error, trace);
      });

  /// Fetches a file to show it unasked: one after the other, so that many
  /// photos neither fill the memory nor hold up what the user asks for.
  Future<AttachedFile> later(int index) {
    final result = _queue.then(
      (_) => _closed
          ? throw const MailException('The message was closed.')
          : file(index),
    );
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// The content of [picture], or null when there is nothing to see in it.
  Future<Uint8List?> pictureBytes(Picture picture) =>
      _pictures[picture.source] ??= _pictureBytes(picture);

  Future<Uint8List?> _pictureBytes(Picture picture) async {
    final source = picture.source;
    final index = indexOf(picture);
    final bytes = switch (source.scheme) {
      _ when index != null => (await later(index)).bytes,
      'data' => source.data!.contentAsBytes(),
      'https' => await _keep(source, () => _web.readBytes(source)),
      _ => throw const MailException('This picture did not come along.'),
    };
    // Pixels that report the opening of a mail, or make room in it.
    return await _isSpeck(bytes) ? null : bytes;
  }

  static Future<bool> _isSpeck(Uint8List bytes) async {
    var speck = false;
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (width, height) {
        speck = width <= 2 || height <= 2;
        return const ui.TargetImageSize();
      },
    );
    codec.dispose();
    return speck;
  }

  /// Stops fetching.
  void close() {
    _closed = true;
    _web.close();
  }
}
