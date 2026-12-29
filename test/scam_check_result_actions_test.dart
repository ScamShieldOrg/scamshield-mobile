import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scamshield_mobile/data/services/scam_check_service.dart';
import 'package:scamshield_mobile/ui/home/scam_check_result_card.dart';
import 'package:scamshield_mobile/ui/home/scam_check_validation.dart';

void main() {
  const scenarios = [
    (
      verdict: 'UNKNOWN',
      stage: null,
      action: 'Gửi báo cáo',
      hint: 'Bạn có muốn gửi báo cáo?',
    ),
    (
      verdict: 'DANGEROUS',
      stage: 'BLACKLIST',
      action: 'Khiếu nại',
      hint: 'Bạn là chủ sở hữu hợp pháp của chỉ số này?',
    ),
    (verdict: 'DANGEROUS', stage: 'AI', action: 'Gửi báo cáo', hint: null),
  ];
  for (final scenario in scenarios) {
    testWidgets('result action for ${scenario.verdict} / ${scenario.stage}', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final ScamCheckResult result = (
        verdict: scenario.verdict,
        decidedByStage: scenario.stage,
        matchedIndicator: null,
        explanation: null,
        guidance: null,
        urgencyKeywords: <String>[],
        technicalExplanation: null,
        technical: null,
        tier2Analysis: null,
        confidence: null,
        riskScore: null,
        scamType: null,
        recommendations: <String>[],
      );
      String? tapped;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: ScamCheckResultCard(
                result: result,
                inputLabel: 'Số điện thoại',
                onReport: () => tapped = 'Gửi báo cáo',
                onAppeal: () => tapped = 'Khiếu nại',
              ),
            ),
          ),
        ),
      );
      expect(
        find.widgetWithText(FilledButton, scenario.action),
        findsOneWidget,
      );
      expect(
        find.text(scenario.action == 'Khiếu nại' ? 'Gửi báo cáo' : 'Khiếu nại'),
        findsNothing,
      );
      if (scenario.hint case final hint?) {
        expect(find.textContaining(hint), findsOneWidget);
        expect(find.byIcon(Icons.info_outline), findsOneWidget);
      } else {
        expect(find.byIcon(Icons.info_outline), findsNothing);
      }
      await tester.tap(find.text(scenario.action));
      expect(tapped, scenario.action);
      expect(tester.takeException(), isNull);
    });
  }

  for (final hasSynthesis in [true, false]) {
    testWidgets('technical text appears once (synthesis: $hasSynthesis)', (
      tester,
    ) async {
      const note = 'Chuyên gia AI: Nội dung có dấu hiệu giả mạo.';
      final ScamCheckResult result = (
        verdict: 'DANGEROUS',
        decidedByStage: 'AI',
        matchedIndicator: null,
        explanation: note,
        guidance: null,
        urgencyKeywords: [],
        technicalExplanation: note,
        technical: (
          model: 'ScamShield Core',
          elapsedMs: 100,
          aiVerdict: 'DANGEROUS',
          consensus: '81.3%',
          synthesis: hasSynthesis
              ? '$note\nKiểm tra qua kênh chính thức.'
              : null,
        ),
        tier2Analysis: null,
        confidence: null,
        riskScore: null,
        scamType: null,
        recommendations: [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScamCheckResultCard(
                result: result,
                inputLabel: 'Tin nhắn',
                checkedMessage: 'Tin nhắn mẫu',
              ),
            ),
          ),
        ),
      );
      final dropdown = find.text('Chi tiết phân tích');
      await tester.ensureVisible(dropdown);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      final tab = find.text('Kỹ thuật');
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await tester.pumpAndSettle();
      expect(find.text(note, findRichText: true), findsOneWidget);
    });
  }

  testWidgets(
    'prefers recommendations over duplicated guidance and uses safe heading',
    (tester) async {
      const rec1 =
          'Có yêu cầu liên quan đến tài chính: Tuyệt đối không chuyển tiền. Hãy gọi điện xác minh trực tiếp qua số bạn đã biết từ trước.';
      const rec2 =
          'Có liên kết đính kèm: Tuyệt đối không nhấp vào đường link lạ. Hãy chủ động truy cập ứng dụng hoặc website chính thức.';
      final ScamCheckResult result = (
        verdict: 'LOW_RISK',
        decidedByStage: 'AI_TIER1',
        matchedIndicator: null,
        explanation: 'Thông báo dịch vụ & Xác minh an toàn',
        guidance: '$rec1\n$rec2',
        urgencyKeywords: const [],
        technicalExplanation: null,
        technical: null,
        tier2Analysis: null,
        confidence: 0.95,
        riskScore: 5,
        scamType: 'Thông báo dịch vụ & Xác minh an toàn',
        recommendations: const [rec1, rec2],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScamCheckResultCard(
                result: result,
                inputLabel: 'Tin nhắn',
                checkedMessage:
                    '[TB] Vui long thanh toan cuoc di dong tra sau tren Viettel Money.',
              ),
            ),
          ),
        ),
      );

      expect(find.text('Lưu ý an toàn'), findsOneWidget);
      expect(find.text('Bạn nên làm gì?'), findsNothing);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNWidgets(2));
      expect(find.text(rec1, findRichText: true), findsOneWidget);
      expect(find.text(rec2, findRichText: true), findsOneWidget);
    },
  );

  testWidgets('caps visible recommendations at 3 and maps verdict headings', (
    tester,
  ) async {
    const cases = [
      (verdict: 'DANGEROUS', heading: 'Cần làm ngay'),
      (verdict: 'SUSPICIOUS', heading: 'Nên kiểm chứng trước'),
      (verdict: 'UNKNOWN', heading: 'Khuyến nghị phòng ngừa'),
    ];

    for (final testCase in cases) {
      final ScamCheckResult result = (
        verdict: testCase.verdict,
        decidedByStage: 'AI_TIER1',
        matchedIndicator: null,
        explanation: null,
        guidance: 'Fallback guidance that should not appear.',
        urgencyKeywords: const [],
        technicalExplanation: null,
        technical: null,
        tier2Analysis: null,
        confidence: null,
        riskScore: null,
        scamType: null,
        recommendations: const ['Bước 1.', 'Bước 2.', 'Bước 3.', 'Bước 4.'],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScamCheckResultCard(
                result: result,
                inputLabel: 'Tin nhắn',
              ),
            ),
          ),
        ),
      );

      expect(find.text(testCase.heading), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNWidgets(3));
      expect(find.text('Bước 4.', findRichText: true), findsNothing);
      expect(
        find.text(
          'Fallback guidance that should not appear.',
          findRichText: true,
        ),
        findsNothing,
      );
    }
  });

  testWidgets('falls back to guidance when recommendations is empty', (
    tester,
  ) async {
    final ScamCheckResult result = (
      verdict: 'DANGEROUS',
      decidedByStage: 'BLACKLIST',
      matchedIndicator: null,
      explanation: 'Số điện thoại nằm trong danh sách cảnh báo.',
      guidance: 'Chặn số ngay. Không chuyển tiền.',
      urgencyKeywords: const [],
      technicalExplanation: null,
      technical: null,
      tier2Analysis: null,
      confidence: null,
      riskScore: null,
      scamType: null,
      recommendations: const [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScamCheckResultCard(
              result: result,
              inputLabel: 'Số điện thoại',
            ),
          ),
        ),
      ),
    );

    expect(find.text('Cần làm ngay'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNWidgets(2));
  });

  testWidgets(
    'displays dual metrics (Điểm rủi ro + Độ tin cậy AI) and SAFE labels without Độ tin cậy cao',
    (tester) async {
      final ScamCheckResult result = (
        verdict: 'LOW_RISK',
        decidedByStage: 'AI_TIER1',
        matchedIndicator: null,
        explanation: 'Nội dung an toàn.',
        guidance: null,
        urgencyKeywords: const [],
        technicalExplanation: null,
        technical: null,
        tier2Analysis: null,
        confidence: 0.96,
        riskScore: 8,
        scamType: null,
        recommendations: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScamCheckResultCard(
                result: result,
                inputLabel: 'Tin nhắn',
                inputType: ScamCheckType.text,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('scam_check_risk_arc_gauge')),
        findsOneWidget,
      );
      expect(find.text('An toàn · Rủi ro thấp'), findsOneWidget);
      expect(
        find.textContaining('Điểm rủi ro · Rủi ro thấp', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Độ tin cậy AI: 96%', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.text(
          'Điểm rủi ro: mức độ nguy hiểm · Độ tin cậy AI: mức chắc chắn của kết luận',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Độ tin cậy cao'), findsNothing);
      expect(normalizeConfidencePercent(94), 94);
      expect(normalizeConfidencePercent(0.87), 87);
    },
  );

  testWidgets(
    'shows provenance strip, CACHE_TIER2 badge, scamType badge, bank hotline tap-to-copy, and copy summary',
    (tester) async {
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

      final ScamCheckResult result = (
        verdict: 'DANGEROUS',
        decidedByStage: 'CACHE_TIER2',
        matchedIndicator: null,
        explanation: 'Tin nhắn giả mạo Vietcombank yêu cầu xác thực tài khoản.',
        guidance: 'Không bấm link lạ.',
        urgencyKeywords: const [],
        technicalExplanation: null,
        technical: (
          model: 'ForensicCouncil-v1.1',
          elapsedMs: 120,
          aiVerdict: 'DANGEROUS',
          consensus: null,
          synthesis: null,
        ),
        tier2Analysis: null,
        confidence: 95,
        riskScore: 93,
        scamType: 'Mạo danh ngân hàng',
        recommendations: const ['Không bấm link lạ.'],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScamCheckResultCard(
                result: result,
                inputLabel: 'Tin nhắn',
                inputType: ScamCheckType.text,
                checkedMessage:
                    'Vietcombank thong bao khoa tai khoan tai https://fake-vcb.xyz',
                onReport: () {},
              ),
            ),
          ),
        ),
      );

      expect(
        find.byKey(const Key('scam_check_provenance_strip')),
        findsOneWidget,
      );
      expect(find.text('AI chuyên gia đã kiểm tra'), findsOneWidget);
      expect(find.text('~120ms'), findsOneWidget);
      expect(
        find.byKey(const Key('scam_check_scam_type_badge')),
        findsOneWidget,
      );
      expect(find.text('Mạo danh ngân hàng'), findsOneWidget);
      expect(find.text('Tổng đài chính thức Vietcombank'), findsOneWidget);
      expect(find.text('1900 54 54 13'), findsOneWidget);

      await tester.tap(find.byKey(const Key('scam_check_bank_hotline_button')));
      await tester.pumpAndSettle();
      expect(copied, contains('1900 54 54 13'));
      expect(
        find.text('Đã sao chép tổng đài Vietcombank: 1900 54 54 13'),
        findsOneWidget,
      );

      // Dismiss hotline SnackBar so it does not obscure the bottom action bar.
      ScaffoldMessenger.of(
        tester.element(find.byType(ScamCheckResultCard)),
      ).hideCurrentSnackBar();
      await tester.pumpAndSettle();

      final shareBtn = find.byKey(const Key('scam_check_share_summary_button'));
      await tester.ensureVisible(shareBtn);
      await tester.tap(shareBtn);
      await tester.pumpAndSettle();
      expect(
        copied.last,
        allOf(
          contains('[ScamShield]'),
          contains('Điểm rủi ro: 93/100'),
          contains('Độ tin cậy AI: 95%'),
        ),
      );
      expect(find.text('Đã sao chép tóm tắt kết quả.'), findsOneWidget);
    },
  );

  testWidgets(
    'hides AI signal row for PHONE/BANK_ACCOUNT and renders COMMUNITY_SIGNAL row',
    (tester) async {
      final ScamCheckResult phoneResult = (
        verdict: 'SUSPICIOUS',
        decidedByStage: 'COMMUNITY_SIGNAL',
        matchedIndicator: null,
        explanation: 'Số điện thoại có nhiều báo cáo cộng đồng gần đây.',
        guidance: null,
        urgencyKeywords: const [],
        technicalExplanation: 'Số điện thoại đang chờ xác minh cộng đồng.',
        technical: null,
        tier2Analysis: null,
        confidence: null,
        riskScore: null,
        scamType: null,
        recommendations: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScamCheckResultCard(
                result: phoneResult,
                inputLabel: 'Số điện thoại',
                inputType: ScamCheckType.phone,
              ),
            ),
          ),
        ),
      );

      final dropdown = find.text('Chi tiết phân tích');
      await tester.ensureVisible(dropdown);
      await tester.tap(dropdown);
      await tester.pumpAndSettle();

      expect(find.text('Cảnh báo cộng đồng'), findsOneWidget);
      expect(find.text('Đánh giá AI'), findsNothing);

      final ScamCheckResult bankResult = (
        verdict: 'DANGEROUS',
        decidedByStage: 'BLACKLIST',
        matchedIndicator: (type: 'BANK_ACCOUNT', value: '000987650121'),
        explanation: 'Số tài khoản nằm trong danh sách cảnh báo.',
        guidance: null,
        urgencyKeywords: const [],
        technicalExplanation: 'Khớp dữ liệu danh sách đen.',
        technical: null,
        tier2Analysis: null,
        confidence: null,
        riskScore: null,
        scamType: null,
        recommendations: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ScamCheckResultCard(
                result: bankResult,
                inputLabel: 'Số tài khoản',
                inputType: ScamCheckType.bankAccount,
              ),
            ),
          ),
        ),
      );

      final bankDropdown = find.text('Chi tiết phân tích');
      await tester.ensureVisible(bankDropdown);
      await tester.tap(bankDropdown);
      await tester.pumpAndSettle();

      expect(find.text('Đánh giá AI'), findsNothing);
    },
  );
}
