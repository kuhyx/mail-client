import 'dart:convert';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:mail_client/cli/phone.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/body_text.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/reply.dart';
import 'package:mail_client/core/services.dart';
import 'package:mail_client/proton/proton_login.dart';

/// How the command line talks to whoever started it.
abstract interface class CliConsole {
  /// Prints the result, one JSON document.
  void result(String text);

  /// Prints an error or a hint; never part of the result.
  void note(String text);

  /// Asks for one line. [hidden] keeps it off the screen.
  Future<String?> ask(String question, {bool hidden = false});

  /// Opens [page] in the browser if there is one; a question names it too.
  Future<void> browse(Uri page);

  /// Everything piped in, up to its end.
  Future<String> readAll();
}

/// Runs one command and returns the exit code: 0 done, 1 failed, 64 misused.
///
/// Results and failures are JSON, so scripts and language models can use
/// them. Passwords and tokens are never printed. [giveToPhone] is replaceable
/// for tests.
Future<int> runCli(
  List<String> args,
  Services services,
  CliConsole console, {
  GiveToPhone? giveToPhone,
}) async {
  final runner = _Runner(console)
    ..addCommand(_AccountsCommand(services, console))
    ..addCommand(_AddCommand(services, console))
    ..addCommand(_SetupCommand(services, console, giveToPhone ?? giveOverAdb()))
    ..addCommand(_RemoveCommand(services, console))
    ..addCommand(_ListCommand(services, console))
    ..addCommand(_ReadCommand(services, console))
    ..addCommand(_SendCommand(services, console));
  try {
    await runner.run(args);
    return 0;
  } on UsageException catch (error) {
    console.note('$error');
    return 64;
  } on Object catch (error) {
    console.note(jsonEncode({'error': problemText(error)}));
    return 1;
  }
}

class _Runner extends CommandRunner<void> {
  new(this._console)
    : super(
        'mail-client',
        'Read and send mail. Prints JSON; errors go to stderr.',
      );

  final CliConsole _console;

  @override
  void printUsage() => _console.note(usage);
}

abstract class _MailCommand extends Command<void> {
  new(this.services, this.console);

  final Services services;
  final CliConsole console;

  ArgResults get args => argResults!;

  @override
  void printUsage() => console.note(usage);

  void show(Object? json) =>
      console.result(const JsonEncoder.withIndent('  ').convert(json));

  String single(String what) => args.rest.length == 1
      ? args.rest.single
      : usageException('Give one $what.');

  Future<(Account, MailBackend)> mailbox() async {
    final account = await services.accounts.find(args.option('account')!);
    return (account, services.open(account));
  }

  // Passes the questions of Proton's sign-in on.
  Future<String?> answer(ProtonQuestion question) async {
    switch (question) {
      case CodeQuestion():
        return await console.ask('Code from the authenticator app');
      case MailboxPasswordQuestion():
        return await console.ask('Mailbox password', hidden: true);
      case PuzzleQuestion(:final page):
        await console.browse(page);
        return await console.ask(
          'Proton wants to see a human. Solve the puzzle on this page, then '
          'press Enter:\n$page\n',
        );
    }
  }

  void addAccountOption() => argParser.addOption(
    'account',
    abbr: 'a',
    mandatory: true,
    help: 'The address of the account.',
  );
}

class _AccountsCommand extends _MailCommand {
  new(super.services, super.console);

  @override
  String get name => 'accounts';
  @override
  String get description => 'List the configured accounts.';

  @override
  Future<void> run() async => show([
    for (final account in await services.accounts.load())
      {'email': account.email, 'kind': account.kind.name},
  ]);
}

class _AddCommand extends _MailCommand {
  new(super.services, super.console) {
    argParser.addOption(
      'kind',
      allowed: [for (final kind in AccountKind.values) kind.name],
      mandatory: true,
      help: 'Gmail needs an app password, Proton the account password.',
    );
  }

  @override
  String get name => 'add';
  @override
  String get description => 'Add an account; asks for the password.';
  @override
  String get invocation => 'mail-client add --kind <gmail|proton> <address>';

  @override
  Future<void> run() async {
    final email = single('address');
    final account = await services.addAccount(
      kind: AccountKind.values.byName(args.option('kind')!),
      email: email,
      password: await console.ask('Password for $email', hidden: true) ?? '',
      ask: answer,
    );
    show({'added': account.email});
  }
}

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

