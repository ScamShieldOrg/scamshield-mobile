import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_models.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_screen.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_navigation.dart';

class _FakeCallAnalysisGateway implements CallAnalysisGateway {
  _FakeCallAnalysisGateway({
    required List<AnalyzedCallItem> initialCalls,
    List<String> blacklist = const [],
  }) : _calls = List<AnalyzedCallItem>.from(initialCalls),
       _blacklist = List<String>.from(blacklist);

  final _eventController = StreamController<String>.broadcast();
  final List<AnalyzedCallItem> _calls;
  final List<String> _blacklist;
  AudioPlaybackState _playback = const AudioPlaybackState();
  String? lastRetriedId;
  String? lastDeletedId;
  String? lastAuthToken;
  String? lastSyncedApiBaseUrl;

  void updateCalls(List<AnalyzedCallItem> next) {
    _calls
      ..clear()
      ..addAll(next);
    _eventController.add('records_changed');
  }

  void dispose() {
    _eventController.close();
  }

  @override
  Stream<String> get events => _eventController.stream;

  @override
  Future<CallAnalysisSnapshot> getStatus() async {
    return CallAnalysisSnapshot(
      autoSyncEnabled: true,
      apiBaseUrl: 'http://127.0.0.1:8090',
      recordingTreeUri: '',
      lastScanStatus: 'OK',
      phoneStateGranted: true,
      callLogGranted: true,
      audioGranted: true,
      notificationGranted: true,
      analyzedCalls: List<AnalyzedCallItem>.unmodifiable(_calls),
      playbackState: _playback,
      blacklistedNumbers: List<String>.unmodifiable(_blacklist),
    );
  }

  @override
  Future<void> saveConfig({
    required bool autoSyncEnabled,
    required String apiBaseUrl,
  }) async {}

  @override
  Future<void> setAuthToken(String? token, {String? apiBaseUrl}) async {
    lastAuthToken = token;
    lastSyncedApiBaseUrl = apiBaseUrl;
  }

  @override
  Future<void> uploadWithTranscript({
    required String id,
    required String transcript,
  }) async {}

  @override
  Future<void> requestPermissions() async {}

  @override
  Future<void> pickRecordingFolder() async {}

  @override
  Future<void> clearRecordingFolder() async {}

  @override
  Future<void> scanLatestNow() async {}

  @override
  Future<void> retryAnalysis(String id) async {
    lastRetriedId = id;
  }

  @override
  Future<bool> deleteAnalyzedCall(String id) async {
    lastDeletedId = id;
    _calls.removeWhere((c) => c.id == id);
    return true;
  }

  @override
  Future<void> clearAnalyzedCalls() async {
    _calls.clear();
  }

  @override
  Future<bool> toggleBlacklistNumber(String number) async {
    final digits = number.replaceAll(RegExp(r'[^0-9]'), '');
    final exists = _blacklist.any(
      (n) => n.replaceAll(RegExp(r'[^0-9]'), '') == digits,
    );
    if (exists) {
      _blacklist.removeWhere(
        (n) => n.replaceAll(RegExp(r'[^0-9]'), '') == digits,
      );
      return false;
    }
    _blacklist.add(number);
    return true;
  }

  @override
  Future<AudioPlaybackState> playAudio({
    required String recordId,
    required String audioUri,
    required String filename,
    double speed = 1.0,
  }) async {
    _playback = AudioPlaybackState(
      recordId: recordId,
      audioUri: audioUri,
      isPlaying: true,
      isPaused: false,
      positionMs: 2000,
      durationMs: 18000,
      speed: speed,
    );
    return _playback;
  }

  @override
  Future<AudioPlaybackState> pauseAudio() async {
    _playback = AudioPlaybackState(
      recordId: _playback.recordId,
      audioUri: _playback.audioUri,
      isPlaying: false,
      isPaused: true,
      positionMs: _playback.positionMs,
      durationMs: _playback.durationMs,
      speed: _playback.speed,
    );
    return _playback;
  }

  @override
  Future<AudioPlaybackState> resumeAudio() async {
    _playback = AudioPlaybackState(
      recordId: _playback.recordId,
      audioUri: _playback.audioUri,
      isPlaying: true,
      isPaused: false,
      positionMs: _playback.positionMs,
      durationMs: _playback.durationMs,
      speed: _playback.speed,
    );
    return _playback;
  }

