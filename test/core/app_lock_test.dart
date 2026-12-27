import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/app_lock.dart';

import '../support/other_program.dart';

void main() {
  late Directory folder;
  late AppLock lock;
  const every = Duration(milliseconds: 10);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('lock');
    lock = AppLock(() async => folder);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<OtherProgram> open() => OtherProgram.lock('${folder.path}/app.lock');

  test('works alone only while the app is closed', () async {
    var worked = 0;
    Future<void> work() async => worked++;
    expect(await lock.alone(work), isTrue);
    final app = await open();
    expect(await lock.alone(work), isFalse);
    // Two windows may be open.
    await lock.hold();
    await app.close();
    expect(worked, 1);
  });

  test('holds on for as long as the program runs', () async {
    final path = '${folder.path}/app.lock';
    final program = '${folder.path}/holder';
    final built = await Process.run('dart', [
      'compile',
      'exe',
      'test/support/lock_holder.dart',
      '-o',
      program,
    ]);
    expect(built.exitCode, 0, reason: '${built.stderr}');
    final app = await Process.start(program, [folder.path]);
    await app.stdout.first;
    expect(await isLocked(path), isTrue);
    await app.stdin.close();
    await app.exitCode;
    expect(await isLocked(path), isFalse);
  });

  test('gives the lock back when the work fails', () async {
    await expectLater(
      lock.alone(() async => throw StateError('no')),
      throwsStateError,
    );
    await (await open()).close();
  });

  test('stops waiting when the app is opened', () async {
    final done = lock.untilOpened(
      Future<void>.delayed(every * 5),
      every: every,
    );
    expect(await done, isTrue);
    final never = Completer<void>();
    final stopped = lock.untilOpened(never.future, every: every);
    final app = await open();
    expect(await stopped, isFalse);
    await app.close();
  });

  test('is no hindrance without a folder', () async {
    var worked = false;
    await const AppLock().hold();
    expect(await const AppLock().alone(() async => worked = true), isTrue);
    expect(worked, isTrue);
    await AppLock(() async => Directory('/proc/none')).hold();
  });
}
