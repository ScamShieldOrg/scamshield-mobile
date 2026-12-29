import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/data/services/scam_check_service.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_models.dart';
import 'package:scamshield_mobile/ui/home/scam_check_result_card.dart';
import 'package:scamshield_mobile/ui/shared/annotated_sensitive_text.dart';
import 'package:scamshield_mobile/ui/shared/tier2_analysis_model.dart';
import 'package:scamshield_mobile/ui/shared/tier2_analysis_panel.dart';

Map<String, dynamic> _canonicalScamAiDetails() => {
  'scanId': 'SC-20261212-ABC123',
  'createdAt': '2026-12-12T06:30:00Z',
  'tierExecuted': 2,
  'verdict': {
    'riskLevel': 'SCAM_RISK',
    'riskScore': 92.5,
    'scamType': 'Giả danh công an yêu cầu chuyển tiền',
    'confidence': 0.94,
    'summary': 'Phát hiện kịch bản giả danh công an thúc ép chuyển khoản.',
  },
  'councilAudit': {
    'consensusRatio': '3/3',
    'leadModel': 'ForensicCouncil-v1.1 (EarlyExit)',
    'earlyExit': true,
    'defenderIntervened': false,
    'agents': [],
  },
  'councilDeliberation': {
    'cyber_banking_specialist': {
      'stance': 'SCAM',
      'rationale':
          'Yêu cầu chuyển tiền vào tài khoản cá nhân để xác minh là dấu hiệu chiếm đoạt dòng tiền.',
      'model_used': 'gpt-6.1-sol',
    },
    'psycho_teencode_specialist': {
      'stance': 'SUSPICIOUS',
      'manipulation_tactic': 'Đe dọa pháp lý kết hợp áp lực thời gian gấp.',
      'rationale':
          'Người gọi dùng cụm từ khẩn cấp nhằm khiến nạn nhân mất bình tĩnh.',
      'model_used': 'gemini-3.5-flash',
    },
    'public_defender': {
      'stance': 'BENIGN',
      'exculpatory_evidence':
          'Chưa xuất hiện đường link chứa mã độc trực tiếp.',
      'rationale':
          'Không thấy liên kết độc hại nhưng yêu cầu chuyển tiền vẫn cực kỳ rủi ro.',
      'model_used': 'gemini-3.5-flash',
    },
    'final_synthesis':
        '**Kết luận Đánh Giá Đa Chiều Từ AI:** NGUY CƠ LỪA ĐẢO CAO.\n'
        'Tỷ lệ đồng thuận điều chỉnh: 95.0%.\n'
        '- **Chuyên gia AI Pháp Y Tài Chính & Dòng Tiền (gpt-6.1-sol)**: Có yêu cầu chuyển khoản bất thường.\n'
        '- **Chuyên gia AI Tâm Lý & Thao Túng Xã Hội (gemini-3.5-flash)**: Tạo áp lực thời gian rõ rệt.',
    'consensus_ratio': '3/3',
    'sensitive_highlights': [
      {
        'phrase': 'chuyển khoản ngay',
        'category': 'financial',
        'severity': 'danger',
        'reason': 'Thúc ép chuyển tiền ngay lập tức vào tài khoản lạ.',
        'source_role': 'ROLE_CYBER_BANKING',
      },
      {
        'phrase': 'mã OTP',
        'category': 'credential',
        'severity': 'warning',
        'reason': 'Yêu cầu tiết lộ mã OTP ngân hàng có thể gây mất tiền.',
        'source_role': 'ROLE_PSYCHO_TEENCODE',
      },
      {
        'phrase': '[REDACTED_PHONE]',
        'category': 'link_or_contact',
        'severity': 'danger',
        'reason': 'Placeholder phải bị loại bỏ.',
      },
      {
        'phrase': 'a',
        'category': 'urgency',
        'severity': 'warning',
        'reason': 'Quá ngắn phải bị loại bỏ.',
      },
    ],
  },
  'deterministicFeatures': {
    'url_analysis': {
      'detected_urls': ['https://vcb-xacthuc.xyz'],
      'is_in_official_whitelist': false,
    },
    'phone_analysis': {
      'detected_phones': ['0912345678'],
      'is_official_hotline': false,
    },
    'urgency_indicators': {
      'matched_keywords': ['trong 24h'],
    },
  },
};

