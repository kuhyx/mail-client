/// What the user did to their mail and the server may not know yet.
library;

import 'package:mail_client/core/mail_json.dart';
import 'package:mail_client/core/models.dart';

/// One change to the mailbox of [account].
///
/// It lives until the server did it: also without a connection, and also when
/// the app is closed meanwhile.
sealed class Change {
  /// A new change, later than all others.
  new(this.account) : id = _nextId();

  new _stored(Json json)
    : id = json['id'] as String,
      account = json['account'] as String,
      problem = json['problem'] as String?;

  /// Reads the form written by [toJson]; [files] go along with a mail.
  static Change fromJson(Json json, List<AttachedFile> files) =>
      switch (json['kind']) {
        'read' => ReadChange._stored(json),
        'star' => StarChange._stored(json),
        'move' => MoveChange._stored(json),
        _ => SendChange._stored(json, files),
      };

  static int _last = 0;

  // The time, but never the same one twice.
  static String _nextId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    return '${_last = now > _last ? now : _last + 1}';
  }

  /// Names it; later changes have higher ones.
  final String id;

  /// The address of the account it belongs to.
  final String account;

  /// Why the server refused it, if it did. The user has to decide then.
  String? problem;

  /// Whether the server did it.
  bool done = false;

  /// For this device only.
  Json toJson() => {'id': id, 'account': account, 'problem': problem};
}

List<MailSummary> _toLines(Object? json) => [
  for (final line in (json! as List).cast<Json>()) lineFromJson(line),
];

/// Marks a message as read.
class ReadChange extends Change {
  /// The user opened [line].
  new(this.line) : super(line.account);

  new _stored(super.json)
    : line = lineFromJson(json['line'] as Json),
      super._stored();

  /// The message.
  final MailSummary line;

  @override
  Json toJson() => {
    ...super.toJson(),
    'kind': 'read',
    'line': lineToJson(line),
  };
}

/// Gives messages a star, or takes it from them.
class StarChange extends Change {
  /// The user wants a star at [lines], all of one account, or none if not [on].
  new(this.lines, {required this.on}) : super(lines.first.account);

  new _stored(super.json)
    : lines = _toLines(json['lines']),
      on = json['on'] as bool,
      super._stored();

  /// The messages, as they were before.
  final List<MailSummary> lines;

  /// Whether they get a star.
  final bool on;

  @override
  Json toJson() => {
    ...super.toJson(),
    'kind': 'star',
    'lines': [for (final line in lines) lineToJson(line)],
    'on': on,
  };
}

/// Moves messages to another place.
class MoveChange extends Change {
  /// Moves [lines], all of one account, to [place].
  new(this.lines, this.place)
    : ids = [for (final line in lines) line.id],
      super(lines.first.account);

  /// Moves the messages of [move] back to where they came [from].
  new back(MoveChange move, Place from)
    : lines = move.lines,
      ids = move.there,
      place = from,
      super(move.account);

  new _stored(super.json)
    : lines = _toLines(json['lines']),
      ids = (json['ids'] as List).cast<String>(),
      place = Place.values.byName(json['place'] as String),
      super._stored();

  /// The messages, as they were when the user moved them.
  final List<MailSummary> lines;

  /// What the server calls them now.
  final List<String> ids;

  /// Where they go.
  final Place place;

  /// What the server calls them once moved, if it tells.
  List<String> there = [];

  /// Whether they are no longer in the folder [from] then, if they were there.
  bool leaves(Folder from) =>
      from.name != place.name &&
      switch (place) {
        Place.trash || Place.spam => true,
        // Sent mail only goes back there from the trash.
        Place.sent => from == Folder.trash,
        Place.inbox ||
        Place.archive => from != Folder.sent && from != Folder.starred,
      };

  @override
  Json toJson() => {
    ...super.toJson(),
    'kind': 'move',
    'lines': [for (final line in lines) lineToJson(line)],
    'ids': ids,
    'place': place.name,
  };
}

/// Sends a mail.
class SendChange extends Change {
  /// Sends [draft] from [account].
  new(super.account, this.draft);

  new _stored(super.json, List<AttachedFile> files)
    : draft = draftFromJson(json['draft'] as Json, files),
      started = json['started'] as bool,
      super._stored();

  /// The mail.
  final Draft draft;

  /// Whether it may be on its way right now. When the app starts and finds
  /// this set, nobody knows whether the mail went out.
  bool started = false;

  @override
  Json toJson() => {
    ...super.toJson(),
    'kind': 'send',
    'draft': draftToJson(draft),
    'started': started,
  };
}
