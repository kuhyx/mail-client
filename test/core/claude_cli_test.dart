import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/claude.dart';
import 'package:mail_client/core/claude_cli.dart';
import 'package:mail_client/core/models.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('claude-cli-test'));
  tearDown(() => folder.deleteSync(recursive: true));

  // A program in the place of claude.
  ClaudeCli cli(String script, {Duration time = claudeTime}) {
    final program = File('${folder.path}/claude')
      ..writeAsStringSync('#!/bin/bash\n$script\n');
    Process.runSync('chmod', ['+x', program.path]);
    return ClaudeCli(
      program: program.path,
      time: time,
      environment: {
        'PATH': Platform.environment['PATH']!,
        'ANTHROPIC_API_KEY': 'k',
        'CLAUDECODE': '1',
        'CLAUDE_CONFIG_DIR': '/c',
      },
    );
  }

  final ask = ClaudeAsk(
    system: 'Judge.',
    prompt: 'The mail',
    schema: const {'type': 'object'},
    files: [AttachedFile('1-a.txt', utf8.encode('Pay.'))],
  );
  final never = Completer<void>().future;
  Matcher fails(String words) => throwsA(
    isA<MailException>().having((e) => e.message, 'message', contains(words)),
  );

  test('lets claude see the files of the mail and nothing else', () async {
    final seen = '${folder.path}/seen';
    final answer = await cli('''
{ pwd; cat; echo; cat 1-a.txt; echo; env; printf '%s\\n' "\$@"; } > $seen
echo '[{"type":"system"},{"is_error":false,"structured_output":{"a":1}}]'
''')(ask, never);
    expect(answer, {'a': 1});
    final [place, prompt, file, ...rest] = File(seen).readAsLinesSync();
    expect((prompt, file), ('The mail', 'Pay.'));
    expect(rest, contains('Read(/$place/**)'));
    expect(rest, contains('CLAUDE_CONFIG_DIR=/c'));
    expect(rest.join('\n'), isNot(contains('ANTHROPIC_API_KEY')));
    expect(rest.join('\n'), isNot(contains('CLAUDECODE')));
    expect(Directory(place).existsSync(), isFalse);
  });

  test('says why there is no answer', () async {
    await expectLater(
      cli('echo \'{"is_error":true,"result":"Limit reached"}\'')(ask, never),
      fails('Claude gave no answer. Limit reached'),
    );
    await expectLater(
      cli('echo ${'no' * 200} >&2')(ask, never),
      fails('Claude gave no answer. nono'),
    );
    await expectLater(
      ClaudeCli(program: '${folder.path}/none')(ask, never),
      fails('Install it'),
    );
  });

  test('ends when it takes too long or is stopped', () async {
    await expectLater(
      cli('exec sleep 60', time: const Duration(milliseconds: 50))(ask, never),
      fails('too long'),
    );
    await expectLater(
      cli('exec sleep 60')(ask, Future.value()),
      fails('no answer'),
    );
  });

  test('finds the program by itself', () {
    expect(ClaudeCli().program, endsWith('claude'));
  });
}