  @override
  Future<AudioPlaybackState> seekAudio(int positionMs) async {
    _playback = AudioPlaybackState(
      recordId: _playback.recordId,
      audioUri: _playback.audioUri,
      isPlaying: _playback.isPlaying,
      isPaused: _playback.isPaused,
      positionMs: positionMs,
      durationMs: _playback.durationMs,
      speed: _playback.speed,
    );
    return _playback;
  }

  @override
  Future<AudioPlaybackState> setAudioSpeed(double speed) async {
    _playback = AudioPlaybackState(
      recordId: _playback.recordId,
      audioUri: _playback.audioUri,
      isPlaying: _playback.isPlaying,
      isPaused: _playback.isPaused,
      positionMs: _playback.positionMs,
      durationMs: _playback.durationMs,
      speed: speed,
    );
    return _playback;
  }

  @override
  Future<AudioPlaybackState> getPlaybackState() async => _playback;

  @override
  Future<AudioPlaybackState> stopAudio() async {
    _playback = const AudioPlaybackState();
    return _playback;
  }
}

AnalyzedCallItem _sampleItem({
  required String id,
  required String number,
  CallAnalysisStatus status = CallAnalysisStatus.completed,
  CallVerdict verdict = CallVerdict.scamRisk,
  double uploadProgress = 1.0,
  String transcript = '',
  List<String> evidence = const [],
  String errorMessage = '',
}) {
  final answered = DateTime(2026, 12, 11, 14, 3, 12);
  final ended = answered.add(const Duration(seconds: 18));
  return AnalyzedCallItem(
    id: id,
    callNumber: number,
    direction: CallDirection.incoming,
    answeredAtMs: answered.millisecondsSinceEpoch,
    endedAtMs: ended.millisecondsSinceEpoch,
    durationSec: 18,
    filename: '$number.m4a',
    audioUri: 'content://media/external/audio/media/$id',
    status: status,
    uploadProgress: uploadProgress,
    verdict: verdict,
    riskScore: verdict == CallVerdict.scamRisk ? 96.0 : 12.0,
    tierExecuted: 2,
    scamType: verdict == CallVerdict.scamRisk ? 'Giả danh công an' : '',
    summary: verdict == CallVerdict.scamRisk
        ? 'Giả danh cơ quan công an yêu cầu chuyển khoản.'
        : 'Cuộc gọi giao hàng bình thường.',
    transcript: transcript,
    evidence: evidence,
    sttLatencyMs: 3200,
    aiLatencyMs: 42,
    errorMessage: errorMessage,
    updatedAtMs: ended.millisecondsSinceEpoch,
  );
}

