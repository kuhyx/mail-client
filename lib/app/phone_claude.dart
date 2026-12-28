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

String _words(PhoneClaudeException failure) => switch (failure.code) {
  PhoneClaudeException.notInstalled =>
    'Install the app "Claude" from your app store first.',
  'not_allowed' =>
    'The app "Claude" refused this app. Install both from your app store.',
  'not_set_up' => 'Open the app "Claude" once, so that it can set itself up.',
  'not_logged_in' => 'Open the app "Claude" and sign in.',
  'limit' => 'Your Claude plan is used up${_until(failure.resetsAt)}.',
  'offline' => 'Claude needs a connection to the internet.',
  'busy_update' => 'The app "Claude" is updating. Try again in a minute.',
  PhoneClaudeException.timeout => 'Claude took too long. Try again.',
  _ => 'The app "Claude" gave no answer (${failure.code}). Try again.',
};

String _until(DateTime? resets) {
  if (resets == null) return ' for now';
  final DateTime(:hour, :minute) = resets.toLocal();
  return ' until $hour:${'$minute'.padLeft(2, '0')}';
}
