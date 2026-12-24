import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:mail_client/app/message_body.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/services.dart';
import 'package:mail_client/proton/proton_login.dart';
import 'package:material_ui/material_ui.dart';

/// Where Google hands out app passwords.
final Uri appPasswordsPage = Uri.https('myaccount.google.com', '/apppasswords');

/// Asks for an address and a password.
class AddAccountPage extends StatefulWidget {
  /// Checks and stores the account through [services].
  const new({
    required this.services,
    required this.openLink,
    required this.onAdded,
    super.key,
  });

  /// Signs in and stores.
  final Services services;

  /// Opens help pages and Proton's puzzle.
  final OpenLink openLink;

  /// Gets the stored account, even when the page was left in the meantime.
  final Future<void> Function(Account account) onAdded;

  @override
  State<AddAccountPage> createState() => _AddAccountPageState();
}

class _AddAccountPageState extends State<AddAccountPage> {
  AccountKind _kind = AccountKind.gmail;
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_busy) return;
    final navigator = Navigator.of(context);
    final onAdded = widget.onAdded;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final account = await widget.services.addAccount(
        kind: _kind,
        email: _email.text,
        password: _password.text,
        ask: _ask,
      );
      unawaited(onAdded(account));
      if (mounted) navigator.pop();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = problemText(error);
      });
    }
  }

  Future<String?> _ask(ProtonQuestion question) async {
    if (!mounted) return null;
    return await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => switch (question) {
        CodeQuestion() => const _TextQuestion(
          title: 'Code from your authenticator app',
          hidden: false,
        ),
        MailboxPasswordQuestion() => const _TextQuestion(
          title: 'Mailbox password',
          hidden: true,
        ),
        PuzzleQuestion(:final page) => AlertDialog(
          title: const Text('Proton wants to see a human'),
          content: const Text(
            'Open the puzzle in the browser and solve it. Then come back and '
            'press Continue.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            OutlinedButton(
              onPressed: () => widget.openLink(page),
              child: const Text('Open puzzle'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('Continue'),
            ),
          ],
        ),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final gmail = _kind == AccountKind.gmail;
    return Scaffold(
      appBar: AppBar(title: const Text('Add account')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SegmentedButton<AccountKind>(
                segments: const [
                  ButtonSegment(value: AccountKind.gmail, label: Text('Gmail')),
                  ButtonSegment(
                    value: AccountKind.proton,
                    label: Text('Proton'),
                  ),
                ],
                selected: {_kind},
                onSelectionChanged: _busy
                    ? null
                    : (kinds) => setState(() => _kind = kinds.single),
              ),
              const SizedBox(height: 16),
              Text(
                gmail
                    ? 'Gmail lets apps in with an app password: 16 letters '
                          'that Google makes for you. It needs 2-Step '
                          'Verification to be on.'
                    : 'Use your normal Proton password. It is not stored; only '
                          'the session and the key to your mail are.',
              ),
              const SizedBox(height: AppSpacing.sm),
              if (gmail)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: () => widget.openLink(appPasswordsPage),
                    child: const Text('Make an app password'),
                  ),
                ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                controller: _email,
                enabled: !_busy,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Address'),
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                onSubmitted: (_) => _add(),
                decoration: InputDecoration(
                  labelText: gmail ? 'App password' : 'Password',
                ),
              ),
              if (_problem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: AppBanner(
                    problem,
                    tone: AppPillTone.danger,
                    icon: Icons.error_outline,
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _add,
                child: Text(_busy ? 'Signing in…' : 'Add'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextQuestion extends StatefulWidget {
  const new({required this.title, required this.hidden});

  final String title;
  final bool hidden;

  @override
  State<_TextQuestion> createState() => _TextQuestionState();
}

class _TextQuestionState extends State<_TextQuestion> {
  final _answer = TextEditingController();

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _answer.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _answer,
      autofocus: true,
      obscureText: widget.hidden,
      onSubmitted: (_) => _done(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Continue')),
    ],
  );
}
