import 'package:design_system/design_system.dart';
import 'package:mail_client/app/compose_page.dart';
import 'package:mail_client/app/folders.dart';
import 'package:mail_client/app/mail_widgets.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/core/changes.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

/// What the user did and the servers do not know yet.
class WaitingPage extends StatelessWidget {
  /// Shows what waits in [model].
  const new({required this.model, super.key});

  /// Holds the changes.
  final MailboxModel model;

  @override
  Widget build(BuildContext context) => AppPage(
    name: 'Waiting',
    body: ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final waiting = model.waiting;
        if (waiting.isEmpty) {
          return const Center(child: Text('Empty'));
        }
        return ListView(
          padding:
              backRoom() +
              EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          children: [for (final change in waiting) _row(context, change)],
        );
      },
    ),
  );

  Widget _row(BuildContext context, Change change) {
    final problem = change.problem;
    return ListTile(
      title: Text(_what(change)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_which(change)),
          if (problem == null)
            const Text('Queued')
          else
            Text(
              problem,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => _cancel(context, change),
                child: Text(change is SendChange ? 'Edit' : 'Cancel'),
              ),
              if (problem != null)
                TextButton(
                  onPressed: () => model.insist(change),
                  child: const Text('Retry'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _what(Change change) => switch (change) {
    MoveChange(place: Place.trash) => 'Delete',
    MoveChange(:final place) => place.action,
    StarChange(:final on) => on ? 'Star' : 'Unstar',
    _ => 'Send',
  };

  static String _which(Change change) => [
    if (change case MoveChange(:final lines) || StarChange(:final lines))
      for (final line in lines) line.subject,
    if (change is SendChange) ...[
      change.draft.subject,
      'To: ${change.draft.recipients.join(', ')}',
    ],
  ].join('\n');

  // A mail is not thrown away: it opens again, as it was written.
  Future<void> _cancel(BuildContext context, Change change) async {
    final navigator = Navigator.of(context);
    final stopped = await model.cancel(change);
    if (!stopped) {
      if (context.mounted) showToast(context, 'Done');
    } else if (change is SendChange) {
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => ComposePage(
            model: model,
            from: change.account,
            start: change.draft,
            unsent: true,
          ),
        ),
      );
    }
  }
}
