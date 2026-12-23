import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Passes requests on to a real server, except where a test steps in.
class Meddler extends http.BaseClient {
  final _real = http.Client();

  /// Every request as "METHOD /path", in order.
  final log = <String>[];

  /// The JSON or form sent to each "METHOD /path", newest last.
  final bodies = <String, List<Object?>>{};

  /// The headers of the newest request.
  Map<String, String> headers = {};

  /// Changes the true answer to a "METHOD /path" before the app sees it.
  final change = <String, void Function(Map<String, dynamic> json)>{};

  /// Answers a "METHOD /path" instead of the server.
  final replace = <String, FutureOr<http.Response> Function()>{};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final name = '${request.method} ${request.url.path}'.replaceFirst(
      '/api/',
      '/',
    );
    log.add(name);
    headers = {...request.headers};
    (bodies[name] ??= []).add(switch (request) {
      http.MultipartRequest(:final fields) => fields,
      http.Request(:final body) when body.isNotEmpty => jsonDecode(body),
      _ => null,
    });
    final instead = replace[name];
    if (instead != null) return _stream(await instead());

    final answer = await http.Response.fromStream(await _real.send(request));
    final edit = change[name];
    if (edit == null) return _stream(answer);
    final json = jsonDecode(utf8.decode(answer.bodyBytes));
    edit(json as Map<String, dynamic>);
    return _stream(jsonAnswer(json, answer.statusCode));
  }

  http.StreamedResponse _stream(http.Response response) =>
      http.StreamedResponse(
        Stream.value(response.bodyBytes),
        response.statusCode,
      );
}

/// A JSON answer with [status].
http.Response jsonAnswer(Object json, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(json)), status);
