/// Plain data shared by the backends, the app and the command line.
library;

import 'dart:typed_data';

/// The folders the client shows, in the order of its menu.
enum Folder {
  /// Received mail.
  inbox,

  /// Mail with a star, wherever else it is.
  starred,

  /// Mail sent from the account.
  sent,

  /// Received mail that is kept, but out of the inbox.
  archive,

  /// What the service or the user took for junk.
  spam,

  /// Removed mail; the service deletes it after a while.
  trash,
}

/// Where a message can be moved.
enum Place {
  /// Received mail.
  inbox,

  /// Mail sent from the account.
  sent,

  /// Kept, but out of the inbox.
  archive,

  /// Junk.
  spam,

  /// Kept for a while, then deleted by the service.
  trash,
}

/// Which service an account lives on.
enum AccountKind {
  /// IMAP and SMTP with an app password.
  gmail,

  /// Proton's own API, decrypted on this device.
  proton,
}

/// A failure the user can act on; [message] is shown as is.
class MailException implements Exception {
  /// Wraps [message].
  const new(this.message);

  /// What went wrong, in plain words.
  final String message;

  @override
  String toString() => message;
}

/// The server could not be asked, and nothing was changed there: the same
/// call can be repeated once there is a connection.
class OfflineException extends MailException {
  /// Wraps [message].
  const new(super.message);
}

/// What to do about a mail when nobody knows whether it was sent.
const lookIntoSent =
    'It may have gone out: look into Sent before you send it again.';

/// One configured mailbox and what is needed to open it.
class Account {
  /// Bundles the address with its [secrets].
  const new({required this.kind, required this.email, required this.secrets});

  /// Reads the form written by [toJson].
  factory fromJson(Map<String, dynamic> json) => Account(
    kind: AccountKind.values.byName(json['kind'] as String),
    email: json['email'] as String,
    secrets: (json['secrets'] as Map).cast<String, String>(),
  );

  /// Which backend opens it.
  final AccountKind kind;

  /// The address, which also names the account.
  final String email;

  /// Passwords, tokens and server overrides. Never printed.
  final Map<String, String> secrets;

  /// The same account with other [secrets].
  Account withSecrets(Map<String, String> secrets) =>
      Account(kind: kind, email: email, secrets: secrets);

  /// For the secret store only.
  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'email': email,
    'secrets': secrets,
  };
}

/// A name and address.
class Address {
  /// [name] may be empty.
  const new(this.email, [this.name = '']);

  /// The bare address.
  final String email;

  /// The display name, or empty.
  final String name;

  /// The name when there is one, else the address.
  String get label => name.isEmpty ? email : name;

  @override
  String toString() => name.isEmpty ? email : '$name <$email>';
}

/// One line of a message list.
class MailSummary {
  /// [id] is only meaningful to the backend that made it.
  const new({
    required this.account,
    required this.id,
    required this.from,
    required this.to,
    required this.subject,
    required this.date,
    required this.unread,
    this.starred = false,
    this.mark = '',
  });

  /// The address of the account it was found in.
  final String account;

  /// The backend's own key for the message.
  final String id;

  /// The sender.
  final Address from;

  /// The main recipients.
  final List<Address> to;

  /// The subject, decoded.
  final String subject;

  /// When it was sent.
  final DateTime date;

  /// Whether it is still marked unread.
  final bool unread;

  /// Whether the user gave it a star.
  final bool starred;

  /// What it is called in all folders, where [id] is another one in each;
  /// empty when [id] is the same everywhere.
  final String mark;

  /// What tells it from all other messages of all accounts.
  (String, String) get key => (account, id);

  /// What tells the message from all others, whatever folder it was found in.
  (String, String) get same => (account, mark.isEmpty ? id : mark);

  /// The same line, marked as read.
  MailSummary asRead() => _with(unread: false);

  /// The same line with a star, or without one.
  MailSummary withStar({required bool on}) => _with(starred: on);

