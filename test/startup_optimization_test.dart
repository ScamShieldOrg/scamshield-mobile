import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:scamshield_mobile/app/app.dart';
import 'package:scamshield_mobile/app/android_permissions.dart';
import 'package:scamshield_mobile/app/auth_state.dart';
import 'package:scamshield_mobile/app/main_tab_controller.dart';
import 'package:scamshield_mobile/app/share_check_channel.dart';
import 'package:scamshield_mobile/data/models/auth_session.dart';
import 'package:scamshield_mobile/data/models/auth_user.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/services/auth_api_service.dart';
import 'package:scamshield_mobile/data/services/report_service.dart';
import 'package:scamshield_mobile/data/services/session_storage_service.dart';
import 'package:scamshield_mobile/ui/home/home_screen.dart';
import 'package:scamshield_mobile/ui/home/scam_check_card.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_models.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_screen.dart';
import 'package:scamshield_mobile/ui/report/report_screen.dart';
import 'package:scamshield_mobile/ui/shared/scam_shield_startup_splash.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_logo.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_navigation.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_channel.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_models.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_screen.dart';

class _CountingSmsGateway implements SmsAnalysisGateway {
  final _events = StreamController<String>.broadcast();
  int getStatusCalls = 0;

  void dispose() => _events.close();

  @override
  Stream<String> get events => _events.stream;

