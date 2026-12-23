import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/core/dates.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

/// The merged list of messages.
class MessageList extends StatelessWidget {
  /// Shows what [model] has on screen.
  const new({
    required this.model,
    required this.selected,
    required this.onOpen,
    super.key,
  });

  /// The messages and their state.
  final MailboxModel model;

  /// The message open beside the list, if any.
  final MailSummary? selected;

  /// Opens a message.
  final void Function(MailSummary line) onOpen;

  @override
  Widget build(BuildContext context) {
    final lines = model.messages;
    final problems = model.problems.entries.toList();
    return Column(
      children: [
        // Keeps its height, so the list does not jump.
        SizedBox(
          height: 4,
          child: model.loading ? const LinearProgressIndicator() : null,
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: model.refresh,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 88),
              itemCount: problems.length + lines.length + 1,
              itemBuilder: (context, index) {
                if (index < problems.length) {
                  return _problem(context, problems[index]);
                }
                final at = index - problems.length;
                return at < lines.length
                    ? _line(context, lines[at])
                    : _end(lines.isEmpty && problems.isEmpty);
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _problem(BuildContext context, MapEntry<String, String> problem) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      tileColor: colors.errorContainer,
      textColor: colors.onErrorContainer,
      title: Text(problem.key),
      subtitle: Text(problem.value),
      trailing: TextButton(
        onPressed: model.refresh,
        child: const Text('Try again'),
      ),
    );
  }

  Widget _line(BuildContext context, MailSummary line) {
    final style = line.unread
        ? const TextStyle(fontWeight: FontWeight.bold)
        : null;
    final who = model.folder == Folder.inbox
        ? line.from.label
        : 'To: ${line.to.map((address) => address.label).join(', ')}';
    return ListTile(
      key: ValueKey((line.account, line.id)),
      selected: selected?.account == line.account && selected?.id == line.id,
      onTap: () => onOpen(line),
      title: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Text(who, style: style, overflow: TextOverflow.ellipsis),
          ),
          Text(
            shortDate(line.date, DateTime.now()),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          // Bold alone does not show when the whole phone is set to bold.
          SizedBox(
            width: 10,
            child: line.unread
                ? Icon(
                    Icons.circle,
                    size: 10,
                    color: Theme.of(context).colorScheme.primary,
                    semanticLabel: 'Unread',
                  )
                : null,
          ),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            line.subject.isEmpty ? '(no subject)' : line.subject,
            style: style,
            overflow: TextOverflow.ellipsis,
          ),
          if (model.only == null && model.accounts.length > 1)
            Text(
              line.account,
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }

  Widget _end(bool empty) => Padding(
    padding: const EdgeInsets.all(16),
    child: Center(
      child: model.hasMore
          ? OutlinedButton(
              onPressed: model.loading ? null : model.more,
              child: const Text('Load older messages'),
            )
          : Text(empty && !model.loading ? 'No messages.' : ''),
    ),
  );
}
