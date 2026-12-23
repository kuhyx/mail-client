import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/secret_store.dart';

/// Throwaway mail servers on this machine; see tool/mailsim.
class Sim {
  new _(this._process, this._info);

  final Process _process;
  final Map<String, dynamic> _info;

  /// Builds the simulator when it is missing and starts it.
  static Future<Sim> start() async {
    final binary = File('build/mailsim').absolute;
    if (!binary.existsSync()) {
      final build = await Process.run(
        'go',
        ['build', '-o', binary.path, '.'],
        workingDirectory: 'tool/mailsim',
        environment: {'GOFLAGS': '-mod=mod'},
      );
      if (build.exitCode != 0) throw StateError('${build.stderr}');
    }
    final process = await Process.start(binary.path, const []);
    unawaited(process.stderr.drain<void>());
    final line = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
    return Sim._(process, jsonDecode(line) as Map<String, dynamic>);
  }

  /// The address of the Proton API.
  String get proton => _info['proton'] as String;

  /// The password of every account.
  String get password => _info['password'] as String;

  /// An IMAP account called [name] at gmail.test.
  Account gmail(String name, {String? password}) => Account(
    kind: AccountKind.gmail,
    email: '$name@gmail.test',
    secrets: {
      'password': password ?? this.password,
      'imap': '127.0.0.1:${_info['imapPort']}',
      'smtp': '127.0.0.1:${_info['smtpPort']}',
      'plain': 'yes',
    },
  );

  /// Stops the servers.
  void stop() => _process.kill();
}

/// A [SecretStore] that forgets everything at the end of the test.
class MemoryStore implements SecretStore {
  /// The stored text.
  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;
}
