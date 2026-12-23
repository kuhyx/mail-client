import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/device_store.dart';
import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/secret_store.dart';
import 'package:mail_client/core/services.dart';
import 'package:mail_client/imap/imap_backend.dart';
import 'package:mail_client/proton/proton_backend.dart';

import '../support/fakes.dart';
import '../support/sim.dart';

Matcher _mailError(String part) =>
    throwsA(isA<MailException>().having((e) => '$e', 'text', contains(part)));

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('mail_client'));
  tearDown(() => folder.deleteSync(recursive: true));

  // Stands in for secret-tool, so no test touches the real keyring.
  SecretToolStore tool(String script) {
    final file = File('${folder.path}/tool')
      ..writeAsStringSync('#!/bin/sh\ncd "${folder.path}"\n$script\n');
    Process.runSync('chmod', ['+x', file.path]);
    return SecretToolStore(executable: file.path, entry: 'test');
  }

  test('keeps text through secret-tool', () async {
    final store = tool(r'''
echo "$@" >> calls
if [ "$1" = store ]; then cat > value; exit; fi
[ -f value ] || exit 1
cat value''');
    expect(await store.read(), isNull);
    await store.write('zażółć');
    expect(await store.read(), 'zażółć');
    expect(
      File('${folder.path}/calls').readAsLinesSync()[1],
      'store --label=Mail client accounts application mail-client key test',
    );
    await expectLater(store.write('x' * 8193), _mailError('full'));
  });

  test('says what is wrong with the keyring', () async {
    final broken = tool('echo locked >&2; exit 1');
    await expectLater(broken.read(), _mailError('read: locked'));
    await expectLater(broken.write('x'), _mailError('written: locked'));
    const missing = SecretToolStore(executable: '/nowhere/secret-tool');
    await expectLater(missing.read(), _mailError('libsecret'));
  });

  test('picks the store of the device', () async {
    expect(SecretToolStore.forProfile({}).entry, 'accounts');
    const demo = {'MAIL_CLIENT_PROFILE': 'demo'};
    expect(SecretToolStore.forProfile(demo).entry, 'demo');

    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(deviceStore(), isA<SecretToolStore>());
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterSecureStorage.setMockInitialValues({});
    final store = deviceStore();
    debugDefaultTargetPlatformOverride = null;
    expect(await store.read(), isNull);
    await store.write('x');
    expect(await store.read(), 'x');
  });

  test('changes accounts one at a time', () async {
    final memory = MemoryStore();
    final accounts = Accounts(memory);
    await Future.wait([
      accounts.save(account('a@x.pl')),
      accounts.save(account('b@x.pl')),
    ]);
    await accounts.save(account('a@x.pl').withSecrets({'password': 'new'}));
    final list = await accounts.load();
    expect(list.map((a) => a.email), ['a@x.pl', 'b@x.pl']);
    expect(list.first.secrets['password'], 'new');

    memory.value = 'broken';
    await expectLater(accounts.remove('a@x.pl'), throwsFormatException);
    memory.value = '';
    await accounts.save(account('c@x.pl'));
    expect(await accounts.load(), hasLength(1));
  });

  test('opens the backend that fits', () async {
    final services = Services(Accounts(MemoryStore()));
    expect(services.open(account('a@x.pl')), isA<ImapBackend>());
    final proton = account(
      'a@proton.me',
      AccountKind.proton,
    ).withSecrets({'uid': 'u', 'access': 'a', 'refresh': 'r'});
    expect(services.open(proton), isA<ProtonBackend>());
    await expectLater(
      services.addAccount(
        kind: AccountKind.gmail,
        email: ' ',
        password: 'x',
        ask: (_) async => null,
      ),
      _mailError('Enter a mail address'),
    );
  });
}
