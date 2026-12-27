import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:mail_client/core/models.dart';

/// Where Proton's own web client talks to.
const protonHost = 'https://mail.proton.me/api';

const _ok = {1000, 1001};
const _humanVerification = 9001;
const _puzzleNotSolved = 12087;

/// Proton does not take the puzzle for solved.
class PuzzleNotSolvedException extends MailException {
  /// Shows [message], Proton's own words.
  const new(super.message);
}

/// Proton wants proof that a human is signing in.
class HumanVerificationException extends MailException {
  /// Carries the puzzle's [token] and [methods] from the server's answer.
  const new(this.token, this.methods) : super('Proton asks for a human check.');

  /// Identifies the puzzle.
  final String token;

  /// The kinds of puzzle on offer, comma separated.
  final String methods;

  /// The page where the puzzle is solved.
  Uri get page =>
      Uri.https('verify.proton.me', '/', {'methods': methods, 'token': token});
}

/// The tokens of one signed-in device.
class ProtonSession {
  /// All three come from the login answer.
  const new({required this.uid, required this.access, required this.refresh});

  /// Reads the login or refresh answer.
  new fromJson(Map<String, dynamic> json)
    : uid = json['UID'] as String,
      access = json['AccessToken'] as String,
      refresh = json['RefreshToken'] as String;

  /// The session's name.
  final String uid;

  /// Lets requests in, for a short time.
  final String access;

  /// Buys a new pair of tokens, once.
  final String refresh;
}

/// Reads and writes the tokens shared by all programs using the account.
abstract interface class SessionKeeper {
  /// The newest tokens known on this device.
  Future<ProtonSession> read();

  /// Keeps renewed tokens.
  Future<void> write(ProtonSession session);
}

/// A request body made of [fields] and [files], as a web form sends it.
class FormBody {
  /// Both by name.
  const new(this.fields, this.files);

  /// The text fields.
  final Map<String, String> fields;

  /// The contents of the files.
  final Map<String, Uint8List> files;
}

/// JSON calls to Proton, with token renewal.
class ProtonApi {
  /// [host] and the client are replaceable for tests.
  new({this.host = protonHost, this.session, this.keeper, http.Client? client})
    : _client = client ?? http.Client();

  /// The base address.
  final String host;

  /// The current tokens; null before login.
  ProtonSession? session;

  /// Shares renewed tokens; null during login.
  final SessionKeeper? keeper;

  final http.Client _client;
  Future<void>? _renewal;

  /// Sends one request and returns the JSON answer.
  ///
  /// [body] is a [FormBody] or goes out as JSON. [headers] are added to the
  /// usual ones. Expired tokens are renewed once.
  Future<Map<String, dynamic>> call(
    String method,
    String path, {
    Object? body,
    Map<String, String> headers = const {},
  }) async => _decode(await _ask(method, path, body, headers));

  /// Fetches the raw content at [path].
  Future<Uint8List> download(String path) async {
    final response = await _ask('GET', path, null, const {}, files: true);
    if (response.statusCode >= 400) _decode(response);
    return response.bodyBytes;
  }

  Future<http.Response> _ask(
    String method,
    String path,
    Object? body,
    Map<String, String> headers, {
    bool files = false,
  }) async {
    final used = session;
    var response = await _send(method, path, body, headers, files: files);
    if (response.statusCode == HttpStatus.unauthorized && keeper != null) {
      await _renew(used);
      response = await _send(method, path, body, headers, files: files);
    }
    return response;
  }

  Future<http.Response> _send(
    String method,
    String path,
    Object? body,
    Map<String, String> headers, {
    bool files = false,
  }) async {
    final tokens = session;
    final request = _request(method, Uri.parse('$host$path'), body)
      ..headers.addAll({
        // The name hydroxide uses for clients Proton does not know.
        'x-pm-appversion': 'Other',
        'accept': 'application/vnd.protonmail.v1+json',
        if (tokens != null) 'x-pm-uid': tokens.uid,
        if (tokens != null) 'authorization': 'Bearer ${tokens.access}',
        ...headers,
      });
    Future<http.Response> exchange() async =>
        await http.Response.fromStream(await _client.send(request));
    try {
      return await exchange().timeout(
        files || body is FormBody
            ? const Duration(minutes: 10)
            : const Duration(minutes: 1),
      );
    } on TimeoutException {
      throw const OfflineException('Proton does not answer.');
    } on http.ClientException {
      throw const OfflineException('Proton cannot be reached.');
    } on IOException {
      throw const OfflineException('Proton cannot be reached.');
    }
  }

  http.BaseRequest _request(String method, Uri url, Object? body) {
    if (body is FormBody) {
      return http.MultipartRequest(method, url)
        ..fields.addAll(body.fields)
        ..files.addAll([
          for (final MapEntry(key: name, value: bytes) in body.files.entries)
            http.MultipartFile.fromBytes(name, bytes, filename: 'blob'),
        ]);
    }
    final request = http.Request(method, url);
    if (body == null) return request;
    return request
      ..headers['content-type'] = 'application/json'
      ..body = jsonEncode(body);
  }

  Map<String, dynamic> _decode(http.Response response) {
    Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      // Handled below: gateways answer errors with HTML or nothing.
    }
    final answer = json is Map<String, dynamic> ? json : <String, dynamic>{};
    final code = answer['Code'];
    if (code == _humanVerification) {
      final details = answer['Details'] as Map<String, dynamic>;
      throw HumanVerificationException(
        details['HumanVerificationToken'] as String,
        (details['HumanVerificationMethods'] as List).join(','),
      );
    }
    if (response.statusCode >= 400 || (code is int && !_ok.contains(code))) {
      final problem =
          'Proton: ${answer['Error'] ?? 'error ${response.statusCode}'}';
      if (code == _puzzleNotSolved) throw PuzzleNotSolvedException(problem);
      throw _isBusy(response)
          ? OfflineException(problem)
          : MailException(problem);
    }
    return answer;
  }

  // Not about this request: the same one can work in a while.
  static bool _isBusy(http.Response response) =>
      response.statusCode >= 500 ||
      response.statusCode == HttpStatus.tooManyRequests;

  // Refresh tokens work once, so parallel requests share one renewal, and
  // tokens another program renewed first are taken over instead.
  Future<void> _renew(ProtonSession? used) =>
      _renewal ??= _renewOnce(used).whenComplete(() => _renewal = null);

  Future<void> _renewOnce(ProtonSession? used) async {
    if (session?.access != used?.access) return;
    final stored = await keeper!.read();
    session = stored;
    if (stored.access != used?.access) return;
    final response = await _send('POST', '/auth/v4/refresh', {
      'UID': stored.uid,
      'RefreshToken': stored.refresh,
      'ResponseType': 'token',
      'GrantType': 'refresh_token',
      'RedirectURI': 'https://protonmail.ch',
      'State': 'mail-client',
    }, const {});
    if (response.statusCode >= 400 && !_isBusy(response)) {
      throw const MailException(
        'Proton signed this device out. Add the account again.',
      );
    }
    final renewed = ProtonSession.fromJson(_decode(response));
    session = renewed;
    await keeper!.write(renewed);
  }
}
