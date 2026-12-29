import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/ui/home/home_screen.dart';
import 'package:scamshield_mobile/ui/home/scam_check_error_callout.dart';
import 'package:scamshield_mobile/ui/home/scam_check_loading_card.dart';
import 'package:scamshield_mobile/ui/home/scam_check_result_card.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_logo.dart';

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

void main() {
  testWidgets(
    'idle starter chips fill input, show scopeNote/entity pills, and Undo restores cleared text',
    (tester) async {
      _mockGuestSessionChannel();
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final client = MockClient((request) async {
        if (request.url.path.endsWith('/guest/sessions')) {
          return http.Response(
            jsonEncode({
              'isSuccess': true,
              'data': {'sessionToken': 'guest-1'},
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
        return http.Response(jsonEncode({'isSuccess': true, 'data': {}}), 200);
      });

      await http.runWithClient(() async {
        await tester.pumpWidget(
          MaterialApp(theme: AppTheme.light, home: const HomeScreen()),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('scam_check_starter_chips')),
          findsOneWidget,
        );
        expect(find.byType(ScamShieldLogo), findsOneWidget);
        expect(find.text('Cảnh báo lừa đảo'), findsNothing);
        expect(find.text('5/5'), findsOneWidget);

        // Tap phone starter chip -> fills phone & shows scopeNote
        final phoneChip = find.byKey(const Key('starter_chip_unknown-phone'));
        await tester.ensureVisible(phoneChip);
        await tester.pumpAndSettle();
        await tester.tap(phoneChip);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('scam_check_scope_note')), findsOneWidget);
        expect(find.byKey(const Key('scam_check_starter_chips')), findsNothing);

        // Clear -> shows Undo bar -> Undo restores text
        await tester.tap(find.byKey(const Key('scam_check_clear_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('scam_check_undo_bar')), findsOneWidget);

        await tester.tap(find.byKey(const Key('scam_check_undo_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('scam_check_undo_bar')), findsNothing);
        expect(find.text('0912 345 678'), findsOneWidget);

        // Clear again and wait out timer cleanup
        await tester.tap(find.byKey(const Key('scam_check_clear_button')));
        await tester.pump(const Duration(seconds: 8));
        expect(find.byKey(const Key('scam_check_undo_bar')), findsNothing);
      }, () => client);
    },
  );

  testWidgets(
    'active state shows loading card, result on top with bottom dock composer, stale notice on edit, and reset to idle',
    (tester) async {
      _mockGuestSessionChannel();
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final analyzeCompleter = Completer<http.Response>();
      var remaining = 5;

      final client = MockClient((request) async {
        if (request.url.path.endsWith('/guest/sessions')) {
          return http.Response(
            jsonEncode({
              'isSuccess': true,
              'data': {'sessionToken': 'guest-2'},
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/guest/quota')) {
          return http.Response(
            jsonEncode({
              'isSuccess': true,
              'data': {'remaining': remaining, 'limit': 5},
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/scam-checks')) {
          remaining = 4;
          return analyzeCompleter.future;
        }
        return http.Response(jsonEncode({'isSuccess': true, 'data': {}}), 200);
      });

      await http.runWithClient(() async {
        await tester.pumpWidget(
          MaterialApp(theme: AppTheme.light, home: const HomeScreen()),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('scam_check_input_field')),
          'Vietcombank thong bao khoa tai khoan tai https://fake-vcb-test.xyz',
        );
        await tester.pumpAndSettle();

        expect(find.text('1 liên kết'), findsOneWidget);

        await tester.tap(find.byKey(const Key('scam_check_submit_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Active stage: loading card on top, bottom dock at bottom, HomeIntro/ScamWarnings hidden
        expect(
          find.byKey(const Key('scam_check_active_layout')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('scam_check_bottom_dock')), findsOneWidget);
        expect(find.byType(ScamCheckLoadingCard), findsOneWidget);
        expect(find.text('Cảnh báo lừa đảo'), findsNothing);

        // Complete analysis
        analyzeCompleter.complete(
          http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'isSuccess': true,
                'data': {
                  'verdict': 'DANGEROUS',
                  'explanation': 'Phát hiện liên kết giả mạo ngân hàng.',
                  'safetyGuidance':
                      'Không bấm vào đường dẫn và không cung cấp OTP.',
                  'aiDetails': {
                    'verdict': {
                      'riskLevel': 'DANGEROUS',
                      'riskScore': 95,
                      'scamType': 'Mạo danh ngân hàng',
                      'summary':
                          'Tin nhắn giả mạo ngân hàng đe dọa khóa tài khoản.',
                    },
                  },
                },
              }),
            ),
            200,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ScamCheckResultCard), findsOneWidget);
        expect(find.byKey(const Key('scam_check_stale_banner')), findsNothing);
        expect(find.text('4/5'), findsOneWidget);

        // Edit composer input -> keeps result card and shows stale banner
        await tester.enterText(
          find.byKey(const Key('scam_check_input_field')),
          'Nội dung mới đã chỉnh sửa',
        );
        await tester.pumpAndSettle();
        expect(find.byType(ScamCheckResultCard), findsOneWidget);
        expect(
          find.byKey(const Key('scam_check_stale_banner')),
          findsOneWidget,
        );

        // Tap "Kiểm tra mới" -> returns to idle
        await tester.tap(find.byKey(const Key('scam_check_reset_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('scam_check_active_layout')), findsNothing);
        expect(
          find.byKey(const Key('scam_check_starter_chips')),
          findsOneWidget,
        );
        expect(find.byType(ScamShieldLogo), findsOneWidget);
      }, () => client);
    },
  );

  testWidgets('error callout preserves draft and 1-tap retry succeeds', (
    tester,
  ) async {
    _mockGuestSessionChannel();
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var attempts = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/guest/sessions')) {
        return http.Response(
          jsonEncode({
            'isSuccess': true,
            'data': {'sessionToken': 'guest-3'},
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
      if (request.url.path.endsWith('/scam-checks')) {
        attempts++;
        if (attempts == 1) {
          return http.Response(
            jsonEncode({'isSuccess': false, 'message': 'Upstream failed'}),
            500,
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'isSuccess': true,
              'data': {'verdict': 'SAFE', 'explanation': 'Nội dung an toàn.'},
            }),
          ),
          200,
        );
      }
      return http.Response(jsonEncode({'isSuccess': true, 'data': {}}), 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: const HomeScreen()),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('scam_check_input_field')),
        'Chào bạn, hẹn gặp chiều nay nhé',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('scam_check_submit_button')));
      await tester.pumpAndSettle();

      expect(find.byType(ScamCheckErrorCallout), findsOneWidget);
      expect(find.byKey(const Key('scam_check_retry_button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('scam_check_retry_button')));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.byType(ScamCheckResultCard), findsOneWidget);
    }, () => client);
  });

  testWidgets(
    'quick demo starter chips consume zero quota and work even when quota is exhausted',
    (tester) async {
      _mockGuestSessionChannel();
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var analyzeCalls = 0;
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/guest/sessions')) {
          return http.Response(
            jsonEncode({
              'isSuccess': true,
              'data': {'sessionToken': 'guest-demo'},
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/guest/quota')) {
          return http.Response(
            jsonEncode({
              'isSuccess': true,
              'data': {'remaining': 0, 'limit': 5},
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/scam-checks')) {
          analyzeCalls++;
        }
        return http.Response(jsonEncode({'isSuccess': true, 'data': {}}), 200);
      });

      await http.runWithClient(() async {
        await tester.pumpWidget(
          MaterialApp(theme: AppTheme.light, home: const HomeScreen()),
        );
        await tester.pumpAndSettle();

        expect(find.text('0/5'), findsOneWidget);

        await tester.tap(find.byKey(const Key('starter_chip_bank-sms')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('scam_check_submit_button')));
        await tester.pumpAndSettle();

        expect(analyzeCalls, 0);
        expect(find.text('0/5'), findsOneWidget);
        expect(find.byType(ScamCheckResultCard), findsOneWidget);
        expect(find.text('Giả mạo ngân hàng (Phishing SMS)'), findsOneWidget);

        // Submitted bubble copy button copies submitted text & shows SnackBar
        final copied = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                final args = call.arguments as Map<dynamic, dynamic>?;
                final text = args?['text']?.toString();
                if (text != null) copied.add(text);
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final copyBtn = find.byKey(
          const Key('scam_check_copy_submitted_button'),
        );
        expect(copyBtn, findsOneWidget);
        await tester.tap(copyBtn);
        await tester.pumpAndSettle();
        expect(copied, isNotEmpty);
        expect(copied.single, contains('Vietcombank'));
        expect(find.text('Đã sao chép nội dung.'), findsOneWidget);
      }, () => client);
    },
  );
}
