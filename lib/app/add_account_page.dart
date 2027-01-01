import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:mail_client/app/mail_widgets.dart';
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
  bool _asking = false;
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
    // Nothing turns behind a question: now it is the user's turn.
    setState(() => _asking = true);
    final answer = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => switch (question) {
        CodeQuestion() => const _TextQuestion(
          title: 'Code',
          icon: Icons.pin,
          hidden: false,
        ),
        MailboxPasswordQuestion() => const _TextQuestion(
          title: 'Mailbox',
          icon: Icons.lock,
          hidden: true,
        ),
        PuzzleQuestion(:final page) => AlertDialog(
          icon: const Icon(Icons.extension),
          title: const Text('Puzzle'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            OutlinedButton.icon(
              onPressed: () => widget.openLink(page),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('Continue'),
            ),
          ],
        ),
      },
    );
    if (mounted) setState(() => _asking = false);
    return answer;
  }

  @override
  Widget build(BuildContext context) {
    final gmail = _kind == AccountKind.gmail;
    return AppPage(
      name: 'Account',
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            padding: const EdgeInsets.all(16) + backRoom(),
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
              if (gmail)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () => widget.openLink(appPasswordsPage),
                    icon: const Icon(Icons.open_in_new),
                    label: const Text('Code'),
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
                // Gmail takes no normal password here: the dots are the
                // shape of the 16 letters that Google hands out.
                decoration: InputDecoration(
                  labelText: gmail ? 'Code' : 'Password',
                  hintText: gmail ? '•••• •••• •••• ••••' : null,
                  floatingLabelBehavior: gmail
                      ? FloatingLabelBehavior.always
                      : null,
                  prefixIcon: Icon(gmail ? Icons.key : Icons.lock_outline),
                ),
              ),
              if (_problem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: AppCard(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(
                        Icons.error_outline,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      title: Text(problem),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _add,
                child: _busy && !_asking
                    ? const AppProgress.small(semanticsLabel: 'Signing in…')
                    : const Text('Add'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextQuestion extends StatefulWidget {
  const new({required this.title, required this.icon, required this.hidden});

  final IconData icon;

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
    icon: Icon(widget.icon),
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
