import 'package:enough_mail/enough_mail.dart' as em;
import 'package:mail_client/core/models.dart';

/// The files of [message], attached or shown inside its text.
List<Attachment> attachmentsOf(em.MimeMessage message) => [
  for (final part in _files(message))
    Attachment(
      _name(part),
      type: part.mediaType.text,
      contentId: plainContentId(part.getHeaderValue('content-id') ?? ''),
    ),
];

/// The file of [message] behind the entry number [index].
AttachedFile attachmentAt(em.MimeMessage message, int index) {
  final part = _files(message).elementAtOrNull(index);
  if (part == null) throw const MailException('There is no such attachment.');
  final bytes = part.decodeContentBinary();
  if (bytes == null) {
    throw MailException('"${_name(part)}" cannot be read.');
  }
  return AttachedFile(_name(part), bytes);
}

/// The Content-ID [header] without its angle brackets.
String plainContentId(String header) =>
    header.trim().replaceAll(RegExp(r'^<|>$'), '');

// Some programs mark files as "inline" or not at all, so everything counts
// that is not the text of the message.
Iterable<em.MimePart> _files(em.MimePart part) sync* {
  final marked =
      part.getHeaderContentDisposition()?.disposition ==
      em.ContentDisposition.attachment;
  final type = part.mediaType;
  final isBody = type.isText && part.decodeFileName() == null;
  if (marked || !(isBody || type.isMultipart)) yield part;
  for (final child in part.parts ?? const <em.MimePart>[]) {
    yield* _files(child);
  }
}

String _name(em.MimePart part) => part.decodeFileName() ?? 'unnamed file';
