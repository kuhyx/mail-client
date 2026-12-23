import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/device_store.dart';
import 'package:mail_client/core/handover.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

void main() {
  test('takes accounts out of the file once', () async {
    final folder = Directory.systemTemp.createTempSync('mail_client');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/handover.json');
    final take = fileHandover(file.path);
    expect(await take(), isEmpty);

    file.writeAsStringSync(
      writeHandover([
        account('a@x.pl'),
        account('żółw@proton.me', AccountKind.proton),
      ]),
    );
    final taken = await take();
    expect(taken.map((a) => a.email), ['a@x.pl', 'żółw@proton.me']);
    expect(taken.last.kind, AccountKind.proton);
    expect(taken.last.secrets, {'password': 'p'});
    expect(folder.listSync(), isEmpty);
    expect(await take(), isEmpty);

    file.writeAsStringSync('[{"kind"');
    await expectLater(take(), throwsFormatException);
    expect(folder.listSync(), isEmpty);
  });

  test('only Android has a place others cannot write to', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(deviceHandover(), isNull);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final take = deviceHandover();
    debugDefaultTargetPlatformOverride = null;
    expect(await take!(), isEmpty);
  });
}
