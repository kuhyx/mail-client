import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/proton/proton_api.dart';

import '../support/meddler.dart';

ProtonSession _tokens(String name) =>
    ProtonSession(uid: 'uid', access: name, refresh: 'refresh $name');

class _Keeper implements SessionKeeper {
  ProtonSession session = _tokens('old');

  @override
  Future<ProtonSession> read() async => session;

  @override
  Future<void> write(ProtonSession session) async => this.session = session;
}

void main() {
  late _Keeper keeper;
  late int renewals;
  late http.Response Function() onRenew;
  setUp(() {
    keeper = _Keeper();
    renewals = 0;
    onRenew = () => jsonAnswer({
      'Code': 1000,
      'UID': 'uid',
      'AccessToken': 'new',
      'RefreshToken': 'refresh new',
    });
  });

  // Lets in whoever brings a token other than "old".
  ProtonApi api([Future<void> Function(String path)? wait]) => ProtonApi(
    host: 'https://proton.test/api',
    session: _tokens('old'),
    keeper: keeper,
    client: MockClient((request) async {
      final path = request.url.path.substring(4);
      if (path == '/auth/v4/refresh') {
        renewals++;
        return onRenew();
      }
      final old = request.headers['authorization'] == 'Bearer old';
      if (old) await wait?.call(path);
      return old
          ? jsonAnswer({'Code': 401, 'Error': 'Invalid access token'}, 401)
          : jsonAnswer({'Code': 1000, 'Path': path});
    }),
  );

  Matcher says(String text) => throwsA(
    isA<MailException>().having((e) => '$e', 'message', contains(text)),
  );

  Matcher offline(String text) => throwsA(
    isA<OfflineException>().having((e) => '$e', 'message', contains(text)),
  );

  test('renews tokens once for parallel requests', () async {
    final late = Completer<void>();
    final proton = api((path) async {
      if (path == '/late') await late.future;
    });
    final slow = proton.call('GET', '/late');
    final both = await Future.wait([
      proton.call('GET', '/a'),
      proton.call('GET', '/b'),
    ]);
    expect([for (final answer in both) answer['Path']], ['/a', '/b']);
    // This refusal arrives after the renewal and must not cause another.
    late.complete();
    expect((await slow)['Path'], '/late');
    expect(renewals, 1);
    expect(keeper.session.refresh, 'refresh new');
  });

  test('takes over tokens another program renewed', () async {
    keeper.session = _tokens('newer');
    final proton = api();
    await proton.call('GET', '/a');
    expect(renewals, 0);
    expect(proton.session!.access, 'newer');
  });

  test('tells a lost session from a sick server', () async {
    onRenew = () => jsonAnswer({'Code': 10013, 'Error': 'Invalid'}, 422);
    await expectLater(api().call('GET', '/a'), says('signed this device out'));
    onRenew = () => http.Response('<html>', 503);
    await expectLater(api().call('GET', '/a'), offline('error 503'));
    onRenew = () => jsonAnswer({'Error': 'Too many'}, 429);
    await expectLater(api().call('GET', '/a'), offline('Too many'));
    expect(keeper.session.access, 'old');
  });

  test('says when the network fails', () async {
    for (final (error, text) in [
      (http.ClientException('x'), 'cannot be reached'),
      (const SocketException('x'), 'cannot be reached'),
      (TimeoutException('x'), 'does not answer'),
    ]) {
      final proton = ProtonApi(client: MockClient((_) async => throw error));
      await expectLater(proton.call('GET', '/a'), offline(text));
    }
  });

  test('reports refusals that come with status 200', () async {
    final proton = ProtonApi(
      client: MockClient((_) async => jsonAnswer({'Code': 2501})),
    );
    await expectLater(proton.call('GET', '/a'), says('error 200'));
  });
}
