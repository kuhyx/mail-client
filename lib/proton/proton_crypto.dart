/// The OpenPGP side of Proton Mail. Plain functions, so they can run in an
/// isolate: pure Dart cryptography is slow enough to freeze a screen.
library;

import 'dart:convert';

import 'package:dart_pg/dart_pg.dart';
import 'package:mail_client/core/models.dart';

/// An armored private key and the token that unlocks it.
///
/// Address keys carry a token, encrypted to the user key. Old accounts have
/// none: there the account's own passphrase opens every key.
typedef LockedKey = ({String armored, String? token});

/// Unlocks [addressKeys] through the [userKeys] of the account.
///
/// Keys that do not open are skipped; Proton keeps retired ones around.
List<PrivateKey> unlockKeys({
  required List<String> userKeys,
  required List<LockedKey> addressKeys,
  required String passphrase,
}) {
  final users = [
    for (final armored in userKeys) ?_unlock(armored, () => passphrase),
  ];
  final keys = [
    for (final key in addressKeys)
      ?_unlock(
        key.armored,
        () => key.token == null ? passphrase : decryptText(key.token!, users),
      ),
  ];
  if (keys.isEmpty) {
    throw const MailException(
      'The Proton keys do not open with this password.',
    );
  }
  return keys;
}

PrivateKey? _unlock(String armored, String Function() passphrase) {
  try {
    return OpenPGP.decryptPrivateKey(_bare(armored), passphrase())
        as PrivateKey;
    // dart_pg reports a wrong passphrase as an Error of varying type.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return null;
  }
}

/// Decrypts an [armored] message to text.
String decryptText(String armored, List<PrivateKey> keys) {
  try {
    final data = OpenPGP.decrypt(
      _bare(armored),
      decryptionKeys: keys,
    ).literalData;
    return data.text.isNotEmpty
        ? data.text
        : utf8.decode(data.binary, allowMalformed: true);
    // dart_pg reports damage as Errors and Exceptions of varying type.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    throw const MailException('This message cannot be decrypted.');
  }
}

/// Encrypts [text] to [key], armored. Used for the draft Proton keeps.
String encryptText(String text, PrivateKey key) => OpenPGP.encryptCleartext(
  text,
  encryptionKeys: [key.publicKey],
  signingKeys: [key],
).armor();

/// Builds the package Proton delivers.
///
/// [recipients] maps each address to its armored Proton key, or to null when
/// the address is outside Proton. Those get the text in the clear, so the
/// package then carries the key of the body.
Map<String, dynamic> buildPackage(
  String text,
  PrivateKey key,
  Map<String, String?> recipients,
) {
  const internal = 1;
  const clear = 4;
  final message = OpenPGP.encryptCleartext(
    text,
    encryptionKeys: [key.publicKey],
    signingKeys: [key],
  );
  final session = OpenPGP.decryptSessionKey(
    message.packetList,
    decryptionKeys: [key],
  );
  var type = 0;
  final addresses = <String, dynamic>{};
  for (final MapEntry(key: email, value: armored) in recipients.entries) {
    if (armored == null) {
      type |= clear;
      addresses[email] = {'Type': clear, 'Signature': 0};
    } else {
      type |= internal;
      final packets = OpenPGP.encryptSessionKey(
        session,
        encryptionKeys: [OpenPGP.readPublicKey(_bare(armored))],
      );
      addresses[email] = {
        'Type': internal,
        'Signature': 1,
        'BodyKeyPacket': base64.encode(packets.encode()),
      };
    }
  }
  return {
    'Addresses': addresses,
    'MIMEType': 'text/plain',
    'Type': type,
    'Body': base64.encode(
      message.packetList
          .whereType<SymEncryptedIntegrityProtectedDataPacket>()
          .single
          .encode(),
    ),
    if (type & clear != 0)
      'BodyKey': {
        'Key': base64.encode(session.encryptionKey),
        'Algorithm': session.symmetric.name,
      },
  };
}

// dart_pg reads armor with bare newlines only.
String _bare(String armored) => armored.replaceAll('\r', '');
