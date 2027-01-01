import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:mail_client/app/analysis_card.dart';
import 'package:mail_client/app/file_dialogs.dart';
import 'package:mail_client/app/file_view.dart';
import 'package:mail_client/app/folders.dart';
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
    required this.beside,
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

  /// Whether the list stays in view beside it; else it is a page of its own.
  final bool beside;

  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader> {
  late Future<MessageFiles> _message;
  final _previews = <int, Future<AttachedFile>>{};
  MessageFiles? _files;
  bool _busy = false;

  // Remembers the star of a message that has left the list.
  late MailSummary _line = widget.line;
  bool _details = false;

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
      keep: (source, fetch) => widget.model.picture(widget.line, source, fetch),
    );
  }

  void _retry() {
    setState(() {
      _message = _load();
    });
  }

  Future<void> _star({required bool on}) async {
    final screen = Navigator.of(context).context;
    setState(() => _line = _line.withStar(on: on));
    final problem = await widget.model.star([widget.line], on: on);
    if (problem == null) return;
    if (mounted) setState(() => _line = _line.withStar(on: !on));
    if (screen.mounted) showError(screen, problem);
  }

  Future<void> _save(MessageFiles files, int index) async {
    if (_busy) return;
    // Outlives the reader, which can be closed while the file comes.
    final screen = Navigator.of(context).context;
    setState(() => _busy = true);
    String? news;
    var failed = false;
    try {
      final file = await files.file(index);
      if (await saveFile(file)) news = 'Saved.';
    } on Object catch (error) {
      news = problemText(error);
      failed = true;
    }
    if (mounted) setState(() => _busy = false);
    if (news == null || !screen.mounted) return;
    failed ? showError(screen, news) : showToast(screen, news);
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
      final done = snapshot.connectionState == ConnectionState.done;
      final files = done ? snapshot.data : null;
      final message = files?.message;
      final body = files != null
          ? _mail(context, files)
          : Column(
              children: [
                _top(message),
                Expanded(
                  child: Center(
                    child: done
                        ? _problem(snapshot.error!)
                        : const AppProgress(),
                  ),
                ),
              ],
            );
      if (widget.beside) return body;
      return AppPage(name: 'Mail', actions: _actions(message), body: body);
    },
  );

  Widget _problem(Object error) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 12,
    children: [
      Text(problemText(error), textAlign: TextAlign.center),
      FilledButton(onPressed: _retry, child: const Text('Retry')),
    ],
  );

  // Who sent it, over the mail. Beside the list its buttons stand here too:
  // the page's own belong to the list.
  Widget _top(MailMessage? message) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
    child: Row(
      children: [
        Expanded(child: _sender(message)),
        if (widget.beside) ..._actions(message),
      ],
    ),
  );

  // [message] is null until it is there.
  List<Widget> _actions(MailMessage? message) {
    VoidCallback? once(void Function(MailMessage message) act) =>
        message == null ? null : () => act(message);
    final toAll = message == null ? null : replyDraft(message, all: true);
    return [
      // First, so that the others keep their place when it appears.
      if (toAll != null && toAll.cc.isNotEmpty)
        IconButton(
          onPressed: () => widget.onReply(toAll),
          tooltip: 'Everyone',
          icon: const Icon(Icons.reply_all),
        ),
      IconButton(
        onPressed: once((message) => widget.onReply(replyDraft(message))),
        tooltip: 'Reply',
        icon: const Icon(Icons.reply),
      ),
      for (final place in widget.model.folder.moves)
        IconButton(
          onPressed: once((_) => widget.onMove(place)),
          tooltip: place.action,
          icon: Icon(place.icon),
        ),
    ];
  }

  // Name and time above the address, because a name can lie. A tap shows the
  // rest.
  Widget _sender(MailMessage? message) {
    final line = message?.summary ?? widget.line;
    final files = message?.attachments.length ?? 0;
    return Tooltip(
      message: 'Details',
      child: AppTap(
        onTap: () => setState(() => _details = !_details),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              [
                line.from.label,
                shortDate(line.date, DateTime.now()),
                if (files == 1) '1 file' else if (files > 1) '$files files',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: AppTextSize.label, height: 1.2),
            ),
            if (line.from.name.isNotEmpty)
              Text(
                line.from.email,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: AppTextSize.caption,
                  fontWeight: FontWeight.normal,
                  height: 1.2,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _mail(BuildContext context, MessageFiles files) {
    // The page's buttons float over the mail; they must not cover its last
    // lines. Beside the list the Write button is over them.
    final end = widget.beside
        ? AppPage.room.bottom + kFloatingActionButtonMargin * 4
        : AppPage.room.bottom + MediaQuery.paddingOf(context).bottom;
    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: 8.0 + end),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.xs,
        children: [
          _top(files.message),
          _head(files),
          // From edge to edge: a design needs all the width there is.
          MessageBody(
            files: files,
            openLink: widget.openLink,
            onOpenFile: (index) => _show(files, index, FileKind.picture),
          ),
          _inset([
            if (files.rest.isNotEmpty) _buttons(files),
            if (_busy) const LinearProgressIndicator(),
            for (final (index, file) in files.rest)
              if (kindOf(file) case final kind? when file.size <= _mostUnasked)
                FilePreview(
                  name: safeFileName(file.name),
                  kind: kind,
                  file: _previews[index] ??= files.later(index),
                  onOpen: () => _show(files, index, kind),
                ),
          ]),
        ],
      ),
    );
  }

  // The subject with its keys, and what Claude says about the mail.
  Widget _head(MessageFiles files) {
    final subject = files.message.summary.subject;
    final analyst = widget.model.analyst;
    return ListenableBuilder(
      listenable: Listenable.merge([analyst]),
      builder: (context, _) {
        final reading = analyst?.of(widget.line);
        void ask() => unawaited(analyst!.read(widget.line, files));
        return _inset([
          Row(
            children: [
              Expanded(
                // Not a SelectableText: that is a text field of one line, a
                // target 20 px high.
                child: SelectionArea(
                  child: Text(
                    subject.isEmpty ? '(untitled)' : subject,
                    style: const TextStyle(
                      fontSize: AppTextSize.body,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                ),
              ),
              if (analyst != null)
                AppTip(
                  word: 'Claude',
                  child: IconButton(
                    onPressed: reading == null ? ask : null,
                    icon: const Icon(Icons.auto_awesome),
                  ),
                ),
              if (widget.model.folder.hasStars) _starButton(),
            ],
          ),
          if (_details) _people(files.message),
          if (reading != null)
            AnalysisCard(
              reading: reading,
              onRetry: ask,
              onClose: () => analyst!.close(widget.line),
            ),
        ]);
      },
    );
  }

  // The list beside it can change the star too.
  Widget _starButton() => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) {
      final Reader(:model) = widget;
      final MailSummary(:starred) = model.latest(_line);
      return StarButton(
        starred: starred,
        onPressed: () => _star(on: !starred),
        color: Theme.of(context).colorScheme.primary,
      );
    },
  );

  Widget _inset(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.xs,
      children: children,
    ),
  );

  Widget _people(MailMessage message) {
    final line = message.summary;
    return SelectionArea(
      child: Text(
        [
          'From: ${line.from}',
          'To: ${line.to.join(', ')}',
          if (message.cc.isNotEmpty) 'Cc: ${message.cc.join(', ')}',
          longDate(line.date),
        ].join('\n'),
        style: TextStyle(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontSize: AppTextSize.label,
          height: 1.25,
        ),
      ),
    );
  }

  // "Open" stays on the line of its "Save", so it is clear whose it is.
  Widget _buttons(MessageFiles files) => Wrap(
    spacing: AppSpacing.sm,
    children: [
      for (final (index, file) in files.rest)
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacing.sm,
          children: [
            Flexible(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : () => _save(files, index),
                icon: const Icon(Icons.attach_file),
                label: Text('Save ${safeFileName(file.name)}'),
              ),
            ),
            if (kindOf(file) case final kind?)
              OutlinedButton(
                onPressed: () => _show(files, index, kind),
                child: const Text('Open'),
              ),
          ],
        ),
    ],
  );
}
