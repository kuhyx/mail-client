import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:mail_client/core/claude.dart';
import 'package:mail_client/core/models.dart';

/// The `claude` program of this PC, which is signed in with the user's plan.
class ClaudeCli {
  /// [program] and [environment] are replaceable for tests.
  new({
    String? program,
    Map<String, String>? environment,
    this.time = claudeTime,
  }) : program = program ?? _installed(),
       environment = _planOnly(environment ?? Platform.environment);

  /// What is started.
  final String program;

  /// What it gets to know about this PC.
  final Map<String, String> environment;

  /// How long it may work.
  final Duration time;

  // A program started from the menu often does not have this folder in PATH.
  static String _installed() {
    final own = '${Platform.environment['HOME']}/.local/bin/claude';
    return File(own).existsSync() ? own : 'claude';
  }

  // Without what would bill an API key instead of the plan, or tie it to a
  // Claude session this app was started from.
  static Map<String, String> _planOnly(Map<String, String> all) => {
    for (final MapEntry(:key, :value) in all.entries)
      if (key == 'CLAUDE_CONFIG_DIR' ||
          key == 'CLAUDE_CODE_OAUTH_TOKEN' ||
          !(key.startsWith('ANTHROPIC_') || key.startsWith('CLAUDE')))
        key: value,
    // An @/path in a mail would else bring that file along.
    'CLAUDE_CODE_DISABLE_ATTACHMENTS': '1',
    'CLAUDE_CODE_DISABLE_CLAUDE_MDS': '1',
    'CLAUDE_CODE_DISABLE_AUTO_MEMORY': '1',
  };

  /// Answers [ask]; an [AskClaude].
  Future<Object?> call(ClaudeAsk ask, Future<void> stop) async {
    final folder = await Directory.systemTemp.createTemp('mail-client-claude');
    try {
      for (final AttachedFile(:name, :bytes) in ask.files) {
        await File('${folder.path}/$name').writeAsBytes(bytes);
      }
      return await _run(ask, await folder.resolveSymbolicLinks(), stop);
    } finally {
      await folder.delete(recursive: true);
    }
  }

  Future<Object?> _run(ClaudeAsk ask, String folder, Future<void> stop) async {
    final Process process;
    try {
      process = await Process.start(
        program,
        [
          '-p',
          '--disable-slash-commands',
          '--strict-mcp-config',
          '--no-session-persistence',
          ...['--setting-sources', ''],
          ...['--permission-mode', 'dontAsk'],
          ...['--model', claudeModel],
          ...['--effort', claudeEffort],
          ...['--tools', 'Read'],
          ...['--allowedTools', 'Read(/$folder/**)'],
          ...['--output-format', 'json'],
          ...['--json-schema', jsonEncode(ask.schema)],
          ...['--system-prompt', ask.system],
        ],
        workingDirectory: folder,
        environment: environment,
        includeParentEnvironment: false,
      );
    } on ProcessException {
      throw const MailException(
        'Claude Code does not start on this PC. Install it and sign in with '
        'your plan.',
      );
    }
    var late = false;
    final timer = Timer(time, () => late = process.kill());
    unawaited(stop.then((_) => process.kill()));
    process.stdin.done.ignore();
    process.stdin.write(ask.prompt);
    process.stdin.close().ignore();
    final [output, errors] = await Future.wait([
      process.stdout.transform(const Utf8Decoder(allowMalformed: true)).join(),
      process.stderr.transform(const Utf8Decoder(allowMalformed: true)).join(),
    ]);
    await process.exitCode;
    timer.cancel();
    if (late) throw const MailException('Claude took too long. Try again.');
    return _answer(output, errors);
  }

  static Object? _answer(String output, String errors) {
    Object? said;
    try {
      said = jsonDecode(output);
    } on FormatException {
      // Told below.
    }
    // One object, or everything that happened with that object at the end.
    final result = said is List ? said.lastOrNull : said;
    if (result case {'is_error': false, 'structured_output': final answer?}) {
      return answer;
    }
    final why = result is Map ? '${result['result'] ?? ''}' : errors.trim();
    throw MailException(
      'Claude gave no answer. '
              '${why.length > 300 ? why.substring(0, 300) : why}'
          .trim(),
    );
  }
}
