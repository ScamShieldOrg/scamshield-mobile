import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../../core/config/api_config.dart';

class ProtectionSyncService {
  const ProtectionSyncService();
  static const _channel = MethodChannel('scamshield/protection');

  void listen(void Function(String)? onEvent) {
    _channel.setMethodCallHandler(
      onEvent == null
          ? null
          : (call) async {
              onEvent(call.method);
            },
    );
  }

  Future<dynamic> local(String method, Map<String, dynamic> args) =>
      _channel.invokeMethod(method, args);

  Future<Map<String, dynamic>> exchange(
    String group,
    int cursor,
    List<dynamic> changes,
    Future<String> Function(bool) token,
  ) async {
    final url = ApiConfig.endpoint('/me/protection/changes');
    for (final rejected in [false, true]) {
      final headers = {
        'Authorization': 'Bearer ${await token(rejected)}',
        'Content-Type': 'application/json',
      };
      final response =
          await (changes.isEmpty
                  ? http.get(
                      url.replace(
                        queryParameters: {'group': group, 'cursor': '$cursor'},
                      ),
                      headers: headers,
                    )
                  : http.post(
                      url,
                      headers: headers,
                      body: jsonEncode({'changes': changes}),
                    ))
              .timeout(const Duration(seconds: 20));
      if (response.statusCode == 401 && !rejected) continue;
      if (response.statusCode != 200) {
        throw StateError('Sync HTTP ${response.statusCode}');
      }
      return jsonDecode(utf8.decode(response.bodyBytes))['data']
          as Map<String, dynamic>;
    }
    throw StateError('Unauthorized');
  }
}
