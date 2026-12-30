import 'dart:async';

import 'package:mail_client/core/claude.dart';
import 'package:mail_client/core/models.dart';
import 'package:phone_claude/phone_claude.dart';

/// Asks the user's own app "Claude" on this phone, which is signed in with
/// the user's plan; an [AskClaude].
Future<Object?> askPhone(ClaudeAsk ask, Future<void> stop) async {
  final phone = PhoneClaude.instance;
  final question = PhoneAsk(
    // Its small model would miss too much. The other one is [claudeModel].
    engine: PhoneEngine.claude,
    effort: claudeEffort,
    timeout: claudeTime,
    system: ask.system,
    prompt: ask.prompt,
    schema: ask.schema,
    files: [
      for (final AttachedFile(:name, :bytes) in ask.files)
        PhoneFile.bytes(name, bytes),
    ],
  );
  unawaited(stop.then((_) => phone.cancel(question.id)));
  try {
    return (await phone.ask(question)).data;
  } on PhoneClaudeException catch (failure) {
    throw MailException(_words(failure));
  }
}

// One word and what is live in it; the app named "Claude" is the helper.
String _words(PhoneClaudeException failure) => switch (failure.code) {
  PhoneClaudeException.notInstalled => 'Install: "Claude"',
  'not_allowed' => 'Reinstall: "Claude"',
  'not_set_up' => 'Open: "Claude"',
  'not_logged_in' => 'Login: "Claude"',
  'limit' => 'Limit${_until(failure.resetsAt)}',
  'offline' => 'Offline',
  'busy_update' => 'Updating: "Claude"',
  PhoneClaudeException.timeout => 'Timeout',
  _ => 'Failed: "Claude" (${failure.code})',
};

String _until(DateTime? resets) {
  if (resets == null) return '';
  final DateTime(:hour, :minute) = resets.toLocal();
  return ' → $hour:${'$minute'.padLeft(2, '0')}';
}
