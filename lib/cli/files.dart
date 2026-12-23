import 'dart:io';

import 'package:mail_client/core/file_names.dart';
import 'package:mail_client/core/models.dart';

/// Reads the file at [path] for sending.
Future<AttachedFile> readFile(String path) async {
  try {
    final file = File(path);
    return AttachedFile(file.uri.pathSegments.last, await file.readAsBytes());
  } on FileSystemException catch (error) {
    throw _problem('read', path, error);
  }
}

/// Writes [file] into the folder [directory] and returns the path.
///
/// Nothing is overwritten: a taken name gets a number.
Future<String> saveFile(AttachedFile file, String directory) async {
  final name = safeFileName(file.name);
  final dot = name.lastIndexOf('.');
  final (stem, ending) = dot > 0
      ? (name.substring(0, dot), name.substring(dot))
      : (name, '');
  for (var copy = 0; ; copy++) {
    final path = '$directory/$stem${copy == 0 ? '' : ' ($copy)'}$ending';
    try {
      final target = await File(path).create(exclusive: true);
      await target.writeAsBytes(file.bytes);
      return path;
    } on PathExistsException {
      continue;
    } on FileSystemException catch (error) {
      throw _problem('write', path, error);
    }
  }
}

MailException _problem(String what, String path, FileSystemException error) =>
    MailException(
      'Cannot $what $path: ${error.osError?.message ?? error.message}.',
    );
