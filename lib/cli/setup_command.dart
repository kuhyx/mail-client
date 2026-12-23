part of 'cli.dart';

// The kinds that can be told from the address.
const Map<String, AccountKind> _domains = {
  'gmail.com': AccountKind.gmail,
  'googlemail.com': AccountKind.gmail,
  'proton.me': AccountKind.proton,
  'protonmail.com': AccountKind.proton,
  'protonmail.ch': AccountKind.proton,
  'pm.me': AccountKind.proton,
};

class _SetupCommand extends _MailCommand {
  new(super.services, super.console, this.giveToPhone) {
    argParser.addFlag(
      'phone',
      negatable: false,
      help: 'Also for the app on the phone: USB cable, USB debugging on.',
    );
  }

  final GiveToPhone giveToPhone;

  @override
  String get name => 'setup';
  @override
  String get description =>
      'Add several accounts, here and on the phone. Opens the pages needed.';
  @override
  String get invocation => 'mail-client setup [--phone] <addresses>';

  @override
  Future<void> run() async {
    if (args.rest.isEmpty) usageException('Give the addresses.');
    final wanted = Map.fromEntries(args.rest.map(_place));
    final phone = args.flag('phone');
    // Before anyone types a password for nothing.
    if (phone) await giveToPhone(const []);
    final forPhone = <Account>[];
    for (final MapEntry(key: email, value: kind) in wanted.entries) {
      final here = await _working(email);
      switch (kind) {
        case AccountKind.gmail:
          forPhone.add(here ?? await _gmail(email));
        case AccountKind.proton:
          if (here == null || phone) {
            forPhone.add(
              await _proton(email, here: here != null, phone: phone),
            );
          }
      }
    }
    if (phone) await giveToPhone(forPhone);
    show({
      'ready': [...wanted.keys],
      'phone': phone,
    });
  }

  // "me@gmail.com", or "gmail:me@firm.com" where the domain does not tell.
  MapEntry<String, AccountKind> _place(String text) {
    final [...before, email] = text.toLowerCase().split(':');
    final kind = before.isEmpty
        ? _domains[email.split('@').last]
        : AccountKind.values.asNameMap()[before.join(':')];
    return MapEntry(
      email,
      kind ?? usageException('Write gmail:$email or proton:$email.'),
    );
  }

  // The stored account, unless its server refuses it by now.
  Future<Account?> _working(String email) async {
    for (final account in await services.accounts.load()) {
      if (account.email != email) continue;
      try {
        await services.open(account).list(Folder.inbox);
        return account;
      } on MailException catch (error) {
        console.note('$email: ${error.message}');
      }
    }
    return null;
  }

  Future<Account> _gmail(String email) async {
    final page = Uri.https('myaccount.google.com', 'apppasswords', {
      'authuser': email,
    });
    await console.browse(page);
    return await _untilRight(
      'Make an app password for $email on this page and paste it. The page '
      'only works with 2-step verification on.\n$page\nApp password',
      (password) => services.addAccount(
        kind: AccountKind.gmail,
        email: email,
        password: password,
        ask: answer,
      ),
    );
  }

  // Proton's tokens work once, so two devices cannot share a session: the
  // phone gets one of its own.
  Future<Account> _proton(
    String email, {
    required bool here,
    required bool phone,
  }) {
    var stored = here;
    return _untilRight('Proton password for $email', (password) async {
      if (!stored) {
        final account = await services.addAccount(
          kind: AccountKind.proton,
          email: email,
          password: password,
          ask: answer,
        );
        if (!phone) return account;
        stored = true;
        console.note('Works on this PC. Now the same for the phone.');
      }
      return await services.signIn(
        email: email,
        password: password,
        ask: answer,
      );
    });
  }

  // A typo must not cost the accounts before it.
  Future<Account> _untilRight(
    String question,
    Future<Account> Function(String password) use,
  ) async {
    while (true) {
      final password = await console.ask(question, hidden: true) ?? '';
      if (password.trim().isEmpty) {
        throw const MailException(
          'Stopped. The same command goes on from here.',
        );
      }
      try {
        return await use(password);
      } on MailException catch (error) {
        console.note(error.message);
      }
    }
  }
}
