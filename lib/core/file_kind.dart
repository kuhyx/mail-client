import 'package:enough_mail/enough_mail.dart' show MediaType;
import 'package:mail_client/core/models.dart';

/// What the app can show of a file.
enum FileKind {
  /// A photo or drawing.
  picture,

  /// Pages.
  pdf,

  /// Plain words.
  text,
}

// Text for programs, not for people.
const _forPrograms = {'text/html', 'text/calendar'};

/// How to show [file], or null when the app cannot.
FileKind? kindOf(Attachment file) {
  var type = file.type.toLowerCase();
  // Some programs call everything a stream of bytes.
  if (type.isEmpty || type == 'application/octet-stream') {
    type = MediaType.guessFromFileName(file.name).text;
  }
  if (type.startsWith('image/')) return FileKind.picture;
  if (type == 'application/pdf') return FileKind.pdf;
  final readable = type.startsWith('text/') && !_forPrograms.contains(type);
  return readable ? FileKind.text : null;
}
