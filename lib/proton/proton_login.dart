import 'dart:isolate';

import 'package:mail_client/core/models.dart';
import 'package:mail_client/proton/proton_api.dart';
import 'package:mail_client/proton/proton_crypto.dart';
import 'package:mail_client/proton/srp.dart';

/// Runs heavy work away from the screen; tests run it in place.
///
/// Work goes to another isolate together with every variable in its scope, so
/// closures for it are made in functions that hold nothing but plain data.
typedef Offload = Future<T> Function<T>(T Function() work);

/// The default [Offload].
Future<T> inIsolate<T>(T Function() work) => Isolate.run(work);

/// What the login may need from the user on the way.
sealed class ProtonQuestion {
  const new();
}

/// The six digit code of the second factor.
class CodeQuestion extends ProtonQuestion {
  /// There is nothing to configure.
  const new();
}

/// The separate mailbox password some old accounts have.
class MailboxPasswordQuestion extends ProtonQuestion {
  /// There is nothing to configure.
  const new();
}

/// A puzzle to solve in the browser; any answer means it was solved.
class PuzzleQuestion extends ProtonQuestion {
  /// The puzzle is at [page].
  const new(this.page);

  /// The page to open.
  final Uri page;
}

/// Asks the user; null cancels the login.
typedef Ask = Future<String?> Function(ProtonQuestion question);

/// Signs in to Proton and returns the account to store.
///
/// The password is not part of it: only the session and the passphrase of the
/// mail keys are kept.
Future<Account> protonLogin({
  required String email,
  required String password,
  required Ask ask,
  ProtonApi? api,
  Offload offload = inIsolate,
}) async {
  final proton = api ?? ProtonApi();

  Future<String> answer(ProtonQuestion question) async {
    final text = await ask(question);
    if (text == null) throw const MailException('Sign-in cancelled.');
    return text;
  }

  // As in Proton's Bridge: the last solved puzzle goes along with the sign-in
  // and the first look at the user, and either one can ask for another.
  var solved = const <String, String>{};
  Future<Map<String, dynamic>> asHuman(
    Future<Map<String, dynamic>> Function() request,
  ) async {
    while (true) {
      try {
        return await request();
      } on HumanVerificationException catch (puzzle) {
        await answer(PuzzleQuestion(puzzle.page));
        solved = {
          'x-pm-human-verification-token': puzzle.token,
          'x-pm-human-verification-token-type': puzzle.methods,
        };
      } on PuzzleNotSolvedException {
        if (solved.isEmpty) rethrow;
        solved = const {}; // Asking without one brings up a new puzzle.
      }
    }
  }

  final auth = await asHuman(
    () => _authenticate(proton, email, password, offload, solved),
  );
  final session = ProtonSession.fromJson(auth);
  proton.session = session;

  final factors = (auth['2FA'] as Map<String, dynamic>?)?['Enabled'] as int?;
  if (factors != null && factors != 0) {
    if (factors & 1 == 0) {
      throw const MailException(
        'This account only takes a security key. Turn on an authenticator '
        'app at account.proton.me to use it here.',
      );
    }
    final code = await answer(const CodeQuestion());
    await proton.call(
      'POST',
      '/auth/v4/2fa',
      body: {'TwoFactorCode': code.trim()},
    );
  }
  final keyPassword = auth['PasswordMode'] == 2
      ? await answer(const MailboxPasswordQuestion())
      : password;

  final seen = await asHuman(
    () => proton.call('GET', '/core/v4/users', headers: solved),
  );
  final user = seen['User'] as Map;
  final salts =
      (await proton.call('GET', '/core/v4/keys/salts'))['KeySalts'] as List;
  final keys = (user['Keys'] as List).cast<Map<String, dynamic>>();
  final salt =
      salts.cast<Map<String, dynamic>>().firstWhere(
            (salt) => salt['ID'] == keys.first['ID'],
          )['KeySalt']
          as String?;
  final armored = keys.first['PrivateKey'] as String;
  final passphrase = await offload(
    _checkedPassphrase(keyPassword, salt, armored),
  );

  // Proton also takes a bare user name, and an account can have many
  // addresses: the one typed in wins, else the main one.
  final addresses = [
    for (final address
        in (await proton.call('GET', '/core/v4/addresses'))['Addresses']
            as List)
      ((address as Map)['Email'] as String).toLowerCase(),
  ];
  final typed = email.toLowerCase();

  return Account(
    kind: AccountKind.proton,
    email: addresses.contains(typed) ? typed : addresses.first,
    secrets: {
      ...sessionSecrets(session),
      'passphrase': passphrase,
      if (proton.host != protonHost) 'host': proton.host,
    },
  );
}

/// The stored form of [session].
Map<String, String> sessionSecrets(ProtonSession session) => {
  'uid': session.uid,
  'access': session.access,
  'refresh': session.refresh,
};

// A solved puzzle may count only once, so [solved] skips the first call, which
// never asks for one.
Future<Map<String, dynamic>> _authenticate(
  ProtonApi api,
  String email,
  String password,
  Offload offload,
  Map<String, String> solved,
) async {
  final info = await api.call(
    'POST',
    '/auth/v4/info',
    body: {'Username': email},
  );
  final proofs = await offload(_proofs(info, password));
  final auth = await api.call(
    'POST',
    '/auth/v4',
    body: {
      'Username': email,
      'ClientEphemeral': proofs.clientEphemeral,
      'ClientProof': proofs.clientProof,
      'SRPSession': info['SRPSession'],
    },
    headers: solved,
  );
  if (auth['ServerProof'] != proofs.serverProof) {
    throw const MailException(
      'The server could not prove that it is Proton. Nothing was sent.',
    );
  }
  return auth;
}

SrpProofs Function() _proofs(Map<String, dynamic> info, String password) =>
    () => srpProofs(
      version: info['Version'] as int,
      password: password,
      salt: info['Salt'] as String,
      modulus: readModulus(info['Modulus'] as String),
      serverEphemeral: info['ServerEphemeral'] as String,
    );

String Function() _checkedPassphrase(
  String password,
  String? salt,
  String armored,
) => () {
  final phrase = salt == null ? password : keyPassphrase(password, salt);
  // Fails here, not at the first message, when the password is wrong.
  unlockKeys(
    userKeys: const [],
    addressKeys: [(armored: armored, token: null)],
    passphrase: phrase,
  );
  return phrase;
};
