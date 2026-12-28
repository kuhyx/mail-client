import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mail_client/app/message_files.dart';
import 'package:mail_client/core/analysis.dart';
import 'package:mail_client/core/claude.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/readable_files.dart';
import 'package:mail_client/core/services.dart';

/// Claude at work on one mail, or done with it.
class Reading {
  final _stop = Completer<void>();

  /// What Claude found, once it is done.
  Analysis? analysis;

  /// Why there is no answer, if so.
  String? problem;
}

/// Has Claude read mails. What it says stays until the user closes it or the
/// app ends, also while other mails are open.
class Analyst extends ChangeNotifier {
  /// Asks with [_ask].
  new(this._ask);

  final AskClaude _ask;
  final _readings = <(String, String), Reading>{};

  // Smaller ones are logos and lines. More than a few cost too much time.
  static const _leastPicture = 10000;
  static const _mostPictures = 20;

  /// What Claude does or did with the message [line]; null when nobody asked.
  Reading? of(MailSummary line) => _readings[line.same];

  /// Has Claude read the message [line], whose content is [files].
  Future<void> read(MailSummary line, MessageFiles files) async {
    final reading = _readings[line.same] = Reading();
    notifyListeners();
    try {
      reading.analysis = await _analyze(files, reading._stop);
    } on Object catch (error) {
      reading.problem = problemText(error);
    }
    // Else the user has closed it, or the whole app.
    if (_readings[line.same] == reading) notifyListeners();
  }

  /// Stops Claude if it still reads [line], and forgets what it said.
  void close(MailSummary line) {
    _readings.remove(line.same)?._stop.complete();
    notifyListeners();
  }

  @override
  void dispose() {
    for (final reading in _readings.values) {
      reading._stop.complete();
    }
    _readings.clear();
    super.dispose();
  }

  Future<Analysis> _analyze(MessageFiles files, Completer<void> stop) async {
    final message = files.message;
    final (pictures, lost) = await _webPictures(files);
    final readable = await readableFiles([
      for (final index in message.attachments.indexed.map((e) => e.$1))
        await files.file(index),
      ...pictures,
    ]);
    final missing = [
      ...readable.unreadable,
      if (lost == 1) '1 picture' else if (lost > 1) '$lost pictures',
      if (wholeBody(message).length > longestBody) 'the end of the text',
    ];
    // Nobody waits for it any more, so it need not cost anything.
    if (stop.isCompleted) throw const MailException('Stopped.');
    final ask = analysisAsk(
      message,
      files: readable,
      missing: missing,
      now: DateTime.now(),
    );
    return Analysis.fromAnswer(await _ask(ask, stop.future), notRead: missing);
  }

  // Some mails are nothing but a picture that lies on the web. Also tells how
  // many could not be had.
  static Future<(List<AttachedFile>, int)> _webPictures(
    MessageFiles files,
  ) async {
    final found = <AttachedFile>[];
    final seen = <Uri>{};
    var lost = 0;
    for (final part in files.parts) {
      final picture = part.picture;
      if (picture == null || files.indexOf(picture) != null) continue;
      if (!seen.add(picture.source) || found.length == _mostPictures) continue;
      try {
        final bytes = await files.pictureBytes(picture);
        if (bytes != null && bytes.length >= _leastPicture) {
          found.add(AttachedFile('picture in the text', bytes));
        }
      } on Object {
        lost++;
      }
    }
    return (found, lost);
  }
}
