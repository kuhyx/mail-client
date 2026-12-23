import 'dart:convert';

import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/secret_store.dart';

/// The configured accounts, kept as one JSON text in a [SecretStore].
class Accounts {
  /// Reads and writes [_store].
  new(this._store);

  final SecretStore _store;
  Future<void> _last = Future.value();

  /// All accounts, in the order they were added.
  Future<List<Account>> load() async {
    final text = await _store.read();
    if (text == null || text.trim().isEmpty) return [];
    return [
      for (final json in jsonDecode(text) as List)
        Account.fromJson(json as Map<String, dynamic>),
    ];
  }

  /// The account with this [email]; throws when there is none.
  Future<Account> find(String email) async {
    final accounts = await load();
    return accounts.firstWhere(
      (account) => account.email == email.toLowerCase(),
      orElse: () => throw MailException('There is no account $email here.'),
    );
  }

  /// Adds [account], or replaces the one with the same address.
  Future<void> save(Account account) => _change((accounts) {
    final index = accounts.indexWhere((a) => a.email == account.email);
    if (index < 0) {
      accounts.add(account);
    } else {
      accounts[index] = account;
    }
  });

  /// Forgets the account with this [email].
  Future<void> remove(String email) =>
      _change((accounts) => accounts.removeWhere((a) => a.email == email));

  // One change at a time: two accounts can renew their tokens together, and
  // both live in the same entry.
  Future<void> _change(void Function(List<Account>) edit) {
    final next = _last.then((_) async {
      final accounts = await load();
      edit(accounts);
      await _store.write(
        jsonEncode([for (final account in accounts) account.toJson()]),
      );
    });
    _last = next.then((_) {}, onError: (_) {});
    return next;
  }
}
