import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:mail_client/core/file_names.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/office_text.dart';

/// Files as Claude can read them, and the names of those it cannot.
typedef ReadableFiles = ({List<AttachedFile> files, List<String> unreadable});

// So many bytes are done before anybody sees the screen stand still.
const _quick = 100000;

const _longestName = 60;

/// Prepares [files] for Claude, which reads PDF, pictures and plain text. An
/// office file becomes text.
Future<ReadableFiles> readableFiles(List<AttachedFile> files) async {
  final size = files.fold(0, (sum, file) => sum + file.bytes.length);
  return size > _quick ? await _aside(files) : _readable(files);
}

Future<ReadableFiles> _aside(List<AttachedFile> files) =>
    Isolate.run(() => _readable(files));

ReadableFiles _readable(List<AttachedFile> files) {
  final readable = <AttachedFile>[];
  final unreadable = <String>[];
  for (final (index, file) in files.indexed) {
    final AttachedFile(:name, :bytes) = file;
    final ending = _endingOf(bytes);
    final text = ending == null ? _textOf(bytes) : null;
    if (ending == null && text == null) {
      unreadable.add(safeFileName(name));
      continue;
    }
    readable.add(
      AttachedFile(
        _plainName(index + 1, name, ending ?? '.txt'),
        text == null ? bytes : utf8.encode(_shortLines(text)),
      ),
    );
  }
  return (files: readable, unreadable: unreadable);
}

// The number keeps the names apart, and a dash or dot away from the start.
// Claude goes by the ending, which senders get wrong.
String _plainName(int number, String name, String ending) {
  final runes = safeFileName(name).runes;
  final cut = String.fromCharCodes(
    runes.skip(runes.length > _longestName ? runes.length - _longestName : 0),
  );
  // Half a character cannot be in the name of a file.
  final whole = utf8.decode(utf8.encode(cut));
  final right = whole.toLowerCase().endsWith(ending);
  return '$number-$whole${right ? '' : ending}';
}

/// The ending for the kind of file that [bytes] are, if it is a kind that
/// Claude sees as pages or as a picture.
String? _endingOf(Uint8List bytes) {
  final start = latin1.decode(bytes.take(12).toList());
  if (start.startsWith('%PDF')) return '.pdf';
  if (start.startsWith('\u0089PNG')) return '.png';
  if (start.startsWith('\u00ff\u00d8\u00ff')) return '.jpg';
  if (start.startsWith('GIF8')) return '.gif';
  if (start.startsWith('RIFF') && start.endsWith('WEBP')) return '.webp';
  return null;
}

String? _textOf(Uint8List bytes) {
  if (bytes.length > 1 && bytes[0] == 0x50 && bytes[1] == 0x4b) {
    return officeText(bytes);
  }
  // Only files for programs have zeros in them.
  return bytes.take(8000).contains(0)
      ? null
      : utf8.decode(bytes, allowMalformed: true);
}

// Claude is shown only the first 2000 characters of a line.
String _shortLines(String text) =>
    text.replaceAllMapped(RegExp('.{1000}'), (match) => '${match[0]}\n');
