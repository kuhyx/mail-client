import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mail_client/core/handover.dart';
import 'package:mail_client/core/secret_store.dart';

/// The keyring of the device the app runs on.
SecretStore deviceStore() => defaultTargetPlatform == TargetPlatform.android
    ? const KeystoreStore()
    : SecretToolStore.forProfile();

/// Where accounts from the PC arrive: a file in the app's own temporary
/// directory. On Linux that directory is open to all users, so there is none.
TakeHandover? deviceHandover() =>
    defaultTargetPlatform == TargetPlatform.android
    ? fileHandover('${Directory.systemTemp.path}/handover.json')
    : null;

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
