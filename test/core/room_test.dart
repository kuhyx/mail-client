import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/device_store.dart';
import 'package:mail_client/core/pc_room.dart';

void main() {
  const plenty = '/dev/x 9000000 1000000 8000000 11% /home';

  Future<bool> room({String metered = 'u 4', String disk = plenty}) =>
      pcRoom((program, _) async {
        if (program == 'busctl') {
          if (metered.isEmpty) throw const ProcessException('busctl', []);
          return ProcessResult(1, 0, '$metered\n', '');
        }
        return ProcessResult(1, 0, 'Filesystem Blocks Used Free\n$disk\n', '');
      });

  test('has room on a network that does not count bytes', () async {
    expect(await room(), isTrue);
    expect(await room(metered: 'u 1'), isFalse);
    expect(await room(metered: 'u 3'), isFalse);
    // A PC without NetworkManager.
    expect(await room(metered: ''), isTrue);
  });

  test('leaves some of the disk free', () async {
    expect(await room(disk: '/dev/x 9000000 8000000 1000000 89% /'), isFalse);
    expect(await room(disk: ''), isFalse);
  });

  test('asks the device it runs on', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(await deviceRoom(), isA<bool>());
    expect(deviceLock(), isNot(same(deviceLock)));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final asked = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('mail_client/waiting'), (
          call,
        ) async {
          asked.add(call.method);
          return true;
        });
    expect(await deviceRoom(), isTrue);
    expect(asked, ['room']);
    expect(await deviceLock().alone(() async {}), isTrue);
  });
}
