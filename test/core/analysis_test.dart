import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/analysis.dart';
import 'package:mail_client/core/models.dart';

import '../support/fakes.dart';

const ({List<AttachedFile> files, List<String> unreadable}) _none = (
  files: [],
  unreadable: [],
);

void main() {
  test('asks with everything the mail says', () {
    final ask = analysisAsk(
      MailMessage(
        summary: line('a@x.pl', '1'),
        cc: const [Address('cy@x.pl')],
        replyTo: const [Address('desk@x.pl')],
        text: 'See the web version.',
        html: '<p>Pay 120 PLN <a href="https://pay.pl/7">here</a> now</p>',
      ),
      files: (files: [AttachedFile('1-a.txt', .new(0))], unreadable: []),
      missing: ['b.zip'],
      now: DateTime(2026, 12, 28, 9),
    );
    for (final part in [
      'Today is 2026-12-28 09:00. The reader is a@x.pl.',
      'From: Ann <ann@x.pl>\nReply-To: desk@x.pl\nTo: a@x.pl\nCc: cy@x.pl\n',
      'Subject: Subject 1\nFiles to read: 1-a.txt\n',
      'cannot read it: b.zip\n',
      'Pay 120 PLN here <https://pay.pl/7> now',
    ]) {
      expect(ask.prompt, contains(part));
    }
    expect(ask.files.single.name, '1-a.txt');
  });

  test('cuts endless mails', () {
    final ask = analysisAsk(
      MailMessage(summary: line('a@x.pl', '1'), text: 'a' * 300000),
      files: _none,
      now: DateTime(2026),
    );
    expect(ask.prompt.length, lessThan(longestBody + 1000));
  });

  test('reads the answer, and only a whole one', () {
    final answer = {
      'verdict': 'act',
      'answer': 'Pay. ',
      'steps': ['By 5 January: pay 120 PLN'],
      'summary': '',
    };
    final analysis = Analysis.fromAnswer(answer, notRead: ['b.zip']);
    expect(analysis.verdict, Verdict.act);
    expect(analysis.answer, 'Pay.');
    expect(analysis.steps, ['By 5 January: pay 120 PLN']);
    expect(analysis.notRead, ['b.zip']);
    for (final bad in [
      null,
      'Pay.',
      {...answer, 'verdict': 'perhaps'},
      {...answer}..remove('steps'),
    ]) {
      expect(() => Analysis.fromAnswer(bad), throwsA(isA<MailException>()));
    }
  });
}
