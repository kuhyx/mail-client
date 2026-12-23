import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/core/body_text.dart';
import 'package:mail_client/core/dates.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/reply.dart';
import 'package:mail_client/core/services.dart';
import 'package:material_ui/material_ui.dart';

/// Opens a page outside the app; false when nothing can.
typedef OpenLink = Future<bool> Function(Uri link);

/// One message.
class Reader extends StatefulWidget {
  /// Fetches the message behind [line].
  const new({
    required this.model,
    required this.line,
    required this.openLink,
    required this.onReply,
    super.key,
  });

  /// Where the message comes from.
  final MailboxModel model;

  /// The list line of the message.
  final MailSummary line;

  /// Opens links.
  final OpenLink openLink;

  /// Starts an answer.
  final void Function(Draft draft) onReply;

  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader> {
  late Future<MailMessage> _message;

  @override
  void initState() {
    super.initState();
    _message = widget.model.open(widget.line);
  }

  void _retry() {
    setState(() {
      _message = widget.model.open(widget.line);
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _message,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final message = snapshot.data;
      if (message == null) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Text(problemText(snapshot.error!), textAlign: TextAlign.center),
              FilledButton(onPressed: _retry, child: const Text('Try again')),
            ],
          ),
        );
      }
      return SingleChildScrollView(
        // Room at the end, so the Write button never covers the last lines.
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            _header(context, message),
            const Divider(height: 1),
            MessageBody(message: message, openLink: widget.openLink),
          ],
        ),
      );
    },
  );

  Widget _header(BuildContext context, MailMessage message) {
    final line = message.summary;
    final toAll = replyDraft(message, all: true);
    String join(List<Address> list) => list.join(', ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        SelectableText(
          line.subject.isEmpty ? '(no subject)' : line.subject,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        SelectableText('From: ${line.from}'),
        SelectableText('To: ${join(line.to)}'),
        if (message.cc.isNotEmpty) SelectableText('Cc: ${join(message.cc)}'),
        Text(longDate(line.date)),
        for (final name in message.attachments)
          Text('📎 $name (open it in webmail)'),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: () => widget.onReply(replyDraft(message)),
              icon: const Icon(Icons.reply),
              label: const Text('Reply'),
            ),
            if (toAll.cc.isNotEmpty)
              TextButton.icon(
                onPressed: () => widget.onReply(toAll),
                icon: const Icon(Icons.reply_all),
                label: const Text('Reply all'),
              ),
          ],
        ),
      ],
    );
  }
}

/// The text of a message, with links that show where they lead.
class MessageBody extends StatefulWidget {
  /// Shows the body of [message].
  const new({required this.message, required this.openLink, super.key});

  /// The message.
  final MailMessage message;

  /// Opens links.
  final OpenLink openLink;

  @override
  State<MessageBody> createState() => _MessageBodyState();
}

class _MessageBodyState extends State<MessageBody> {
  late final List<(TextPart, TapGestureRecognizer?)> _parts;

  @override
  void initState() {
    super.initState();
    _parts = [
      for (final part in bodyParts(widget.message))
        (
          part,
          part.link == null
              ? null
              : (TapGestureRecognizer()
                  ..onTap = () => unawaited(_open(part.link!))),
        ),
    ];
  }

  @override
  void dispose() {
    for (final (_, recognizer) in _parts) {
      recognizer?.dispose();
    }
    super.dispose();
  }

  // The label of a link can lie, so the real address is shown first.
  Future<void> _open(Uri link) async {
    final messenger = ScaffoldMessenger.of(context);
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Open this link?'),
        content: SelectableText('$link'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open'),
          ),
        ],
      ),
    );
    if (go != true || await widget.openLink(link)) return;
    messenger.showSnackBar(
      const SnackBar(content: Text('No app on this device opens this link.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    if (_parts.isEmpty) return const Text('(empty message)');
    return SelectableText.rich(
      TextSpan(
        children: [
          for (final (part, recognizer) in _parts)
            TextSpan(
              text: part.text,
              recognizer: recognizer,
              style: recognizer == null
                  ? null
                  : TextStyle(
                      color: color,
                      decoration: TextDecoration.underline,
                    ),
            ),
        ],
      ),
    );
  }
}
