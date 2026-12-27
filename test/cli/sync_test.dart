import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/cli/cli.dart';
import 'package:mail_client/core/app_lock.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';
import '../support/other_program.dart';

const a = 'a@x.pl';

class _Output implements CliConsole {
  final results = <String>[];

  @override
  void result(String text) => results.add(text);

  @override
  dynamic noSuchMethod(Invocation invocation) => fail('$invocation');
}

void main() {
  late FakeWorld world;
  late FakeBackend backend;
  late Directory folder;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('sync');
    world = await FakeWorld.of([a])
      ..lock = AppLock(() async => folder);
    backend = world.backends[a]!;
    final lines = [
      for (var i = 0; i < 40; i++) line(a, '$i', minute: -i, unread: true),
    ];
    backend.pages[Folder.inbox] = [
      lines.sublist(0, pageSize),
      lines.sublist(pageSize),
    ];
    for (final line in lines) {
      backend.messages[line.id] = MailMessage(summary: line);
    }
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<Object?> sync() async {
    final output = _Output();
    expect(await runCli(['sync'], world.services, output), 0);
    return jsonDecode(output.results.single);
  }

  test('downloads all mail and makes what waits', () async {
    expect(await sync(), {
      a: {'messages': 40, 'here': 40},
    });
    final lines = (await world.mail.list(a, Folder.inbox))!.lines;
    const draft = Draft(to: [Address(a)], subject: 'Hi', body: 'text');
    await world.mail.keepChange(MoveChange([lines.first], Place.archive));
    await world.mail.keepChange(ReadChange(lines[1]));
    await world.mail.keepChange(SendChange(a, draft));
    expect(await sync(), {
      a: {'messages': 39, 'here': 39},
    });
    expect(backend.moved[Place.archive], ['0']);
    expect(backend.marked, ['1']);
    expect(backend.sent, hasLength(1));
    expect(await world.mail.changes(a), isEmpty);
    expect(await world.mail.message(lines.first), isNull);
  });

  test('says how far it got without a connection', () async {
    world.connect(on: false);
    expect(await sync(), {
      a: {'messages': 0, 'here': 0},
    });
  });

  test('leaves it to the open app', () async {
    final app = await OtherProgram.lock('${folder.path}/app.lock');
    expect(await sync(), {'open': contains('app is open')});
    await app.close();
    expect(backend.sent, isEmpty);
    expect(await world.mail.list(a, Folder.inbox), isNull);
  });
}
