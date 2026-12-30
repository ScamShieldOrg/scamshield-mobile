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
import 'package:scamshield_mobile/app/user_quota_state.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/data/models/auth_session.dart';
import 'package:scamshield_mobile/data/models/auth_user.dart';
import 'package:scamshield_mobile/data/models/user_scam_check_quota.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/repositories/dispute_repository.dart';
import 'package:scamshield_mobile/data/repositories/user_quota_repository.dart';
import 'package:scamshield_mobile/data/services/auth_api_service.dart';
import 'package:scamshield_mobile/data/services/dispute_api_service.dart';
import 'package:scamshield_mobile/data/services/session_storage_service.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_models.dart';
import 'package:scamshield_mobile/ui/dispute/submit_dispute_screen.dart';
import 'package:scamshield_mobile/ui/shared/collapsible_scroll_fab.dart';
import 'package:scamshield_mobile/ui/shared/guest_menu.dart';
import 'package:scamshield_mobile/ui/shared/tab_content_reveal.dart';
import 'package:scamshield_mobile/ui/shared/tab_skeleton.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_navigation.dart';
import 'package:scamshield_mobile/ui/sms_analysis/add_watched_sms_sender_sheet.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_channel.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_models.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_screen.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_native_block_banner.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_notification_interval_picker.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_sender_thread_screen.dart';

class _FakePermissionGateway implements AndroidPermissionGateway {
  _FakePermissionGateway({AndroidPermissionSnapshot? initial})
    : snapshot =
          initial ??
          const AndroidPermissionSnapshot(
            supported: true,
            termsAccepted: true,
            notifications: AndroidPermissionState.granted,
            sms: AndroidPermissionState.granted,
            notificationListener: AndroidPermissionState.denied,
            phoneState: AndroidPermissionState.granted,
            callLog: AndroidPermissionState.granted,
            audio: AndroidPermissionState.granted,
            callScreeningRole: AndroidPermissionState.granted,
          );

  AndroidPermissionSnapshot snapshot;
  final List<AndroidPermissionScope> requestedScopes = [];
  int openListenerSettingsCalls = 0;
  int openAppSettingsCalls = 0;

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
    return snapshot;
  }

  @override
  Future<AndroidPermissionSnapshot> requestCallScreeningRole() async =>
      snapshot;

  @override
  Future<bool> openNotificationListenerSettings() async {
    openListenerSettingsCalls += 1;
    return true;
  }

  @override
  Future<bool> openOverlaySettings() async => true;

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls += 1;
    return true;
  }
}

class _FakeSmsAnalysisGateway implements SmsAnalysisGateway {
  _FakeSmsAnalysisGateway({
    List<WatchedSmsSenderSummary> watchedSenders = const [],
    List<AnalyzedSmsItem> messages = const [],
    this.recentResult = const RecentSmsSenderListResult(items: []),
    this.smsEnabled = true,
    this.zaloEnabled = false,
    List<String> zaloWhitelist = const [],
    this.autoUnwatchOnScam = false,
    this.notificationInterval = SmsNotificationInterval.all,
    this.pendingOpenSmsId,
    this.pendingOpenSmsAnalysis = false,
    this.openNativeSmsBlockResult = true,
  }) : _watchedSenders = List<WatchedSmsSenderSummary>.from(watchedSenders),
       _messages = List<AnalyzedSmsItem>.from(messages),
       _zaloWhitelist = List<String>.from(zaloWhitelist);

  final _events = StreamController<String>.broadcast();
  final List<WatchedSmsSenderSummary> _watchedSenders;
  final List<AnalyzedSmsItem> _messages;
  RecentSmsSenderListResult recentResult;
  bool smsEnabled;
  bool zaloEnabled;
  List<String> _zaloWhitelist;
  bool autoUnwatchOnScam;
  SmsNotificationInterval notificationInterval;
  String apiBaseUrl = 'https://api.test/api';
  bool smsPermissionGranted = true;
  bool notificationPermissionGranted = true;
  bool notificationListenerEnabled = false;
  String? pendingOpenSmsId;
  bool pendingOpenSmsAnalysis;
  bool openNativeSmsBlockResult;
  bool removeWatchedSenderResult = true;
  bool deleteMessagesForSenderResult = true;

  final List<List<({String rawSender, String contactName})>> addWatchedCalls =
      [];
  final List<String> removedSenders = [];
  final List<String> deletedMessageSenders = [];
  final List<int?> deletedMessageMaxReceivedAtMs = [];
  final List<String> openNativeSmsBlockCalls = [];
  final List<String> retriedIds = [];
  final List<String> deletedIds = [];
  final List<String?> activeAccountCalls = [];
  final List<({String? token, String? accountKey, String? apiBaseUrl})>
  authTokenCalls = [];
  final List<String> getMessageByIdCalls = [];
  final List<
    ({
      bool smsEnabled,
      bool zaloEnabled,
      List<String> zaloWhitelist,
      String? apiBaseUrl,
      bool? autoUnwatchOnScam,
      int? notificationIntervalMinutes,
    })
  >
  saveSettingsCalls = [];

  void Function(String id)? onRetry;
  Future<bool> Function(String? accountKey)? onSetActiveAccount;
  Future<bool> Function(String? token, String? accountKey, String? apiBaseUrl)?
  onSetAuthToken;

  void emitEvent(String event) => _events.add(event);

  void upsertMessage(AnalyzedSmsItem item) {
    final idx = _messages.indexWhere((entry) => entry.id == item.id);
    if (idx >= 0) {
      _messages[idx] = item;
    } else {
      _messages.add(item);
    }
    emitEvent('records_changed');
  }

  void setWatchedSenders(List<WatchedSmsSenderSummary> next) {
    _watchedSenders
      ..clear()
      ..addAll(next);
    emitEvent('records_changed');
  }

  void dispose() {
    _events.close();
  }

  @override
  Stream<String> get events => _events.stream;

  Completer<void>? pendingStatus;

  @override
  Future<SmsAnalysisSnapshot> getStatus() async {
    if (pendingStatus != null) await pendingStatus!.future;
    return SmsAnalysisSnapshot(
      smsEnabled: smsEnabled,
      zaloEnabled: zaloEnabled,
      zaloWhitelist: List<String>.unmodifiable(_zaloWhitelist),
      apiBaseUrl: apiBaseUrl,
      smsPermissionGranted: smsPermissionGranted,
      notificationPermissionGranted: notificationPermissionGranted,
      notificationListenerEnabled: notificationListenerEnabled,
      watchedSenders: List<WatchedSmsSenderSummary>.unmodifiable(
        _watchedSenders,
      ),
      autoUnwatchOnScam: autoUnwatchOnScam,
      notificationInterval: notificationInterval,
    );
  }

  @override
  Future<List<AnalyzedSmsItem>> getMessagesForSender(
    String canonicalSender,
  ) async {
    final target = normalizeSmsSender(canonicalSender);
    return _messages
        .where((m) => normalizeSmsSender(m.canonicalSender) == target)
        .toList(growable: false);
  }

  @override
  Future<AnalyzedSmsItem?> getMessageById(String id) async {
    getMessageByIdCalls.add(id);
    return _messages.where((m) => m.id == id).firstOrNull;
  }

  @override
  Future<RecentSmsSenderListResult> listRecentSmsSenders({
    int maxItems = 50,
  }) async {
    return recentResult;
  }

