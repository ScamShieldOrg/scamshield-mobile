import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scamshield_mobile/app/auth_state.dart';
import 'package:scamshield_mobile/app/user_quota_state.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/data/models/api_exception.dart';
import 'package:scamshield_mobile/data/models/auth_session.dart';
import 'package:scamshield_mobile/data/models/auth_user.dart';
import 'package:scamshield_mobile/data/models/my_report_models.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/repositories/my_reports_repository.dart';
import 'package:scamshield_mobile/data/repositories/user_quota_repository.dart';
import 'package:scamshield_mobile/data/services/auth_api_service.dart';
import 'package:scamshield_mobile/data/services/my_reports_api_service.dart';
import 'package:scamshield_mobile/data/services/session_storage_service.dart';
import 'package:scamshield_mobile/data/services/user_quota_api_service.dart';
import 'package:scamshield_mobile/ui/auth/login_screen.dart';
import 'package:scamshield_mobile/ui/my_reports/edit_my_report_screen.dart';
import 'package:scamshield_mobile/ui/my_reports/my_report_detail_screen.dart';
import 'package:scamshield_mobile/ui/my_reports/my_report_evidence_viewer.dart';
import 'package:scamshield_mobile/ui/my_reports/my_reports_formatting.dart';
import 'package:scamshield_mobile/ui/my_reports/my_reports_screen.dart';
import 'package:scamshield_mobile/ui/shared/guest_menu.dart';

