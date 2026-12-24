import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/cli/cli.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/proton/proton_login.dart';

import '../support/fakes.dart';

class _Console implements CliConsole {
  new(this.answers, this.body);

  final List<String?> answers;
  final String body;
  final results = <String>[];
  final notes = <String>[];
  final questions = <String>[];
  final pages = <Uri>[];

  @override
  void result(String text) => results.add(text);
  @override
  void note(String text) => notes.add(text);
  @override
  Future<String?> ask(String question, {bool hidden = false}) async {
    questions.add('$question${hidden ? ' (hidden)' : ''}');
    return answers.removeAt(0);
  }

  @override
  Future<void> browse(Uri page) async => pages.add(page);

  @override
  Future<String> readAll() async => body;
}

void main() {
  late FakeWorld world;
  late _Console console;
  late int code;
  late List<List<Account>> phone;

  setUp(() async {
    world = await FakeWorld.of(['a@x.pl', 'b@x.pl']);
    phone = [];
  });

  Future<dynamic> run(
    String args, {
    List<String?> answers = const [],
    String body = '',
  }) async {
    console = _Console([...answers], body);
    code = await runCli(
      args.split(' '),
      world.services,
      console,
      giveToPhone: (accounts) async => phone.add(accounts),
    );
    return console.results.isEmpty ? null : jsonDecode(console.results.single);
  }

  test('lists accounts without their secrets', () async {
    expect(await run('accounts'), [
      {'email': 'a@x.pl', 'kind': 'gmail'},
      {'email': 'b@x.pl', 'kind': 'gmail'},
    ]);
    expect(code, 0);
  });

  test('adds a Gmail account after trying it', () async {
    final json = await run('add --kind gmail C@x.pl', answers: ['ab cd ef']);
    expect(json, {'added': 'c@x.pl'});
    expect(console.questions, ['Password for C@x.pl (hidden)']);
    expect((await world.accounts.find('c@x.pl')).secrets['password'], 'abcdef');

    world.backends['d@x.pl'] = FakeBackend()
      ..failure = const MailException('refused');
    expect(await run('add --kind gmail d@x.pl', answers: ['x']), isNull);
    expect(code, 1);
    expect(console.notes.single, '{"error":"refused"}');
    expect(await world.accounts.load(), hasLength(3));

    await run('add --kind gmail e@x.pl', answers: [null]);
    expect(console.notes.single, contains('Enter the password.'));
  });

  test('passes the questions of Proton on', () async {
    final got = <String?>[];
    world.onSignIn = (email, password, ask) async {
      got
        ..add(password)
        ..add(await ask(const CodeQuestion()))
        ..add(await ask(const MailboxPasswordQuestion()))
        ..add(await ask(PuzzleQuestion(Uri.parse('https://puzzle.pl'))));
      return account(email, AccountKind.proton);
    };
    await run(
      'add --kind proton p@proton.me',
      answers: ['pass word', '123456', 'box', ''],
    );
    expect(got, ['pass word', '123456', 'box', '']);
    expect(console.questions[2], endsWith('(hidden)'));
    expect(console.questions[3], contains('https://puzzle.pl'));
    expect(console.pages, [Uri.parse('https://puzzle.pl')]);
  });

  test('sets up accounts at a domain of their own', () async {
    final json = await run(
      'setup gmail:Me@firm.com proton:me@home.org',
      answers: ['ab cd', 'secret'],
    );
    expect(json, {
      'ready': ['me@firm.com', 'me@home.org'],
      'phone': false,
    });
    expect([
      for (final account in await world.accounts.load()) account.kind.name,
    ], containsAllInOrder(['gmail', 'proton']));
  });

  test('sets several accounts up on the PC', () async {
    final json = await run(
      'setup Me@gmail.com me@proton.me',
      answers: ['ab cd', 'secret'],
    );
    expect(json, {
      'ready': ['me@gmail.com', 'me@proton.me'],
      'phone': false,
    });
    expect(
      '${console.pages.single}',
      'https://myaccount.google.com/apppasswords?authuser=me%40gmail.com',
    );
    expect(console.questions, [
      allOf(contains('me@gmail.com'), endsWith('(hidden)')),
      allOf(contains('me@proton.me'), endsWith('(hidden)')),
    ]);
    expect(await world.accounts.load(), hasLength(4));
    expect(phone, isEmpty);

    // What works already is not asked again.
    expect(await run('setup me@gmail.com me@proton.me'), json);
    expect(console.questions, isEmpty);
  });

  test('gives the phone its own Proton session', () async {
    var sessions = 0;
    world.onSignIn = (email, password, _) async => account(
      email,
      AccountKind.proton,
    ).withSecrets({'uid': '$password ${++sessions}'});
    const command = 'setup --phone me@gmail.com me@pm.me';
    final json = await run(command, answers: ['ab cd', 'secret']);
    expect((json as Map)['phone'], isTrue);
    final here = await world.accounts.find('me@pm.me');
    expect(here.secrets, {'uid': 'secret 1'});
    expect(phone.first, isEmpty, reason: 'checked before the first question');
    expect(phone.last.map((a) => a.email), ['me@gmail.com', 'me@pm.me']);
    expect(phone.last.first.secrets, {'password': 'abcd'});
    expect(phone.last.last.secrets, {'uid': 'secret 2'});

    // The PC keeps its session when only the phone needs a new one.
    await run(command, answers: ['secret']);
    expect(await world.accounts.find('me@pm.me'), isNot(same(here)));
    expect((await world.accounts.find('me@pm.me')).secrets, here.secrets);
    expect(phone.last.last.secrets, {'uid': 'secret 3'});
  });

  test('asks again after a typo and stops at an empty answer', () async {
    world.onSignIn = (email, password, _) async => password == 'right'
        ? account(email, AccountKind.proton)
        : throw const MailException('Wrong password.');
    await run('setup me@proton.me', answers: ['wrong', 'right']);
    expect(code, 0);
    expect(console.notes, ['Wrong password.']);

    world.backends['me@proton.me'] = FakeBackend()
      ..failure = const MailException('expired');
    await run('setup me@proton.me', answers: [null]);
    expect(code, 1);
    expect(console.notes.first, contains('expired'));
    expect(console.notes.last, contains('Stopped'));
  });

  test('removes an account', () async {
    expect(await run('remove A@x.pl'), {'removed': 'a@x.pl'});
    expect(await world.accounts.load(), hasLength(1));
    await run('remove a@x.pl');
    expect(code, 1);
    expect(console.notes.single, contains('no account'));
  });

  test('lists messages of all accounts, newest first', () async {
    world.backends['a@x.pl']!.pages[Folder.inbox] = [
      [line('a@x.pl', '1', minute: 1)],
      [line('a@x.pl', '0')],
    ];
    world.backends['b@x.pl']!.pages[Folder.inbox] = [
      [line('b@x.pl', '2', minute: 2, unread: true)],
    ];
    List<String> ids(dynamic json) => [
      for (final m in (json as Map)['messages'] as List)
        (m as Map)['id'] as String,
    ];
    expect(ids(await run('list')), ['2', '1']);
    expect(ids(await run('list --unread')), ['2']);
    expect(ids(await run('list -a a@x.pl --page 1')), ['0']);
    expect(ids(await run('list --folder sent')), isEmpty);

    world.backends['a@x.pl']!.failure = const MailException('down');
    final partial = await run('list') as Map;
    expect(code, 0);
    expect(partial['errors'], {'a@x.pl': 'down'});
    world.backends['b@x.pl']!.failure = StateError('odd');
    expect((await run('list') as Map)['errors'], hasLength(2));
    expect(code, 1);
  });

  test('reads a message', () async {
    final backend = world.backends['a@x.pl']!;
    backend.messages['1'] = MailMessage(
      summary: line('a@x.pl', '1'),
      cc: const [Address('c@x.pl', 'Cy')],
      html: '<a href="https://a.pl">go</a>',
      attachments: const [Attachment('bill.pdf')],
    );
    final json = await run('read -a a@x.pl 1') as Map;
    expect(json['text'], 'go <https://a.pl>');
    expect(json['cc'], ['Cy <c@x.pl>']);
    expect(json['attachments'], ['bill.pdf']);
    expect(json['from'], 'Ann <ann@x.pl>');
    expect(backend.marked, isEmpty);
    await run('read -a a@x.pl --mark-read 1');
    expect(backend.marked, ['1']);
  });

  test('sends and answers', () async {
    final backend = world.backends['a@x.pl']!;
    expect(
      await run('send -a a@x.pl --to z@x.pl --cc y@x.pl -s Hi', body: 'text'),
      {
        'sent': ['z@x.pl', 'y@x.pl'],
      },
    );
    expect(backend.sent.single.body, 'text');

    backend.messages['1'] = MailMessage(summary: line('a@x.pl', '1'));
    await run('send -a a@x.pl --reply-to 1', body: 'ok');
    final answer = backend.sent.last;
    expect(answer.to.single.email, 'ann@x.pl');
    expect(answer.subject, 'Re: Subject 1');
    expect(answer.replyTo?.summary.id, '1');
  });

  test('sends files, with or without text', () async {
    final dir = Directory.systemTemp.createTempSync('mail-client');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/a,b.txt').writeAsStringSync('one');
    File('${dir.path}/c.txt').writeAsStringSync('two');
    final sent = await run(
      'send -a a@x.pl --to z@x.pl -s Hi '
      '--attach ${dir.path}/a,b.txt --attach ${dir.path}/c.txt',
    );
    expect(sent, {
      'sent': ['z@x.pl'],
      'attachments': ['a,b.txt', 'c.txt'],
    });
    final [first, second] = world.backends['a@x.pl']!.sent.single.attachments;
    expect(utf8.decode(first.bytes), 'one');
    expect(second.name, 'c.txt');

    await run('send -a a@x.pl --to z@x.pl -s Hi --attach ${dir.path}/none');
    expect(code, 1);
    expect(console.notes.single, contains('Cannot read ${dir.path}/none: No'));
    expect(world.backends['a@x.pl']!.sent, hasLength(1));
  });

  test('saves attachments under harmless names', () async {
    final dir = Directory.systemTemp.createTempSync('mail-client');
    addTearDown(() => dir.deleteSync(recursive: true));
    final names = [
      '../../a.txt',
      'a.txt',
      'a.txt',
      '.rc',
      'x\u202etxt.sh',
      '..',
    ];
    final backend = world.backends['a@x.pl']!;
    backend.messages['1'] = MailMessage(
      summary: line('a@x.pl', '1'),
      attachments: [for (final name in names) Attachment(name)],
    );
    backend.files['1'] = [
      for (final name in names) AttachedFile(name, utf8.encode(name)),
    ];
    final json = await run('save -a a@x.pl --dir ${dir.path} 1') as Map;
    expect(json['saved'], [
      for (final name in [
        'a.txt',
        'a (1).txt',
        'a (2).txt',
        '.rc',
        'xtxt.sh',
        'unnamed file',
      ])
        '${dir.path}/$name',
    ]);
    expect(File('${dir.path}/a.txt').readAsStringSync(), '../../a.txt');

    await run('save -a a@x.pl --dir ${dir.path}/none 1');
    expect(code, 1);
    expect(console.notes.single, contains('Cannot write ${dir.path}/none/'));
  });

  test('moves messages', () async {
    final box = world.backends['a@x.pl']!
      ..pages[Folder.inbox] = [
        [line('a@x.pl', '1'), line('a@x.pl', '2')],
      ];
    expect(await run('delete -a a@x.pl 1 2'), {
      'trash': ['1', '2'],
    });
    expect(box.moved[Place.trash], ['1', '2']);
    expect(await run('restore -a a@x.pl 1 2'), {
      'inbox': ['1', '2'],
    });
    expect(await run('archive -a a@x.pl 2'), {
      'archive': ['2'],
    });
  });

  test('explains misuse with exit code 64', () async {
    for (final (args, hint) in [
      ('nonsense', 'Could not find a command'),
      ('list --page x', '--page is a number'),
      ('read -a a@x.pl', 'Give one message id'),
      ('delete -a a@x.pl', 'Give message ids'),
      ('save -a a@x.pl', 'Give one message id'),
      ('add --kind gmail', 'Give one address'),
      ('remove', 'Give one address'),
      ('setup', 'Give the addresses'),
      ('setup me@gmail.com me@x.pl', 'gmail:me@x.pl or proton:me@x.pl'),
      ('setup imap:me@x.pl', 'gmail:me@x.pl or proton:me@x.pl'),
      ('send -a a@x.pl -s Hi', '--to'),
      ('send -a a@x.pl --to z@x.pl', '--subject'),
      ('send -a a@x.pl --to z@x.pl -s Hi', 'Pipe the text in'),
    ]) {
      expect(await run(args), isNull);
      expect(code, 64, reason: args);
      expect(console.notes.single, contains(hint));
    }
  });

  test('prints help beside the results', () async {
    await run('--help');
    expect(code, 0);
    expect(console.notes.single, contains('Available commands'));
    await run('send --help');
    expect(console.notes.single, contains('--reply-to'));
    await run('send --to z@x.pl');
    expect(code, isNot(0));
    expect(console.notes.single, contains('account'));
  });
}
