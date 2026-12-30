import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:mail_client/app/folders.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

/// Folders and accounts, in a menu that opens from the top bar.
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

  void _show(Folder folder, String? only) {
    onShow();
    unawaited(model.show(folder, only: only));
  }

  Future<void> _remove(BuildContext context, String email) async {
    final waits = model.waiting.any((change) => change.account == email);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove $email?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppSpacing.sm,
          children: [
            const Row(
              spacing: AppSpacing.sm,
              children: [
                Icon(
                  Icons.cloud_done_outlined,
                  semanticLabel: 'Its mail stays on the server.',
                ),
                Text('Kept'),
              ],
            ),
            if (waits)
              Row(
                spacing: AppSpacing.sm,
                children: [
                  const Icon(
                    Icons.delete_outline,
                    semanticLabel: 'What still waits for a connection is lost.',
                  ),
                  Text(
                    'Unsynced: '
                    '${model.waiting.where((c) => c.account == email).length}',
                  ),
                ],
              ),
          ],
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
    onShow();
    await model.remove(email);
  }

  Widget _entry(
    String title,
    IconData icon, {
    required bool isShown,
    required VoidCallback onPressed,
  }) => Semantics(
    selected: isShown,
    child: MenuItemButton(
      leadingIcon: Icon(icon),
      trailingIcon: isShown ? const Icon(Icons.check) : null,
      onPressed: onPressed,
      child: Text(title, overflow: TextOverflow.ellipsis),
    ),
  );

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: [
      for (final folder in Folder.values)
        _entry(
          folder.title,
          folder.icon,
          isShown: model.folder == folder,
          onPressed: () => _show(folder, model.only),
        ),
      const Divider(),
      _entry(
        'All',
        Icons.all_inbox,
        isShown: model.only == null,
        onPressed: () => _show(model.folder, null),
      ),
      for (final account in model.accounts)
        Row(
          children: [
            Expanded(
              child: _entry(
                account.email,
                Icons.account_circle,
                isShown: model.only == account.email,
                onPressed: () => _show(model.folder, account.email),
              ),
            ),
            if (onAdd != null)
              Builder(
                builder: (inMenu) => IconButton(
                  onPressed: () {
                    MenuController.maybeOf(inMenu)?.close();
                    unawaited(_remove(context, account.email));
                  },
                  tooltip: 'Remove ${account.email}',
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
          ],
        ),
      if (onAdd case final add?)
        MenuItemButton(
          leadingIcon: const Icon(Icons.add),
          onPressed: add,
          child: const Text('Add'),
        ),
    ],
    builder: (context, menu, _) => IconButton(
      onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      tooltip: 'Menu',
      icon: const Icon(Icons.menu),
    ),
  );
}