  MailSummary _with({bool? unread, bool? starred}) => MailSummary(
    account: account,
    id: id,
    from: from,
    to: to,
    subject: subject,
    date: date,
    unread: unread ?? this.unread,
    starred: starred ?? this.starred,
    mark: mark,
  );

  /// For the command line.
  Map<String, dynamic> toJson() => {
    'account': account,
    'id': id,
    'from': '$from',
    'to': [for (final address in to) '$address'],
    'subject': subject,
    'date': date.toUtc().toIso8601String(),
    'unread': unread,
    'starred': starred,
  };
}

/// A message with its body.
class MailMessage {
  /// Exactly one of [text] and [html] may be empty.
  const new({
    required this.summary,
    this.cc = const [],
    this.replyTo = const [],
    this.text = '',
    this.html = '',
    this.attachments = const [],
    this.messageId = '',
    this.references = '',
  });

  /// The list line it belongs to.
  final MailSummary summary;

  /// Copied recipients.
  final List<Address> cc;

  /// Where answers go; empty means the sender.
  final List<Address> replyTo;

  /// The plain text body, or empty.
  final String text;

  /// The HTML body, or empty.
  final String html;

  /// The files that came along, also pictures inside the HTML body.
  final List<Attachment> attachments;

  /// The Message-ID header with its angle brackets, or empty.
  final String messageId;

  /// The References header, or empty.
  final String references;
}

/// What is known about a file of a message before it is fetched.
class Attachment {
  /// [contentId] has no angle brackets.
  const new(this.name, {this.type = '', this.contentId = '', this.size = 0});

  /// The name the sender gave it. Never use it as a path unchecked.
  final String name;

  /// The media type the sender claims, such as `image/png`, or empty.
  final String type;

  /// What `cid:` addresses in the HTML body call it, or empty.
  final String contentId;

  /// How many bytes are still to be fetched; 0 when it is here already.
  final int size;
}

/// A file that travels with a message.
class AttachedFile {
  /// [bytes] is the whole content.
  const new(this.name, this.bytes);

  /// The name the sender gave it. Never use it as a path unchecked.
  final String name;

  /// The content.
  final Uint8List bytes;
}

/// A plain text message about to be sent.
class Draft {
  /// [replyTo] is the message being answered, if any.
  const new({
    required this.to,
    required this.subject,
    required this.body,
    this.cc = const [],
    this.replyTo,
    this.attachments = const [],
  });

  /// Main recipients.
  final List<Address> to;

  /// Copied recipients.
  final List<Address> cc;

  /// The subject.
  final String subject;

  /// The plain text body.
  final String body;

  /// The message this answers.
  final MailMessage? replyTo;

  /// Files that go along.
  final List<AttachedFile> attachments;

  /// Everybody who gets the message, once each.
  List<String> get recipients => {
    for (final a in [...to, ...cc]) a.email.toLowerCase(),
  }.toList();
}

final _address = RegExp(r'^[^\s@<>,;"]+@[^\s@<>,;"]+\.[^\s@<>,;"]+$');

/// Reads addresses separated by commas, semicolons or spaces.
///
/// `Name <address>` is accepted too. Throws a [MailException] naming the
/// first entry that is no address.
List<Address> parseAddresses(String input) {
  final found = <Address>[];
  for (final part in input.split(RegExp('[,;\n]'))) {
    final entry = part.trim();
    if (entry.isEmpty) continue;
    final named = RegExp(r'^(.*)<([^<>]+)>$').firstMatch(entry);
    if (named != null) {
      final name = named[1]!.trim().replaceAll('"', '');
      found.add(Address(_checked(named[2]!.trim()), name));
    } else {
      found.addAll(
        entry.split(RegExp(r'\s+')).map((e) => Address(_checked(e))),
      );
    }
  }
  return found;
}

String _checked(String email) => _address.hasMatch(email)
    ? email
    : throw MailException('"$email" is not a mail address.');
