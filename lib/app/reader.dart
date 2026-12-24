import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:mail_client/app/file_dialogs.dart';
import 'package:mail_client/app/file_view.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/app/message_body.dart';
import 'package:mail_client/app/message_files.dart';
import 'package:mail_client/core/dates.dart';
import 'package:mail_client/core/file_kind.dart';
import 'package:mail_client/core/file_names.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/reply.dart';
import 'package:mail_client/core/services.dart';
import 'package:material_ui/material_ui.dart';

// Larger files wait until the user asks for them.
const _mostUnasked = 10000000;

/// One message.
class Reader extends StatefulWidget {
  /// Fetches the message behind [line].
  const new({
    required this.model,
    required this.line,
    required this.openLink,
    required this.onReply,
    required this.onMove,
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

  /// Moves this message away.
  final void Function(Place place) onMove;

  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader> {
  late Future<MessageFiles> _message;
  final _previews = <int, Future<AttachedFile>>{};
  MessageFiles? _files;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _message = _load();
  }

  @override
  void dispose() {
    _files?.close();
    super.dispose();
  }

  Future<MessageFiles> _load() async {
    final message = await widget.model.open(widget.line);
    return _files = MessageFiles(
      message,
      (index) => widget.model.attachment(widget.line, index),
    );
  }

  void _retry() {
    setState(() {
      _message = _load();
    });
  }

  Future<void> _save(MessageFiles files, int index) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    String? news;
    try {
      final file = await files.file(index);
      if (await saveFile(file)) news = 'Saved.';
    } on Object catch (error) {
      news = problemText(error);
    }
    if (mounted) setState(() => _busy = false);
    if (news != null) messenger.showSnackBar(SnackBar(content: Text(news)));
  }

  void _show(MessageFiles files, int index, FileKind kind) {
    final page = FilePage(
      name: safeFileName(files.message.attachments[index].name),
      kind: kind,
      file: files.file(index),
      onSave: () => unawaited(_save(files, index)),
    );
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _message,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      final files = snapshot.data;
      if (files == null) {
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
            _header(context, files),
            const Divider(height: 1),
            MessageBody(
              files: files,
              openLink: widget.openLink,
              onOpenFile: (index) => _show(files, index, FileKind.picture),
            ),
            for (final (index, file) in files.rest)
              if (kindOf(file) case final kind? when file.size <= _mostUnasked)
                FilePreview(
                  name: safeFileName(file.name),
                  kind: kind,
                  file: _previews[index] ??= files.later(index),
                  onOpen: () => _show(files, index, kind),
                ),
          ],
        ),
      );
    },
  );

  Widget _header(BuildContext context, MessageFiles files) {
    final message = files.message;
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
        for (final (index, file) in files.rest)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                style: AppButton.small,
                onPressed: _busy ? null : () => _save(files, index),
                icon: const Icon(Icons.attach_file),
                label: Text('Save ${safeFileName(file.name)}'),
              ),
              if (kindOf(file) case final kind?)
                OutlinedButton(
                  style: AppButton.small,
                  onPressed: () => _show(files, index, kind),
                  child: const Text('Open'),
                ),
            ],
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: () => widget.onReply(replyDraft(message)),
              icon: const Icon(Icons.reply),
              label: const Text('Reply'),
            ),
            if (toAll.cc.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () => widget.onReply(toAll),
                icon: const Icon(Icons.reply_all),
                label: const Text('Reply all'),
              ),
            if (widget.model.folder == Folder.inbox)
              OutlinedButton.icon(
                onPressed: () => widget.onMove(Place.archive),
                icon: const Icon(Icons.archive_outlined),
                label: const Text('Archive'),
              ),
            OutlinedButton.icon(
              onPressed: () => widget.onMove(Place.trash),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
      ],
    );
  }
}
