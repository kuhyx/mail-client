part of 'cli.dart';

/// Brings all mail to this PC while the app is closed.
class _SyncCommand extends _MailCommand {
  new(super.services, super.console);

  @override
  String get name => 'sync';
  @override
  String get description =>
      'Send what waits for a connection and download new and old mail. The '
      'open app does the same, so then this does nothing.';

  final _backends = <String, MailBackend>{};
  final _feeds = <(String, Folder), Feed>{};
  late final _saved = SavedMail(
    services.store,
    (email) => _backends[email]!,
    bulk: services.bulk,
    web: services.web,
  );
  late final _collector = Collector(
    services.store,
    _saved,
    feed: (email, folder) => _feeds[(email, folder)],
    mail: (email) => _backends[email]!,
    onNews: () {},
  );
  late final _outbox = Outbox(
    services.store,
    (email) => _backends[email]!,
    onDone: _collector.apply,
    onNews: () {},
  );

  @override
  Future<void> run() async {
    final done = await services.lock.alone(_begin);
    show(
      done && await services.lock.untilOpened(_collect())
          ? {
              for (final email in _backends.keys)
                email: await _collector.count(email),
            }
          : {'open': 'The app is open and does this itself.'},
    );
  }

  Future<void> _begin() async {
    for (final account in await services.accounts.load()) {
      final email = account.email;
      _backends[email] = services.open(account);
      for (final folder in Folder.values) {
        final kept = await services.store.list(email, folder);
        _feeds[(email, folder)] = Feed(folder, kept);
      }
      await _outbox.restore(email);
    }
    await Future.wait(_backends.keys.map(_outbox.drain));
  }

  Future<void> _collect() =>
      Future.wait(_backends.keys.map(_collector.collect));
}
