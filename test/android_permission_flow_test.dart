import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scamshield_mobile/app/android_permissions.dart';
import 'package:scamshield_mobile/app/app.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/data/models/auth_session.dart';
import 'package:scamshield_mobile/data/models/auth_user.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/services/session_storage_service.dart';
import 'package:scamshield_mobile/ui/auth/login_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_models.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_block_dialog.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_channel.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_models.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_screen.dart';

class _FakeAuthRepository extends AuthRepository {
  _FakeAuthRepository({this.restoredSession, this.pendingRestore})
    : super(storageService: InMemorySessionStorageService());

  final AuthSession? restoredSession;
  final Future<AuthSession?>? pendingRestore;

  @override
  Future<AuthSession?> restoreSession() async =>
      pendingRestore ?? Future.value(restoredSession);
}

class _FakePermissionGateway implements AndroidPermissionGateway {
  _FakePermissionGateway(this.snapshot);

  AndroidPermissionSnapshot snapshot;
  final List<AndroidPermissionScope> requestedScopes = [];
  int roleRequests = 0;
  int openListenerSettingsCalls = 0;
  int openOverlaySettingsCalls = 0;
  bool openOverlaySettingsResult = true;
  int openAppSettingsCalls = 0;
  int setTermsAcceptedCalls = 0;

  AndroidPermissionSnapshot Function(
    AndroidPermissionScope scope,
    AndroidPermissionSnapshot current,
  )?
  onRequestScope;

  AndroidPermissionSnapshot Function(AndroidPermissionSnapshot current)?
  onRequestCallScreeningRole;

  @override
  Future<AndroidPermissionSnapshot> getStatus() async {
    return snapshot.copyWith(openedSettings: false, busy: false);
  }

  @override
  Future<AndroidPermissionSnapshot> setTermsAccepted(bool accepted) async {
    setTermsAcceptedCalls += 1;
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
    requestedScopes.add(scope);
    if (onRequestScope != null) {
      snapshot = onRequestScope!(scope, snapshot);
      return snapshot;
    }
    return snapshot.copyWith(openedSettings: false, busy: false);
  }

  @override
  Future<AndroidPermissionSnapshot> requestCallScreeningRole() async {
    roleRequests += 1;
    if (onRequestCallScreeningRole != null) {
      snapshot = onRequestCallScreeningRole!(snapshot);
      return snapshot;
    }
    return snapshot.copyWith(openedSettings: false, busy: false);
  }

  @override
  Future<bool> openNotificationListenerSettings() async {
    openListenerSettingsCalls += 1;
    return true;
  }

  @override
  Future<bool> openOverlaySettings() async {
    openOverlaySettingsCalls += 1;
    return openOverlaySettingsResult;
  }

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls += 1;
    return true;
  }
}

class _FakeCallGateway implements CallAnalysisGateway {
  _FakeCallGateway({
    List<AnalyzedCallItem> calls = const [],
    List<String> blacklist = const [],
    this.callScreeningRoleHeld = false,
    this.grantRoleOnRequest = true,
    this.pendingOpenCallId,
  }) : _calls = List<AnalyzedCallItem>.from(calls),
       _blacklist = List<String>.from(blacklist);

  final _events = StreamController<String>.broadcast();
  final List<AnalyzedCallItem> _calls;
  final List<String> _blacklist;
  bool callScreeningRoleAvailable = true;
  bool callScreeningRoleHeld;
  bool callScreeningEnabled = true;
  bool contactsPermissionGranted = false;
  bool grantRoleOnRequest;
  String? pendingOpenCallId;
  int listRecordingsCount = 0;
  int roleRequestCount = 0;
  int openSettingsCount = 0;
  int contactsRequestCount = 0;
  final List<(String, bool)> setBlockedCalls = [];

  void dispose() {
    _events.close();
  }

  @override
  Stream<String> get events => _events.stream;

  @override
  Future<String?> consumePendingOpenCallId() async {
    final id = pendingOpenCallId;
    pendingOpenCallId = null;
    return id;
  }

  @override
  Future<PendingBlockedHistoryRequest?>
  consumePendingOpenBlockedHistory() async => null;