void main() {
  test('parses A/B dialogue turns and formats Vietnamese phone & durations', () {
    final turns = parseDialogueTurns(
      'A: Alo, tôi là cán bộ công an.\nB: Có chuyện gì vậy anh?\nA: Đọc mã OTP để xác minh.',
    );
    expect(turns.length, 3);
    expect(turns[0].speaker, 'A');
    expect(turns[1].speaker, 'B');
    expect(turns[2].speaker, 'A');

    expect(formatVietnamesePhone('0947979716'), '0947 979 716');
    expect(formatCallDuration(18), '18 giây');
    expect(formatCallDuration(84), '1 phút 24 giây');
    expect(formatAudioClock(18000), '00:18');
  });

  testWidgets(
    'CallAnalysisScreen shows badges, filters, live status flip, swipe-delete, and no Edit button',
    (tester) async {
      final analyzing = _sampleItem(
        id: '1',
        number: '0947979716',
        status: CallAnalysisStatus.analyzing,
        verdict: CallVerdict.none,
      );
      final safe = _sampleItem(
        id: '2',
        number: '0912345678',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.lowRisk,
        transcript: 'A: Em giao sách tới cổng nhé.\nB: Ok anh xuống ngay.',
      );
      final gateway = _FakeCallAnalysisGateway(initialCalls: [analyzing, safe]);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Phân tích cuộc gọi lừa đảo'), findsOneWidget);
      expect(find.text('Sửa'), findsNothing);
      expect(find.text('0947 979 716'), findsOneWidget);
      expect(find.text('Đang phân tích'), findsOneWidget);
      expect(find.text('Đã phân tích · An toàn'), findsOneWidget);

      // Live EventChannel push flips badge from Đang phân tích -> Nguy cơ lừa đảo
      final completedScam = _sampleItem(
        id: '1',
        number: '0947979716',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
        transcript: 'A: Tôi là công an điều tra.\nB: Sao lại gọi tôi?',
        evidence: const ['công an'],
      );
      gateway.updateCalls([completedScam, safe]);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Nguy cơ lừa đảo'), findsOneWidget);

      // Filter by Lừa đảo keeps only scam call
      await tester.tap(find.byKey(const Key('filter_tab_scam')));
      await tester.pumpAndSettle();
      expect(find.text('0947 979 716'), findsOneWidget);
      expect(find.text('0912 345 678'), findsNothing);

      // Switch back to Tất cả and swipe to delete
      await tester.tap(find.byKey(const Key('filter_tab_all')));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('call_row_2')),
        const Offset(-500, 0),
      );
      await tester.pumpAndSettle();
      expect(gateway.lastDeletedId, '2');
      expect(find.text('0912 345 678'), findsNothing);
    },
  );

  testWidgets(
    'CallAnalysisDetailScreen hides A/B transcript until audio dropdown is tapped and controls playback',
    (tester) async {
      final scam = _sampleItem(
        id: '99',
        number: '0947979716',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
        transcript:
            'A: Tôi là cán bộ công an yêu cầu chuyển khoản.\nB: Không được đâu nha.',
        evidence: const ['công an', 'chuyển khoản'],
      );
      final gateway = _FakeCallAnalysisGateway(initialCalls: [scam]);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisDetailScreen(
            initialRecord: scam,
            gateway: gateway,
            accessToken: 'test-token',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Call history card visible with duration
      expect(find.text('Lịch sử cuộc gọi'), findsOneWidget);
      expect(find.text('18 giây'), findsOneWidget);

      // Transcript is collapsed by default
      expect(
        find.byKey(const Key('transcript_dialogue_container')),
        findsNothing,
      );

      // Play audio & cycle playback speed 1x -> 1.5x -> 2x
      await tester.tap(find.byKey(const Key('audio_play_pause_button')));
      await tester.pump();
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      expect(find.text('1x'), findsOneWidget);
      await tester.tap(find.byKey(const Key('audio_speed_button')));
      await tester.pump();
      expect(find.text('1.5x'), findsOneWidget);

      // Tap dropdown button at end of audio bar -> A/B transcript appears
      await tester.tap(find.byKey(const Key('transcript_dropdown_button')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('transcript_dialogue_container')),
        findsOneWidget,
      );
      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);

      // Toggle blacklist action
      await tester.scrollUntilVisible(
        find.byKey(const Key('action_toggle_blacklist')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      expect(
        find.text('Đã thêm vào danh sách chặn (bấm để bỏ)'),
        findsOneWidget,
      );
    },
  );

  testWidgets('ScamShieldNavigation requires login to open Cuộc gọi tab', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox.shrink(),
          bottomNavigationBar: ScamShieldNavigation(
            selected: ScamShieldTab.check,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cuộc gọi'), findsOneWidget);
    expect(find.text('Huy hiệu'), findsNothing);

    await tester.tap(find.text('Cuộc gọi'));
    await tester.pumpAndSettle();

    expect(find.text('Cần đăng nhập'), findsOneWidget);
    expect(
      find.text('Vui lòng đăng nhập để sử dụng Phân tích cuộc gọi lừa đảo.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'CallAnalysisScreen syncs auth token and renders upload progress percentage on list and detail',
    (tester) async {
      final uploading = _sampleItem(
        id: '3',
        number: '0988111222',
        status: CallAnalysisStatus.analyzing,
        verdict: CallVerdict.none,
        uploadProgress: 0.45,
      );
      final gateway = _FakeCallAnalysisGateway(initialCalls: [uploading]);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(
            gateway: gateway,
            accessToken: 'jwt-abc-123',
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(gateway.lastAuthToken, 'jwt-abc-123');
      expect(gateway.lastSyncedApiBaseUrl, isNotNull);
      expect(find.text('Đang tải lên 45%'), findsOneWidget);

      await tester.tap(find.text('0988 111 222'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.text('Đang tải tệp ghi âm lên máy chủ (45%)...'),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    },
  );
}
