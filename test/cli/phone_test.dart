import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/cli/phone.dart';
import 'package:mail_client/core/handover.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('mail_client'));
  tearDown(() => folder.deleteSync(recursive: true));

  // Stands in for adb: notes its arguments and keeps what is piped in.
  GiveToPhone phone(
    String script, [
    Map<String, String> environment = const {},
  ]) {
    final file = File('${folder.path}/adb')
      ..writeAsStringSync(
        '#!/bin/sh\ncd "${folder.path}"\necho "\$@" >> calls\n$script\n',
      );
    Process.runSync('chmod', ['+x', file.path]);
    return giveOverAdb(executable: file.path, environment: environment);
  }

  List<String> calls() => File('${folder.path}/calls').readAsLinesSync();

  const uri = 'content://com.kuhy.mail_client.handover/accounts';
  const write = 'shell content write --uri $uri';

  test('pipes accounts to the app and brings it to the front', () async {
    final accounts = [account('a@x.pl')];
    await phone(r'''
case "$*" in
  *write*) cat > got ;;
  *start*) echo "Warning: brought to the front" >&2 ;;
esac''')(accounts);
    expect(calls(), [
      '-d $write',
      '-d shell content update --uri $uri --bind ready:b:true',
      '-d shell am start -n com.kuhy.mail_client/com.kuhy.mail_client.MainActivity',
    ]);
    expect(
      File('${folder.path}/got').readAsStringSync(),
      writeHandover(accounts),
    );
  });

  test('without accounts it only checks the way', () async {
    await phone('cat > got', {'ANDROID_SERIAL': 'x'})(const []);
    expect(calls(), [write]);
  });

  test('says why the phone does not take them', () async {
    Matcher failsWith(String part) => throwsA(
      isA<MailException>().having((e) => e.message, 'text', contains(part)),
    );
    await expectLater(
      phone('echo "adb: no devices" >&2; exit 1')(const []),
      failsWith('adb: no devices'),
    );
    // Android prints a stack trace for these, with exit code 0.
    const trace =
        'cat >/dev/null; echo "Error while accessing provider:x"; '
        r'echo "java.lang.X: $why"; echo "  at com.android.X"';
    await expectLater(
      phone('why="Could not find provider: x"; $trace')(const []),
      failsWith('Install or update Mail on the phone'),
    );
    await expectLater(
      phone('why="Disk full"; $trace')(const []),
      throwsA(
        isA<MailException>().having(
          (e) => e.message,
          'text',
          allOf(contains('Disk full'), isNot(contains('  at'))),
        ),
      ),
    );
    await expectLater(
      giveOverAdb(executable: '/nowhere/adb')(const []),
      failsWith('adb is missing'),
    );
  });
}
