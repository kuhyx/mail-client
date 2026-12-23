import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mail_client/core/secret_store.dart';

/// The keyring of the device the app runs on.
SecretStore deviceStore() => defaultTargetPlatform == TargetPlatform.android
    ? const KeystoreStore()
    : SecretToolStore.forProfile();

/// Text encrypted with a key from the Android keystore.
class KeystoreStore implements SecretStore {
  /// There is one entry per installed app.
  const new();

  static const _storage = FlutterSecureStorage();
  static const _key = 'accounts';

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
}
