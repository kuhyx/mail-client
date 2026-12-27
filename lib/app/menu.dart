import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

/// Folders and accounts.
class Menu extends StatelessWidget {
  /// Changes what [model] has on screen.
  const new({
    required this.model,
    required this.onAdd,
    required this.onShow,
    super.key,
  });

  /// The accounts and what is on screen.
  final MailboxModel model;

  /// Starts adding an account; null when the accounts are fixed.
  final VoidCallback? onAdd;

  /// Called when something else goes on screen.
  final VoidCallback onShow;

  void _show(BuildContext context, Folder folder, String? only) {
    Navigator.pop(context);
    onShow();
    unawaited(model.show(folder, only: only));
  }

  Future<void> _remove(BuildContext context, String email) async {
    final navigator = Navigator.of(context);
    final waits = model.waiting.any((change) => change.account == email);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove $email?'),
        content: Text(
          'Its mail stays on the server.'
          '${waits ? ' What still waits for a connection is lost.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: AppButton.filled(AppButtonTone.danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    navigator.pop();
    onShow();
    await model.remove(email);
  }

  @override
  Widget build(BuildContext context) => Drawer(
    child: SafeArea(
      child: ListView(
        children: [
          for (final (folder, name, icon) in const [
            (Folder.inbox, 'Inbox', Icons.inbox),
            (Folder.sent, 'Sent', Icons.send),
          ])
            ListTile(
              leading: Icon(icon),
              title: Text(name),
              selected: model.folder == folder,
              onTap: () => _show(context, folder, model.only),
            ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.all_inbox),
            title: const Text('All accounts'),
            selected: model.only == null,
            onTap: () => _show(context, model.folder, null),
          ),
          for (final account in model.accounts)
            ListTile(
              leading: const Icon(Icons.account_circle),
              title: Text(account.email, overflow: TextOverflow.ellipsis),
              selected: model.only == account.email,
              onTap: () => _show(context, model.folder, account.email),
              trailing: onAdd == null
                  ? null
                  : IconButton(
                      onPressed: () => _remove(context, account.email),
                      tooltip: 'Remove ${account.email}',
                      icon: const Icon(Icons.delete_outline),
                    ),
            ),
          if (onAdd case final add?)
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Add account'),
              onTap: () {
                Navigator.pop(context);
                add();
              },
            ),
        ],
      ),
    ),
  );
}