  @override
  Future<int> addWatchedSenders(
    List<({String rawSender, String contactName})> senders,
  ) async {
    addWatchedCalls.add(List.of(senders));
    var added = 0;
    for (final entry in senders) {
      final canonical = normalizeSmsSender(entry.rawSender);
      if (canonical.isEmpty) continue;
      if (_watchedSenders.any((w) => w.canonicalSender == canonical)) {
        continue;
      }
      _watchedSenders.add(
        WatchedSmsSenderSummary(
          canonicalSender: canonical,
          rawSender: entry.rawSender,
          contactName: entry.contactName,
          addedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      added += 1;
    }
    emitEvent('records_changed');
    return added;
  }

  @override
  Future<bool> removeWatchedSender(String canonicalSender) async {
    final target = normalizeSmsSender(canonicalSender);
    removedSenders.add(target);
    if (!removeWatchedSenderResult) return false;
    final next = <WatchedSmsSenderSummary>[];
    for (final entry in _watchedSenders) {
      if (normalizeSmsSender(entry.canonicalSender) == target) {
        if (!entry.isZalo && entry.hasMessages) {
          next.add(entry.copyWithUnwatched());
        }
      } else {
        next.add(entry);
      }
    }
    _watchedSenders
      ..clear()
      ..addAll(next);
    emitEvent('records_changed');
    return true;
  }

  @override
  Future<bool> deleteMessagesForSender(
    String canonicalSender, {
    int? maxReceivedAtMs,
  }) async {
    final target = normalizeSmsSender(canonicalSender);
    deletedMessageSenders.add(target);
    deletedMessageMaxReceivedAtMs.add(maxReceivedAtMs);
    if (!deleteMessagesForSenderResult) return false;
    _messages.removeWhere(
      (m) =>
          normalizeSmsSender(m.canonicalSender) == target &&
          (maxReceivedAtMs == null || m.receivedAtMs <= maxReceivedAtMs),
    );
    final next = <WatchedSmsSenderSummary>[];
    for (final entry in _watchedSenders) {
      if (normalizeSmsSender(entry.canonicalSender) == target) {
        if (maxReceivedAtMs != null &&
            entry.latestReceivedAtMs > maxReceivedAtMs) {
          next.add(entry);
        } else if (!entry.isZalo && entry.isWatched) {
          next.add(entry.copyWithClearedHistory());
        }
      } else {
        next.add(entry);
      }
    }
    _watchedSenders
      ..clear()
      ..addAll(next);
    emitEvent('records_changed');
    return true;
  }

  @override
  Future<bool> saveSettings({
    required bool smsEnabled,
    required bool zaloEnabled,
    required List<String> zaloWhitelist,
    String? apiBaseUrl,
    bool? autoUnwatchOnScam,
    int? notificationIntervalMinutes,
  }) async {
    this.smsEnabled = smsEnabled;
    this.zaloEnabled = zaloEnabled;
    _zaloWhitelist = List<String>.from(zaloWhitelist);
    if (apiBaseUrl != null && apiBaseUrl.trim().isNotEmpty) {
      this.apiBaseUrl = apiBaseUrl.trim();
    }
    if (autoUnwatchOnScam != null) {
      this.autoUnwatchOnScam = autoUnwatchOnScam;
    }
    if (notificationIntervalMinutes != null) {
      notificationInterval = SmsNotificationInterval.fromMinutes(
        notificationIntervalMinutes,
      );
    }
    saveSettingsCalls.add((
      smsEnabled: smsEnabled,
      zaloEnabled: zaloEnabled,
      zaloWhitelist: List<String>.unmodifiable(zaloWhitelist),
      apiBaseUrl: apiBaseUrl,
      autoUnwatchOnScam: autoUnwatchOnScam,
      notificationIntervalMinutes: notificationIntervalMinutes,
    ));
    return true;
  }

  @override
  Future<bool> openNativeSmsBlock(String sender) async {
    openNativeSmsBlockCalls.add(sender);
    return openNativeSmsBlockResult;
  }

  @override
  Future<bool> retrySmsAnalysis(String id) async {
    retriedIds.add(id);
    onRetry?.call(id);
    return true;
  }

  @override
  Future<bool> deleteAnalyzedSms(String id) async {
    deletedIds.add(id);
    _messages.removeWhere((m) => m.id == id);
    emitEvent('records_changed');
    return true;
  }

  @override
  Future<bool> setActiveAccount(String? accountKey) async {
    activeAccountCalls.add(accountKey);
    if (onSetActiveAccount != null) {
      return onSetActiveAccount!(accountKey);
    }
    return true;
  }

  @override
  Future<bool> setAuthToken(
    String? token, {
    String? accountKey,
    String? apiBaseUrl,
  }) async {
    authTokenCalls.add((
      token: token,
      accountKey: accountKey,
      apiBaseUrl: apiBaseUrl,
    ));
    if (onSetAuthToken != null) {
      return onSetAuthToken!(token, accountKey, apiBaseUrl);
    }
    return true;
  }

  @override
  Future<String?> consumePendingOpenSmsId() async {
    final next = pendingOpenSmsId;
    pendingOpenSmsId = null;
    return next;
  }

  @override
  Future<bool> consumePendingOpenSmsAnalysis() async {
    final next = pendingOpenSmsAnalysis;
    pendingOpenSmsAnalysis = false;
    return next;
  }

  @override
  Future<bool> simulateZaloIncoming({
    required String sender,
    required String body,
  }) async {
    return true;
  }
}

class _StubCallGateway implements CallAnalysisGateway {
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
  Future<CallAnalysisSnapshot> getStatus() async => const CallAnalysisSnapshot(
    autoSyncEnabled: true,
    apiBaseUrl: '',
    recordingTreeUri: '',
    lastScanStatus: '',
    phoneStateGranted: true,
    callLogGranted: true,
    audioGranted: true,
    notificationGranted: true,
    analyzedCalls: [],
    playbackState: AudioPlaybackState(),
    blacklistedNumbers: [],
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
  }) async => const [];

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
      true;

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

class _FakeAuthRepository extends AuthRepository {
  _FakeAuthRepository({this.restoredSession, this.onRestoreSession})
    : super(
        apiService: AuthApiService(
          baseUrl: 'https://api.test/api',
          client: MockClient((request) async {
            return http.Response(
              jsonEncode({
                'data': {
                  'id': 7,
                  'username': 'member@test.vn',
                  'fullName': 'Nguyễn Minh',
                  'email': 'member@test.vn',
                  'role': 'REGISTERED_USER',
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        ),
        storageService: InMemorySessionStorageService(),
      );

  final checks = <Completer<void>>[];

  @override
  Future<void> verifySession(String accessToken) => checks.isEmpty
      ? super.verifySession(accessToken)
      : checks.removeAt(0).future;

  final AuthSession? restoredSession;
  final Future<AuthSession?> Function()? onRestoreSession;

  @override
  Future<AuthSession?> restoreSession() async {
    if (onRestoreSession != null) {
      return onRestoreSession!();
    }
    return restoredSession;
  }
}

class _StubUserQuotaRepository extends UserQuotaRepository {
  @override
  Future<UserScamCheckQuota> fetchMyQuota({required String accessToken}) async {
    return const UserScamCheckQuota(limit: 50, used: 2, remaining: 48);
  }
}

DisputeRepository _stubDisputeRepository() {
  return DisputeRepository(
    apiService: DisputeApiService(
      baseUrl: 'https://api.test/api',
      client: MockClient((request) async {
        return http.Response(
          jsonEncode({
            'isSuccess': true,
            'data': {
              'totalSubmitted': 1,
              'pending': 1,
              'inReview': 0,
              'needsMoreInfo': 0,
              'approved': 0,
              'rejected': 0,
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    ),
  );
}

void main() {
  testWidgets('restored UNKNOWN result explains why retry is unavailable', (
    tester,
  ) async {
    const item = AnalyzedSmsItem(
      id: 'cloud:MESSAGE:9',
      canonicalSender: 'BANK',
      rawSender: 'BANK',
      body: '',
      receivedAtMs: 123,
      status: SmsAnalysisStatus.completed,
      verdict: 'UNKNOWN',
    );
    final gateway = _FakeSmsAnalysisGateway(messages: [item]);
    addTearDown(gateway.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: SmsAnalysisDetailScreen(initialRecord: item, gateway: gateway),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sms_detail_retry_button')), findsNothing);
    expect(
      find.textContaining('không có nội dung tin nhắn gốc'),
      findsOneWidget,
    );
  });
  const registeredUser = AuthUser(
    id: 7,
    username: 'member@test.vn',
    fullName: 'Nguyễn Minh',
    email: 'member@test.vn',
    role: 'REGISTERED_USER',
  );

  group('SMS domain helpers', () {
    test(
      'normalizeSmsSender normalizes phones, shortcodes, and brandnames',
      () {
        expect(normalizeSmsSender('+84 987 654 321'), '0987654321');
        expect(normalizeSmsSender('84987654321'), '0987654321');
        expect(normalizeSmsSender('0084987654321'), '0987654321');
        expect(normalizeSmsSender('1899'), '1899');
        expect(normalizeSmsSender('MobiFone'), 'MOBIFONE');
        expect(normalizeSmsSender('BoCT-KMTTQG'), 'BOCT-KMTTQG');
        expect(normalizeSmsSender('SCT_TP.HCM'), 'SCT_TP.HCM');
      },
    );

    test(
      'validateManualSmsSender enforces length, characters, and alnum min',
      () {
        expect(validateManualSmsSender('  ').isEmpty, isTrue);
        expect(validateManualSmsSender('a').isInvalid, isTrue);
        expect(validateManualSmsSender('---').isInvalid, isTrue);
        expect(validateManualSmsSender('A' * 41).isInvalid, isTrue);
        expect(validateManualSmsSender('bad@sender!').isInvalid, isTrue);

        final shortcode = validateManualSmsSender('1899');
        expect(shortcode.isValid, isTrue);
        expect(shortcode.canonicalSender, '1899');

        final brandname = validateManualSmsSender('BoCT-KMTTQG');
        expect(brandname.isValid, isTrue);
        expect(brandname.canonicalSender, 'BOCT-KMTTQG');

        final phone = validateManualSmsSender('+84 987 654 321');
        expect(phone.isValid, isTrue);
        expect(phone.canonicalSender, '0987654321');
      },
    );

    test('resolveSmsUiBadge maps status and verdict accurately', () {
      expect(
        resolveSmsUiBadge(
          status: SmsAnalysisStatus.analyzing,
          verdict: 'LOW_RISK',
        ),
        SmsUiBadge.analyzing,
      );
      for (final verdict in const [
        'SCAM_RISK',
        'HIGH',
        'SCAM',
        'SUSPICIOUS',
        'DANGEROUS',
      ]) {
        expect(
          resolveSmsUiBadge(
            status: SmsAnalysisStatus.completed,
            verdict: verdict,
          ),
          SmsUiBadge.scamRisk,
        );
      }
      for (final verdict in const [
        'LOW_RISK',
        'SAFE',
        'LEGITIMATE',
        'HAM',
        'WHITELIST',
      ]) {
        expect(
          resolveSmsUiBadge(
            status: SmsAnalysisStatus.completed,
            verdict: verdict,
          ),
          SmsUiBadge.safe,
        );
      }
      expect(
        resolveSmsUiBadge(
          status: SmsAnalysisStatus.completed,
          verdict: 'UNKNOWN',
        ),
        SmsUiBadge.unanalyzed,
      );
      expect(
        resolveSmsUiBadge(
          status: SmsAnalysisStatus.failed,
          verdict: 'SCAM_RISK',
        ),
        SmsUiBadge.unanalyzed,
      );
    });

    test(
      'classifySmsAnalysisError masks raw network and technical strings',
      () {
        final net = classifySmsAnalysisError(
          'SocketException: Failed host lookup: scamshield.railway.app',
        );
        expect(net.type, SmsErrorType.network);
        expect(net.message, isNot(contains('railway.app')));
        expect(net.message, isNot(contains('SocketException')));

        final tech = classifySmsAnalysisError(
          'HTTP 500 JSON parse error at https://10.0.2.2:8080/api',
        );
        expect(tech.type, SmsErrorType.analysis);
        expect(tech.message, isNot(contains('HTTP 500')));
        expect(tech.message, isNot(contains('10.0.2.2')));
      },
    );

    test(
      'MethodChannelSmsAnalysisGateway parses status and falls back on MissingPluginException',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const channel = MethodChannel('scamshield/sms_analysis');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getStatus') {
            return <String, Object?>{
              'smsEnabled': true,
              'zaloEnabled': true,
              'zaloWhitelist': const ['Gia đình', 'Mẹ'],
              'apiBaseUrl': 'https://api.test/api',
              'smsPermissionGranted': true,
              'notificationPermissionGranted': true,
              'notificationListenerEnabled': true,
              'watchedSenders': [
                {
                  'canonicalSender': '1899',
                  'rawSender': '1899',
                  'messageCount': 2,
                  'latestMessageId': 'sms-1',
                  'latestBodyPreview': 'Tin nhắn mẫu',
                  'latestReceivedAtMs': 1765000000000,
                  'latestStatus': 'COMPLETED',
                  'latestVerdict': 'LOW_RISK',
                },
              ],
            };
          }
          if (call.method == 'consumePendingOpenSmsId') {
            return 'sms-99';
          }
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        const gateway = MethodChannelSmsAnalysisGateway();
        final snapshot = await gateway.getStatus();
        expect(snapshot.smsEnabled, isTrue);
        expect(snapshot.zaloEnabled, isTrue);
        expect(snapshot.zaloWhitelist, ['Gia đình', 'Mẹ']);
        expect(snapshot.watchedSenders, hasLength(1));
        expect(snapshot.watchedSenders.first.canonicalSender, '1899');
        expect(await gateway.consumePendingOpenSmsId(), 'sms-99');

        final parsedFromKotlinMap = AnalyzedSmsItem.fromMap({
          'id': 'kotlin-1',
          'canonicalSender': '1899',
          'rawSender': '1899',
          'body': 'Noi dung gia mao',
          'receivedAtMs': 1765000000000,
          'status': 'COMPLETED',
          'verdict': 'SCAM_RISK',
          'safetyGuidance': 'Không bấm đường dẫn lạ.',
          'reasonsJson': jsonEncode(['Giả mạo ngân hàng', 'Đường dẫn lạ']),
          'localLatencyMs': 320,
        });
        expect(parsedFromKotlinMap.safetyGuidance, 'Không bấm đường dẫn lạ.');
        expect(parsedFromKotlinMap.evidence, [
          'Giả mạo ngân hàng',
          'Đường dẫn lạ',
        ]);
        expect(parsedFromKotlinMap.aiLatencyMs, 320);

        messenger.setMockMethodCallHandler(channel, null);
        final fallback = await gateway.getStatus();
        expect(fallback.watchedSenders, isEmpty);
      },
    );
  });

  group('SmsAnalysisScreen & 3-tier UI', () {
    setUp(() {
      SmsAnalysisScreen.resetTabSeenStateForTest();
    });

    testWidgets(
      '1. Empty watched list auto-opens AddWatchedSmsSenderSheet once and shows empty state after dismiss',
      (tester) async {
        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: const [],
          recentResult: const RecentSmsSenderListResult(
            items: [
              RecentSmsSenderItem(
                canonicalSender: '1899',
                rawSender: '1899',
                latestTimestampMs: 1765000000000,
              ),
            ],
          ),
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('add_watched_sms_sender_sheet')),
          findsOneWidget,
        );
        expect(find.text('Theo dõi đầu số SMS'), findsOneWidget);

        await tester.tap(find.byKey(const Key('add_watched_sms_close_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('add_watched_sms_sender_sheet')),
          findsNothing,
        );
        expect(
          find.text('Chưa có đầu số SMS nào được theo dõi'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('sms_empty_add_button')), findsOneWidget);
      },
    );

    testWidgets(
      '2. AddWatchedSmsSenderSheet supports default single-tap watch/unwatch and inline manual watch with zero checkboxes',
      (tester) async {
        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: const [
            WatchedSmsSenderSummary(
              canonicalSender: 'MOBIFONE',
              rawSender: 'MobiFone',
            ),
          ],
          recentResult: const RecentSmsSenderListResult(
            items: [
              RecentSmsSenderItem(
                canonicalSender: 'MOBIFONE',
                rawSender: 'MobiFone',
                latestTimestampMs: 1765000000000,
              ),
              RecentSmsSenderItem(
                canonicalSender: '1899',
                rawSender: '1899',
                latestTimestampMs: 1765000001000,
              ),
              RecentSmsSenderItem(
                canonicalSender: '0987654321',
                rawSender: '0987654321',
                contactName: 'Người lạ',
                latestTimestampMs: 1765000002000,
              ),
            ],
          ),
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('sms_add_watched_fab')));
        await tester.pumpAndSettle();

        // Zero checkboxes in default mode
        expect(find.byType(Checkbox), findsNothing);
        expect(
          find.byKey(const Key('recent_sms_unwatch_button_MOBIFONE')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_sms_watch_button_1899')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_sms_watch_button_0987654321')),
          findsOneWidget,
        );

        // Already-watched row has dimmed details (0.56) and full-opacity button
        final watchedRowOpacity = tester.widget<Opacity>(
          find.descendant(
            of: find.byKey(const Key('recent_sms_row_MOBIFONE')),
            matching: find.byType(Opacity),
          ),
        );
        expect(watchedRowOpacity.opacity, closeTo(0.56, 0.001));

        // Sheet opens collapsed at 0.58 without search field; dragging up to 0.90 reveals it
        expect(find.byKey(const Key('add_watched_sms_input')), findsNothing);
        await tester.drag(
          find.byKey(const Key('add_watched_sms_drag_handle')),
          const Offset(0, -320),
        );
        await tester.pumpAndSettle();

        final searchFieldFinder = find.byKey(
          const Key('add_watched_sms_input'),
        );
        expect(searchFieldFinder, findsOneWidget);
        final searchField = tester.widget<TextField>(searchFieldFinder);
        expect(searchField.decoration?.hintText, 'Nhập số, đầu số hoặc tên');
        expect(searchField.decoration?.hintStyle?.fontWeight, FontWeight.w400);

        // Inline manual watch action card
        await tester.enterText(searchFieldFinder, 'BoCT-KMTTQG');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add_watched_manual_action_card')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('add_watched_manual_watch_button')),
        );
        await tester.pumpAndSettle();

        expect(smsGateway.addWatchedCalls, hasLength(1));
        expect(
          normalizeSmsSender(smsGateway.addWatchedCalls.last.single.rawSender),
          'BOCT-KMTTQG',
        );

        // Single-tap watch on recent unwatched sender 1899 in-place
        await tester.tap(find.byKey(const Key('recent_sms_watch_button_1899')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('recent_sms_unwatch_button_1899')),
          findsOneWidget,
        );

        // Single-tap unwatch on MOBIFONE opens confirmation dialog and unwatches in-place
        await tester.tap(
          find.byKey(const Key('recent_sms_unwatch_button_MOBIFONE')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Bỏ theo dõi đầu số này?'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('confirm_unwatch_sms_dialog_button')),
        );
        await tester.pumpAndSettle();

        expect(smsGateway.removedSenders, contains('MOBIFONE'));
        expect(
          find.byKey(const Key('recent_sms_watch_button_MOBIFONE')),
          findsOneWidget,
        );

        // Close sheet and verify parent screen synced immediately
        await tester.tap(find.byKey(const Key('add_watched_sms_close_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_row_BOCT-KMTTQG')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('watched_sender_row_1899')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('watched_sender_row_MOBIFONE')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '2b. AddWatchedSmsSenderSheet 200ms hold enters same-kind multi-select with left-side ticks, blocks opposite kind, and supports Chọn hết + batch watch/unwatch',
      (tester) async {
        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: const [
            WatchedSmsSenderSummary(
              canonicalSender: 'MOBIFONE',
              rawSender: 'MobiFone',
            ),
            WatchedSmsSenderSummary(
              canonicalSender: 'VIETTEL',
              rawSender: 'Viettel',
            ),
          ],
          recentResult: const RecentSmsSenderListResult(
            items: [
              RecentSmsSenderItem(
                canonicalSender: 'MOBIFONE',
                rawSender: 'MobiFone',
                latestTimestampMs: 1765000000000,
              ),
              RecentSmsSenderItem(
                canonicalSender: 'VIETTEL',
                rawSender: 'Viettel',
                latestTimestampMs: 1765000000500,
              ),
              RecentSmsSenderItem(
                canonicalSender: '1899',
                rawSender: '1899',
                latestTimestampMs: 1765000001000,
              ),
              RecentSmsSenderItem(
                canonicalSender: '0987654321',
                rawSender: '0987654321',
                contactName: 'Người lạ',
                latestTimestampMs: 1765000002000,
              ),
            ],
          ),
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('sms_add_watched_fab')));
        await tester.pumpAndSettle();

        // 200ms hold on unwatched row 1899 enters unwatched multi-select
        final row1899 = find.byKey(const Key('recent_sms_row_1899'));
        final hold1 = await tester.startGesture(tester.getCenter(row1899));
        await tester.pump(const Duration(milliseconds: 220));
        await hold1.up();
        await tester.pumpAndSettle();

        expect(find.byType(Checkbox), findsNothing);
        expect(find.text('Đã chọn 1 đầu số'), findsOneWidget);
        expect(
          find.byKey(const Key('recent_sms_selected_tick_1899')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_sms_selected_tick_0987654321')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_sms_watch_button_1899')),
          findsNothing,
        );

        // Opposite-kind watched row is dimmed to 0.4 and ignores tap
        final oppositeOpacity = tester.widget<Opacity>(
          find
              .descendant(
                of: find.byKey(const Key('recent_sms_row_MOBIFONE')),
                matching: find.byType(Opacity),
              )
              .first,
        );
        expect(oppositeOpacity.opacity, closeTo(0.4, 0.001));
        await tester.tap(find.byKey(const Key('recent_sms_row_MOBIFONE')));
        await tester.pumpAndSettle();
        expect(find.text('Đã chọn 1 đầu số'), findsOneWidget);
        expect(
          find.byKey(const Key('recent_sms_selected_tick_MOBIFONE')),
          findsNothing,
        );

        // Chọn hết selects all unwatched items (1899 + 0987654321)
        await tester.tap(
          find.byKey(const Key('add_watched_select_all_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Đã chọn 2 đầu số'), findsOneWidget);
        expect(find.text('Theo dõi (2) đầu số'), findsOneWidget);
        await tester.drag(
          find.byKey(const Key('add_watched_sms_drag_handle')),
          const Offset(0, -320),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('recent_sms_selected_tick_0987654321')),
          findsOneWidget,
        );

        // Batch watch submits in-place and exits multi-select
        await tester.tap(
          find.byKey(const Key('add_watched_sms_submit_button')),
        );
        await tester.pumpAndSettle();
        expect(smsGateway.addWatchedCalls, hasLength(1));
        expect(
          smsGateway.addWatchedCalls.single
              .map((s) => normalizeSmsSender(s.rawSender))
              .toSet(),
          equals({'1899', '0987654321'}),
        );
        expect(
          find.byKey(const Key('add_watched_sms_submit_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_sms_unwatch_button_1899')),
          findsOneWidget,
        );

        // 200ms hold on watched row MOBIFONE enters watched multi-select
        final rowMobi = find.byKey(const Key('recent_sms_row_MOBIFONE'));
        final hold2 = await tester.startGesture(tester.getCenter(rowMobi));
        await tester.pump(const Duration(milliseconds: 220));
        await hold2.up();
        await tester.pumpAndSettle();

        expect(find.text('Đã chọn 1 đầu số'), findsOneWidget);
        expect(
          find.byKey(const Key('recent_sms_selected_tick_MOBIFONE')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('recent_sms_row_VIETTEL')));
        await tester.pumpAndSettle();
        expect(find.text('Đã chọn 2 đầu số'), findsOneWidget);
        expect(find.text('Bỏ theo dõi (2) đầu số'), findsOneWidget);

        // Batch unwatch opens confirmation dialog and removes selected in-place
        await tester.tap(
          find.byKey(const Key('add_watched_sms_submit_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Bỏ theo dõi 2 đầu số này?'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('confirm_unwatch_sms_dialog_button')),
        );
        await tester.pumpAndSettle();

        expect(smsGateway.removedSenders, containsAll(['MOBIFONE', 'VIETTEL']));
        expect(
          find.byKey(const Key('add_watched_sms_submit_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_sms_watch_button_MOBIFONE')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_sms_watch_button_VIETTEL')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '3. Watched sender list opens SmsSenderThreadScreen showing all 4 status badges',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: [
            WatchedSmsSenderSummary(
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              messageCount: 4,
              latestMessageId: 'msg-4',
              latestBodyPreview: 'Tin nhắn đang phân tích...',
              latestReceivedAtMs: now,
              latestStatus: SmsAnalysisStatus.analyzing,
              hasAnalyzing: true,
            ),
          ],
          messages: [
            AnalyzedSmsItem(
              id: 'msg-1',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              body: 'Truy cap http://bit.ly/nhan-qua de nhan thuong ngay!',
              receivedAtMs: now - 4 * 60 * 60 * 1000,
              status: SmsAnalysisStatus.completed,
              verdict: 'SCAM_RISK',
              riskScore: 95,
            ),
            AnalyzedSmsItem(
              id: 'msg-2',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              body: 'Chao ban, hen gap luc 19h toi nay nhe.',
              receivedAtMs: now - 3 * 60 * 60 * 1000,
              status: SmsAnalysisStatus.completed,
              verdict: 'LOW_RISK',
              riskScore: 8,
            ),
            AnalyzedSmsItem(
              id: 'msg-3',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              body: 'Tin nhan loi mang chua phan tich duoc.',
              receivedAtMs: now - 2 * 60 * 60 * 1000,
              status: SmsAnalysisStatus.failed,
              errorMessage: 'SocketException: timeout',
            ),
            AnalyzedSmsItem(
              id: 'msg-4',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              body: 'Tin nhan dang cho AI danh gia...',
              receivedAtMs: now - 60 * 1000,
              status: SmsAnalysisStatus.analyzing,
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(
          find.byKey(const Key('watched_sender_row_0987654321')),
          findsOneWidget,
        );
        expect(find.text('4 tin'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('watched_sender_row_0987654321')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();

        final threadFinder = find.byType(SmsSenderThreadScreen);
        expect(threadFinder, findsOneWidget);
        expect(
          find.descendant(
            of: threadFinder,
            matching: find.text('Nguy cơ lừa đảo'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: threadFinder, matching: find.text('An toàn')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: threadFinder,
            matching: find.text('Chưa phân tích'),
          ),
          findsOneWidget,
        );
        final analyzingBadge = find.descendant(
          of: threadFinder,
          matching: find.text('Đang phân tích'),
        );
        await tester.scrollUntilVisible(
          analyzingBadge,
          150,
          scrollable: find.descendant(
            of: threadFinder,
            matching: find.byType(Scrollable),
          ),
        );
        expect(analyzingBadge, findsOneWidget);
      },
    );

    testWidgets(
      '4. SmsAnalysisDetailScreen renders Tier 2 council + highlights and supports Phân tích lại on Chưa phân tích',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final aiDetailsJson = jsonEncode({
          'tierExecuted': 2,
          'councilAudit': {'leadModel': 'gpt-6.1-sol', 'consensusRatio': '3/3'},
          'councilDeliberation': {
            'final_synthesis':
                'Hội đồng AI xác định tin nhắn giả mạo ngân hàng yêu cầu nhập OTP.',
            'consensus_ratio': '3/3',
            'cyber_banking_specialist': {
              'stance': 'scam',
              'rationale':
                  'Đường dẫn không thuộc tên miền ngân hàng chính thức và yêu cầu xác thực OTP.',
            },
            'psycho_teencode_specialist': {
              'stance': 'scam',
              'rationale': 'Tạo cảm giác khẩn cấp buộc người dùng giao mã OTP.',
              'manipulation_tactic': 'Đe dọa khóa tài khoản',
            },
            'sensitive_highlights': [
              {
                'phrase': 'mã OTP',
                'category': 'credential',
                'severity': 'danger',
                'reason':
                    'Kẻ gian thường yêu cầu mã OTP để chiếm đoạt tài khoản.',
              },
            ],
          },
        });

        final scamRecord = AnalyzedSmsItem(
          id: 'sms-scam-1',
          canonicalSender: '0987654321',
          rawSender: '0987654321',
          body: 'Tài khoản bị khóa, vui lòng gửi mã OTP ngay lập tức.',
          receivedAtMs: now - 3600000,
          status: SmsAnalysisStatus.completed,
          verdict: 'SCAM_RISK',
          riskScore: 96,
          tierExecuted: 2,
          scamType: 'Giả mạo ngân hàng',
          summary: 'Tin nhắn yêu cầu mã OTP đáng ngờ.',
          safetyGuidance:
              'Không chia sẻ mã OTP và liên hệ trực tiếp tổng đài chính thức của ngân hàng.',
          aiDetailsJson: aiDetailsJson,
          aiLatencyMs: 640,
        );

        final failedRecord = AnalyzedSmsItem(
          id: 'sms-failed-1',
          canonicalSender: '0987654321',
          rawSender: '0987654321',
          body: 'Chuyển khoản 5 triệu gấp.',
          receivedAtMs: now - 1800000,
          status: SmsAnalysisStatus.failed,
          errorType: SmsErrorType.network,
          errorMessage: 'Failed host lookup: example.railway.app',
        );

        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: const [
            WatchedSmsSenderSummary(
              canonicalSender: '0987654321',
              rawSender: '0987654321',
            ),
          ],
          messages: [scamRecord, failedRecord],
        );
        smsGateway.onRetry = (id) {
          if (id == 'sms-failed-1') {
            smsGateway.upsertMessage(
              AnalyzedSmsItem(
                id: 'sms-failed-1',
                canonicalSender: '0987654321',
                rawSender: '0987654321',
                body: 'Chuyển khoản 5 triệu gấp.',
                receivedAtMs: now - 1800000,
                status: SmsAnalysisStatus.completed,
                verdict: 'SCAM_RISK',
                riskScore: 91,
                tierExecuted: 2,
                summary: 'Yêu cầu chuyển khoản khẩn cấp có dấu hiệu lừa đảo.',
              ),
            );
          }
        };
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsSenderThreadScreen(
              sender: const WatchedSmsSenderSummary(
                canonicalSender: '0987654321',
                rawSender: '0987654321',
              ),
              gateway: smsGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('sms_thread_bubble_sms-scam-1')));
        await tester.pumpAndSettle();

        expect(find.byType(SmsAnalysisDetailScreen), findsOneWidget);
        expect(find.text('Nguy cơ lừa đảo'), findsOneWidget);
        expect(find.text('Giả mạo ngân hàng'), findsOneWidget);
        expect(
          find.byKey(const Key('sms_detail_safety_guidance_box')),
          findsOneWidget,
        );
        expect(find.text('Chuyên gia AI'), findsOneWidget);
        expect(
          find.byKey(const Key('sensitive_keyword_chip_mã otp')),
          findsOneWidget,
        );

        final otpChip = find.byKey(const Key('sensitive_keyword_chip_mã otp'));
        await tester.ensureVisible(otpChip);
        await tester.pumpAndSettle();
        await tester.tap(otpChip);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('highlight_reason_card')), findsOneWidget);

        Navigator.of(
          tester.element(find.byType(SmsAnalysisDetailScreen)),
        ).pop();
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('sms_thread_bubble_sms-failed-1')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Chưa phân tích'), findsOneWidget);
        expect(find.textContaining('railway.app'), findsNothing);
        final retryButton = find.byKey(const Key('sms_detail_retry_button'));
        await tester.ensureVisible(retryButton);
        await tester.tap(retryButton);
        await tester.pumpAndSettle();

        expect(smsGateway.retriedIds, ['sms-failed-1']);
        expect(find.text('Nguy cơ lừa đảo'), findsOneWidget);
      },
    );

    testWidgets(
      '4b. Tier 1 VISOBERT reasonsJson metadata maps are stripped from evidence, resolvedHighlights, and SmsAnalysisDetailScreen',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final item = AnalyzedSmsItem.fromMap({
          'id': 'sms-tier1-visobert',
          'source': 'SMS',
          'canonicalSender': '0782513469',
          'rawSender': '+84782513469',
          'body': 'Chúc mừng bạn trúng thưởng, bấm link nhận quà ngay.',
          'receivedAtMs': now,
          'status': 'COMPLETED',
          'verdict': 'SCAM_RISK',
          'riskScore': 94,
          'tierExecuted': 1,
          'decidedByStage': 'VISOBERT',
          'summary': 'Tin nhắn có dấu hiệu lừa đảo.',
          'reasonsJson': jsonEncode([
            {'code': 'AI_VERDICT', 'sourceStage': 'VISOBERT', 'detail': null},
            {
              'code': 'AI_SCAN_ID',
              'sourceStage': 'VISOBERT',
              'detail': 'SC-20261213-3E7D31',
            },
          ]),
        });

        expect(item.evidence, isEmpty);
        expect(item.resolvedHighlights, isEmpty);

        const directTechnicalItem = AnalyzedSmsItem(
          id: 'sms-direct-tech',
          canonicalSender: '0782513469',
          rawSender: '0782513469',
          body: 'Vui lòng chuyển khoản ngay.',
          receivedAtMs: 1700000000000,
          status: SmsAnalysisStatus.completed,
          verdict: 'SCAM_RISK',
          evidence: [
            '{code: AI_VERDICT, sourceStage: VISOBERT, detail: null}',
            'AI_VERDICT',
            'AI_SCAN_ID',
            'SC-20261213-3E7D31',
            'VISOBERT',
            '[REDACTED]',
            'chuyển khoản ngay',
          ],
        );
        expect(
          directTechnicalItem.resolvedHighlights.map((h) => h.phrase).toList(),
          ['chuyển khoản ngay'],
        );

        final smsGateway = _FakeSmsAnalysisGateway(messages: [item]);
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisDetailScreen(
              initialRecord: item,
              gateway: smsGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Từ khóa nhạy cảm'), findsNothing);
        expect(find.textContaining('{code: AI_VERDICT'), findsNothing);
        expect(find.textContaining('AI_SCAN_ID'), findsNothing);
        expect(find.textContaining('Dấu hiệu dẫn dụ tâm lý'), findsNothing);
      },
    );

    testWidgets(
      '5. Settings sheet renders 3-app messaging card with collapsed Zalo whitelist dropdown and persists edits after collapsing',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: const [
            WatchedSmsSenderSummary(canonicalSender: '1899', rawSender: '1899'),
          ],
          smsEnabled: true,
          zaloEnabled: false,
          zaloWhitelist: const ['Gia đình'],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(permGateway.openListenerSettingsCalls, 0);

        await tester.tap(find.byKey(const Key('sms_analysis_settings_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('sms_watcher_settings_sheet')),
          findsOneWidget,
        );
        expect(find.text('Ứng dụng nhắn tin được theo dõi'), findsOneWidget);
        expect(find.text('Zalo'), findsOneWidget);
        expect(find.text('Messenger'), findsOneWidget);
        expect(find.text('WhatsApp'), findsOneWidget);
        expect(find.text('Sắp ra mắt'), findsNWidgets(2));

        final messengerSwitch = tester.widget<Switch>(
          find.byKey(const Key('sms_settings_messenger_switch')),
        );
        expect(messengerSwitch.value, isFalse);
        expect(messengerSwitch.onChanged, isNull);

        final whatsappSwitch = tester.widget<Switch>(
          find.byKey(const Key('sms_settings_whatsapp_switch')),
        );
        expect(whatsappSwitch.value, isFalse);
        expect(whatsappSwitch.onChanged, isNull);

        expect(
          find.byKey(const Key('sms_settings_zalo_whitelist_field')),
          findsNothing,
        );

        final zaloSwitch = find.byKey(
          const Key('sms_settings_zalo_enabled_switch'),
        );
        await tester.ensureVisible(zaloSwitch);
        await tester.tap(zaloSwitch);
        await tester.pumpAndSettle();

        final openListenerButton = find.byKey(
          const Key('sms_settings_open_listener_button'),
        );
        await tester.ensureVisible(openListenerButton);
        await tester.tap(openListenerButton);
        await tester.pumpAndSettle();
        expect(permGateway.openListenerSettingsCalls, 1);

        final gearButton = find.byKey(
          const Key('sms_settings_zalo_gear_button'),
        );
        await tester.ensureVisible(gearButton);
        await tester.tap(gearButton);
        await tester.pumpAndSettle();

        final whitelistField = find.byKey(
          const Key('sms_settings_zalo_whitelist_field'),
        );
        expect(whitelistField, findsOneWidget);

        expect(find.byKey(const Key('sms_settings_save_button')), findsNothing);

        await tester.enterText(whitelistField, 'Gia đình, Mẹ, Công ty');
        await tester.pumpAndSettle();
        expect(find.text('Đang bỏ qua 3 mục'), findsOneWidget);

        await tester.tap(gearButton);
        await tester.pumpAndSettle();
        expect(whitelistField, findsNothing);

        // Editing whitelist and dismissing the sheet directly also auto-saves on close.
        await tester.tap(gearButton);
        await tester.pumpAndSettle();
        await tester.enterText(whitelistField, 'Gia đình, Mẹ, Công ty, Sếp');
        await tester.pumpAndSettle();
        Navigator.of(
          tester.element(find.byKey(const Key('sms_watcher_settings_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        expect(smsGateway.saveSettingsCalls, isNotEmpty);
        final saved = smsGateway.saveSettingsCalls.last;
        expect(saved.smsEnabled, isTrue);
        expect(saved.zaloEnabled, isTrue);
        expect(saved.zaloWhitelist, ['Gia đình', 'Mẹ', 'Công ty', 'Sếp']);
      },
    );

    testWidgets('Tabs switch immediately without blocking on verifySession', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final unexpectedVerify = Completer<void>();
      final repo = _FakeAuthRepository()..checks.add(unexpectedVerify);
      final auth = AuthState(authRepository: repo)
        ..setAuthenticatedSession(
          const AuthSession(accessToken: 'jwt-member', user: registeredUser),
        );
      final status = Completer<void>();
      final gateway = _FakeSmsAnalysisGateway()..pendingStatus = status;
      addTearDown(gateway.dispose);
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: auth,
          child: Provider<SmsAnalysisGateway>.value(
            value: gateway,
            child: const MaterialApp(
              home: Scaffold(
                bottomNavigationBar: ScamShieldNavigation(
                  selected: ScamShieldTab.check,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(
        find.descendant(
          of: find.byType(ScamShieldNavigation),
          matching: find.text('Báo cáo'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ScamShieldNavigation>(find.byType(ScamShieldNavigation))
            .selected,
        ScamShieldTab.report,
      );
      expect(find.byType(TabSkeleton), findsNothing);
      expect(repo.checks, hasLength(1));

      await tester.tap(
        find.descendant(
          of: find.byType(ScamShieldNavigation),
          matching: find.text('Tin nhắn'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(
        tester
            .widget<ScamShieldNavigation>(find.byType(ScamShieldNavigation))
            .selected,
        ScamShieldTab.smsAnalysis,
      );
      expect(find.byType(SmsAnalysisScreen), findsOneWidget);
      expect(find.byType(TabSkeleton), findsOneWidget);
      expect(repo.checks, hasLength(1));

      status.complete();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final fade = find
          .descendant(
            of: find.byType(TabContentReveal),
            matching: find.byType(Opacity),
          )
          .first;
      expect(tester.widget<Opacity>(fade).opacity, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(tester.widget<Opacity>(fade).opacity, 1);
      expect(find.byType(TabSkeleton), findsNothing);
      expect(find.byType(SmsAnalysisScreen), findsOneWidget);
    });

    testWidgets(
      '6. Navigation shows Tin nhắn tab instead of Khiếu nại, GuestMenu opens SubmitDisputeScreen, and ScamShieldApp handles auth sync + SMS deep-link',
      (tester) async {
        final authRepo = _FakeAuthRepository(
          restoredSession: const AuthSession(
            accessToken: 'jwt-member',
            user: registeredUser,
          ),
        );
        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: const [
            WatchedSmsSenderSummary(canonicalSender: '1899', rawSender: '1899'),
          ],
          messages: [
            AnalyzedSmsItem(
              id: 'deep-sms-1',
              canonicalSender: '1899',
              rawSender: '1899',
              body: 'Cảnh báo tin nhắn lừa đảo từ thông báo.',
              receivedAtMs: DateTime.now().millisecondsSinceEpoch,
              status: SmsAnalysisStatus.completed,
              verdict: 'SCAM_RISK',
              riskScore: 92,
            ),
          ],
        );
        final callGateway = _StubCallGateway();
        final permGateway = _FakePermissionGateway();
        addTearDown(() {
          smsGateway.dispose();
          callGateway.dispose();
        });

        await tester.pumpWidget(
          ScamShieldApp(
            authRepository: authRepo,
            userQuotaRepository: _StubUserQuotaRepository(),
            disputeRepository: _stubDisputeRepository(),
            callAnalysisGateway: callGateway,
            smsAnalysisGateway: smsGateway,
            permissionGateway: permGateway,
          ),
        );
        await tester.pumpAndSettle();

        expect(smsGateway.activeAccountCalls, contains('user:7'));
        expect(
          smsGateway.authTokenCalls.any((c) => c.token == 'jwt-member'),
          isTrue,
        );

        expect(find.text('Tin nhắn'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ScamShieldNavigation),
            matching: find.text('Khiếu nại'),
          ),
          findsNothing,
        );
        expect(find.text('Proto P1: SMS & Zalo'), findsNothing);

        await tester.tap(find.text('Tin nhắn'));
        await tester.pumpAndSettle();
        expect(find.byType(SmsAnalysisScreen), findsOneWidget);

        await tester.tap(find.text('Menu'));
        await tester.pumpAndSettle();
        expect(find.byType(GuestMenu), findsOneWidget);
        expect(find.text('Khiếu nại của tôi'), findsOneWidget);

        await tester.tap(find.text('Khiếu nại của tôi'));
        await tester.pumpAndSettle();
        expect(find.byType(SubmitDisputeScreen), findsOneWidget);
        final navBar = tester.widget<ScamShieldNavigation>(
          find.byType(ScamShieldNavigation),
        );
        expect(navBar.selected, ScamShieldTab.menu);

        smsGateway.emitEvent('open_sms_detail:deep-sms-1');
        await tester.pumpAndSettle();
        expect(find.byType(SmsAnalysisDetailScreen), findsOneWidget);
        expect(
          find.text('Cảnh báo tin nhắn lừa đảo từ thông báo.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'ScamShieldNavigation prompts login with SMS message for unauthenticated user',
      (tester) async {
        final authRepo = _FakeAuthRepository();
        final authState = AuthState(authRepository: authRepo);
        addTearDown(authState.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthState>.value(value: authState),
              Provider<AuthRepository>.value(value: authRepo),
              ChangeNotifierProvider<UserQuotaState>(
                create: (_) =>
                    UserQuotaState(quotaRepository: _StubUserQuotaRepository()),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light,
              home: const Scaffold(
                bottomNavigationBar: ScamShieldNavigation(
                  selected: ScamShieldTab.check,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tin nhắn'));
        await tester.pumpAndSettle();

        expect(
          find.text('Vui lòng đăng nhập để sử dụng phân tích SMS lừa đảo.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'ScamShieldApp consumes pendingOpenSmsId on startup and pushes SmsAnalysisDetailScreen',
      (tester) async {
        final authRepo = _FakeAuthRepository(
          restoredSession: const AuthSession(
            accessToken: 'jwt-member',
            user: registeredUser,
          ),
        );
        final smsGateway = _FakeSmsAnalysisGateway(
          pendingOpenSmsId: 'startup-sms-1',
          messages: [
            AnalyzedSmsItem(
              id: 'startup-sms-1',
              canonicalSender: 'MOBIFONE',
              rawSender: 'MobiFone',
              body: 'Tin nhắn mở trực tiếp từ thông báo khi khởi động.',
              receivedAtMs: DateTime.now().millisecondsSinceEpoch,
              status: SmsAnalysisStatus.completed,
              verdict: 'LOW_RISK',
              riskScore: 10,
            ),
          ],
        );
        final callGateway = _StubCallGateway();
        final permGateway = _FakePermissionGateway();
        addTearDown(() {
          smsGateway.dispose();
          callGateway.dispose();
        });

        await tester.pumpWidget(
          ScamShieldApp(
            authRepository: authRepo,
            userQuotaRepository: _StubUserQuotaRepository(),
            disputeRepository: _stubDisputeRepository(),
            callAnalysisGateway: callGateway,
            smsAnalysisGateway: smsGateway,
            permissionGateway: permGateway,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SmsAnalysisDetailScreen), findsOneWidget);
        expect(
          find.text('Tin nhắn mở trực tiếp từ thông báo khi khởi động.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'SmsAnalysisScreen splits SMS and Ứng dụng khác tabs, hides FAB on Ứng dụng khác, and supports Zalo search, thread, detail, and empty settings CTA',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final smsSummary = WatchedSmsSenderSummary(
          source: 'SMS',
          canonicalSender: '0987654321',
          rawSender: '0987654321',
          messageCount: 1,
          latestMessageId: 'sms-1',
          latestBodyPreview: 'Tin nhắn SMS thường',
          latestReceivedAtMs: nowMs - 60000,
          latestStatus: SmsAnalysisStatus.completed,
          latestVerdict: 'LOW_RISK',
        );
        final zaloSummary = WatchedSmsSenderSummary.fromMap({
          'source': 'ZALO',
          'canonicalSender': 'ZALO:HIẾU SAN',
          'displaySender': 'Hiếu San',
          'rawSender': 'Hiếu San',
          'messageCount': 2,
          'scamCount': 1,
          'latestMessageId': 'zalo-2',
          'latestBody': 'Chuyển tiền gấp vào tài khoản này nhé',
          'latestTimestampMs': nowMs,
          'latestStatus': 'COMPLETED',
          'latestVerdict': 'SCAM_RISK',
        });
        expect(zaloSummary.isZalo, isTrue);
        expect(zaloSummary.displaySender, 'Hiếu San');
        expect(zaloSummary.matchesSearch('zalo'), isTrue);
        expect(zaloSummary.matchesSearch('Hiếu'), isTrue);

        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: [zaloSummary, smsSummary],
          messages: [
            AnalyzedSmsItem(
              id: 'zalo-1',
              source: 'ZALO',
              canonicalSender: 'ZALO:HIẾU SAN',
              rawSender: 'Hiếu San',
              body: 'Chiều nay đi uống cà phê không?',
              receivedAtMs: nowMs - 120000,
              status: SmsAnalysisStatus.completed,
              verdict: 'LOW_RISK',
              riskScore: 8,
            ),
            AnalyzedSmsItem(
              id: 'zalo-2',
              source: 'ZALO',
              canonicalSender: 'ZALO:HIẾU SAN',
              rawSender: 'Hiếu San',
              body: 'Chuyển tiền gấp vào tài khoản này nhé',
              receivedAtMs: nowMs,
              status: SmsAnalysisStatus.completed,
              verdict: 'SCAM_RISK',
              riskScore: 94,
              summary: 'Tin nhắn Zalo có dấu hiệu mạo danh vay tiền.',
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Default SMS tab shows only SMS sender + FAB
        expect(find.byKey(const Key('sms_screen_tab_sms')), findsOneWidget);
        expect(
          find.byKey(const Key('sms_screen_tab_other_apps')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('sms_add_watched_fab')), findsOneWidget);
        expect(find.text('0987 654 321'), findsOneWidget);
        expect(find.text('Hiếu San'), findsNothing);

        // Switch to Ứng dụng khác tab -> hides FAB, shows Zalo sender only
        await tester.tap(find.byKey(const Key('sms_screen_tab_other_apps')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('sms_add_watched_fab')), findsNothing);
        expect(find.text('Hiếu San'), findsOneWidget);
        expect(find.text('0987 654 321'), findsNothing);
        expect(
          find.byKey(const Key('watched_sender_zalo_badge_ZALO:HIẾU SAN')),
          findsOneWidget,
        );

        // Search by "zalo" keeps Zalo sender
        await tester.enterText(
          find.byKey(const Key('sms_analysis_search_field')),
          'zalo',
        );
        await tester.pumpAndSettle();
        expect(find.text('Hiếu San'), findsOneWidget);

        // Open Zalo sender thread
        await tester.tap(
          find.byKey(const Key('watched_sender_row_ZALO:HIẾU SAN')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SmsSenderThreadScreen), findsOneWidget);
        expect(find.byKey(const Key('sms_thread_zalo_badge')), findsOneWidget);
        expect(find.text('Zalo · Tin nhắn đã phân tích'), findsOneWidget);
        expect(find.text('Chiều nay đi uống cà phê không?'), findsOneWidget);
        expect(
          find.text('Chuyển tiền gấp vào tài khoản này nhé'),
          findsOneWidget,
        );

        // Tap Zalo message -> opens detail screen with Zalo title
        await tester.tap(find.byKey(const Key('sms_thread_bubble_zalo-2')));
        await tester.pumpAndSettle();

        expect(find.byType(SmsAnalysisDetailScreen), findsOneWidget);
        expect(find.text('Chi tiết phân tích Zalo'), findsOneWidget);

        // Pop back to thread and verify Zalo delete dialog copy
        await tester.pageBack();
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('sms_thread_unwatch_button')));
        await tester.pumpAndSettle();
        expect(find.text('Xóa lịch sử Zalo này?'), findsOneWidget);
        expect(find.text('Xóa'), findsOneWidget);

        // Confirm delete Zalo history -> returns to empty Ứng dụng khác tab with Mở cài đặt CTA
        await tester.tap(find.text('Xóa'));
        await tester.pumpAndSettle();
        // Clear search query to inspect empty state
        await tester.enterText(
          find.byKey(const Key('sms_analysis_search_field')),
          '',
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Chưa có tin nhắn ứng dụng nào được phân tích'),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('sms_other_apps_open_settings_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_watcher_settings_sheet')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Analyzing SMS and Zalo rows show spinner badge + LinearProgressIndicator and thread bubble shows loading bar',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final analyzingSmsSummary = WatchedSmsSenderSummary(
          source: 'SMS',
          canonicalSender: '0987654321',
          rawSender: '0987654321',
          messageCount: 2,
          latestMessageId: 'sms-live-1',
          latestBodyPreview: 'Tin nhắn SMS đang kiểm tra',
          latestReceivedAtMs: nowMs,
          latestStatus: SmsAnalysisStatus.completed,
          latestVerdict: 'LOW_RISK',
          hasAnalyzing: true,
        );
        expect(analyzingSmsSummary.latestBadge, SmsUiBadge.analyzing);

        final analyzingZaloSummary = WatchedSmsSenderSummary(
          source: 'ZALO',
          canonicalSender: 'ZALO:HIẾU SAN',
          rawSender: 'Hiếu San',
          messageCount: 1,
          latestMessageId: 'zalo-live-1',
          latestBodyPreview: 'Tin nhắn Zalo đang kiểm tra',
          latestReceivedAtMs: nowMs,
          latestStatus: SmsAnalysisStatus.analyzing,
          hasAnalyzing: true,
        );

        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: [analyzingSmsSummary, analyzingZaloSummary],
          messages: [
            AnalyzedSmsItem(
              id: 'zalo-live-1',
              source: 'ZALO',
              canonicalSender: 'ZALO:HIẾU SAN',
              rawSender: 'Hiếu San',
              body: 'Tin nhắn Zalo đang kiểm tra',
              receivedAtMs: nowMs,
              status: SmsAnalysisStatus.analyzing,
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // SMS tab shows Đang phân tích badge + LinearProgressIndicator
        expect(find.text('Đang phân tích'), findsOneWidget);
        expect(
          find.byKey(const Key('watched_sender_analyzing_bar_0987654321')),
          findsOneWidget,
        );

        // Switch to Ứng dụng khác tab -> Zalo row shows Đang phân tích + LinearProgressIndicator
        await tester.tap(find.byKey(const Key('sms_screen_tab_other_apps')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.text('Đang phân tích'), findsOneWidget);
        expect(
          find.byKey(const Key('watched_sender_analyzing_bar_ZALO:HIẾU SAN')),
          findsOneWidget,
        );

        // Open Zalo sender thread -> bubble shows Đang phân tích + LinearProgressIndicator
        await tester.tap(
          find.byKey(const Key('watched_sender_row_ZALO:HIẾU SAN')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byType(SmsSenderThreadScreen), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(SmsSenderThreadScreen),
            matching: find.text('Đang phân tích'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(SmsSenderThreadScreen),
            matching: find.byKey(
              const Key('sms_thread_analyzing_bar_zalo-live-1'),
            ),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Per-tab indicators show analyzing spinner, scam/safe new dots on inactive tab, and clear on tab tap',
      (tester) async {
        final baseMs = 1765000000000;
        final initialSms = WatchedSmsSenderSummary(
          source: 'SMS',
          canonicalSender: '0987654321',
          rawSender: '0987654321',
          messageCount: 1,
          latestMessageId: 'sms-1',
          latestBodyPreview: 'Tin SMS cũ',
          latestReceivedAtMs: baseMs,
          latestStatus: SmsAnalysisStatus.completed,
          latestVerdict: 'LOW_RISK',
        );

        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: [initialSms],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // No indicators initially
        expect(
          find.byKey(const Key('sms_tab_analyzing_indicator_otherApps')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('sms_tab_new_indicator_otherApps')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('sms_tab_new_indicator_sms')),
          findsNothing,
        );

        // 1. While on SMS tab, new Zalo message starts analyzing -> analyzing spinner on otherApps tab
        smsGateway.setWatchedSenders([
          initialSms,
          WatchedSmsSenderSummary(
            source: 'ZALO',
            canonicalSender: 'ZALO:HIẾU SAN',
            rawSender: 'Hiếu San',
            messageCount: 1,
            latestMessageId: 'zalo-1',
            latestBodyPreview: 'Chuyển tiền gấp',
            latestReceivedAtMs: baseMs + 10000,
            latestStatus: SmsAnalysisStatus.analyzing,
            hasAnalyzing: true,
          ),
        ]);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.byKey(const Key('sms_tab_analyzing_indicator_otherApps')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('sms_tab_new_indicator_otherApps')),
          findsNothing,
        );

        // 2. Zalo finishes as SCAM_RISK -> red dot on otherApps tab
        smsGateway.setWatchedSenders([
          initialSms,
          WatchedSmsSenderSummary(
            source: 'ZALO',
            canonicalSender: 'ZALO:HIẾU SAN',
            rawSender: 'Hiếu San',
            messageCount: 1,
            scamCount: 1,
            latestMessageId: 'zalo-1',
            latestBodyPreview: 'Chuyển tiền gấp',
            latestReceivedAtMs: baseMs + 10000,
            latestStatus: SmsAnalysisStatus.completed,
            latestVerdict: 'SCAM_RISK',
            hasAnalyzing: false,
          ),
        ]);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('sms_tab_analyzing_indicator_otherApps')),
          findsNothing,
        );
        final scamDotFinder = find.byKey(
          const Key('sms_tab_new_indicator_otherApps'),
        );
        expect(scamDotFinder, findsOneWidget);
        final scamDot = tester.widget<Container>(scamDotFinder);
        expect((scamDot.decoration as BoxDecoration).color, AppTheme.error);

        // 3. Tapping Ứng dụng khác clears the dot
        await tester.tap(find.byKey(const Key('sms_screen_tab_other_apps')));
        await tester.pumpAndSettle();

        expect(scamDotFinder, findsNothing);

        // 4. While on Ứng dụng khác tab, a new safe SMS arrives -> blue dot on SMS tab
        smsGateway.setWatchedSenders([
          WatchedSmsSenderSummary(
            source: 'SMS',
            canonicalSender: '0987654321',
            rawSender: '0987654321',
            messageCount: 2,
            latestMessageId: 'sms-2',
            latestBodyPreview: 'Tin SMS mới an toàn',
            latestReceivedAtMs: baseMs + 20000,
            latestStatus: SmsAnalysisStatus.completed,
            latestVerdict: 'LOW_RISK',
          ),
          WatchedSmsSenderSummary(
            source: 'ZALO',
            canonicalSender: 'ZALO:HIẾU SAN',
            rawSender: 'Hiếu San',
            messageCount: 1,
            scamCount: 1,
            latestMessageId: 'zalo-1',
            latestBodyPreview: 'Chuyển tiền gấp',
            latestReceivedAtMs: baseMs + 10000,
            latestStatus: SmsAnalysisStatus.completed,
            latestVerdict: 'SCAM_RISK',
          ),
        ]);
        await tester.pumpAndSettle();

        final smsDotFinder = find.byKey(const Key('sms_tab_new_indicator_sms'));
        expect(smsDotFinder, findsOneWidget);
        final smsDot = tester.widget<Container>(smsDotFinder);
        expect((smsDot.decoration as BoxDecoration).color, AppTheme.blue);

        // 5. Tapping SMS clears its dot
        await tester.tap(find.byKey(const Key('sms_screen_tab_sms')));
        await tester.pumpAndSettle();

        expect(smsDotFinder, findsNothing);
      },
    );

    testWidgets(
      'ScamShieldApp waits for session restoration and native SMS account sync before opening SMS detail, and blocks unauthenticated opens',
      (tester) async {
        final restoreCompleter = Completer<AuthSession?>();
        final accountSyncCompleter = Completer<bool>();
        final authRepo = _FakeAuthRepository(
          onRestoreSession: () => restoreCompleter.future,
        );
        final smsGateway = _FakeSmsAnalysisGateway(
          pendingOpenSmsId: 'cold-start-sms-1',
          messages: [
            AnalyzedSmsItem(
              id: 'cold-start-sms-1',
              canonicalSender: 'MOBIFONE',
              rawSender: 'MobiFone',
              body: 'Tin nhắn chờ khôi phục phiên đăng nhập.',
              receivedAtMs: DateTime.now().millisecondsSinceEpoch,
              status: SmsAnalysisStatus.completed,
              verdict: 'SCAM_RISK',
              riskScore: 95,
            ),
          ],
        )..onSetActiveAccount = (_) => accountSyncCompleter.future;
        final callGateway = _StubCallGateway();
        final permGateway = _FakePermissionGateway();
        addTearDown(() {
          smsGateway.dispose();
          callGateway.dispose();
        });

        await tester.pumpWidget(
          ScamShieldApp(
            authRepository: authRepo,
            userQuotaRepository: _StubUserQuotaRepository(),
            disputeRepository: _stubDisputeRepository(),
            callAnalysisGateway: callGateway,
            smsAnalysisGateway: smsGateway,
            permissionGateway: permGateway,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Still restoring session -> getMessageById must NOT be called yet
        expect(smsGateway.getMessageByIdCalls, isEmpty);
        expect(find.byType(SmsAnalysisDetailScreen), findsNothing);

        // Complete session restoration -> waits for setActiveAccount to finish
        restoreCompleter.complete(
          const AuthSession(accessToken: 'jwt-member', user: registeredUser),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(smsGateway.activeAccountCalls, ['user:7']);
        expect(smsGateway.getMessageByIdCalls, isEmpty);

        // Complete native account sync -> opens SMS detail
        accountSyncCompleter.complete(true);
        await tester.pumpAndSettle();

        expect(smsGateway.getMessageByIdCalls, contains('cold-start-sms-1'));
        expect(
          smsGateway.authTokenCalls.any(
            (c) => c.token == 'jwt-member' && c.accountKey == 'user:7',
          ),
          isTrue,
        );
        expect(find.byType(SmsAnalysisDetailScreen), findsOneWidget);

        // Unauthenticated cold-start notification must never call getMessageById
        final guestAuthRepo = _FakeAuthRepository(restoredSession: null);
        final guestSmsGateway = _FakeSmsAnalysisGateway(
          pendingOpenSmsId: 'guest-blocked-sms',
          messages: [
            AnalyzedSmsItem(
              id: 'guest-blocked-sms',
              canonicalSender: 'MOBIFONE',
              rawSender: 'MobiFone',
              body: 'Không được hiển thị khi chưa đăng nhập.',
              receivedAtMs: DateTime.now().millisecondsSinceEpoch,
              status: SmsAnalysisStatus.completed,
              verdict: 'SCAM_RISK',
              riskScore: 90,
            ),
          ],
        );
        addTearDown(guestSmsGateway.dispose);

        await tester.pumpWidget(
          ScamShieldApp(
            key: const ValueKey('guest_cold_start_app'),
            authRepository: guestAuthRepo,
            userQuotaRepository: _StubUserQuotaRepository(),
            disputeRepository: _stubDisputeRepository(),
            callAnalysisGateway: callGateway,
            smsAnalysisGateway: guestSmsGateway,
            permissionGateway: permGateway,
          ),
        );
        await tester.pumpAndSettle();

        expect(guestSmsGateway.getMessageByIdCalls, isEmpty);
        expect(find.byType(SmsAnalysisDetailScreen), findsNothing);
      },
    );

    testWidgets(
      'Failed native SMS account and token sync is not cached and retries on next trigger',
      (tester) async {
        var accountAttempts = 0;
        var tokenAttempts = 0;
        final authRepo = _FakeAuthRepository(
          restoredSession: const AuthSession(
            accessToken: 'jwt-member',
            user: registeredUser,
          ),
        );
        final smsGateway =
            _FakeSmsAnalysisGateway(
                messages: [
                  AnalyzedSmsItem(
                    id: 'retry-sync-sms',
                    canonicalSender: 'VPBANK',
                    rawSender: 'VPBank',
                    body: 'Mở chi tiết sau khi đồng bộ lại thành công.',
                    receivedAtMs: DateTime.now().millisecondsSinceEpoch,
                    status: SmsAnalysisStatus.completed,
                    verdict: 'LOW_RISK',
                    riskScore: 5,
                  ),
                ],
              )
              ..onSetActiveAccount = (_) async {
                accountAttempts += 1;
                return accountAttempts >= 2;
              }
              ..onSetAuthToken = (_, _, _) async {
                tokenAttempts += 1;
                return tokenAttempts >= 2;
              };
        final callGateway = _StubCallGateway();
        final permGateway = _FakePermissionGateway();
        addTearDown(() {
          smsGateway.dispose();
          callGateway.dispose();
        });

        await tester.pumpWidget(
          ScamShieldApp(
            authRepository: authRepo,
            userQuotaRepository: _StubUserQuotaRepository(),
            disputeRepository: _stubDisputeRepository(),
            callAnalysisGateway: callGateway,
            smsAnalysisGateway: smsGateway,
            permissionGateway: permGateway,
          ),
        );
        await tester.pumpAndSettle();

        // First attempt failed -> not cached
        expect(accountAttempts, 1);
        expect(tokenAttempts, 1);

        // Triggering open_sms_detail retries unsynced account & token and succeeds
        smsGateway.emitEvent('open_sms_detail:retry-sync-sms');
        await tester.pumpAndSettle();

        expect(accountAttempts, 2);
        expect(tokenAttempts, 2);
        expect(smsGateway.getMessageByIdCalls, contains('retry-sync-sms'));
        expect(find.byType(SmsAnalysisDetailScreen), findsOneWidget);
      },
    );

    testWidgets(
      'SMS unwatch confirmation dialogs disclose history retention across sheet, screen, and thread',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final watched = WatchedSmsSenderSummary(
          canonicalSender: '0987654321',
          rawSender: '0987654321',
          contactName: 'Anh Nam',
          messageCount: 1,
          latestMessageId: 'sms-del-1',
          latestBodyPreview: 'Tin nhắn mẫu',
          latestReceivedAtMs: nowMs,
          latestStatus: SmsAnalysisStatus.completed,
          latestVerdict: 'LOW_RISK',
        );
        final recent = RecentSmsSenderItem(
          canonicalSender: '0987654321',
          rawSender: '0987654321',
          contactName: 'Anh Nam',
          latestTimestampMs: nowMs,
          messageCount: 2,
        );
        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: [watched],
          recentResult: RecentSmsSenderListResult(
            smsPermissionGranted: true,
            items: [recent],
          ),
          messages: [
            AnalyzedSmsItem(
              id: 'sms-del-1',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              body: 'Tin nhắn mẫu',
              receivedAtMs: nowMs,
              status: SmsAnalysisStatus.completed,
              verdict: 'LOW_RISK',
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. AddWatchedSmsSenderSheet single unwatch dialog discloses history deletion
        await tester.tap(find.byKey(const Key('sms_add_watched_fab')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('recent_sms_unwatch_button_0987654321')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('giữ lịch sử phân tích'), findsOneWidget);
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();

        // 2. AddWatchedSmsSenderSheet batch unwatch dialog discloses history deletion
        await tester.longPress(
          find.byKey(const Key('recent_sms_row_0987654321')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('add_watched_sms_submit_button')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('giữ lịch sử phân tích'), findsOneWidget);
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();

        // Close sheet
        await tester.tap(find.byKey(const Key('add_watched_sms_close_button')));
        await tester.pumpAndSettle();

        // 3. SmsAnalysisScreen swipe-right unwatches immediately with Undo SnackBar (no dialog)
        await tester.drag(
          find.byKey(const Key('watched_sender_row_0987654321')),
          const Offset(500, 0),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('Hoàn tác'), findsOneWidget);
        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_0987654321')),
          findsOneWidget,
        );
        await tester.tap(find.text('Hoàn tác'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_0987654321')),
          findsNothing,
        );
        expect(smsGateway.removedSenders, isEmpty);

        // 4. SmsSenderThreadScreen unwatch dialog discloses history deletion
        await tester.tap(
          find.byKey(const Key('watched_sender_row_0987654321')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sms_thread_unwatch_button')));
        await tester.pumpAndSettle();
        expect(find.textContaining('giữ lịch sử phân tích'), findsOneWidget);
      },
    );

    test(
      'SmsNotificationInterval.fromMinutes maps all intervals and defaults invalid input to all',
      () {
        expect(
          SmsNotificationInterval.fromMinutes(0),
          SmsNotificationInterval.all,
        );
        expect(
          SmsNotificationInterval.fromMinutes(60),
          SmsNotificationInterval.oneHour,
        );
        expect(
          SmsNotificationInterval.fromMinutes(240),
          SmsNotificationInterval.fourHours,
        );
        expect(
          SmsNotificationInterval.fromMinutes(480),
          SmsNotificationInterval.eightHours,
        );
        expect(
          SmsNotificationInterval.fromMinutes(1440),
          SmsNotificationInterval.oneDay,
        );
        expect(
          SmsNotificationInterval.fromMinutes('240'),
          SmsNotificationInterval.fourHours,
        );
        expect(
          SmsNotificationInterval.fromMinutes(123),
          SmsNotificationInterval.all,
        );
        expect(
          SmsNotificationInterval.fromMinutes(null),
          SmsNotificationInterval.all,
        );
        expect(SmsNotificationInterval.all.isDigest, isFalse);
        expect(SmsNotificationInterval.oneHour.isDigest, isTrue);

        const empty = SmsAnalysisSnapshot.empty();
        expect(empty.autoUnwatchOnScam, isFalse);
        expect(empty.notificationInterval, SmsNotificationInterval.all);

        final parsed = SmsAnalysisSnapshot.fromMap(const {
          'autoUnwatchOnScam': true,
          'notificationIntervalMinutes': 480,
        });
        expect(parsed.autoUnwatchOnScam, isTrue);
        expect(parsed.notificationInterval, SmsNotificationInterval.eightHours);
      },
    );

    test(
      'MethodChannelSmsAnalysisGateway forwards new settings, openNativeSmsBlock, and consumePendingOpenSmsAnalysis',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const channel = MethodChannel('scamshield/sms_analysis');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final recordedCalls = <MethodCall>[];

        messenger.setMockMethodCallHandler(channel, (call) async {
          recordedCalls.add(call);
          return switch (call.method) {
            'saveSettings' => true,
            'openNativeSmsBlock' => true,
            'consumePendingOpenSmsAnalysis' => true,
            _ => null,
          };
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        const gateway = MethodChannelSmsAnalysisGateway();
        expect(
          await gateway.saveSettings(
            smsEnabled: true,
            zaloEnabled: false,
            zaloWhitelist: const [],
            autoUnwatchOnScam: true,
            notificationIntervalMinutes: 240,
          ),
          isTrue,
        );
        expect(await gateway.openNativeSmsBlock('0987654321'), isTrue);
        expect(await gateway.consumePendingOpenSmsAnalysis(), isTrue);

        expect(recordedCalls[0].method, 'saveSettings');
        expect(recordedCalls[0].arguments, {
          'smsEnabled': true,
          'zaloEnabled': false,
          'zaloWhitelist': const <String>[],
          'autoUnwatchOnScam': true,
          'notificationIntervalMinutes': 240,
        });
        expect(recordedCalls[1].method, 'openNativeSmsBlock');
        expect(recordedCalls[1].arguments, {'sender': '0987654321'});
        expect(recordedCalls[2].method, 'consumePendingOpenSmsAnalysis');

        // MissingPluginException fallback returns false cleanly.
        messenger.setMockMethodCallHandler(channel, null);
        expect(await gateway.openNativeSmsBlock('0987654321'), isFalse);
        expect(await gateway.consumePendingOpenSmsAnalysis(), isFalse);
      },
    );

    testWidgets(
      'SmsNotificationIntervalPicker supports wheel tap, keyboard navigation, Escape cancel, and disabled state',
      (tester) async {
        var current = SmsNotificationInterval.all;
        var enabled = true;
        final committed = <SmsNotificationInterval>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Center(
                child: StatefulBuilder(
                  builder: (context, setState) => SmsNotificationIntervalPicker(
                    value: current,
                    enabled: enabled,
                    onChanged: (next) {
                      committed.add(next);
                      setState(() => current = next);
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.text('Tất cả'), findsOneWidget);

        // Tap trigger -> popover opens -> tap '4 giờ' -> tap again to commit.
        await tester.tap(
          find.byKey(const Key('sms_notification_interval_picker_trigger')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_notification_interval_picker_popover')),
          findsOneWidget,
        );

        final fourHours = find.descendant(
          of: find.byKey(const Key('sms_notification_interval_wheel')),
          matching: find.text('4 giờ'),
        );
        await tester.tap(fourHours);
        await tester.pumpAndSettle();
        await tester.tap(fourHours);
        await tester.pumpAndSettle();

        expect(committed, [SmsNotificationInterval.fourHours]);
        expect(
          find.byKey(const Key('sms_notification_interval_picker_popover')),
          findsNothing,
        );

        // Keyboard open, arrow down to '8 giờ', Enter commit.
        await tester.tap(
          find.byKey(const Key('sms_notification_interval_picker_trigger')),
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(committed, [
          SmsNotificationInterval.fourHours,
          SmsNotificationInterval.eightHours,
        ]);

        // Keyboard arrow down then Escape cancels without committing.
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(committed, [
          SmsNotificationInterval.fourHours,
          SmsNotificationInterval.eightHours,
        ]);

        // Disabled picker does not open.
        enabled = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Center(
                child: SmsNotificationIntervalPicker(
                  value: current,
                  enabled: false,
                  onChanged: committed.add,
                ),
              ),
            ),
          ),
        );
        await tester.tap(
          find.byKey(const Key('sms_notification_interval_picker_trigger')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_notification_interval_picker_popover')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'SmsWatcherSettingsSheet updates interval via wheel, toggles auto-unwatch, and persists both values',
      (tester) async {
        final smsGateway = _FakeSmsAnalysisGateway(
          watchedSenders: const [
            WatchedSmsSenderSummary(canonicalSender: '1899', rawSender: '1899'),
          ],
          autoUnwatchOnScam: false,
          notificationInterval: SmsNotificationInterval.all,
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(smsGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: smsGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('sms_analysis_settings_button')));
        await tester.pumpAndSettle();

        expect(find.text('Tần suất thông báo'), findsOneWidget);
        expect(
          find.text('Thông báo ngay mỗi khi phân tích xong tin nhắn.'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('sms_notification_interval_value')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('sms_notification_interval_value')),
              )
              .data,
          'Tất cả',
        );

        // Pick '4 giờ' via wheel popover.
        await tester.tap(
          find.byKey(const Key('sms_notification_interval_picker_trigger')),
        );
        await tester.pumpAndSettle();
        final fourHours = find.descendant(
          of: find.byKey(const Key('sms_notification_interval_wheel')),
          matching: find.text('4 giờ'),
        );
        await tester.tap(fourHours);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('sms_notification_interval_backdrop')),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(
                find.byKey(const Key('sms_notification_interval_value')),
              )
              .data,
          '4 giờ',
        );
        expect(
          find.text(
            'Im lặng trong suốt 4 giờ, sau đó gửi 1 thông báo tổng hợp nếu có tin nhắn mới.',
          ),
          findsOneWidget,
        );

        // Toggle auto-unwatch switch ON -> auto-saves without a save button.
        expect(find.byKey(const Key('sms_settings_save_button')), findsNothing);
        final autoUnwatchSwitch = find.byKey(
          const Key('sms_settings_auto_unwatch_switch'),
        );
        await tester.ensureVisible(autoUnwatchSwitch);
        await tester.tap(autoUnwatchSwitch);
        await tester.pumpAndSettle();

        Navigator.of(
          tester.element(find.byKey(const Key('sms_watcher_settings_sheet'))),
        ).pop();
        await tester.pumpAndSettle();

        expect(smsGateway.saveSettingsCalls, hasLength(2));
        final saved = smsGateway.saveSettingsCalls.last;
        expect(saved.autoUnwatchOnScam, isTrue);
        expect(saved.notificationIntervalMinutes, 240);
      },
    );

    testWidgets(
      'SmsSenderThreadScreen and SmsAnalysisDetailScreen show native SMS block button only for SMS scam-risk and handle fallback snackbar',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final scamSms = AnalyzedSmsItem(
          id: 'scam-sms-1',
          source: 'SMS',
          canonicalSender: '0987654321',
          rawSender: '0987654321',
          contactName: 'Anh Nam',
          body: 'Tài khoản bị khóa, bấm link để xác minh ngay.',
          receivedAtMs: now,
          status: SmsAnalysisStatus.completed,
          verdict: 'SCAM_RISK',
          riskScore: 95,
        );
        final safeSms = AnalyzedSmsItem(
          id: 'safe-sms-1',
          source: 'SMS',
          canonicalSender: '0911222333',
          rawSender: '0911222333',
          body: 'Chào bạn, tối nay đi ăn nhé.',
          receivedAtMs: now,
          status: SmsAnalysisStatus.completed,
          verdict: 'LOW_RISK',
          riskScore: 5,
        );
        final scamZalo = AnalyzedSmsItem(
          id: 'scam-zalo-1',
          source: 'ZALO',
          canonicalSender: 'ZALO:NGUYEN_A',
          rawSender: 'ZALO:Nguyễn A',
          body: 'Chuyển gấp 5 triệu vào tài khoản này nhé.',
          receivedAtMs: now,
          status: SmsAnalysisStatus.completed,
          verdict: 'SCAM_RISK',
          riskScore: 92,
        );

        // 1. SMS scam-risk thread shows button and calls openNativeSmsBlock(rawSender).
        final scamGateway = _FakeSmsAnalysisGateway(
          messages: [scamSms],
          openNativeSmsBlockResult: true,
        );
        addTearDown(scamGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsSenderThreadScreen(
              sender: const WatchedSmsSenderSummary(
                source: 'SMS',
                canonicalSender: '0987654321',
                rawSender: '0987654321',
                contactName: 'Anh Nam',
              ),
              gateway: scamGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final threadBlockBtn = find.byKey(
          const Key('sms_thread_native_block_button'),
        );
        expect(threadBlockBtn, findsOneWidget);
        expect(find.text('Chặn trên điện thoại'), findsOneWidget);
        await tester.tap(threadBlockBtn);
        await tester.pumpAndSettle();
        expect(scamGateway.openNativeSmsBlockCalls, ['0987654321']);

        // 2. SMS scam-risk detail shows button and shows Vietnamese snackbar when unavailable.
        final unavailableGateway = _FakeSmsAnalysisGateway(
          messages: [scamSms],
          openNativeSmsBlockResult: false,
        );
        addTearDown(unavailableGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisDetailScreen(
              initialRecord: scamSms,
              gateway: unavailableGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final detailBlockBtn = find.byKey(
          const Key('sms_detail_native_block_button'),
        );
        expect(detailBlockBtn, findsOneWidget);
        await tester.tap(detailBlockBtn);
        await tester.pumpAndSettle();
        expect(unavailableGateway.openNativeSmsBlockCalls, ['0987654321']);
        expect(find.text(kSmsNativeBlockUnavailableMessage), findsOneWidget);

        // 3. Safe SMS thread & detail MUST NOT show native block button.
        final safeGateway = _FakeSmsAnalysisGateway(messages: [safeSms]);
        addTearDown(safeGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsSenderThreadScreen(
              sender: const WatchedSmsSenderSummary(
                source: 'SMS',
                canonicalSender: '0911222333',
                rawSender: '0911222333',
              ),
              gateway: safeGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_thread_native_block_button')),
          findsNothing,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisDetailScreen(
              initialRecord: safeSms,
              gateway: safeGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_detail_native_block_button')),
          findsNothing,
        );

        // 4. Zalo scam-risk thread & detail MUST NOT show native block button.
        final zaloGateway = _FakeSmsAnalysisGateway(messages: [scamZalo]);
        addTearDown(zaloGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsSenderThreadScreen(
              sender: const WatchedSmsSenderSummary(
                source: 'ZALO',
                canonicalSender: 'ZALO:NGUYEN_A',
                rawSender: 'ZALO:Nguyễn A',
              ),
              gateway: zaloGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_thread_native_block_button')),
          findsNothing,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisDetailScreen(
              initialRecord: scamZalo,
              gateway: zaloGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_detail_native_block_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'ScamShieldApp opens SmsAnalysisScreen on pending digest flag and live open_sms_analysis event when authenticated',
      (tester) async {
        final authRepo = _FakeAuthRepository(
          restoredSession: const AuthSession(
            accessToken: 'jwt-member',
            user: registeredUser,
          ),
        );
        final smsGateway = _FakeSmsAnalysisGateway(
          pendingOpenSmsAnalysis: true,
          watchedSenders: const [
            WatchedSmsSenderSummary(canonicalSender: '1899', rawSender: '1899'),
          ],
        );
        final callGateway = _StubCallGateway();
        final permGateway = _FakePermissionGateway();
        addTearDown(() {
          smsGateway.dispose();
          callGateway.dispose();
        });

        await tester.pumpWidget(
          ScamShieldApp(
            authRepository: authRepo,
            userQuotaRepository: _StubUserQuotaRepository(),
            disputeRepository: _stubDisputeRepository(),
            callAnalysisGateway: callGateway,
            smsAnalysisGateway: smsGateway,
            permissionGateway: permGateway,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SmsAnalysisScreen), findsOneWidget);

        // Pop back to HomeScreen, then emit live 'open_sms_analysis' event.
        await tester.tap(find.text('Kiểm tra'));
        await tester.pumpAndSettle();
        expect(find.byType(SmsAnalysisScreen), findsNothing);

        smsGateway.emitEvent('open_sms_analysis');
        await tester.pumpAndSettle();
        expect(find.byType(SmsAnalysisScreen), findsOneWidget);

        // Unauthenticated users must not be routed to SmsAnalysisScreen.
        final guestAuthRepo = _FakeAuthRepository(restoredSession: null);
        final guestSmsGateway = _FakeSmsAnalysisGateway(
          pendingOpenSmsAnalysis: true,
        );
        addTearDown(guestSmsGateway.dispose);

        await tester.pumpWidget(
          ScamShieldApp(
            key: const ValueKey('guest_digest_app'),
            authRepository: guestAuthRepo,
            userQuotaRepository: _StubUserQuotaRepository(),
            disputeRepository: _stubDisputeRepository(),
            callAnalysisGateway: callGateway,
            smsAnalysisGateway: guestSmsGateway,
            permissionGateway: permGateway,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SmsAnalysisScreen), findsNothing);
      },
    );

    testWidgets(
      'SmsAnalysisScreen renders Đã bỏ theo dõi badge only for unwatched SMS senders',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: [
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              contactName: 'Kẻ lừa đảo',
              isWatched: false,
              messageCount: 1,
              scamCount: 1,
              latestReceivedAtMs: now,
              latestBodyPreview: 'Chuyển gấp 5 triệu vào tài khoản này.',
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'SCAM_RISK',
            ),
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: '0911222333',
              rawSender: '0911222333',
              isWatched: true,
              messageCount: 1,
              latestReceivedAtMs: now - 1000,
              latestBodyPreview: 'Tin nhắn đang theo dõi bình thường.',
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'LOW_RISK',
            ),
            WatchedSmsSenderSummary(
              source: 'ZALO',
              canonicalSender: 'ZALO:NGUYEN_A',
              rawSender: 'ZALO:Nguyễn A',
              isWatched: false,
              messageCount: 1,
              scamCount: 1,
              latestReceivedAtMs: now - 2000,
              latestBodyPreview: 'Tin nhắn Zalo cảnh báo lừa đảo.',
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'SCAM_RISK',
            ),
          ],
        );
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(gateway: gateway),
          ),
        );
        await tester.pumpAndSettle();

        final unwatchedBadge = find.byKey(
          const Key('watched_sender_unwatched_badge_0987654321'),
        );
        expect(unwatchedBadge, findsOneWidget);
        expect(
          find.descendant(
            of: unwatchedBadge,
            matching: find.text('Đã bỏ theo dõi'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: unwatchedBadge,
            matching: find.byIcon(Icons.notifications_off_outlined),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_0911222333')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('sms_screen_tab_other_apps')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_ZALO:NGUYEN_A')),
          findsNothing,
        );
      },
    );

    test(
      'MethodChannelSmsAnalysisGateway forwards deleteMessagesForSender and falls back on MissingPluginException',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const channel = MethodChannel('scamshield/sms_analysis');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final recordedCalls = <MethodCall>[];

        messenger.setMockMethodCallHandler(channel, (call) async {
          recordedCalls.add(call);
          return switch (call.method) {
            'deleteMessagesForSender' => true,
            _ => null,
          };
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        const gateway = MethodChannelSmsAnalysisGateway();
        expect(await gateway.deleteMessagesForSender('0987654321'), isTrue);
        expect(
          await gateway.deleteMessagesForSender(
            '0987654321',
            maxReceivedAtMs: 123456,
          ),
          isTrue,
        );
        expect(recordedCalls.length, 2);
        expect(recordedCalls[0].method, 'deleteMessagesForSender');
        expect(recordedCalls[0].arguments, {'canonicalSender': '0987654321'});
        expect(recordedCalls[1].method, 'deleteMessagesForSender');
        expect(recordedCalls[1].arguments, {
          'canonicalSender': '0987654321',
          'maxReceivedAtMs': 123456,
        });

        messenger.setMockMethodCallHandler(channel, null);
        expect(await gateway.deleteMessagesForSender('0987654321'), isFalse);
      },
    );

    testWidgets(
      'SmsAnalysisScreen two-way swipe: watched SMS with messages supports swipe-right unwatch with 10s Undo and commit',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: [
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              contactName: 'Anh Nam',
              isWatched: true,
              messageCount: 2,
              scamCount: 1,
              latestMessageId: 'sms-1',
              latestBodyPreview: 'Bạn đã trúng thưởng 100 triệu.',
              latestReceivedAtMs: now,
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'SCAM_RISK',
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: gateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dismissibleFinder = find.byKey(
          const ValueKey('watched_sender_dismiss_0987654321'),
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.horizontal,
        );

        // Swipe RIGHT -> unwatches immediately without confirmation dialog, keeps row with badge.
        await tester.drag(dismissibleFinder, const Offset(500, 0));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.byKey(const Key('watched_sender_row_0987654321')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_0987654321')),
          findsOneWidget,
        );
        expect(find.text('Đã bỏ theo dõi Anh Nam.'), findsOneWidget);
        expect(find.text('Hoàn tác'), findsOneWidget);
        expect(gateway.removedSenders, isEmpty);
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.endToStart,
        );

        // Tapping Hoàn tác restores watched state without calling gateway.
        await tester.tap(find.text('Hoàn tác'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_0987654321')),
          findsNothing,
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.horizontal,
        );
        await tester.pump(const Duration(seconds: 11));
        await tester.pumpAndSettle();
        expect(gateway.removedSenders, isEmpty);
        expect(gateway.deletedMessageSenders, isEmpty);

        // Swipe RIGHT again and let the 10s timer expire -> commits removeWatchedSender.
        await tester.drag(dismissibleFinder, const Offset(500, 0));
        await tester.pumpAndSettle();
        expect(gateway.removedSenders, isEmpty);

        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();

        expect(gateway.removedSenders, ['0987654321']);
        expect(gateway.deletedMessageSenders, isEmpty);
        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_0987654321')),
          findsOneWidget,
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.endToStart,
        );
      },
    );

    testWidgets(
      'SmsAnalysisScreen two-way swipe: watched SMS with messages supports swipe-left clear history with 10s Undo and commit',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: [
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              contactName: 'Anh Nam',
              isWatched: true,
              messageCount: 2,
              scamCount: 1,
              latestMessageId: 'sms-1',
              latestBodyPreview: 'Tin nhắn lừa đảo cần xóa.',
              latestReceivedAtMs: now,
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'SCAM_RISK',
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: gateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dismissibleFinder = find.byKey(
          const ValueKey('watched_sender_dismiss_0987654321'),
        );

        // Swipe LEFT -> clears history optimistically, keeps sender watched with 0 messages.
        await tester.drag(dismissibleFinder, const Offset(-500, 0));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.byKey(const Key('watched_sender_row_0987654321')),
          findsOneWidget,
        );
        expect(
          find.text('Chưa có tin nhắn mới từ khi theo dõi'),
          findsOneWidget,
        );
        expect(find.text('Tin nhắn lừa đảo cần xóa.'), findsNothing);
        expect(find.text('2 tin'), findsNothing);
        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_0987654321')),
          findsNothing,
        );
        expect(
          find.text('Đã xóa lịch sử phân tích của Anh Nam.'),
          findsOneWidget,
        );
        expect(find.text('Hoàn tác'), findsOneWidget);
        expect(gateway.deletedMessageSenders, isEmpty);
        expect(gateway.removedSenders, isEmpty);
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.startToEnd,
        );

        // Tapping Hoàn tác restores messages and horizontal swipe without calling gateway.
        await tester.tap(find.text('Hoàn tác'));
        await tester.pumpAndSettle();

        expect(find.text('Tin nhắn lừa đảo cần xóa.'), findsOneWidget);
        expect(find.text('2 tin'), findsOneWidget);
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.horizontal,
        );
        await tester.pump(const Duration(seconds: 11));
        await tester.pumpAndSettle();
        expect(gateway.deletedMessageSenders, isEmpty);
        expect(gateway.removedSenders, isEmpty);

        // Swipe LEFT again and let 10s expire -> calls deleteMessagesForSender only.
        await tester.drag(dismissibleFinder, const Offset(-500, 0));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();

        expect(gateway.deletedMessageSenders, ['0987654321']);
        expect(gateway.removedSenders, isEmpty);
        expect(
          find.text('Chưa có tin nhắn mới từ khi theo dõi'),
          findsOneWidget,
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.startToEnd,
        );
      },
    );

    testWidgets(
      'SmsAnalysisScreen two-way swipe: unwatched SMS allows swipe-left delete only with 10s Undo and commit',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: [
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              isWatched: false,
              messageCount: 1,
              scamCount: 1,
              latestMessageId: 'sms-unwatched-1',
              latestBodyPreview: 'Chuyển khoản ngay.',
              latestReceivedAtMs: now,
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'SCAM_RISK',
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: gateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dismissibleFinder = find.byKey(
          const ValueKey('watched_sender_dismiss_0987654321'),
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.endToStart,
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).secondaryBackground,
          isNull,
        );

        // Swipe RIGHT is disabled -> does nothing.
        await tester.drag(dismissibleFinder, const Offset(500, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_row_0987654321')),
          findsOneWidget,
        );
        expect(find.text('Hoàn tác'), findsNothing);

        // Swipe LEFT -> removes row + shows Undo SnackBar.
        await tester.drag(dismissibleFinder, const Offset(-500, 0));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('watched_sender_row_0987654321')),
          findsNothing,
        );
        expect(find.text('Hoàn tác'), findsOneWidget);
        expect(gateway.deletedMessageSenders, isEmpty);

        // Undo restores the row.
        await tester.tap(find.text('Hoàn tác'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_row_0987654321')),
          findsOneWidget,
        );

        // Swipe LEFT again and wait 10s -> commits deleteMessagesForSender.
        await tester.drag(dismissibleFinder, const Offset(-500, 0));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();

        expect(gateway.deletedMessageSenders, ['0987654321']);
        expect(gateway.removedSenders, isEmpty);
        expect(
          find.byKey(const Key('watched_sender_row_0987654321')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'SmsAnalysisScreen two-way swipe: watched SMS with 0 messages allows swipe-right unwatch only with 10s Undo and commit',
      (tester) async {
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: const [
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: 'BCD QUOCGIA',
              rawSender: 'BCD QUOCGIA',
              isWatched: true,
              messageCount: 0,
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: gateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dismissibleFinder = find.byKey(
          const ValueKey('watched_sender_dismiss_BCD QUOCGIA'),
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.startToEnd,
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).secondaryBackground,
          isNull,
        );

        // Swipe LEFT is disabled -> does nothing.
        await tester.drag(dismissibleFinder, const Offset(-500, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_row_BCD QUOCGIA')),
          findsOneWidget,
        );
        expect(find.text('Hoàn tác'), findsNothing);

        // Swipe RIGHT -> removes row + shows Undo SnackBar.
        await tester.drag(dismissibleFinder, const Offset(500, 0));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('watched_sender_row_BCD QUOCGIA')),
          findsNothing,
        );
        expect(find.text('Đã bỏ theo dõi BCD QUOCGIA.'), findsOneWidget);
        expect(find.text('Hoàn tác'), findsOneWidget);
        expect(gateway.removedSenders, isEmpty);

        // Undo restores row.
        await tester.tap(find.text('Hoàn tác'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_row_BCD QUOCGIA')),
          findsOneWidget,
        );

        // Swipe RIGHT again and let 10s expire -> commits removeWatchedSender without auto-opening add sheet.
        await tester.drag(dismissibleFinder, const Offset(500, 0));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();

        expect(gateway.removedSenders, ['BCD QUOCGIA']);
        expect(gateway.deletedMessageSenders, isEmpty);
        expect(
          find.byKey(const Key('watched_sender_row_BCD QUOCGIA')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('add_watched_sms_sender_sheet')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'SmsAnalysisScreen two-way swipe: Zalo tab allows swipe-left delete only with 10s Undo and commit',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: [
            WatchedSmsSenderSummary(
              source: 'ZALO',
              canonicalSender: 'ZALO:NGUYEN_A',
              rawSender: 'ZALO:Nguyễn A',
              isWatched: true,
              messageCount: 1,
              scamCount: 1,
              latestMessageId: 'zalo-1',
              latestBodyPreview: 'Nhấn vào link nhận quà.',
              latestReceivedAtMs: now,
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'SCAM_RISK',
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: gateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('sms_screen_tab_other_apps')));
        await tester.pumpAndSettle();

        final dismissibleFinder = find.byKey(
          const ValueKey('watched_sender_dismiss_ZALO:NGUYEN_A'),
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).direction,
          DismissDirection.endToStart,
        );
        expect(
          tester.widget<Dismissible>(dismissibleFinder).secondaryBackground,
          isNull,
        );

        // Swipe RIGHT is disabled for Zalo rows.
        await tester.drag(dismissibleFinder, const Offset(500, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_row_ZALO:NGUYEN_A')),
          findsOneWidget,
        );
        expect(find.text('Hoàn tác'), findsNothing);

        // Swipe LEFT removes row + shows Undo SnackBar.
        await tester.drag(dismissibleFinder, const Offset(-500, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_row_ZALO:NGUYEN_A')),
          findsNothing,
        );
        expect(find.text('Đã xóa lịch sử Zalo từ Nguyễn A.'), findsOneWidget);
        expect(find.text('Hoàn tác'), findsOneWidget);
        expect(gateway.deletedMessageSenders, isEmpty);

        // Undo restores row.
        await tester.tap(find.text('Hoàn tác'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_row_ZALO:NGUYEN_A')),
          findsOneWidget,
        );

        // Swipe LEFT again and wait 10s -> commits deleteMessagesForSender.
        await tester.drag(dismissibleFinder, const Offset(-500, 0));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();

        expect(gateway.deletedMessageSenders, ['ZALO:NGUYEN_A']);
        expect(gateway.removedSenders, isEmpty);
        expect(
          find.byKey(const Key('watched_sender_row_ZALO:NGUYEN_A')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'SmsAnalysisScreen flushes pending swipe when opening thread and shows Vietnamese error SnackBar on commit failure',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: [
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              contactName: 'Sender A',
              isWatched: true,
              messageCount: 1,
              latestMessageId: 'sms-a',
              latestBodyPreview: 'Nội dung A',
              latestReceivedAtMs: now,
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'LOW_RISK',
            ),
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: '0911222333',
              rawSender: '0911222333',
              contactName: 'Sender B',
              isWatched: true,
              messageCount: 1,
              latestMessageId: 'sms-b',
              latestBodyPreview: 'Nội dung B',
              latestReceivedAtMs: now - 1000,
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'LOW_RISK',
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: gateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Swipe LEFT on Sender A, then immediately open Sender B thread -> flushes pending delete.
        await tester.drag(
          find.byKey(const ValueKey('watched_sender_dismiss_0987654321')),
          const Offset(-500, 0),
        );
        await tester.pumpAndSettle();
        expect(gateway.deletedMessageSenders, isEmpty);

        await tester.tap(
          find.byKey(const Key('watched_sender_row_0911222333')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SmsSenderThreadScreen), findsOneWidget);
        expect(gateway.deletedMessageSenders, ['0987654321']);

        // Return to list and verify commit failure restores UI state and shows Vietnamese error SnackBar.
        await tester.pageBack();
        await tester.pumpAndSettle();

        gateway.removeWatchedSenderResult = false;
        await tester.drag(
          find.byKey(const ValueKey('watched_sender_dismiss_0911222333')),
          const Offset(500, 0),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_0911222333')),
          findsOneWidget,
        );

        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();

        expect(
          find.text('Không thể hoàn tất thao tác. Vui lòng thử lại.'),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('watched_sender_unwatched_badge_0911222333')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'SmsAnalysisScreen flushes pending swipe unwatch when immediately opening add watched sheet',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: [
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              contactName: 'Sender A',
              isWatched: true,
              messageCount: 1,
              latestMessageId: 'sms-a',
              latestBodyPreview: 'Nội dung A',
              latestReceivedAtMs: now,
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'LOW_RISK',
            ),
          ],
          recentResult: RecentSmsSenderListResult(
            items: [
              RecentSmsSenderItem(
                canonicalSender: '0987654321',
                rawSender: '0987654321',
                contactName: 'Sender A',
                latestTimestampMs: now,
              ),
            ],
          ),
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: gateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Swipe RIGHT to unwatch (pending 10s undo window).
        await tester.drag(
          find.byKey(const ValueKey('watched_sender_dismiss_0987654321')),
          const Offset(500, 0),
        );
        await tester.pumpAndSettle();
        expect(gateway.removedSenders, isEmpty);

        // Immediately tap '+ Theo dõi số' before the 10s undo timer expires.
        await tester.tap(find.byKey(const Key('sms_add_watched_fab')));
        await tester.pumpAndSettle();

        expect(gateway.removedSenders, ['0987654321']);
        expect(
          find.byKey(const Key('add_watched_sms_sender_sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_sms_watch_button_0987654321')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_sms_unwatch_button_0987654321')),
          findsNothing,
        );
        expect(find.text('Đang theo dõi'), findsNothing);
      },
    );

    testWidgets(
      'AddWatchedSmsSenderSheet updates watched badge in real time when records_changed fires',
      (tester) async {
        final now = DateTime.now().millisecondsSinceEpoch;
        final initialWatched = [
          WatchedSmsSenderSummary(
            source: 'SMS',
            canonicalSender: '0987654321',
            rawSender: '0987654321',
            contactName: 'Sender A',
            isWatched: true,
            messageCount: 1,
            latestMessageId: 'sms-a',
            latestBodyPreview: 'Nội dung A',
            latestReceivedAtMs: now,
            latestStatus: SmsAnalysisStatus.completed,
            latestVerdict: 'LOW_RISK',
          ),
        ];
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: initialWatched,
          recentResult: RecentSmsSenderListResult(
            items: [
              RecentSmsSenderItem(
                canonicalSender: '0987654321',
                rawSender: '0987654321',
                contactName: 'Sender A',
                latestTimestampMs: now,
              ),
            ],
          ),
        );
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: AddWatchedSmsSenderSheet(
                initialSnapshot: SmsAnalysisSnapshot(
                  smsEnabled: true,
                  smsPermissionGranted: true,
                  notificationPermissionGranted: true,
                  watchedSenders: initialWatched,
                ),
                gateway: gateway,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('recent_sms_unwatch_button_0987654321')),
          findsOneWidget,
        );
        expect(find.text('Đang theo dõi'), findsOneWidget);
        expect(
          find.byKey(const Key('recent_sms_watch_button_0987654321')),
          findsNothing,
        );

        // External unwatch updates gateway and emits records_changed.
        gateway.setWatchedSenders(const []);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('recent_sms_watch_button_0987654321')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_sms_unwatch_button_0987654321')),
          findsNothing,
        );
        expect(find.text('Đang theo dõi'), findsNothing);
      },
    );

    testWidgets(
      'SmsAnalysisScreen swipe-left deleteHistory preserves brand-new SMS arriving during 10s Undo window',
      (tester) async {
        const oldTs = 1_700_000_000_000;
        const newTs = 1_700_000_005_000;
        final gateway = _FakeSmsAnalysisGateway(
          watchedSenders: const [
            WatchedSmsSenderSummary(
              source: 'SMS',
              canonicalSender: '0987654321',
              rawSender: '0987654321',
              isWatched: true,
              messageCount: 1,
              scamCount: 1,
              latestMessageId: 'sms-old',
              latestBodyPreview: 'Tin nhắn cũ cần xóa',
              latestReceivedAtMs: oldTs,
              latestStatus: SmsAnalysisStatus.completed,
              latestVerdict: 'SCAM_RISK',
            ),
          ],
        );
        final permGateway = _FakePermissionGateway();
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: gateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dismissibleFinder = find.byKey(
          const ValueKey('watched_sender_dismiss_0987654321'),
        );
        await tester.drag(dismissibleFinder, const Offset(-500, 0));
        await tester.pumpAndSettle();

        // While inside 10s Undo window, old history is hidden.
        expect(find.text('Tin nhắn cũ cần xóa'), findsNothing);
        expect(find.text('Hoàn tác'), findsOneWidget);

        // Brand-new scam SMS arrives from the same watched sender during Undo window!
        gateway.setWatchedSenders(const [
          WatchedSmsSenderSummary(
            source: 'SMS',
            canonicalSender: '0987654321',
            rawSender: '0987654321',
            isWatched: true,
            messageCount: 2,
            scamCount: 2,
            latestMessageId: 'sms-new',
            latestBodyPreview: 'Tin nhắn lừa đảo mới đến',
            latestReceivedAtMs: newTs,
            latestStatus: SmsAnalysisStatus.completed,
            latestVerdict: 'SCAM_RISK',
          ),
        ]);
        await tester.pumpAndSettle();

        // New SMS must surface immediately instead of being masked by pending swipe.
        expect(find.text('Tin nhắn lừa đảo mới đến'), findsOneWidget);

        // When 10s timer commits, gateway receives exact maxReceivedAtMs = oldTs so new SMS survives!
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();

        expect(gateway.deletedMessageSenders, ['0987654321']);
        expect(gateway.deletedMessageMaxReceivedAtMs, [oldTs]);
        expect(find.text('Tin nhắn lừa đảo mới đến'), findsOneWidget);
      },
    );

    testWidgets(
      'SmsWatcherSettingsSheet displays inline error banner inside sheet on save failure and SmsAnalysisScreen disables settings while loading',
      (tester) async {
        final loadCompleter = Completer<SmsAnalysisSnapshot>();
        final loadingGateway = _DelayedStatusSmsGateway(loadCompleter);
        final permGateway = _FakePermissionGateway();
        addTearDown(loadingGateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(
              gateway: loadingGateway,
              permissionGateway: permGateway,
            ),
          ),
        );
        await tester.pump();

        // Settings button must be disabled while _snapshot == null (prevents overwriting defaults).
        final settingsButton = tester.widget<IconButton>(
          find.byKey(const Key('sms_analysis_settings_button')),
        );
        expect(settingsButton.onPressed, isNull);

        loadCompleter.complete(
          const SmsAnalysisSnapshot(
            smsEnabled: true,
            zaloEnabled: false,
            smsPermissionGranted: true,
            notificationPermissionGranted: true,
            watchedSenders: [
              WatchedSmsSenderSummary(
                source: 'SMS',
                canonicalSender: '0987654321',
                rawSender: '0987654321',
                isWatched: true,
                messageCount: 0,
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Now settings opens and displays visible error banner inside sheet on save failure.
        loadingGateway.saveSettingsResult = false;
        await tester.tap(find.byKey(const Key('sms_analysis_settings_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_watcher_settings_sheet')),
          findsOneWidget,
        );

        expect(find.byKey(const Key('sms_settings_save_button')), findsNothing);
        final smsSwitchFinder = find.byKey(
          const Key('sms_settings_sms_enabled_switch'),
        );
        await tester.tap(smsSwitchFinder);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('sms_settings_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text(
            'Không thể lưu cài đặt phân tích tin nhắn. Vui lòng thử lại.',
          ),
          findsOneWidget,
        );
        expect(tester.widget<SwitchListTile>(smsSwitchFinder).value, isTrue);
        expect(
          find.byKey(const Key('sms_watcher_settings_sheet')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'SmsNotificationIntervalPicker supports hold-and-scrub commit and hold-without-drag staying open',
      (tester) async {
        var current = SmsNotificationInterval.all;
        final committed = <SmsNotificationInterval>[];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Center(
                child: StatefulBuilder(
                  builder: (context, setState) => SmsNotificationIntervalPicker(
                    value: current,
                    onChanged: (next) {
                      committed.add(next);
                      setState(() => current = next);
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final triggerFinder = find.byKey(
          const Key('sms_notification_interval_picker_trigger'),
        );
        final center = tester.getCenter(triggerFinder);

        // Hold without dragging -> stays open in tapOpen mode.
        final holdNoDrag = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 650));
        expect(
          find.byKey(const Key('sms_notification_interval_picker_popover')),
          findsOneWidget,
        );
        await holdNoDrag.up();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_notification_interval_picker_popover')),
          findsOneWidget,
        );
        expect(committed, isEmpty);

        // Dismiss via backdrop tap.
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sms_notification_interval_picker_popover')),
          findsNothing,
        );

        // Hold and scrub upward -> commits next interval on release.
        final holdDrag = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 650));
        await holdDrag.moveBy(const Offset(0, -60));
        await tester.pump();
        await holdDrag.up();
        await tester.pumpAndSettle();

        expect(committed, isNotEmpty);
        expect(current, isNot(SmsNotificationInterval.all));
        expect(
          find.byKey(const Key('sms_notification_interval_picker_popover')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'SMS watched FAB collapses and re-expands reliably across repeated scroll cycles',
      (tester) async {
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final senders = List<WatchedSmsSenderSummary>.generate(
          20,
          (i) => WatchedSmsSenderSummary(
            source: 'SMS',
            canonicalSender: '098765${(1000 + i).toString()}',
            rawSender: '098765${(1000 + i).toString()}',
            isWatched: true,
            messageCount: 1,
            latestBodyPreview: 'Tin nhắn kiểm tra số $i',
            latestReceivedAtMs: nowMs - i * 60000,
          ),
        );
        final gateway = _FakeSmsAnalysisGateway(watchedSenders: senders);
        addTearDown(gateway.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SmsAnalysisScreen(gateway: gateway),
          ),
        );
        await tester.pumpAndSettle();

        final fabFinder = find.byKey(const Key('sms_add_watched_fab'));
        final listFinder = find.byType(ListView);
        expect(fabFinder, findsOneWidget);
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isTrue,
        );

        await tester.drag(listFinder, const Offset(0, -350));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isFalse,
        );

        await tester.drag(listFinder, const Offset(0, 220));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isTrue,
        );

        await tester.drag(listFinder, const Offset(0, -260));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isFalse,
        );
      },
    );
  });
}

class _DelayedStatusSmsGateway extends _FakeSmsAnalysisGateway {
  _DelayedStatusSmsGateway(this._initialCompleter)
    : super(
        watchedSenders: const [
          WatchedSmsSenderSummary(
            source: 'SMS',
            canonicalSender: '0987654321',
            rawSender: '0987654321',
            isWatched: true,
            messageCount: 0,
          ),
        ],
      );

  final Completer<SmsAnalysisSnapshot> _initialCompleter;
  bool saveSettingsResult = true;

  @override
  Future<SmsAnalysisSnapshot> getStatus() async {
    if (!_initialCompleter.isCompleted) {
      return _initialCompleter.future;
    }
    return super.getStatus();
  }

  @override
  Future<bool> saveSettings({
    required bool smsEnabled,
    required bool zaloEnabled,
    required List<String> zaloWhitelist,
    String? apiBaseUrl,
    bool? autoUnwatchOnScam,
    int? notificationIntervalMinutes,
  }) async {
    if (!saveSettingsResult) return false;
    return super.saveSettings(
      smsEnabled: smsEnabled,
      zaloEnabled: zaloEnabled,
      zaloWhitelist: zaloWhitelist,
      apiBaseUrl: apiBaseUrl,
      autoUnwatchOnScam: autoUnwatchOnScam,
      notificationIntervalMinutes: notificationIntervalMinutes,
    );
  }
}
