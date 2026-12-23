import 'dart:convert';
import 'dart:io';

import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/secret_store.dart';
import 'package:mail_client/core/services.dart';
import 'package:mail_client/proton/proton_api.dart';
import 'package:mail_client/proton/proton_login.dart';

/// Fills the keyring profile "demo" with accounts on throwaway servers.
///
/// Runs until interrupted. Meanwhile the app and the command line work on
/// those accounts when started with MAIL_CLIENT_PROFILE=demo.
Future<void> main() async {
  final process = await Process.start('build/mailsim', const []);
  final info = jsonDecode(
    await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first,
  ) as Map<String, dynamic>;
  final password = info['password'] as String;
  final accounts = Accounts(
    SecretToolStore.forProfile(const {'MAIL_CLIENT_PROFILE': 'demo'}),
  );
  for (final old in await accounts.load()) {
    await accounts.remove(old.email);
  }
  for (final name in ['one', 'two']) {
    await accounts.save(
      Account(
        kind: AccountKind.gmail,
        email: '$name@gmail.test',
        secrets: {
          'password': password,
          'imap': '127.0.0.1:${info['imapPort']}',
          'smtp': '127.0.0.1:${info['smtpPort']}',
          'plain': 'yes',
        },
      ),
    );
  }
  await accounts.save(
    await protonLogin(
      email: 'alice',
      password: password,
      ask: (_) async => null,
      api: ProtonApi(host: info['proton'] as String),
    ),
  );
  final services = Services(accounts);
  final all = await accounts.load();
  const mails = [
    ('Lunch on Friday?', 'Hi,\n\nthe usual place at 13:00?\n\nOne'),
    ('Faktura 12/2026', 'Dzień dobry,\n\nfaktura: https://example.com/12\n'),
    ('Photos from the lake', 'They are at https://example.com/lake.'),
  ];
  for (final (index, (subject, body)) in mails.indexed) {
    await services
        .open(all[index])
        .send(
          Draft(
            to: [for (final account in all) Address(account.email)],
            subject: subject,
            body: body,
          ),
        );
  }
  stdout.writeln('Ready: MAIL_CLIENT_PROFILE=demo. Stop with Ctrl+C.');
  await ProcessSignal.sigint.watch().first;
  for (final account in all) {
    await accounts.remove(account.email);
  }
  process.kill();
  exit(0);
}
