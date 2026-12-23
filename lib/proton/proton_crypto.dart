/// The OpenPGP side of Proton Mail. Plain functions, so they can run in an
/// isolate: pure Dart cryptography is slow enough to freeze a screen.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_pg/dart_pg.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/proton/file_cipher.dart';

/// An armored private key and the token that unlocks it.
///
/// Address keys carry a token, encrypted to the user key. Old accounts have
/// none: there the account's own passphrase opens every key.
typedef LockedKey = ({String armored, String? token});

/// A file ready for Proton: `data` opens with the session key inside
/// `keyPackets`, and `signature` proves who made it.
typedef SealedFile = ({
  Uint8List keyPackets,
  Uint8List data,
  Uint8List signature,
});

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
    final data = OpenPGP.decrypt(_bare(armored), decryptionKeys: keys);
    return utf8.decode(data.literalData.binary, allowMalformed: true);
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

/// Encrypts the content of a file to [key].
SealedFile sealFile(Uint8List bytes, PrivateKey key) {
  final owner = [key.publicKey];
  final session = OpenPGP.generateSessionKey(owner, SymmetricAlgorithm.aes256);
  final signature = OpenPGP.signDetached(OpenPGP.createLiteralMessage(bytes), [
    key,
  ]);
  return (
    keyPackets: OpenPGP.encryptSessionKey(
      session,
      encryptionKeys: owner,
    ).encode(),
    data: encryptFile(bytes, session.encryptionKey),
    signature: signature.packetList.encode(),
  );
}

/// Decrypts the [data] of a file through its [keyPackets].
Uint8List openFile(
  Uint8List keyPackets,
  Uint8List data,
  List<PrivateKey> keys,
) {
  try {
    final whole = PacketList.decode(
      Uint8List.fromList([...keyPackets, ...data]),
    );
    final session = OpenPGP.decryptSessionKey(whole, decryptionKeys: keys);
    final sealed = whole
        .whereType<SymEncryptedIntegrityProtectedDataPacket>()
        .firstOrNull;
    if (sealed != null &&
        sealed.aead == null &&
        session.symmetric.name.startsWith('aes')) {
      return decryptFile(sealed.encrypted, session.encryptionKey);
    }
    return OpenPGP.decryptMessage(
      EncryptedMessage(whole),
      decryptionKeys: keys,
    ).literalData.binary;
    // dart_pg reports damage as Errors and Exceptions of varying type.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    throw const MailException('This attachment cannot be decrypted.');
  }
}

/// Builds the package Proton delivers.
///
/// [files] has the key packets of each uploaded file by its id there.
///
/// [recipients] maps each address to its armored Proton key, or to null when
/// the address is outside Proton. Those get the text in the clear, so the
/// package then carries the key of the body.
Map<String, dynamic> buildPackage(
  String text,
  PrivateKey key,
  Map<String, String?> recipients, {
  Map<String, Uint8List> files = const {},
}) {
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
  final sessions = {
    for (final MapEntry(key: id, value: packets) in files.entries)
      id: OpenPGP.decryptSessionKey(
        PacketList.decode(packets),
        decryptionKeys: [key],
      ),
  };
  var type = 0;
  final addresses = <String, dynamic>{};
  for (final MapEntry(key: email, value: armored) in recipients.entries) {
    if (armored == null) {
      type |= clear;
      addresses[email] = {'Type': clear, 'Signature': 0};
    } else {
      type |= internal;
      final theirs = [OpenPGP.readPublicKey(_bare(armored))];
      final body = OpenPGP.encryptSessionKey(session, encryptionKeys: theirs);
      addresses[email] = {
        'Type': internal,
        'Signature': 1,
        'BodyKeyPacket': base64.encode(body.encode()),
        'AttachmentKeyPackets': {
          for (final MapEntry(key: id, value: session) in sessions.entries)
            id: base64.encode(
              OpenPGP.encryptSessionKey(
                session,
                encryptionKeys: theirs,
              ).encode(),
            ),
        },
      };
    }
  }
  return {
    'Addresses': addresses,
    'MIMEType': 'text/plain',
    'Type': type,
    'Body': base64.encode(_dataPacket(message.packetList)),
    if (type & clear != 0) ...{
      'BodyKey': _bareKey(session.encryptionKey, session.symmetric),
      'AttachmentKeys': {
        for (final MapEntry(key: id, value: session) in sessions.entries)
          id: _bareKey(session.encryptionKey, session.symmetric),
      },
    },
  };
}

Uint8List _dataPacket(Iterable<Object> packets) => packets
    .whereType<SymEncryptedIntegrityProtectedDataPacket>()
    .single
    .encode();

Map<String, String> _bareKey(Uint8List key, SymmetricAlgorithm algorithm) => {
  'Key': base64.encode(key),
  'Algorithm': algorithm.name,
};

// dart_pg reads armor with bare newlines only.
String _bare(String armored) => armored.replaceAll('\r', '');