Widget _wrapApp({
  required Widget home,
  AuthUser? user,
  required http.Client client,
}) {
  final authRepository = AuthRepository(
    apiService: AuthApiService(
      baseUrl: 'https://api.test/api',
      client: MockClient((request) async {
        expect(request.url.path, '/api/auth/me');
        return http.Response('{"data":{"id":1,"role":"REGISTERED_USER"}}', 200);
      }),
    ),
    storageService: InMemorySessionStorageService(),
  );
  final authState = AuthState(authRepository: authRepository);
  if (user != null) {
    authState.setAuthenticatedSession(
      AuthSession(accessToken: 'test-token', user: user),
    );
  }

  final quotaRepository = UserQuotaRepository(
    apiService: UserQuotaApiService(
      baseUrl: 'http://localhost:8080/api',
      client: MockClient((_) async {
        return http.Response(
          jsonEncode({
            'isSuccess': true,
            'data': {
              'userId': 1,
              'fullName': 'Nguyễn Văn A',
              'rankName': 'Sentinel Tân Thủ',
              'limit': 50,
              'used': 18,
              'remaining': 32,
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    ),
  );

  final reportsRepository = MyReportsRepository(
    apiService: MyReportsApiService(
      baseUrl: 'http://localhost:8080/api',
      client: client,
    ),
  );

  return MultiProvider(
    providers: [
      ListenableProvider<ValueNotifier<ThemeMode>>(
        create: (_) => ValueNotifier(ThemeMode.light),
      ),
      ChangeNotifierProvider<AuthState>.value(value: authState),
      Provider<AuthRepository>.value(value: authRepository),
      ChangeNotifierProvider<UserQuotaState>(
        create: (_) => UserQuotaState(quotaRepository: quotaRepository),
      ),
      Provider<MyReportsRepository>.value(value: reportsRepository),
    ],
    child: MaterialApp(theme: AppTheme.light, home: home),
  );
}

MockClient _createDefaultMockClient({
  void Function(String method, Uri url, String? body)? onRequest,
}) {
  var currentDescription =
      'Gọi điện giả danh cán bộ thuế yêu cầu chuyển khoản.';
  var currentStatus = 'PENDING';

  return MockClient((request) async {
    onRequest?.call(request.method, request.url, request.body);
    final path = request.url.path;

    if (path.endsWith('/user/reports/metrics')) {
      return http.Response(
        jsonEncode({
          'isSuccess': true,
          'data': {
            'totalReports': 18,
            'recentReports7Days': 4,
            'blacklistedCount': 14,
            'queriesProtected': 3220,
            'accuracyRate': 93.3,
            'rankTitle': 'A+ Chuyên Gia',
            'reputationPoints': 700,
            'currentTierProgress': 600,
            'maxTierPoints': 700,
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }

    if (path.endsWith('/user/reports/status-counts')) {
      return http.Response(
        jsonEncode({
          'isSuccess': true,
          'data': {
            'all': 18,
            'pending': 3,
            'inReview': 1,
            'approvedBlacklist': 14,
            'withdrawn': 0,
            'rejected': 0,
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }

    if (path.endsWith('/user/reports/categories')) {
      return http.Response(
        jsonEncode({
          'isSuccess': true,
          'data': [
            {
              'id': 1,
              'code': 'IMPERSONATION',
              'name': 'Mạo danh cơ quan nhà nước',
            },
            {'id': 2, 'code': 'JOB_SCAM', 'name': 'Tuyển CTV lừa nạp tiền'},
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }

    if (path.endsWith('/dashboard/filters')) {
      return http.Response(
        jsonEncode({
          'isSuccess': true,
          'data': {
            'regions': [
              {'code': 'VN-SG', 'name': 'TP. Hồ Chí Minh'},
              {'code': 'VN-HN', 'name': 'Hà Nội'},
            ],
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }

    if (path.endsWith('/user/reports/tracking')) {
      final statusFilter = request.url.queryParameters['status'];
      final allItems = [
        {
          'id': '#RPT-8492',
          'rawId': 8492,
          'hashId': 'e9b4...2a1f',
          'targetType': 'PHONE',
          'targetValue': '0898421234',
          'targetSub': 'Đầu số phát tán tin rác / lừa đảo',
          'category': 'Mạo danh cơ quan nhà nước',
          'categoryId': 1,
          'submittedDate': '14:22, 28/10/2026',
          'slaTime': 'Xong trong 14 phút',
          'slaStatus': 'completed',
          'evidenceBadge': '3 ảnh • OCR Pass',
          'evidenceCount': 3,
          'status': 'APPROVED',
        },
        {
          'id': '#RPT-8488',
          'rawId': 8488,
          'hashId': 'a102...cd78',
          'targetType': 'BANK',
          'targetValue': '190362198888',
          'targetSub': 'Tài khoản nhận tiền nghi vấn',
          'category': 'Tuyển CTV lừa nạp tiền',
          'categoryId': 2,
          'submittedDate': '09:10, 29/10/2026',
          'slaTime': 'Đang xử lý (12 phút)',
          'slaStatus': 'processing',
          'evidenceBadge': '2 tệp đính kèm',
          'evidenceCount': 2,
          'status': currentStatus,
        },
      ];

      final filtered = allItems.where((item) {
        if (statusFilter != null && item['status'] != statusFilter) {
          return false;
        }
        return true;
      }).toList();

      return http.Response(
        jsonEncode({
          'isSuccess': true,
          'data': {
            'data': filtered,
            'currentPage': 0,
            'totalItems': filtered.length,
            'totalPages': 1,
            'hasNext': false,
            'hasPrevious': false,
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }

    if (path.endsWith('/user/reports/8488') && request.method == 'GET') {
      return http.Response(
        jsonEncode({
          'isSuccess': true,
          'data': {
            'id': '#RPT-8488',
            'rawId': 8488,
            'targetType': 'BANK',
            'targetValue': '190362198888',
            'category': 'Tuyển CTV lừa nạp tiền',
            'categoryId': 2,
            'regionCode': 'VN-SG',
            'description': currentDescription,
            'status': currentStatus,
            'createdAt': '2026-10-29T09:10:00Z',
            'updatedAt': '2026-10-29T09:12:00Z',
            'slaTime': 'Đang xử lý (12 phút)',
            'evidences': [
              {
                'id': 11,
                'evidenceType': 'PDF',
                'fileName': 'bien-lai.pdf',
                'fileUrl': 'https://example.com/bien-lai.pdf',
              },
            ],
            'moderationHistory': [
              {
                'id': 1,
                'action': 'IN_REVIEW',
                'reason': 'Đã chuyển kiểm duyệt viên đối soát.',
                'createdAt': '2026-10-29T09:15:00Z',
              },
            ],
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }

    if (path.endsWith('/user/reports/8488') && request.method == 'PUT') {
      final decoded = jsonDecode(request.body) as Map<String, dynamic>;
      currentDescription = decoded['description'] as String;
      return http.Response(
        jsonEncode({
          'isSuccess': true,
          'data': {
            'id': '#RPT-8488',
            'rawId': 8488,
            'targetType': 'BANK',
            'targetValue': '190362198888',
            'category': 'Tuyển CTV lừa nạp tiền',
            'categoryId': 2,
            'regionCode': 'VN-SG',
            'description': currentDescription,
            'status': currentStatus,
            'createdAt': '2026-10-29T09:10:00Z',
            'updatedAt': '2026-10-29T09:20:00Z',
            'slaTime': 'Đang xử lý (12 phút)',
            'evidences': [],
            'moderationHistory': [],
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }

    if (path.endsWith('/user/reports/8488') && request.method == 'DELETE') {
      currentStatus = 'WITHDRAWN';
      return http.Response(
        jsonEncode({'isSuccess': true, 'message': 'Thu hồi thành công'}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }

    return http.Response('{"isSuccess":false}', 404);
  });
}

void main() {
  test(
    'edit sends only explicit audio changes and reads pending removal',
    () async {
      for (final detach in <bool?>[null, true, false]) {
        final service = MyReportsApiService(
          baseUrl: 'https://api.test/api',
          client: MockClient((request) async {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body.containsKey('detachAudioRecording'), detach != null);
            expect(body['detachAudioRecording'], detach);
            expect(body.containsKey('evidences'), isFalse);
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {
                  'rawId': 21,
                  'hasAudioEvidence': true,
                  'audioRemovalPending': detach ?? false,
                },
              }),
              200,
            );
          }),
        );
        addTearDown(service.close);
        final detail = await MyReportsRepository(apiService: service)
            .updateReport(
              accessToken: 'token',
              id: 21,
              description: 'Test',
              detachAudioRecording: detach,
            );
        expect(detail.hasAudioEvidence, isTrue);
        expect(detail.showAudioEvidence, detach != true);
      }
    },
  );

  test('report update exposes the backend validation message', () async {
    const message = 'Mã khu vực phải gồm 2 chữ số';
    final service = MyReportsApiService(
      baseUrl: 'https://api.test/api',
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': false,
            'message': 'Validation Error',
            'data': {'regionCode': message},
          }),
          400,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
    await expectLater(
      service.updateOwnReport(
        accessToken: 'token',
        id: 21,
        description: 'Test',
      ),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          'message',
          message,
        ),
      ),
    );
  });

  test(
    'staged restore serializes only the evidence ID, stored URL and restore flag',
    () {
      const evidence = MyReportEvidence.restoreOriginal(
        9,
        'https://private.test/stored',
      );
      expect(evidence.toUpdateJson(), {
        'evidenceId': 9,
        'fileUrl': 'https://private.test/stored',
        'restoreOriginal': true,
      });
    },
  );

  test(
    'private evidence reads signed URL and refreshes a rejected link once',
    () async {
      final paths = <String>[];
      final client = MockClient((request) async {
        paths.add(request.url.path);
        switch (request.url.path) {
          case '/expired':
            expect(request.headers.containsKey('authorization'), isFalse);
            return http.Response('', 403);
          case '/api/user/reports/21':
            expect(request.headers['authorization'], 'Bearer token');
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'rawId': 21,
                  'evidences': [
                    {
                      'id': 9,
                      'readUrl': 'https://private.test/fresh?signature=new',
                      'evidenceType': 'PNG',
                    },
                  ],
                },
              }),
              200,
            );
          case '/fresh':
            expect(request.url.queryParameters['signature'], 'new');
            return http.Response('image bytes', 200);
          default:
            fail('Unexpected request path: ${request.url.path}');
        }
      });
      final repository = MyReportsRepository(
        apiService: MyReportsApiService(
          client: client,
          baseUrl: 'https://api.test/api',
        ),
      );
      const evidence = MyReportEvidence(
        id: 9,
        evidenceType: 'PNG',
        fileUrl: 'https://private.test/public',
        readUrl: 'https://private.test/expired?signature=old',
      );
      final file = await repository.loadEvidence(
        accessToken: 'token',
        reportId: 21,
        evidence: evidence,
      );
      expect(utf8.decode(file.bytes), 'image bytes');
      expect(paths, ['/expired', '/api/user/reports/21', '/fresh']);
      expect(evidence.toUpdateJson(), {
        'evidenceId': 9,
        'restoreOriginal': false,
        'evidenceType': 'PNG',
        'fileUrl': 'https://private.test/public',
      });
      expect(
        const MyReportEvidence.restoreOriginal(
          9,
          'https://private.test/public',
        ).toUpdateJson(),
        {
          'evidenceId': 9,
          'restoreOriginal': true,
          'fileUrl': 'https://private.test/public',
        },
      );
    },
  );

  test('a second rejected signed URL stops without another refresh', () async {
    var reads = 0;
    var refreshes = 0;
    final repository = MyReportsRepository(
      apiService: MyReportsApiService(
        baseUrl: 'https://api.test/api',
        client: MockClient((request) async {
          if (request.url.host == 'private.test') {
            reads++;
            return http.Response('', 403);
          }
          refreshes++;
          return http.Response(
            jsonEncode({
              'data': {
                'evidences': [
                  {'id': 9, 'readUrl': 'https://private.test/fresh'},
                ],
              },
            }),
            200,
          );
        }),
      ),
    );
    await expectLater(
      repository.loadEvidence(
        accessToken: 'token',
        reportId: 21,
        evidence: const MyReportEvidence(
          id: 9,
          evidenceType: 'PNG',
          readUrl: 'https://private.test/expired',
        ),
      ),
      throwsException,
    );
    expect(reads, 2);
    expect(refreshes, 1);
  });

  test('missing signed URL never downloads via fileUrl', () async {
    final repository = MyReportsRepository(
      apiService: MyReportsApiService(
        client: MockClient((_) async => fail('No request should be made')),
      ),
    );
    await expectLater(
      repository.loadEvidence(
        accessToken: 'token',
        reportId: 21,
        evidence: const MyReportEvidence(
          evidenceType: 'PNG',
          fileUrl: 'https://private.test/public',
        ),
      ),
      throwsException,
    );
  });

  test(
    'restore uses PUT and reads updated evidence; failure is propagated',
    () async {
      var failRestore = false;
      final service = MyReportsApiService(
        baseUrl: 'https://api.test/api',
        client: MockClient((request) async {
          expect(request.method, 'PUT');
          expect(request.url.path, '/api/user/reports/21/evidence/9/original');
          expect(request.body, isEmpty);
          if (failRestore) return http.Response('{"success":false}', 409);
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'rawId': 21,
                'evidences': [
                  {
                    'id': 9,
                    'fileUrl': 'https://private.test/original',
                    'readUrl': 'https://private.test/signed',
                    'canRestoreOriginal': false,
                    'evidenceType': 'PNG',
                  },
                ],
              },
            }),
            200,
          );
        }),
      );
      final result = await service.restoreOriginalEvidence(
        accessToken: 'token',
        id: 21,
        evidenceId: 9,
      );
      expect(result.evidences.single.readUrl, 'https://private.test/signed');
      expect(result.evidences.single.canRestoreOriginal, isFalse);
      failRestore = true;
      await expectLater(
        service.restoreOriginalEvidence(
          accessToken: 'token',
          id: 21,
          evidenceId: 9,
        ),
        throwsException,
      );
    },
  );

  const registeredUser = AuthUser(
    id: 1,
    username: 'nguyenvana',
    email: 'a@example.com',
    fullName: 'Nguyễn Văn A',
    role: 'REGISTERED_USER',
  );

  group('Formatting helpers', () {
    test('formats clean phone target and preserves masked target', () {
      expect(
        formatReportTargetDisplay('0898421234', MyReportTargetType.phone),
        '0898 421 234',
      );
      expect(
        formatReportTargetDisplay('089.842.XXXX', MyReportTargetType.phone),
        '089.842.XXXX',
      );
    });

    test('formats Vietnamese counts and accuracy rates', () {
      expect(formatVietnameseCount(3220), '3.220');
      expect(formatAccuracyRate(93.3), '93.3%');
      expect(formatAccuracyRate(100), '100%');
    });
  });

  group('MyReportsScreen', () {
    testWidgets('shows login prompt when user is unauthenticated', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          home: const MyReportsScreen(),
          client: _createDefaultMockClient(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Đăng nhập để xem báo cáo'), findsOneWidget);
      expect(find.text('Đăng nhập'), findsOneWidget);
    });

    testWidgets('renders web metrics, status tabs, and tracking cards', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          home: const MyReportsScreen(),
          user: registeredUser,
          client: _createDefaultMockClient(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Báo cáo của tôi'), findsOneWidget);
      expect(find.text('Tổng báo cáo đã gửi'), findsOneWidget);
      expect(find.text('18'), findsAtLeastNWidgets(1));
      expect(find.textContaining('3.220'), findsOneWidget);
      expect(find.text('Tỷ lệ chính xác'), findsNothing);
      expect(find.text('Điểm uy tín tích lũy'), findsNothing);

      expect(find.text('Đang chờ duyệt'), findsWidgets);
      expect(find.text('Đang kiểm duyệt'), findsOneWidget);
      expect(find.text('Đã vào Blacklist'), findsOneWidget);
      expect(find.text('Đã thu hồi'), findsOneWidget);
      expect(find.text('Bị từ chối'), findsOneWidget);

      expect(find.text('Báo cáo 8492'), findsOneWidget);
      expect(find.text('0898 421 234'), findsOneWidget);
      expect(find.text('Báo cáo 8488'), findsOneWidget);
    });

    testWidgets('filters reports when tapping status pill', (tester) async {
      Uri? lastTrackingUri;
      final client = _createDefaultMockClient(
        onRequest: (method, url, _) {
          if (url.path.endsWith('/user/reports/tracking')) {
            lastTrackingUri = url;
          }
        },
      );

      await tester.pumpWidget(
        _wrapApp(
          home: const MyReportsScreen(),
          user: registeredUser,
          client: client,
        ),
      );
      await tester.pumpAndSettle();

      final approvedPill = find.byKey(
        const ValueKey('my_reports_status_approved'),
      );
      await tester.ensureVisible(approvedPill);
      await tester.pumpAndSettle();
      await tester.tap(approvedPill);
      await tester.pumpAndSettle();

      expect(lastTrackingUri?.queryParameters['status'], 'APPROVED');
      expect(find.text('Báo cáo 8492'), findsOneWidget);
      expect(find.text('Báo cáo 8488'), findsNothing);
    });

    testWidgets('opens MyReportsScreen from GuestMenu', (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          home: Scaffold(
            body: const Text('Home'),
            endDrawer: const GuestMenu(user: registeredUser),
          ),
          user: registeredUser,
          client: _createDefaultMockClient(),
        ),
      );
      await tester.pumpAndSettle();

      final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold));
      scaffoldState.openEndDrawer();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Báo cáo của tôi'));
      await tester.pumpAndSettle();

      expect(find.text('Tổng báo cáo đã gửi'), findsOneWidget);
    });
  });

  group('MyReportDetailScreen', () {
    for (final published in [false, true]) {
      testWidgets(
        'approved evidence on a narrow screen (published: $published)',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(320, 700));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final downloads = <String>[];
          final fallback = _createDefaultMockClient();
          final client = MockClient((request) async {
            if (request.url.host == 'example.com') {
              downloads.add(request.url.path);
              return http.Response('', 500);
            }
            final response = await fallback.get(
              request.url,
              headers: request.headers,
            );
            if (!request.url.path.endsWith('/user/reports/8488')) {
              return response;
            }
            final body = jsonDecode(response.body) as Map<String, dynamic>;
            final data = body['data'] as Map<String, dynamic>;
            data['status'] = 'APPROVED';
            data['evidences'] = [
              {
                'id': 21,
                'evidenceType': 'PNG',
                'fileName': 'anh-thu-nhat.png',
                'readUrl': 'https://example.com/original.png',
                if (published)
                  'publishedReadUrl': 'https://example.com/public.png',
              },
              {
                'id': 22,
                'evidenceType': 'PNG',
                'fileName': 'anh-thu-hai.png',
                'readUrl': 'https://example.com/other.png',
              },
            ];
            return http.Response(
              jsonEncode(body),
              200,
              headers: response.headers,
            );
          });
          await tester.pumpWidget(
            _wrapApp(
              home: const MyReportDetailScreen(
                reportId: 8488,
                accessToken: 'test-token',
              ),
              user: registeredUser,
              client: client,
            ),
          );
          await tester.pumpAndSettle();
          final filename = find.text('anh-thu-nhat.png');
          await tester.ensureVisible(filename);
          await tester.pumpAndSettle();

          final thumbnails = tester.widgetList<MyReportEvidenceThumbnail>(
            find.byType(MyReportEvidenceThumbnail),
          );
          expect(
            thumbnails.map((item) => item.url),
            containsAll([
              'https://example.com/${published ? 'public' : 'original'}.png',
              'https://example.com/other.png',
            ]),
          );
          expect(
            find.byType(PublishedEvidenceTag),
            findsNWidgets(published ? 1 : 0),
          );
          expect(
            find.byType(PublishedEvidenceNotice),
            findsNWidgets(published ? 1 : 0),
          );
          expect(find.byTooltip('Thử tải lại ảnh thu nhỏ'), findsWidgets);

          await tester.tap(filename);
          await tester.pumpAndSettle();
          expect(downloads.last, published ? '/public.png' : '/original.png');
          final dialog = find.byType(Dialog);
          expect(
            find.descendant(
              of: dialog,
              matching: find.byType(PublishedEvidenceNotice),
            ),
            findsNWidgets(published ? 1 : 0),
          );
          expect(
            find.descendant(
              of: dialog,
              matching: find.byType(PublishedEvidenceTag),
            ),
            findsNWidgets(published ? 1 : 0),
          );
          expect(find.text('Không tải được ảnh minh chứng.'), findsOneWidget);
          await tester.tap(find.text('Thử lại'));
          await tester.pumpAndSettle();
          expect(downloads.length, 2);
          if (published) {
            final publicChip = find.widgetWithText(ChoiceChip, 'Ảnh công khai');
            expect(tester.widget<ChoiceChip>(publicChip).selected, isTrue);
            await tester.tap(find.text('Ảnh gốc'));
            await tester.pumpAndSettle();
            expect(downloads.last, '/original.png');
            expect(
              find.descendant(
                of: dialog,
                matching: find.byType(PublishedEvidenceTag),
              ),
              findsNothing,
            );
            expect(
              find.descendant(
                of: dialog,
                matching: find.byType(PublishedEvidenceNotice),
              ),
              findsNothing,
            );
          } else {
            expect(find.byType(ChoiceChip), findsNothing);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('edits and withdraws pending report', (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          home: const MyReportDetailScreen(
            reportId: 8488,
            accessToken: 'test-token',
          ),
          user: registeredUser,
          client: _createDefaultMockClient(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Báo cáo 8488'), findsWidgets);
      expect(find.text('Mô tả ngắn gọn hành vi'), findsOneWidget);
      expect(find.text('Tệp minh chứng'), findsOneWidget);
      expect(find.text('Lịch sử kiểm duyệt'), findsOneWidget);

      await tester.tap(find.text('Chỉnh sửa'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'Nội dung mô tả đã được cập nhật chi tiết hơn.',
      );
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(find.text('Bỏ thay đổi?'), findsOneWidget);
      await tester.tap(find.text('Tiếp tục chỉnh sửa'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Nội dung mô tả đã được cập nhật chi tiết hơn.',
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Bỏ thay đổi?'), findsOneWidget);
      await tester.tap(find.text('Bỏ thay đổi'));
      await tester.pumpAndSettle();
      expect(find.text('Chỉnh sửa báo cáo'), findsNothing);
      expect(find.text('Báo cáo 8488'), findsWidgets);

      await tester.tap(find.text('Chỉnh sửa'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'Nội dung mô tả đã được cập nhật chi tiết hơn.',
      );
      await tester.tap(find.text('Lưu thay đổi'));
      await tester.pumpAndSettle();

      expect(
        find.text('Nội dung mô tả đã được cập nhật chi tiết hơn.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Thu hồi'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Xác nhận thu hồi'));
      await tester.pumpAndSettle();

      expect(find.text('Đã thu hồi'), findsOneWidget);
      expect(find.text('Chỉnh sửa'), findsNothing);
    });

    testWidgets(
      'shows login popup on 401 when saving edits and navigates to LoginScreen',
      (tester) async {
        final client = MockClient((request) async {
          if (request.method == 'PUT' &&
              request.url.path.endsWith('/user/reports/8488')) {
            return http.Response(
              jsonEncode({'isSuccess': false, 'message': 'Unauthorized'}),
              401,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response('{}', 404);
        });
        final repository = MyReportsRepository(
          apiService: MyReportsApiService(
            baseUrl: 'http://localhost:8080/api',
            client: client,
          ),
        );
        const detail = MyReportDetail(
          id: '#RPT-8488',
          rawId: 8488,
          targetType: MyReportTargetType.bank,
          targetValue: '190362198888',
          category: 'Tuyển CTV lừa nạp tiền',
          categoryId: 2,
          description: 'Mô tả ban đầu.',
          regionCode: '01',
          status: MyReportStatus.pending,
          createdAt: null,
          updatedAt: null,
          evidences: [],
          moderationHistory: [],
        );

        await tester.pumpWidget(
          _wrapApp(
            user: registeredUser,
            client: client,
            home: EditMyReportScreen(
              detail: detail,
              accessToken: 'test-token',
              repository: repository,
              categories: const [],
              regions: const [],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Lưu thay đổi'));
        await tester.pumpAndSettle();

        expect(find.text('Phiên đăng nhập đã hết hạn'), findsOneWidget);
        expect(
          find.text('Vui lòng đăng nhập lại để tiếp tục.'),
          findsOneWidget,
        );

        await tester.tap(find.text('Đăng nhập'));
        await tester.pumpAndSettle();

        expect(find.byType(LoginScreen), findsOneWidget);
      },
    );

    test(
      'readAcceptedEvidenceFiles validates count and size before reading streams',
      () async {
        var oversizedStreamRead = false;
        var excessStreamRead = false;

        final files = [
          PlatformFile(
            name: 'too-big.png',
            size: 5 * 1024 * 1024 + 1,
            readStream: Stream.multi((controller) {
              oversizedStreamRead = true;
              controller.add([1, 2, 3]);
              controller.close();
            }),
          ),
          PlatformFile(
            name: 'valid.png',
            size: 4,
            readStream: Stream.value(Uint8List.fromList([1, 2, 3, 4])),
          ),
          PlatformFile(
            name: 'excess.jpg',
            size: 3,
            readStream: Stream.multi((controller) {
              excessStreamRead = true;
              controller.add([7, 8, 9]);
              controller.close();
            }),
          ),
        ];

        final oversizedOnly = await readAcceptedEvidenceFiles([
          files.first,
        ], existingCount: 0);
        expect(oversizedOnly.accepted, isEmpty);
        expect(
          oversizedOnly.rejectReason,
          'Chọn tệp PNG, JPG hoặc PDF không quá 5 MB.',
        );
        expect(oversizedStreamRead, isFalse);

        final outcome = await readAcceptedEvidenceFiles(
          files,
          existingCount: 4,
        );

        expect(outcome.accepted, hasLength(1));
        expect(outcome.accepted.single.fileName, 'valid.png');
        expect(outcome.accepted.single.bytes, Uint8List.fromList([1, 2, 3, 4]));
        expect(outcome.rejectReason, 'Tối đa 5 bằng chứng.');
        expect(oversizedStreamRead, isFalse);
        expect(excessStreamRead, isFalse);
      },
    );
  });
}