class _StubCallAnalysisGateway implements CallAnalysisGateway {
  _StubCallAnalysisGateway(this._record);

  final AnalyzedCallItem _record;
  final _events = StreamController<String>.broadcast();

  void dispose() => _events.close();

  @override
  Stream<String> get events => _events.stream;

  @override
  Future<String?> consumePendingOpenCallId() async => null;

  @override
  Future<PendingBlockedHistoryRequest?>
  consumePendingOpenBlockedHistory() async => null;

  @override
  Future<CallAnalysisSnapshot> getStatus() async => CallAnalysisSnapshot(
    autoSyncEnabled: true,
    apiBaseUrl: 'http://127.0.0.1:8080',
    recordingTreeUri: '',
    lastScanStatus: 'OK',
    phoneStateGranted: true,
    callLogGranted: true,
    audioGranted: true,
    notificationGranted: true,
    callScreeningRoleHeld: true,
    analyzedCalls: [_record],
    playbackState: const AudioPlaybackState(),
    blacklistedNumbers: const [],
  );

  @override
  Future<void> saveConfig({
    required bool autoSyncEnabled,
    required String apiBaseUrl,
    int? historyTtlDays,
    bool? autoBlockOnScam,
    bool? callerIdEnabled,
  }) async {}

  @override
  Future<void> setActiveAccount(String? accountKey) async {}

  @override
  Future<void> setAuthToken(String? token, {String? apiBaseUrl}) async {}

  @override
  Future<void> uploadWithTranscript({
    required String id,
    required String transcript,
  }) async {}

  @override
  Future<CallRecordingListResult> listCallRecordings({
    int maxItems = 20,
    int maxAgeDays = 30,
  }) async => const CallRecordingListResult(items: []);

  @override
  Future<StartRecordingAnalysisResult> analyzeSelectedRecording(
    CallRecordingCandidate candidate,
  ) async => const StartRecordingAnalysisResult(ok: false);

  @override
  Future<void> retryAnalysis(String id) async {}

  @override
  Future<bool> deleteAnalyzedCall(String id) async => true;

  @override
  Future<void> clearAnalyzedCalls() async {}

  @override
  Future<bool> requestCallScreeningRole() async => true;

  @override
  Future<bool> requestCallRedirectionRole() async => true;

  @override
  Future<bool?> setNumberBlocked(
    String number, {
    required bool blocked,
  }) async => blocked;

  @override
  Future<List<String>> setNumbersBlocked(
    List<String> numbers, {
    required bool blocked,
  }) async => numbers
      .map(normalizeCanonicalCallNumber)
      .where((n) => n.isNotEmpty)
      .toList(growable: false);

  @override
  Future<RecentCallListResult> listRecentCallNumbers({
    int maxItems = 20,
    int maxAgeDays = 30,
  }) async => const RecentCallListResult(items: []);

  @override
  Future<String?> lookupContactName(String number) async => null;

  @override
  Future<bool> deleteBlockedCallHistory(
    String number, {
    List<int>? recordIds,
    int? maxTimestampMs,
  }) async => true;

  @override
  Future<bool> clearBlockedCallHistory() async => true;

  @override
  Future<bool> openCallScreeningSettings() async => true;

  @override
  Future<bool> configureCallerId({
    required String apiBaseUrl,
    bool triggerSync = true,
  }) async => true;

  @override
  Future<bool> requestContactsPermissionIfNeeded({bool force = false}) async =>
      false;

  @override
  Future<AudioPlaybackState> playAudio({
    required String recordId,
    required String audioUri,
    required String filename,
    double speed = 1.0,
  }) async => const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> pauseAudio() async => const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> resumeAudio() async => const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> seekAudio(int positionMs) async =>
      const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> setAudioSpeed(double speed) async =>
      const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> getPlaybackState() async =>
      const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> stopAudio() async => const AudioPlaybackState();
}

