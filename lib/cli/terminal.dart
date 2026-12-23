import 'dart:convert';
import 'dart:io';

import 'package:mail_client/cli/cli.dart';

/// The real terminal, or the pipes in its place.
class Terminal implements CliConsole {
  /// Usually the global `stdin`, `stdout` and `stderr`; [browser] opens pages.
  new(this._input, this._output, this._errors, {this.browser = 'xdg-open'});

  /// The program that opens web pages.
  final String browser;

  final Stdin _input;
  final StringSink _output;
  final StringSink _errors;

  @override
  void result(String text) => _output.writeln(text);

  @override
  void note(String text) => _errors.writeln(text);

  @override
  Future<String?> ask(String question, {bool hidden = false}) async {
    _errors.write('$question: ');
    final silent = hidden && _input.hasTerminal && _hideTyping();
    try {
      return _input.readLineSync(encoding: utf8);
    } finally {
      if (silent) {
        _input.echoMode = true;
        _errors.writeln();
      }
    }
  }

  // Dart also takes /dev/null for a terminal; there is nothing to hide there.
  bool _hideTyping() {
    try {
      _input.echoMode = false;
      return true;
    } on StdinException {
      return false;
    }
  }

  @override
  Future<void> browse(Uri page) async {
    try {
      // Detached: browsers print a lot, and may run on after the command.
      await Process.start(browser, ['$page'], mode: ProcessStartMode.detached);
    } on ProcessException {
      return; // The question names the page too.
    }
  }

  @override
  Future<String> readAll() => utf8.decodeStream(_input);
}
