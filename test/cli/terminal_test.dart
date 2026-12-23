import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/cli/terminal.dart';

class _Stdin extends Stream<List<int>> implements Stdin {
  new(this.text, {required this.hasTerminal, this.canHide = true});

  final String text;
  final bool canHide;
  final echoes = <bool>[];

  @override
  final bool hasTerminal;

  @override
  set echoMode(bool value) => canHide
      ? echoes.add(value)
      : throw const StdinException('Inappropriate ioctl for device');

  @override
  String? readLineSync({
    Encoding encoding = systemEncoding,
    bool retainNewlines = false,
  }) => text;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(text)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('hides passwords on a terminal only', () async {
    final out = StringBuffer();
    final err = StringBuffer();
    final keyboard = _Stdin('żółw', hasTerminal: true);
    final terminal = Terminal(keyboard, out, err);
    expect(await terminal.ask('Password', hidden: true), 'żółw');
    expect(keyboard.echoes, [false, true]);
    expect(await terminal.ask('Code'), 'żółw');
    expect(keyboard.echoes, hasLength(2));

    final pipe = _Stdin('żółw', hasTerminal: false);
    expect(
      await Terminal(pipe, out, err).ask('Password', hidden: true),
      'żółw',
    );
    expect(pipe.echoes, isEmpty);
    expect(await Terminal(pipe, out, err).readAll(), 'żółw');

    terminal
      ..result('{}')
      ..note('hint');
    expect('$out', '{}\n');
    expect('$err', 'Password: \nCode: Password: hint\n');
  });

  test('reads on where typing cannot be hidden, as from /dev/null', () async {
    final nothing = _Stdin('x', hasTerminal: true, canHide: false);
    final terminal = Terminal(nothing, StringBuffer(), StringBuffer());
    expect(await terminal.ask('Password', hidden: true), 'x');
  });

  test('opens pages in the browser when there is one', () async {
    final folder = Directory.systemTemp.createTempSync('mail_client');
    addTearDown(() => folder.deleteSync(recursive: true));
    final seen = File('${folder.path}/seen');
    final browser = File('${folder.path}/browser')
      ..writeAsStringSync('#!/bin/sh\necho "\$1" > "${seen.path}"\n');
    Process.runSync('chmod', ['+x', browser.path]);
    Terminal terminal(String browser) => Terminal(
      _Stdin('', hasTerminal: false),
      StringBuffer(),
      StringBuffer(),
      browser: browser,
    );
    final page = Uri.parse('https://x.pl/?a=1&b=2');
    await terminal('/nowhere/browser').browse(page);
    await terminal(browser.path).browse(page);
    while (!seen.existsSync() || seen.lengthSync() == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(seen.readAsStringSync().trim(), '$page');
  });
}
