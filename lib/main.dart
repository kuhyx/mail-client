import 'package:design_system/design_system.dart';
import 'package:mail_client/app/device_store.dart';
import 'package:mail_client/app/home_page.dart';
import 'package:mail_client/core/accounts.dart';
import 'package:mail_client/core/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

void main() => runApp(
  MailApp(
    services: Services(
      Accounts(deviceStore()),
      handover: deviceHandover(),
      store: deviceMail(),
      bulk: deviceRoom,
      lock: deviceLock(),
      claude: deviceClaude(),
    ),
  ),
);

/// The whole app.
class MailApp extends StatelessWidget {
  /// Works on the accounts of [services].
  const new({required this.services, super.key});

  /// Accounts and ways to open them.
  final Services services;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Mail',
    theme: buildLightTheme(),
    darkTheme: buildDarkTheme(),
    home: HomePage(
      services: services,
      openLink: (link) => launchUrl(link, mode: LaunchMode.externalApplication),
    ),
  );
}
