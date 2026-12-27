import 'dart:io';

/// So much of the disk stays free, in kilobytes.
const int _spare = 2 * 1000 * 1000;

const _network = 'org.freedesktop.NetworkManager';

/// Whether this PC has room for all the old mail now: a network that does not
/// count bytes, and space on the disk.
Future<bool> pcRoom([
  Future<ProcessResult> Function(String program, List<String> args) run =
      Process.run,
]) async {
  Future<String> output(String program, List<String> args) async {
    try {
      return (await run(program, args)).stdout as String;
    } on ProcessException {
      return '';
    }
  }

  final metered = await output('busctl', [
    'get-property',
    _network,
    '/${_network.replaceAll('.', '/')}',
    _network,
    'Metered',
  ]);
  // Yes, or probably. Without NetworkManager nobody can tell.
  if (metered.trim() case 'u 1' || 'u 3') return false;
  final home = Platform.environment['HOME']!;
  final disk = (await output('df', ['-Pk', home])).trim().split('\n').last;
  final free = int.tryParse(
    disk.split(RegExp(r'\s+')).elementAtOrNull(3) ?? '',
  );
  return free != null && free > _spare;
}
