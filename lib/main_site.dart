import 'package:flutter/widgets.dart';
import 'package:mail_client/app/device_store.dart';
import 'package:mail_client/main.dart';
import 'package:mail_client/site/sample_mailbox.dart';

/// The browser version: a made-up mailbox, kept in the visitor's browser.
void main() =>
    runApp(MailApp(services: sampleServices(const KeystoreStore('sample'))));
