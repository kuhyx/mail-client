import 'dart:convert';
import 'dart:io';

const _script = '''
import fcntl, sys
file = open(sys.argv[1], "a+")
fcntl.lockf(file, fcntl.LOCK_SH)
print("locked", flush=True)
sys.stdin.read()
''';

const _tryScript = '''
import fcntl, sys
try:
    fcntl.lockf(open(sys.argv[1], "a+"), fcntl.LOCK_EX | fcntl.LOCK_NB)
except OSError:
    print("held")
''';

/// Whether a program holds [path]. Within one program nobody can tell.
Future<bool> isLocked(String path) async {
  final result = await Process.run('python3', ['-c', _tryScript, path]);
  return (result.stdout as String).contains('held');
}

/// Another program that locks a file like the open app does.
class OtherProgram {
  new _(this._process);

  final Process _process;

  /// Starts it and waits until it has locked [path].
  static Future<OtherProgram> lock(String path) async {
    final process = await Process.start('python3', ['-c', _script, path]);
    await process.stdout.transform(utf8.decoder).first;
    return OtherProgram._(process);
  }

  /// Ends it, which gives the lock back.
  Future<void> close() async {
    await _process.stdin.close();
    await _process.exitCode;
  }
}
