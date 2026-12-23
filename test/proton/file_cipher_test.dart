import 'dart:math';
import 'dart:typed_data';

import 'package:dart_pg/dart_pg.dart';
// dart_pg takes this type but does not export it.
import 'package:dart_pg/src/enum/compression_algorithm.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/proton/proton_crypto.dart';

void main() {
  late PrivateKey key;
  setUpAll(
    () => key = OpenPGP.decryptPrivateKey(
      OpenPGP.generateKey(
        const ['a@proton.test'],
        'p',
        type: KeyType.curve25519,
      ).armor(),
      'p',
    ) as PrivateKey,
  );
  tearDown(() => Config.aeadProtect = false);

  Uint8List noise(int size) {
    final random = Random(size);
    return Uint8List.fromList([
      for (var i = 0; i < size; i++) random.nextInt(256),
    ]);
  }

  // What another program makes of [bytes]: the keys, then the data.
  Uint8List open(
    Uint8List bytes, {
    CompressionAlgorithm? compression,
    SymmetricAlgorithm? symmetric,
  }) {
    final packets = OpenPGP.encryptBinaryData(
      bytes,
      encryptionKeys: [key.publicKey],
      compression: compression,
      symmetric: symmetric,
    ).packetList;
    return openFile(
      packets.first.encode(),
      Uint8List.fromList([for (final p in packets.skip(1)) ...p.encode()]),
      [key],
    );
  }

  test('seals files that OpenPGP opens', () {
    for (final size in [0, 1, 15, 16, 5000]) {
      final file = sealFile(noise(size), key);
      final message = EncryptedMessage(
        PacketList.decode(
          Uint8List.fromList([...file.keyPackets, ...file.data]),
        ),
      );
      final read = OpenPGP.decryptMessage(message, decryptionKeys: [key]);
      expect(read.literalData.binary, noise(size), reason: '$size bytes');
      expect(openFile(file.keyPackets, file.data, [key]), noise(size));
    }
  });

  test('opens files that others sealed, in any way', () {
    final bytes = noise(3000);
    expect(open(bytes), bytes);
    expect(open(bytes, compression: CompressionAlgorithm.zip), bytes);
    expect(open(bytes, symmetric: SymmetricAlgorithm.aes128), bytes);
    Config.aeadProtect = true;
    expect(open(bytes), bytes);
  });

  test('refuses a file that was changed or cut', () {
    final file = sealFile(noise(1000), key);
    final refuses = throwsA(isA<MailException>());
    for (final at in [10, 500, file.data.length - 1]) {
      final changed = Uint8List.fromList(file.data)..[at] ^= 1;
      expect(() => openFile(file.keyPackets, changed, [key]), refuses);
    }
    expect(
      () => openFile(file.keyPackets, file.data.sublist(0, 900), [key]),
      refuses,
    );
    // Too short to hold even the hash.
    final stub = Uint8List.fromList([0xd2, 4, 1, 0, 0, 0]);
    expect(() => openFile(file.keyPackets, stub, [key]), refuses);
  });

  test('takes seconds, not minutes, for a photo', () {
    final photo = noise(3000000);
    final watch = Stopwatch()..start();
    final file = sealFile(photo, key);
    expect(openFile(file.keyPackets, file.data, [key]), photo);
    expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
  });
}