  @override
  Future<CallAnalysisSnapshot> getStatus() async {
    return CallAnalysisSnapshot(
      autoSyncEnabled: true,
      apiBaseUrl: 'http://127.0.0.1:8080',
      recordingTreeUri: '',
      lastScanStatus: '',
      phoneStateGranted: true,
      callLogGranted: true,
      audioGranted: true,
      notificationGranted: true,
      callScreeningRoleAvailable: callScreeningRoleAvailable,
      callScreeningRoleHeld: callScreeningRoleHeld,
      callScreeningEnabled: callScreeningEnabled,
      contactsPermissionGranted: contactsPermissionGranted,
      analyzedCalls: List<AnalyzedCallItem>.unmodifiable(_calls),
      playbackState: const AudioPlaybackState(),
      blacklistedNumbers: List<String>.unmodifiable(_blacklist),
    );
  }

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
  }) async {
    listRecordingsCount += 1;
    return const CallRecordingListResult(items: []);
  }

  @override
  Future<StartRecordingAnalysisResult> analyzeSelectedRecording(
    CallRecordingCandidate candidate,
  ) async => const StartRecordingAnalysisResult(ok: false);

  @override
  Future<void> retryAnalysis(String id) async {}

  @override
  Future<bool> deleteAnalyzedCall(String id) async => true;

  @override
  Future<void> clearAnalyzedCalls() async {
    _calls.clear();
  }

  @override
  Future<bool> requestCallScreeningRole() async {
    roleRequestCount += 1;
    if (grantRoleOnRequest) {
      callScreeningRoleHeld = true;
    }
    return callScreeningRoleHeld;
  }

  @override
  Future<bool> requestCallRedirectionRole() async => true;

  @override
  Future<bool?> setNumberBlocked(String number, {required bool blocked}) async {
    setBlockedCalls.add((number, blocked));
    final canonical = normalizeCanonicalCallNumber(number);
    if (canonical.isEmpty) return null;
    _blacklist.removeWhere(
      (item) => normalizeCanonicalCallNumber(item) == canonical,
    );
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
  }) async => true;

  @override
  Future<bool> clearBlockedCallHistory() async => true;

  @override
  Future<bool> openCallScreeningSettings() async {
    openSettingsCount += 1;
    return true;
  }

  @override
  Future<bool> configureCallerId({
    required String apiBaseUrl,
    bool triggerSync = true,
  }) async => true;

  @override
  Future<bool> requestContactsPermissionIfNeeded({bool force = false}) async {
    contactsRequestCount += 1;
    return contactsPermissionGranted;
  }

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

class _FakeSmsGateway implements SmsAnalysisGateway {
  _FakeSmsGateway({List<WatchedSmsSenderSummary> watchedSenders = const []})
    : _watchedSenders = List<WatchedSmsSenderSummary>.from(watchedSenders);

  final _events = StreamController<String>.broadcast();
  final List<WatchedSmsSenderSummary> _watchedSenders;

  void dispose() {
    _events.close();
  }

  @override
  Stream<String> get events => _events.stream;

  @override
  Future<SmsAnalysisSnapshot> getStatus() async {
    return SmsAnalysisSnapshot(
      smsEnabled: true,
      zaloEnabled: false,
      zaloWhitelist: const [],
      apiBaseUrl: 'http://10.0.2.2:8080/api',
      smsPermissionGranted: true,
      notificationPermissionGranted: true,
      notificationListenerEnabled: false,
      watchedSenders: List<WatchedSmsSenderSummary>.unmodifiable(
        _watchedSenders,
      ),
    );
  }

  @override
  Future<List<AnalyzedSmsItem>> getMessagesForSender(
    String canonicalSender,
  ) async => const [];

  @override
  Future<AnalyzedSmsItem?> getMessageById(String id) async => null;

  @override
  Future<RecentSmsSenderListResult> listRecentSmsSenders({
    int maxItems = 50,
  }) async => const RecentSmsSenderListResult(items: []);

  @override
  Future<int> addWatchedSenders(
    List<({String rawSender, String contactName})> senders,
  ) async => senders.length;

