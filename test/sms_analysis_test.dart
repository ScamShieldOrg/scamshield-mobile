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
import 'package:scamshield_mobile/ui/shared/guest_menu.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_navigation.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_channel.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_models.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_screen.dart';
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
    this.pendingOpenSmsId,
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
  String apiBaseUrl = 'https://api.test/api';
  bool smsPermissionGranted = true;
  bool notificationPermissionGranted = true;
  bool notificationListenerEnabled = false;
  String? pendingOpenSmsId;

  final List<List<({String rawSender, String contactName})>> addWatchedCalls =
      [];
  final List<String> removedSenders = [];
  final List<String> retriedIds = [];
  final List<String> deletedIds = [];
  final List<String?> activeAccountCalls = [];
  final List<({String? token, String? apiBaseUrl})> authTokenCalls = [];
  final List<
    ({
      bool smsEnabled,
      bool zaloEnabled,
      List<String> zaloWhitelist,
      String? apiBaseUrl,
    })
  >
  saveSettingsCalls = [];

  void Function(String id)? onRetry;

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

  void dispose() {
    _events.close();
  }

  @override
  Stream<String> get events => _events.stream;

  @override
  Future<SmsAnalysisSnapshot> getStatus() async {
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
    _watchedSenders.removeWhere(
      (entry) => normalizeSmsSender(entry.canonicalSender) == target,
    );
    emitEvent('records_changed');
    return true;
  }

  @override
  Future<bool> saveSettings({
    required bool smsEnabled,
    required bool zaloEnabled,
    required List<String> zaloWhitelist,
    String? apiBaseUrl,
  }) async {
    this.smsEnabled = smsEnabled;
    this.zaloEnabled = zaloEnabled;
    _zaloWhitelist = List<String>.from(zaloWhitelist);
    if (apiBaseUrl != null && apiBaseUrl.trim().isNotEmpty) {
      this.apiBaseUrl = apiBaseUrl.trim();
    }
    saveSettingsCalls.add((
      smsEnabled: smsEnabled,
      zaloEnabled: zaloEnabled,
      zaloWhitelist: List<String>.unmodifiable(zaloWhitelist),
      apiBaseUrl: apiBaseUrl,
    ));
    return true;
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
    return true;
  }

  @override
  Future<bool> setAuthToken(String? token, {String? apiBaseUrl}) async {
    authTokenCalls.add((token: token, apiBaseUrl: apiBaseUrl));
    return true;
  }

  @override
  Future<String?> consumePendingOpenSmsId() async {
    final next = pendingOpenSmsId;
    pendingOpenSmsId = null;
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
  Future<bool> requestContactsPermissionIfNeeded() async => true;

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
  _FakeAuthRepository({this.restoredSession})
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

  final AuthSession? restoredSession;

  @override
  Future<AuthSession?> restoreSession() async => restoredSession;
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
      '2. AddWatchedSmsSenderSheet supports multi-select recent senders + manual alphanumeric/number input without showing SMS bodies',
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

        await tester.tap(find.byKey(const Key('sms_analysis_add_sender_fab')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('recent_sms_watched_badge_MOBIFONE')),
          findsOneWidget,
        );
        expect(find.text('Đang theo dõi'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('add_watched_sms_input')),
          'BoCT-KMTTQG',
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('add_watched_sms_manual_add_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('manual_sms_chip_BOCT-KMTTQG')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('recent_sms_checkbox_1899')));
        await tester.pumpAndSettle();
        final secondCheckbox = find.byKey(
          const Key('recent_sms_checkbox_0987654321'),
        );
        await tester.ensureVisible(secondCheckbox);
        await tester.pumpAndSettle();
        await tester.tap(secondCheckbox);
        await tester.pumpAndSettle();

        expect(find.text('Theo dõi (3) đầu số'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('add_watched_sms_submit_button')),
        );
        await tester.pumpAndSettle();

        expect(smsGateway.addWatchedCalls, hasLength(1));
        final submitted = smsGateway.addWatchedCalls.single;
        expect(
          submitted.map((s) => normalizeSmsSender(s.rawSender)).toSet(),
          equals({'1899', '0987654321', 'BOCT-KMTTQG'}),
        );
        expect(
          find.byKey(const Key('watched_sender_row_BOCT-KMTTQG')),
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
        await tester.pump(const Duration(milliseconds: 350));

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
        expect(
          find.descendant(
            of: threadFinder,
            matching: find.text('Đang phân tích'),
          ),
          findsOneWidget,
        );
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
      '5. Settings sheet configures SMS & Zalo switches, whitelist, and opens Notification Listener settings on demand',
      (tester) async {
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

        await tester.tap(
          find.byKey(const Key('sms_settings_zalo_enabled_switch')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('sms_settings_open_listener_button')),
        );
        await tester.pumpAndSettle();
        expect(permGateway.openListenerSettingsCalls, 1);

        await tester.enterText(
          find.byKey(const Key('sms_settings_zalo_whitelist_field')),
          'Gia đình, Mẹ, Công ty',
        );
        await tester.pumpAndSettle();

        final saveButton = find.byKey(const Key('sms_settings_save_button'));
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pumpAndSettle();

        expect(smsGateway.saveSettingsCalls, hasLength(1));
        final saved = smsGateway.saveSettingsCalls.single;
        expect(saved.smsEnabled, isTrue);
        expect(saved.zaloEnabled, isTrue);
        expect(saved.zaloWhitelist, ['Gia đình', 'Mẹ', 'Công ty']);
      },
    );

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
            of: find.byType(NavigationBar),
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
  });
}
