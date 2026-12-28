/// Mail as JSON and back, to keep it on this device.
library;

import 'package:mail_client/core/models.dart';

/// A stored JSON object.
typedef Json = Map<String, dynamic>;

List<String> _address(Address address) => [address.email, address.name];

List<List<String>> _addresses(List<Address> list) => [
  for (final address in list) _address(address),
];

Address _toAddress(Object? json) {
  final [email, name] = (json! as List).cast<String>();
  return Address(email, name);
}

List<Address> _toAddresses(Object? json) => [
  for (final address in json! as List) _toAddress(address),
];

/// Writes one line of a list. Its own `toJson` is for people: a name with a
/// comma could not be read back from it.
Json lineToJson(MailSummary line) => {
  'account': line.account,
  'id': line.id,
  'from': _address(line.from),
  'to': _addresses(line.to),
  'subject': line.subject,
  'date': line.date.millisecondsSinceEpoch,
  'unread': line.unread,
  'starred': line.starred,
  'mark': line.mark,
};

/// Reads what [lineToJson] wrote, also before there were stars.
MailSummary lineFromJson(Json json) => MailSummary(
  account: json['account'] as String,
  id: json['id'] as String,
  from: _toAddress(json['from']),
  to: _toAddresses(json['to']),
  subject: json['subject'] as String,
  date: DateTime.fromMillisecondsSinceEpoch(json['date'] as int),
  unread: json['unread'] as bool,
  starred: json['starred'] as bool? ?? false,
  mark: json['mark'] as String? ?? '',
);

/// Writes a whole message, without the contents of its files.
Json messageToJson(MailMessage message) => {
  'summary': lineToJson(message.summary),
  'cc': _addresses(message.cc),
  'replyTo': _addresses(message.replyTo),
  'text': message.text,
  'html': message.html,
  'attachments': [
    for (final file in message.attachments)
      {
        'name': file.name,
        'type': file.type,
        'contentId': file.contentId,
        'size': file.size,
      },
  ],
  'messageId': message.messageId,
  'references': message.references,
};

/// Reads what [messageToJson] wrote.
MailMessage messageFromJson(Json json) => MailMessage(
  summary: lineFromJson(json['summary'] as Json),
  cc: _toAddresses(json['cc']),
  replyTo: _toAddresses(json['replyTo']),
  text: json['text'] as String,
  html: json['html'] as String,
  attachments: [
    for (final file in (json['attachments'] as List).cast<Json>())
      Attachment(
        file['name'] as String,
        type: file['type'] as String,
        contentId: file['contentId'] as String,
        size: file['size'] as int,
      ),
  ],
  messageId: json['messageId'] as String,
  references: json['references'] as String,
);

/// Writes a draft; of its files only the names.
Json draftToJson(Draft draft) => {
  'to': _addresses(draft.to),
  'cc': _addresses(draft.cc),
  'subject': draft.subject,
  'body': draft.body,
  if (draft.replyTo case final message?) 'replyTo': messageToJson(message),
  'files': [for (final file in draft.attachments) file.name],
};

/// Reads what [draftToJson] wrote; [files] are its files, in order.
Draft draftFromJson(Json json, List<AttachedFile> files) => Draft(
  to: _toAddresses(json['to']),
  cc: _toAddresses(json['cc']),
  subject: json['subject'] as String,
  body: json['body'] as String,
  replyTo: switch (json['replyTo']) {
    final Json message => messageFromJson(message),
    _ => null,
  },
  attachments: files,
);
