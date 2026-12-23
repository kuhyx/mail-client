import 'dart:convert';
import 'dart:io';

import 'package:mail_client/cli/cli.dart';

/// The real terminal, or the pipes in its place.
class Terminal implements CliConsole {
  /// Usually the global `stdin`, `stdout` and `stderr`.
  new(this._input, this._output, this._errors);

  final Stdin _input;
  final StringSink _output;
  final StringSink _errors;

  @override
  void result(String text) => _output.writeln(text);

  @override
  void note(String text) => _errors.writeln(text);

  @override
  Future<String?> ask(String question, {bool hidden = false}) async {
    final silent = hidden && _input.hasTerminal;
    _errors.write('$question: ');
    if (silent) _input.echoMode = false;
    try {
      return _input.readLineSync(encoding: utf8);
    } finally {
      if (silent) {
        _input.echoMode = true;
        _errors.writeln();
      }
    }
  }

  @override
  Future<String> readAll() => utf8.decodeStream(_input);
}
