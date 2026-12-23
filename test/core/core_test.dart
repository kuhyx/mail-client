import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/dates.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/reply.dart';

Matcher _mailError(String part) =>
    throwsA(isA<MailException>().having((e) => '$e', 'text', contains(part)));

void main() {
  test('reads addresses', () {
    final list = parseAddresses('a@x.pl, "Bo B" <b@x.pl>; c@x.pl d@x.pl,\n');
    expect(list.map((a) => a.email), ['a@x.pl', 'b@x.pl', 'c@x.pl', 'd@x.pl']);
    expect(list[1].name, 'Bo B');
    expect(list[1].label, 'Bo B');
    expect(list[0].label, 'a@x.pl');
    expect(() => parseAddresses('a@x.pl, nobody'), _mailError('"nobody"'));
    expect(() => parseAddresses('Bo <b@x>'), _mailError('"b@x"'));
  });

  test('sends to each recipient once', () {
    const draft = Draft(
      to: [Address('A@x.pl'), Address('b@x.pl')],
      cc: [Address('a@x.pl')],
      subject: '',
      body: '',
    );
    expect(draft.recipients, ['a@x.pl', 'b@x.pl']);
  });

  test('shows dates', () {
    final now = DateTime(2026, 12, 23, 9, 5);
    expect(shortDate(now, now), '09:05');
    expect(shortDate(DateTime(2026, 12, 2), now), '2 Dec');
    expect(shortDate(DateTime(2026, 3, 23), now), '23 Mar');
    expect(shortDate(DateTime(2025, 3, 2), now), '2025-03-02');
    expect(longDate(now), '2026-12-23 09:05');
  });

  group('answers', () {
    MailMessage mail({
      String from = 'ann@x.pl',
      List<Address> replyTo = const [],
      String subject = 'Hi',
    }) => MailMessage(
      summary: MailSummary(
        account: 'me@x.pl',
        id: '1',
        from: Address(from),
        to: const [Address('Me@x.pl'), Address('bob@x.pl')],
        subject: subject,
        date: DateTime(2026, 1, 2, 3, 4),
        unread: false,
      ),
      cc: const [Address('cy@x.pl'), Address('BOB@x.pl')],
      replyTo: replyTo,
      text: 'one\ntwo',
    );
    List<String> emails(List<Address> list) => [for (final a in list) a.email];

    test('go to the sender, or to everybody', () {
      final one = replyDraft(mail());
      expect(emails(one.to), ['ann@x.pl']);
      expect(one.cc, isEmpty);
      expect(one.subject, 'Re: Hi');
      expect(one.body, '\n\n2026-01-02 03:04, ann@x.pl:\n> one\n> two\n');
      final all = replyDraft(mail(), all: true);
      expect(emails(all.cc), ['bob@x.pl', 'cy@x.pl']);
    });

    test('follow Reply-To and keep one Re:', () {
      final draft = replyDraft(
        mail(replyTo: const [Address('list@x.pl')], subject: 'RE: Hi'),
      );
      expect(emails(draft.to), ['list@x.pl']);
      expect(draft.subject, 'RE: Hi');
    });

    test('to own mail go to its recipients', () {
      expect(emails(replyDraft(mail(from: 'me@x.pl')).to), [
        'Me@x.pl',
        'bob@x.pl',
      ]);
    });
  });
}
