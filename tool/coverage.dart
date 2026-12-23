import 'dart:io';

// Holds declarations only, so no test can run a line of it.
const _noCode = {'lib/core/backend.dart'};

/// Prints what `coverage/lcov.info` leaves out and fails under 100 %.
///
/// Files no test imports are missing from the report, so they count as gaps.
void main() {
  final gaps = <String>[];
  final seen = <String>{};
  var file = '';
  for (final line in File('coverage/lcov.info').readAsLinesSync()) {
    if (line.startsWith('SF:')) {
      file = line.substring(3);
      seen.add(file);
    } else if (line.startsWith('DA:') && line.endsWith(',0')) {
      gaps.add('$file:${line.substring(3).split(',').first}');
    }
  }
  final sources = Directory('lib').listSync(recursive: true).whereType<File>();
  for (final source in sources.where((f) => f.path.endsWith('.dart'))) {
    if (_noCode.contains(source.path)) continue;
    if (!seen.contains(source.path)) gaps.add('${source.path}: never loaded');
  }
  if (gaps.isEmpty) {
    stdout.writeln('Coverage is 100 % of ${seen.length} files.');
    return;
  }
  stdout.writeln('Not covered:\n${gaps.join('\n')}');
  exitCode = 1;
}
