import 'package:design_system/design_system.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/core/dates.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

// No colour of its own, so it follows the row, also when the row is picked.
const _small = TextStyle(fontSize: AppTextSize.label);

/// The merged list of messages.
class MessageList extends StatelessWidget {
  /// Shows what [model] has on screen.
  const new({
    required this.model,
    required this.selected,
    required this.onOpen,
    required this.picked,
    required this.onPick,
    required this.onMove,
    super.key,
  });

  /// The messages and their state.
  final MailboxModel model;

  /// The message open beside the list, if any.
  final MailSummary? selected;

  /// Opens a message.
  final void Function(MailSummary line) onOpen;

  /// The [MailSummary.key] of each ticked message.
  final Set<(String, String)> picked;

  /// Ticks a message, or takes the tick away.
  final void Function(MailSummary line) onPick;

  /// Moves a swiped message away.
  final void Function(MailSummary line, Place place) onMove;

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
                  return _problem(problems[index]);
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

  Widget _problem(MapEntry<String, String> problem) => AppBanner(
    '${problem.key}\n${problem.value}',
    tone: AppPillTone.danger,
    icon: Icons.error_outline,
    action: OutlinedButton(
      onPressed: model.refresh,
      child: const Text('Try again'),
    ),
  );

  Widget _line(BuildContext context, MailSummary line) {
    final style = line.unread
        ? const TextStyle(fontWeight: FontWeight.bold)
        : null;
    final who = model.folder == Folder.inbox
        ? line.from.label
        : 'To: ${line.to.map((address) => address.label).join(', ')}';
    final tile = ListTile(
      contentPadding: const EdgeInsets.only(left: 4, right: 16),
      horizontalTitleGap: 4,
      leading: Checkbox(
        value: picked.contains(line.key),
        onChanged: (_) => onPick(line),
        semanticLabel: 'Select ${line.subject}',
      ),
      selected: selected?.key == line.key,
      onTap: () => picked.isEmpty ? onOpen(line) : onPick(line),
      onLongPress: () => onPick(line),
      title: Row(
        spacing: 8,
        children: [
          Expanded(
            child: Text(who, style: style, overflow: TextOverflow.ellipsis),
          ),
          Text(shortDate(line.date, DateTime.now()), style: _small),
          // Bold alone does not show when the whole phone is set to bold.
          SizedBox(
            width: 10,
            child: line.unread
                ? Icon(
                    Icons.circle,
                    size: 10,
                    // A picked row is filled gold itself.
                    color: selected?.key == line.key
                        ? null
                        : Theme.of(context).colorScheme.primary,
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
            Text(line.account, style: _small, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
    final colors = Theme.of(context).colorScheme;
    return Dismissible(
      key: ValueKey(line.key),
      direction: model.folder == Folder.inbox
          ? DismissDirection.horizontal
          : DismissDirection.endToStart,
      background: Container(
        color: colors.primaryContainer,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.all(20),
        child: Icon(Icons.archive, color: colors.onPrimaryContainer),
      ),
      secondaryBackground: Container(
        color: colors.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.all(20),
        child: Icon(Icons.delete, color: colors.onErrorContainer),
      ),
      // The model takes the line off the list. It may come back on a failure,
      // which a dismissed widget does not allow.
      confirmDismiss: (direction) async {
        onMove(
          line,
          direction == DismissDirection.startToEnd
              ? Place.archive
              : Place.trash,
        );
        return false;
      },
      child: tile,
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
