import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mail_client/app/mailbox_model.dart';

// The other end is `MailEngine.kt`.
const _channel = MethodChannel('mail_client/waiting');

/// Has Android make what waits in [model] once there is a connection, and
/// bring new mail here now and then, also while the app is closed: the two
/// jobs in `WaitingJob.kt`.
void workInBackground(MailboxModel model) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'finish') return await model.finish();
    await model.collect();
  });
  var waits = false;
  model.addListener(() {
    final before = waits;
    waits = model.waiting.any((change) => change.problem == null);
    if (waits && !before) unawaited(_channel.invokeMethod<void>('schedule'));
  });
}

/// Whether the network does not count bytes and the disk has space.
Future<bool> androidRoom() async =>
    await _channel.invokeMethod<bool>('room') ?? false;
