import 'dart:convert';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:mail_client/cli/files.dart';
import 'package:mail_client/cli/phone.dart';
import 'package:mail_client/core/backend.dart';
import 'package:mail_client/core/body_text.dart';
import 'package:mail_client/core/collector.dart';
import 'package:mail_client/core/feed.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/outbox.dart';
import 'package:mail_client/core/reply.dart';
import 'package:mail_client/core/saved_mail.dart';
import 'package:mail_client/core/services.dart';
import 'package:mail_client/proton/proton_login.dart';

part 'setup_command.dart';
part 'sync_command.dart';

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
    ..addCommand(_SaveCommand(services, console))
    ..addCommand(
      _MoveCommand(
        services,
        console,
        'delete',
        Place.trash,
        'Move messages to the trash on the server.',
      ),
    )
    ..addCommand(
      _MoveCommand(
        services,
        console,
        'archive',
        Place.archive,
        'Take messages out of the inbox and keep them.',
      ),
    )
    ..addCommand(
      _MoveCommand(
        services,
        console,
        'restore',
        Place.inbox,
        'Move messages to the inbox, by the ids "delete" or "archive" gave.',
      ),
    )
    ..addCommand(_SendCommand(services, console))
    ..addCommand(_SyncCommand(services, console));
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
    await services.store.forget(account.email);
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
      'attachments': [for (final file in message.attachments) file.name],
      'text': bodyText(message),
    });
  }
}

class _SaveCommand extends _MailCommand {
  new(super.services, super.console) {
    addAccountOption();
    argParser.addOption(
      'dir',
      abbr: 'd',
      defaultsTo: '.',
      help: 'The folder to put them in.',
    );
  }

  @override
  String get name => 'save';
  @override
  String get description =>
      'Save the attachments of a message. Never overwrites a file.';
  @override
  String get invocation =>
      'mail-client save --account <address> [--dir <folder>] <id>';

  @override
  Future<void> run() async {
    final id = single('message id from "mail-client list"');
    final (_, backend) = await mailbox();
    final files = (await backend.read(id)).attachments;
    show({
      'saved': [
        for (var index = 0; index < files.length; index++)
          await saveFile(
            await backend.attachment(id, index),
            args.option('dir')!,
          ),
      ],
    });
  }
}

class _MoveCommand extends _MailCommand {
  new(super.services, super.console, this.name, this.place, this.description) {
    addAccountOption();
  }

  final Place place;

  @override
  final String name;
  @override
  final String description;
  @override
  String get invocation => 'mail-client $name --account <address> <id>...';

  @override
  Future<void> run() async {
    if (args.rest.isEmpty) {
      usageException('Give message ids from "mail-client list".');
    }
    final (_, backend) = await mailbox();
    show({place.name: await backend.move(args.rest, place)});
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
      )
      ..addMultiOption(
        'attach',
        splitCommas: false,
        valueHelp: 'file',
        help: 'A file to send along. Repeat it for more.',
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
    final files = [
      for (final path in args.multiOption('attach')) await readFile(path),
    ];
    final draft = Draft(
      to: recipients,
      cc: parseAddresses(args.option('cc') ?? ''),
      subject: subject,
      body: await console.readAll(),
      replyTo: parent?.replyTo,
      attachments: files,
    );
    if (draft.body.trim().isEmpty && files.isEmpty) {
      usageException('Pipe the text in.');
    }
    await backend.send(draft);
    show({
      'sent': draft.recipients,
      if (files.isNotEmpty) 'attachments': [for (final f in files) f.name],
    });
  }
}
