import 'dart:io';

import 'package:mail_client/cli/cli.dart';
import 'package:mail_client/cli/terminal.dart';
import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/secret_store.dart';
import 'package:mail_client/core/services.dart';

Future<void> main(List<String> args) async {
  final services = Services(
    Accounts(SecretToolStore.forProfile()),
    store: DiskMailStore.forProfile(),
  );
  final code = await runCli(args, services, Terminal(stdin, stdout, stderr));
  await stdout.flush();
  await stderr.flush();
  exit(code);
}
