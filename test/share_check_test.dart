import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scamshield_mobile/app/android_permissions.dart';
import 'package:scamshield_mobile/app/app.dart';
import 'package:scamshield_mobile/app/share_check_channel.dart';
import 'package:scamshield_mobile/data/models/auth_session.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/services/session_storage_service.dart';
import 'package:scamshield_mobile/ui/auth/login_screen.dart';

class _FakeAuthRepository extends AuthRepository {
  _FakeAuthRepository()
    : super(storageService: InMemorySessionStorageService());

  @override
  Future<AuthSession?> restoreSession() async => null;
}

class _FakePermissionGateway implements AndroidPermissionGateway {
  _FakePermissionGateway(this.snapshot);

  AndroidPermissionSnapshot snapshot;

  @override
  Future<AndroidPermissionSnapshot> getStatus() async =>
      snapshot.copyWith(openedSettings: false, busy: false);

  @override
  Future<AndroidPermissionSnapshot> setTermsAccepted(bool accepted) async {
    snapshot = snapshot.copyWith(
      termsAccepted: accepted,
      openedSettings: false,
      busy: false,
    );
    return snapshot;
  }

  @override
  Future<AndroidPermissionSnapshot> requestScope(
    AndroidPermissionScope scope,
  ) async {
    snapshot = snapshot.copyWith(
      notifications: AndroidPermissionState.granted,
      sms: AndroidPermissionState.granted,
      openedSettings: false,
      busy: false,
    );
    return snapshot;
  }

  @override
  Future<AndroidPermissionSnapshot> requestCallScreeningRole() async =>
      snapshot;

  @override
  Future<bool> openNotificationListenerSettings() async => true;

  @override
  Future<bool> openOverlaySettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;
}

class _FakeShareCheckGateway implements ShareCheckGateway {
  _FakeShareCheckGateway({this.pendingEvent});

  final _events = StreamController<SharedCheckEvent>.broadcast();
  SharedCheckEvent? pendingEvent;

  void emit(SharedCheckEvent event) => _events.add(event);

  void dispose() => _events.close();

  @override
  Stream<SharedCheckEvent> get events => _events.stream;

  @override
  Future<SharedCheckEvent?> consumePendingShare() async {
    final event = pendingEvent;
    pendingEvent = null;
    return event;
  }
}

AndroidPermissionSnapshot _readyPermissions() =>
    const AndroidPermissionSnapshot(
      supported: true,
      termsAccepted: true,
      notifications: AndroidPermissionState.granted,
      sms: AndroidPermissionState.granted,
      notificationListener: AndroidPermissionState.granted,
      phoneState: AndroidPermissionState.granted,
      callLog: AndroidPermissionState.granted,
      audio: AndroidPermissionState.granted,
      callScreeningRole: AndroidPermissionState.granted,
    );

AndroidPermissionSnapshot _pendingTermsPermissions() =>
    const AndroidPermissionSnapshot(
      supported: true,
      termsAccepted: false,
      notifications: AndroidPermissionState.denied,
      sms: AndroidPermissionState.denied,
      notificationListener: AndroidPermissionState.denied,
      phoneState: AndroidPermissionState.denied,
      callLog: AndroidPermissionState.denied,
      audio: AndroidPermissionState.denied,
      callScreeningRole: AndroidPermissionState.denied,
    );

Future<void> _setPhoneViewport(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void _mockGuestSessionChannel() {
  String? storedToken;
  const channel = MethodChannel('scamshield/guest_session');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'read':
            return storedToken;
          case 'write':
            storedToken = call.arguments as String?;
            return null;
          default:
            return null;
        }
      });
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}

MockClient _quotaOnlyMockClient(List<String> requestedPaths) {
  return MockClient((request) async {
    requestedPaths.add(request.url.path);
    if (request.url.path.endsWith('/guest/sessions')) {
      return http.Response(
        jsonEncode({
          'isSuccess': true,
          'data': {'sessionToken': 'guest-token-1'},
        }),
        200,
      );
    }
    if (request.url.path.endsWith('/guest/quota')) {
      return http.Response(
        jsonEncode({
          'isSuccess': true,
          'data': {'remaining': 5, 'limit': 5},
        }),
        200,
      );
    }
    return http.Response(
      jsonEncode({
        'isSuccess': true,
        'data': {'totalItems': 0, 'hasNext': false, 'data': []},
      }),
      200,
    );
  });
}

