import 'dart:convert';
import 'dart:io';

import 'package:mail_client/core/models.dart';

/// Returns the accounts that wait for this device, once each.
typedef TakeHandover = Future<List<Account>> Function();

/// The text form that travels from one device to another.
String writeHandover(List<Account> accounts) =>
    jsonEncode([for (final account in accounts) account.toJson()]);

/// Takes accounts out of the file at [path], which is gone afterwards.
///
/// On Android `HandoverProvider.kt` writes it for `mail-client setup --phone`.
TakeHandover fileHandover(String path) => () async {
  final file = File(path);
  if (!file.existsSync()) return const [];
  final text = await file.readAsString();
  await file.delete();
  return [
    for (final json in jsonDecode(text) as List)
      Account.fromJson(json as Map<String, dynamic>),
  ];
};
