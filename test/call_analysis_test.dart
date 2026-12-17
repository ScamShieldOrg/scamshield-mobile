import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scamshield_mobile/app/app.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_audio_recording_card.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_models.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_screen.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_navigation.dart';

class _FakeCallAnalysisGateway implements CallAnalysisGateway {
  _FakeCallAnalysisGateway({
    required List<AnalyzedCallItem> initialCalls,
    List<String> blacklist = const [],
    this.pendingOpenCallId,
    this.callScreeningRoleHeld = true,
    this.grantScreeningRoleOnRequest = true,
  }) : _calls = List<AnalyzedCallItem>.from(initialCalls),
       _blacklist = List<String>.from(blacklist);

  final _eventController = StreamController<String>.broadcast();
  final List<AnalyzedCallItem> _calls;
  final List<String> _blacklist;
  String? pendingOpenCallId;
  bool callScreeningRoleHeld;
  bool grantScreeningRoleOnRequest;
  int roleRequestCount = 0;
  AudioPlaybackState _playback = const AudioPlaybackState();
  String? lastRetriedId;
  String? lastDeletedId;
  String? lastAuthToken;
  String? lastSyncedApiBaseUrl;

  void emitEvent(String event) {
    _eventController.add(event);
  }

  void setCallsSilently(List<AnalyzedCallItem> next) {
    _calls
      ..clear()
      ..addAll(next);
  }

  void updateCalls(List<AnalyzedCallItem> next) {
    setCallsSilently(next);
    emitEvent('records_changed');
  }

  void dispose() {
    _eventController.close();
  }

  @override
  Stream<String> get events => _eventController.stream;

  @override
  Future<String?> consumePendingOpenCallId() async {
    final next = pendingOpenCallId;
    pendingOpenCallId = null;
    return next;
  }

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
      callScreeningRoleHeld: callScreeningRoleHeld,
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
  Future<bool> requestCallScreeningRole() async {
    roleRequestCount += 1;
    if (grantScreeningRoleOnRequest) {
      callScreeningRoleHeld = true;
    }
    return callScreeningRoleHeld;
  }