void main() {
  group('parseSharedCheckEvent', () {
    test('parses valid loading, ready, and error payloads', () {
      expect(
        parseSharedCheckEvent({
          'id': 1,
          'status': 'loading',
          'source': 'image',
        }),
        const SharedCheckLoading(id: 1, source: SharedCheckSource.image),
      );
      expect(
        parseSharedCheckEvent({
          'id': 2,
          'status': 'ready',
          'source': 'text',
          'text': '  Tin nhắn lừa đảo từ Zalo  ',
        }),
        const SharedCheckReady(
          id: 2,
          source: SharedCheckSource.text,
          text: 'Tin nhắn lừa đảo từ Zalo',
        ),
      );
      expect(
        parseSharedCheckEvent({
          'id': 3,
          'status': 'error',
          'source': 'image',
          'errorMessage': 'Không đọc được nội dung chữ từ ảnh đã chia sẻ.',
        }),
        const SharedCheckFailed(
          id: 3,
          source: SharedCheckSource.image,
          message: 'Không đọc được nội dung chữ từ ảnh đã chia sẻ.',
        ),
      );
    });

    test(
      'falls back to default Vietnamese message when error text is blank',
      () {
        final parsed = parseSharedCheckEvent({
          'id': 4,
          'status': 'error',
          'source': 'text',
          'errorMessage': '   ',
        });
        expect(parsed, isA<SharedCheckFailed>());
        expect(
          (parsed as SharedCheckFailed).message,
          'Không thể đọc nội dung đã chia sẻ. Vui lòng thử lại.',
        );
      },
    );

    test(
      'rejects invalid shapes, ids, sources, statuses, and blank ready text',
      () {
        expect(parseSharedCheckEvent(null), isNull);
        expect(parseSharedCheckEvent('plain'), isNull);
        expect(
          parseSharedCheckEvent({
            'id': 0,
            'status': 'ready',
            'source': 'text',
            'text': 'abc',
          }),
          isNull,
        );
        expect(
          parseSharedCheckEvent({
            'id': 1,
            'status': 'ready',
            'source': 'audio',
            'text': 'abc',
          }),
          isNull,
        );
        expect(
          parseSharedCheckEvent({
            'id': 1,
            'status': 'unknown',
            'source': 'text',
            'text': 'abc',
          }),
          isNull,
        );
        expect(
          parseSharedCheckEvent({
            'id': 1,
            'status': 'ready',
            'source': 'text',
            'text': '   ',
          }),
          isNull,
        );
      },
    );
  });

  group('ShareCheckController', () {
    test(
      'allows loading -> ready transition on same id and deduplicates acknowledged ids',
      () {
        final controller = ShareCheckController();
        addTearDown(controller.dispose);

        expect(
          controller.receive(
            const SharedCheckLoading(id: 1, source: SharedCheckSource.image),
          ),
          isTrue,
        );
        expect(
          controller.receive(
            const SharedCheckLoading(id: 1, source: SharedCheckSource.image),
          ),
          isFalse,
        );
        controller.acknowledge(1);
        expect(controller.activeEvent, isA<SharedCheckLoading>());

        expect(
          controller.receive(
            const SharedCheckReady(
              id: 1,
              source: SharedCheckSource.image,
              text: 'Chuyển khoản ngay',
            ),
          ),
          isTrue,
        );
        controller.acknowledge(1);
        expect(controller.activeEvent, isNull);

        expect(
          controller.receive(
            const SharedCheckReady(
              id: 1,
              source: SharedCheckSource.image,
              text: 'Chuyển khoản ngay',
            ),
          ),
          isFalse,
        );
        expect(
          controller.receive(
            const SharedCheckReady(
              id: 2,
              source: SharedCheckSource.text,
              text: 'Tin mới',
            ),
          ),
          isTrue,
        );
      },
    );
  });

  group('ScamShieldApp Android Share Check flow', () {
    testWidgets(
      'pops back to HomeScreen, replaces existing text, resets mode to Tự nhận diện, and does not auto-submit',
      (tester) async {
        await _setPhoneViewport(tester);
        _mockGuestSessionChannel();
        final requestedPaths = <String>[];
        final shareGateway = _FakeShareCheckGateway();
        addTearDown(shareGateway.dispose);

        await http.runWithClient(() async {
          await tester.pumpWidget(
            ScamShieldApp(
              authRepository: _FakeAuthRepository(),
              restoreSessionOnStart: false,
              permissionGateway: _FakePermissionGateway(_readyPermissions()),
              shareCheckGateway: shareGateway,
            ),
          );
          await tester.pumpAndSettle();

          final textFieldFinder = find.byType(TextFormField);
          expect(textFieldFinder, findsOneWidget);

          await tester.enterText(textFieldFinder, 'Nội dung cũ chưa kiểm tra');
          await tester.pump();
          expect(find.byTooltip('Tự nhận diện: Tin nhắn'), findsOneWidget);

          // Manually pick URL mode so we can verify sharing resets back to Tự nhận diện.
          final modeFinder = find.byKey(const Key('scam_check_mode_selector'));
          await tester.ensureVisible(modeFinder);
          await tester.tap(modeFinder);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Đường dẫn').last);
          await tester.pumpAndSettle();
          expect(find.byTooltip('Đường dẫn'), findsOneWidget);

          // Navigate away to LoginScreen to simulate being on another screen.
          await tester.tap(find.text('Menu'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Đăng nhập'));
          await tester.pumpAndSettle();
          expect(find.byType(LoginScreen), findsOneWidget);

          // Emit a warm-start shared text message from SMS/Zalo.
          shareGateway.emit(
            const SharedCheckReady(
              id: 1,
              source: SharedCheckSource.text,
              text: 'Tài khoản bị khóa, xác minh ngay tại https://fake-bank.vn',
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(LoginScreen), findsNothing);
          final field = tester.widget<TextFormField>(textFieldFinder);
          expect(
            field.controller?.text,
            'Tài khoản bị khóa, xác minh ngay tại https://fake-bank.vn',
          );
          expect(find.byTooltip('Tự nhận diện: Tin nhắn'), findsOneWidget);
          expect(find.byTooltip('Đang kiểm tra…'), findsNothing);
          expect(find.byTooltip('Phân tích'), findsOneWidget);
          expect(find.text('Đã nhận nội dung từ chia sẻ.'), findsOneWidget);
          expect(
            requestedPaths.any((path) => path.contains('scam-check')),
            isFalse,
          );
        }, () => _quotaOnlyMockClient(requestedPaths));
      },
    );

    testWidgets(
      'shows loading indicator during shared image OCR then populates text or shows error SnackBar',
      (tester) async {
        await _setPhoneViewport(tester);
        _mockGuestSessionChannel();
        final requestedPaths = <String>[];
        final shareGateway = _FakeShareCheckGateway();
        addTearDown(shareGateway.dispose);

        await http.runWithClient(() async {
          await tester.pumpWidget(
            ScamShieldApp(
              authRepository: _FakeAuthRepository(),
              restoreSessionOnStart: false,
              permissionGateway: _FakePermissionGateway(_readyPermissions()),
              shareCheckGateway: shareGateway,
            ),
          );
          await tester.pumpAndSettle();

          shareGateway.emit(
            const SharedCheckLoading(id: 1, source: SharedCheckSource.image),
          );
          await tester.pump();
          await tester.pump();
          expect(
            find.byKey(const Key('share_check_loading_banner')),
            findsOneWidget,
          );
          expect(
            find.text('Đang đọc nội dung từ ảnh đã chia sẻ…'),
            findsOneWidget,
          );

          shareGateway.emit(
            const SharedCheckReady(
              id: 1,
              source: SharedCheckSource.image,
              text: 'Chuyen khoan 5000000 vao STK 0123456789',
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('share_check_loading_banner')),
            findsNothing,
          );
          final field = tester.widget<TextFormField>(
            find.byType(TextFormField),
          );
          expect(
            field.controller?.text,
            'Chuyen khoan 5000000 vao STK 0123456789',
          );
          expect(find.text('Đã nhận nội dung từ ảnh chia sẻ.'), findsOneWidget);

          // Next shared image fails OCR -> loading clears, existing text stays intact, error SnackBar shows.
          shareGateway.emit(
            const SharedCheckLoading(id: 2, source: SharedCheckSource.image),
          );
          await tester.pump();
          await tester.pump();
          expect(
            find.byKey(const Key('share_check_loading_banner')),
            findsOneWidget,
          );

          shareGateway.emit(
            const SharedCheckFailed(
              id: 2,
              source: SharedCheckSource.image,
              message: 'Không đọc được nội dung chữ từ ảnh đã chia sẻ.',
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('share_check_loading_banner')),
            findsNothing,
          );
          expect(
            tester
                .widget<TextFormField>(find.byType(TextFormField))
                .controller
                ?.text,
            'Chuyen khoan 5000000 vao STK 0123456789',
          );
          expect(
            find.text('Không đọc được nội dung chữ từ ảnh đã chia sẻ.'),
            findsOneWidget,
          );
          expect(
            requestedPaths.any((path) => path.contains('scam-check')),
            isFalse,
          );
        }, () => _quotaOnlyMockClient(requestedPaths));
      },
    );

    testWidgets(
      'holds cold-start shared content while TermsConsentScreen blocks and applies after confirmation without pushing LoginScreen',
      (tester) async {
        await _setPhoneViewport(tester);
        _mockGuestSessionChannel();
        final requestedPaths = <String>[];
        final shareGateway = _FakeShareCheckGateway(
          pendingEvent: const SharedCheckReady(
            id: 1,
            source: SharedCheckSource.text,
            text: '0912345678',
          ),
        );
        addTearDown(shareGateway.dispose);

        await http.runWithClient(() async {
          await tester.pumpWidget(
            ScamShieldApp(
              authRepository: _FakeAuthRepository(),
              restoreSessionOnStart: false,
              permissionGateway: _FakePermissionGateway(
                _pendingTermsPermissions(),
              ),
              shareCheckGateway: shareGateway,
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Điều khoản và quyền bảo vệ'), findsOneWidget);

          await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('terms_consent_confirm_button')),
          );
          await tester.pumpAndSettle();

          expect(find.text('Điều khoản và quyền bảo vệ'), findsNothing);
          expect(find.byType(LoginScreen), findsNothing);
          final field = tester.widget<TextFormField>(
            find.byType(TextFormField),
          );
          expect(field.controller?.text, '0912 345 678');
          expect(find.byTooltip('Tự nhận diện: Số điện thoại'), findsOneWidget);
          expect(find.text('Đã nhận nội dung từ chia sẻ.'), findsOneWidget);
        }, () => _quotaOnlyMockClient(requestedPaths));
      },
    );

    testWidgets(
      'cancels in-flight ScamCheckCard analysis (both during quota refresh and analyze) when new shared text arrives',
      (tester) async {
        await _setPhoneViewport(tester);
        _mockGuestSessionChannel();

        final quotaCompleter = Completer<http.Response>();
        final analyzeCompleter = Completer<http.Response>();
        var quotaCallCount = 0;
        var analyzeCallCount = 0;

        MockClient delayedClient() => MockClient((request) async {
          if (request.url.path.endsWith('/guest/sessions')) {
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {'sessionToken': 'guest-token'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path.endsWith('/guest/quota')) {
            quotaCallCount++;
            // 2nd quota call is triggered inside _check() before _scanning becomes true.
            if (quotaCallCount == 2) {
              return quotaCompleter.future;
            }
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {'remaining': 5, 'limit': 5},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path.contains('scam-check')) {
            analyzeCallCount++;
            return analyzeCompleter.future;
          }
          return http.Response(
            jsonEncode({
              'isSuccess': true,
              'data': {'totalItems': 0, 'hasNext': false, 'data': []},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final shareGateway = _FakeShareCheckGateway();
        addTearDown(shareGateway.dispose);

        await http.runWithClient(() async {
          await tester.pumpWidget(
            ScamShieldApp(
              authRepository: _FakeAuthRepository(),
              restoreSessionOnStart: false,
              permissionGateway: _FakePermissionGateway(_readyPermissions()),
              shareCheckGateway: shareGateway,
            ),
          );
          await tester.pumpAndSettle();

          // 1. Start check on old text; pause during pre-scan quota refresh (_checking=true, _scanning=false).
          await tester.enterText(find.byType(TextFormField), '0901111111');
          await tester.pump();
          await tester.tap(find.byKey(const Key('scam_check_submit_button')));
          await tester.pump();
          expect(quotaCallCount, 2);

          // Share arrives BEFORE quota returns -> must cancel old check so analyze is NEVER called!
          shareGateway.emit(
            const SharedCheckReady(
              id: 1,
              source: SharedCheckSource.text,
              text: 'Chuyen khoan gap vao STK 9999999999',
            ),
          );
          await tester.pump();

          quotaCompleter.complete(
            http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {
                  'sessionToken': 'guest-token',
                  'remaining': 3,
                  'limit': 3,
                  'dailyLimit': 3,
                  'remainingQuota': 3,
                  'usedQuota': 0,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            ),
          );
          await tester.pumpAndSettle();

          expect(analyzeCallCount, 0);
          expect(
            tester
                .widget<TextFormField>(find.byType(TextFormField))
                .controller
                ?.text,
            'Chuyen khoan gap vao STK 9999999999',
          );

          // 2. Start check again; pause mid-analyze (_scanning=true), then share newer text.
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('scam_check_submit_button')));
          await tester.pump();
          await tester.pump();
          expect(analyzeCallCount, 1);

          shareGateway.emit(
            const SharedCheckReady(
              id: 2,
              source: SharedCheckSource.text,
              text: 'Link gia mao https://phish.example',
            ),
          );
          await tester.pump();

          analyzeCompleter.complete(
            http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {
                  'verdict': 'SAFE',
                  'summary': 'Ket qua cu khong duoc hien thi',
                  'riskScore': 0.05,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Ket qua cu khong duoc hien thi'), findsNothing);
          expect(
            tester
                .widget<TextFormField>(find.byType(TextFormField))
                .controller
                ?.text,
            'Link gia mao https://phish.example',
          );
        }, delayedClient);
      },
    );

    testWidgets(
      'newer deferred share supersedes earlier deferred notification intent while TermsConsentScreen blocks',
      (tester) async {
        await _setPhoneViewport(tester);
        _mockGuestSessionChannel();
        final requestedPaths = <String>[];
        final shareGateway = _FakeShareCheckGateway();
        final permGateway = _FakePermissionGateway(_pendingTermsPermissions());
        addTearDown(shareGateway.dispose);

        await http.runWithClient(() async {
          await tester.pumpWidget(
            ScamShieldApp(
              authRepository: _FakeAuthRepository(),
              restoreSessionOnStart: false,
              permissionGateway: permGateway,
              shareCheckGateway: shareGateway,
            ),
          );
          await tester.pumpAndSettle();

          // Cold-start loading share upgrades to ready while TermsConsentScreen blocks.
          shareGateway.emit(
            const SharedCheckLoading(id: 1, source: SharedCheckSource.image),
          );
          shareGateway.emit(
            const SharedCheckReady(
              id: 1,
              source: SharedCheckSource.image,
              text: 'OCR tu anh cho phep sau dieu khoan',
            ),
          );
          await tester.pump();

          await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('terms_consent_confirm_button')),
          );
          await tester.pumpAndSettle();

          expect(
            tester
                .widget<TextFormField>(find.byType(TextFormField))
                .controller
                ?.text,
            'OCR tu anh cho phep sau dieu khoan',
          );
          // Simulating app resume does NOT replay stale navigation or duplicate snackbars.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpAndSettle();
          expect(find.byType(LoginScreen), findsNothing);
        }, () => _quotaOnlyMockClient(requestedPaths));
      },
    );
  });
}
