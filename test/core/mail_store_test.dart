import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/device_store.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

const a = 'a@x.pl';
const b = 'b/../b@x.pl';

final bytes = Uint8List.fromList([1, 2]);

MailMessage message(MailSummary line) => MailMessage(
  summary: line,
  cc: const [Address('cy@x.pl', 'Cy, "the" cat')],
  replyTo: const [Address('re@x.pl')],
  text: 'Hello ąę',
  html: '<b>Hello</b>',
  attachments: const [
    Attachment('../x.png', type: 'image/png', contentId: 'c', size: 7),
  ],
  messageId: '<1@x>',
  references: '<0@x>',
);

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('mail-store');
    addTearDown(() => root.deleteSync(recursive: true));
  });

  // Every file and folder below [root].
  List<String> everything() => [
    for (final entity in root.listSync(recursive: true))
      entity.path.substring(root.path.length + 1),
  ];

  for (final (name, open) in [
    ('memory', MemoryMailStore.new),
    ('disk', () => DiskMailStore(() async => root)),
  ]) {
    group(name, () {
      late MailStore store;
      // The app is closed and opened again; memory does not outlive that.
      MailStore reopened() => name == 'disk' ? open() : store;

      setUp(() => store = open());

      test('keeps lists', () async {
        expect(await store.list(a, Folder.inbox), isNull);
        final lines = [
          line(a, '1', unread: true, to: const [Address('x@y.pl', 'X')]),
          line(a, '2', starred: true, mark: '<2@x>'),
        ];
        await store.keepList(a, Folder.inbox, (lines: lines, more: true));
        final kept = (await reopened().list(a, Folder.inbox))!;
        expect(kept.more, isTrue);
        expect(kept.lines.map((line) => line.id), ['1', '2']);
        final MailSummary(:from, :to, :subject, :unread, :account) =
            kept.lines.first;
        expect((from.email, from.name), ('ann@x.pl', 'Ann'));
        expect((to.single.email, to.single.name), ('x@y.pl', 'X'));
        expect((subject, unread, account), ('Subject 1', true, a));
        expect(kept.lines.map((line) => line.starred), [false, true]);
        expect(kept.lines.map((line) => line.mark), ['', '<2@x>']);
        expect(await store.list(a, Folder.sent), isNull);
        expect(await store.list(b, Folder.inbox), isNull);
      });

      test('keeps messages and their files', () async {
        final one = line(a, '1');
        expect(await store.message(one), isNull);
        expect(await store.file(one, 'file-0'), isNull);
        expect(await store.hasFile(one, 'file-0'), isFalse);
        await store.keepMessage(one, message(one));
        await store.keepFile(one, 'file-0', bytes);
        store = reopened();
        final kept = (await store.message(one))!;
        expect(kept.summary.date.difference(one.date).inMilliseconds, 0);
        expect((kept.text, kept.html), ('Hello ąę', '<b>Hello</b>'));
        expect(kept.cc.single.name, 'Cy, "the" cat');
        expect(kept.replyTo.single.email, 're@x.pl');
        expect((kept.messageId, kept.references), ('<1@x>', '<0@x>'));
        final file = kept.attachments.single;
        expect((file.name, file.type), ('../x.png', 'image/png'));
        expect((file.contentId, file.size), ('c', 7));
        expect(await store.file(one, 'file-0'), bytes);
        expect(await store.hasFile(one, 'file-0'), isTrue);
        // The server used the id again.
        expect(await store.message(line(a, '1', minute: 1)), isNull);
      });

      test('deletes messages nobody lists any more', () async {
        final (one, two) = (line(a, '1'), line(a, '2'));
        final other = line(b, '1');
        await store.prune(a, []);
        for (final line in [one, two, other]) {
          await store.keepMessage(line, message(line));
          await store.keepFile(line, 'file-0', bytes);
        }
        await store.prune(a, [two]);
        expect(await store.message(one), isNull);
        expect(await store.file(one, 'file-0'), isNull);
        expect(await store.message(two), isNotNull);
        expect(await store.message(other), isNotNull);
      });

      test('keeps changes in order until they are made', () async {
        final read = ReadChange(line(a, '1'));
        final move = MoveChange([line(a, '1'), line(a, '2')], Place.archive);
        final star = StarChange([line(a, '1', mark: '<1@x>')], on: true);
        final send = SendChange(
          a,
          Draft(
            to: const [Address('x@y.pl', 'X')],
            cc: const [Address('z@y.pl')],
            subject: 'Hi',
            body: 'text',
            replyTo: message(line(a, '3')),
            attachments: [AttachedFile('../a.txt', bytes)],
          ),
        );
        final plain = SendChange(a, const Draft(to: [], subject: '', body: ''));
        expect(await store.changes(a), isEmpty);
        for (final change in [plain, send, star, move, read]) {
          await store.keepChange(change);
        }
        send
          ..started = true
          ..problem = 'No.';
        await store.keepChange(send);
        store = reopened();
        final kept = await store.changes(a);
        if (name == 'disk') {
          expect(kept.map((change) => change.id), [
            for (final change in [read, move, star, send, plain]) change.id,
          ]);
        }
        expect(await store.changes(b), isEmpty);
        expect(kept.whereType<ReadChange>().single.line.id, '1');
        final moved = kept.whereType<MoveChange>().single;
        expect(moved.lines.map((line) => line.id), ['1', '2']);
        expect(moved.ids, ['1', '2']);
        expect(moved.place, Place.archive);
        final starred = kept.whereType<StarChange>().single;
        expect(starred.lines.single.same, (a, '<1@x>'));
        expect(starred.on, isTrue);
        final sent = kept.firstWhere((change) => change.id == send.id);
        final SendChange(:draft, :started, :problem) = sent as SendChange;
        expect((started, problem, draft.body), (true, 'No.', 'text'));
        expect(draft.recipients, ['x@y.pl', 'z@y.pl']);
        expect(draft.replyTo!.messageId, '<1@x>');
        expect(draft.attachments.single.name, '../a.txt');
        expect(draft.attachments.single.bytes, bytes);
        await store.dropChange(send);
        expect(await store.changes(a), hasLength(4));
      });

      test('keeps notes and long lists', () async {
        expect(await store.note(a, 'spent'), isNull);
        await store.keepNote(a, 'spent', {'bytes': 1});
        await store.keepNote(a, 'spent', {'bytes': 2});
        expect(await store.note(a, 'spent'), {'bytes': 2});
        final lines = [for (var i = 0; i < 600; i++) line(a, '$i', minute: i)];
        await store.keepList(a, Folder.sent, (lines: lines, more: true));
        final kept = await store.list(a, Folder.sent);
        expect(kept!.lines.last.key, (a, '599'));
        expect(kept.lines, hasLength(600));
      });

      test('forgets an account', () async {
        for (final account in [a, b]) {
          final one = line(account, '1');
          await store.keepList(account, Folder.inbox, (
            lines: [one],
            more: false,
          ));
          await store.keepMessage(one, message(one));
          await store.keepChange(ReadChange(one));
          await store.keepNote(account, 'spent', {});
        }
        await store.forget(a);
        await store.forget(a);
        expect(await store.list(a, Folder.inbox), isNull);
        expect(await store.message(line(a, '1')), isNull);
        expect(await store.changes(a), isEmpty);
        expect(await store.note(a, 'spent'), isNull);
        expect(await store.list(b, Folder.inbox), isNotNull);
        expect(await store.message(line(b, '1')), isNotNull);
        expect(await store.changes(b), hasLength(1));
      });
    });
  }

  test('writes only below its folder, whatever a sender calls it', () async {
    final store = DiskMailStore(() async => root);
    final odd = line(b, '../../1');
    await store.keepMessage(odd, message(odd));
    expect(root.listSync().single.path, endsWith('/b%2F..%2Fb%40x.pl'));
    expect(everything().where((path) => path.endsWith('.part')), isEmpty);
  });

  test('takes what is broken as missing', () async {
    final store = DiskMailStore(() async => root);
    final one = line(a, '1');
    await store.keepList(a, Folder.inbox, (lines: [one], more: false));
    await store.keepMessage(one, message(one));
    await store.keepChange(ReadChange(one));
    // The power failed before the change was written.
    Directory('${root.path}/a%40x.pl/changes/1').createSync();
    for (final path in everything()) {
      if (path.endsWith('.json') && !path.contains('changes')) {
        File('${root.path}/$path').writeAsStringSync('{');
      }
    }
    expect(await store.list(a, Folder.inbox), isNull);
    expect(await store.message(one), isNull);
    expect(await store.changes(a), hasLength(1));
  });

  test('a full disk stops only what the server does not have', () async {
    // A file where the folder should be fails like a full disk.
    final file = File('${root.path}/full')..writeAsStringSync('');
    final store = DiskMailStore(() async => Directory(file.path));
    final one = line(a, '1');
    await store.keepMessage(one, message(one));
    expect(await store.message(one), isNull);
    await expectLater(
      store.keepChange(ReadChange(one)),
      throwsA(isA<FileSystemException>()),
    );
    // What failed does not hold up what comes next.
    await store.keepFile(one, 'file-0', bytes);
  });

  test('has a private folder for each profile', () async {
    final one = line(a, '1');
    final environment = {
      'XDG_DATA_HOME': root.path,
      'MAIL_CLIENT_PROFILE': 'demo',
    };
    await DiskMailStore.forProfile(environment).keepMessage(one, message(one));
    final folder = Directory('${root.path}/mail-client/mail/demo');
    expect(folder.statSync().modeString(), 'rwx------');
    expect(folder.listSync(), hasLength(1));
    await DiskMailStore.forProfile({'HOME': root.path})
        .keepMessage(one, message(one));
    final usual = '${root.path}/.local/share/mail-client/mail/accounts';
    expect(Directory(usual).listSync(), hasLength(1));
    expect(mailPath(), contains('/mail-client/mail/'));
  });

  test('lies in the folder of the app on Android', () async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    // On a PC the folder is only looked for when it is needed.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(deviceMail(), isA<DiskMailStore>());
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => root.path,
        );
    final one = line(a, '1');
    await deviceMail().keepMessage(one, message(one));
    expect(Directory('${root.path}/mail').listSync(), hasLength(1));
  });
}