class _RemoveCommand extends _MailCommand {
  new(super.services, super.console);

  @override
  String get name => 'remove';
  @override
  String get description => 'Forget an account. Its mail stays on the server.';
  @override
  String get invocation => 'mail-client remove <address>';

  @override
  Future<void> run() async {
    final account = await services.accounts.find(single('address'));
    await services.accounts.remove(account.email);
    show({'removed': account.email});
  }
}

class _ListCommand extends _MailCommand {
  new(super.services, super.console) {
    argParser
      ..addOption('account', abbr: 'a', help: 'Only this account.')
      ..addOption(
        'folder',
        abbr: 'f',
        allowed: [for (final folder in Folder.values) folder.name],
        defaultsTo: Folder.inbox.name,
      )
      ..addOption(
        'page',
        defaultsTo: '0',
        help: '$pageSize messages per account and page; 0 is the newest.',
      )
      ..addFlag('unread', negatable: false, help: 'Only unread messages.');
  }

  @override
  String get name => 'list';
  @override
  String get description =>
      'List messages, newest first. An account that fails is under "errors".';

  @override
  Future<void> run() async {
    final page = int.tryParse(args.option('page')!);
    if (page == null || page < 0) usageException('--page is a number from 0.');
    final folder = Folder.values.byName(args.option('folder')!);
    final only = args.option('account');
    final accounts = only == null
        ? await services.accounts.load()
        : [await services.accounts.find(only)];
    final lines = <MailSummary>[];
    final errors = <String, String>{};
    await Future.wait([
      for (final account in accounts)
        services
            .open(account)
            .list(folder, page: page)
            .then(
              lines.addAll,
              onError: (Object error) =>
                  errors[account.email] = problemText(error),
            ),
    ]);
    lines.sort((a, b) => b.date.compareTo(a.date));
    show({
      'messages': [
        for (final line in lines)
          if (line.unread || !args.flag('unread')) line.toJson(),
      ],
      if (errors.isNotEmpty) 'errors': errors,
    });
    if (accounts.isNotEmpty && errors.length == accounts.length) {
      throw const MailException('No account could be listed.');
    }
  }
}

class _ReadCommand extends _MailCommand {
  new(super.services, super.console) {
    addAccountOption();
    argParser.addFlag(
      'mark-read',
      negatable: false,
      help: 'Also mark it as read on the server.',
    );
  }

  @override
  String get name => 'read';
  @override
  String get description => 'Show one message as text.';
  @override
  String get invocation => 'mail-client read --account <address> <id>';

  @override
  Future<void> run() async {
    final id = single('message id from "mail-client list"');
    final (_, backend) = await mailbox();
    final message = await backend.read(id);
    if (args.flag('mark-read')) await backend.markRead(id);
    show({
      ...message.summary.toJson(),
      'cc': [for (final address in message.cc) '$address'],
      'attachments': message.attachments,
      'text': bodyText(message),
    });
  }
}

class _SendCommand extends _MailCommand {
  new(super.services, super.console) {
    addAccountOption();
    argParser
      ..addOption('to', help: 'Addresses, separated by commas.')
      ..addOption('cc', help: 'Addresses, separated by commas.')
      ..addOption('subject', abbr: 's')
      ..addOption(
        'reply-to',
        help: 'The id of the message this answers; fills in the rest.',
      );
  }

  @override
  String get name => 'send';
  @override
  String get description =>
      'Send a plain text message at once; the text comes from stdin.';
  @override
  String get invocation =>
      'mail-client send --account <address> --to <addresses> '
      '--subject <text> < body';

  @override
  Future<void> run() async {
    final (_, backend) = await mailbox();
    final parentId = args.option('reply-to');
    final parent = parentId == null
        ? null
        : replyDraft(await backend.read(parentId));
    final to = args.option('to');
    final recipients = to == null ? parent?.to ?? const [] : parseAddresses(to);
    if (recipients.isEmpty) usageException('Say who gets it with --to.');
    final subject = args.option('subject') ?? parent?.subject;
    if (subject == null) usageException('Give a --subject.');
    final draft = Draft(
      to: recipients,
      cc: parseAddresses(args.option('cc') ?? ''),
      subject: subject,
      body: await console.readAll(),
      replyTo: parent?.replyTo,
    );
    if (draft.body.trim().isEmpty) usageException('Pipe the text in.');
    await backend.send(draft);
    show({'sent': draft.recipients});
  }
}
