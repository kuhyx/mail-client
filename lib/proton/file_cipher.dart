/// The encryption of attached files, as OpenPGP describes it (RFC 9580, 5.13).
///
/// dart_pg can do this too, but its time grows with the square of the size:
/// a photo of 1.5 MB takes it most of a minute, and this a fraction of a
/// second.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dart_pg/dart_pg.dart';
import 'package:pointycastle/export.dart' show AESEngine, KeyParameter;

const _block = 16;
const _hash = 20;

/// Encrypts [bytes] with the AES [key] into one data packet.
Uint8List encryptFile(Uint8List bytes, Uint8List key) {
  final random = Random.secure();
  final start = [for (var i = 0; i < _block; i++) random.nextInt(256)];
  final plain = BytesBuilder(copy: false)
    ..add(start)
    ..add(start.sublist(_block - 2))
    // Binary data without a name or a date.
    ..add(_head(0xcb, bytes.length + 6))
    ..add(const [0x62, 0, 0, 0, 0, 0])
    ..add(bytes)
    ..add(const [0xd3, _hash]);
  final hash = sha1.convert(plain.toBytes()).bytes;
  final sealed = _cfb((plain..add(hash)).takeBytes(), key, encrypt: true);
  return (BytesBuilder(copy: false)
        ..add(_head(0xd2, sealed.length + 1))
        ..addByte(1)
        ..add(sealed))
      .takeBytes();
}

/// Decrypts what a data packet holds with the AES [key].
Uint8List decryptFile(Uint8List encrypted, Uint8List key) {
  final plain = _cfb(encrypted, key, encrypt: false);
  final end = plain.length - _hash;
  final hash = sha1.convert(Uint8List.sublistView(plain, 0, end));
  if (hash != Digest(plain.sublist(end))) {
    throw const FormatException('The file was changed on its way.');
  }
  final packets = PacketList.decode(plain.sublist(_block + 2, end - 2));
  return LiteralMessage(packets).literalData.binary;
}

List<int> _head(int tag, int length) => [
  tag,
  0xff,
  for (final shift in const [24, 16, 8, 0]) (length >> shift) & 0xff,
];

Uint8List _cfb(Uint8List input, Uint8List key, {required bool encrypt}) {
  final cipher = AESEngine()..init(true, KeyParameter(key));
  final output = Uint8List(input.length);
  final last = Uint8List(_block);
  final mask = Uint8List(_block);
  for (var i = 0; i < input.length; i++) {
    final at = i % _block;
    if (at == 0) cipher.processBlock(last, 0, mask, 0);
    output[i] = input[i] ^ mask[at];
    last[at] = encrypt ? output[i] : input[i];
  }
  return output;
}
