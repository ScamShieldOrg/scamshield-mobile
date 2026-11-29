import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scamshield_mobile/app/auth_state.dart';
import 'package:scamshield_mobile/app/user_quota_state.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/data/models/auth_session.dart';
import 'package:scamshield_mobile/data/models/auth_user.dart';
import 'package:scamshield_mobile/data/models/my_report_models.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/repositories/my_reports_repository.dart';
import 'package:scamshield_mobile/data/repositories/user_quota_repository.dart';
import 'package:scamshield_mobile/data/services/my_reports_api_service.dart';
import 'package:scamshield_mobile/data/services/session_storage_service.dart';
import 'package:scamshield_mobile/data/services/user_quota_api_service.dart';
import 'package:scamshield_mobile/ui/my_reports/my_report_detail_screen.dart';
import 'package:scamshield_mobile/ui/my_reports/my_reports_formatting.dart';
import 'package:scamshield_mobile/ui/my_reports/my_reports_screen.dart';
import 'package:scamshield_mobile/ui/shared/guest_menu.dart';

Widget _wrapApp({
  required Widget home,
  AuthUser? user,
  required http.Client client,
}) {
  final authRepository = AuthRepository(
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

      expect(find.text('#RPT-8492'), findsOneWidget);
      expect(find.text('0898 421 234'), findsOneWidget);
      expect(find.text('#RPT-8488'), findsOneWidget);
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
      expect(find.text('#RPT-8492'), findsOneWidget);
      expect(find.text('#RPT-8488'), findsNothing);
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

      expect(find.text('Báo cáo #RPT-8488'), findsOneWidget);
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
      expect(find.text('Báo cáo #RPT-8488'), findsOneWidget);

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
  });
}