  @override
  Future<bool> toggleBlacklistNumber(String number) async {
    final canonical = normalizeCanonicalCallNumber(number);
    final exists = _blacklist.any(
      (n) => normalizeCanonicalCallNumber(n) == canonical,
    );
    if (exists) {
      _blacklist.removeWhere(
        (n) => normalizeCanonicalCallNumber(n) == canonical,
      );
      return false;
    }
    _blacklist.add(canonical);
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
  testWidgets('bản ghi thử lấy URL mới trên màn hình nhỏ và chữ lớn', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 660);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final gateway = _FakeCallAnalysisGateway(initialCalls: []);
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(32),
            child: CallAudioRecordingCard(
              record: _sampleItem(id: 'report-audio-42', number: '0900000000'),
              gateway: gateway,
              showTranscript: false,
              resolveAudioUri: () async {
                if (++requests == 1) throw const FormatException('expired');
                return Uri.parse('https://audio.test/fresh');
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('audio_play_pause_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lấy đường dẫn mới và phát lại'));
    await tester.pump();
    expect(
      (await gateway.getPlaybackState()).audioUri,
      'https://audio.test/fresh',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test('parses A/B dialogue turns and formats Vietnamese phone & durations', () {
    final turns = parseDialogueTurns(
      'A: Alo, tôi là cán bộ công an.\nB: Có chuyện gì vậy anh?\nA: Đọc mã OTP để xác minh.',
    );
    expect(turns.length, 3);
    expect(turns[0].speaker, 'A');
    expect(turns[0].speakerIndex, 0);
    expect(turns[1].speaker, 'B');
    expect(turns[1].speakerIndex, 1);
    expect(turns[2].speaker, 'A');

    final namedTurns = parseDialogueTurns(
      'Người gọi: Em gọi báo đơn hàng đang bị giữ.\nNgười nhận: Tôi sẽ kiểm tra trên ứng dụng.',
    );
    expect(namedTurns.length, 2);
    expect(namedTurns[0].speaker, 'Người gọi');
    expect(namedTurns[0].speakerIndex, 0);
    expect(namedTurns[1].speaker, 'Người nhận');
    expect(namedTurns[1].speakerIndex, 1);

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
        uploadProgress: 0.23,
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
      expect(find.text('Đang phân tích 23%'), findsOneWidget);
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

      // Audio recording card is a separate card strictly ABOVE AI analysis card
      final audioCard = find.byKey(const Key('call_audio_section_card'));
      final aiCard = find.byKey(const Key('call_ai_analysis_card'));
      expect(audioCard, findsOneWidget);
      expect(aiCard, findsOneWidget);
      expect(
        find.descendant(
          of: audioCard,
          matching: find.text('Bản ghi âm cuộc gọi'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: aiCard,
          matching: find.text('Kết quả phân tích AI'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: audioCard,
          matching: find.byKey(const Key('audio_play_pause_button')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: aiCard,
          matching: find.byKey(const Key('audio_play_pause_button')),
        ),
        findsNothing,
      );
      final audioRect = tester.getRect(audioCard);
      final aiRect = tester.getRect(aiCard);
      expect(audioRect.top, lessThan(aiRect.top));
      expect(audioRect.bottom, lessThanOrEqualTo(aiRect.top));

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

      // Tap dropdown button at end of audio bar -> A/B transcript appears inside audio card
      await tester.tap(find.byKey(const Key('transcript_dropdown_button')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: audioCard,
          matching: find.byKey(const Key('transcript_dialogue_container')),
        ),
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
      await tester.ensureVisible(
        find.byKey(const Key('action_toggle_blacklist')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      expect(find.text('Đang chặn số này (bấm để bỏ chặn)'), findsOneWidget);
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
    'CallAnalysisScreen syncs auth token and renders staged 23-52-87-100% progress on list and detail',
    (tester) async {
      final stage23 = _sampleItem(
        id: '3',
        number: '0988111222',
        status: CallAnalysisStatus.analyzing,
        verdict: CallVerdict.none,
        uploadProgress: 0.23,
      );
      final gateway = _FakeCallAnalysisGateway(initialCalls: [stage23]);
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
      expect(find.text('Đang phân tích 23%'), findsOneWidget);

      await tester.tap(find.text('0988 111 222'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Đang tải bản ghi âm lên máy chủ...'), findsOneWidget);
      expect(find.text('23%'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      gateway.updateCalls([
        _sampleItem(
          id: '3',
          number: '0988111222',
          status: CallAnalysisStatus.analyzing,
          verdict: CallVerdict.none,
          uploadProgress: 0.52,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.text('Đang chuyển giọng nói thành lời thoại...'),
        findsOneWidget,
      );
      expect(find.text('52%'), findsOneWidget);

      gateway.updateCalls([
        _sampleItem(
          id: '3',
          number: '0988111222',
          status: CallAnalysisStatus.analyzing,
          verdict: CallVerdict.none,
          uploadProgress: 0.87,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.text('Đang phân tích dấu hiệu lừa đảo bằng AI...'),
        findsOneWidget,
      );
      expect(find.text('87%'), findsOneWidget);

      gateway.updateCalls([
        _sampleItem(
          id: '3',
          number: '0988111222',
          status: CallAnalysisStatus.analyzing,
          verdict: CallVerdict.none,
          uploadProgress: 1.0,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Hoàn tất phân tích cuộc gọi'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
    },
  );

  test(
    'MethodChannelCallAnalysisGateway shares one EventChannel subscription across listeners and handles MissingPluginException',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const eventChannelName = 'scamshield/call_analysis_events';
      const methodChannelName = 'scamshield/voip_shield';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      var listenCalls = 0;
      var cancelCalls = 0;
      messenger.setMockMethodCallHandler(
        const MethodChannel(eventChannelName),
        (call) async {
          if (call.method == 'listen') listenCalls++;
          if (call.method == 'cancel') cancelCalls++;
          return null;
        },
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel(methodChannelName),
        (call) async {
          if (call.method == 'consumePendingOpenCallId') return 'call-42';
          return null;
        },
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(
          const MethodChannel(eventChannelName),
          null,
        );
        messenger.setMockMethodCallHandler(
          const MethodChannel(methodChannelName),
          null,
        );
      });

      const gateway = MethodChannelCallAnalysisGateway();
      expect(await gateway.consumePendingOpenCallId(), 'call-42');

      final listEvents = <String>[];
      final detailEvents = <String>[];
      final listSub = gateway.events.listen(listEvents.add);
      final detailSub = gateway.events.listen(detailEvents.add);
      await Future<void>.delayed(Duration.zero);

      expect(listenCalls, 1);
      expect(cancelCalls, 0);

      // Popping detail screen cancels only its subscription, keeping platform stream active
      await detailSub.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(cancelCalls, 0);

      final envelope = const StandardMethodCodec().encodeSuccessEnvelope(
        'records_changed',
      );
      await messenger.handlePlatformMessage(eventChannelName, envelope, (_) {});
      await Future<void>.delayed(Duration.zero);
      expect(listEvents, ['records_changed']);
      expect(detailEvents, isEmpty);

      await listSub.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(cancelCalls, 1);

      // MissingPluginException returns null cleanly
      messenger.setMockMethodCallHandler(
        const MethodChannel(methodChannelName),
        null,
      );
      expect(await gateway.consumePendingOpenCallId(), isNull);
    },
  );

  testWidgets(
    'CallAnalysisScreen keeps receiving live updates after popping detail and refreshes on app resume',
    (tester) async {
      final first = _sampleItem(
        id: 'c1',
        number: '0947979716',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.lowRisk,
      );
      final gateway = _FakeCallAnalysisGateway(initialCalls: [first]);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0947 979 716'), findsOneWidget);

      // Open detail and pop back to list
      await tester.tap(find.text('0947 979 716'));
      await tester.pumpAndSettle();
      expect(find.text('Chi tiết cuộc gọi'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Phân tích cuộc gọi lừa đảo'), findsOneWidget);

      // EventChannel push still updates list after popping detail
      final second = _sampleItem(
        id: 'c2',
        number: '0901222333',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
      );
      gateway.updateCalls([second, first]);
      await tester.pumpAndSettle();
      expect(find.text('0901 222 333'), findsOneWidget);

      // AppLifecycleState.resumed triggers automatic refresh without manual reload or event push
      final third = _sampleItem(
        id: 'c3',
        number: '0909888777',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
      );
      gateway.setCallsSilently([third, second, first]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('0909 888 777'), findsOneWidget);
    },
  );

  testWidgets(
    'ScamShieldApp deep-links to CallAnalysisDetailScreen on open_call_detail stream event without duplicate push',
    (tester) async {
      final target = _sampleItem(
        id: 'deep-1',
        number: '0933444555',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
        transcript: 'A: Chuyển tiền ngay.\nB: Không.',
        evidence: const ['Chuyển tiền'],
      );
      final gateway = _FakeCallAnalysisGateway(initialCalls: [target]);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          restoreSessionOnStart: false,
          callAnalysisGateway: gateway,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chi tiết cuộc gọi'), findsNothing);

      gateway.emitEvent('open_call_detail:deep-1');
      await tester.pumpAndSettle();
      expect(find.text('Chi tiết cuộc gọi'), findsOneWidget);
      expect(find.text('0933 444 555'), findsOneWidget);

      // Duplicate event for already-open record does not push a second route
      gateway.emitEvent('open_call_detail:deep-1');
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Chi tiết cuộc gọi'), findsNothing);
    },
  );

  testWidgets(
    'ScamShieldApp deep-links to CallAnalysisDetailScreen from cold-start consumePendingOpenCallId',
    (tester) async {
      final coldTarget = _sampleItem(
        id: 'cold-1',
        number: '0977888999',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
        transcript: 'A: Xác minh tài khoản ngân hàng.\nB: Để tôi kiểm tra.',
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: [coldTarget],
        pendingOpenCallId: 'cold-1',
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          restoreSessionOnStart: false,
          callAnalysisGateway: gateway,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Chi tiết cuộc gọi'), findsOneWidget);
      expect(find.text('0977 888 999'), findsOneWidget);
    },
  );

  test(
    'normalizeCanonicalCallNumber matches +84 and domestic 0-prefixed formats',
    () {
      expect(normalizeCanonicalCallNumber('+84 901 234 567'), '0901234567');
      expect(normalizeCanonicalCallNumber('84901234567'), '0901234567');
      expect(normalizeCanonicalCallNumber('0901-234-567'), '0901234567');

      final snapshot = CallAnalysisSnapshot(
        autoSyncEnabled: true,
        apiBaseUrl: 'https://api.scamshield.vn',
        recordingTreeUri: '',
        lastScanStatus: '',
        phoneStateGranted: true,
        callLogGranted: true,
        audioGranted: true,
        notificationGranted: true,
        callScreeningRoleHeld: true,
        analyzedCalls: const [],
        playbackState: const AudioPlaybackState(),
        blacklistedNumbers: const ['0901234567'],
      );
      expect(snapshot.isNumberBlacklisted('+84901234567'), isTrue);
      expect(snapshot.isNumberBlacklisted('84 901 234 567'), isTrue);
      expect(snapshot.isNumberBlacklisted('0901234567'), isTrue);
      expect(snapshot.isNumberBlacklisted('0909999999'), isFalse);
    },
  );

  testWidgets(
    'CallAnalysisDetailScreen checks ROLE_CALL_SCREENING before activating blocking',
    (tester) async {
      final scam = _sampleItem(
        id: 'role-test-1',
        number: '+84901234567',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: [scam],
        callScreeningRoleHeld: false,
        grantScreeningRoleOnRequest: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisDetailScreen(
            initialRecord: scam,
            gateway: gateway,
            initialCallScreeningRoleHeld: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('action_toggle_blacklist')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const Key('action_toggle_blacklist')),
      );
      await tester.pumpAndSettle();

      // Clearly shows blocking is inactive when role is missing
      expect(
        find.text('Chặn cuộc gọi chưa kích hoạt, chạm để cấp quyền và chặn'),
        findsOneWidget,
      );

      // Tapping requests the role; when denied, does not activate blocking
      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 1);
      expect(find.text('Đang chặn số này (bấm để bỏ chặn)'), findsNothing);

      // When user grants role on next tap, blocking activates cleanly
      gateway.grantScreeningRoleOnRequest = true;
      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 2);
      expect(find.text('Đang chặn số này (bấm để bỏ chặn)'), findsOneWidget);
    },
  );
}
