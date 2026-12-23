import 'dart:convert';
import 'dart:io';

/// Runs a program with [input] piped in; the exit code and what it printed as
/// result and as error come back.
///
/// Secrets go through [input]: arguments would show in the process list.
Future<(int, String, String)> runPiped(
  String executable,
  List<String> args, [
  String input = '',
]) async {
  final process = await Process.start(executable, args);
  // A program that exits early closes its input; the exit code says why.
  process.stdin.done.ignore();
  process.stdin.write(input);
  final closed = process.stdin.close()..ignore();
  final output = await Future.wait([
    process.stdout.transform(utf8.decoder).join(),
    process.stderr.transform(utf8.decoder).join(),
  ]);
  await closed.catchError((_) {});
  return (await process.exitCode, output[0], output[1]);
}
