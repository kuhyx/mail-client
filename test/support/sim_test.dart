@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'sim.dart';

void main() {
  test('builds the simulator again when its source is newer', () async {
    final folder = Directory.systemTemp.createTempSync('mailsim');
    addTearDown(() => folder.deleteSync(recursive: true));
    final binary = File('${folder.path}/mailsim')..writeAsStringSync('old');
    await binary.setLastModified(DateTime(2020));

    // As when several test files start at once.
    await Future.wait([Sim.build(binary), Sim.build(binary)]);
    expect(binary.lengthSync(), greaterThan(1000000));
    expect(folder.listSync(), hasLength(1));

    final built = binary.lastModifiedSync();
    await Sim.build(binary);
    expect(binary.lastModifiedSync(), built);
  });
}
