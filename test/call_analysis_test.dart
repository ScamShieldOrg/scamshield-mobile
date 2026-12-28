import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scamshield_mobile/app/android_permissions.dart';
import 'package:scamshield_mobile/app/app.dart';
import 'package:scamshield_mobile/app/auth_state.dart';
import 'package:scamshield_mobile/app/protection_sync_model.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/data/models/auth_session.dart';
import 'package:scamshield_mobile/data/models/auth_user.dart';
import 'package:scamshield_mobile/data/models/user_scam_check_quota.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/repositories/user_quota_repository.dart';
import 'package:scamshield_mobile/ui/call_analysis/blocked_calls_history_sheet.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_models.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_block_dialog.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_history_ttl_picker.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_recording_picker_sheet.dart';
import 'package:scamshield_mobile/ui/report/report_screen.dart';
import 'package:scamshield_mobile/ui/shared/collapsible_scroll_fab.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_navigation.dart';

class _DelayedAuthRepository extends AuthRepository {
  _DelayedAuthRepository(this.restoreCompleter);

  final Completer<AuthSession?> restoreCompleter;

  @override
  Future<AuthSession?> restoreSession() => restoreCompleter.future;

  @override
  Future<void> logout(AuthSession? currentSession) async {}
}

class _StubUserQuotaRepository extends UserQuotaRepository {
  @override
  Future<UserScamCheckQuota> fetchMyQuota({required String accessToken}) async {
    return const UserScamCheckQuota(limit: 50, used: 0, remaining: 50);
  }
}

class _FakeCallAnalysisGateway implements CallAnalysisGateway {
  _FakeCallAnalysisGateway({
    required List<AnalyzedCallItem> initialCalls,
    List<String> blacklist = const [],
    List<BlockedCallLogEntry> blockedCallLogs = const [],
    Map<String, String> contactNamesByCanonical = const {},
    this.recordingListResult = const CallRecordingListResult(items: []),
    this.pendingOpenCallId,
    this.pendingOpenBlockedHistory,
    this.callScreeningRoleAvailable = true,
    this.callScreeningRoleHeld = true,
    this.callScreeningEnabled = true,
    this.grantScreeningRoleOnRequest = true,
    this.callRedirectionRoleAvailable = true,
    this.callRedirectionRoleHeld = true,
    this.grantRedirectionRoleOnRequest = true,
    this.contactsPermissionGranted = false,
    this.grantContactsOnRequest = false,
    this.clearBlockedHistoryResult = true,
    this.lastScanStatus = 'OK',
    this.autoBlockOnScam = false,
    this.callerIdEnabled = true,
    this.overlayPermissionGranted = false,
  }) : _calls = List<AnalyzedCallItem>.from(initialCalls),
       _blacklist = List<String>.from(blacklist),
       _blockedCallLogs = List<BlockedCallLogEntry>.from(blockedCallLogs),
       _contactNamesByCanonical = Map<String, String>.from(
         contactNamesByCanonical,
       );

  final _eventController = StreamController<String>.broadcast();
  final List<AnalyzedCallItem> _calls;
  final List<String> _blacklist;
  final List<BlockedCallLogEntry> _blockedCallLogs;
  final Map<String, String> _contactNamesByCanonical;
  CallRecordingListResult recordingListResult;
  Future<CallRecordingListResult> Function(int maxItems, int maxAgeDays)?
  onListCallRecordings;
  Future<StartRecordingAnalysisResult> Function(
    CallRecordingCandidate candidate,
  )?
  onAnalyzeSelectedRecording;
  final List<({int maxItems, int maxAgeDays})> listRecordingsCalls = [];
  final List<CallRecordingCandidate> analyzedCandidates = [];
  final List<String> playAudioRecordIds = [];
  int pauseAudioCount = 0;
  int resumeAudioCount = 0;
  int stopAudioCount = 0;
  String? pendingOpenCallId;
  PendingBlockedHistoryRequest? pendingOpenBlockedHistory;
  bool callScreeningRoleAvailable;
  bool callScreeningRoleHeld;
  bool callRedirectionRoleAvailable;
  bool callRedirectionRoleHeld;
  bool clearBlockedHistoryResult;
  bool failNextGetStatus = false;
  bool callScreeningEnabled;
  bool contactsPermissionGranted;
  bool grantContactsOnRequest;
  bool grantScreeningRoleOnRequest;
  bool grantRedirectionRoleOnRequest;
  String lastScanStatus;
  bool autoSyncEnabled = true;
  bool autoBlockOnScam;
  bool callerIdEnabled;
  bool overlayPermissionGranted;
  int historyTtlDays = kDefaultAnalyzedCallTtlDays;
  int getStatusCount = 0;
  int roleRequestCount = 0;
  int redirectionRoleRequestCount = 0;
  final List<String> roleRequestOrder = [];
  int openSettingsCount = 0;
  Future<void> Function()? onSaveConfig;
  final List<({String apiBaseUrl, bool triggerSync})> configureCallerIdCalls =
      [];
  int contactsRequestCount = 0;
  final List<bool> contactsRequestForceArgs = [];
  int clearBlockedHistoryCount = 0;
  final List<(String, bool)> setBlockedCalls = [];
  final List<String> deletedBlockedHistoryNumbers = [];
  final List<String?> setActiveAccountCalls = [];
  final List<
    ({
      bool autoSyncEnabled,
      String apiBaseUrl,
      int? historyTtlDays,
      bool? autoBlockOnScam,
      bool? callerIdEnabled,
    })
  >
  saveConfigCalls = [];
  AudioPlaybackState _playback = const AudioPlaybackState();
  String? lastDeletedId;
  String? lastAuthToken;
  String? lastSyncedApiBaseUrl;

  List<String> get currentBlacklist => List<String>.unmodifiable(_blacklist);

  void addBlockedCallLog(BlockedCallLogEntry entry) {
    _blockedCallLogs.add(entry);
  }

  void emitEvent(String event) {
    _eventController.add(event);
  }

  void setCallsSilently(List<AnalyzedCallItem> next) {
    _calls
      ..clear()
      ..addAll(next);
  }

  void setRecordingListResult(CallRecordingListResult next) {
    recordingListResult = next;
  }

  void setPlaybackState(AudioPlaybackState next, {bool emit = true}) {
    _playback = next;
    if (emit) {
      emitEvent('playback_changed');
    }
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
  Future<PendingBlockedHistoryRequest?>
  consumePendingOpenBlockedHistory() async {
    final next = pendingOpenBlockedHistory;
    pendingOpenBlockedHistory = null;
    return next;
  }

  @override
  Future<CallAnalysisSnapshot> getStatus() async {
    getStatusCount += 1;
    if (failNextGetStatus) {
      failNextGetStatus = false;
      throw StateError('Simulated status refresh failure');
    }
    return CallAnalysisSnapshot(
      autoSyncEnabled: autoSyncEnabled,
      apiBaseUrl: 'http://127.0.0.1:8090',
      recordingTreeUri: '',
      lastScanStatus: lastScanStatus,
      phoneStateGranted: true,
      callLogGranted: true,
      audioGranted: true,
      notificationGranted: true,
      callScreeningRoleAvailable: callScreeningRoleAvailable,
      callScreeningRoleHeld: callScreeningRoleHeld,
      callRedirectionRoleAvailable: callRedirectionRoleAvailable,
      callRedirectionRoleHeld: callRedirectionRoleHeld,
      callScreeningEnabled: callScreeningEnabled,
      contactsPermissionGranted: contactsPermissionGranted,
      historyTtlDays: historyTtlDays,
      autoBlockOnScam: autoBlockOnScam,
      callerIdEnabled: callerIdEnabled,
      overlayPermissionGranted: overlayPermissionGranted,
      analyzedCalls: List<AnalyzedCallItem>.unmodifiable(_calls),
      playbackState: _playback,
      blacklistedNumbers: List<String>.unmodifiable(_blacklist),
      blockedCallLogs: List<BlockedCallLogEntry>.unmodifiable(_blockedCallLogs),
      contactNamesByCanonical: Map<String, String>.unmodifiable(
        _contactNamesByCanonical,
      ),
    );
  }

  @override
  Future<void> saveConfig({
    required bool autoSyncEnabled,
    required String apiBaseUrl,
    int? historyTtlDays,
    bool? autoBlockOnScam,
    bool? callerIdEnabled,
  }) async {
    saveConfigCalls.add((
      autoSyncEnabled: autoSyncEnabled,
      apiBaseUrl: apiBaseUrl,
      historyTtlDays: historyTtlDays,
      autoBlockOnScam: autoBlockOnScam,
      callerIdEnabled: callerIdEnabled,
    ));
    if (onSaveConfig != null) {
      await onSaveConfig!();
    }
    this.autoSyncEnabled = autoSyncEnabled;
    if (historyTtlDays != null) {
      this.historyTtlDays = clampAnalyzedCallTtlDays(historyTtlDays);
    }
    if (autoBlockOnScam != null) {
      this.autoBlockOnScam = autoBlockOnScam;
    }
    if (callerIdEnabled != null) {
      this.callerIdEnabled = callerIdEnabled;
    }
  }

  @override
  Future<void> setActiveAccount(String? accountKey) async {
    setActiveAccountCalls.add(accountKey);
  }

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
  Future<CallRecordingListResult> listCallRecordings({
    int maxItems = 20,
    int maxAgeDays = 30,
  }) async {
    listRecordingsCalls.add((maxItems: maxItems, maxAgeDays: maxAgeDays));
    if (onListCallRecordings != null) {
      return onListCallRecordings!(maxItems, maxAgeDays);
    }
    return recordingListResult;
  }

  @override
  Future<StartRecordingAnalysisResult> analyzeSelectedRecording(
    CallRecordingCandidate candidate,
  ) async {
    analyzedCandidates.add(candidate);
    if (onAnalyzeSelectedRecording != null) {
      return onAnalyzeSelectedRecording!(candidate);
    }
    final admitted = AnalyzedCallItem(
      id: 'admitted-${candidate.id}',
      callNumber: candidate.callNumber,
      direction: candidate.direction,
      answeredAtMs: candidate.callTimestampMs,
      endedAtMs: candidate.endedAtMs,
      durationSec: candidate.durationSec,
      filename: candidate.displayName,
      audioUri: candidate.audioUri,
      status: CallAnalysisStatus.analyzing,
      uploadProgress: 0.23,
      verdict: CallVerdict.none,
      riskScore: 0,
      tierExecuted: 0,
      scamType: '',
      summary: '',
      transcript: '',
      evidence: const [],
      sttLatencyMs: 0,
      aiLatencyMs: 0,
      errorMessage: '',
      updatedAtMs: candidate.lastModifiedMs,
    );
    _calls.insert(0, admitted);
    return StartRecordingAnalysisResult(
      ok: true,
      alreadyExists: false,
      recordId: admitted.id,
      record: admitted,
    );
  }

  @override
  Future<void> retryAnalysis(String id) async {}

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
    roleRequestOrder.add('screening');
    if (grantScreeningRoleOnRequest) {
      callScreeningRoleHeld = true;
    }
    return callScreeningRoleHeld;
  }

  @override
  Future<bool> requestCallRedirectionRole() async {
    redirectionRoleRequestCount += 1;
    roleRequestOrder.add('redirection');
    if (grantRedirectionRoleOnRequest) {
      callRedirectionRoleHeld = true;
    }
    return callRedirectionRoleHeld;
  }

  bool failNextBlockUpdate = false;

  @override
  Future<bool?> setNumberBlocked(String number, {required bool blocked}) async {
    setBlockedCalls.add((number, blocked));
    if (failNextBlockUpdate) {
      failNextBlockUpdate = false;
      return null;
    }
    final canonical = normalizeCanonicalCallNumber(number);
    if (canonical.isEmpty) return null;
    _blacklist.removeWhere((n) => normalizeCanonicalCallNumber(n) == canonical);
    if (blocked) {
      _blacklist.add(canonical);
      callScreeningEnabled = true;
      return true;
    }
    return false;
  }

  @override
  Future<List<String>> setNumbersBlocked(
    List<String> numbers, {
    required bool blocked,
  }) async {
    final updated = <String>[];
    for (final number in numbers) {
      final result = await setNumberBlocked(number, blocked: blocked);
      if (result == blocked) {
        updated.add(normalizeCanonicalCallNumber(number));
      }
    }
    return updated;
  }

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
  }) async {
    final canonical = normalizeCanonicalCallNumber(number);
    deletedBlockedHistoryNumbers.add(number);
    final idSet = recordIds?.toSet();
    _blockedCallLogs.removeWhere((entry) {
      final entryCanonical = normalizeCanonicalCallNumber(
        entry.normalizedNumber.isNotEmpty
            ? entry.normalizedNumber
            : entry.rawNumber,
      );
      if (entryCanonical != canonical) return false;
      if (idSet != null && idSet.isNotEmpty && entry.id != null) {
        return idSet.contains(entry.id);
      }
      if (maxTimestampMs != null && maxTimestampMs > 0) {
        return entry.timestampMs <= maxTimestampMs;
      }
      return true;
    });
    return true;
  }

  @override
  Future<bool> clearBlockedCallHistory() async {
    clearBlockedHistoryCount += 1;
    if (!clearBlockedHistoryResult) return false;
    _blockedCallLogs.clear();
    return true;
  }

  @override
  Future<bool> openCallScreeningSettings() async {
    openSettingsCount += 1;
    return true;
  }

  @override
  Future<bool> configureCallerId({
    required String apiBaseUrl,
    bool triggerSync = true,
  }) async {
    configureCallerIdCalls.add((
      apiBaseUrl: apiBaseUrl,
      triggerSync: triggerSync,
    ));
    return true;
  }

  @override
  Future<bool> requestContactsPermissionIfNeeded({bool force = false}) async {
    contactsRequestCount += 1;
    contactsRequestForceArgs.add(force);
    if (grantContactsOnRequest) {
      contactsPermissionGranted = true;
    }
    return contactsPermissionGranted;
  }

  @override
  Future<AudioPlaybackState> playAudio({
    required String recordId,
    required String audioUri,
    required String filename,
    double speed = 1.0,
  }) async {
    playAudioRecordIds.add(recordId);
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
    pauseAudioCount += 1;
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
    resumeAudioCount += 1;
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
    stopAudioCount += 1;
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
  CallAnalysisErrorType errorType = CallAnalysisErrorType.none,
  int retryAttempt = 0,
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
    errorType: errorType,
    retryAttempt: retryAttempt,
    updatedAtMs: ended.millisecondsSinceEpoch,
  );
}

class _SyncOptions extends Fake
    with ChangeNotifier
    implements ProtectionSyncModel {
  @override
  Set<String>? options;
  @override
  String? owner = 'user:7';
}

