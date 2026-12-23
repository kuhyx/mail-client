/// Proton's flavour of SRP-6a: the password never leaves the device, and the
/// server has to prove it knows the verifier too.
///
/// All numbers are 2048 bit and little endian. Protocol reference:
/// github.com/ProtonMail/go-srp (MIT).
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:bcrypt/bcrypt.dart';
import 'package:crypto/crypto.dart';
import 'package:dart_pg/dart_pg.dart';
import 'package:mail_client/core/models.dart';

/// Signs every SRP modulus Proton hands out; pinned so a forged modulus
/// cannot weaken the login.
const _modulusKey = '''
-----BEGIN PGP PUBLIC KEY BLOCK-----

xjMEXAHLgxYJKwYBBAHaRw8BAQdAFurWXXwjTemqjD7CXjXVyKf0of7n9Ctm
L8v9enkzggHNEnByb3RvbkBzcnAubW9kdWx1c8J3BBAWCgApBQJcAcuDBgsJ
BwgDAgkQNQWFxOlRjyYEFQgKAgMWAgECGQECGwMCHgEAAPGRAP9sauJsW12U
MnTQUZpsbJb53d0Wv55mZIIiJL2XulpWPQD/V6NglBd96lZKBmInSXX/kXat
Sv+y0io+LR8i2+jV+AbOOARcAcuDEgorBgEEAZdVAQUBAQdAeJHUz1c9+KfE
kSIgcBRE3WuXC4oj5a2/U3oASExGDW4DAQgHwmEEGBYIABMFAlwBy4MJEDUF
hcTpUY8mAhsMAAD/XQD8DxNI6E78meodQI+wLsrKLeHn32iLvUqJbVDhfWSU
WO4BAMcm1u02t4VKw++ttECPt+HUgPUq5pqQWe5Q2cW4TMsE
=Y4Mw
-----END PGP PUBLIC KEY BLOCK-----
''';

const _bits = 2048;
const int _bytes = _bits ~/ 8;

/// A login that cannot continue safely, for example a forged modulus.
class SrpException extends MailException {
  /// Wraps the message, which is shown to the user.
  const new(super.message);
}

/// What the client sends, and what the server must answer with.
class SrpProofs {
  /// The three base64 values of one login attempt.
  const new({
    required this.clientEphemeral,
    required this.clientProof,
    required this.serverProof,
  });

  /// Client public value, base64.
  final String clientEphemeral;

  /// Proof that the client knows the password, base64.
  final String clientProof;

  /// The only answer a genuine server can give, base64.
  final String serverProof;
}

/// Checks the signature on [signedModulus] and returns the modulus bytes.
Uint8List readModulus(String signedModulus) {
  final key = OpenPGP.readPublicKey(_modulusKey);
  // dart_pg reads armor with bare newlines only; Proton sends CRLF.
  final message = SignedMessage.fromArmored(signedModulus.replaceAll('\r', ''));
  final checks = message.verify([key]);
  if (checks.isEmpty || !checks.every((check) => check.isVerified)) {
    throw const SrpException('Proton sent a login key with a bad signature.');
  }
  return base64.decode(message.text.trim());
}

/// Computes the proofs for one login attempt.
///
/// [random] is replaceable so tests can repeat a run.
SrpProofs srpProofs({
  required int version,
  required String password,
  required String salt,
  required Uint8List modulus,
  required String serverEphemeral,
  Random? random,
}) {
  if (version != 3 && version != 4) {
    throw SrpException(
      'This account uses the old login version $version. Sign in once at '
      'account.proton.me to upgrade it.',
    );
  }
  final n = _toInt(modulus);
  final b = _toInt(base64.decode(serverEphemeral));
  final top = n - BigInt.one;
  if (n.bitLength != _bits || b <= BigInt.one || b >= top) {
    throw const SrpException('Proton sent login values out of range.');
  }

  final hash = _bcrypt(password, [
    ...base64.decode(salt),
    ...'proton'.codeUnits,
  ]);
  final x = _toInt(_expand([...hash.codeUnits, ...modulus]));
  final g = BigInt.two;
  final k = _toInt(_expand([..._toBytes(g), ...modulus])) % n;

  final a = _secret(random ?? Random.secure(), top);
  final bigA = g.modPow(a, n);
  final u = _toInt(_expand([..._toBytes(bigA), ..._toBytes(b)]));
  final base = (b - k * g.modPow(x, n)) % n;
  final session = base.modPow((u * x + a) % top, n);

  final proof = _expand([
    ..._toBytes(bigA),
    ..._toBytes(b),
    ..._toBytes(session),
  ]);
  return SrpProofs(
    clientEphemeral: base64.encode(_toBytes(bigA)),
    clientProof: base64.encode(proof),
    serverProof: base64.encode(
      _expand([..._toBytes(bigA), ...proof, ..._toBytes(session)]),
    ),
  );
}

/// The passphrase of a Proton private key, from the account password and the
/// key's base64 [salt].
String keyPassphrase(String password, String salt) =>
    _bcrypt(password, base64.decode(salt)).substring(29);

String _bcrypt(String password, List<int> salt) {
  // bcrypt writes base64 in its own alphabet and reads 22 characters of it.
  const standard =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const own =
      './ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final encoded = base64
      .encode(salt)
      .substring(0, 22)
      .split('')
      .map((char) => own[standard.indexOf(char)])
      .join();
  final hash = BCrypt.hashpw(
    _first72(password),
    '\$2y\$10\$$encoded',
  ).substring(29);
  // The package rewrites the spare bits of the last salt character; Proton
  // hashes the text as given, so put the original salt back.
  return '\$2y\$10\$$encoded$hash';
}

// bcrypt reads 72 bytes and ignores the rest; the package refuses instead.
String _first72(String password) {
  final bytes = utf8.encode(password);
  if (bytes.length <= 72) return password;
  try {
    return utf8.decode(bytes.sublist(0, 72));
  } on FormatException {
    throw const SrpException(
      'This password is too long for this app: byte 72 is inside a letter.',
    );
  }
}

Uint8List _expand(List<int> data) => Uint8List.fromList([
  for (var i = 0; i < 4; i++) ...sha512.convert([...data, i]).bytes,
]);

BigInt _secret(Random random, BigInt top) {
  final bytes = Uint8List.fromList(
    List.generate(_bytes, (_) => random.nextInt(256)),
  );
  // The offset keeps the secret clear of the tiny exponents SRP forbids.
  return _toInt(bytes) % (top - BigInt.from(_bits * 2)) +
      BigInt.from(_bits * 2);
}

BigInt _toInt(Uint8List littleEndian) => BigInt.parse(
  littleEndian.reversed.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
  radix: 16,
);

Uint8List _toBytes(BigInt value) {
  final hex = value.toRadixString(16).padLeft(_bytes * 2, '0');
  return Uint8List.fromList([
    for (var i = _bytes - 1; i >= 0; i--)
      int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16),
  ]);
}
