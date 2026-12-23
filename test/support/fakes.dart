import 'dart:async';

import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/services.dart';
import 'package:mail_client/proton/proton_login.dart';

import 'sim.dart';

/// Runs offloaded work at once.
Future<T> inPlace<T>(T Function() work) async => work();

/// A Gmail account without real secrets.
Account account(String email, [AccountKind kind = AccountKind.gmail]) =>
    Account(kind: kind, email: email, secrets: const {'password': 'p'});

// One clock for all lines, so equal minutes are equal dates.
final DateTime _start = DateTime.now().subtract(const Duration(days: 4));

/// A list line; [minute] orders it, later is newer.
MailSummary line(
  String account,
  String id, {
  int minute = 0,
  bool unread = false,
  String subject = '',
  List<Address>? to,
}) => MailSummary(
  account: account,
  id: id,
  from: const Address('ann@x.pl', 'Ann'),
  to: to ?? [Address(account)],
  subject: subject.isEmpty ? 'Subject $id' : subject,
  date: _start.add(Duration(minutes: minute)),
  unread: unread,
);

/// A mailbox made of plain lists.
class FakeBackend implements MailBackend {
  /// The pages of each folder.
  final pages = <Folder, List<List<MailSummary>>>{};

  /// The messages by id.
  final messages = <String, MailMessage>{};

  /// What was sent.
  final sent = <Draft>[];

  /// What was marked as read.
  final marked = <String>[];

  /// The attached files by message id.
  final files = <String, List<AttachedFile>>{};

  /// What was moved to the trash.
  final deleted = <String>[];

  /// Thrown by every call while set.
  Object? failure;

  /// Holds every call back while set.
  Completer<void>? gate;

  Future<void> _wait() async {
    await gate?.future;
    if (failure case final failure?) {
      // Tests also throw what no backend should.
      // ignore: only_throw_errors
      throw failure;
    }
  }

  @override
  Future<List<MailSummary>> list(Folder folder, {int page = 0}) async {
    await _wait();
    return [...?pages[folder]?.elementAtOrNull(page)];
  }

  @override
  Future<MailMessage> read(String id) async {
    await _wait();
    return messages[id] ?? (throw const MailException('This is gone.'));
  }

  @override
  Future<void> markRead(String id) async {
    await _wait();
    marked.add(id);
  }

  @override
  Future<void> delete(String id) async {
    await _wait();
    deleted.add(id);
  }

  @override
  Future<AttachedFile> attachment(String id, int index) async {
    await _wait();
    return files[id]![index];
  }

  @override
  Future<void> send(Draft draft) async {
    await _wait();
    sent.add(draft);
  }
}

/// Accounts in memory with a [FakeBackend] each.
class FakeWorld {
  /// Starts with [emails] configured.
  static Future<FakeWorld> of(List<String> emails) async {
    final world = FakeWorld();
    for (final email in emails) {
      await world.accounts.save(account(email));
      world.backends[email] = FakeBackend();
    }
    return world;
  }

  /// Where the accounts live.
  final store = MemoryStore();

  /// The accounts.
  late final Accounts accounts = Accounts(store);

  /// The mailboxes by address.
  final backends = <String, FakeBackend>{};

  /// Stands in for Proton's sign-in.
  Future<Account> Function(String email, String password, Ask ask) onSignIn = (
    email,
    _,
    _,
  ) async => account(email, AccountKind.proton);

  /// Accounts that wait to be taken over.
  List<Account> handed = [];

  /// What the app gets.
  late final Services services = Services(
    accounts,
    open: (account) => backends[account.email] ??= FakeBackend(),
    signIn: ({required email, required password, required ask}) =>
        onSignIn(email, password, ask),
    handover: () async {
      final taken = handed;
      handed = [];
      return taken;
    },
  );
}
