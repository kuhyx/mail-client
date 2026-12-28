@Timeout(Duration(minutes: 2))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/imap/imap_backend.dart';

import '../support/scripted.dart';
import '../support/sim.dart';

void main() {
  late Sim sim;
  setUpAll(() async => sim = await Sim.start());
  tearDownAll(() => sim.stop());

  // Sends mails from one to two and returns two's lines, in the same order.
  Future<List<MailSummary>> deliver(
    ImapBackend two,
    List<String> subjects,
  ) async {
    final one = ImapBackend(sim.gmail('one'));
    for (final subject in subjects) {
      await one.send(
        Draft(
          to: const [Address('two@gmail.test')],
          subject: subject,
          body: 'x',
        ),
      );
    }
    final lines = (await two.list(Folder.inbox)).take(subjects.length);
    return [...lines.toList().reversed];
  }

  test('gives stars and lists what has one, wherever it is', () async {
    final two = ImapBackend(sim.gmail('two'));
    final [plain, here, away] = await deliver(two, ['Plain', 'Here', 'Away']);
    expect(
      [plain, here, away].map((line) => line.starred),
      everyElement(false),
    );
    final there = await two.move([plain.id, away.id], Place.archive);
    await two.star([here.id, there.last], on: true);
    final inbox = await two.list(Folder.inbox);
    expect(inbox.first.subject, 'Here');
    expect(inbox.first.starred, isTrue);
    expect((await two.read(here.id)).summary.starred, isTrue);

    final [starred] = await two.list(Folder.starred);
    expect(starred.subject, 'Away');
    expect(starred.starred, isTrue);
    // Its id is another one here, but it is the same message.
    expect(starred.id, isNot(away.id));
    expect(starred.mark, startsWith('<'));
    expect(starred.same, away.same);
    expect(starred.same, isNot(plain.same));
    expect((await two.read(starred.id)).summary.same, away.same);

    final archive = await two.list(Folder.archive);
    expect(archive.take(2).map((line) => line.subject), ['Away', 'Plain']);
    await two.inOneGo((mail) => mail.star([starred.id], on: false));
    expect(await two.list(Folder.starred), isEmpty);
    // The id still leads there.
    expect((await two.read(starred.id)).summary.starred, isFalse);
  });

  test('lists spam and the trash', () async {
    final two = ImapBackend(sim.gmail('two'));
    final [junk, old] = await deliver(two, ['Junk', 'Old']);
    await two.move([junk.id], Place.spam);
    await two.move([old.id], Place.trash);
    final spam = await two.list(Folder.spam);
    expect(spam.single.subject, 'Junk');
    expect(spam.single.id, startsWith('spam:'));
    expect((await two.list(Folder.trash)).first.subject, 'Old');
    await two.move([spam.single.id], Place.inbox);
    expect(await two.list(Folder.spam), isEmpty);
    expect((await two.list(Folder.inbox)).first.subject, 'Junk');
  });

  test('looks further back until a page of starred mail is full', () async {
    final searches = <String>[];
    var fetched = '';
    // Of 10000 messages those with a number that ends in 77 have a star.
    final server = await scripted(
      {
        'LIST':
            r'LIST (\All) "/" "All Mail"'
            '\nOK done',
        'SELECT': '10000 EXISTS\nOK [READ-WRITE] done',
      },
      onLine: (name, line) {
        if (name == 'FETCH') fetched = line.split(' ')[2];
        if (name != 'SEARCH') return null;
        final [first, last] = line.split(' ')[2].split(':');
        searches.add('$first:$last');
        final found = [
          for (var i = int.parse(first); i <= int.parse(last); i++)
            if (i % 100 == 77) i,
        ];
        return 'SEARCH ${found.join(' ')}\nOK done';
      },
    );
    final backend = ImapBackend(at(server.port));
    await backend.list(Folder.starred);
    expect(searches, ['9001:10000', '1001:9000']);
    expect(fetched, startsWith('7077,7177,'));
    expect(fetched, endsWith(',9977'));

    searches.clear();
    await backend.list(Folder.starred, page: 3);
    expect(searches, ['9001:10000', '1001:9000', '1:1000']);
    expect(fetched, startsWith('77,177,'));
    expect(fetched, endsWith(',977'));

    fetched = '';
    expect(await backend.list(Folder.starred, page: 4), isEmpty);
    expect(fetched, isEmpty);
  });

  test('moves messages out and back', () async {
    final one = ImapBackend(sim.gmail('one'));
    final two = ImapBackend(sim.gmail('two'));
    for (final subject in ['Keep', 'Drop', 'Drop']) {
      await one.send(
        Draft(
          to: const [Address('two@gmail.test')],
          subject: subject,
          body: 'x',
        ),
      );
    }
    for (final (backend, folder) in [(two, Folder.inbox), (one, Folder.sent)]) {
      final before = await backend.list(folder);
      expect(before.first.subject, 'Drop');
      for (final place in [Place.trash, Place.archive]) {
        final ids = [
          for (final line in await backend.list(folder))
            if (line.subject == 'Drop') line.id,
        ];
        final there = await backend.move(ids, place);
        expect(there, hasLength(2));
        expect(there, everyElement(startsWith('${place.name}:')));
        expect((await backend.read(there.first)).summary.subject, 'Drop');
        final after = await backend.list(folder);
        expect(after.map((l) => l.id), before.skip(2).map((l) => l.id));
        final home = Place.values.byName(folder.name);
        expect(await backend.move(there, home), hasLength(2));
        expect(await backend.list(folder), hasLength(before.length));
      }
    }
    for (final id in ['42', 'starred:42']) {
      await expectLater(
        two.move([id], Place.trash),
        says('"$id" is not a message id'),
      );
    }
  });
}
