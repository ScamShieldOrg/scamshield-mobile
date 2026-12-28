import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scamshield_mobile/app/auth_state.dart';
import 'package:scamshield_mobile/data/models/auth_session.dart';
import 'package:scamshield_mobile/data/models/auth_user.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/services/auth_api_service.dart';
import 'package:scamshield_mobile/data/services/session_storage_service.dart';
import 'package:scamshield_mobile/ui/home/scam_check_card.dart';
import 'package:scamshield_mobile/ui/shared/scam_shield_startup_splash.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_logo.dart';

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
}