void main() {
  group('Tier2AnalysisData parsing', () {
    test(
      'parses canonical aiDetails map with specialists, highlights, and deterministic features',
      () {
        final data = Tier2AnalysisData.fromAiDetailsMap(
          _canonicalScamAiDetails(),
          elapsedMs: 1450,
        );

        expect(data.tierExecuted, 2);
        expect(data.isTier2Council, isTrue);
        expect(data.scanId, 'SC-20261212-ABC123');
        expect(data.leadModel, 'ForensicCouncil-v1.1 (EarlyExit)');
        expect(data.consensusRatio, '1/3 chuyên gia đồng thuận');
        expect(data.elapsedMs, 1450);

        expect(data.specialists.length, 3);
        expect(data.specialists[0].role, SpecialistRole.finance);
        expect(data.specialists[0].title, 'An ninh Tài chính & Dòng tiền');
        expect(data.specialists[0].stance, SpecialistStance.scam);
        expect(data.specialists[0].modelUsed, 'gpt-6.1-sol');

        expect(data.specialists[1].role, SpecialistRole.psycho);
        expect(data.specialists[1].stance, SpecialistStance.suspicious);
        expect(data.specialists[1].highlightLabel, 'Chiêu thức');
        expect(data.specialists[1].highlightText, contains('Đe dọa pháp lý'));

        expect(data.specialists[2].role, SpecialistRole.defender);
        expect(data.specialists[2].stance, SpecialistStance.benign);
        expect(data.specialists[2].highlightLabel, 'Yếu tố giảm nhẹ');

        expect(data.sensitiveHighlights.length, 2);
        expect(data.sensitiveHighlights[0].phrase, 'chuyển khoản ngay');
        expect(data.sensitiveHighlights[0].severity, HighlightSeverity.danger);
        expect(data.sensitiveHighlights[1].phrase, 'mã OTP');
        expect(data.sensitiveHighlights[1].severity, HighlightSeverity.warning);

        expect(data.detectedUrls, ['https://vcb-xacthuc.xyz']);
        expect(data.isOfficialUrl, isFalse);
        expect(data.detectedPhones, ['0912345678']);
        expect(data.urgencyKeywords, ['trong 24h']);
      },
    );

    test('forces info severity on sensitive highlights for LOW_RISK/SAFE', () {
      final safeMap = _canonicalScamAiDetails();
      (safeMap['verdict'] as Map<String, dynamic>)['riskLevel'] = 'LOW_RISK';

      final data = Tier2AnalysisData.fromAiDetailsMap(safeMap);
      expect(data.isSafeVerdict, isTrue);
      expect(data.sensitiveHighlights, isNotEmpty);
      for (final highlight in data.sensitiveHighlights) {
        expect(highlight.severity, HighlightSeverity.info);
      }
    });

    test(
      'fromLegacySummary parses raw council markdown cleanly with zero ** artifacts',
      () {
        const legacyMarkdown =
            '**Kết luận Đánh Giá Đa Chiều Từ AI:** ✓ AN TOÀN / GIAO DỊCH HỢP PHÁP (LOW-RISK).\n'
            'Tỷ lệ đồng thuận điều chỉnh: 0.0%. (Kích hoạt Early-Exit Fast-Path).\n'
            '- **Chuyên gia AI Biện Hộ Khách Quan (gemini-3.5-flash)**: Đây là cuộc gọi trao đổi học tập bình thường giữa hai người quen.\n'
            '- **Chuyên gia AI Tâm Lý & Thao Túng Xã Hội (gemini-3.5-flash)**: Không phát hiện áp lực tâm lý hay lời đe dọa nào.';

        final data = Tier2AnalysisData.fromLegacySummary(
          summary: legacyMarkdown,
          tierExecuted: 2,
          verdict: 'LOW_RISK',
          aiLatencyMs: 680,
        );

        expect(data.isTier2Council, isTrue);
        expect(data.consensusRatio, '2/2 chuyên gia đồng thuận');
        expect(data.leadModel, contains('Early-Exit'));
        expect(data.elapsedMs, 680);
        expect(data.specialists.length, 2);

        expect(data.specialists[0].role, SpecialistRole.defender);
        expect(data.specialists[0].title, 'Phản biện & Chống cảnh báo giả');
        expect(data.specialists[0].stance, SpecialistStance.benign);
        expect(data.specialists[0].modelUsed, 'gemini-3.5-flash');
        expect(data.specialists[0].rationale, isNot(contains('**')));

        expect(data.specialists[1].role, SpecialistRole.psycho);
        expect(data.specialists[1].title, 'Tâm lý & Kịch bản thao túng');
        expect(data.specialists[1].stance, SpecialistStance.benign);
        expect(data.specialists[1].rationale, isNot(contains('**')));

        final takeaway = stripCouncilMarkdownTakeaway(
          legacyMarkdown,
          verdict: 'LOW_RISK',
        );
        expect(takeaway, isNot(contains('**')));
        expect(takeaway, contains('an toàn'));
      },
    );
  });

  group('buildAnnotatedTextSegments', () {
    const sampleHighlights = [
      SensitiveHighlight(
        phrase: 'chuyển khoản ngay',
        category: HighlightCategory.financial,
        severity: HighlightSeverity.danger,
        reason: 'Ép chuyển tiền gấp.',
      ),
      SensitiveHighlight(
        phrase: 'mã OTP',
        category: HighlightCategory.credential,
        severity: HighlightSeverity.warning,
        reason: 'Đánh cắp mã xác thực.',
      ),
      SensitiveHighlight(
        phrase: '[REDACTED]',
        category: HighlightCategory.manipulation,
        severity: HighlightSeverity.danger,
        reason: 'Placeholder',
      ),
    ];

    test(
      'prioritizes URL > Phone > Tier-2 danger > warning > urgency on SCAM_RISK',
      () {
        const text =
            'Vui lòng chuyển khoản ngay hoặc gửi mã OTP qua 0912 345 678 tại https://vcb-xacthuc.xyz trong 24h.';
        final segments = buildAnnotatedTextSegments(
          text,
          sensitiveHighlights: sampleHighlights,
          detectedUrls: const ['https://vcb-xacthuc.xyz'],
          isOfficialUrl: false,
          detectedPhones: const ['0912345678'],
          isOfficialHotline: false,
          urgencyKeywords: const ['trong 24h', 'chuyển khoản'],
          isSafeVerdict: false,
        );

        final interactive = segments.where((s) => s.isInteractive).toList();
        expect(interactive.map((s) => (s.text, s.kind)).toList(), [
          ('chuyển khoản ngay', AnnotatedSegmentKind.tier2Danger),
          ('mã OTP', AnnotatedSegmentKind.tier2Warning),
          ('0912 345 678', AnnotatedSegmentKind.phonePersonal),
          ('https://vcb-xacthuc.xyz', AnnotatedSegmentKind.urlDanger),
          ('trong 24h', AnnotatedSegmentKind.urgency),
        ]);
        expect(segments.map((s) => s.text).join(), text);
      },
    );

    test('uses tier2Info and safe url/hotline kinds on LOW_RISK/SAFE', () {
      const text =
          'Gọi 1900 545413 hoặc mở https://vietcombank.com.vn để xác minh mã OTP trước khi chuyển khoản ngay.';
      final segments = buildAnnotatedTextSegments(
        text,
        sensitiveHighlights: sampleHighlights,
        detectedUrls: const ['https://vietcombank.com.vn'],
        isOfficialUrl: true,
        detectedPhones: const ['1900545413'],
        isOfficialHotline: true,
        isSafeVerdict: true,
      );

      final interactive = segments.where((s) => s.isInteractive).toList();
      expect(interactive.map((s) => (s.text, s.kind)).toList(), [
        ('1900 545413', AnnotatedSegmentKind.phoneHotline),
        ('https://vietcombank.com.vn', AnnotatedSegmentKind.urlSafe),
        ('mã OTP', AnnotatedSegmentKind.tier2Info),
        ('chuyển khoản ngay', AnnotatedSegmentKind.tier2Info),
      ]);
    });

    test('preserves warning and danger kinds on UNKNOWN verdict', () {
      const text = 'Cần gửi mã OTP hoặc chuyển khoản ngay.';
      final segments = buildAnnotatedTextSegments(
        text,
        sensitiveHighlights: sampleHighlights,
        isSafeVerdict: false,
      );

      final interactive = segments.where((s) => s.isInteractive).toList();
      expect(interactive.map((s) => s.kind).toList(), [
        AnnotatedSegmentKind.tier2Warning,
        AnnotatedSegmentKind.tier2Danger,
      ]);
    });
  });

  group('Tier2EvidenceCard widget', () {
    testWidgets(
      'starts collapsed under Chi tiết phân tích, expands to Chuyên gia AI, switches tabs, and collapses again on 360px screen with no overflow',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final data = Tier2AnalysisData.fromAiDetailsMap(
          _canonicalScamAiDetails(),
          elapsedMs: 1200,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Tier2EvidenceCard(
                  data: data,
                  signals: const [
                    Tier2SignalItem(
                      title: 'Đối chiếu tài nguyên an toàn & cảnh báo',
                      description: 'Chưa ghi nhận trong danh sách cảnh báo.',
                      statusBadge: 'Chưa ghi nhận',
                      dotTone: Tier2SignalDotTone.neutral,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chi tiết phân tích'), findsOneWidget);
        expect(
          find.text('Chuyên gia AI · Tín hiệu · Kỹ thuật'),
          findsOneWidget,
        );
        expect(find.text('1/3 chuyên gia đồng thuận'), findsOneWidget);
        expect(find.text('Chuyên gia AI'), findsNothing);
        expect(find.text('Tín hiệu'), findsNothing);
        expect(find.text('Kỹ thuật'), findsNothing);
        expect(
          find.textContaining('dấu hiệu chiếm đoạt dòng tiền'),
          findsNothing,
        );

        await tester.tap(find.text('Chi tiết phân tích'));
        await tester.pumpAndSettle();

        expect(find.text('Chuyên gia AI'), findsOneWidget);
        expect(find.text('Tín hiệu'), findsOneWidget);
        expect(find.text('Kỹ thuật'), findsOneWidget);
        expect(find.text('1/3 chuyên gia đồng thuận'), findsOneWidget);

        expect(find.text('Cảnh báo lừa đảo'), findsOneWidget);
        expect(find.text('Đáng ngờ'), findsOneWidget);
        expect(find.text('Góc nhìn giảm nhẹ'), findsOneWidget);
        expect(find.text('gpt-6.1-sol'), findsOneWidget);
        expect(find.text('gemini-3.5-flash'), findsNWidgets(2));

        expect(
          find.textContaining('dấu hiệu chiếm đoạt dòng tiền'),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('tier2_specialist_header_psycho')),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Đe dọa pháp lý', findRichText: true),
          findsOneWidget,
        );

        await tester.tap(find.text('Tín hiệu'));
        await tester.pumpAndSettle();
        expect(
          find.text('Đối chiếu tài nguyên an toàn & cảnh báo'),
          findsOneWidget,
        );

        await tester.tap(find.text('Kỹ thuật'));
        await tester.pumpAndSettle();
        expect(find.text('Mô hình thực thi'), findsOneWidget);
        expect(find.text('ForensicCouncil-v1.1 (EarlyExit)'), findsOneWidget);
        expect(find.text('1200 ms'), findsOneWidget);
        expect(find.text('SC-20261212-ABC123'), findsOneWidget);
        expect(find.text('Toàn văn tổng hợp AI'), findsOneWidget);
        expect(find.text('Điểm rủi ro AI: 95.0/100'), findsOneWidget);
        expect(find.textContaining('Tỷ lệ đồng thuận'), findsNothing);
        expect(find.textContaining('**', findRichText: true), findsNothing);

        await tester.tap(find.text('Chi tiết phân tích'));
        await tester.pumpAndSettle();
        expect(find.text('Chi tiết phân tích'), findsOneWidget);
        expect(find.text('Chuyên gia AI'), findsNothing);
        expect(find.text('Tín hiệu'), findsNothing);
        expect(find.text('Kỹ thuật'), findsNothing);
        expect(find.text('Mô hình thực thi'), findsNothing);
        expect(find.text('1/3 chuyên gia đồng thuận'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders brand_identity, visobert_token_attribution, and new Điểm rủi ro tổng hợp format in Technical tab',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final payload = _canonicalScamAiDetails();
        (payload['councilDeliberation']
                as Map<String, dynamic>)['final_synthesis'] =
            '**Kết luận Đánh Giá Đa Chiều Từ AI:** NGUY CƠ LỪA ĐẢO CAO.\n'
            'Điểm rủi ro tổng hợp: 88.5/100.\n'
            '- **Chuyên gia AI Pháp Y Tài Chính & Dòng Tiền (gpt-6.1-sol)**: Có yêu cầu chuyển khoản bất thường.';
        final features = Map<String, dynamic>.from(
          payload['deterministicFeatures'] as Map,
        );
        features['brand_identity'] = {
          'sender_header': '0912345678',
          'is_registered_brandname': false,
        };
        features['visobert_token_attribution'] = [
          {'token': 'chuyển khoản', 'weight': 0.42},
          {'token': 'mã OTP', 'weight': 0.31},
        ];
        payload['deterministicFeatures'] = features;

        final data = Tier2AnalysisData.fromAiDetailsMap(
          payload,
          elapsedMs: 900,
        );
        expect(data.brandIdentity?.senderHeader, '0912345678');
        expect(data.brandIdentity?.isRegisteredBrandname, isFalse);
        expect(data.tokenAttributions.length, 2);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Tier2EvidenceCard(data: data, initiallyExpanded: true),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Kỹ thuật'));
        await tester.pumpAndSettle();

        expect(find.text('Điểm rủi ro AI: 88.5/100'), findsOneWidget);
        expect(find.text('Định danh nguồn gửi (Brandname)'), findsOneWidget);
        expect(find.text('Số gửi chưa định danh (0912345678)'), findsOneWidget);
        expect(
          find.text('Trọng số từ khóa (ViSoBERT Attention)'),
          findsOneWidget,
        );
        expect(find.text('“chuyển khoản”'), findsOneWidget);
        expect(find.text('+0.42'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders cleanly on 320px dark theme collapsed and expanded with zero overflow',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 700));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final data = Tier2AnalysisData.fromAiDetailsMap(
          _canonicalScamAiDetails(),
          elapsedMs: 1200,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Tier2EvidenceCard(
                    data: data,
                    embedded: true,
                    signals: const [
                      Tier2SignalItem(
                        title: 'Đối chiếu tài nguyên an toàn & cảnh báo',
                        description: 'Chưa ghi nhận trong danh sách cảnh báo.',
                        statusBadge: 'Chưa ghi nhận',
                        dotTone: Tier2SignalDotTone.neutral,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chi tiết phân tích'), findsOneWidget);
        expect(find.text('Chuyên gia AI'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Chi tiết phân tích'));
        await tester.pumpAndSettle();
        expect(find.text('Chuyên gia AI'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('CallAnalysisDetailScreen Tier-2 & interactive transcript', () {
    testWidgets(
      'renders legacy Tier-2 markdown record collapsed initially and reveals accordions with zero raw ** when expanded',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const legacySummary =
            '**Kết luận Đánh Giá Đa Chiều Từ AI:** ✓ AN TOÀN / GIAO DỊCH HỢP PHÁP (LOW-RISK).\n'
            'Tỷ lệ đồng thuận điều chỉnh: 0.0%. (Kích hoạt Early-Exit Fast-Path).\n'
            '- **Chuyên gia AI Biện Hộ Khách Quan (gemini-3.5-flash)**: Nội dung hỏi thăm hoàn toàn bình thường.\n'
            '- **Chuyên gia AI Tâm Lý & Thao Túng Xã Hội (gemini-3.5-flash)**: Không có yếu tố thúc ép hay đe dọa.';

        final record = AnalyzedCallItem(
          id: 'legacy-call-1',
          callNumber: '0947979716',
          direction: CallDirection.incoming,
          answeredAtMs: DateTime(2026, 12, 12, 11, 20).millisecondsSinceEpoch,
          endedAtMs: DateTime(2026, 12, 12, 11, 21).millisecondsSinceEpoch,
          durationSec: 60,
          filename: 'legacy.m4a',
          audioUri: 'content://media/1',
          status: CallAnalysisStatus.completed,
          verdict: CallVerdict.lowRisk,
          riskScore: 0,
          tierExecuted: 2,
          scamType: '',
          summary: legacySummary,
          transcript: 'A: Alo em đang ở đâu đó?\nB: Em đang trên đường về nhà.',
          evidence: const [],
          sttLatencyMs: 2100,
          aiLatencyMs: 740,
          errorMessage: '',
          updatedAtMs: DateTime(2026, 12, 12, 11, 21).millisecondsSinceEpoch,
        );
        final gateway = _StubCallAnalysisGateway(record);
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: CallAnalysisDetailScreen(
              initialRecord: record,
              gateway: gateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chi tiết phân tích'), findsOneWidget);
        expect(find.text('Chuyên gia AI'), findsNothing);
        expect(find.text('Phản biện & Chống cảnh báo giả'), findsNothing);
        expect(find.textContaining('**', findRichText: true), findsNothing);

        final dropdown = find.text('Chi tiết phân tích');
        await tester.ensureVisible(dropdown);
        await tester.pumpAndSettle();
        await tester.tap(dropdown);
        await tester.pumpAndSettle();

        expect(find.text('Chuyên gia AI'), findsOneWidget);
        expect(find.text('Phản biện & Chống cảnh báo giả'), findsOneWidget);
        expect(find.text('Tâm lý & Kịch bản thao túng'), findsOneWidget);
        expect(find.text('Góc nhìn giảm nhẹ'), findsNWidgets(2));
        expect(find.textContaining('**', findRichText: true), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'keeps transcript collapsed initially; tapping keyword chip expands transcript and shows inline HighlightReasonCard',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final record = AnalyzedCallItem(
          id: 'tier2-call-2',
          callNumber: '0947979716',
          direction: CallDirection.incoming,
          answeredAtMs: DateTime(2026, 12, 12, 12, 0).millisecondsSinceEpoch,
          endedAtMs: DateTime(2026, 12, 12, 12, 1).millisecondsSinceEpoch,
          durationSec: 45,
          filename: 'scam_tier2.m4a',
          audioUri: 'content://media/2',
          status: CallAnalysisStatus.completed,
          verdict: CallVerdict.scamRisk,
          riskScore: 92.5,
          tierExecuted: 2,
          scamType: 'Giả danh công an',
          summary: 'Cuộc gọi giả danh công an thúc ép chuyển tiền.',
          transcript:
              'A: Anh phải chuyển khoản ngay để xác minh hồ sơ.\nB: Sao lại cần đọc mã OTP vậy anh?',
          evidence: const ['chuyển khoản ngay', 'mã OTP'],
          aiDetailsJson: jsonEncode(_canonicalScamAiDetails()),
          sttLatencyMs: 2600,
          aiLatencyMs: 1320,
          errorMessage: '',
          updatedAtMs: DateTime(2026, 12, 12, 12, 1).millisecondsSinceEpoch,
        );
        final gateway = _StubCallAnalysisGateway(record);
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: CallAnalysisDetailScreen(
              initialRecord: record,
              gateway: gateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('transcript_dialogue_container')),
          findsNothing,
        );

        final chip = find.byKey(
          const Key('sensitive_keyword_chip_chuyển khoản ngay'),
        );
        await tester.scrollUntilVisible(
          chip,
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('transcript_dialogue_container')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('highlight_reason_card')), findsOneWidget);
        expect(
          find.text('Thúc ép chuyển tiền ngay lập tức vào tài khoản lạ.'),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('highlight_reason_close_button')),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('highlight_reason_card')), findsNothing);

        final otpInTranscript = find.descendant(
          of: find.byKey(const Key('transcript_dialogue_container')),
          matching: find.text('mã OTP'),
        );
        expect(otpInTranscript, findsOneWidget);
        await tester.tap(otpInTranscript);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('highlight_reason_card')), findsOneWidget);
        expect(find.text('Yêu cầu mã xác thực / mật khẩu'), findsOneWidget);
        expect(
          find.text('Yêu cầu tiết lộ mã OTP ngân hàng có thể gây mất tiền.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ScamCheckService & ScamCheckResultCard Tier-2 UI', () {
    test(
      'ScamCheckService parses structured aiDetails into tier2Analysis',
      () async {
        await http.runWithClient(
          () async {
            final service = ScamCheckService();
            final result = await service.analyze(
              'guest-token',
              'MESSAGE',
              'Chuyển khoản ngay tại https://vcb-xacthuc.xyz',
            );
            expect(result.verdict, 'SCAM_RISK');
            expect(result.tier2Analysis, isNotNull);
            expect(result.tier2Analysis!.isTier2Council, isTrue);
            expect(result.tier2Analysis!.specialists.length, 3);
            expect(result.tier2Analysis!.sensitiveHighlights.length, 2);
            expect(
              result.tier2Analysis!.consensusRatio,
              '1/3 chuyên gia đồng thuận',
            );
          },
          () => MockClient(
            (_) async => http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'isSuccess': true,
                  'data': {
                    'verdict': 'SCAM_RISK',
                    'decidedByStage': 'AI',
                    'aiDetails': _canonicalScamAiDetails(),
                  },
                }),
              ),
              200,
              headers: const {
                'content-type': 'application/json; charset=utf-8',
              },
            ),
          ),
        );
      },
    );

    testWidgets(
      'ScamCheckResultCard keeps Chi tiết phân tích collapsed while showing highlighted message and expands to Chuyên gia AI on tap',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 820));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final riskyTier2 = Tier2AnalysisData.fromAiDetailsMap(
          _canonicalScamAiDetails(),
          elapsedMs: 950,
        );
        final ScamCheckResult riskyResult = (
          technical: (
            model: 'ForensicCouncil-v1.1 (EarlyExit)',
            elapsedMs: 950,
            aiVerdict: 'SCAM_RISK',
            consensus: '3/3',
            synthesis: riskyTier2.finalSynthesis,
          ),
          tier2Analysis: riskyTier2,
          verdict: 'SCAM_RISK',
          decidedByStage: 'AI',
          matchedIndicator: null,
          explanation: 'Giả danh công an yêu cầu chuyển khoản.',
          guidance: 'Không chuyển tiền và không cung cấp OTP.',
          urgencyKeywords: const ['trong 24h'],
          technicalExplanation: null,
          confidence: 0.94,
          riskScore: 92,
          scamType: 'Giả danh công an',
          recommendations: const [],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: ScamCheckResultCard(
                  result: riskyResult,
                  inputLabel: 'Tin nhắn',
                  checkedMessage:
                      'Anh phải chuyển khoản ngay hoặc gửi mã OTP qua https://vcb-xacthuc.xyz trong 24h.',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chi tiết phân tích'), findsOneWidget);
        expect(find.text('Chuyên gia AI'), findsNothing);
        expect(find.text('An ninh Tài chính & Dòng tiền'), findsNothing);
        expect(find.text('Cảnh báo lừa đảo'), findsNothing);

        expect(find.byKey(const Key('highlight_reason_card')), findsOneWidget);

        await tester.tap(find.text('mã OTP'));
        await tester.pumpAndSettle();
        expect(
          find.text('Yêu cầu tiết lộ mã OTP ngân hàng có thể gây mất tiền.'),
          findsOneWidget,
        );

        final dropdown = find.text('Chi tiết phân tích');
        await tester.ensureVisible(dropdown);
        await tester.pumpAndSettle();
        await tester.tap(dropdown);
        await tester.pumpAndSettle();

        expect(find.text('Chuyên gia AI'), findsOneWidget);
        expect(find.text('An ninh Tài chính & Dòng tiền'), findsOneWidget);
        expect(find.text('Cảnh báo lừa đảo'), findsOneWidget);

        final safeMap = _canonicalScamAiDetails();
        (safeMap['verdict'] as Map<String, dynamic>)['riskLevel'] = 'LOW_RISK';
        final safeTier2 = Tier2AnalysisData.fromAiDetailsMap(
          safeMap,
          elapsedMs: 620,
        );
        final ScamCheckResult safeResult = (
          technical: (
            model: 'ForensicCouncil-v1.1 (EarlyExit)',
            elapsedMs: 620,
            aiVerdict: 'LOW_RISK',
            consensus: '3/3',
            synthesis: safeTier2.finalSynthesis,
          ),
          tier2Analysis: safeTier2,
          verdict: 'LOW_RISK',
          decidedByStage: 'AI',
          matchedIndicator: null,
          explanation: 'Nội dung an toàn.',
          guidance: null,
          urgencyKeywords: const [],
          technicalExplanation: null,
          confidence: 0.91,
          riskScore: 5,
          scamType: null,
          recommendations: const [],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: ScamCheckResultCard(
                  result: safeResult,
                  inputLabel: 'Tin nhắn',
                  checkedMessage: 'Lưu ý không chia sẻ mã OTP với bất kỳ ai.',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chi tiết phân tích'), findsOneWidget);
        expect(find.text('Chuyên gia AI'), findsNothing);
        expect(find.byKey(const Key('highlight_reason_card')), findsOneWidget);
        expect(find.text('Lưu ý bảo mật · Thông tin xác thực'), findsOneWidget);
        expect(
          find.text('Yêu cầu tiết lộ mã OTP ngân hàng có thể gây mất tiền.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
