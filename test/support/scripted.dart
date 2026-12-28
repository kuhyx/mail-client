import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/models.dart';

/// An IMAP server that says what the test wants, once per command name.
///
/// [onLine] may have another answer to a line with that command.
Future<ServerSocket> scripted(
  Map<String, String> answers, {
  String? Function(String name, String line)? onLine,
}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((socket) {
    socket.write('* OK ready\r\n');
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final [tag, name, ...] = line.split(' ');
          final answer = onLine?.call(name, line) ?? answers[name] ?? 'OK done';
          if (answer == 'silence') return;
          if (answer == 'hang up') return socket.destroy();
          final lines = answer.split('\n');
          final untagged = lines.take(lines.length - 1).map((l) => '* $l\r\n');
          socket.write('${untagged.join()}$tag ${lines.last}\r\n');
        }, onError: (_) {});
  });
  addTearDown(server.close);
  return server;
}

/// An SMTP server that takes a login and any mail, except as [answers] say.
Future<ServerSocket> post([Map<String, String?> answers = const {}]) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((socket) {
    socket.write('220 ready\r\n');
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final name = line.split(' ').first;
          if (answers.containsKey(name)) {
            final answer = answers[name];
            if (answer == null) return socket.destroy();
            socket.write('$answer\r\n');
          } else if (name == 'EHLO') {
            socket.write('250-localhost\r\n250 AUTH PLAIN\r\n');
          } else {
            socket.write('235 fine\r\n');
          }
        }, onError: (_) {});
  });
  addTearDown(server.close);
  return server;
}

/// A Gmail account on the server at [port].
Account at(int port) => Account(
  kind: AccountKind.gmail,
  email: 'me@gmail.test',
  secrets: {
    'password': 'pw',
    'imap': '127.0.0.1:$port',
    'smtp': '127.0.0.1:$port',
    'plain': 'yes',
  },
);

/// Expects a failure that tells the user [text].
Matcher says(String text) => throwsA(
  isA<MailException>().having((e) => e.message, 'message', contains(text)),
);