  @override
  Future<bool> removeWatchedSender(String canonicalSender) async => true;

  @override
  Future<bool> deleteMessagesForSender(
    String canonicalSender, {
    int? maxReceivedAtMs,
  }) async => true;

  @override
  Future<bool> saveSettings({
    required bool smsEnabled,
    required bool zaloEnabled,
    required List<String> zaloWhitelist,
    String? apiBaseUrl,
    bool? autoUnwatchOnScam,
    int? notificationIntervalMinutes,
  }) async => true;

  @override
  Future<bool> openNativeSmsBlock(String sender) async => true;

  @override
  Future<bool> retrySmsAnalysis(String id) async => true;

  @override
  Future<bool> deleteAnalyzedSms(String id) async => true;

  @override
  Future<bool> setActiveAccount(String? accountKey) async => true;

  @override
  Future<bool> setAuthToken(
    String? token, {
    String? accountKey,
    String? apiBaseUrl,
  }) async => true;

  @override
  Future<String?> consumePendingOpenSmsId() async => null;

  @override
  Future<bool> consumePendingOpenSmsAnalysis() async => false;

  @override
  Future<bool> simulateZaloIncoming({
    required String sender,
    required String body,
  }) async => true;
}

AndroidPermissionSnapshot _androidSnapshot({
  bool termsAccepted = false,
  AndroidPermissionState notifications = AndroidPermissionState.denied,
  AndroidPermissionState sms = AndroidPermissionState.denied,
  AndroidPermissionState notificationListener = AndroidPermissionState.denied,
  AndroidPermissionState phoneState = AndroidPermissionState.denied,
  AndroidPermissionState callLog = AndroidPermissionState.denied,
  AndroidPermissionState audio = AndroidPermissionState.denied,
  AndroidPermissionState callScreeningRole = AndroidPermissionState.denied,
  AndroidPermissionState overlay = AndroidPermissionState.unavailable,
}) {
  return AndroidPermissionSnapshot(
    supported: true,
    termsAccepted: termsAccepted,
    notifications: notifications,
    sms: sms,
    notificationListener: notificationListener,
    phoneState: phoneState,
    callLog: callLog,
    audio: audio,
    callScreeningRole: callScreeningRole,
    overlay: overlay,
  );
}

AnalyzedCallItem _sampleCallRecord({
  String id = 'rec-1',
  String number = '0901234567',
}) {
  final answered = DateTime(2026, 12, 12, 10, 0);
  final ended = answered.add(const Duration(seconds: 25));
  return AnalyzedCallItem(
    id: id,
    callNumber: number,
    direction: CallDirection.incoming,
    answeredAtMs: answered.millisecondsSinceEpoch,
    endedAtMs: ended.millisecondsSinceEpoch,
    durationSec: 25,
    filename: '$number.m4a',
    audioUri: 'content://media/external/audio/media/$id',
    status: CallAnalysisStatus.completed,
    verdict: CallVerdict.scamRisk,
    riskScore: 95,
    tierExecuted: 2,
    scamType: 'Giả danh công an',
    summary: 'Yêu cầu chuyển khoản xác minh tài khoản.',
    transcript: 'A: Chuyển tiền ngay.',
    evidence: const ['chuyển tiền'],
    sttLatencyMs: 900,
    aiLatencyMs: 50,
    errorMessage: '',
    updatedAtMs: ended.millisecondsSinceEpoch,
  );
}

