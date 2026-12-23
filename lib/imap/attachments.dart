import 'package:enough_mail/enough_mail.dart' as em;
import 'package:mail_client/core/models.dart';

/// The names of the files attached to [message].
List<String> attachmentNames(em.MimeMessage message) => [
  for (final info in message.findContentInfo()) _name(info),
];

/// The file of [message] behind the name number [index].
AttachedFile attachmentAt(em.MimeMessage message, int index) {
  final info = message.findContentInfo().elementAtOrNull(index);
  if (info == null) throw const MailException('There is no such attachment.');
  final bytes = message.getPart(info.fetchId)?.decodeContentBinary();
  if (bytes == null) {
    throw MailException('"${_name(info)}" cannot be read.');
  }
  return AttachedFile(_name(info), bytes);
}

String _name(em.ContentInfo info) => info.fileName ?? 'unnamed file';