  @override
  Future<SmsAnalysisSnapshot> getStatus() async {
    getStatusCalls++;
    return const SmsAnalysisSnapshot(
      smsEnabled: true,
      zaloEnabled: false,
      zaloWhitelist: [],
      apiBaseUrl: 'http://localhost:8080/api',
      smsPermissionGranted: true,
      notificationPermissionGranted: true,
      notificationListenerEnabled: false,
      watchedSenders: [
        WatchedSmsSenderSummary(canonicalSender: '1899', rawSender: '1899'),
      ],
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

class _StubCallGateway implements CallAnalysisGateway {
  final _events = StreamController<String>.broadcast();
  void dispose() => _events.close();

  @override
  Stream<String> get events => _events.stream;
  @override
  Future<CallAnalysisSnapshot> getStatus() async => const CallAnalysisSnapshot(
    autoSyncEnabled: true,
    apiBaseUrl: 'http://localhost:8080/api',
    recordingTreeUri: '',
    lastScanStatus: '',
    phoneStateGranted: true,
    callLogGranted: true,
    audioGranted: true,
    notificationGranted: true,
    callScreeningRoleAvailable: true,
    callScreeningRoleHeld: true,
    callScreeningEnabled: true,
    contactsPermissionGranted: true,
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
  }) async => numbers;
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
  Future<String?> consumePendingOpenCallId() async => null;
  @override
  Future<PendingBlockedHistoryRequest?>
  consumePendingOpenBlockedHistory() async => null;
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
  group('ScamShieldStartupSplash', () {
    testWidgets(
      'renders logo, progress indicator, and green branding for light and dark platform brightness',
      (tester) async {
        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(platformBrightness: Brightness.light),
            child: MaterialApp(home: ScamShieldStartupSplash()),
          ),
        );

        expect(find.byType(ScamShieldLogo), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        final lightText = tester.widget<Text>(find.text('ScamShield VN'));
        expect(lightText.style?.color, ScamShieldStartupSplash.lightBrandColor);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          ScamShieldStartupSplash.lightBackground,
        );

        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(platformBrightness: Brightness.dark),
            child: MaterialApp(home: ScamShieldStartupSplash()),
          ),
        );

        final darkText = tester.widget<Text>(find.text('ScamShield VN'));
        expect(darkText.style?.color, ScamShieldStartupSplash.darkBrandColor);
        expect(
          tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          ScamShieldStartupSplash.darkBackground,
        );
      },
    );
  });

  group('Cache-first AuthState.initialize', () {
    const cachedSession = AuthSession(
      accessToken: 'cached-access',
      refreshToken: 'cached-refresh',
      user: AuthUser(
        id: 7,
        username: 'member@test.vn',
        fullName: 'Cached Name',
        role: 'REGISTERED_USER',
      ),
      rememberMe: true,
    );

    test(
      'emits cached session immediately before /auth/me resolves, then updates profile in background',
      () async {
        final meCompleter = Completer<http.Response>();
        final storage = InMemorySessionStorageService();
        await storage.saveSession(cachedSession);

        final authState = AuthState(
          authRepository: AuthRepository(
            storageService: storage,
            apiService: AuthApiService(
              baseUrl: 'http://localhost:8080/api',
              client: MockClient((request) {
                expect(request.url.path, endsWith('/auth/me'));
                return meCompleter.future;
              }),
            ),
          ),
        );
        addTearDown(authState.dispose);

        await authState.initialize();

        expect(authState.status, AuthStatus.authenticated);
        expect(authState.session?.accessToken, 'cached-access');
        expect(authState.user?.fullName, 'Cached Name');
        expect(authState.isBusy, isFalse);

        meCompleter.complete(
          http.Response(
            jsonEncode({
              'isSuccess': true,
              'data': {
                'id': 7,
                'username': 'member@test.vn',
                'fullName': 'Fresh Server Name',
                'role': 'REGISTERED_USER',
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        );
        await authState.pendingRevalidation;

        expect(authState.status, AuthStatus.authenticated);
        expect(authState.user?.fullName, 'Fresh Server Name');
        expect(
          (await storage.readSession())?.user.fullName,
          'Fresh Server Name',
        );
      },
    );

    test(
      'clears cached session and switches to unauthenticated when background revalidation is rejected (401)',
      () async {
        final gate = Completer<void>();
        final storage = InMemorySessionStorageService();
        await storage.saveSession(cachedSession);

        final authState = AuthState(
          authRepository: AuthRepository(
            storageService: storage,
            apiService: AuthApiService(
              baseUrl: 'http://localhost:8080/api',
              client: MockClient((_) async {
                await gate.future;
                return http.Response('{}', 401);
              }),
            ),
          ),
        );
        addTearDown(authState.dispose);

        await authState.initialize();
        expect(authState.status, AuthStatus.authenticated);

        gate.complete();
        await authState.pendingRevalidation;

        expect(authState.status, AuthStatus.unauthenticated);
        expect(authState.session, isNull);
        expect(await storage.readSession(), isNull);
      },
    );

    test(
      'preserves cached session when background refresh fails due to transient network error',
      () async {
        final gate = Completer<void>();
        final storage = InMemorySessionStorageService();
        await storage.saveSession(cachedSession);

        final authState = AuthState(
          authRepository: AuthRepository(
            storageService: storage,
            apiService: AuthApiService(
              baseUrl: 'http://localhost:8080/api',
              client: MockClient((request) async {
                await gate.future;
                if (request.url.path.endsWith('/auth/me')) {
                  return http.Response('{}', 401);
                }
                throw http.ClientException('Offline');
              }),
            ),
          ),
        );
        addTearDown(authState.dispose);

        await authState.initialize();
        expect(authState.status, AuthStatus.authenticated);

        gate.complete();
        await authState.pendingRevalidation;

        expect(authState.status, AuthStatus.authenticated);
        expect(authState.session?.accessToken, 'cached-access');
        expect((await storage.readSession())?.refreshToken, 'cached-refresh');
      },
    );

    for (final staleStatus in [200, 401]) {
      test(
        'delayed startup revalidation ($staleStatus) does not overwrite credentials renewed meanwhile',
        () async {
          final gate = Completer<void>();
          final refreshTokensUsed = <String?>[];
          final storage = InMemorySessionStorageService();
          await storage.saveSession(cachedSession);

          http.Response profile() => http.Response(
            jsonEncode({
              'isSuccess': true,
              'data': {
                'id': 7,
                'username': 'member@test.vn',
                'fullName': 'Cached Name',
                'role': 'REGISTERED_USER',
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );

          final authState = AuthState(
            authRepository: AuthRepository(
              storageService: storage,
              apiService: AuthApiService(
                baseUrl: 'http://localhost:8080/api',
                client: MockClient((request) async {
                  if (request.url.path.endsWith('/auth/refresh-token')) {
                    refreshTokensUsed.add(request.headers['Cookie']);
                    return http.Response(
                      jsonEncode({
                        'isSuccess': true,
                        'data': {'accessToken': 'renewed-access'},
                      }),
                      200,
                      headers: {
                        'content-type': 'application/json; charset=utf-8',
                        'set-cookie': 'refreshToken=renewed-refresh; Path=/',
                      },
                    );
                  }
                  if (request.headers['Authorization'] ==
                      'Bearer cached-access') {
                    await gate.future;
                    return staleStatus == 200
                        ? profile()
                        : http.Response('{}', 401);
                  }
                  return profile();
                }),
              ),
            ),
          );
          addTearDown(authState.dispose);

          await authState.initialize();
          expect(authState.session?.accessToken, 'cached-access');

          final renewedToken = await authState.resolveAccessToken(
            'cached-access',
            rejected: true,
          );
          expect(renewedToken, 'renewed-access');

          gate.complete();
          await authState.pendingRevalidation;

          final stored = await storage.readSession();
          expect(stored?.accessToken, 'renewed-access');
          expect(stored?.refreshToken, 'renewed-refresh');
          expect(authState.status, AuthStatus.authenticated);
          expect(authState.session?.accessToken, 'renewed-access');
          expect(authState.session?.refreshToken, 'renewed-refresh');
          expect(refreshTokensUsed, ['refreshToken=cached-refresh']);
        },
      );
    }
  });

  group('ScamCheckCard deferred quota load', () {
    const guestChannel = MethodChannel('scamshield/guest_session');

    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(guestChannel, (call) async => null);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(guestChannel, null);
    });

    testWidgets(
      'skips guest HTTP calls while deferQuotaLoad is true and fetches once when ready',
      (tester) async {
        final requests = <String>[];

        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              const MaterialApp(
                home: Scaffold(body: ScamCheckCard(deferQuotaLoad: true)),
              ),
            );
            await tester.pump();
            expect(requests, isEmpty);

            await tester.pumpWidget(
              const MaterialApp(
                home: Scaffold(body: ScamCheckCard(deferQuotaLoad: false)),
              ),
            );
            await tester.pumpAndSettle();

            expect(requests, hasLength(2));
            expect(requests.first, contains('guest'));
            expect(requests.last, contains('quota'));
          },
          () => MockClient((request) async {
            requests.add(request.url.path);
            if (!request.url.path.contains('quota')) {
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': {'sessionToken': 'guest-tok'},
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {'remaining': 3, 'limit': 3},
              }),
              200,
            );
          }),
        );
      },
    );

    testWidgets(
      'skips guest HTTP calls completely when auth resolves to authenticated token',
      (tester) async {
        final requests = <String>[];

        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              const MaterialApp(
                home: Scaffold(body: ScamCheckCard(deferQuotaLoad: true)),
              ),
            );
            await tester.pump();
            expect(requests, isEmpty);

            await tester.pumpWidget(
              const MaterialApp(
                home: Scaffold(
                  body: ScamCheckCard(
                    accessToken: 'member-token',
                    deferQuotaLoad: false,
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(requests, ['/api/users/me/scam-check-quota']);
          },
          () => MockClient((request) async {
            requests.add(request.url.path);
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {'remaining': 9, 'limit': 10, 'used': 1},
              }),
              200,
            );
          }),
        );
      },
    );
  });

  group('ReportService memory cache', () {
    setUp(ReportService.clearAllCacheForTesting);
    tearDown(ReportService.clearAllCacheForTesting);

    test(
      'caches regions across calls while always fetching fresh categories',
      () async {
        var regionCalls = 0;
        var categoryCalls = 0;

        await http.runWithClient(
          () async {
            final service = ReportService();
            final regions1 = await service.regions();
            final regions2 = await service.regions();
            expect(regions1, hasLength(1));
            expect(regions2, same(regions1));
            expect(regionCalls, 1);

            final categories1 = await service.categories('tok');
            final categories2 = await service.categories('tok');
            expect(categories1, hasLength(1));
            expect(categories2, hasLength(1));
            expect(categoryCalls, 2);
          },
          () => MockClient((request) async {
            if (request.url.path.endsWith('/dashboard/filters')) {
              regionCalls++;
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': {
                    'regions': [
                      {'code': 'HN', 'name': 'Hà Nội'},
                    ],
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (request.url.path.endsWith('/user/reports/categories')) {
              categoryCalls++;
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': [
                    {'code': 'IMPERSONATION', 'name': 'Giả danh'},
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response('{}', 404);
          }),
        );
      },
    );
  });

  group('HomeScreen Lazy IndexedStack tab switching', () {
    setUp(ReportService.clearAllCacheForTesting);
    tearDown(ReportService.clearAllCacheForTesting);

    testWidgets(
      'lazily mounts tabs, keeps SmsAnalysisScreen alive without re-fetching, and confirms Report draft discard',
      (tester) async {
        tester.view.physicalSize = const Size(400, 840);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        var verifySessionCalls = 0;
        var regionCalls = 0;
        var categoryCalls = 0;
        final smsGateway = _CountingSmsGateway();
        final tabController = MainTabController();
        final authState =
            AuthState(
              authRepository: AuthRepository(
                storageService: InMemorySessionStorageService(),
                apiService: AuthApiService(
                  baseUrl: 'http://localhost:8080/api',
                  client: MockClient((request) async {
                    if (request.url.path.endsWith('/auth/me')) {
                      verifySessionCalls++;
                    }
                    return http.Response('{}', 200);
                  }),
                ),
              ),
            )..setAuthenticatedSession(
              const AuthSession(
                accessToken: 'jwt-member',
                user: AuthUser(
                  id: 7,
                  username: 'member@test.vn',
                  role: 'REGISTERED_USER',
                ),
                rememberMe: true,
              ),
            );
        addTearDown(() {
          smsGateway.dispose();
          tabController.dispose();
          authState.dispose();
        });

        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              MultiProvider(
                providers: [
                  ChangeNotifierProvider<AuthState>.value(value: authState),
                  ChangeNotifierProvider<MainTabController>.value(
                    value: tabController,
                  ),
                  Provider<SmsAnalysisGateway>.value(value: smsGateway),
                ],
                child: const MaterialApp(home: HomeScreen()),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.byType(SmsAnalysisScreen), findsNothing);
            expect(find.byType(ReportScreen), findsNothing);

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Tin nhắn'),
              ),
            );
            await tester.pumpAndSettle();

            expect(find.byType(SmsAnalysisScreen), findsOneWidget);
            expect(verifySessionCalls, 0);
            final initialStatusCalls = smsGateway.getStatusCalls;

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Kiểm tra'),
              ),
            );
            await tester.pumpAndSettle();

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Tin nhắn'),
              ),
            );
            await tester.pumpAndSettle();

            expect(smsGateway.getStatusCalls, initialStatusCalls);
            expect(verifySessionCalls, 0);

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Báo cáo'),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.byType(ReportScreen), findsOneWidget);
            expect(regionCalls, 1);
            expect(categoryCalls, 1);

            // Leave Report without draft: no confirmation dialog.
            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Kiểm tra'),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('Bỏ báo cáo đang soạn?'), findsNothing);
            expect(tabController.currentTab, ScamShieldTab.check);

            // Return to Report: regions stay cached (1), categories refresh fresh (2).
            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Báo cáo'),
              ),
            );
            await tester.pumpAndSettle();
            expect(regionCalls, 1);
            expect(categoryCalls, 2);

            final phoneChoice = find.descendant(
              of: find.byType(ReportScreen),
              matching: find.text('Số điện thoại / Hotline'),
            );
            await tester.ensureVisible(phoneChoice.first);
            await tester.pumpAndSettle();
            await tester.tap(phoneChoice.first);
            await tester.pumpAndSettle();

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Tin nhắn'),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('Bỏ báo cáo đang soạn?'), findsOneWidget);

            await tester.tap(find.text('Ở lại'));
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.report);

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Tin nhắn'),
              ),
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('Bỏ báo cáo'));
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.smsAnalysis);
            expect(find.byType(ReportScreen), findsNothing);
          },
          () => MockClient((request) async {
            if (request.url.path.endsWith('/dashboard/filters')) {
              regionCalls++;
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': {
                    'regions': [
                      {'code': 'HN', 'name': 'Hà Nội'},
                    ],
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (request.url.path.endsWith('/user/reports/categories')) {
              categoryCalls++;
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': [
                    {'code': 'IMPERSONATION', 'name': 'Giả danh'},
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {'remaining': 9, 'limit': 10, 'used': 1},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
      },
    );

    testWidgets(
      'supports Facebook-style horizontal swipe between tabs, confirms Report draft on swipe, and blocks swipe for guests',
      (tester) async {
        tester.view.physicalSize = const Size(400, 840);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final smsGateway = _CountingSmsGateway();
        final callGateway = _StubCallGateway();
        final tabController = MainTabController();
        final authState =
            AuthState(
              authRepository: AuthRepository(
                storageService: InMemorySessionStorageService(),
              ),
            )..setAuthenticatedSession(
              const AuthSession(
                accessToken: 'jwt-member',
                user: AuthUser(
                  id: 7,
                  username: 'member@test.vn',
                  role: 'REGISTERED_USER',
                ),
                rememberMe: true,
              ),
            );
        addTearDown(() {
          smsGateway.dispose();
          callGateway.dispose();
          tabController.dispose();
          authState.dispose();
        });

        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              MultiProvider(
                providers: [
                  ChangeNotifierProvider<AuthState>.value(value: authState),
                  ChangeNotifierProvider<MainTabController>.value(
                    value: tabController,
                  ),
                  Provider<SmsAnalysisGateway>.value(value: smsGateway),
                  Provider<CallAnalysisGateway>.value(value: callGateway),
                ],
                child: const MaterialApp(home: HomeScreen()),
              ),
            );
            await tester.pumpAndSettle();

            expect(tabController.currentTab, ScamShieldTab.check);

            // Swipe left on Kiểm tra -> Cuộc gọi (tab to the right).
            await tester.fling(
              find.byType(PageView),
              const Offset(-300, 0),
              1000,
            );
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.callAnalysis);
            expect(find.byType(CallAnalysisScreen), findsOneWidget);
            final callFabRect = tester.getRect(
              find.byKey(const Key('call_analysis_blocked_history_fab')),
            );
            final navRect = tester.getRect(
              find.byKey(const Key('scamshield_liquid_glass_nav')),
            );
            expect(callFabRect.bottom, lessThanOrEqualTo(navRect.top));

            // Swipe right -> back to Kiểm tra.
            await tester.fling(
              find.byType(PageView),
              const Offset(300, 0),
              1000,
            );
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.check);

            // Swipe right again -> Tin nhắn (tab to the left).
            await tester.fling(
              find.byType(PageView),
              const Offset(300, 0),
              1000,
            );
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.smsAnalysis);
            expect(find.byType(SmsAnalysisScreen), findsOneWidget);
            final smsFabRect = tester.getRect(
              find.byKey(const Key('sms_add_watched_fab')),
            );
            expect(smsFabRect.bottom, lessThanOrEqualTo(navRect.top));

            // Switch to Báo cáo, create a draft, then swipe left -> confirm dialog.
            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Báo cáo'),
              ),
            );
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.report);

            final phoneChoice = find.descendant(
              of: find.byType(ReportScreen),
              matching: find.text('Số điện thoại / Hotline'),
            );
            await tester.ensureVisible(phoneChoice.first);
            await tester.pumpAndSettle();
            await tester.tap(phoneChoice.first);
            await tester.pumpAndSettle();

            await tester.fling(
              find.byType(PageView),
              const Offset(-300, 0),
              1000,
            );
            await tester.pumpAndSettle();
            expect(find.text('Bỏ báo cáo đang soạn?'), findsOneWidget);

            await tester.tap(find.text('Ở lại'));
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.report);

            await tester.fling(
              find.byType(PageView),
              const Offset(-300, 0),
              1000,
            );
            await tester.pumpAndSettle();
            await tester.tap(find.text('Bỏ báo cáo'));
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.smsAnalysis);
            expect(find.byType(ReportScreen), findsNothing);
          },
          () => MockClient((request) async {
            if (request.url.path.endsWith('/dashboard/filters')) {
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': {
                    'regions': [
                      {'code': 'HN', 'name': 'Hà Nội'},
                    ],
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (request.url.path.endsWith('/user/reports/categories')) {
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': [
                    {'code': 'IMPERSONATION', 'name': 'Giả danh'},
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {'remaining': 9, 'limit': 10, 'used': 1},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
      },
    );

    testWidgets(
      'incoming Share Check event while on Tin nhắn tab switches back to Kiểm tra and pastes text',
      (tester) async {
        tester.view.physicalSize = const Size(400, 840);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final smsGateway = _CountingSmsGateway();
        final callGateway = _StubCallGateway();
        final shareEvents = StreamController<SharedCheckEvent>.broadcast();
        final shareGateway = _TestShareGateway(shareEvents);
        final storage = InMemorySessionStorageService();
        await storage.saveSession(
          const AuthSession(
            accessToken: 'jwt-member',
            user: AuthUser(
              id: 7,
              username: 'member@test.vn',
              role: 'REGISTERED_USER',
            ),
            rememberMe: true,
          ),
        );
        addTearDown(() {
          smsGateway.dispose();
          callGateway.dispose();
          shareEvents.close();
        });

        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              ScamShieldApp(
                authRepository: AuthRepository(storageService: storage),
                restoreSessionOnStart: true,
                permissionGateway: _ReadyPermissionGateway(),
                smsAnalysisGateway: smsGateway,
                callAnalysisGateway: callGateway,
                shareCheckGateway: shareGateway,
              ),
            );
            await tester.pumpAndSettle();

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Tin nhắn'),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester
                  .widget<ScamShieldNavigation>(
                    find.byType(ScamShieldNavigation),
                  )
                  .selected,
              ScamShieldTab.smsAnalysis,
            );

            shareEvents.add(
              const SharedCheckReady(
                id: 99,
                source: SharedCheckSource.text,
                text: 'Ma OTP xac thuc GD la 439967',
              ),
            );
            await tester.pumpAndSettle();

            expect(
              tester
                  .widget<ScamShieldNavigation>(
                    find.byType(ScamShieldNavigation),
                  )
                  .selected,
              ScamShieldTab.check,
            );
            expect(find.text('Ma OTP xac thuc GD la 439967'), findsOneWidget);
          },
          () => MockClient((request) async {
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {
                  'id': 7,
                  'username': 'member@test.vn',
                  'role': 'REGISTERED_USER',
                  'remaining': 9,
                  'limit': 10,
                  'used': 1,
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
      },
    );

    test('MainTabController maintains deduplicated MRU tab back stack', () {
      final controller = MainTabController();
      expect(controller.currentTab, ScamShieldTab.check);
      expect(controller.canPopTab, isFalse);
      expect(controller.tabHistory, [ScamShieldTab.check]);

      controller.selectTab(ScamShieldTab.smsAnalysis);
      controller.selectTab(ScamShieldTab.callAnalysis);
      controller.selectTab(ScamShieldTab.smsAnalysis);
      controller.selectTab(ScamShieldTab.report);
      expect(controller.tabHistory, [
        ScamShieldTab.check,
        ScamShieldTab.callAnalysis,
        ScamShieldTab.smsAnalysis,
        ScamShieldTab.report,
      ]);

      expect(controller.popTab(), isTrue);
      expect(controller.currentTab, ScamShieldTab.smsAnalysis);
      expect(controller.popTab(), isTrue);
      expect(controller.currentTab, ScamShieldTab.callAnalysis);
      expect(controller.popTab(), isTrue);
      expect(controller.currentTab, ScamShieldTab.check);
      expect(controller.canPopTab, isFalse);
      expect(controller.popTab(), isFalse);

      // Revisiting Kiểm tra keeps it as a peer in MRU history.
      controller.selectTab(ScamShieldTab.smsAnalysis);
      controller.selectTab(ScamShieldTab.check);
      expect(controller.tabHistory, [
        ScamShieldTab.smsAnalysis,
        ScamShieldTab.check,
      ]);
      expect(controller.popTab(), isTrue);
      expect(controller.currentTab, ScamShieldTab.smsAnalysis);
      expect(controller.canPopTab, isFalse);

      controller.resetProtectedTabs();
      expect(controller.tabHistory, [ScamShieldTab.check]);
    });

    testWidgets(
      'system Back navigates to previous tab in MRU history instead of always returning to Kiểm tra',
      (tester) async {
        tester.view.physicalSize = const Size(400, 840);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final smsGateway = _CountingSmsGateway();
        final callGateway = _StubCallGateway();
        final tabController = MainTabController();
        final authState =
            AuthState(
              authRepository: AuthRepository(
                storageService: InMemorySessionStorageService(),
              ),
            )..setAuthenticatedSession(
              const AuthSession(
                accessToken: 'jwt-member',
                user: AuthUser(
                  id: 7,
                  username: 'member@test.vn',
                  role: 'REGISTERED_USER',
                ),
                rememberMe: true,
              ),
            );
        addTearDown(() {
          smsGateway.dispose();
          callGateway.dispose();
          tabController.dispose();
          authState.dispose();
        });

        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              MultiProvider(
                providers: [
                  ChangeNotifierProvider<AuthState>.value(value: authState),
                  ChangeNotifierProvider<MainTabController>.value(
                    value: tabController,
                  ),
                  Provider<SmsAnalysisGateway>.value(value: smsGateway),
                  Provider<CallAnalysisGateway>.value(value: callGateway),
                ],
                child: const MaterialApp(home: HomeScreen()),
              ),
            );
            await tester.pumpAndSettle();

            // Kiểm tra -> Tin nhắn -> Báo cáo
            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Tin nhắn'),
              ),
            );
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.smsAnalysis);

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Báo cáo'),
              ),
            );
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.report);

            // Back from Báo cáo returns to Tin nhắn (previous tab), not Kiểm tra.
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.smsAnalysis);

            // Back again returns to Kiểm tra.
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.check);

            // Kiểm tra -> Cuộc gọi -> Kiểm tra; Back returns to Cuộc gọi.
            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Cuộc gọi'),
              ),
            );
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.callAnalysis);

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Kiểm tra'),
              ),
            );
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.check);

            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(tabController.currentTab, ScamShieldTab.callAnalysis);
          },
          () => MockClient((request) async {
            if (request.url.path.endsWith('/dashboard/filters')) {
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': {
                    'regions': [
                      {'code': 'HN', 'name': 'Hà Nội'},
                    ],
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (request.url.path.endsWith('/user/reports/categories')) {
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': [
                    {'code': 'IMPERSONATION', 'name': 'Giả danh'},
                  ],
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {'remaining': 9, 'limit': 10, 'used': 1},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
      },
    );

    testWidgets(
      'embedded ReportForm selects Kiểm tra instead of popping HomeScreen when session-expired dialog is cancelled',
      (tester) async {
        tester.view.physicalSize = const Size(400, 840);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final smsGateway = _CountingSmsGateway();
        final callGateway = _StubCallGateway();
        final tabController = MainTabController();
        final authState =
            AuthState(
              authRepository: AuthRepository(
                storageService: InMemorySessionStorageService(),
              ),
            )..setAuthenticatedSession(
              const AuthSession(
                accessToken: 'expired-member-token',
                user: AuthUser(
                  id: 7,
                  username: 'member@test.vn',
                  role: 'REGISTERED_USER',
                ),
                rememberMe: true,
              ),
            );
        addTearDown(() {
          smsGateway.dispose();
          callGateway.dispose();
          tabController.dispose();
          authState.dispose();
        });

        await http.runWithClient(
          () async {
            await tester.pumpWidget(
              MultiProvider(
                providers: [
                  ChangeNotifierProvider<AuthState>.value(value: authState),
                  ChangeNotifierProvider<MainTabController>.value(
                    value: tabController,
                  ),
                  Provider<SmsAnalysisGateway>.value(value: smsGateway),
                  Provider<CallAnalysisGateway>.value(value: callGateway),
                ],
                child: const MaterialApp(home: HomeScreen()),
              ),
            );
            await tester.pumpAndSettle();

            await tester.tap(
              find.descendant(
                of: find.byType(ScamShieldNavigation),
                matching: find.text('Báo cáo'),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.text('Phiên đăng nhập đã hết hạn'), findsOneWidget);

            await tester.tap(find.text('Hủy'));
            await tester.pumpAndSettle();

            expect(find.byType(HomeScreen), findsOneWidget);
            expect(tabController.currentTab, ScamShieldTab.check);
          },
          () => MockClient((request) async {
            if (request.url.path.endsWith('/user/reports/categories')) {
              return http.Response('{}', 401);
            }
            if (request.url.path.endsWith('/dashboard/filters')) {
              return http.Response(
                jsonEncode({
                  'isSuccess': true,
                  'data': {
                    'regions': [
                      {'code': 'HN', 'name': 'Hà Nội'},
                    ],
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(
              jsonEncode({
                'isSuccess': true,
                'data': {'remaining': 9, 'limit': 10, 'used': 1},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        );
      },
    );
  });
}

class _TestShareGateway implements ShareCheckGateway {
  _TestShareGateway(this._controller);
  final StreamController<SharedCheckEvent> _controller;

  @override
  Stream<SharedCheckEvent> get events => _controller.stream;

  @override
  Future<SharedCheckEvent?> consumePendingShare() async => null;

  @override
  Future<void> acknowledgeShare(int id) async {}
}

class _ReadyPermissionGateway implements AndroidPermissionGateway {
  static const _ready = AndroidPermissionSnapshot(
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
  );

  @override
  Future<AndroidPermissionSnapshot> getStatus() async => _ready;

  @override
  Future<AndroidPermissionSnapshot> setTermsAccepted(bool accepted) async =>
      _ready;

  @override
  Future<AndroidPermissionSnapshot> requestScope(
    AndroidPermissionScope scope,
  ) async => _ready;

  @override
  Future<AndroidPermissionSnapshot> requestCallScreeningRole() async => _ready;

  @override
  Future<bool> openNotificationListenerSettings() async => true;

  @override
  Future<bool> openOverlaySettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;
}
