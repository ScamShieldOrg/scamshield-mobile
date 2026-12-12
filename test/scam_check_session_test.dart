import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scamshield_mobile/data/repositories/resource_repository.dart';
import 'package:scamshield_mobile/data/repositories/scam_check_repository.dart';
import 'package:scamshield_mobile/data/services/scam_check_service.dart';

void main() {
  test('phone warning selects only the matching number across pages', () async {
    final requests = <String?>[];
    await http.runWithClient(
      () async {
        final warning = await const ResourceRepository().findPhoneWarning(
          '+84 949 711 725',
        );
        expect(warning?.title, '0949 711 725');
        expect(warning?.publicEvidenceId, 21);
      },
      () => MockClient((request) async {
        final query = request.url.queryParameters;
        final page = query['page'];
        requests.add(page);
        expect(query['keyword'], '949711725');
        expect(query['resourceType'], 'PHONE');
        return http.Response(
          jsonEncode({
            'isSuccess': true,
            'data': {
              'totalItems': 2,
              'hasNext': page == '0',
              'data': [
                {
                  'id': page == '0' ? 20 : 21,
                  'title': page == '0' ? '0949 711 724' : '0949 711 725',
                  'resourceType': 'PHONE',
                  'hasPublicImage': true,
                },
              ],
            },
          }),
          200,
        );
      }),
    );
    expect(requests, ['0', '1']);
  });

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

  test(
    'analyze retries once on ClientException and succeeds on second attempt with a fresh client',
    () async {
      var calls = 0;
      var clientCreations = 0;
      final result = await http.runWithClient(
        () => ScamCheckService(
          retryDelay: Duration.zero,
        ).analyze('guest-token', 'MESSAGE', 'Chuyển tiền gấp'),
        () {
          clientCreations++;
          return MockClient((request) async {
            calls++;
            if (calls == 1) {
              throw http.ClientException(
                'Failed host lookup: scamshieldapp-production.up.railway.app',
              );
            }
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {'verdict': 'SCAM_RISK'},
              }),
              200,
            );
          });
        },
      );
      expect(calls, 2);
      expect(clientCreations, 2);
      expect(result.verdict, 'SCAM_RISK');
    },
  );

  test(
    'analyze retries once on plain 502 gateway error and succeeds on second attempt',
    () async {
      var calls = 0;
      final result = await http.runWithClient(
        () => ScamCheckService(
          retryDelay: Duration.zero,
        ).analyze('guest-token', 'MESSAGE', 'Kiểm tra tin nhắn'),
        () => MockClient((request) async {
          calls++;
          if (calls == 1) {
            return http.Response('<html>502 Bad Gateway</html>', 502);
          }
          return http.Response(
            jsonEncode({
              'isSuccess': true,
              'data': {'verdict': 'LOW_RISK'},
            }),
            200,
          );
        }),
      );
      expect(calls, 2);
      expect(result.verdict, 'LOW_RISK');
    },
  );

  test(
    'analyze fails with network ScamCheckApiException after 2 ClientExceptions without leaking hostname',
    () async {
      var calls = 0;
      ScamCheckApiException? caught;
      await http.runWithClient(
        () async {
          try {
            await ScamCheckService(
              retryDelay: Duration.zero,
            ).analyze('guest-token', 'MESSAGE', 'Nội dung kiểm tra');
          } on ScamCheckApiException catch (error) {
            caught = error;
          }
        },
        () => MockClient((request) async {
          calls++;
          throw http.ClientException(
            'Failed host lookup: scamshieldapp-production.up.railway.app',
          );
        }),
      );
      expect(calls, 2);
      expect(caught, isNotNull);
      expect(caught!.failureKind, ScamCheckFailureKind.network);
      expect(caught!.message, contains('Lỗi đường truyền'));
      expect(caught!.message, isNot(contains('scamshieldapp')));
      expect(caught!.message, isNot(contains('Failed host lookup')));
    },
  );

  test(
    'analyze does not retry HTTP 500 and throws analysis ScamCheckApiException',
    () async {
      var calls = 0;
      ScamCheckApiException? caught;
      await http.runWithClient(
        () async {
          try {
            await ScamCheckService(
              retryDelay: Duration.zero,
            ).analyze('guest-token', 'MESSAGE', 'Nội dung kiểm tra');
          } on ScamCheckApiException catch (error) {
            caught = error;
          }
        },
        () => MockClient((request) async {
          calls++;
          return http.Response(
            jsonEncode({'isSuccess': false, 'message': 'Internal error'}),
            500,
          );
        }),
      );
      expect(calls, 1);
      expect(caught, isNotNull);
      expect(caught!.statusCode, 500);
      expect(caught!.failureKind, ScamCheckFailureKind.analysis);
      expect(caught!.message, contains('Lỗi phân tích'));
    },
  );

  test(
    'analyze distinguishes structured JSON 502 analysis failure from plain gateway 502 network failure',
    () async {
      var structuredCalls = 0;
      ScamCheckApiException? structuredError;
      await http.runWithClient(
        () async {
          try {
            await ScamCheckService(
              retryDelay: Duration.zero,
            ).analyze('guest-token', 'MESSAGE', 'Nội dung kiểm tra');
          } on ScamCheckApiException catch (error) {
            structuredError = error;
          }
        },
        () => MockClient((request) async {
          structuredCalls++;
          return http.Response(
            jsonEncode({'isSuccess': false, 'message': 'AI upstream failed'}),
            502,
          );
        }),
      );
      expect(structuredCalls, 2);
      expect(structuredError, isNotNull);
      expect(structuredError!.statusCode, 502);
      expect(structuredError!.failureKind, ScamCheckFailureKind.analysis);
      expect(structuredError!.message, contains('Lỗi phân tích'));

      var plainCalls = 0;
      ScamCheckApiException? plainError;
      await http.runWithClient(
        () async {
          try {
            await ScamCheckService(
              retryDelay: Duration.zero,
            ).analyze('guest-token', 'MESSAGE', 'Nội dung kiểm tra');
          } on ScamCheckApiException catch (error) {
            plainError = error;
          }
        },
        () => MockClient((request) async {
          plainCalls++;
          return http.Response('Bad Gateway', 502);
        }),
      );
      expect(plainCalls, 2);
      expect(plainError, isNotNull);
      expect(plainError!.statusCode, 502);
      expect(plainError!.failureKind, ScamCheckFailureKind.network);
      expect(plainError!.message, contains('Lỗi đường truyền'));
    },
  );

  test('analyze does not retry HTTP 401 or 429', () async {
    for (final status in [401, 429]) {
      var calls = 0;
      ScamCheckApiException? caught;
      await http.runWithClient(
        () async {
          try {
            await ScamCheckService(
              retryDelay: Duration.zero,
            ).analyze('guest-token', 'MESSAGE', 'Nội dung kiểm tra');
          } on ScamCheckApiException catch (error) {
            caught = error;
          }
        },
        () => MockClient((request) async {
          calls++;
          return http.Response(jsonEncode({'isSuccess': false}), status);
        }),
      );
      expect(calls, 1, reason: 'HTTP $status must not retry');
      expect(caught, isNotNull);
      expect(caught!.statusCode, status);
    }
  });
}
