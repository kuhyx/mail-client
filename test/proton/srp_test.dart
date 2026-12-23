import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/proton/proton_crypto.dart';
import 'package:mail_client/proton/srp.dart';

// From a Go program using golang.org/x/crypto/bcrypt, as go-srp does.
const _salt = 'MDEyMzQ1Njc4OWFiY2RlZg==';

// A signed login key as mail.proton.me hands it out to anybody.
const _modulus = '''
-----BEGIN PGP SIGNED MESSAGE-----
Hash: SHA256

gxL79nuRRiZKuwlUtJ/jEiuI2/G7Lf7+hKWDn2b69+2laAWadmSMYZ/VoUdBPbMuP4QsAUwFZ/edMzivJFJ+RvqwZrie4Q32rMTrjfhJk3eAFEZl+9bp+DOoIciFoeP0aheiQ0v5Hbxl+HYVpCGxQixgDOg2qqK2PolTnUK5tMuNtVI0Tmlb+Hqv8TGCD9pE5YSP329ccJjnmiPzZ0EahfJeYPV92r93WT/yMsJBtg0htABNy1U18lq3qLPI/cmUzsX6GEXktqYEBxLdap71/W/ebrMXL9D5pepXgomT4/zWpyfA96jSHXaAumrStrR03xbiE+g2YpyZAQt6YT5z/A==
-----BEGIN PGP SIGNATURE-----
Version: ProtonMail
Comment: https://protonmail.com

wl4EARYIABAFAlwB1j8JEDUFhcTpUY8mAABhOgD/YnLRZ8zZtjYqukbiKTjV
S1cK0q6QqujSawmYIM+UYmUBAKPd+e70N50KFAyR+F0POQPobmSikeCyTahB
6qvWrWUG
=0u3P
-----END PGP SIGNATURE-----
''';

void main() {
  test('derives key phrases as the Go implementation does', () {
    expect(
      keyPassphrase('correct horse', _salt),
      '3YWzG9nt08N08NKofFFY/Mxyb/oaUy2',
    );
    // Longer than the 72 bytes bcrypt looks at.
    expect(
      keyPassphrase('0123456789' * 9, _salt),
      '1ZOslOkZFm/yKOx7BG9AWd4nS2RJk1e',
    );
    expect(
      () => keyPassphrase('${'a' * 71}ż', _salt),
      throwsA(isA<SrpException>()),
    );
  });

  test('refuses values that would weaken the login', () {
    final modulus = Uint8List(256)..fillRange(0, 256, 255);
    void run({int version = 4, Uint8List? n, int ephemeral = 5}) => srpProofs(
      version: version,
      password: 'pw',
      salt: base64.encode(List.filled(10, 1)),
      modulus: n ?? modulus,
      serverEphemeral: base64.encode([ephemeral, ...List.filled(255, 0)]),
      random: Random(1),
    );

    run();
    Matcher says(String text) => throwsA(
      isA<SrpException>().having((e) => e.message, 'message', contains(text)),
    );
    expect(() => run(version: 2), says('old login version 2'));
    expect(() => run(ephemeral: 0), says('out of range'));
    expect(() => run(ephemeral: 1), says('out of range'));
    expect(() => run(n: Uint8List(256)..[0] = 7), says('out of range'));
  });

  test('takes a login key only with a good signature', () {
    expect(readModulus(_modulus), hasLength(256));
    final forged = _modulus.replaceFirst('gxL79', 'gxL78');
    expect(() => readModulus(forged), throwsA(isA<SrpException>()));
  });

  test('refuses to encrypt with damaged keys', () {
    expect(
      () => unlockKeys(
        userKeys: const ['junk'],
        addressKeys: const [(armored: 'junk', token: 'junk')],
        passphrase: 'x',
      ),
      throwsA(isA<MailException>()),
    );
  });
}
