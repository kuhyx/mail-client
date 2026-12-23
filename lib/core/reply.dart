import 'package:mail_client/core/body_text.dart';
import 'package:mail_client/core/dates.dart';
import 'package:mail_client/core/models.dart';

/// The draft an answer to [message] starts from.
///
/// With [all], everybody on the message is copied. Answering one's own sent
/// message goes to the people it was sent to.
Draft replyDraft(MailMessage message, {bool all = false}) {
  final line = message.summary;
  final own = line.account;
  bool isOwn(Address a) => a.email.toLowerCase() == own;

  final to = isOwn(line.from)
      ? line.to
      : message.replyTo.isNotEmpty
      ? message.replyTo
      : [line.from];
  final taken = {for (final a in to) a.email.toLowerCase(), own};
  final subject = line.subject;
  return Draft(
    to: to,
    cc: [
      if (all)
        for (final a in [...line.to, ...message.cc])
          if (taken.add(a.email.toLowerCase())) a,
    ],
    subject: subject.toLowerCase().startsWith('re:') ? subject : 'Re: $subject',
    body: '\n\n${_quote(message)}',
    replyTo: message,
  );
}

String _quote(MailMessage message) {
  final quoted = bodyText(message).split('\n').map((line) => '> $line');
  return '${longDate(message.summary.date)}, ${message.summary.from}:\n'
      '${quoted.join('\n')}\n';
}