void _simulateResume(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void main() {
  testWidgets(
    '1. First launch on Android gates HomeScreen with TermsConsentScreen, redirects unauthenticated users to LoginScreen on Xác nhận, and popping returns to HomeScreen',
    (tester) async {
      final restore = Completer<AuthSession?>();
      final permGateway = _FakePermissionGateway(_androidSnapshot())
        ..onRequestScope = (scope, current) => current.copyWith(
          notifications: AndroidPermissionState.granted,
          sms: AndroidPermissionState.granted,
        );
      final callGateway = _FakeCallGateway();
      addTearDown(callGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          authRepository: _FakeAuthRepository(pendingRestore: restore.future),
          permissionGateway: permGateway,
          callAnalysisGateway: callGateway,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Điều khoản và quyền bảo vệ'), findsOneWidget);
      expect(find.text('Cấp quyền'), findsNothing);
      expect(find.text('Xin quyền'), findsNothing);

      final confirmFinder = find.byKey(
        const Key('terms_consent_confirm_button'),
      );
      expect(tester.widget<FilledButton>(confirmFinder).onPressed, isNull);

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();

      expect(permGateway.requestedScopes, [AndroidPermissionScope.mandatory]);
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('terms_consent_checkbox')))
            .value,
        isTrue,
      );
      expect(tester.widget<FilledButton>(confirmFinder).onPressed, isNotNull);

      await tester.tap(confirmFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(NavigationBar).hitTestable(), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      restore.complete(null);
      await tester.pump();
      await tester.pump();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.byType(NavigationBar).hitTestable(), findsNothing);
      await tester.pumpAndSettle();

      expect(permGateway.setTermsAcceptedCalls, 1);
      expect(find.text('Điều khoản và quyền bảo vệ'), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text('Đăng nhập'), findsWidgets);

      expect(find.byType(BackButton), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text('ScamShield'), findsOneWidget);
    },
  );

  testWidgets(
    '1b. Authenticated user goes straight to HomeScreen after confirming TermsConsentScreen without pushing LoginScreen',
    (tester) async {
      final permGateway = _FakePermissionGateway(_androidSnapshot())
        ..onRequestScope = (scope, current) => current.copyWith(
          notifications: AndroidPermissionState.granted,
          sms: AndroidPermissionState.granted,
        );
      final callGateway = _FakeCallGateway();
      addTearDown(callGateway.dispose);
      final authRepo = _FakeAuthRepository(
        restoredSession: const AuthSession(
          accessToken: 'saved-access-token',
          user: AuthUser(username: 'member@test.vn', role: 'REGISTERED_USER'),
          rememberMe: true,
        ),
      );

      await tester.pumpWidget(
        ScamShieldApp(
          authRepository: authRepo,
          restoreSessionOnStart: true,
          permissionGateway: permGateway,
          callAnalysisGateway: callGateway,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Điều khoản và quyền bảo vệ'), findsOneWidget);

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('terms_consent_confirm_button')));
      await tester.pumpAndSettle();

      expect(permGateway.setTermsAcceptedCalls, 1);
      expect(find.text('Điều khoản và quyền bảo vệ'), findsNothing);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text('ScamShield'), findsOneWidget);
    },
  );

  testWidgets(
    '2. Denying mandatory permissions auto-unchecks checkbox, shows missing permissions, and keeps Xác nhận disabled',
    (tester) async {
      final permGateway = _FakePermissionGateway(_androidSnapshot())
        ..onRequestScope = (scope, current) => current.copyWith(
          notifications: AndroidPermissionState.granted,
          sms: AndroidPermissionState.denied,
        );
      final callGateway = _FakeCallGateway();
      addTearDown(callGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          restoreSessionOnStart: false,
          permissionGateway: permGateway,
          callAnalysisGateway: callGateway,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('terms_consent_checkbox')))
            .value,
        isFalse,
      );
      expect(
        find.byKey(const Key('terms_consent_error_notice')),
        findsOneWidget,
      );
      expect(find.textContaining('Tin nhắn SMS'), findsWidgets);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('terms_consent_confirm_button')),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    '3. Permanent denial opens App Settings and resuming with granted permissions auto-checks box and enables Xác nhận without looping',
    (tester) async {
      final permGateway =
          _FakePermissionGateway(
              _androidSnapshot(
                notifications: AndroidPermissionState.permanentlyDenied,
                sms: AndroidPermissionState.permanentlyDenied,
              ),
            )
            ..onRequestScope = (scope, current) =>
                current.copyWith(openedSettings: true);
      final callGateway = _FakeCallGateway();
      addTearDown(callGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          restoreSessionOnStart: false,
          permissionGateway: permGateway,
          callAnalysisGateway: callGateway,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();

      expect(permGateway.requestedScopes, [AndroidPermissionScope.mandatory]);
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('terms_consent_checkbox')))
            .value,
        isFalse,
      );
      expect(
        find.byKey(const Key('terms_consent_error_notice')),
        findsOneWidget,
      );

      permGateway.snapshot = permGateway.snapshot.copyWith(
        notifications: AndroidPermissionState.granted,
        sms: AndroidPermissionState.granted,
        openedSettings: false,
      );
      _simulateResume(tester);
      await tester.pumpAndSettle();

      expect(permGateway.requestedScopes.length, 1);
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('terms_consent_checkbox')))
            .value,
        isTrue,
      );
      expect(find.byKey(const Key('terms_consent_error_notice')), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('terms_consent_confirm_button')),
            )
            .onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    '4. Revoking mandatory permissions in background re-shows TermsConsentScreen on resume, redirects unauthenticated users to LoginScreen, and avoids duplicating LoginScreen when already open',
    (tester) async {
      final coldCall = _sampleCallRecord(id: 'deep-hold-1');
      final permGateway = _FakePermissionGateway(
        _androidSnapshot(
          termsAccepted: true,
          notifications: AndroidPermissionState.granted,
          sms: AndroidPermissionState.granted,
        ),
      );
      final callGateway = _FakeCallGateway(calls: [coldCall]);
      addTearDown(callGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          authRepository: _FakeAuthRepository(),
          restoreSessionOnStart: false,
          permissionGateway: permGateway,
          callAnalysisGateway: callGateway,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ScamShield'), findsOneWidget);
      expect(find.text('Khôi phục quyền bảo vệ'), findsNothing);
      expect(find.byType(LoginScreen), findsNothing);

      permGateway.snapshot = permGateway.snapshot.copyWith(
        sms: AndroidPermissionState.denied,
      );
      _simulateResume(tester);
      await tester.pumpAndSettle();

      expect(find.text('Khôi phục quyền bảo vệ'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('terms_consent_confirm_button')),
            )
            .onPressed,
        isNull,
      );

      permGateway.onRequestScope = (scope, current) =>
          current.copyWith(sms: AndroidPermissionState.granted);

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();

      expect(find.text('Khôi phục quyền bảo vệ'), findsOneWidget);
      final confirmButton = find.byKey(
        const Key('terms_consent_confirm_button'),
      );
      expect(tester.widget<FilledButton>(confirmButton).onPressed, isNotNull);

      await tester.tap(confirmButton);
      await tester.pumpAndSettle();

      expect(find.text('Khôi phục quyền bảo vệ'), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text('Đăng nhập'), findsWidgets);

      permGateway.snapshot = permGateway.snapshot.copyWith(
        sms: AndroidPermissionState.denied,
      );
      _simulateResume(tester);
      await tester.pumpAndSettle();

      expect(find.text('Khôi phục quyền bảo vệ'), findsOneWidget);

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton);
      await tester.pumpAndSettle();

      expect(find.text('Khôi phục quyền bảo vệ'), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);

      expect(find.byType(BackButton), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text('ScamShield'), findsOneWidget);

      await tester.tap(find.text('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Đăng nhập'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);

      permGateway.snapshot = permGateway.snapshot.copyWith(
        sms: AndroidPermissionState.denied,
      );
      _simulateResume(tester);
      await tester.pumpAndSettle();
      expect(find.text('Khôi phục quyền bảo vệ'), findsOneWidget);

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(confirmButton);
      await tester.pumpAndSettle();

      expect(find.text('Khôi phục quyền bảo vệ'), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);

      expect(find.byType(BackButton), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text('ScamShield'), findsOneWidget);
    },
  );

  testWidgets(
    '4b. Cold-start deep link is held while TermsConsentScreen blocks and opens once gate clears',
    (tester) async {
      final coldCall = _sampleCallRecord(id: 'deep-hold-1');
      final permGateway = _FakePermissionGateway(_androidSnapshot())
        ..onRequestScope = (scope, current) => current.copyWith(
          notifications: AndroidPermissionState.granted,
          sms: AndroidPermissionState.granted,
        );
      final callGateway = _FakeCallGateway(
        calls: [coldCall],
        pendingOpenCallId: 'deep-hold-1',
      );
      addTearDown(callGateway.dispose);

      await tester.pumpWidget(
        ScamShieldApp(
          authRepository: _FakeAuthRepository(),
          restoreSessionOnStart: false,
          permissionGateway: permGateway,
          callAnalysisGateway: callGateway,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Điều khoản và quyền bảo vệ'), findsOneWidget);
      expect(find.text('Chi tiết cuộc gọi'), findsNothing);

      await tester.tap(find.byKey(const Key('terms_consent_checkbox')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('terms_consent_confirm_button')));
      await tester.pumpAndSettle();

      expect(find.text('Điều khoản và quyền bảo vệ'), findsNothing);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.text('Chi tiết cuộc gọi'), findsOneWidget);
      expect(find.text('0901 234 567'), findsOneWidget);
    },
  );

  testWidgets(
    '5. CallAnalysisScreen places header above search row with refresh and settings buttons above filters, removes URL config and scan button from empty state and settings, and retries permissions on refresh',
    (tester) async {
      final permGateway =
          _FakePermissionGateway(
              _androidSnapshot(
                termsAccepted: true,
                notifications: AndroidPermissionState.granted,
                sms: AndroidPermissionState.granted,
              ),
            )
            ..onRequestScope = (scope, current) => current.copyWith(
              phoneState: AndroidPermissionState.denied,
              callLog: AndroidPermissionState.denied,
              audio: AndroidPermissionState.denied,
            );
      final callGateway = _FakeCallGateway();
      addTearDown(callGateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisScreen(
            gateway: callGateway,
            permissionGateway: permGateway,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(permGateway.requestedScopes, [AndroidPermissionScope.callRuntime]);
      expect(permGateway.roleRequests, 1);

      expect(find.text('Cấp quyền'), findsNothing);
      expect(find.text('Xin quyền'), findsNothing);
      expect(find.text('Chọn thư mục'), findsNothing);
      expect(find.text('Quét bản ghi âm mới nhất'), findsNothing);
      expect(
        find.byKey(const Key('call_missing_permission_notice')),
        findsOneWidget,
      );

      final headerTop = tester.getTopLeft(
        find.text('Phân tích cuộc gọi lừa đảo'),
      );
      final searchFinder = find.byKey(const Key('call_analysis_search_field'));
      final refreshFinder = find.byKey(
        const Key('call_analysis_refresh_button'),
      );
      final settingsFinder = find.byKey(
        const Key('call_analysis_settings_button'),
      );
      final filterFinder = find.byKey(const Key('filter_tab_all'));

      final searchTop = tester.getTopLeft(searchFinder);
      final filterTop = tester.getTopLeft(filterFinder);
      expect(headerTop.dy, lessThan(searchTop.dy));
      expect(searchTop.dy, lessThan(filterTop.dy));

      final searchRect = tester.getRect(searchFinder);
      final refreshRect = tester.getRect(refreshFinder);
      final settingsRect = tester.getRect(settingsFinder);
      expect(refreshRect.left, greaterThanOrEqualTo(searchRect.right));
      expect(settingsRect.left, greaterThanOrEqualTo(refreshRect.right));
      expect((refreshRect.center.dy - searchRect.center.dy).abs(), lessThan(8));
      expect(
        (settingsRect.center.dy - searchRect.center.dy).abs(),
        lessThan(8),
      );

      _simulateResume(tester);
      await tester.pumpAndSettle();
      expect(permGateway.requestedScopes.length, 1);
      expect(permGateway.roleRequests, 1);

      await tester.tap(settingsFinder);
      await tester.pumpAndSettle();
      expect(find.text('Xin quyền'), findsNothing);
      expect(find.text('Chọn thư mục'), findsNothing);
      expect(find.textContaining('Nguồn ghi âm'), findsNothing);
      expect(find.text('Quét bản ghi âm mới nhất'), findsNothing);
      expect(find.textContaining('URL Core Backend'), findsNothing);
      expect(find.text('Chặn cuộc gọi: Thiếu'), findsOneWidget);
      Navigator.of(
        tester.element(find.text('Cài đặt phân tích cuộc gọi')),
      ).pop();
      await tester.pumpAndSettle();

      await tester.tap(refreshFinder);
      await tester.pumpAndSettle();
      expect(permGateway.requestedScopes.length, 2);
      expect(callGateway.listRecordingsCount, 0);

      ScaffoldMessenger.of(
        tester.element(find.byType(CallAnalysisScreen)),
      ).hideCurrentSnackBar();
      await tester.pumpAndSettle();

      permGateway.onRequestScope = (scope, current) => current.copyWith(
        phoneState: AndroidPermissionState.granted,
        callLog: AndroidPermissionState.granted,
        audio: AndroidPermissionState.granted,
      );
      await tester.tap(refreshFinder);
      await tester.pumpAndSettle();
      expect(permGateway.requestedScopes.length, 3);
      expect(callGateway.listRecordingsCount, 1);
      expect(find.text('Chọn bản ghi âm để phân tích'), findsOneWidget);
    },
  );

  testWidgets(
    '6. CallAnalysisDetailScreen has no Bật chặn button and activates role on tapping action_toggle_blacklist when already blacklisted',
    (tester) async {
      final record = _sampleCallRecord(id: 'blk-1', number: '0901234567');
      final callGateway = _FakeCallGateway(
        calls: [record],
        blacklist: const ['0901234567'],
        callScreeningRoleHeld: false,
        grantRoleOnRequest: true,
      );
      addTearDown(callGateway.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CallAnalysisDetailScreen(
            initialRecord: record,
            gateway: callGateway,
            initialBlacklisted: true,
            initialCallScreeningRoleHeld: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('action_enable_call_screening_role')),
        findsNothing,
      );
      expect(find.text('Bật chặn'), findsNothing);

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
      await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
      await tester.pumpAndSettle();

      expect(callGateway.roleRequestCount, 1);
      expect(callGateway.setBlockedCalls, [('0901234567', true)]);
      expect(find.text('Đang chặn số này (bấm để bỏ chặn)'), findsOneWidget);
      expect(find.byKey(const Key('call_detail_blocked_pill')), findsOneWidget);
    },
  );

  testWidgets(
    '7. SmsAnalysisScreen auto-requests only mandatory SMS/notification permissions on entry and opens Notification Listener only from Settings sheet',
    (tester) async {
      final smsGateway = _FakeSmsGateway(
        watchedSenders: const [
          WatchedSmsSenderSummary(
            canonicalSender: 'MOBIFONE',
            rawSender: 'MobiFone',
            messageCount: 1,
            latestMessageId: 'sms-perm-1',
            latestBodyPreview: 'Thong bao cuoc thang 12',
            latestReceivedAtMs: 1765000000000,
            latestStatus: SmsAnalysisStatus.completed,
            latestVerdict: 'LOW_RISK',
          ),
        ],
      );
      addTearDown(smsGateway.dispose);

      final smsPermGateway =
          _FakePermissionGateway(
              _androidSnapshot(
                termsAccepted: true,
                notifications: AndroidPermissionState.denied,
                sms: AndroidPermissionState.denied,
                notificationListener: AndroidPermissionState.denied,
              ),
            )
            ..onRequestScope = (scope, current) => current.copyWith(
              notifications: AndroidPermissionState.granted,
              sms: AndroidPermissionState.granted,
            );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: SmsAnalysisScreen(
            gateway: smsGateway,
            permissionGateway: smsPermGateway,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(smsPermGateway.requestedScopes, [
        AndroidPermissionScope.mandatory,
      ]);
      expect(smsPermGateway.openListenerSettingsCalls, 0);
      expect(find.text('Phân tích SMS lừa đảo'), findsOneWidget);

      _simulateResume(tester);
      await tester.pumpAndSettle();
      expect(smsPermGateway.openListenerSettingsCalls, 0);

      await tester.tap(find.byKey(const Key('sms_analysis_settings_button')));
      await tester.pumpAndSettle();
      expect(find.text('Truy cập thông báo: Chưa cấp'), findsOneWidget);

      final openListenerButton = find.byKey(
        const Key('sms_settings_open_listener_button'),
      );
      await tester.ensureVisible(openListenerButton);
      await tester.tap(openListenerButton);
      await tester.pumpAndSettle();
      expect(smsPermGateway.openListenerSettingsCalls, 1);

      smsPermGateway.snapshot = smsPermGateway.snapshot.copyWith(
        notificationListener: AndroidPermissionState.granted,
      );
      _simulateResume(tester);
      await tester.pumpAndSettle();
      expect(smsPermGateway.openListenerSettingsCalls, 1);
      expect(find.text('Truy cập thông báo: OK'), findsOneWidget);
    },
  );

  test(
    '8. MethodChannelAndroidPermissionGateway parses wire status and falls back to unsupported on MissingPluginException',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('scamshield/android_permissions');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getStatus') {
          return <String, Object?>{
            'supported': true,
            'termsAccepted': false,
            'notifications': 'granted',
            'sms': 'permanently_denied',
            'notificationListener': 'denied',
            'phoneState': 'granted',
            'callLog': 'denied',
            'audio': 'granted',
            'callScreeningRole': 'unavailable',
          };
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const gateway = MethodChannelAndroidPermissionGateway(forceChannel: true);
      final parsed = await gateway.getStatus();
      expect(parsed.supported, isTrue);
      expect(parsed.termsAccepted, isFalse);
      expect(parsed.notifications, AndroidPermissionState.granted);
      expect(parsed.sms, AndroidPermissionState.permanentlyDenied);
      expect(parsed.hasMandatoryPermanentlyDenied, isTrue);
      expect(parsed.hasCallScreeningRoleSatisfied, isTrue);

      messenger.setMockMethodCallHandler(channel, null);
      final fallback = await gateway.getStatus();
      expect(fallback.supported, isFalse);
      expect(fallback.requiresTermsGate, isFalse);
    },
  );

  test(
    '9. AndroidPermissionSnapshot parses overlay state and delegates openOverlaySettings across channel and controller',
    () async {
      final omitted = AndroidPermissionSnapshot.fromMap(const {
        'supported': true,
      });
      expect(omitted.overlay, AndroidPermissionState.unavailable);

      final granted = AndroidPermissionSnapshot.fromMap(const {
        'supported': true,
        'overlay': 'granted',
      });
      expect(granted.overlay, AndroidPermissionState.granted);

      final denied = AndroidPermissionSnapshot.fromMap(const {
        'supported': true,
        'overlay': 'denied',
      });
      expect(denied.overlay, AndroidPermissionState.denied);

      final unavailable = AndroidPermissionSnapshot.fromMap(const {
        'supported': true,
        'overlay': 'unavailable',
      });
      expect(unavailable.overlay, AndroidPermissionState.unavailable);

      expect(
        denied.copyWith(overlay: AndroidPermissionState.granted).overlay,
        AndroidPermissionState.granted,
      );

      final fakeGateway = _FakePermissionGateway(_androidSnapshot());
      final controller = AndroidPermissionController(gateway: fakeGateway);
      addTearDown(controller.dispose);
      expect(await controller.openOverlaySettings(), isTrue);
      expect(fakeGateway.openOverlaySettingsCalls, 1);

      fakeGateway.openOverlaySettingsResult = false;
      expect(await controller.openOverlaySettings(), isFalse);
      expect(fakeGateway.openOverlaySettingsCalls, 2);

      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('scamshield/android_permissions');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final recorded = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        recorded.add(call);
        if (call.method == 'openOverlaySettings') {
          return true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const methodGateway = MethodChannelAndroidPermissionGateway(
        forceChannel: true,
      );
      expect(await methodGateway.openOverlaySettings(), isTrue);
      expect(recorded.map((c) => c.method), ['openOverlaySettings']);

      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'overlay_unavailable');
      });
      expect(await methodGateway.openOverlaySettings(), isFalse);

      messenger.setMockMethodCallHandler(channel, null);
      expect(await methodGateway.openOverlaySettings(), isFalse);
    },
  );
}
