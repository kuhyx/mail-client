@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/proton/proton_api.dart';
import 'package:mail_client/proton/proton_backend.dart';
import 'package:mail_client/proton/proton_login.dart';

import '../support/fakes.dart';
import '../support/meddler.dart';
import '../support/sim.dart';

const _mime = '''
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="cut"

--cut
Content-Type: multipart/alternative; boundary="or"

--or
Content-Type: text/plain; charset=utf-8

plain words
--or
Content-Type: text/html; charset=utf-8

<b>bold words</b>
--or--
--cut
Content-Type: application/pdf; name="bill.pdf"
Content-Disposition: attachment; filename="bill.pdf"
Content-Transfer-Encoding: base64

AAAA
--cut
Content-Type: application/pdf
Content-Disposition: attachment
Content-Transfer-Encoding: base64

AAAA
--cut--
''';

void main() {
  late Sim sim;
  late Account account;
  late Meddler proton;
  late ProtonBackend alice;
  setUpAll(() async {
    sim = await Sim.start();
    account = await protonLogin(
      email: 'alice',
      password: sim.password,
      ask: (_) async => null,
      api: ProtonApi(host: sim.proton),
      offload: inPlace,
    );
  });
  tearDownAll(() => sim.stop());

  ProtonBackend open(Account account) => ProtonBackend(
    account,
    Accounts(MemoryStore()),
    api: ProtonApi(
      host: sim.proton,
      session: sessionOf(account),
      client: proton,
    ),
    offload: inPlace,
  );

  setUp(() {
    proton = Meddler();
    alice = open(account);
  });

  // Sends [body] to nobody the simulator knows; returns the kept copy.
  Future<MailSummary> keep(String body, {MailMessage? answers}) async {
    await alice.send(
      Draft(
        to: const [Address('out@gmail.test')],
        subject: 'Kept',
        body: body,
        replyTo: answers,
      ),
    );
    return (await alice.list(Folder.sent)).first;
  }

  // Changes the message with [id] on its way in.
  void onRead(String id, void Function(Map<String, dynamic> message) edit) {
    proton.change['GET /mail/v4/messages/$id'] = (json) =>
        edit(json['Message'] as Map<String, dynamic>);
  }

  Matcher says(String text) => throwsA(
    isA<MailException>().having((e) => e.message, 'message', contains(text)),
  );

  test('reads HTML, MIME trees and names of attachments', () async {
    final id = (await keep(_mime)).id;
    onRead(id, (json) {
      json
        ..['MIMEType'] = 'multipart/mixed'
        ..['Sender'] = null
        ..['ExternalID'] = 'x@y';
    });
    final mixed = await alice.read(id);
    expect(mixed.text.trim(), 'plain words');
    expect(mixed.html.trim(), '<b>bold words</b>');
    expect(mixed.attachments, ['bill.pdf', 'unnamed file']);
    expect(mixed.summary.from.label, 'Unknown sender');
    expect(mixed.messageId, '<x@y>');

    onRead(id, (json) {
      json
        ..['MIMEType'] = 'text/html'
        ..['ExternalID'] = null
        ..['Attachments'] = [
          {'Name': 'photo.jpg'},
        ];
    });
    final html = await alice.read(id);
    expect(html.html, contains('<b>bold words</b>'));
    expect(html.text, isEmpty);
    expect(html.attachments, ['photo.jpg']);
    expect(html.messageId, isEmpty);
  });

  test('says why a message cannot be shown, then recovers', () async {
    final id = (await keep('Hi')).id;
    onRead(id, (json) => json['Body'] = 'junk');
    await expectLater(alice.read(id), says('cannot be decrypted'));
    onRead(id, (json) => json['AddressID'] = 'gone');
    await expectLater(alice.read(id), says('address that is gone'));
    proton.change.clear();

    final fresh = open(account);
    proton.replace['GET /core/v4/users'] = () => http.Response('', 500);
    await expectLater(fresh.read(id), says('error 500'));
    proton.replace.clear();
    expect((await fresh.read(id)).text, 'Hi');
  });

  test('ties an answer to the message it answers', () async {
    final first = await alice.read((await keep('One')).id);
    await keep('Two', answers: first);
    final created = proton.bodies['POST /mail/v4/messages']!
        .cast<Map<String, dynamic>>()
        .where((body) => body.containsKey('Message'))
        .toList();
    expect(created.first.containsKey('ParentID'), isFalse);
    expect(created.last['ParentID'], first.summary.id);
  });

  test('sends from the main address when its own is gone', () async {
    final renamed = Account(
      kind: account.kind,
      email: 'old@proton.test',
      secrets: account.secrets,
    );
    await open(renamed).send(
      const Draft(to: [Address('out@gmail.test')], subject: 'x', body: 'y'),
    );
    final created =
        proton.bodies['POST /mail/v4/messages']!.first! as Map<String, dynamic>;
    expect(
      ((created['Message'] as Map)['Sender'] as Map)['Address'],
      'alice@proton.test',
    );
  });

  test('stores renewed tokens with the account', () async {
    final accounts = Accounts(MemoryStore());
    await accounts.save(
      account.withSecrets({...account.secrets, 'access': 'stale'}),
    );
    final backend = ProtonBackend(
      await accounts.find(account.email),
      accounts,
      offload: inPlace,
    );
    await backend.list(Folder.inbox);
    final secrets = (await accounts.find(account.email)).secrets;
    expect(secrets['access'], isNot('stale'));
    expect(secrets['refresh'], isNot(account.secrets['refresh']));
    expect(secrets['passphrase'], account.secrets['passphrase']);
  });
}
