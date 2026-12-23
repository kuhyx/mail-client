import 'dart:convert';
import 'dart:io';

import 'package:mail_client/core/models.dart';

/// Keeps one secret text in the system's keyring.
abstract interface class SecretStore {
  /// The stored text, or null when nothing was stored yet.
  Future<String?> read();

  /// Replaces the stored text.
  Future<void> write(String value);
}

/// The Linux keyring through `secret-tool`, so that the app and the command
/// line see the same accounts.
class SecretToolStore implements SecretStore {
  /// [executable] and [entry] are replaceable for tests.
  const new({this.executable = 'secret-tool', this.entry = 'accounts'});

  /// The user's own entry, or the one named by `MAIL_CLIENT_PROFILE`; that
  /// keeps trials away from the real accounts.
  factory forProfile([Map<String, String>? environment]) => SecretToolStore(
    entry:
        (environment ?? Platform.environment)['MAIL_CLIENT_PROFILE'] ??
        'accounts',
  );

  /// The program to run.
  final String executable;

  /// The name of the keyring entry.
  final String entry;

  List<String> get _attributes => ['application', 'mail-client', 'key', entry];

  Future<(int, String, String)> _run(List<String> args, [String? input]) async {
    final Process process;
    try {
      process = await Process.start(executable, args);
    } on ProcessException {
      throw const MailException(
        'secret-tool is missing. Install libsecret (Arch) or libsecret-tools '
        '(Debian).',
      );
    }
    // A program that exits early closes its input; the exit code says why.
    process.stdin.done.ignore();
    process.stdin.write(input ?? '');
    final closed = process.stdin.close()..ignore();
    final output = await Future.wait([
      process.stdout.transform(utf8.decoder).join(),
      process.stderr.transform(utf8.decoder).join(),
    ]);
    await closed.catchError((_) {});
    return (await process.exitCode, output[0], output[1]);
  }

  @override
  Future<String?> read() async {
    final (code, output, error) = await _run(['lookup', ..._attributes]);
    if (code == 0) return output;
    // secret-tool exits 1 without a word when there is no such entry.
    if (error.trim().isEmpty) return null;
    throw MailException('The keyring cannot be read: ${error.trim()}');
  }

  @override
  Future<void> write(String value) async {
    // secret-tool cuts longer input off without a word.
    if (utf8.encode(value).length > 8192) {
      throw const MailException('The keyring entry is full.');
    }
    final (code, _, error) = await _run([
      'store',
      '--label=Mail client accounts',
      ..._attributes,
    ], value);
    if (code != 0) {
      throw MailException('The keyring cannot be written: ${error.trim()}');
    }
  }
}
