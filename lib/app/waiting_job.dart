import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mail_client/app/mailbox_model.dart';

const _channel = MethodChannel('mail_client/waiting');

/// Has Android make what waits in [model] once there is a connection, also
/// while the app is closed. The other end is `WaitingJob.kt`.
void finishInBackground(MailboxModel model) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  _channel.setMethodCallHandler((_) => model.finish());
  var waits = false;
  model.addListener(() {
    final before = waits;
    waits = model.waiting.any((change) => change.problem == null);
    if (waits && !before) unawaited(_channel.invokeMethod<void>('schedule'));
  });
}
