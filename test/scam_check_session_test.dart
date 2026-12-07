import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scamshield_mobile/data/repositories/scam_check_repository.dart';

void main() {
  test('account quota and checks use the same bearer session', () async {
    final paths = <String>[];
    await http.runWithClient(
      () async {
        final repository = ScamCheckRepository();
        final quota = await repository.refreshQuota(
          accessToken: 'account-token',
        );
        expect(quota, (remaining: 9, limit: 10));
        final result = await repository.analyze(
          'MESSAGE',
          'Nội dung cần kiểm tra',
          accessToken: 'account-token',
        );
        expect(result.verdict, 'UNKNOWN');
        await repository.currentQuota(accessToken: 'account-token');
      },
      () => MockClient((request) async {
        paths.add(request.url.path);
        expect(request.headers['authorization'], 'Bearer account-token');
        expect(request.headers['x-guest-session'], isNull);
        final isCheck = request.method == 'POST';
        if (isCheck) {
          expect(jsonDecode(request.body), {
            'inputType': 'MESSAGE',
            'content': 'Nội dung cần kiểm tra',
          });
        }
        return http.Response(
          jsonEncode({
            'isSuccess': true,
            'data': isCheck
                ? {'verdict': 'UNKNOWN'}
                : {'remaining': 9, 'limit': 10, 'used': 1},
          }),
          200,
        );
      }),
    );
    expect(paths, [
      '/api/users/me/scam-check-quota',
      '/api/scam-checks',
      '/api/users/me/scam-check-quota',
    ]);
  });
}
