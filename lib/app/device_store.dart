import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mail_client/app/phone_claude.dart';
import 'package:mail_client/app/waiting_job.dart';
import 'package:mail_client/core/app_lock.dart';
import 'package:mail_client/core/claude.dart';
import 'package:mail_client/core/claude_cli.dart';
import 'package:mail_client/core/handover.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/pc_room.dart';
import 'package:mail_client/core/secret_store.dart';
import 'package:path_provider/path_provider.dart';

/// The keyring of the device the app runs on.
SecretStore deviceStore() => defaultTargetPlatform == TargetPlatform.android
    ? const KeystoreStore()
    : SecretToolStore.forProfile();

/// Where the device keeps mail for the time without a connection.
MailStore deviceMail() => defaultTargetPlatform == TargetPlatform.android
    ? DiskMailStore(() async {
        final own = await getApplicationSupportDirectory();
        return Directory('${own.path}/mail');
      })
    : DiskMailStore.forProfile();

/// Whether network and disk have room for all the old mail now.
Future<bool> deviceRoom() =>
    defaultTargetPlatform == TargetPlatform.android ? androidRoom() : pcRoom();

/// Keeps the command line away while the app is open. Android has none.
AppLock deviceLock() => defaultTargetPlatform == TargetPlatform.android
    ? const AppLock()
    : const AppLock(mailFolder);

/// Where accounts from the PC arrive: a file in the app's own temporary
/// directory. On Linux that directory is open to all users, so there is none.
TakeHandover? deviceHandover() =>
    defaultTargetPlatform == TargetPlatform.android
    ? fileHandover('${Directory.systemTemp.path}/handover.json')
    : null;

/// The user's Claude: an app of its own on Android, else a program.
AskClaude deviceClaude() => defaultTargetPlatform == TargetPlatform.android
    ? askPhone
    : ClaudeCli().call;

/// Text encrypted with a key from the Android keystore, or from the browser.
class KeystoreStore implements SecretStore {
  /// Each [entry] of the installed app is separate.
  const new([this.entry = 'accounts']);

  /// Names what is kept.
  final String entry;

  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: entry);

  @override
  Future<void> write(String value) => _storage.write(key: entry, value: value);
}
