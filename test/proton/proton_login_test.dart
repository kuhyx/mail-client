@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/proton/proton_api.dart';
import 'package:mail_client/proton/proton_login.dart';

import '../support/fakes.dart';
import '../support/meddler.dart';
import '../support/sim.dart';

const _auth = 'POST /auth/v4';

void main() {
  late Sim sim;
  late Meddler proton;
  final asked = <ProtonQuestion>[];
  setUpAll(() async => sim = await Sim.start());
  tearDownAll(() => sim.stop());
  setUp(() {
    proton = Meddler();
    asked.clear();
  });

  Future<Account> logIn({
    String? password,
    String email = 'alice',
    List<String> answers = const [],
  }) => protonLogin(
    email: email,
    password: password ?? sim.password,
    ask: (question) async {
      asked.add(question);
      return answers.elementAtOrNull(asked.length - 1);
    },
    api: ProtonApi(host: sim.proton, client: proton),
    offload: inPlace,
  );

  Matcher says(String text) => throwsA(
    isA<MailException>().having((e) => e.message, 'message', contains(text)),
  );

  test('stores the session and the key phrase, not the password', () async {
    final account = await logIn();
    expect(account.email, 'alice@proton.test');
    expect(account.secrets.keys, {
      'uid',
      'access',
      'refresh',
      'passphrase',
      'host',
    });
    expect(account.secrets.values, isNot(contains(sim.password)));
  });

  test('names the account after the address typed in', () async {
    // The simulator only signs in bare user names, so one poses as address.
    proton.change['GET /core/v4/addresses'] = (json) =>
        (json['Addresses'] as List).add({'Email': 'ALICE'});
    expect((await logIn()).email, 'alice');
  });

  test('works in another isolate, as the app does it', () async {
    final account = await protonLogin(
      email: 'alice',
      password: sim.password,
      ask: (_) async => null,
      api: ProtonApi(host: sim.proton),
    );
    expect(account.kind, AccountKind.proton);
  });

  test('talks to Proton itself unless told otherwise', () async {
    final hosts = <String>[];
    await http.runWithClient(
      () => expectLater(
        protonLogin(email: 'a', password: 'b', ask: (_) async => null),
        says('Proton: no'),
      ),
      () => MockClient((request) async {
        hosts.add(request.url.host);
        return jsonAnswer({'Code': 2000, 'Error': 'no'}, 422);
      }),
    );
    expect(hosts, ['mail.proton.me']);
  });

  test('refuses a wrong password', () async {
    await expectLater(logIn(password: 'wrong'), says('Proton: '));
  });

  test('refuses a server that cannot prove itself', () async {
    proton.change[_auth] = (json) => json['ServerProof'] = 'AAAA';
    await expectLater(logIn(), says('could not prove'));
  });

  test('shows a new puzzle when the last one was not solved', () async {
    final tokens = ['tok1', 'tok2'];
    final sent = <String?>[];
    proton.replace[_auth] = () {
      final token = proton.headers['x-pm-human-verification-token'];
      sent.add(token);
      if (tokens.length == 1 && token == null) proton.replace.remove(_auth);
      return token == null
          ? jsonAnswer({
              'Code': 9001,
              'Details': {
                'HumanVerificationToken': tokens.removeAt(0),
                'HumanVerificationMethods': ['captcha'],
              },
            }, 422)
          : jsonAnswer({
              'Code': 12087,
              'Error': 'CAPTCHA validation failed',
            }, 422);
    };
    await logIn(answers: ['', '']);
    expect(
      [for (final question in asked) (question as PuzzleQuestion).page.query],
      ['methods=captcha&token=tok1', 'methods=captcha&token=tok2'],
    );
    expect(sent, [null, 'tok1', null]);

    // Without a puzzle behind it there is nothing to ask again.
    proton.replace[_auth] = () =>
        jsonAnswer({'Code': 12087, 'Error': 'CAPTCHA validation failed'}, 422);
    await expectLater(logIn(), says('CAPTCHA validation failed'));
  });

  test('passes the human check and tries again', () async {
    http.Response puzzle() {
      proton.replace.clear();
      return jsonAnswer({
        'Code': 9001,
        'Error': 'Human verification required',
        'Details': {
          'HumanVerificationToken': 'tok',
          'HumanVerificationMethods': ['captcha', 'email'],
        },
      }, 422);
    }

    final sent = <Map<String, String>>[];
    proton.replace[_auth] = puzzle;
    proton.change[_auth] = (_) => sent.add(proton.headers);
    await logIn(answers: ['']);
    expect(
      (asked.single as PuzzleQuestion).page,
      Uri.parse('https://verify.proton.me/?methods=captcha%2Cemail&token=tok'),
    );
    expect(sent.single, containsPair('x-pm-human-verification-token', 'tok'));
    expect(
      sent.single,
      containsPair('x-pm-human-verification-token-type', 'captcha,email'),
    );

    asked.clear();
    proton.replace[_auth] = puzzle;
    await expectLater(logIn(), says('cancelled'));
  });

  test(
    'asks again while Proton does, and shows a token only where it counts',
    () async {
      const info = 'POST /auth/v4/info';
      const users = 'GET /core/v4/users';
      final wanted = {
        _auth: ['tok1', 'tok2'],
        users: ['tok3'],
      };
      void puzzleNext(String call) => proton.replace[call] = () {
        final token = wanted[call]!.removeAt(0);
        if (wanted[call]!.isEmpty) proton.replace.remove(call);
        return jsonAnswer({
          'Code': 9001,
          'Details': {
            'HumanVerificationToken': token,
            'HumanVerificationMethods': ['captcha'],
          },
        }, 422);
      };
      wanted.keys.forEach(puzzleNext);
      final shown = <String, List<String?>>{};
      for (final call in [info, _auth, users]) {
        proton.change[call] = (_) => (shown[call] ??= []).add(
          proton.headers['x-pm-human-verification-token'],
        );
      }
      await logIn(answers: ['', '', '']);
      expect(
        [for (final question in asked) (question as PuzzleQuestion).page.query],
        [for (final n in '123'.split('')) 'methods=captcha&token=tok$n'],
      );
      // A token may work only once, so the harmless first call never gets it.
      expect(shown, {
        info: [null, null, null],
        _auth: ['tok2'],
        users: ['tok3'],
      });
    },
  );

  test('asks for a code and a mailbox password where needed', () async {
    const confirm = 'POST /auth/v4/2fa';
    proton.replace[confirm] = () => jsonAnswer({'Code': 1000});
    proton.change[_auth] = (json) => json
      ..['2FA'] = {'Enabled': 3}
      ..['PasswordMode'] = 2;
    final account = await logIn(answers: [' 123456 ', sim.password]);
    expect(asked, [isA<CodeQuestion>(), isA<MailboxPasswordQuestion>()]);
    expect(proton.bodies[confirm], [
      {'TwoFactorCode': '123456'},
    ]);
    expect(account.email, 'alice@proton.test');

    asked.clear();
    await expectLater(logIn(answers: ['1', 'wrong']), says('do not open'));
    asked.clear();
    proton.change[_auth] = (json) => json['2FA'] = {'Enabled': 2};
    await expectLater(logIn(), says('security key'));
    expect(asked, isEmpty);
  });

  test('takes the password itself for keys without a salt', () async {
    proton.change['GET /core/v4/keys/salts'] = (json) {
      for (final salt in json['KeySalts'] as List) {
        (salt as Map)['KeySalt'] = null;
      }
    };
    await expectLater(logIn(), says('do not open'));
  });
}
