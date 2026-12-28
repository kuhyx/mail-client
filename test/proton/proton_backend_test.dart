@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:typed_data';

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
    expect(mixed.attachments.map((f) => f.name), ['bill.pdf', 'unnamed file']);
    expect(mixed.summary.from.label, 'Unknown sender');
    expect(mixed.messageId, '<x@y>');
    // Also without reading the message first.
    expect((await open(account).attachment(id, 0)).name, 'bill.pdf');

    onRead(id, (json) {
      json
        ..['MIMEType'] = 'text/html'
        ..['ExternalID'] = null
        ..['Attachments'] = [
          {
            'Name': 'photo.jpg',
            'MIMEType': 'image/jpeg',
            'Size': 7,
            'Headers': {'content-id': '<one@x>'},
          },
          {
            'Name': "UTF-8''notes ąę.txt",
            'Headers': {
              'content-id': ['<two@x>', '<three@x>'],
            },
          },
        ];
    });
    final html = await alice.read(id);
    expect(html.html, contains('<b>bold words</b>'));
    expect(html.text, isEmpty);
    expect(html.attachments.map((f) => (f.name, f.type, f.size, f.contentId)), [
      ('photo.jpg', 'image/jpeg', 7, 'one@x'),
      ('notes ąę.txt', '', 0, 'two@x'),
    ]);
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

  test('sends files that open at both ends', () async {
    final photo = Uint8List.fromList([
      for (var i = 0; i < 100000; i++) i * 7 % 256,
    ]);
    final files = [
      AttachedFile('zażółć photo.png', photo),
      AttachedFile('note.txt', utf8.encode('żółw\n')),
    ];
    await alice.send(
      Draft(
        to: const [Address('bob@proton.test'), Address('out@gmail.test')],
        subject: 'Files',
        body: 'Look',
        attachments: files,
      ),
    );
    final bob = open(
      await protonLogin(
        email: 'bob',
        password: sim.password,
        ask: (_) async => null,
        api: ProtonApi(host: sim.proton),
        offload: inPlace,
      ),
    );
    for (final (backend, folder) in [
      (bob, Folder.inbox),
      (alice, Folder.sent),
    ]) {
      final line = (await backend.list(folder)).first;
      final message = await backend.read(line.id);
      expect(message.text, 'Look');
      // The simulator puts them in an order of its own.
      final names = [for (final file in message.attachments) file.name];
      expect(names, unorderedEquals(files.map((f) => f.name)));
      proton.log.clear();
      for (final file in files) {
        final got = await backend.attachment(line.id, names.indexOf(file.name));
        expect(got.name, file.name);
        expect(got.bytes, file.bytes, reason: file.name);
      }
      // The message itself is not fetched again for each file.
      expect(proton.log, hasLength(files.length));
    }

    final forms = proton.bodies['POST /mail/v4/attachments']!
        .cast<Map<String, String>>();
    expect(forms.map((f) => f['MIMEType']), ['image/png', 'text/plain']);
    // Outside Proton the files' keys go along with the package.
    final sent =
        proton.bodies.entries
                .firstWhere((e) => e.key.startsWith('POST /mail/v4/messages/'))
                .value
                .single!
            as Map<String, dynamic>;
    final package = (sent['Packages'] as List).single as Map<String, dynamic>;
    expect(package['Type'], 1 | 4);
    final keys = package['AttachmentKeys'] as Map<String, dynamic>;
    expect(keys, hasLength(2));
    for (final {'Key': String key, 'Algorithm': String name}
        in keys.values.cast<Map<String, dynamic>>()) {
      expect(name, 'aes${base64.decode(key).length * 8}');
    }
  });

  test('fetches files from inside a MIME tree', () async {
    final id = (await keep(_mime)).id;
    onRead(id, (json) => json['MIMEType'] = 'multipart/mixed');
    final file = await alice.inOneGo((mail) => mail.attachment(id, 0));
    expect(file.name, 'bill.pdf');
    expect(file.bytes, [0, 0, 0]);
    await expectLater(alice.attachment(id, 2), says('no such attachment'));
    proton.change.clear();
    await expectLater(alice.attachment(id, 0), says('no such attachment'));
  });

  test('says why a file cannot be fetched', () async {
    final id = (await keep('Hi')).id;
    onRead(id, (json) {
      json['Attachments'] = [
        {'ID': 'a', 'Name': 'a.txt', 'KeyPackets': 'AAAA'},
      ];
    });
    await expectLater(alice.attachment(id, 0), says('error 422'));
    proton.replace['GET /mail/v4/attachments/a'] = () =>
        http.Response('junk', 200);
    await expectLater(alice.attachment(id, 0), says('cannot be decrypted'));
  });

  test('moves messages out and back', () async {
    final id = (await keep('Drop')).id;
    Future<Iterable<String>> ids(Folder folder) async =>
        (await alice.list(folder)).map((line) => line.id);
    for (final place in [Place.trash, Place.archive]) {
      expect(await alice.move([id], place), [id]);
      expect(await ids(Folder.sent), isNot(contains(id)));
      await alice.move([id], Place.sent);
      expect(await ids(Folder.sent), contains(id));
    }
    // More than Proton takes at once.
    proton.bodies.clear();
    await alice.move([for (var i = 0; i < 101; i++) '$i'], Place.inbox);
    expect(proton.bodies['PUT /mail/v4/messages/label'], hasLength(2));
  });

  test('gives stars and lists the other folders', () async {
    final line = await keep('Star me');
    expect(line.starred, isFalse);
    Future<Iterable<String>> ids(Folder folder) async =>
        (await alice.list(folder)).map((line) => line.id);
    await alice.star([line.id], on: true);
    final starred = (await alice.list(Folder.starred)).single;
    expect(starred.id, line.id);
    expect(starred.same, line.same);
    expect(starred.starred, isTrue);
    expect((await alice.read(line.id)).summary.starred, isTrue);
    await alice.star([line.id], on: false);
    expect(await ids(Folder.starred), isEmpty);
    expect((await alice.list(Folder.sent)).first.starred, isFalse);
    for (final folder in [Folder.archive, Folder.spam, Folder.trash]) {
      await alice.move([line.id], Place.values.byName(folder.name));
      expect(await ids(folder), contains(line.id));
    }
    await alice.move([line.id], Place.sent);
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

  test('a mail can be sent again only when it surely stayed here', () async {
    const draft = Draft(
      to: [Address('out@gmail.test')],
      subject: 'x',
      body: 'y',
    );
    http.Response broken() => throw http.ClientException('x');
    proton.change['POST /mail/v4/messages'] = (json) {
      final id = (json['Message'] as Map)['ID'];
      proton.replace['POST /mail/v4/messages/$id'] = broken;
    };
    await expectLater(
      alice.send(draft),
      throwsA(
        isA<MailException>()
            .having((e) => e, 'type', isNot(isA<OfflineException>()))
            .having((e) => e.message, 'message', endsWith(lookIntoSent)),
      ),
    );
    proton.replace['POST /mail/v4/messages'] = broken;
    await expectLater(alice.send(draft), throwsA(isA<OfflineException>()));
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
