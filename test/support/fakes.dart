import 'dart:async';
import 'dart:typed_data';

import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/app_lock.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/claude.dart';
import 'package:mail_client/core/mail_store.dart';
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
  bool starred = false,
  String mark = '',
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
  starred: starred,
  mark: mark,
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

  /// The indexes of the files that were asked for, in order.
  final fetched = <int>[];

  /// Which stars were set and removed, in order.
  final stars = <(String, bool)>[];

  /// What was moved, by its new place.
  final moved = <Place, List<String>>{};
  final _away = <String, MailSummary>{};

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
    // As of now: an answer on its way does not know what happens meanwhile.
    final lines = [...?pages[folder]?.elementAtOrNull(page)];
    await _wait();
    return lines;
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

  // The lines of all folders with these [ids].
  Map<String, MailSummary> _find(List<String> ids) => {
    for (final folder in pages.values)
      for (final line in folder.expand((page) => page))
        if (ids.contains(line.id)) line.id: line,
  };

  // Others move up to fill the pages, or down.
  void _fill(Folder folder, List<MailSummary> lines) => pages[folder] = [
    for (var at = 0; at < lines.length; at += pageSize)
      lines.skip(at).take(pageSize).toList(),
  ];

  @override
  Future<void> star(List<String> ids, {required bool on}) async {
    await _wait();
    stars.addAll([for (final id in ids) (id, on)]);
    final found = _find(ids);
    for (final folder in pages.keys) {
      final lines = [
        for (final line in pages[folder]!.expand((page) => page))
          if (ids.contains(line.id)) line.withStar(on: on) else line,
      ];
      if (folder == Folder.starred) {
        lines.removeWhere((line) => ids.contains(line.id));
        if (on) {
          lines.insertAll(0, [
            for (final id in ids) ?found[id]?.withStar(on: on),
          ]);
        }
      }
      _fill(folder, lines);
    }
  }

  @override
  Future<List<String>> move(List<String> ids, Place place) async {
    await _wait();
    (moved[place] ??= []).addAll(ids);
    _away.addAll(_find(ids));
    final lost = place == Place.trash || place == Place.spam;
    for (final folder in pages.keys) {
      final lines = [...pages[folder]!.expand((page) => page)];
      if (lost || folder != Folder.starred) {
        lines.removeWhere((line) => ids.contains(line.id));
      }
      if (folder.name == place.name) {
        lines.insertAll(0, ids.map((id) => _away[id]!));
      }
      _fill(folder, lines);
    }
    return ids;
  }

  @override
  Future<AttachedFile> attachment(String id, int index) async {
    fetched.add(index);
    await _wait();
    final file = files[id]?.elementAtOrNull(index);
    return file ?? (throw const MailException('This is gone.'));
  }

  @override
  Future<T> inOneGo<T>(Future<T> Function(MailBackend mail) work) => work(this);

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

  /// What the device keeps for the time without a connection.
  MailStore mail = MemoryMailStore();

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

  /// Cuts the connection of all accounts, or brings it back.
  void connect({required bool on}) {
    for (final backend in backends.values) {
      backend.failure = on ? null : const OfflineException('No connection.');
    }
  }

  /// The pictures on the web.
  final web = <Uri, Uint8List>{};

  /// Whether there is room for old mail.
  bool roomy = true;

  /// Reads mails, if anybody does.
  AskClaude? claude;

  /// Tells the app and the command `sync` apart.
  AppLock lock = const AppLock();

  /// What the app gets, each time it is started.
  Services get services => Services(
    accounts,
    store: mail,
    bulk: () async => roomy,
    lock: lock,
    claude: claude,
    web: (source) async =>
        web[source] ?? (throw const MailException('This is gone.')),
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
