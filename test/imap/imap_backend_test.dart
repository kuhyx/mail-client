@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' as em;
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/imap/imap_backend.dart';

import '../support/scripted.dart';
import '../support/sim.dart';

void main() {
  late Sim sim;
  setUpAll(() async => sim = await Sim.start());
  tearDownAll(() => sim.stop());

  const draft = Draft(to: [Address('a@x.pl')], subject: 's', body: 'b');

  test('explains a refused password', () async {
    final backend = ImapBackend(sim.gmail('one', password: 'wrong'));
    await expectLater(backend.list(Folder.inbox), says('app password'));
    await expectLater(backend.send(draft), says('one@gmail.test: '));
  });

  test('explains ids that lead nowhere', () async {
    final backend = ImapBackend(sim.gmail('one'));
    await expectLater(backend.read('42'), says('"42" is not a message id'));
    await expectLater(backend.read('inbox:999'), says('message is gone'));
  });

  test('explains a server that is away or silent', () async {
    final server = await scripted({'LOGIN': 'silence'});
    await expectLater(
      ImapBackend(
        at(server.port),
        patience: const Duration(milliseconds: 200),
      ).list(Folder.inbox),
      says('does not answer'),
    );
    final gone = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final backend = ImapBackend(at(gone.port));
    await gone.close();
    await expectLater(backend.list(Folder.inbox), says('cannot be reached'));
    await expectLater(backend.send(draft), says('cannot be reached'));
  });

  Matcher offline(String text) => throwsA(
    isA<OfflineException>().having((e) => e.message, 'message', contains(text)),
  );

  test('tells a lost connection from a refusal', () async {
    for (final command in ['LOGIN', 'SELECT', 'FETCH']) {
      final server = await scripted({
        'SELECT': '1 EXISTS\nOK [READ-WRITE] done',
        command: 'hang up',
      });
      await expectLater(
        ImapBackend(at(server.port)).list(Folder.inbox),
        offline('me@gmail.test: the connection was lost.'),
        reason: command,
      );
    }
  });

  test('a mail can be sent again only when it surely stayed here', () async {
    final before = await post({'AUTH': null});
    await expectLater(
      ImapBackend(at(before.port)).send(draft),
      offline('the connection was lost.'),
    );
    final inside = await post({'MAIL': null});
    await expectLater(
      ImapBackend(at(inside.port)).send(draft),
      throwsA(
        isA<MailException>()
            .having((e) => e, 'type', isNot(isA<OfflineException>()))
            .having((e) => e.message, 'message', endsWith(lookIntoSent)),
      ),
    );
    final refused = await post({'MAIL': '550 not you'});
    await expectLater(
      ImapBackend(at(refused.port)).send(draft),
      says('me@gmail.test: not you'),
    );
  });

  test('a mail that was given up does not go out later', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final heard = <String>[];
    final over = Completer<void>();
    server.listen((socket) {
      socket.write('220 ready\r\n');
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) async {
              heard.add(line.split(' ').first);
              if (line.startsWith('EHLO')) {
                socket.write('250-localhost\r\n250 AUTH PLAIN\r\n');
              } else {
                await Future<void>.delayed(const Duration(milliseconds: 500));
                socket.write('235 fine\r\n');
              }
            },
            onError: (_) {},
            onDone: over.complete,
          );
    });
    await expectLater(
      ImapBackend(
        at(server.port),
        patience: const Duration(milliseconds: 250),
      ).send(draft),
      offline('does not answer'),
    );
    await over.future;
    expect(heard, ['EHLO', 'AUTH']);
  });

  test('passes on refusals of the server', () async {
    final server = await scripted({
      'SELECT': '1 EXISTS\nOK [READ-WRITE] done',
      'FETCH': 'NO too much today',
      'LIST':
          r'LIST (\HasNoChildren) "/" INBOX'
          '\nOK done',
    });
    final backend = ImapBackend(at(server.port));
    await expectLater(backend.list(Folder.inbox), says('me@gmail.test: '));
    await expectLater(backend.list(Folder.sent), says('no folder for sent'));
    await expectLater(
      backend.move(['inbox:1'], Place.trash),
      says('no folder for deleted mail'),
    );
  });

  test('names attachments and copes with bare messages', () async {
    final account = sim.gmail('one');
    final (host, port) = (
      '127.0.0.1',
      int.parse(account.secrets['smtp']!.split(':').last),
    );
    final client = em.SmtpClient('localhost');
    await client.connectToServer(host, port, isSecure: false);
    await client.ehlo();
    await client.authenticate(account.email, account.secrets['password']!);
    final builder = em.MessageBuilder.prepareMultipartMixedMessage()
      ..to = [const em.MailAddress('', 'two@gmail.test')]
      ..addMultipartAlternative(plainText: 'plain', htmlText: '<b>bold</b>')
      ..addBinary(
        Uint8List(3),
        em.MediaSubtype.applicationPdf.mediaType,
        filename: 'bill.pdf',
      )
      ..addBinary(Uint8List(3), em.MediaSubtype.applicationPdf.mediaType);
    await client.sendMessage(
      builder.buildMimeMessage(),
      from: em.MailAddress('', account.email),
      recipients: [const em.MailAddress('', 'two@gmail.test')],
    );
    await client.disconnect();

    final two = ImapBackend(sim.gmail('two'));
    final line = (await two.list(Folder.inbox)).single;
    expect(line.from.label, 'Unknown sender');
    expect(line.subject, isEmpty);
    final message = await two.read(line.id);
    expect(message.text.trim(), 'plain');
    expect(message.html.trim(), '<b>bold</b>');
    expect(message.attachments.map((f) => f.name), [
      'bill.pdf',
      'unnamed file',
    ]);
    expect((await two.attachment(line.id, 1)).name, 'unnamed file');
    await expectLater(two.attachment(line.id, 2), says('no such attachment'));
    // Also without reading the message first.
    final fresh = await ImapBackend(sim.gmail('two')).attachment(line.id, 0);
    expect(fresh.name, 'bill.pdf');
  });

  test('sends files that arrive unchanged', () async {
    final photo = Uint8List.fromList([
      for (var i = 0; i < 300000; i++) i * 7 % 256,
    ]);
    final files = [
      AttachedFile('zażółć photo.png', photo),
      AttachedFile('dots.txt', utf8.encode('.\r\n..\r\nżółw\n.\n')),
      AttachedFile('empty', Uint8List(0)),
      AttachedFile('mail.eml', utf8.encode('Subject: Old\r\n\r\nHello\r\n')),
    ];
    await ImapBackend(sim.gmail('one')).send(
      Draft(
        to: const [Address('two@gmail.test')],
        subject: 'Files',
        body: 'Look, żółw!',
        attachments: files,
      ),
    );
    final two = ImapBackend(sim.gmail('two'));
    final line = (await two.list(Folder.inbox)).first;
    final message = await two.read(line.id);
    expect(message.text.trim(), 'Look, żółw!');
    expect(message.attachments.map((f) => f.name), files.map((f) => f.name));
    // Read once, the files come without the server.
    await two.move([line.id], Place.trash);
    for (final (index, file) in files.indexed) {
      final got = await two.attachment(line.id, index);
      expect(got.name, file.name);
      expect(got.bytes, file.bytes, reason: file.name);
    }
  });

  test('makes many calls over one connection, away from the screen', () async {
    final one = ImapBackend(sim.gmail('one'));
    final file = AttachedFile('a.bin', Uint8List.fromList([1, 2, 3]));
    await one.send(
      Draft(
        to: const [Address('two@gmail.test')],
        subject: 'In one go',
        body: 'x',
        attachments: [file],
      ),
    );
    final [host, port] = sim.gmail('two').secrets['imap']!.split(':');
    var connections = 0;
    final open = <Socket>[];
    final between = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(between.close);
    between.listen((socket) async {
      connections++;
      open.add(socket);
      final server = await Socket.connect(host, int.parse(port));
      server.listen(socket.add, onDone: socket.destroy, onError: (_) {});
      socket.listen(server.add, onDone: server.destroy, onError: (_) {});
    });
    final account = sim.gmail('two');
    account.secrets['imap'] = '127.0.0.1:${between.port}';
    final mail = ImapBackend(account);

    await mail.inOneGo((mail) async {
      await mail.inOneGo((mail) => mail.list(Folder.sent));
      final line = (await mail.list(Folder.inbox)).first;
      expect((await mail.read(line.id)).summary.subject, 'In one go');
      expect((await mail.attachment(line.id, 0)).bytes, file.bytes);
      await mail.markRead(line.id);
      expect((await mail.list(Folder.inbox)).first.unread, isFalse);
      final there = await mail.move([line.id], Place.archive);
      await mail.move(there, Place.trash);
      await mail.send(
        const Draft(to: [Address('one@gmail.test')], subject: 'y', body: 'y'),
      );
      expect(connections, 1);
      await expectLater(mail.read('nonsense'), throwsA(isA<MailException>()));
      // Cut off, and there again.
      final other = (await mail.list(Folder.inbox)).first;
      final before = connections;
      open.last.destroy();
      await pumpEventQueue();
      expect((await mail.read(other.id)).summary.id, other.id);
      expect(connections, before + 1);
    });
    await expectLater(
      mail.inOneGo<void>((_) => throw const MailException('Mine.')),
      throwsA(isA<MailException>()),
    );
  });
}
