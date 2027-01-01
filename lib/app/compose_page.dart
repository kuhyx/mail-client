import 'package:design_system/design_system.dart';
import 'package:flutter/services.dart';
import 'package:mail_client/app/file_dialogs.dart';
import 'package:mail_client/app/mail_widgets.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/services.dart';
import 'package:material_ui/material_ui.dart';

/// Writes and sends one message.
class ComposePage extends StatefulWidget {
  /// Starts from [start], sending from the account [from].
  const new({
    required this.model,
    required this.from,
    this.start = const Draft(to: [], subject: '', body: ''),
    this.unsent = false,
    super.key,
  });

  /// Sends the message.
  final MailboxModel model;

  /// The address of the sending account.
  final String from;

  /// What the fields hold at first.
  final Draft start;

  /// Whether [start] is the user's own mail, which must not get lost.
  final bool unsent;

  @override
  State<ComposePage> createState() => _ComposePageState();
}

class _ComposePageState extends State<ComposePage> {
  late String _from = widget.from;
  late final TextEditingController _to = _field(widget.start.to.join(', '));
  late final TextEditingController _cc = _field(widget.start.cc.join(', '));
  late final TextEditingController _subject = _field(widget.start.subject);
  late final TextEditingController _body = _field(widget.start.body);
  late final List<AttachedFile> _files = [...widget.start.attachments];
  bool _attaching = false;
  bool _sending = false;
  late bool _changed = widget.unsent;
  String? _problem;

  /// What is wrong with a field of addresses.
  final _wrong = <TextEditingController, String>{};

  // Answers start above the quoted text.
  TextEditingController _field(String text) => TextEditingController.fromValue(
    TextEditingValue(
      text: text,
      selection: const TextSelection.collapsed(offset: 0),
    ),
  );

  @override
  void dispose() {
    for (final field in [_to, _cc, _subject, _body]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _send() async {
    // A file still being read would be left behind.
    if (_sending || _attaching) return;
    final navigator = Navigator.of(context);
    // Outlives this page, to say that the mail is gone.
    final screen = navigator.context;
    setState(() {
      _sending = true;
      _problem = null;
      _wrong.clear();
    });
    final to = _addresses(_to, needed: true);
    final cc = _addresses(_cc);
    if (to == null || cc == null) {
      setState(() => _sending = false);
      return;
    }
    try {
      final sent = await widget.model.send(
        _from,
        Draft(
          to: to,
          cc: cc,
          subject: _subject.text.trim(),
          body: _body.text,
          replyTo: widget.start.replyTo,
          attachments: _files,
        ),
      );
      navigator.pop();
      if (!screen.mounted) return;
      showToast(screen, sent ? 'Sent' : 'Queued');
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _problem = problemText(error);
      });
    }
  }

  /// The addresses in [field], or null with the fault said at the field.
  List<Address>? _addresses(
    TextEditingController field, {
    bool needed = false,
  }) {
    try {
      final found = parseAddresses(field.text);
      if (needed && found.isEmpty) throw const MailException('Recipient?');
      return found;
    } on MailException catch (error) {
      _wrong[field] = problemText(error);
      return null;
    }
  }

  Future<void> _attach() async {
    setState(() => _attaching = true);
    var files = const <AttachedFile>[];
    String? problem;
    try {
      files = await pickFiles();
    } on Object catch (error) {
      problem = problemText(error);
    }
    if (!mounted) return;
    setState(() {
      _attaching = false;
      _problem = problem;
      _files.addAll(files);
      _changed = _changed || files.isNotEmpty;
    });
  }

  Future<void> _confirmLeave() async {
    final navigator = Navigator.of(context);
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.delete_outline),
        title: Text(
          _subject.text.trim().isEmpty
              ? 'Discard?'
              : 'Discard: ${_subject.text.trim()}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep'),
          ),
          FilledButton(
            style: AppButton.filled(AppButtonTone.danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (leave == true) navigator.pop();
  }

  void _edited(String _) {
    if (!_changed) setState(() => _changed = true);
  }

  Widget _line(String label, TextEditingController field) => TextField(
    controller: field,
    onChanged: _edited,
    enabled: !_sending,
    decoration: InputDecoration(labelText: label, errorText: _wrong[field]),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_changed && !_sending,
    onPopInvokedWithResult: (left, _) async {
      if (!left && !_sending) await _confirmLeave();
    },
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _send,
      },
      child: AppPage(
        name: 'New',
        // Over the keyboard: the form is sent from wherever it is typed in.
        bottomNavigationBar: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: FilledButton(
                onPressed: _sending || _attaching ? null : _send,
                child: Text(_sending ? 'Sending…' : 'Send'),
              ),
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(AppSpacing.md) + backRoom(),
          children: [
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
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
            AppMenuField<String>(
              initialValue: _from,
              tooltip: 'From',
              showsLabel: true,
              // An answer belongs to the mailbox that holds the original.
              onChanged: _sending || widget.start.replyTo != null
                  ? null
                  : (value) => setState(() => _from = value!),
              items: [
                for (final account in widget.model.accounts)
                  DropdownMenuItem(
                    value: account.email,
                    child: Text(account.email),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            _line('To', _to),
            const SizedBox(height: AppSpacing.sm),
            _line('Cc', _cc),
            const SizedBox(height: AppSpacing.sm),
            _line('Subject', _subject),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  onPressed: _sending || _attaching ? null : _attach,
                  tooltip: 'Attach',
                  icon: const Icon(Icons.attach_file),
                ),
                for (final file in _files)
                  InputChip(
                    label: Text(file.name),
                    onDeleted: _sending
                        ? null
                        : () => setState(() => _files.remove(file)),
                    deleteButtonTooltipMessage: 'Remove ${file.name}',
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('body'),
              controller: _body,
              onChanged: _edited,
              enabled: !_sending,
              minLines: 12,
              maxLines: null,
              autofocus: widget.start.replyTo != null,
              decoration: const InputDecoration(hintText: 'Message'),
            ),
          ],
        ),
      ),
    ),
  );
}
