import 'dart:io';

import 'package:mail_client/core/handover.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/piped.dart';

/// Hands accounts to the app on the phone. Without any it only checks that
/// the phone and the app are there.
typedef GiveToPhone = Future<void> Function(List<Account> accounts);

const _package = 'com.kuhy.mail_client';

/// Uses the phone on the USB cable, or the one `ANDROID_SERIAL` names.
///
/// `HandoverProvider.kt` is the other end. [executable], [package] and
/// [environment] are replaceable for tests.
GiveToPhone giveOverAdb({
  String executable = 'adb',
  String package = _package,
  Map<String, String>? environment,
}) => (accounts) async {
  final named = (environment ?? Platform.environment)['ANDROID_SERIAL'];
  Future<(int, String)> shell(List<String> command, [String input = '']) async {
    try {
      final (code, output, error) = await runPiped(executable, [
        if (named == null) '-d',
        'shell',
        ...command,
      ], input);
      return (code, '$output$error'.trim());
    } on ProcessException {
      throw const MailException('adb is missing (package android-tools).');
    }
  }

  Future<void> content(List<String> command, [String input = '']) async {
    final (code, said) = await shell(['content', ...command], input);
    // Android reports failures here in words only, and success not at all.
    if (code == 0 && said.isEmpty) return;
    if (said.contains('Could not find provider')) {
      throw const MailException('Install or update Mail on the phone first.');
    }
    // The rest is a stack trace.
    final reason = said.split('\n').take(2).join(' ');
    throw MailException('The phone does not take accounts: $reason');
  }

  final uri = 'content://$package.handover/accounts';
  await content(['write', '--uri', uri], writeHandover(accounts));
  if (accounts.isEmpty) return;
  await content(['update', '--uri', uri, '--bind', 'ready:b:true']);
  // The app takes them when it comes to the front, so this only saves a tap.
  await shell(['am', 'start', '-n', '$package/$_package.MainActivity']);
};
