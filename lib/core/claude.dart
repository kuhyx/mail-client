import 'package:mail_client/core/models.dart';

/// Asks Claude on this device, with the user's own plan. It answers as the
/// schema of [ask] says. Once [stop] completes, the work ends and so the
/// answer fails.
typedef AskClaude = Future<Object?> Function(ClaudeAsk ask, Future<void> stop);

/// How long Claude may work on one question.
const Duration claudeTime = Duration(minutes: 5);

/// Which Claude answers.
const claudeModel = 'sonnet';

/// How much it thinks first.
const claudeEffort = 'medium';

/// A question for Claude. It can look at [files] and at nothing else: a
/// stranger's mail could otherwise talk it into giving something away.
class ClaudeAsk {
  /// Bundles the question with its [files].
  const new({
    required this.system,
    required this.prompt,
    required this.schema,
    this.files = const [],
  });

  /// What Claude is to do, from us.
  final String system;

  /// What it is to work on.
  final String prompt;

  /// The JSON schema of the answer.
  final Map<String, Object?> schema;

  /// The files that go along; no two have the same name.
  final List<AttachedFile> files;
}