void main() {
  testWidgets('unknown sync requires confirmation, disabled CALL skips it', (
    tester,
  ) async {
    final sync = _SyncOptions();
    final gateway = _FakeCallAnalysisGateway(
      initialCalls: [
        _sampleItem(
          id: '2',
          number: '0912345678',
          status: CallAnalysisStatus.completed,
          verdict: CallVerdict.lowRisk,
        ),
      ],
    );
    addTearDown(gateway.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ProtectionSyncModel>.value(
        value: sync,
        child: MaterialApp(home: CallAnalysisScreen(gateway: gateway)),
      ),
    );
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('call_row_2'));
    await tester.drag(row, const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hủy'));
    await tester.pumpAndSettle();
    expect(gateway.lastDeletedId, isNull);
    sync.options = {'ASKED'};
    await tester.drag(row, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(gateway.lastDeletedId, '2');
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
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('call_row_2')),
          matching: find.text('An toàn'),
        ),
        findsOneWidget,
      );
      expect(find.text('Đã phân tích · An toàn'), findsNothing);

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

      await tester.tap(find.byKey(const Key('filter_tab_scam')));
      await tester.pumpAndSettle();
      expect(find.text('0947 979 716'), findsOneWidget);
      expect(find.text('0912 345 678'), findsNothing);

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
    'CallAnalysisScreen filter tabs show All, Scam, and Safe and keep non-verdict calls only in All',
    (tester) async {
      tester.view.physicalSize = const Size(800, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final scam = _sampleItem(
        id: 'scam-1',
        number: '0947979716',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
      );
      final safe = _sampleItem(
        id: 'safe-1',
        number: '0912345678',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.lowRisk,
      );
      final unknown = _sampleItem(
        id: 'unknown-1',
        number: '0981111222',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.unknown,
      );
      final analyzing = _sampleItem(
        id: 'analyzing-1',
        number: '0972222333',
        status: CallAnalysisStatus.analyzing,
        verdict: CallVerdict.none,
        uploadProgress: 0.4,
      );
      final failed = _sampleItem(
        id: 'failed-1',
        number: '0963333444',
        status: CallAnalysisStatus.failed,
        verdict: CallVerdict.none,
        errorMessage: 'analysis failed',
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: [scam, safe, unknown, analyzing, failed],
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('filter_tab_all')), findsOneWidget);
      expect(find.byKey(const Key('filter_tab_scam')), findsOneWidget);
      expect(find.byKey(const Key('filter_tab_safe')), findsOneWidget);
      expect(find.text('Tất cả'), findsOneWidget);
      expect(find.text('Lừa đảo'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('filter_tab_safe')),
          matching: find.text('An toàn'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('call_row_safe-1')),
          matching: find.text('An toàn'),
        ),
        findsOneWidget,
      );
      expect(find.text('Đang xử lý'), findsNothing);

      expect(find.text('0947 979 716'), findsOneWidget);
      expect(find.text('0912 345 678'), findsOneWidget);
      expect(find.text('0981 111 222'), findsOneWidget);
      expect(find.text('0972 222 333'), findsOneWidget);
      expect(find.text('0963 333 444'), findsOneWidget);

      await tester.tap(find.byKey(const Key('filter_tab_scam')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('0947 979 716'), findsOneWidget);
      expect(find.text('0912 345 678'), findsNothing);
      expect(find.text('0981 111 222'), findsNothing);
      expect(find.text('0972 222 333'), findsNothing);
      expect(find.text('0963 333 444'), findsNothing);

      await tester.tap(find.byKey(const Key('filter_tab_safe')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('0912 345 678'), findsOneWidget);
      expect(find.text('0947 979 716'), findsNothing);
      expect(find.text('0981 111 222'), findsNothing);
      expect(find.text('0972 222 333'), findsNothing);
      expect(find.text('0963 333 444'), findsNothing);

      await tester.tap(find.byKey(const Key('filter_tab_all')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('0947 979 716'), findsOneWidget);
      expect(find.text('0912 345 678'), findsOneWidget);
      expect(find.text('0981 111 222'), findsOneWidget);
      expect(find.text('0972 222 333'), findsOneWidget);
      expect(find.text('0963 333 444'), findsOneWidget);
    },
  );

  testWidgets('Call report resolves only the selected ready recording', (
    tester,
  ) async {
    const id = 'ac164d5c-4280-42e2-a7f4-5e76a4d8cdcd';
    final call = AnalyzedCallItem.fromMap({
      'id': 'local',
      'serverRecordingId': id,
      'callNumber': '0947979716',
      'verdict': 'SCAM',
    });
    final gateway = _FakeCallAnalysisGateway(initialCalls: [call]);
    addTearDown(gateway.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: CallAnalysisDetailScreen(
          initialRecord: call,
          gateway: gateway,
          accessToken: 'token',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final report = find.byKey(const Key('action_report_scam'));
    await tester.ensureVisible(report);
    await tester.tap(report);
    await tester.pumpAndSettle();
    final screen = tester.widget<ReportScreen>(find.byType(ReportScreen));
    expect(screen.initialPhoneNumber, call.callNumber);
    var ready = false;
    var playbackRequests = 0;
    await http.runWithClient(
      () async {
        final load = screen.loadCallEvidence!;
        expect((await load('token')).resolveAudioUri, isNull);
        ready = true;
        final evidence = await load('token');
        expect(evidence.gateway, same(gateway));
        expect(evidence.recording.serverRecordingId, id);
        expect(playbackRequests, 0);
        expect(
          await evidence.resolveAudioUri!(),
          Uri.parse('https://example.org/audio'),
        );
        expect(playbackRequests, 1);
      },
      () => MockClient((request) async {
        final playback = request.url.path.endsWith('/playback-url');
        if (playback) playbackRequests++;
        expect(
          request.url.path,
          endsWith('/audio/recordings/$id${playback ? "/playback-url" : ""}'),
        );
        return http.Response(
          jsonEncode({
            'data': playback
                ? {'playbackUrl': 'https://example.org/audio'}
                : {'recordingId': id, 'status': ready ? 'READY' : 'PROCESSING'},
          }),
          200,
        );
      }),
    );
  });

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

      expect(find.text('Lịch sử cuộc gọi'), findsOneWidget);
      expect(find.text('18 giây'), findsOneWidget);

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

      expect(
        find.byKey(const Key('transcript_dialogue_container')),
        findsNothing,
      );
      expect(find.text('Sao chép lời thoại'), findsNothing);
      expect(find.byKey(const Key('action_copy_transcript')), findsNothing);

      await tester.tap(find.byKey(const Key('audio_play_pause_button')));
      await tester.pump();
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      final playing = await gateway.getPlaybackState();
      gateway.setPlaybackState(const AudioPlaybackState(), emit: false);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(find.byIcon(Icons.pause_rounded), findsNothing);

      gateway.setPlaybackState(playing);
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      expect(find.text('1x'), findsOneWidget);
      await tester.tap(find.byKey(const Key('audio_speed_button')));
      await tester.pump();
      expect(find.text('1.5x'), findsOneWidget);

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? copiedText;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          final args = call.arguments as Map<Object?, Object?>?;
          copiedText = args?['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.tap(find.byKey(const Key('transcript_dropdown_button')));
      await tester.pumpAndSettle();
      final transcriptBox = find.byKey(
        const Key('transcript_dialogue_container'),
      );
      expect(
        find.descendant(of: audioCard, matching: transcriptBox),
        findsOneWidget,
      );
      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);

      final copyButton = find.descendant(
        of: transcriptBox,
        matching: find.byKey(const Key('action_copy_transcript')),
      );
      expect(copyButton, findsOneWidget);
      await tester.tap(copyButton);
      await tester.pumpAndSettle();
      expect(copiedText, scam.transcript.trim());
      expect(
        find.text('Đã sao chép lời thoại vào bộ nhớ tạm.'),
        findsOneWidget,
      );

      expect(find.byKey(const Key('call_detail_blocked_pill')), findsNothing);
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
      expect(find.text('Chặn số này?'), findsOneWidget);
      await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
      await tester.pumpAndSettle();
      expect(find.text('Đang chặn số này (bấm để bỏ chặn)'), findsOneWidget);
      expect(find.byKey(const Key('call_detail_blocked_pill')), findsOneWidget);
      expect(gateway.setBlockedCalls, [('0947979716', true)]);

      gateway.failNextBlockUpdate = true;
      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      expect(
        find.text('Không thể bỏ chặn số này. Vui lòng thử lại.'),
        findsOneWidget,
      );
      expect(find.text('Đang chặn số này (bấm để bỏ chặn)'), findsOneWidget);
      expect(find.byKey(const Key('call_detail_blocked_pill')), findsOneWidget);

      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      expect(find.text('Chặn số này'), findsOneWidget);
      expect(find.byKey(const Key('call_detail_blocked_pill')), findsNothing);
      expect(gateway.setBlockedCalls, [
        ('0947979716', true),
        ('0947979716', false),
        ('0947979716', false),
      ]);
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

      await tester.tap(find.text('0947 979 716'));
      await tester.pumpAndSettle();
      expect(find.text('Chi tiết cuộc gọi'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Phân tích cuộc gọi lừa đảo'), findsOneWidget);

      final second = _sampleItem(
        id: 'c2',
        number: '0901222333',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
      );
      gateway.updateCalls([second, first]);
      await tester.pumpAndSettle();
      expect(find.text('0901 222 333'), findsOneWidget);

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
    'normalizeCanonicalCallNumber matches +84, VoLTE URIs, 0084, +840, and Unknown',
    () {
      expect(normalizeCanonicalCallNumber('+84 901 234 567'), '0901234567');
      expect(normalizeCanonicalCallNumber('84901234567'), '0901234567');
      expect(normalizeCanonicalCallNumber('0901-234-567'), '0901234567');
      expect(
        normalizeCanonicalCallNumber('tel:+84947979716;phone-context=+84'),
        '0947979716',
      );
      expect(
        normalizeCanonicalCallNumber('sip:+84947979716?cpc=ordinary'),
        '0947979716',
      );
      expect(normalizeCanonicalCallNumber('0084947979716'), '0947979716');
      expect(normalizeCanonicalCallNumber('00840947979716'), '0947979716');
      expect(normalizeCanonicalCallNumber('+840947979716'), '0947979716');
      expect(normalizeCanonicalCallNumber('Unknown'), '');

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
      expect(
        snapshot.isNumberBlacklisted('tel:+84901234567;phone-context=+84'),
        isTrue,
      );
      expect(snapshot.isNumberBlacklisted('0901234567'), isTrue);
      expect(snapshot.isNumberBlacklisted('0909999999'), isFalse);
      expect(snapshot.isNumberBlacklisted('Unknown'), isFalse);
    },
  );

  test('resolveCallBlockState covers all 6 domain states', () {
    expect(
      resolveCallBlockState(
        callNumber: 'Unknown',
        isBlacklisted: false,
        callScreeningRoleAvailable: true,
        callScreeningRoleHeld: true,
        callScreeningEnabled: true,
      ),
      CallBlockState.unavailableNumber,
    );
    expect(
      resolveCallBlockState(
        callNumber: '0901234567',
        isBlacklisted: false,
        callScreeningRoleAvailable: false,
        callScreeningRoleHeld: false,
        callScreeningEnabled: true,
      ),
      CallBlockState.unsupportedDevice,
    );
    expect(
      resolveCallBlockState(
        callNumber: '0901234567',
        isBlacklisted: true,
        callScreeningRoleAvailable: true,
        callScreeningRoleHeld: true,
        callScreeningEnabled: true,
      ),
      CallBlockState.blockedActive,
    );
    expect(
      resolveCallBlockState(
        callNumber: '0901234567',
        isBlacklisted: true,
        callScreeningRoleAvailable: true,
        callScreeningRoleHeld: false,
        callScreeningEnabled: true,
      ),
      CallBlockState.blockedPendingActivation,
    );
    expect(
      resolveCallBlockState(
        callNumber: '0901234567',
        isBlacklisted: true,
        callScreeningRoleAvailable: true,
        callScreeningRoleHeld: true,
        callScreeningEnabled: false,
      ),
      CallBlockState.blockedPendingActivation,
    );
    expect(
      resolveCallBlockState(
        callNumber: '0901234567',
        isBlacklisted: false,
        callScreeningRoleAvailable: true,
        callScreeningRoleHeld: true,
        callScreeningEnabled: true,
      ),
      CallBlockState.notBlockedReady,
    );
    expect(
      resolveCallBlockState(
        callNumber: '0901234567',
        isBlacklisted: false,
        callScreeningRoleAvailable: true,
        callScreeningRoleHeld: false,
        callScreeningEnabled: true,
      ),
      CallBlockState.notBlockedNeedsRole,
    );
  });

  testWidgets(
    'CallAnalysisDetailScreen checks ROLE_CALL_SCREENING and offers settings action when denied',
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

      expect(
        find.text('Chặn cuộc gọi chưa kích hoạt, chạm để cấp quyền và chặn'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 1);
      expect(gateway.setBlockedCalls, isEmpty);
      expect(find.text('Đang chặn số này (bấm để bỏ chặn)'), findsNothing);
      expect(find.text('Mở cài đặt'), findsOneWidget);

      await tester.tap(find.text('Mở cài đặt'));
      await tester.pumpAndSettle();
      expect(gateway.openSettingsCount, 1);

      gateway.grantScreeningRoleOnRequest = true;
      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 2);
      expect(gateway.setBlockedCalls, [('+84901234567', true)]);
      expect(find.text('Đang chặn số này (bấm để bỏ chặn)'), findsOneWidget);
      expect(find.byKey(const Key('call_detail_blocked_pill')), findsOneWidget);
    },
  );

  testWidgets(
    'CallAnalysisDetailScreen disables blocking for Unknown numbers without requesting role',
    (tester) async {
      final unknownCall = _sampleItem(
        id: 'unknown-1',
        number: 'Unknown',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.unknown,
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: [unknownCall],
        callScreeningRoleHeld: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisDetailScreen(
            initialRecord: unknownCall,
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
      await tester.pumpAndSettle();

      expect(find.text('Không thể chặn số này'), findsOneWidget);
      final tile = tester.widget<ListTile>(
        find.byKey(const Key('action_toggle_blacklist')),
      );
      expect(tile.onTap, isNull);
      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 0);
      expect(gateway.setBlockedCalls, isEmpty);
    },
  );

  testWidgets(
    'CallAnalysisDetailScreen lets pending blacklist be removed without requesting role or activated via tile tap',
    (tester) async {
      final pendingCall = _sampleItem(
        id: 'pending-remove-1',
        number: '0901234567',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: [pendingCall],
        blacklist: const ['0901234567'],
        callScreeningRoleHeld: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisDetailScreen(
            initialRecord: pendingCall,
            gateway: gateway,
            initialBlacklisted: true,
            initialCallScreeningRoleHeld: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('action_remove_pending_blacklist')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('call_detail_blocked_pill')), findsNothing);

      await tester.tap(
        find.byKey(const Key('action_remove_pending_blacklist')),
      );
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 0);
      expect(gateway.setBlockedCalls, [('0901234567', false)]);
      expect(find.text('Chặn số này'), findsOneWidget);

      final activateGateway = _FakeCallAnalysisGateway(
        initialCalls: [pendingCall],
        blacklist: const ['0901234567'],
        callScreeningRoleHeld: false,
        grantScreeningRoleOnRequest: true,
      );
      addTearDown(activateGateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisDetailScreen(
            key: const ValueKey('pending-activate'),
            initialRecord: pendingCall,
            gateway: activateGateway,
            initialBlacklisted: true,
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
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
      await tester.pumpAndSettle();
      expect(activateGateway.roleRequestCount, 1);
      expect(activateGateway.setBlockedCalls, [('0901234567', true)]);
      expect(find.text('Đang chặn số này (bấm để bỏ chặn)'), findsOneWidget);
      expect(find.byKey(const Key('call_detail_blocked_pill')), findsOneWidget);
    },
  );

  test(
    'AnalyzedCallItem.fromMap parses errorType/retryAttempt and sanitizes legacy raw errors while preserving clean Vietnamese messages',
    () {
      final retrying = AnalyzedCallItem.fromMap({
        'id': 'retry-map-1',
        'callNumber': '0947979716',
        'status': 'ANALYZING',
        'uploadProgress': 0.23,
        'retryAttempt': 1,
        'errorType': '',
      });
      expect(retrying.isRetrying, isTrue);
      expect(retrying.resolvedErrorType, CallAnalysisErrorType.none);
      expect(retrying.displayErrorMessage, isEmpty);

      final legacyNetwork = AnalyzedCallItem.fromMap({
        'id': 'legacy-net-1',
        'callNumber': '0947979716',
        'status': 'FAILED',
        'errorType': '',
        'errorMessage':
            'Unable to resolve host "scamshieldapp-production.up.railway.app": No address associated with hostname',
      });
      expect(legacyNetwork.resolvedErrorType, CallAnalysisErrorType.network);
      expect(legacyNetwork.displayErrorMessage, contains('Lỗi đường truyền'));
      expect(
        legacyNetwork.displayErrorMessage.toLowerCase(),
        isNot(contains('scamshieldapp')),
      );
      expect(
        legacyNetwork.displayErrorMessage.toLowerCase(),
        isNot(contains('railway')),
      );
      expect(
        legacyNetwork.displayErrorMessage.toLowerCase(),
        isNot(contains('hostname')),
      );

      final cleanAnalysis = AnalyzedCallItem.fromMap({
        'id': 'analysis-clean-1',
        'callNumber': '0947979716',
        'status': 'FAILED',
        'errorType': 'ANALYSIS',
        'errorMessage': 'Bản ghi âm không có lời thoại rõ ràng.',
      });
      expect(cleanAnalysis.resolvedErrorType, CallAnalysisErrorType.analysis);
      expect(
        cleanAnalysis.displayErrorMessage,
        'Bản ghi âm không có lời thoại rõ ràng.',
      );

      final rawServer = classifyCallAnalysisError(
        'HTTP 500 Internal Server Error at https://scamshieldapp-production.up.railway.app',
        declaredType: CallAnalysisErrorType.analysis,
      );
      expect(rawServer.type, CallAnalysisErrorType.analysis);
      expect(rawServer.message.toLowerCase(), isNot(contains('railway')));
      expect(rawServer.message.toLowerCase(), isNot(contains('http 500')));

      final bareHost = classifyCallAnalysisError(
        'scamshieldapp-production.up.railway.app',
      );
      expect(bareHost.type, CallAnalysisErrorType.network);
      expect(bareHost.message, contains('Lỗi đường truyền'));
      expect(bareHost.message.toLowerCase(), isNot(contains('scamshieldapp')));
      expect(bareHost.message.toLowerCase(), isNot(contains('railway')));

      expect(
        formatAnalysisStageMessage(23, isRetrying: true),
        'Kết nối bị gián đoạn, đang tự động thử lại...',
      );
      expect(
        formatAnalysisStageMessage(52, isRetrying: true),
        'Đang thử lại chuyển giọng nói thành lời thoại...',
      );
      expect(
        formatAnalysisStageMessage(87, isRetrying: true),
        'Đang thử lại phân tích dấu hiệu lừa đảo bằng AI...',
      );
    },
  );

  testWidgets(
    'CallAnalysisScreen and CallAnalysisDetailScreen show retrying state on automatic retry',
    (tester) async {
      final retrying = _sampleItem(
        id: 'retry-ui-1',
        number: '0947979716',
        status: CallAnalysisStatus.analyzing,
        verdict: CallVerdict.none,
        uploadProgress: 0.23,
        retryAttempt: 1,
      );
      final gateway = _FakeCallAnalysisGateway(initialCalls: [retrying]);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Đang thử lại 23%'), findsOneWidget);

      await tester.tap(find.text('0947 979 716'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Đang thử lại kết nối'), findsOneWidget);
      expect(
        find.text('Kết nối bị gián đoạn, đang tự động thử lại...'),
        findsOneWidget,
      );

      gateway.updateCalls([
        _sampleItem(
          id: 'retry-ui-1',
          number: '0947979716',
          status: CallAnalysisStatus.analyzing,
          verdict: CallVerdict.none,
          uploadProgress: 0.52,
          retryAttempt: 1,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.text('Đang thử lại chuyển giọng nói thành lời thoại...'),
        findsOneWidget,
      );

      gateway.updateCalls([
        _sampleItem(
          id: 'retry-ui-1',
          number: '0947979716',
          status: CallAnalysisStatus.analyzing,
          verdict: CallVerdict.none,
          uploadProgress: 0.87,
          retryAttempt: 1,
        ),
      ]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.text('Đang thử lại phân tích dấu hiệu lừa đảo bằng AI...'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'CallAnalysisScreen and detail distinguish network vs analysis failures and hide legacy raw hostnames',
    (tester) async {
      final networkFail = _sampleItem(
        id: 'fail-net',
        number: '0911000111',
        status: CallAnalysisStatus.failed,
        verdict: CallVerdict.none,
        errorType: CallAnalysisErrorType.network,
        errorMessage:
            'Lỗi đường truyền tới máy chủ phân tích sau khi đã tự động thử lại. Vui lòng kiểm tra kết nối mạng và thử lại.',
      );
      final analysisFail = _sampleItem(
        id: 'fail-ai',
        number: '0922000222',
        status: CallAnalysisStatus.failed,
        verdict: CallVerdict.none,
        errorType: CallAnalysisErrorType.analysis,
        errorMessage: 'Không thể trích xuất nội dung từ bản ghi âm này.',
      );
      final legacyFail = _sampleItem(
        id: 'fail-legacy',
        number: '0933000333',
        status: CallAnalysisStatus.failed,
        verdict: CallVerdict.none,
        errorType: CallAnalysisErrorType.none,
        errorMessage:
            'Unable to resolve host "scamshieldapp-production.up.railway.app": No address associated with hostname',
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: [networkFail, analysisFail, legacyFail],
        lastScanStatus:
            'Unable to resolve host "scamshieldapp-production.up.railway.app": No address associated with hostname',
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Lỗi đường truyền'), findsNWidgets(2));
      expect(find.text('Lỗi phân tích'), findsOneWidget);

      await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Trạng thái gần nhất'), findsNothing);
      expect(find.textContaining('scamshieldapp'), findsNothing);
      expect(find.textContaining('railway'), findsNothing);
      expect(find.textContaining('hostname'), findsNothing);
      Navigator.of(
        tester.element(find.text('Cài đặt phân tích cuộc gọi')),
      ).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('0911 000 111'));
      await tester.pumpAndSettle();
      expect(find.text('Lỗi đường truyền'), findsOneWidget);
      expect(find.text('Lỗi kết nối đường truyền'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('0922 000 222'));
      await tester.pumpAndSettle();
      expect(find.text('Lỗi phân tích'), findsOneWidget);
      expect(find.text('Không thể phân tích bản ghi âm này'), findsOneWidget);
      expect(
        find.text('Không thể trích xuất nội dung từ bản ghi âm này.'),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('0933 000 333'));
      await tester.pumpAndSettle();
      expect(find.text('Lỗi đường truyền'), findsOneWidget);
      expect(find.text('Lỗi kết nối đường truyền'), findsOneWidget);
      expect(find.textContaining('scamshieldapp'), findsNothing);
      expect(find.textContaining('railway'), findsNothing);
      expect(find.textContaining('hostname'), findsNothing);
    },
  );

  test(
    'resolveCallAccountKey and clampAnalyzedCallTtlDays enforce stable bounds',
    () {
      expect(
        resolveCallAccountKey(
          const AuthUser(id: 42, username: 'Alice', role: 'REGISTERED_USER'),
        ),
        'user:42',
      );
      expect(
        resolveCallAccountKey(
          const AuthUser(
            username: '  Bob@Example.com  ',
            role: 'REGISTERED_USER',
          ),
        ),
        'sub:bob@example.com',
      );
      expect(
        resolveCallAccountKey(
          const AuthUser(username: '   ', role: 'REGISTERED_USER'),
        ),
        isNull,
      );
      expect(resolveCallAccountKey(null), isNull);

      expect(clampAnalyzedCallTtlDays(-3), kMinAnalyzedCallTtlDays);
      expect(clampAnalyzedCallTtlDays(0), kMinAnalyzedCallTtlDays);
      expect(clampAnalyzedCallTtlDays(10), 10);
      expect(clampAnalyzedCallTtlDays(99), kMaxAnalyzedCallTtlDays);

      expect(
        CallAnalysisSnapshot.fromMap(const {}).historyTtlDays,
        kDefaultAnalyzedCallTtlDays,
      );
      expect(
        CallAnalysisSnapshot.fromMap(const {
          'historyTtlDays': 0,
        }).historyTtlDays,
        kMinAnalyzedCallTtlDays,
      );
      expect(
        CallAnalysisSnapshot.fromMap(const {
          'historyTtlDays': 99,
        }).historyTtlDays,
        kMaxAnalyzedCallTtlDays,
      );
      expect(
        CallAnalysisSnapshot.fromMap(const {
          'historyTtlDays': 14,
        }).historyTtlDays,
        14,
      );
    },
  );

  test(
    'computeIosWheelTransform computes symmetric cylindrical depth and clamps edges',
    () {
      final center = computeIosWheelTransform(
        delta: 0,
        visibleItems: 5,
        itemHeight: 36,
      );
      expect(center.opacity, closeTo(1.0, 1e-6));
      expect(center.scale, closeTo(1.0, 1e-6));
      expect(center.rotateX, closeTo(0.0, 1e-6));
      expect(center.zScale, closeTo(1.0, 1e-6));

      final pos1 = computeIosWheelTransform(
        delta: 1.0,
        visibleItems: 5,
        itemHeight: 36,
      );
      final neg1 = computeIosWheelTransform(
        delta: -1.0,
        visibleItems: 5,
        itemHeight: 36,
      );
      expect(pos1.opacity, closeTo(neg1.opacity, 1e-6));
      expect(pos1.scale, closeTo(neg1.scale, 1e-6));
      expect(pos1.zScale, closeTo(neg1.zScale, 1e-6));
      expect(pos1.rotateX, closeTo(-neg1.rotateX, 1e-6));
      expect(pos1.opacity, lessThan(center.opacity));
      expect(pos1.scale, lessThan(center.scale));
      expect(pos1.zScale, lessThan(center.zScale));

      final beyondEdge = computeIosWheelTransform(
        delta: 4.0,
        visibleItems: 5,
        itemHeight: 36,
      );
      expect(beyondEdge.opacity, closeTo(0.20, 1e-6));
      expect(beyondEdge.scale, closeTo(0.66, 1e-6));
      expect(beyondEdge.rotateX, closeTo(1.5707963267948966, 1e-6));
    },
  );

  testWidgets('Call settings leave shared history retention unchanged', (
    tester,
  ) async {
    final gateway = _FakeCallAnalysisGateway(
      initialCalls: const [],
      lastScanStatus: 'Quét gần nhất thành công',
    );
    addTearDown(gateway.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: CallAnalysisScreen(gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
    await tester.pumpAndSettle();

    expect(find.text('Cài đặt phân tích cuộc gọi'), findsOneWidget);
    expect(find.text('Tự động phân tích sau khi cúp máy'), findsOneWidget);
    expect(find.byType(CallHistoryTtlPicker), findsNothing);
    await tester.tap(find.text('Tự động phân tích sau khi cúp máy'));
    await tester.pumpAndSettle();
    expect(gateway.saveConfigCalls.single.historyTtlDays, isNull);
  });

  testWidgets(
    'CallHistoryTtlPicker supports centered tap commit, unchanged skip, hold-and-scrub clamping, and hold-without-drag staying open',
    (tester) async {
      var currentValue = 10;
      final committed = <int>[];
      final previews = <int>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  return CallHistoryTtlPicker(
                    value: currentValue,
                    minValue: kMinAnalyzedCallTtlDays,
                    maxValue: kMaxAnalyzedCallTtlDays,
                    onPreviewChanged: (days) {
                      previews.add(days);
                      setState(() => currentValue = days);
                    },
                    onChanged: (days) {
                      committed.add(days);
                      setState(() => currentValue = days);
                    },
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_history_ttl_picker_trigger')),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(committed, isEmpty);

      await tester.tap(
        find.byKey(const Key('call_history_ttl_picker_trigger')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('call_history_ttl_wheel')),
          matching: find.text('12'),
        ),
      );
      await tester.pumpAndSettle();
      expect(currentValue, 12);
      expect(previews, contains(12));
      expect(committed, isEmpty);
      expect(
        find.byKey(const Key('call_history_ttl_picker_popover')),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('call_history_ttl_wheel')),
          matching: find.text('12'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('call_history_ttl_picker_popover')),
        findsNothing,
      );
      expect(committed, [12]);

      final triggerCenter = tester.getCenter(
        find.byKey(const Key('call_history_ttl_picker_trigger')),
      );
      final holdUp = await tester.startGesture(triggerCenter);
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.byKey(const Key('call_history_ttl_picker_popover')),
        findsOneWidget,
      );
      await holdUp.moveBy(const Offset(0, -600));
      await tester.pump();
      expect(currentValue, kMaxAnalyzedCallTtlDays);
      await holdUp.up();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('call_history_ttl_picker_popover')),
        findsNothing,
      );
      expect(committed, [12, 30]);

      final holdDown = await tester.startGesture(triggerCenter);
      await tester.pump(const Duration(milliseconds: 600));
      await holdDown.moveBy(const Offset(0, 900));
      await tester.pump();
      expect(currentValue, kMinAnalyzedCallTtlDays);
      await holdDown.up();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('call_history_ttl_picker_popover')),
        findsNothing,
      );
      expect(committed, [12, 30, 1]);

      final holdOnly = await tester.startGesture(triggerCenter);
      await tester.pump(const Duration(milliseconds: 600));
      await holdOnly.up();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('call_history_ttl_picker_popover')),
        findsOneWidget,
      );
      expect(committed, [12, 30, 1]);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('call_history_ttl_picker_popover')),
        findsNothing,
      );
      expect(committed, [12, 30, 1]);
    },
  );

  testWidgets(
    'ScamShieldApp waits past AuthStatus.initial before syncing native active account and clears on logout',
    (tester) async {
      final restoreCompleter = Completer<AuthSession?>();
      final authRepo = _DelayedAuthRepository(restoreCompleter);
      final gateway = _FakeCallAnalysisGateway(initialCalls: const []);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          authRepository: authRepo,
          userQuotaRepository: _StubUserQuotaRepository(),
          restoreSessionOnStart: true,
          callAnalysisGateway: gateway,
        ),
      );
      await tester.pump();

      expect(gateway.setActiveAccountCalls, isEmpty);
      expect(gateway.lastAuthToken, isNull);

      restoreCompleter.complete(
        const AuthSession(
          accessToken: 'jwt-acc-7',
          refreshToken: 'refresh-acc-7',
          user: AuthUser(id: 7, username: 'alice', role: 'REGISTERED_USER'),
          rememberMe: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(gateway.setActiveAccountCalls, ['user:7']);
      expect(gateway.lastAuthToken, 'jwt-acc-7');

      final authState = Provider.of<AuthState>(
        tester.element(find.byType(Navigator).first),
        listen: false,
      );
      await authState.signOut();
      await tester.pumpAndSettle();

      expect(gateway.setActiveAccountCalls, ['user:7', null]);
      expect(gateway.lastAuthToken, isNull);
    },
  );

  testWidgets(
    'ScamShieldApp syncs null active account once restoreSession settles unauthenticated',
    (tester) async {
      final restoreCompleter = Completer<AuthSession?>();
      final authRepo = _DelayedAuthRepository(restoreCompleter);
      final gateway = _FakeCallAnalysisGateway(initialCalls: const []);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          authRepository: authRepo,
          userQuotaRepository: _StubUserQuotaRepository(),
          restoreSessionOnStart: true,
          callAnalysisGateway: gateway,
        ),
      );
      await tester.pump();

      expect(gateway.setActiveAccountCalls, isEmpty);

      restoreCompleter.complete(null);
      await tester.pumpAndSettle();

      expect(gateway.setActiveAccountCalls, [null]);
      expect(gateway.lastAuthToken, isNull);
    },
  );

  test(
    'groupBlockedCallLogs groups VN formats descending, keeps unblocked with logs, excludes 0-attempt blacklist, and formats timestamps',
    () {
      final now = DateTime(2026, 12, 12, 16, 30, 0);
      final t1 = DateTime(2026, 12, 12, 15, 10, 5).millisecondsSinceEpoch;
      final t2 = DateTime(2026, 12, 12, 16, 5, 30).millisecondsSinceEpoch;
      final t3 = DateTime(2026, 12, 11, 9, 4, 2).millisecondsSinceEpoch;
      final tOlder = DateTime(2026, 12, 8, 8, 15, 45).millisecondsSinceEpoch;

      final groups = groupBlockedCallLogs(
        [
          BlockedCallLogEntry(
            timestampMs: t1,
            rawNumber: '+84947979716',
            normalizedNumber: '+84 947 979 716',
            reason: 'blacklist',
          ),
          BlockedCallLogEntry(
            timestampMs: t2,
            rawNumber: '0084947979716',
            normalizedNumber: '',
            reason: 'blacklist',
          ),
          BlockedCallLogEntry(
            timestampMs: t3,
            rawNumber: '0947-979-716',
            normalizedNumber: '0947979716',
            reason: 'blacklist',
          ),
          BlockedCallLogEntry(
            timestampMs: tOlder,
            rawNumber: '0912345678',
            normalizedNumber: '0912345678',
            reason: 'blacklist',
          ),
          const BlockedCallLogEntry(
            timestampMs: 0,
            rawNumber: '0900000001',
            normalizedNumber: '0900000001',
          ),
          BlockedCallLogEntry(
            timestampMs: t2,
            rawNumber: 'Unknown',
            normalizedNumber: '',
          ),
        ],
        blacklistedNumbers: const ['+84947979716', '0999888777'],
      );

      expect(groups.length, 2);
      expect(groups[0].canonicalNumber, '0947979716');
      expect(groups[0].rawNumber, '0084947979716');
      expect(groups[0].formattedPhoneNumber, '0947 979 716');
      expect(groups[0].blockedCount, 3);
      expect(groups[0].timestampsMs, [t2, t1, t3]);
      expect(groups[0].isCurrentlyBlacklisted, isTrue);
      expect(groups[0].matchesSearch('0947 979'), isTrue);
      expect(groups[0].matchesSearch('+84947979716'), isTrue);
      expect(groups[0].matchesSearch('0912'), isFalse);

      expect(groups[1].canonicalNumber, '0912345678');
      expect(groups[1].blockedCount, 1);
      expect(groups[1].isCurrentlyBlacklisted, isFalse);

      expect(groups.any((g) => g.canonicalNumber == '0999888777'), isFalse);

      expect(
        formatBlockedAttemptTimestamp(
          DateTime.fromMillisecondsSinceEpoch(t2),
          now: now,
        ),
        'Hôm nay · 16:05:30',
      );
      expect(
        formatBlockedAttemptTimestamp(
          DateTime.fromMillisecondsSinceEpoch(t3),
          now: now,
        ),
        'Hôm qua · 09:04:02',
      );
      expect(
        formatBlockedAttemptTimestamp(
          DateTime.fromMillisecondsSinceEpoch(tOlder),
          now: now,
        ),
        '08/12/2026 · 08:15:45',
      );

      final parsed = CallAnalysisSnapshot.fromMap({
        'blacklistedNumbers': ['0947979716'],
        'blockedCallLogs': [
          {
            'timestampMs': t2,
            'rawNumber': '+84947979716',
            'normalizedNumber': '0947979716',
            'reason': 'blacklist',
          },
          {
            'timestampMs': t1,
            'rawNumber': '0947979716',
            'normalizedNumber': '0947979716',
            'reason': 'blacklist',
          },
        ],
      });
      expect(parsed.blockedCallGroups.length, 1);
      expect(parsed.totalBlockedCallsCount, 2);
    },
  );

  test(
    'MethodChannelCallAnalysisGateway handles blocked history wire contract and MissingPluginException',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const methodChannelName = 'scamshield/voip_shield';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Map<String, Object?>? pendingResponse = <String, Object?>{'number': null};
      String? lastDeletedNumber;
      var clearedCalled = false;

      messenger.setMockMethodCallHandler(
        const MethodChannel(methodChannelName),
        (call) async {
          switch (call.method) {
            case 'consumePendingOpenBlockedHistory':
              return pendingResponse;
            case 'deleteBlockedCallHistory':
              final args = call.arguments as Map<Object?, Object?>?;
              lastDeletedNumber = args?['number'] as String?;
              return true;
            case 'clearBlockedCallHistory':
              clearedCalled = true;
              return true;
            default:
              return null;
          }
        },
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel(methodChannelName),
          null,
        ),
      );

      const gateway = MethodChannelCallAnalysisGateway();
      final openWithoutNumber = await gateway
          .consumePendingOpenBlockedHistory();
      expect(openWithoutNumber, isNotNull);
      expect(openWithoutNumber!.expandedNumber, isNull);

      pendingResponse = <String, Object?>{'number': '0947979716'};
      final openWithNumber = await gateway.consumePendingOpenBlockedHistory();
      expect(openWithNumber, isNotNull);
      expect(openWithNumber!.expandedNumber, '0947979716');

      pendingResponse = null;
      expect(await gateway.consumePendingOpenBlockedHistory(), isNull);

      expect(await gateway.deleteBlockedCallHistory('0947979716'), isTrue);
      expect(lastDeletedNumber, '0947979716');
      expect(await gateway.clearBlockedCallHistory(), isTrue);
      expect(clearedCalled, isTrue);

      messenger.setMockMethodCallHandler(
        const MethodChannel(methodChannelName),
        null,
      );
      expect(await gateway.consumePendingOpenBlockedHistory(), isNull);
      expect(await gateway.deleteBlockedCallHistory('0947979716'), isFalse);
      expect(await gateway.clearBlockedCallHistory(), isFalse);
    },
  );

  testWidgets(
    'CallAnalysisScreen FAB collapses on scroll down and expands on scroll up',
    (tester) async {
      final calls = List<AnalyzedCallItem>.generate(
        18,
        (i) => _sampleItem(
          id: 'scroll-$i',
          number: '094797${(1000 + i).toString()}',
          status: CallAnalysisStatus.completed,
          verdict: i.isEven ? CallVerdict.scamRisk : CallVerdict.lowRisk,
        ),
      );
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: calls,
        blacklist: const ['0947979716'],
        blockedCallLogs: [
          BlockedCallLogEntry(
            timestampMs: nowMs - 1000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            timestampMs: nowMs - 2000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
        ],
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      final fabFinder = find.byKey(
        const Key('call_analysis_blocked_history_fab'),
      );
      expect(fabFinder, findsOneWidget);
      expect(find.text('Đã chặn (2)'), findsOneWidget);
      expect(tester.widget<CollapsibleScrollFab>(fabFinder).isExtended, isTrue);

      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
        isFalse,
      );

      await tester.drag(find.byType(ListView), const Offset(0, 260));
      await tester.pumpAndSettle();
      expect(tester.widget<CollapsibleScrollFab>(fabFinder).isExtended, isTrue);

      await tester.drag(find.byType(ListView), const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
        isFalse,
      );
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet opens collapsed at 0.58 without summary subtitle, expands to 0.90 to reveal search bar, and collapses back down',
    (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716', '0999888777'],
        blockedCallLogs: [
          BlockedCallLogEntry(
            timestampMs: nowMs - 1000,
            rawNumber: '+84947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            timestampMs: nowMs - 2000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            timestampMs: nowMs - 5000,
            rawNumber: '0912345678',
            normalizedNumber: '0912345678',
          ),
        ],
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_analysis_blocked_history_fab')),
      );
      await tester.pumpAndSettle();

      final viewportHeight = tester.getSize(find.byType(MaterialApp)).height;
      final sheetContainerFinder = find.byKey(
        const Key('blocked_history_sheet_container'),
      );
      final initialRatio =
          tester.getSize(sheetContainerFinder).height / viewportHeight;
      expect(initialRatio, closeTo(0.58, 0.05));

      expect(find.text('Lịch sử cuộc gọi đã chặn'), findsOneWidget);
      expect(find.text('2 số · 3 lần chặn'), findsNothing);
      expect(find.text('0947 979 716'), findsOneWidget);
      expect(find.text('0912 345 678'), findsOneWidget);
      expect(find.text('0999 888 777'), findsNothing);
      expect(find.text('Đang chặn'), findsOneWidget);
      expect(find.text('Đã bỏ chặn'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('blocked_history_count_0947979716')),
            )
            .data,
        '(2)',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('blocked_history_count_0912345678')),
            )
            .data,
        '(1)',
      );
      expect(
        find.byKey(const Key('blocked_history_delete_0947979716')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('blocked_history_search_field')),
        findsNothing,
      );

      await tester.drag(
        find.byKey(const Key('blocked_history_header')),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();

      final expandedRatio =
          tester.getSize(sheetContainerFinder).height / viewportHeight;
      expect(expandedRatio, closeTo(0.90, 0.05));
      final containerWidget = tester.widget<Container>(sheetContainerFinder);
      final decoration = containerWidget.decoration! as BoxDecoration;
      expect(
        decoration.borderRadius,
        const BorderRadius.vertical(top: Radius.circular(24)),
      );
      expect(
        find.byKey(const Key('blocked_history_search_field')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const Key('blocked_history_search_field')),
        '0912',
      );
      await tester.pumpAndSettle();
      expect(find.text('0912 345 678'), findsOneWidget);
      expect(find.text('0947 979 716'), findsNothing);

      await tester.drag(
        find.byKey(const Key('blocked_history_header')),
        const Offset(0, 260),
      );
      await tester.pumpAndSettle();

      final collapsedRatio =
          tester.getSize(sheetContainerFinder).height / viewportHeight;
      expect(collapsedRatio, closeTo(0.58, 0.05));
      expect(
        find.byKey(const Key('blocked_history_search_field')),
        findsNothing,
      );
      expect(find.text('0947 979 716'), findsOneWidget);
      expect(find.text('0912 345 678'), findsOneWidget);
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet switches between Lịch sử chặn and Danh sách chặn tabs with search and unblock confirmation',
    (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716', '0999888777'],
        blockedCallLogs: [
          BlockedCallLogEntry(
            timestampMs: nowMs - 1000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            timestampMs: nowMs - 2000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            timestampMs: nowMs - 5000,
            rawNumber: '0912345678',
            normalizedNumber: '0912345678',
          ),
        ],
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_analysis_blocked_history_fab')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('blocked_history_clear_all_button')),
        findsOneWidget,
      );
      expect(find.text('0999 888 777'), findsNothing);

      await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('blocked_history_clear_all_button')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('blocked_blacklist_row_0947979716')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('blocked_blacklist_row_0999888777')),
        findsOneWidget,
      );
      expect(find.text('Đã chặn 2 lần'), findsOneWidget);
      expect(find.text('Đang chặn tự động'), findsOneWidget);
      expect(find.text('0912 345 678'), findsNothing);

      await tester.drag(
        find.byKey(const Key('blocked_history_header')),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('blocked_history_search_field')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('blocked_history_search_field')),
        '0999',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('blocked_blacklist_row_0999888777')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('blocked_blacklist_row_0947979716')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const Key('blocked_blacklist_unblock_0999888777')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bỏ chặn số này?'), findsOneWidget);
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(gateway.setBlockedCalls, isEmpty);
      expect(
        find.byKey(const Key('blocked_blacklist_row_0999888777')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('blocked_blacklist_unblock_0999888777')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('blocked_history_confirm_unblock')),
      );
      await tester.pumpAndSettle();
      expect(gateway.setBlockedCalls, [('0999888777', false)]);
      expect(gateway.currentBlacklist, ['0947979716']);
      expect(
        find.byKey(const Key('blocked_blacklist_row_0999888777')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet uses single-open accordion with scrollable timestamp list, confirmed unblock/reblock, and clear-all',
    (tester) async {
      final base = DateTime(2026, 12, 10, 10, 0, 0);
      final logsA = List<BlockedCallLogEntry>.generate(
        7,
        (i) => BlockedCallLogEntry(
          timestampMs: base
              .add(Duration(minutes: i * 5))
              .millisecondsSinceEpoch,
          rawNumber: '0947979716',
          normalizedNumber: '0947979716',
        ),
      );
      final logsB = [
        BlockedCallLogEntry(
          timestampMs: base
              .subtract(const Duration(hours: 2))
              .millisecondsSinceEpoch,
          rawNumber: '0912345678',
          normalizedNumber: '0912345678',
        ),
      ];
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716'],
        blockedCallLogs: [...logsA, ...logsB],
        callScreeningRoleHeld: false,
        grantScreeningRoleOnRequest: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_analysis_blocked_history_fab')),
      );
      await tester.pumpAndSettle();

      await tester.drag(
        find.byKey(const Key('blocked_history_header')),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('blocked_history_row_0947979716')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('blocked_history_dropdown_0947979716')),
        findsOneWidget,
      );
      expect(find.text('Các lần gọi bị chặn (7)'), findsOneWidget);
      final timestampsList = find.byKey(
        const Key('blocked_history_timestamps_list_0947979716'),
      );
      expect(timestampsList, findsOneWidget);
      expect(find.text('10/12/2026 · 10:30:00'), findsOneWidget);

      await tester.drag(timestampsList, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(find.text('10/12/2026 · 10:00:00'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('blocked_history_row_0912345678')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('blocked_history_row_0912345678')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('blocked_history_dropdown_0947979716')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('blocked_history_dropdown_0912345678')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const Key('blocked_history_row_0947979716')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('blocked_history_row_0947979716')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('blocked_history_toggle_block_0947979716')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('blocked_history_toggle_block_0947979716')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bỏ chặn số này?'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('blocked_history_confirm_unblock')),
      );
      await tester.pumpAndSettle();
      expect(gateway.setBlockedCalls, [('0947979716', false)]);
      expect(gateway.currentBlacklist, isEmpty);
      expect(find.text('Chặn lại số này'), findsOneWidget);
      expect(find.text('Đã bỏ chặn'), findsNWidgets(2));

      await tester.tap(
        find.byKey(const Key('blocked_history_toggle_block_0947979716')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Chặn lại số này?'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('blocked_history_confirm_reblock')),
      );
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 1);
      expect(find.text('Mở cài đặt'), findsOneWidget);

      gateway.grantScreeningRoleOnRequest = true;
      await tester.tap(
        find.byKey(const Key('blocked_history_toggle_block_0947979716')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('blocked_history_confirm_reblock')),
      );
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 2);
      expect(gateway.currentBlacklist, ['0947979716']);
      expect(find.text('Bỏ chặn số này'), findsOneWidget);
      expect(find.text('Đang chặn'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('blocked_history_clear_all_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('blocked_history_clear_all_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Xóa lịch sử cuộc gọi đã chặn?'), findsOneWidget);
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(gateway.clearBlockedHistoryCount, 0);
      expect(find.text('0912 345 678'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('blocked_history_clear_all_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('blocked_history_clear_all_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('blocked_history_confirm_clear_all')),
      );
      await tester.pumpAndSettle();
      expect(gateway.clearBlockedHistoryCount, 1);
      expect(gateway.currentBlacklist, ['0947979716']);
      expect(find.text('Chưa có cuộc gọi nào bị chặn'), findsWidgets);
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet caps expanded swipe-delete background to top header bar, supports 10s undo, and flushes on sheet dismiss',
    (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716'],
        blockedCallLogs: [
          BlockedCallLogEntry(
            timestampMs: nowMs - 1000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            timestampMs: nowMs - 2000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            timestampMs: nowMs - 5000,
            rawNumber: '0912345678',
            normalizedNumber: '0912345678',
          ),
        ],
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_analysis_blocked_history_fab')),
      );
      await tester.pumpAndSettle();

      await tester.drag(
        find.byKey(const Key('blocked_history_header')),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();

      final rowFinder = find.byKey(const Key('blocked_history_row_0947979716'));
      final dismissibleFinder = find.byKey(
        const ValueKey('blocked_history_dismiss_0947979716'),
      );
      await tester.tap(rowFinder);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('blocked_history_dropdown_0947979716')),
        findsOneWidget,
      );

      final headerRect = tester.getRect(rowFinder);
      final dismissibleRect = tester.getRect(dismissibleFinder);
      expect(dismissibleRect.height, greaterThan(headerRect.height));

      final swipeGesture = await tester.startGesture(headerRect.center);
      await swipeGesture.moveBy(const Offset(-30, 0));
      await tester.pump();
      await swipeGesture.moveBy(const Offset(-90, 0));
      await tester.pump();

      final bgFinder = find.byKey(
        const Key('blocked_history_dismiss_bg_0947979716'),
      );
      expect(bgFinder, findsOneWidget);
      final bgRect = tester.getRect(bgFinder);
      expect(bgRect.top, closeTo(headerRect.top, 1.0));
      expect(bgRect.height, closeTo(headerRect.height, 1.0));
      expect(bgRect.height, lessThan(dismissibleRect.height));

      await swipeGesture.up();
      await tester.pumpAndSettle();

      await tester.drag(dismissibleFinder, const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('0947 979 716'), findsNothing);
      expect(find.text('Hoàn tác'), findsOneWidget);
      expect(gateway.deletedBlockedHistoryNumbers, isEmpty);

      await tester.tap(find.text('Hoàn tác'));
      await tester.pumpAndSettle();
      expect(find.text('0947 979 716'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(gateway.deletedBlockedHistoryNumbers, isEmpty);

      final secondDismissibleFinder = find.byKey(
        const ValueKey('blocked_history_dismiss_0912345678'),
      );
      await tester.drag(secondDismissibleFinder, const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('0912 345 678'), findsNothing);
      expect(gateway.deletedBlockedHistoryNumbers, isEmpty);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(gateway.deletedBlockedHistoryNumbers, ['0912345678']);

      await tester.drag(dismissibleFinder, const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('0947 979 716'), findsNothing);
      expect(gateway.deletedBlockedHistoryNumbers, ['0912345678']);

      Navigator.of(tester.element(find.text('Lịch sử cuộc gọi đã chặn'))).pop();
      await tester.pumpAndSettle();
      expect(gateway.deletedBlockedHistoryNumbers, [
        '0912345678',
        '0947979716',
      ]);
      expect(gateway.currentBlacklist, ['0947979716']);
    },
  );

  testWidgets(
    'ScamShieldApp deep-links open_blocked_history event and cold-start pending number with matching dropdown expanded',
    (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716'],
        blockedCallLogs: [
          BlockedCallLogEntry(
            timestampMs: nowMs - 1000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            timestampMs: nowMs - 5000,
            rawNumber: '0912345678',
            normalizedNumber: '0912345678',
          ),
        ],
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          restoreSessionOnStart: false,
          callAnalysisGateway: gateway,
        ),
      );
      await tester.pumpAndSettle();

      gateway.emitEvent('open_blocked_history:0947979716');
      await tester.pumpAndSettle();

      expect(find.text('Lịch sử cuộc gọi đã chặn'), findsOneWidget);
      expect(
        find.byKey(const Key('blocked_history_dropdown_0947979716')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('blocked_history_dropdown_0912345678')),
        findsNothing,
      );

      gateway.emitEvent('open_blocked_history:0947979716');
      await tester.pumpAndSettle();

      Navigator.of(tester.element(find.text('Lịch sử cuộc gọi đã chặn'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Phân tích cuộc gọi lừa đảo'), findsOneWidget);
      Navigator.of(
        tester.element(find.text('Phân tích cuộc gọi lừa đảo')),
      ).pop();
      await tester.pumpAndSettle();
      expect(find.text('Phân tích cuộc gọi lừa đảo'), findsNothing);

      final coldGateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716'],
        blockedCallLogs: [
          BlockedCallLogEntry(
            timestampMs: nowMs - 1000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
        ],
        pendingOpenBlockedHistory: const PendingBlockedHistoryRequest(
          expandedNumber: '+84947979716',
        ),
      );
      addTearDown(coldGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          key: const ValueKey('cold-start-blocked-history'),
          restoreSessionOnStart: false,
          callAnalysisGateway: coldGateway,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Lịch sử cuộc gọi đã chặn'), findsOneWidget);
      expect(
        find.byKey(const Key('blocked_history_dropdown_0947979716')),
        findsOneWidget,
      );

      final coldEmptyGateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716'],
        blockedCallLogs: [
          BlockedCallLogEntry(
            timestampMs: nowMs - 1000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
        ],
        pendingOpenBlockedHistory: const PendingBlockedHistoryRequest(),
      );
      addTearDown(coldEmptyGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          key: const ValueKey('cold-start-blocked-history-empty'),
          restoreSessionOnStart: false,
          callAnalysisGateway: coldEmptyGateway,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Lịch sử cuộc gọi đã chặn'), findsOneWidget);
      expect(find.text('0947 979 716'), findsOneWidget);
      expect(
        find.byKey(const Key('blocked_history_dropdown_0947979716')),
        findsNothing,
      );
    },
  );

  group('CallRecordingPickerSheet & manual recording picker', () {
    CallRecordingCandidate sampleCandidate({
      required String id,
      required String callNumber,
      String contactName = '',
      CallDirection direction = CallDirection.incoming,
      required int callTimestampMs,
      int durationSec = 42,
      RecordingAnalysisState analysisState = RecordingAnalysisState.unanalyzed,
      String existingRecordId = '',
      CallVerdict verdict = CallVerdict.none,
    }) {
      return CallRecordingCandidate(
        id: id,
        audioUri: 'content://media/external/audio/media/$id',
        displayName: 'Call_${callNumber}_$id.m4a',
        sizeBytes: 128000,
        lastModifiedMs: callTimestampMs + durationSec * 1000,
        relativePath: 'Recordings/Call/',
        sourceMode: 'MEDIA_STORE',
        callNumber: callNumber,
        contactName: contactName,
        direction: direction,
        callTimestampMs: callTimestampMs,
        endedAtMs: callTimestampMs + durationSec * 1000,
        durationSec: durationSec,
        analysisState: analysisState,
        existingRecordId: existingRecordId,
        verdict: verdict,
      );
    }

    test(
      'MethodChannelCallAnalysisGateway listCallRecordings and analyzeSelectedRecording match exact wire contract',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const methodChannelName = 'scamshield/voip_shield';
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        Map<Object?, Object?>? lastListArgs;
        Map<Object?, Object?>? lastAnalyzeArgs;

        messenger.setMockMethodCallHandler(
          const MethodChannel(methodChannelName),
          (call) async {
            if (call.method == 'listCallRecordings') {
              lastListArgs = call.arguments as Map<Object?, Object?>?;
              return <String, Object?>{
                'callLogPermissionGranted': false,
                'skippedWithoutPhoneCount': 3,
                'items': [
                  <String, Object?>{
                    'id': 'rec-cand-1',
                    'audioUri': 'content://media/external/audio/media/501',
                    'displayName': 'Call_0947979716.m4a',
                    'sizeBytes': 65432,
                    'lastModifiedMs': 1765500045000,
                    'relativePath': 'Recordings/Call/',
                    'sourceMode': 'SAF',
                    'callNumber': '0947979716',
                    'contactName': 'Anh Minh',
                    'direction': 'OUTGOING',
                    'callTimestampMs': 1765500000000,
                    'endedAtMs': 1765500045000,
                    'durationSec': 45,
                    'analysisState': 'UNANALYZED',
                    'existingRecordId': '',
                    'verdict': '',
                  },
                ],
              };
            }
            if (call.method == 'analyzeSelectedRecording') {
              lastAnalyzeArgs = call.arguments as Map<Object?, Object?>?;
              return <String, Object?>{
                'ok': true,
                'alreadyExists': false,
                'recordId': 'call-501',
                'code': '',
                'message': '',
                'record': <String, Object?>{
                  'id': 'call-501',
                  'callNumber': '0947979716',
                  'direction': 'OUTGOING',
                  'answeredAtMs': 1765500000000,
                  'endedAtMs': 1765500045000,
                  'durationSec': 45,
                  'filename': 'Call_0947979716.m4a',
                  'audioUri': 'content://media/external/audio/media/501',
                  'status': 'ANALYZING',
                  'analysisPhase': 'UPLOADING',
                  'uploadProgress': 0.12,
                  'verdict': '',
                  'updatedAtMs': 1765500045000,
                },
              };
            }
            return null;
          },
        );
        addTearDown(
          () => messenger.setMockMethodCallHandler(
            const MethodChannel(methodChannelName),
            null,
          ),
        );

        const gateway = MethodChannelCallAnalysisGateway();
        final listResult = await gateway.listCallRecordings();
        expect(lastListArgs, {'maxItems': 20, 'maxAgeDays': 30});
        expect(listResult.callLogPermissionGranted, isFalse);
        expect(listResult.skippedWithoutPhoneCount, 3);
        expect(listResult.items.length, 1);

        final candidate = listResult.items.first;
        expect(candidate.id, 'rec-cand-1');
        expect(candidate.displayTitle, 'Anh Minh');
        expect(candidate.formattedPhoneNumber, '0947 979 716');
        expect(candidate.direction, CallDirection.outgoing);
        expect(candidate.directionLabel, 'Cuộc gọi đi');
        expect(candidate.isUnanalyzed, isTrue);
        expect(candidate.isScamRisk, isFalse);

        final startResult = await gateway.analyzeSelectedRecording(candidate);
        expect(lastAnalyzeArgs, {
          'audioUri': 'content://media/external/audio/media/501',
          'displayName': 'Call_0947979716.m4a',
          'sizeBytes': 65432,
          'lastModifiedMs': 1765500045000,
          'relativePath': 'Recordings/Call/',
          'sourceMode': 'SAF',
          'callNumber': '0947979716',
          'direction': 'OUTGOING',
          'answeredAtMs': 1765500000000,
          'endedAtMs': 1765500045000,
          'durationSec': 45,
        });
        expect(startResult.ok, isTrue);
        expect(startResult.alreadyExists, isFalse);
        expect(startResult.recordId, 'call-501');
        expect(startResult.record, isNotNull);
        expect(startResult.record!.isAnalyzing, isTrue);

        const rawError = StartRecordingAnalysisResult(
          ok: false,
          code: 'store_evicted',
          message: 'SocketException: http://127.0.0.1:8080 failed',
        );
        expect(
          rawError.displayErrorMessage,
          isNot(contains('SocketException')),
        );
        expect(rawError.displayErrorMessage, isNot(contains('127.0.0.1')));

        messenger.setMockMethodCallHandler(
          const MethodChannel(methodChannelName),
          null,
        );
        final fallbackList = await gateway.listCallRecordings();
        expect(fallbackList.items, isEmpty);
        final fallbackStart = await gateway.analyzeSelectedRecording(candidate);
        expect(fallbackStart.ok, isFalse);
      },
    );

    testWidgets(
      'CallRecordingPickerSheet orders newest-first, filters All vs Unanalyzed, and renders cleanly on 320px dark & light screens',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 760));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final baseMs = DateTime(2026, 12, 12, 10, 0).millisecondsSinceEpoch;
        final olderUnanalyzed = sampleCandidate(
          id: 'cand-old',
          callNumber: '0911222333',
          callTimestampMs: baseMs - 3600 * 1000,
          analysisState: RecordingAnalysisState.unanalyzed,
        );
        final newestScam = sampleCandidate(
          id: 'cand-new',
          callNumber: '0947979716',
          contactName: 'Người gọi giả danh',
          callTimestampMs: baseMs,
          analysisState: RecordingAnalysisState.completed,
          existingRecordId: 'rec-scam-1',
          verdict: CallVerdict.scamRisk,
        );
        final middleSafe = sampleCandidate(
          id: 'cand-mid',
          callNumber: '0988777666',
          callTimestampMs: baseMs - 1800 * 1000,
          analysisState: RecordingAnalysisState.completed,
          existingRecordId: 'rec-safe-1',
          verdict: CallVerdict.lowRisk,
        );

        final gateway = _FakeCallAnalysisGateway(
          initialCalls: const [],
          recordingListResult: CallRecordingListResult(
            items: [olderUnanalyzed, newestScam, middleSafe],
          ),
        );
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: CallAnalysisScreen(gateway: gateway),
          ),
        );
        await tester.pumpAndSettle();

        final pickerBtn = find.byKey(const Key('call_analysis_refresh_button'));
        expect(
          find.descendant(
            of: pickerBtn,
            matching: find.byIcon(Icons.audio_file_rounded),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<IconButton>(pickerBtn).tooltip,
          'Chọn bản ghi âm để phân tích',
        );

        await tester.tap(pickerBtn);
        await tester.pumpAndSettle();

        expect(find.text('Chọn bản ghi âm để phân tích'), findsOneWidget);
        expect(gateway.listRecordingsCalls.single, (
          maxItems: 20,
          maxAgeDays: 30,
        ));

        final newestTop = tester
            .getTopLeft(find.byKey(const Key('picker_recording_row_cand-new')))
            .dy;
        final middleTop = tester
            .getTopLeft(find.byKey(const Key('picker_recording_row_cand-mid')))
            .dy;
        final oldestTop = tester
            .getTopLeft(find.byKey(const Key('picker_recording_row_cand-old')))
            .dy;
        expect(newestTop, lessThan(middleTop));
        expect(middleTop, lessThan(oldestTop));

        expect(find.text('Người gọi giả danh'), findsOneWidget);
        expect(find.text('Nguy cơ lừa đảo'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('call_recording_picker_sheet')),
            matching: find.text('An toàn'),
          ),
          findsOneWidget,
        );
        expect(find.text('Chưa phân tích'), findsWidgets);

        await tester.tap(find.byKey(const Key('picker_filter_unanalyzed')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('picker_recording_row_cand-old')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('picker_recording_row_cand-new')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('picker_recording_row_cand-mid')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('picker_filter_analyzed')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('picker_recording_row_cand-new')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('picker_recording_row_cand-mid')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('picker_recording_row_cand-old')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('picker_filter_all')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('picker_recording_row_cand-new')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CallRecordingPickerSheet previews audio inline with play/pause/live progress and stops audio on close',
      (tester) async {
        final baseMs = DateTime(2026, 12, 12, 11, 0).millisecondsSinceEpoch;
        final cand = sampleCandidate(
          id: 'prev-1',
          callNumber: '0947979716',
          callTimestampMs: baseMs,
          durationSec: 18,
        );
        final gateway = _FakeCallAnalysisGateway(
          initialCalls: const [],
          recordingListResult: CallRecordingListResult(items: [cand]),
        );
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: CallAnalysisScreen(gateway: gateway),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('call_analysis_refresh_button')));
        await tester.pumpAndSettle();

        final previewBtn = find.byKey(const Key('picker_preview_prev-1'));
        expect(previewBtn, findsOneWidget);

        await tester.tap(previewBtn);
        await tester.pump();
        expect(gateway.playAudioRecordIds, ['prev-1']);
        expect(
          find.descendant(
            of: previewBtn,
            matching: find.byIcon(Icons.pause_rounded),
          ),
          findsOneWidget,
        );
        expect(find.text('00:02 / 00:18'), findsOneWidget);

        gateway.setPlaybackState(
          const AudioPlaybackState(
            recordId: 'prev-1',
            audioUri: 'content://media/external/audio/media/prev-1',
            isPlaying: true,
            isPaused: false,
            positionMs: 7000,
            durationMs: 18000,
          ),
        );
        await tester.pump();
        expect(find.text('00:07 / 00:18'), findsOneWidget);

        await tester.tap(previewBtn);
        await tester.pump();
        expect(gateway.pauseAudioCount, 1);
        expect(
          find.descendant(
            of: previewBtn,
            matching: find.byIcon(Icons.play_arrow_rounded),
          ),
          findsOneWidget,
        );

        await tester.tap(previewBtn);
        await tester.pump();
        expect(gateway.resumeAudioCount, 1);

        await tester.tap(find.byKey(const Key('picker_close_button')));
        await tester.pumpAndSettle();
        expect(gateway.stopAudioCount, 1);
        expect(find.text('Chọn bản ghi âm để phân tích'), findsNothing);
      },
    );

    testWidgets(
      'Tapping an unanalyzed recording stops preview, calls analyzeSelectedRecording, refreshes list, and opens CallAnalysisDetailScreen',
      (tester) async {
        final baseMs = DateTime(2026, 12, 12, 12, 0).millisecondsSinceEpoch;
        final unanalyzed = sampleCandidate(
          id: 'u-100',
          callNumber: '0933444555',
          callTimestampMs: baseMs,
          durationSec: 25,
          analysisState: RecordingAnalysisState.unanalyzed,
        );
        final gateway = _FakeCallAnalysisGateway(
          initialCalls: const [],
          recordingListResult: CallRecordingListResult(items: [unanalyzed]),
        );
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: CallAnalysisScreen(gateway: gateway),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('call_analysis_refresh_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('picker_preview_u-100')));
        await tester.pump();
        expect(gateway.playAudioRecordIds, ['u-100']);

        await tester.tap(find.byKey(const Key('picker_recording_row_u-100')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(gateway.stopAudioCount, 1);
        expect(gateway.analyzedCandidates.length, 1);
        expect(gateway.analyzedCandidates.single.id, 'u-100');
        expect(find.text('Chọn bản ghi âm để phân tích'), findsNothing);
        expect(find.byType(CallAnalysisDetailScreen), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(CallAnalysisDetailScreen),
            matching: find.text('0933 444 555'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Tapping an already-analyzed recording stops preview and opens CallAnalysisDetailScreen without duplicate analyze call',
      (tester) async {
        final existing = _sampleItem(
          id: 'existing-77',
          number: '0947979716',
          status: CallAnalysisStatus.completed,
          verdict: CallVerdict.scamRisk,
          transcript: 'A: Chuyển tiền ngay.',
        );
        final completedCandidate = sampleCandidate(
          id: 'c-77',
          callNumber: '0947979716',
          callTimestampMs: existing.answeredAtMs,
          durationSec: existing.durationSec,
          analysisState: RecordingAnalysisState.completed,
          existingRecordId: 'existing-77',
          verdict: CallVerdict.scamRisk,
        );
        final gateway = _FakeCallAnalysisGateway(
          initialCalls: [existing],
          recordingListResult: CallRecordingListResult(
            items: [completedCandidate],
          ),
        );
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: CallAnalysisScreen(gateway: gateway),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('call_analysis_refresh_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('picker_preview_c-77')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('picker_recording_row_c-77')));
        await tester.pumpAndSettle();

        expect(gateway.stopAudioCount, 1);
        expect(gateway.analyzedCandidates, isEmpty);
        expect(find.byType(CallAnalysisDetailScreen), findsOneWidget);
        expect(find.text('0947 979 716'), findsOneWidget);
      },
    );

    testWidgets(
      'CallRecordingPickerSheet shows CallLog permission CTA when skipped files exist without CallLog permission and reloads on grant',
      (tester) async {
        final baseMs = DateTime(2026, 12, 12, 13, 0).millisecondsSinceEpoch;
        final permGateway = _PickerFakePermissionGateway(
          const AndroidPermissionSnapshot(
            supported: true,
            termsAccepted: true,
            notifications: AndroidPermissionState.granted,
            sms: AndroidPermissionState.granted,
            notificationListener: AndroidPermissionState.granted,
            phoneState: AndroidPermissionState.granted,
            callLog: AndroidPermissionState.denied,
            audio: AndroidPermissionState.granted,
            callScreeningRole: AndroidPermissionState.granted,
          ),
        );
        var listCallCount = 0;
        final gateway = _FakeCallAnalysisGateway(initialCalls: const [])
          ..onListCallRecordings = (maxItems, maxAgeDays) async {
            listCallCount += 1;
            if (listCallCount == 1) {
              return CallRecordingListResult(
                items: const [],
                skippedWithoutPhoneCount: 4,
                callLogPermissionGranted: false,
              );
            }
            return CallRecordingListResult(
              items: [
                sampleCandidate(
                  id: 'after-grant-1',
                  callNumber: '0909888777',
                  callTimestampMs: baseMs,
                ),
              ],
              skippedWithoutPhoneCount: 0,
              callLogPermissionGranted: true,
            );
          };
        addTearDown(gateway.dispose);

        final permissionController = AndroidPermissionController(
          gateway: permGateway,
        );
        addTearDown(permissionController.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: CallRecordingPickerSheet(
                gateway: gateway,
                permissionController: permissionController,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('picker_skipped_without_phone_notice')),
          findsOneWidget,
        );
        expect(
          find.textContaining('4 bản ghi âm chưa rõ số điện thoại'),
          findsOneWidget,
        );
        final grantButton = find.byKey(
          const Key('picker_grant_call_log_button'),
        );
        expect(grantButton, findsOneWidget);

        await tester.tap(grantButton);
        await tester.pumpAndSettle();

        expect(permGateway.requestedScopes, [
          AndroidPermissionScope.callRuntime,
        ]);
        expect(listCallCount, 2);
        expect(
          find.byKey(const Key('picker_skipped_without_phone_notice')),
          findsNothing,
        );
        expect(find.text('0909 888 777'), findsOneWidget);
      },
    );

    testWidgets(
      'CallRecordingPickerSheet shows Vietnamese SnackBar and stays open when analyzeSelectedRecording returns store_evicted',
      (tester) async {
        final baseMs = DateTime(2026, 12, 12, 14, 0).millisecondsSinceEpoch;
        final candidate = sampleCandidate(
          id: 'evict-1',
          callNumber: '0977111222',
          callTimestampMs: baseMs,
          analysisState: RecordingAnalysisState.unanalyzed,
        );
        final gateway =
            _FakeCallAnalysisGateway(
                initialCalls: const [],
                recordingListResult: CallRecordingListResult(
                  items: [candidate],
                ),
              )
              ..onAnalyzeSelectedRecording = (_) async =>
                  const StartRecordingAnalysisResult(
                    ok: false,
                    code: 'store_evicted',
                    message:
                        'Bản ghi này quá cũ so với thời gian lưu lịch sử hiện tại.',
                  );
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: CallAnalysisScreen(gateway: gateway),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('call_analysis_refresh_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('picker_recording_row_evict-1')));
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Bản ghi này quá cũ so với thời gian lưu lịch sử hiện tại.',
          ),
          findsOneWidget,
        );
        expect(find.text('Chọn bản ghi âm để phân tích'), findsOneWidget);
        expect(find.byType(CallAnalysisDetailScreen), findsNothing);
      },
    );
  });

  testWidgets(
    'CallAnalysisDetailScreen shows bidirectional block modal and requests redirection role immediately after screening role',
    (tester) async {
      final scam = _sampleItem(
        id: 'bidir-block-1',
        number: '0901234567',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: [scam],
        callScreeningRoleHeld: false,
        grantScreeningRoleOnRequest: true,
        callRedirectionRoleHeld: false,
        grantRedirectionRoleOnRequest: true,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisDetailScreen(
            initialRecord: scam,
            gateway: gateway,
            initialCallScreeningRoleHeld: false,
            initialCallRedirectionRoleHeld: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('action_toggle_blacklist')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      expect(find.text('Chặn số này?'), findsOneWidget);
      expect(
        find.text(
          'Cuộc gọi đến từ 0901 234 567 sẽ bị tự động chặn. Chặn cuộc gọi đi cần quyền chuyển hướng cuộc gọi (Call Redirection); nếu từ chối quyền này, hệ thống vẫn chặn cuộc gọi đến.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(gateway.roleRequestOrder, isEmpty);
      expect(gateway.setBlockedCalls, isEmpty);

      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
      await tester.pumpAndSettle();

      expect(gateway.roleRequestOrder, ['screening', 'redirection']);
      expect(gateway.setBlockedCalls, [('0901234567', true)]);
      expect(
        find.text('Đã bật chặn cuộc gọi đến và đi cho 0901 234 567.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'CallAnalysisDetailScreen still blocks incoming calls when redirection role is denied',
    (tester) async {
      final scam = _sampleItem(
        id: 'bidir-block-partial-1',
        number: '0901234567',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.scamRisk,
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: [scam],
        callScreeningRoleHeld: false,
        grantScreeningRoleOnRequest: true,
        callRedirectionRoleHeld: false,
        grantRedirectionRoleOnRequest: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisDetailScreen(
            initialRecord: scam,
            gateway: gateway,
            initialCallScreeningRoleHeld: false,
            initialCallRedirectionRoleHeld: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('action_toggle_blacklist')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('action_toggle_blacklist')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
      await tester.pumpAndSettle();

      expect(gateway.roleRequestOrder, ['screening', 'redirection']);
      expect(gateway.setBlockedCalls, [('0901234567', true)]);
      expect(
        find.text(
          'Đã chặn cuộc gọi đến cho 0901 234 567. Cấp quyền chuyển hướng cuộc gọi để chặn cả chiều đi.',
        ),
        findsOneWidget,
      );
      expect(find.text('Mở cài đặt'), findsOneWidget);
    },
  );

  testWidgets(
    'CallAnalysisDetailScreen displays An toàn pill for safe verdict instead of Đã phân tích · An toàn',
    (tester) async {
      final safe = _sampleItem(
        id: 'safe-detail-1',
        number: '0912345678',
        status: CallAnalysisStatus.completed,
        verdict: CallVerdict.lowRisk,
      );
      final gateway = _FakeCallAnalysisGateway(initialCalls: [safe]);
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisDetailScreen(initialRecord: safe, gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('An toàn'), findsOneWidget);
      expect(find.text('Đã phân tích · An toàn'), findsNothing);
    },
  );

  testWidgets(
    'Danh sách chặn displays contact names above formatted phone numbers and supports searching by contact name',
    (tester) async {
      final parsedSnapshot = CallAnalysisSnapshot.fromMap({
        'blacklistedNumbers': ['0947979716', '0999888777'],
        'contactNamesByCanonical': {
          '+84 947 979 716': 'Anh Nam',
          'invalid': 'Ignored',
          '0999888777': '   ',
        },
      });
      expect(parsedSnapshot.contactNameFor('0947979716'), 'Anh Nam');
      expect(parsedSnapshot.contactNameFor('+84 947 979 716'), 'Anh Nam');
      expect(parsedSnapshot.contactNameFor('0999888777'), '');

      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716', '0999888777'],
        contactNamesByCanonical: const {'0947979716': 'Anh Nam'},
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_analysis_blocked_history_fab')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
      await tester.pumpAndSettle();

      final contactRow = find.byKey(
        const Key('blocked_blacklist_row_0947979716'),
      );
      final plainRow = find.byKey(
        const Key('blocked_blacklist_row_0999888777'),
      );
      expect(contactRow, findsOneWidget);
      expect(plainRow, findsOneWidget);

      final contactNameFinder = find.descendant(
        of: contactRow,
        matching: find.text('Anh Nam'),
      );
      final contactPhoneFinder = find.descendant(
        of: contactRow,
        matching: find.text('0947 979 716'),
      );
      expect(contactNameFinder, findsOneWidget);
      expect(contactPhoneFinder, findsOneWidget);
      expect(
        tester.getTopLeft(contactNameFinder).dy,
        lessThan(tester.getTopLeft(contactPhoneFinder).dy),
      );

      await tester.drag(
        find.byKey(const Key('blocked_history_header')),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('blocked_history_search_field')),
        'anh nam',
      );
      await tester.pumpAndSettle();

      expect(contactRow, findsOneWidget);
      expect(plainRow, findsNothing);
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet focusable delete button uses deferred delete, preserves newer logs, and queues unrelated snackbars',
    (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716', '0911222333'],
        blockedCallLogs: [
          BlockedCallLogEntry(
            id: 101,
            timestampMs: nowMs - 60000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            id: 102,
            timestampMs: nowMs - 30000,
            rawNumber: '0911222333',
            normalizedNumber: '0911222333',
          ),
        ],
      );
      final initialSnapshot = await gateway.getStatus();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlockedCallsHistorySheet(
              initialSnapshot: initialSnapshot,
              gateway: gateway,
              onChanged: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Trigger deferred delete via swipe.
      await tester.drag(
        find.byKey(const Key('blocked_history_row_0947979716')),
        const Offset(-500, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hoàn tác'), findsOneWidget);
      expect(
        find.byKey(const Key('blocked_history_row_0947979716')),
        findsNothing,
      );
      expect(gateway.deletedBlockedHistoryNumbers, isEmpty);

      // A newer blocked call for the same number arrives during the undo window.
      gateway.addBlockedCallLog(
        BlockedCallLogEntry(
          id: 103,
          timestampMs: nowMs,
          rawNumber: '0947979716',
          normalizedNumber: '0947979716',
        ),
      );
      gateway.emitEvent('records_changed');
      await tester.pumpAndSettle();

      // The newer record stays visible immediately while id=101 is still pending delete.
      expect(
        find.byKey(const Key('blocked_history_row_0947979716')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('blocked_history_count_0947979716')),
        findsOneWidget,
      );

      // Unrelated snackbar (unblocking another number) must NOT commit the pending delete.
      await tester.tap(find.byKey(const Key('blocked_history_row_0911222333')));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const Key('blocked_history_header')),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('blocked_history_toggle_block_0911222333')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kConfirmUnblockNumberDialogKey));
      await tester.pumpAndSettle();

      expect(gateway.deletedBlockedHistoryNumbers, isEmpty);
      expect(find.text('Hoàn tác'), findsOneWidget);

      // After the 10s undo deadline, only the captured record id=101 is deleted; id=103 remains.
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(gateway.deletedBlockedHistoryNumbers, ['0947979716']);
      final remaining = (await gateway.getStatus()).blockedCallLogs
          .where((e) => e.normalizedNumber == '0947979716')
          .toList();
      expect(remaining.length, 1);
      expect(remaining.single.id, 103);
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet suspends pending swipe during clear-all and restores undo on failure',
    (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716', '0911222333'],
        blockedCallLogs: [
          BlockedCallLogEntry(
            id: 201,
            timestampMs: nowMs - 60000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
          BlockedCallLogEntry(
            id: 202,
            timestampMs: nowMs - 30000,
            rawNumber: '0911222333',
            normalizedNumber: '0911222333',
          ),
        ],
        clearBlockedHistoryResult: false,
      );
      final initialSnapshot = await gateway.getStatus();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlockedCallsHistorySheet(
              initialSnapshot: initialSnapshot,
              gateway: gateway,
              onChanged: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(
        find.byKey(const Key('blocked_history_row_0947979716')),
        const Offset(-500, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('Hoàn tác'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('blocked_history_clear_all_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('blocked_history_confirm_clear_all')),
      );
      await tester.pumpAndSettle();

      // Clear-all failed: pending swipe remains hidden and Undo is restored.
      expect(
        find.byKey(const Key('blocked_history_row_0947979716')),
        findsNothing,
      );
      expect(find.text('Hoàn tác'), findsOneWidget);

      // Tapping Undo brings the row back without committing native delete.
      await tester.tap(find.text('Hoàn tác'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('blocked_history_row_0947979716')),
        findsOneWidget,
      );
      expect(gateway.deletedBlockedHistoryNumbers, isEmpty);
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet reblock dialog adapts to redirection availability and handles refresh failure without outgoing claim',
    (tester) async {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const [],
        callScreeningRoleAvailable: true,
        callScreeningRoleHeld: true,
        callRedirectionRoleAvailable: false,
        callRedirectionRoleHeld: false,
        blockedCallLogs: [
          BlockedCallLogEntry(
            id: 301,
            timestampMs: nowMs - 10000,
            rawNumber: '0947979716',
            normalizedNumber: '0947979716',
          ),
        ],
      );
      final initialSnapshot = await gateway.getStatus();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BlockedCallsHistorySheet(
              initialSnapshot: initialSnapshot,
              gateway: gateway,
              onChanged: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('blocked_history_row_0947979716')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('blocked_history_toggle_block_0947979716')),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Cuộc gọi đến từ 0947 979 716 sẽ bị tự động chặn.'),
        findsOneWidget,
      );
      expect(find.textContaining('Call Redirection'), findsNothing);

      // Simulate getStatus() failing during reblock refresh.
      gateway.failNextGetStatus = true;
      await tester.tap(
        find.byKey(const Key('blocked_history_confirm_reblock')),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Đã thêm 0947 979 716 vào danh sách chặn.'),
        findsOneWidget,
      );
      expect(find.textContaining('đến và đi'), findsNothing);
    },
  );

  testWidgets(
    'CallHistoryTtlPicker supports keyboard focus, arrow selection, Enter commit, and Escape cancel',
    (tester) async {
      int committedValue = 10;
      int previewValue = 10;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) => CallHistoryTtlPicker(
                  value: previewValue,
                  minValue: 1,
                  maxValue: 30,
                  onPreviewChanged: (v) => setState(() => previewValue = v),
                  onChanged: (v) => setState(() {
                    committedValue = v;
                    previewValue = v;
                  }),
                ),
              ),
            ),
          ),
        ),
      );

      final triggerFinder = find.byKey(
        const Key('call_history_ttl_picker_trigger'),
      );
      final focusNode = Focus.of(tester.element(triggerFinder));
      focusNode.requestFocus();
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('call_history_ttl_picker_popover')),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(previewValue, 12);
      expect(committedValue, 10);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(committedValue, 12);
      expect(
        find.byKey(const Key('call_history_ttl_picker_popover')),
        findsNothing,
      );

      // Open again, move down, then cancel with Escape.
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(previewValue, 13);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(committedValue, 12);
      expect(previewValue, 12);
    },
  );

  test(
    'CallAnalysisSnapshot parses autoBlockOnScam and MethodChannelCallAnalysisGateway forwards it',
    () async {
      expect(CallAnalysisSnapshot.fromMap(const {}).autoBlockOnScam, isFalse);
      expect(
        CallAnalysisSnapshot.fromMap(const {
          'autoBlockOnScam': true,
        }).autoBlockOnScam,
        isTrue,
      );

      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('scamshield/voip_shield');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final recordedCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const gateway = MethodChannelCallAnalysisGateway();
      await gateway.saveConfig(
        autoSyncEnabled: true,
        apiBaseUrl: 'http://127.0.0.1:8090',
        autoBlockOnScam: true,
      );
      await gateway.saveConfig(
        autoSyncEnabled: true,
        apiBaseUrl: 'http://127.0.0.1:8090',
      );

      expect(recordedCalls, hasLength(2));
      expect(recordedCalls[0].method, 'saveConfig');
      expect(recordedCalls[0].arguments, {
        'autoSyncEnabled': true,
        'apiBaseUrl': 'http://127.0.0.1:8090',
        'autoBlockOnScam': true,
      });
      expect(recordedCalls[1].arguments, {
        'autoSyncEnabled': true,
        'apiBaseUrl': 'http://127.0.0.1:8090',
      });
    },
  );

  testWidgets(
    'Call settings sheet renders auto-block switch without notification interval picker and persists toggles',
    (tester) async {
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        autoBlockOnScam: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
      await tester.pumpAndSettle();

      final autoBlockSwitchFinder = find.byKey(
        const Key('call_settings_auto_block_switch'),
      );
      expect(autoBlockSwitchFinder, findsOneWidget);
      expect(
        find.text('Tự động chặn số khi phát hiện lừa đảo'),
        findsOneWidget,
      );
      expect(find.text('Tần suất thông báo'), findsNothing);
      expect(
        tester.widget<SwitchListTile>(autoBlockSwitchFinder).value,
        isFalse,
      );

      await tester.tap(autoBlockSwitchFinder);
      await tester.pumpAndSettle();

      expect(gateway.saveConfigCalls, hasLength(1));
      expect(gateway.saveConfigCalls.single.autoBlockOnScam, isTrue);
      expect(gateway.saveConfigCalls.single.historyTtlDays, isNull);
      expect(
        tester.widget<SwitchListTile>(autoBlockSwitchFinder).value,
        isTrue,
      );

      await tester.tap(autoBlockSwitchFinder);
      await tester.pumpAndSettle();
      expect(gateway.saveConfigCalls, hasLength(2));
      expect(gateway.saveConfigCalls.last.autoBlockOnScam, isFalse);
      expect(
        tester.widget<SwitchListTile>(autoBlockSwitchFinder).value,
        isFalse,
      );
    },
  );

  test(
    'MethodChannelCallAnalysisGateway.requestContactsPermissionIfNeeded omits args by default and sends force flag when requested',
    () async {
      const channel = MethodChannel('scamshield/voip_shield');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final recordedCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const gateway = MethodChannelCallAnalysisGateway();
      final defaultGranted = await gateway.requestContactsPermissionIfNeeded();
      final forcedGranted = await gateway.requestContactsPermissionIfNeeded(
        force: true,
      );

      expect(defaultGranted, isTrue);
      expect(forcedGranted, isTrue);
      expect(recordedCalls, hasLength(2));
      expect(recordedCalls[0].method, 'requestContactsPermissionIfNeeded');
      expect(recordedCalls[0].arguments, isNull);
      expect(recordedCalls[1].method, 'requestContactsPermissionIfNeeded');
      expect(recordedCalls[1].arguments, {'force': true});
    },
  );

  testWidgets(
    'Enabling call_settings_auto_block_switch requests screening, redirection, and forced contacts permissions before saving',
    (tester) async {
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        autoBlockOnScam: false,
        callScreeningRoleHeld: false,
        grantScreeningRoleOnRequest: true,
        callRedirectionRoleHeld: false,
        grantRedirectionRoleOnRequest: true,
        contactsPermissionGranted: false,
        grantContactsOnRequest: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
      await tester.pumpAndSettle();

      expect(find.text('Danh bạ: Thiếu'), findsOneWidget);

      final autoBlockSwitchFinder = find.byKey(
        const Key('call_settings_auto_block_switch'),
      );
      await tester.tap(autoBlockSwitchFinder);
      await tester.pumpAndSettle();

      expect(gateway.roleRequestCount, 1);
      expect(gateway.redirectionRoleRequestCount, 1);
      expect(gateway.roleRequestOrder, ['screening', 'redirection']);
      expect(gateway.contactsRequestCount, 1);
      expect(gateway.contactsRequestForceArgs, [true]);
      expect(gateway.saveConfigCalls, hasLength(1));
      expect(gateway.saveConfigCalls.single.autoBlockOnScam, isTrue);
      expect(
        tester.widget<SwitchListTile>(autoBlockSwitchFinder).value,
        isTrue,
      );
      expect(
        find.text(
          'Đã bật tự động chặn. Hãy cấp thêm quyền Danh bạ để chặn cả số đã lưu.',
        ),
        findsOneWidget,
      );

      final grantContactsButton = find.byKey(
        const Key('call_settings_grant_contacts_button'),
      );
      expect(grantContactsButton, findsOneWidget);
      gateway.grantContactsOnRequest = true;
      await tester.ensureVisible(grantContactsButton);
      await tester.pumpAndSettle();
      await tester.tap(grantContactsButton);
      await tester.pumpAndSettle();

      expect(gateway.contactsRequestCount, 2);
      expect(gateway.contactsRequestForceArgs, [true, true]);
      expect(find.text('Danh bạ: OK'), findsOneWidget);
      expect(grantContactsButton, findsNothing);
    },
  );

  testWidgets(
    'Enabling call_settings_auto_block_switch stays false and does not save when call screening role is denied',
    (tester) async {
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        autoBlockOnScam: false,
        callScreeningRoleHeld: false,
        grantScreeningRoleOnRequest: false,
        callRedirectionRoleHeld: false,
        contactsPermissionGranted: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
      await tester.pumpAndSettle();

      final autoBlockSwitchFinder = find.byKey(
        const Key('call_settings_auto_block_switch'),
      );
      await tester.tap(autoBlockSwitchFinder);
      await tester.pumpAndSettle();

      expect(gateway.roleRequestCount, 1);
      expect(gateway.redirectionRoleRequestCount, 0);
      expect(gateway.contactsRequestCount, 0);
      expect(gateway.saveConfigCalls, isEmpty);
      expect(
        tester.widget<SwitchListTile>(autoBlockSwitchFinder).value,
        isFalse,
      );
      expect(
        find.text('Cần cấp quyền Chặn cuộc gọi để bật tự động chặn.'),
        findsOneWidget,
      );
      expect(find.text('Mở cài đặt'), findsOneWidget);

      await tester.tap(find.text('Mở cài đặt'));
      await tester.pumpAndSettle();
      expect(gateway.openSettingsCount, 1);
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet Danh sách chặn surfaces missing contacts permission for saved contacts and transitions to active once granted',
    (tester) async {
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0947979716', '0999888777'],
        contactNamesByCanonical: const {'0947979716': 'Anh Minh'},
        callScreeningRoleHeld: true,
        contactsPermissionGranted: false,
        grantContactsOnRequest: true,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_analysis_blocked_history_fab')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('blacklist_missing_contacts_banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('blacklist_missing_screening_banner')),
        findsNothing,
      );
      expect(find.text('Cần quyền Danh bạ để chặn số đã lưu'), findsOneWidget);
      expect(find.text('Đang chặn tự động'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('blacklist_grant_contacts_button')),
      );
      await tester.pumpAndSettle();

      expect(gateway.contactsRequestCount, 1);
      expect(gateway.contactsRequestForceArgs, [true]);
      expect(
        find.byKey(const Key('blacklist_missing_contacts_banner')),
        findsNothing,
      );
      expect(find.text('Cần quyền Danh bạ để chặn số đã lưu'), findsNothing);
      expect(find.text('Đang chặn tự động'), findsNWidgets(2));
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet Danh sách chặn surfaces missing call screening role banner and row warning when screening role is not held',
    (tester) async {
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0999888777'],
        callScreeningRoleHeld: false,
        grantScreeningRoleOnRequest: false,
        contactsPermissionGranted: true,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_analysis_blocked_history_fab')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('blacklist_missing_screening_banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('blacklist_missing_contacts_banner')),
        findsNothing,
      );
      expect(find.text('Chưa kích hoạt quyền chặn cuộc gọi'), findsOneWidget);
      expect(find.text('Đang chặn tự động'), findsNothing);

      await tester.tap(
        find.byKey(const Key('blacklist_grant_screening_button')),
      );
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 1);
      expect(gateway.openSettingsCount, 1);

      gateway.grantScreeningRoleOnRequest = true;
      await tester.tap(
        find.byKey(const Key('blacklist_grant_screening_button')),
      );
      await tester.pumpAndSettle();
      expect(gateway.roleRequestCount, 2);
      expect(
        find.byKey(const Key('blacklist_missing_screening_banner')),
        findsNothing,
      );
      expect(find.text('Đang chặn tự động'), findsOneWidget);
    },
  );

  testWidgets(
    'CallAnalysisSettingsSheet renders without overflow under 300px keyboard inset on 640px viewport and refreshes contacts permission on resume',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewInsets();
      });

      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        autoBlockOnScam: true,
        callScreeningRoleHeld: true,
        contactsPermissionGranted: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      // Simulate keyboard open (300px bottom inset) on compact 640px screen.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
      await tester.pumpAndSettle();

      // Must render cleanly with zero RenderFlex overflow.
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('call_settings_missing_contacts_warning')),
        findsOneWidget,
      );
      expect(find.text('Danh bạ: Thiếu'), findsOneWidget);

      // User grants READ_CONTACTS in Android Settings and resumes app.
      gateway.contactsPermissionGranted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('call_settings_missing_contacts_warning')),
        findsNothing,
      );
      expect(find.text('Danh bạ: OK'), findsOneWidget);
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet shows honest message without dead-end CTA on unsupported device',
    (tester) async {
      final unsupportedGateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0999888777'],
        callScreeningRoleAvailable: false,
        callScreeningRoleHeld: false,
      );
      addTearDown(unsupportedGateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: unsupportedGateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_analysis_blocked_history_fab')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Thiết bị này chưa hỗ trợ dịch vụ chặn cuộc gọi tự động của Android.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('blacklist_grant_screening_button')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'BlockedCallsHistorySheet re-enables call screening when role is held but screening is disabled',
    (tester) async {
      final disabledGateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        blacklist: const ['0999888777'],
        callScreeningRoleAvailable: true,
        callScreeningRoleHeld: true,
        callScreeningEnabled: false,
      );
      addTearDown(disabledGateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: disabledGateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('call_analysis_blocked_history_fab')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
      await tester.pumpAndSettle();

      expect(find.text('Bật lại chặn cuộc gọi'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('blacklist_grant_screening_button')),
      );
      await tester.pumpAndSettle();
      expect(disabledGateway.roleRequestCount, 0);
      expect(disabledGateway.callScreeningEnabled, isTrue);
    },
  );

  test(
    'CallAnalysisSnapshot parses callerIdEnabled and overlayPermissionGranted and MethodChannelCallAnalysisGateway invokes Caller ID methods',
    () async {
      final defaults = CallAnalysisSnapshot.fromMap(const {});
      expect(defaults.callerIdEnabled, isTrue);
      expect(defaults.overlayPermissionGranted, isFalse);

      final explicit = CallAnalysisSnapshot.fromMap(const {
        'autoBlockOnScam': true,
        'callerIdEnabled': false,
        'overlayPermissionGranted': true,
      });
      expect(explicit.autoBlockOnScam, isTrue);
      expect(explicit.callerIdEnabled, isFalse);
      expect(explicit.overlayPermissionGranted, isTrue);

      final copied = explicit.copyWith(
        blacklistedNumbers: const ['0901234567'],
      );
      expect(copied.autoBlockOnScam, isTrue);
      expect(copied.callerIdEnabled, isFalse);
      expect(copied.overlayPermissionGranted, isTrue);
      expect(copied.blacklistedNumbers, const ['0901234567']);

      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('scamshield/voip_shield');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final recordedCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const gateway = MethodChannelCallAnalysisGateway();
      await gateway.saveConfig(
        autoSyncEnabled: true,
        apiBaseUrl: 'http://127.0.0.1:8090',
        callerIdEnabled: false,
      );
      expect(
        await gateway.configureCallerId(
          apiBaseUrl: ' https://api.scamshield.vn/api ',
          triggerSync: true,
        ),
        isTrue,
      );
      expect(
        await gateway.configureCallerId(apiBaseUrl: '   ', triggerSync: true),
        isFalse,
      );

      expect(recordedCalls, hasLength(2));
      expect(recordedCalls[0].method, 'saveConfig');
      expect(recordedCalls[0].arguments, {
        'autoSyncEnabled': true,
        'apiBaseUrl': 'http://127.0.0.1:8090',
        'callerIdEnabled': false,
      });
      expect(recordedCalls[1].method, 'configureCallerId');
      expect(recordedCalls[1].arguments, {
        'apiBaseUrl': 'https://api.scamshield.vn/api',
        'triggerSync': true,
      });

      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'native_error');
      });
      expect(
        await gateway.configureCallerId(
          apiBaseUrl: 'https://api.scamshield.vn/api',
        ),
        isFalse,
      );

      messenger.setMockMethodCallHandler(channel, null);
      expect(
        await gateway.configureCallerId(
          apiBaseUrl: 'https://api.scamshield.vn/api',
        ),
        isFalse,
      );
    },
  );

  testWidgets(
    'CallAnalysisSettingsSheet toggles Caller ID switch and delegates openOverlaySettings to AndroidPermissionGateway',
    (tester) async {
      final permGateway = _PickerFakePermissionGateway(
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
          overlay: AndroidPermissionState.denied,
        ),
        openOverlaySettingsResult: false,
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        callerIdEnabled: true,
        overlayPermissionGranted: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(
            gateway: gateway,
            permissionGateway: permGateway,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
      await tester.pumpAndSettle();

      final callerIdSwitchFinder = find.byKey(
        const Key('call_settings_caller_id_switch'),
      );
      expect(callerIdSwitchFinder, findsOneWidget);
      expect(find.text('Nhận diện cuộc gọi đến (Caller ID)'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(callerIdSwitchFinder).value, isTrue);
      expect(find.text('Hiển thị nổi: Thiếu'), findsOneWidget);
      expect(
        find.byKey(const Key('call_settings_missing_overlay_warning')),
        findsOneWidget,
      );

      final grantOverlayButton = find.byKey(
        const Key('call_settings_grant_overlay_button'),
      );
      expect(grantOverlayButton, findsOneWidget);
      expect(find.text('Cấp quyền hiển thị nổi'), findsOneWidget);

      await tester.ensureVisible(grantOverlayButton);
      await tester.tap(grantOverlayButton);
      await tester.pumpAndSettle();

      expect(permGateway.openOverlaySettingsCount, 1);
      expect(
        find.text(
          'Không thể mở cài đặt Hiển thị trên ứng dụng khác trên thiết bị này.',
        ),
        findsOneWidget,
      );

      permGateway.openOverlaySettingsResult = true;
      final statusCallsBeforeOpen = gateway.getStatusCount;
      await tester.ensureVisible(grantOverlayButton);
      await tester.tap(grantOverlayButton);
      await tester.pumpAndSettle();
      expect(permGateway.openOverlaySettingsCount, 2);
      expect(gateway.getStatusCount, statusCallsBeforeOpen);

      permGateway.snapshot = permGateway.snapshot.copyWith(
        overlay: AndroidPermissionState.granted,
      );
      gateway.overlayPermissionGranted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('call_settings_missing_overlay_warning')),
        findsNothing,
      );
      expect(grantOverlayButton, findsNothing);
      expect(find.text('Hiển thị nổi: OK'), findsOneWidget);

      await tester.ensureVisible(callerIdSwitchFinder);
      await tester.tap(callerIdSwitchFinder);
      await tester.pumpAndSettle();

      expect(gateway.saveConfigCalls, hasLength(1));
      expect(gateway.saveConfigCalls.single.callerIdEnabled, isFalse);
      expect(
        tester.widget<SwitchListTile>(callerIdSwitchFinder).value,
        isFalse,
      );
      expect(
        find.text('Đã tắt nhận diện cuộc gọi đến (Caller ID).'),
        findsOneWidget,
      );

      permGateway.snapshot = permGateway.snapshot.copyWith(
        overlay: AndroidPermissionState.denied,
      );
      gateway.overlayPermissionGranted = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('call_settings_missing_overlay_warning')),
        findsNothing,
      );

      await tester.ensureVisible(callerIdSwitchFinder);
      await tester.tap(callerIdSwitchFinder);
      await tester.pumpAndSettle();

      expect(gateway.saveConfigCalls, hasLength(2));
      expect(gateway.saveConfigCalls.last.callerIdEnabled, isTrue);
      expect(tester.widget<SwitchListTile>(callerIdSwitchFinder).value, isTrue);
      expect(
        find.byKey(const Key('call_settings_missing_overlay_warning')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'CallAnalysisSettingsSheet only sends callerIdEnabled when Caller ID switch is toggled and locks switch while saving',
    (tester) async {
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        callerIdEnabled: true,
        autoBlockOnScam: false,
        contactsPermissionGranted: true,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Tự động phân tích sau khi cúp máy'));
      await tester.pumpAndSettle();

      expect(gateway.saveConfigCalls, hasLength(1));
      expect(gateway.saveConfigCalls.last.autoSyncEnabled, isFalse);
      expect(gateway.saveConfigCalls.last.callerIdEnabled, isNull);

      final autoBlockSwitchFinder = find.byKey(
        const Key('call_settings_auto_block_switch'),
      );
      await tester.ensureVisible(autoBlockSwitchFinder);
      await tester.tap(autoBlockSwitchFinder);
      await tester.pumpAndSettle();

      expect(gateway.saveConfigCalls, hasLength(2));
      expect(gateway.saveConfigCalls.last.autoBlockOnScam, isTrue);
      expect(gateway.saveConfigCalls.last.callerIdEnabled, isNull);

      final pendingSave = Completer<void>();
      gateway.onSaveConfig = () => pendingSave.future;

      final callerIdSwitchFinder = find.byKey(
        const Key('call_settings_caller_id_switch'),
      );
      await tester.ensureVisible(callerIdSwitchFinder);
      await tester.tap(callerIdSwitchFinder);
      await tester.pump();

      expect(gateway.saveConfigCalls, hasLength(3));
      expect(gateway.saveConfigCalls.last.callerIdEnabled, isFalse);
      expect(
        tester.widget<SwitchListTile>(callerIdSwitchFinder).onChanged,
        isNull,
      );

      await tester.tap(callerIdSwitchFinder);
      await tester.pump();
      expect(gateway.saveConfigCalls, hasLength(3));

      gateway.onSaveConfig = null;
      pendingSave.complete();
      await tester.pumpAndSettle();

      expect(
        tester.widget<SwitchListTile>(callerIdSwitchFinder).onChanged,
        isNotNull,
      );
      expect(
        tester.widget<SwitchListTile>(callerIdSwitchFinder).value,
        isFalse,
      );
    },
  );

  testWidgets(
    'CallAnalysisSettingsSheet rolls back Caller ID switch and shows error SnackBar when saveConfig throws',
    (tester) async {
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        callerIdEnabled: true,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(gateway: gateway),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
      await tester.pumpAndSettle();

      final callerIdSwitchFinder = find.byKey(
        const Key('call_settings_caller_id_switch'),
      );
      expect(tester.widget<SwitchListTile>(callerIdSwitchFinder).value, isTrue);

      gateway.onSaveConfig = () async {
        throw PlatformException(code: 'save_config_failed');
      };

      await tester.ensureVisible(callerIdSwitchFinder);
      await tester.tap(callerIdSwitchFinder);
      await tester.pumpAndSettle();

      expect(gateway.saveConfigCalls, hasLength(1));
      expect(gateway.saveConfigCalls.single.callerIdEnabled, isFalse);
      expect(tester.widget<SwitchListTile>(callerIdSwitchFinder).value, isTrue);
      expect(
        find.text(
          'Không thể lưu cài đặt phân tích cuộc gọi. Vui lòng thử lại.',
        ),
        findsOneWidget,
      );

      gateway.failNextGetStatus = true;
      await tester.ensureVisible(callerIdSwitchFinder);
      await tester.tap(callerIdSwitchFinder);
      await tester.pumpAndSettle();

      expect(gateway.saveConfigCalls, hasLength(2));
      expect(tester.widget<SwitchListTile>(callerIdSwitchFinder).value, isTrue);
      expect(
        find.text(
          'Không thể lưu cài đặt phân tích cuộc gọi. Vui lòng thử lại.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'CallAnalysisSettingsSheet prefers supported AndroidPermissionController overlay state over snapshot fallback',
    (tester) async {
      final permGateway = _PickerFakePermissionGateway(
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
          overlay: AndroidPermissionState.granted,
        ),
      );
      final gateway = _FakeCallAnalysisGateway(
        initialCalls: const [],
        callerIdEnabled: true,
        overlayPermissionGranted: false,
      );
      addTearDown(gateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(
            gateway: gateway,
            permissionGateway: permGateway,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('call_analysis_settings_button')));
      await tester.pumpAndSettle();

      expect(find.text('Hiển thị nổi: OK'), findsOneWidget);
      expect(
        find.byKey(const Key('call_settings_missing_overlay_warning')),
        findsNothing,
      );

      permGateway.snapshot = permGateway.snapshot.copyWith(
        overlay: AndroidPermissionState.denied,
      );
      gateway.overlayPermissionGranted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.text('Hiển thị nổi: Thiếu'), findsOneWidget);
      expect(
        find.byKey(const Key('call_settings_missing_overlay_warning')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'ScamShieldApp configures native Caller ID on startup for both guests and authenticated users',
    (tester) async {
      final guestGateway = _FakeCallAnalysisGateway(initialCalls: const []);
      addTearDown(guestGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          restoreSessionOnStart: false,
          callAnalysisGateway: guestGateway,
        ),
      );
      await tester.pump();

      expect(guestGateway.configureCallerIdCalls, hasLength(1));
      expect(guestGateway.configureCallerIdCalls.single.apiBaseUrl, isNotEmpty);
      expect(guestGateway.configureCallerIdCalls.single.triggerSync, isTrue);

      final restoreCompleter = Completer<AuthSession?>();
      final authGateway = _FakeCallAnalysisGateway(initialCalls: const []);
      addTearDown(authGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          authRepository: _DelayedAuthRepository(restoreCompleter),
          userQuotaRepository: _StubUserQuotaRepository(),
          restoreSessionOnStart: true,
          callAnalysisGateway: authGateway,
        ),
      );
      await tester.pump();

      expect(authGateway.configureCallerIdCalls, hasLength(1));
      expect(authGateway.configureCallerIdCalls.single.apiBaseUrl, isNotEmpty);
      expect(authGateway.configureCallerIdCalls.single.triggerSync, isTrue);

      restoreCompleter.complete(
        const AuthSession(
          accessToken: 'jwt-caller-id',
          user: AuthUser(id: 9, username: 'bob', role: 'REGISTERED_USER'),
          rememberMe: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(authGateway.configureCallerIdCalls, hasLength(1));
    },
  );

  testWidgets(
    'ScamShieldApp defers configureCallerId until TermsConsentScreen is accepted for both guests and authenticated users',
    (tester) async {
      const pendingTermsSnapshot = AndroidPermissionSnapshot(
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

      final guestPermGateway = _PickerFakePermissionGateway(
        pendingTermsSnapshot,
        onRequestScope: (scope, current) => current.copyWith(
          notifications: AndroidPermissionState.granted,
          sms: AndroidPermissionState.granted,
        ),
      );
      final guestGateway = _FakeCallAnalysisGateway(initialCalls: const []);
      addTearDown(guestGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          restoreSessionOnStart: false,
          permissionGateway: guestPermGateway,
          callAnalysisGateway: guestGateway,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Điều khoản và quyền bảo vệ'), findsOneWidget);
      expect(guestGateway.configureCallerIdCalls, isEmpty);

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();
      expect(guestGateway.configureCallerIdCalls, isEmpty);

      await tester.tap(find.byKey(const Key('terms_consent_confirm_button')));
      await tester.pumpAndSettle();

      expect(guestGateway.configureCallerIdCalls, hasLength(1));
      expect(guestGateway.configureCallerIdCalls.single.apiBaseUrl, isNotEmpty);
      expect(guestGateway.configureCallerIdCalls.single.triggerSync, isTrue);

      final authPermGateway = _PickerFakePermissionGateway(
        pendingTermsSnapshot,
        onRequestScope: (scope, current) => current.copyWith(
          notifications: AndroidPermissionState.granted,
          sms: AndroidPermissionState.granted,
        ),
      );
      final restoreCompleter = Completer<AuthSession?>();
      final authGateway = _FakeCallAnalysisGateway(initialCalls: const []);
      addTearDown(authGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          key: const ValueKey('terms_gated_auth_app'),
          authRepository: _DelayedAuthRepository(restoreCompleter),
          userQuotaRepository: _StubUserQuotaRepository(),
          restoreSessionOnStart: true,
          permissionGateway: authPermGateway,
          callAnalysisGateway: authGateway,
        ),
      );
      restoreCompleter.complete(
        const AuthSession(
          accessToken: 'jwt-caller-id-gated',
          user: AuthUser(id: 11, username: 'alice', role: 'REGISTERED_USER'),
          rememberMe: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Điều khoản và quyền bảo vệ'), findsOneWidget);
      expect(authGateway.configureCallerIdCalls, isEmpty);

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();
      expect(authGateway.configureCallerIdCalls, isEmpty);

      await tester.tap(find.byKey(const Key('terms_consent_confirm_button')));
      await tester.pumpAndSettle();

      expect(authGateway.configureCallerIdCalls, hasLength(1));
      expect(authGateway.configureCallerIdCalls.single.apiBaseUrl, isNotEmpty);
      expect(authGateway.configureCallerIdCalls.single.triggerSync, isTrue);
    },
  );
}

class _PickerFakePermissionGateway implements AndroidPermissionGateway {
  _PickerFakePermissionGateway(
    this.snapshot, {
    this.openOverlaySettingsResult = true,
    this.onRequestScope,
  });

  AndroidPermissionSnapshot snapshot;
  bool openOverlaySettingsResult;
  int openOverlaySettingsCount = 0;
  final List<AndroidPermissionScope> requestedScopes = [];
  final AndroidPermissionSnapshot Function(
    AndroidPermissionScope scope,
    AndroidPermissionSnapshot current,
  )?
  onRequestScope;

  @override
  Future<AndroidPermissionSnapshot> getStatus() async => snapshot;

  @override
  Future<AndroidPermissionSnapshot> setTermsAccepted(bool accepted) async {
    snapshot = snapshot.copyWith(termsAccepted: accepted);
    return snapshot;
  }

  @override
  Future<AndroidPermissionSnapshot> requestScope(
    AndroidPermissionScope scope,
  ) async {
    requestedScopes.add(scope);
    if (onRequestScope != null) {
      snapshot = onRequestScope!(scope, snapshot);
    } else {
      snapshot = snapshot.copyWith(callLog: AndroidPermissionState.granted);
    }
    return snapshot;
  }

  @override
  Future<AndroidPermissionSnapshot> requestCallScreeningRole() async =>
      snapshot;

  @override
  Future<bool> openNotificationListenerSettings() async => true;

  @override
  Future<bool> openOverlaySettings() async {
    openOverlaySettingsCount += 1;
    return openOverlaySettingsResult;
  }

  @override
  Future<bool> openAppSettings() async => true;
}
