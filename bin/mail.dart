import 'dart:io';

import 'package:mail_client/cli/cli.dart';
import 'package:mail_client/cli/terminal.dart';
import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/app_lock.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/pc_room.dart';
import 'package:mail_client/core/secret_store.dart';
import 'package:mail_client/core/services.dart';

Future<void> main(List<String> args) async {
  final services = Services(
    Accounts(SecretToolStore.forProfile()),
    store: DiskMailStore.forProfile(),
    bulk: pcRoom,
    lock: const AppLock(mailFolder),
  );
  final code = await runCli(args, services, Terminal(stdin, stdout, stderr));
  await stdout.flush();
  await stderr.flush();
  exit(code);
}
