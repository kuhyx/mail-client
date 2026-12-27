import 'dart:io';

import 'package:mail_client/core/app_lock.dart';

/// Holds the lock in the folder it is given, like the open app, until its input
/// ends. Compiled, because only a release build closes files nobody refers to.
Future<void> main(List<String> args) async {
  await AppLock(() async => Directory(args.single)).hold();
  // Enough garbage that Dart cleans up.
  for (var i = 0; i < 1000; i++) {
    List.generate(1000, (i) => [i]);
    await Future<void>.delayed(Duration.zero);
  }
  stdout.writeln('ready');
  await stdin.drain<void>();
}
