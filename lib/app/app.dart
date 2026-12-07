import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:scamshield_mobile/app/auth_state.dart';
import 'package:scamshield_mobile/app/user_quota_state.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/repositories/dispute_repository.dart';
import 'package:scamshield_mobile/data/repositories/my_reports_repository.dart';
import 'package:scamshield_mobile/data/repositories/user_quota_repository.dart';
import 'package:scamshield_mobile/ui/home/home_screen.dart';
import '../data/services/dispute_api_service.dart';
import '../data/services/my_reports_api_service.dart';
import '../data/services/user_quota_api_service.dart';

class ScamShieldApp extends StatelessWidget {
  const ScamShieldApp({
    super.key,
    this.authRepository,
    this.userQuotaRepository,
    this.disputeRepository,
    this.myReportsRepository,
    this.restoreSessionOnStart = true,
  });

  final AuthRepository? authRepository;
  final UserQuotaRepository? userQuotaRepository;
  final DisputeRepository? disputeRepository;
  final MyReportsRepository? myReportsRepository;
  final bool restoreSessionOnStart;

  @override
  Widget build(BuildContext context) {
    final repository = authRepository ?? AuthRepository();

    return MultiProvider(
      providers: [
        ListenableProvider<ValueNotifier<ThemeMode>>(
          create: (_) => ValueNotifier(ThemeMode.light),
          dispose: (_, mode) => mode.dispose(),
        ),
        Provider<AuthRepository>.value(value: repository),
        ChangeNotifierProvider<AuthState>(
          create: (_) {
            final state = AuthState(authRepository: repository);
            if (restoreSessionOnStart) {
              state.initialize();
            }
            return state;
          },
        ),
        Provider<UserQuotaRepository>(
          create: (context) =>
              userQuotaRepository ??
              UserQuotaRepository(
                apiService: UserQuotaApiService(
                  resolveToken: context.read<AuthState>().resolveAccessToken,
                ),
              ),
        ),
        Provider<DisputeRepository>(
          create: (context) =>
              disputeRepository ??
              DisputeRepository(
                apiService: DisputeApiService(
                  resolveToken: context.read<AuthState>().resolveAccessToken,
                ),
              ),
        ),
        Provider<MyReportsRepository>(
          create: (context) =>
              myReportsRepository ??
              MyReportsRepository(
                apiService: MyReportsApiService(
                  resolveToken: context.read<AuthState>().resolveAccessToken,
                ),
              ),
        ),
        ChangeNotifierProxyProvider<AuthState, UserQuotaState>(
          create: (context) => UserQuotaState(
            quotaRepository: context.read<UserQuotaRepository>(),
          ),
          update: (context, authState, quotaState) {
            final state =
                quotaState ??
                UserQuotaState(
                  quotaRepository: context.read<UserQuotaRepository>(),
                );
            state.syncAccessToken(authState.session?.accessToken);
            return state;
          },
        ),
      ],
      child: Consumer<ValueNotifier<ThemeMode>>(
        builder: (_, mode, _) => MaterialApp(
          title: 'ScamShield',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: mode.value,
          home: const HomeScreen(),
        ),
      ),
    );
  }
}
