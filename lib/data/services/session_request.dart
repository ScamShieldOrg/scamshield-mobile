import 'package:http/http.dart' as http;

typedef SessionTokenResolver =
    Future<String> Function(String accessToken, {required bool rejected});

Future<http.Response> sendSessionRequest(
  SessionTokenResolver? resolveToken,
  String accessToken,
  Future<http.Response> Function(String token) send,
) async {
  if (resolveToken == null) return send(accessToken);
  final current = await resolveToken(accessToken, rejected: false);
  final response = await send(current);
  if (response.statusCode != 401) return response;
  final renewed = await resolveToken(current, rejected: true);
  return send(renewed);
}
