import 'dart:typed_data';

import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/app_lock.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/claude.dart';
import 'package:mail_client/core/handover.dart';
import 'package:mail_client/core/mail_store.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/web_picture.dart';
import 'package:mail_client/imap/imap_backend.dart';
import 'package:mail_client/proton/proton_backend.dart';
import 'package:mail_client/proton/proton_login.dart';

/// Opens the mailbox of an account.
typedef OpenBackend = MailBackend Function(Account account);

/// Signs in to Proton; [protonLogin] outside tests.
typedef SignIn = Future<Account> Function({
  required String email,
  required String password,
  required Ask ask,
});

/// Everything the app and the command line share.
class Services {
  /// [open] and [signIn] are replaceable for tests. Without a [store], mail
  /// is only kept until the program ends.
  new(
    this.accounts, {
    OpenBackend? open,
    this.signIn = protonLogin,
    this.canChangeAccounts = true,
    this.handover,
    this.claude,
    this.bulk = _always,
    this.web = fetchPicture,
    this.lock = const AppLock(),
    MailStore? store,
  }) : open = open ?? ((account) => openBackend(account, accounts)),
       store = store ?? MemoryMailStore();

  static Future<bool> _always() async => true;

  /// The configured accounts.
  final Accounts accounts;

  /// Opens a mailbox.
  final OpenBackend open;

  /// Where mail is kept for the time without a connection.
  final MailStore store;

  /// Whether network and disk have room for all the old mail now.
  final Future<bool> Function() bulk;

  /// Tells the open app and the command `sync` apart.
  final AppLock lock;

  /// Gets a picture that a message shows from the web.
  final Future<Uint8List> Function(Uri source) web;

  /// Signs in to Proton.
  final SignIn signIn;

  /// Whether accounts can be added and removed.
  final bool canChangeAccounts;

  /// Where accounts from the user's PC arrive, if anywhere.
  final TakeHandover? handover;

  /// Has Claude read a mail; null where there is no Claude.
  final AskClaude? claude;

  /// Stores the accounts that arrived from the PC and returns them.
  Future<List<Account>> takeHandover() async {
    final arrived = await handover?.call() ?? const <Account>[];
    for (final account in arrived) {
      await accounts.save(account);
    }
    return arrived;
  }

  /// Checks a new account and stores it.
  ///
  /// Gmail shows app passwords in groups of four; the spaces are dropped.
  Future<Account> addAccount({
    required AccountKind kind,
    required String email,
    required String password,
    required Ask ask,
  }) async {
    final address = parseAddresses(email).firstOrNull?.email.toLowerCase();
    if (address == null) throw const MailException('Enter a mail address.');
    if (password.isEmpty) throw const MailException('Enter the password.');
    final account = switch (kind) {
      AccountKind.gmail => Account(
        kind: kind,
        email: address,
        secrets: {'password': password.replaceAll(RegExp(r'\s'), '')},
      ),
      AccountKind.proton => await signIn(
        email: address,
        password: password,
        ask: ask,
      ),
    };
    if (kind == AccountKind.gmail) await open(account).list(Folder.inbox);
    await accounts.save(account);
    return account;
  }
}

/// The real backend of [account].
MailBackend openBackend(Account account, Accounts accounts) =>
    switch (account.kind) {
      AccountKind.gmail => ImapBackend(account),
      AccountKind.proton => ProtonBackend(account, accounts),
    };

/// What to tell the user about [error].
String problemText(Object error) => error is MailException
    ? error.message
    : 'Something unexpected went wrong: $error';
