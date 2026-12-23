@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/imap/imap_backend.dart';
import 'package:mail_client/proton/proton_api.dart';
import 'package:mail_client/proton/proton_backend.dart';
import 'package:mail_client/proton/proton_login.dart';

import 'support/sim.dart';

Future<T> inPlace<T>(T Function() work) async => work();

void main() {
  late Sim sim;
  setUpAll(() async => sim = await Sim.start());
  tearDownAll(() => sim.stop());

  test('Gmail: send, list, read, mark read, answer', () async {
    final one = ImapBackend(sim.gmail('one'));
    final two = ImapBackend(sim.gmail('two'));
    await one.send(
      const Draft(
        to: [Address('two@gmail.test', 'Zażółć')],
        cc: [Address('one@gmail.test')],
        subject: 'Zażółć gęślą jaźń',
        body: 'Pierwsza linia\nDruga: żółw',
      ),
    );
    final line = (await two.list(Folder.inbox)).single;
    expect(line.subject, 'Zażółć gęślą jaźń');
    expect(line.from.email, 'one@gmail.test');
    expect(line.to.single.name, 'Zażółć');
    expect(line.unread, isTrue);

    final message = await two.read(line.id);
    expect(message.text.trim().split(RegExp('\r?\n')), [
      'Pierwsza linia',
      'Druga: żółw',
    ]);
    expect(message.cc.single.email, 'one@gmail.test');
    expect(message.messageId, startsWith('<'));
    expect((await two.list(Folder.inbox)).single.unread, isTrue);

    await two.markRead(line.id);
    expect((await two.list(Folder.inbox)).single.unread, isFalse);
    expect(await two.list(Folder.inbox, page: 1), isEmpty);
    expect(await two.list(Folder.sent), isEmpty);

    await two.send(
      Draft(
        to: const [Address('one@gmail.test')],
        subject: 'Re: hi',
        body: 'ok',
        replyTo: message,
      ),
    );
    final answer = (await one.list(Folder.inbox)).first;
    expect(answer.subject, 'Re: hi');
    expect((await one.read(answer.id)).references, message.messageId);
  });

  test('Proton: log in, send, list, read, mark read', () async {
    final accounts = Accounts(MemoryStore());
    Future<ProtonBackend> open(String name) async {
      final account = await protonLogin(
        email: name,
        password: sim.password,
        ask: (_) async => null,
        api: ProtonApi(host: sim.proton),
        offload: inPlace,
      );
      await accounts.save(account);
      return ProtonBackend(account, accounts, offload: inPlace);
    }

    final alice = await open('alice');
    final bob = await open('bob');
    await alice.send(
      const Draft(
        to: [Address('bob@proton.test', 'Bob'), Address('x@gmail.test')],
        subject: 'Cześć',
        body: 'Treść: żółw',
      ),
    );
    final line = (await bob.list(Folder.inbox)).single;
    expect(line.subject, 'Cześć');
    expect(line.from.email, 'alice@proton.test');
    expect(line.unread, isTrue);
    expect((await bob.read(line.id)).text, 'Treść: żółw');
    await bob.markRead(line.id);
    expect((await bob.list(Folder.inbox)).single.unread, isFalse);
    final sent = (await alice.list(Folder.sent)).single;
    expect((await alice.read(sent.id)).text, 'Treść: żółw');
  });
}
