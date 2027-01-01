import 'package:design_system/design_system.dart';
import 'package:mail_client/app/folders.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/app/waiting_page.dart';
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
    required this.onStar,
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

  /// Gives a message a star, or takes it away.
  final void Function(MailSummary line) onStar;

  @override
  Widget build(BuildContext context) {
    final lines = model.messages;
    final banners = [
      _title(),
      ?_connection(context),
      for (final problem in model.problems.entries) _problem(context, problem),
    ];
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
              // Under the last row: the Write button over the page's own.
              padding: EdgeInsets.only(
                bottom: AppPage.room.bottom + kFloatingActionButtonMargin * 4,
              ),
              itemCount: banners.length + lines.length + 1,
              itemBuilder: (context, index) {
                if (index < banners.length) return banners[index];
                final at = index - banners.length;
                return at < lines.length
                    // Its own context: the one of the list keeps the colours
                    // of the theme before a change.
                    ? Builder(builder: (context) => _line(context, lines[at]))
                    : _end(lines.isEmpty && banners.length == 1);
              },
            ),
          ),
        ),
      ],
    );
  }

  // What is on screen, or how much of it is picked.
  Widget _title() {
    final count = model.messages.where((l) => picked.contains(l.key)).length;
    final only = model.only;
    final title = model.folder.title;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Text(
        count > 0 ? '$count' : [title, ?only].join(' · '),
        semanticsLabel: count > 0 ? '$count selected' : null,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    );
  }

  // Says that the list may be old, and what the servers do not know yet.
  Widget? _connection(BuildContext context) {
    final waiting = model.waiting;
    final refused = waiting.where((change) => change.problem != null).length;
    if (!model.offline && waiting.isEmpty) return null;
    return AppCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(
          model.offline ? Icons.cloud_off : Icons.error_outline,
          color: refused > 0 ? Theme.of(context).colorScheme.error : null,
        ),
        title: Text(
          [
            if (model.offline) 'Offline',
            if (waiting.length > refused) 'Queued: ${waiting.length - refused}',
            if (refused > 0) 'Failed: $refused',
          ].join('\n'),
        ),
        trailing: waiting.isEmpty
            ? null
            : OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => WaitingPage(model: model),
                  ),
                ),
                child: const Text('Show'),
              ),
      ),
    );
  }

  Widget _problem(BuildContext context, MapEntry<String, String> problem) =>
      AppCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: Icon(
            Icons.error_outline,
            color: Theme.of(context).colorScheme.error,
          ),
          title: Text('${problem.key}\n${problem.value}'),
          trailing: OutlinedButton(
            onPressed: model.refresh,
            child: const Text('Retry'),
          ),
        ),
      );

  Widget _line(BuildContext context, MailSummary line) {
    final style = line.unread
        ? const TextStyle(fontWeight: FontWeight.bold)
        : null;
    final who = model.folder == Folder.sent
        ? 'To: ${line.to.map((address) => address.label).join(', ')}'
        : line.from.label;
    // A picked row is filled gold itself.
    final accent = selected?.key == line.key
        ? null
        : Theme.of(context).colorScheme.primary;
    final tile = ListTile(
      contentPadding: EdgeInsets.only(
        left: 4,
        right: model.folder.hasStars ? 4 : 16,
      ),
      horizontalTitleGap: 4,
      leading: Checkbox(
        value: picked.contains(line.key),
        onChanged: (_) => onPick(line),
        semanticLabel: 'Select ${line.subject}',
      ),
      selected: selected?.key == line.key,
      onTap: () => picked.isEmpty ? onOpen(line) : onPick(line),
      onLongPress: () => onPick(line),
      title: LayoutBuilder(
        builder: (_, space) => Row(
          spacing: 8,
          children: [
            Expanded(
              child: Text(who, style: style, overflow: TextOverflow.ellipsis),
            ),
            // With large text, a date of last year is wider than a phone's row.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: space.maxWidth / 2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  shortDate(line.date, DateTime.now()),
                  style: _small,
                ),
              ),
            ),
            // Bold alone does not show when the whole phone is set to bold.
            SizedBox(
              width: 10,
              child: line.unread
                  ? Icon(
                      Icons.circle,
                      size: 10,
                      color: accent,
                      semanticLabel: 'Unread',
                    )
                  : null,
            ),
          ],
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            line.subject.isEmpty ? '(untitled)' : line.subject,
            style: style,
            overflow: TextOverflow.ellipsis,
          ),
          if (model.only == null && model.accounts.length > 1)
            Text(line.account, style: _small, overflow: TextOverflow.ellipsis),
        ],
      ),
      trailing: model.folder.hasStars
          ? StarButton(
              starred: line.starred,
              onPressed: () => onStar(line),
              color: accent,
            )
          : null,
    );
    final colors = Theme.of(context).colorScheme;
    // Among the starred, a swipe could mean the star or the message.
    final moves = model.folder == Folder.starred
        ? const <Place>[]
        : model.folder.moves;
    final right = moves.where((place) => place != Place.trash).firstOrNull;
    return Dismissible(
      key: ValueKey(line.key),
      direction: switch ((right != null, moves.contains(Place.trash))) {
        (true, true) => DismissDirection.horizontal,
        (true, false) => DismissDirection.startToEnd,
        (false, true) => DismissDirection.endToStart,
        (false, false) => DismissDirection.none,
      },
      background: Container(
        color: colors.primaryContainer,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.all(20),
        child: Icon(right?.icon, color: colors.onPrimaryContainer),
      ),
      secondaryBackground: Container(
        color: colors.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.all(20),
        child: Icon(Place.trash.icon, color: colors.onErrorContainer),
      ),
      // The model takes the line off the list. It may come back on a failure,
      // which a dismissed widget does not allow.
      confirmDismiss: (direction) async {
        onMove(
          line,
          direction == DismissDirection.startToEnd ? right! : Place.trash,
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
              child: const Text('Older'),
            )
          : Text(empty && !model.loading ? 'Empty' : ''),
    ),
  );
}
