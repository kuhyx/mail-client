import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

/// How the app shows a folder.
extension FolderLook on Folder {
  /// Its name on screen.
  String get title => switch (this) {
    Folder.inbox => 'Inbox',
    Folder.starred => 'Starred',
    Folder.sent => 'Sent',
    Folder.archive => 'Archive',
    Folder.spam => 'Spam',
    Folder.trash => 'Trash',
  };

  /// Its picture in the menu.
  IconData get icon => switch (this) {
    Folder.inbox => Icons.inbox,
    Folder.starred => Icons.star,
    Folder.sent => Icons.send,
    Folder.archive => Icons.archive,
    Folder.spam => Icons.report,
    Folder.trash => Icons.delete,
  };

  /// Where its messages can go, the most final place last.
  List<Place> get moves => switch (this) {
    Folder.inbox => const [Place.archive, Place.trash],
    Folder.starred || Folder.sent => const [Place.trash],
    Folder.archive || Folder.spam => const [Place.inbox, Place.trash],
    Folder.trash => const [Place.inbox],
  };

  /// Whether its messages can have a star. The services hide those of spam and
  /// removed mail.
  bool get hasStars => this != Folder.spam && this != Folder.trash;
}

/// How the app shows a place that messages can go to.
extension PlaceLook on Place {
  /// What a button says that moves a message there. To the places without a
  /// name messages only go back.
  String get action => switch (this) {
    Place.inbox => 'Move to inbox',
    Place.archive => 'Archive',
    Place.trash => 'Delete',
    Place.sent || Place.spam => 'Move back',
  };

  /// The same for all messages that are ticked.
  String get actionOnSelected =>
      this == Place.inbox ? 'Move selected to inbox' : '$action selected';

  /// What has happened to a message that went there.
  String get done => switch (this) {
    Place.archive => 'archived',
    Place.trash => 'moved to the trash',
    _ => 'moved to the inbox',
  };

  /// The picture on such a button.
  IconData get icon => switch (this) {
    Place.archive => Icons.archive_outlined,
    Place.trash => Icons.delete_outline,
    _ => Icons.move_to_inbox_outlined,
  };
}

/// Shows whether a message has a star, and changes that.
class StarButton extends StatelessWidget {
  /// A full star when the message is [starred].
  const new({
    required this.starred,
    required this.onPressed,
    this.color,
    super.key,
  });

  /// Whether the message has a star.
  final bool starred;

  /// Gives the star or takes it away.
  final VoidCallback onPressed;

  /// The colour of a full star, or null for that of the text around it.
  final Color? color;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: starred ? 'Remove star' : 'Star',
    icon: Icon(
      starred ? Icons.star : Icons.star_outline,
      color: starred ? color : null,
    ),
  );
}
