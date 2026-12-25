import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_client/app/home_page.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

/// The app on made-up accounts, for screen tests.
class MailboxApp {
  /// The accounts, made by [mail].
  late FakeWorld world;

  /// The links that were opened.
  final opened = <Uri>[];

  /// Whether an app opens links.
  bool linkWorks = true;

  /// Opens the app on a screen [width] wide.
  Future<void> start(WidgetTester tester, {double width = 400}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 900);
    addTearDown(tester.view.reset);
    opened.clear();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: HomePage(
          services: world.services,
          openLink: (link) async {
            opened.add(link);
            return linkWorks;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Taps the last [text].
  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  /// Presses the button called [tooltip].
  Future<void> press(WidgetTester tester, String tooltip) async {
    await tester.tap(find.byTooltip(tooltip));
    await tester.pumpAndSettle();
  }

  /// Makes accounts with two messages each.
  Future<void> mail(List<String> emails) async {
    world = await FakeWorld.of(emails);
    for (final email in emails) {
      final unread = line(email, '1', unread: true);
      world.backends[email]!
        ..pages[Folder.inbox] = [
          [unread, line(email, '2', minute: -9)],
        ]
        ..messages['1'] = MailMessage(
          summary: unread,
          cc: const [Address('cy@x.pl')],
          html: 'Hi <a href="https://evil.pl/">bank</a>',
          attachments: const [Attachment('bill.zip')],
        );
    }
  }
}
