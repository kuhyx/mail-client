import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/device_store.dart';
import 'package:mail_client/app/phone_claude.dart';
import 'package:mail_client/core/claude.dart';
import 'package:mail_client/core/models.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:phone_claude/testing.dart';

void main() {
  late FakePhoneClaude phone;
  setUp(() => PhoneClaude.instance = phone = FakePhoneClaude());

  final ask = ClaudeAsk(
    system: 'Judge.',
    prompt: 'The mail',
    schema: const {'type': 'object'},
    files: [AttachedFile('1-a.txt', utf8.encode('Pay.'))],
  );

  test('asks Claude on the phone, not the small model', () async {
    phone.answer = const PhoneAnswer(data: {'a': 1});
    expect(await askPhone(ask, Completer<void>().future), {'a': 1});
    final sent = phone.asks.single;
    expect((sent.engine, sent.model), (PhoneEngine.claude, claudeModel));
    expect((sent.system, sent.prompt), ('Judge.', 'The mail'));
    expect(sent.files.single.name, '1-a.txt');
    expect(phone.cancelled, isEmpty);
  });

  test('stops', () async {
    phone.onAsk = (_) => Completer<PhoneAnswer>().future;
    await expectLater(
      askPhone(ask, Future.value()),
      throwsA(isA<MailException>()),
    );
    expect(phone.cancelled, [phone.asks.single.id]);
  });

  test('says what to do when the phone gives no answer', () async {
    for (final (code, words) in [
      ('not_installed', 'Install the app'),
      ('not_allowed', 'refused'),
      ('not_set_up', 'set itself up'),
      ('not_logged_in', 'sign in'),
      ('limit', 'used up for now.'),
      ('offline', 'connection'),
      ('busy_update', 'updating'),
      ('timeout', 'too long'),
      ('disconnected', '(disconnected)'),
    ]) {
      phone.error = PhoneClaudeException(code);
      await expectLater(
        askPhone(ask, Completer<void>().future),
        throwsA(
          isA<MailException>().having((e) => e.message, code, contains(words)),
        ),
      );
    }
    phone.error = PhoneClaudeException('limit', '', DateTime(2026, 1, 1, 7, 5));
    await expectLater(
      askPhone(ask, Completer<void>().future),
      throwsA(
        isA<MailException>().having(
          (e) => e.message,
          'time',
          endsWith('7:05.'),
        ),
      ),
    );
  });

  test('each device asks its own Claude', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    expect(deviceClaude(), askPhone);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(deviceClaude(), isNot(askPhone));
  });
}
