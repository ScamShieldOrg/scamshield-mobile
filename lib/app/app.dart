import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:scamshield_mobile/app/auth_state.dart';
import 'package:scamshield_mobile/app/user_quota_state.dart';
import 'package:scamshield_mobile/core/config/api_config.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/repositories/dispute_repository.dart';
import 'package:scamshield_mobile/data/repositories/my_reports_repository.dart';
import 'package:scamshield_mobile/data/repositories/user_quota_repository.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/home/home_screen.dart';
import '../data/services/dispute_api_service.dart';
import '../data/services/my_reports_api_service.dart';
import '../data/services/user_quota_api_service.dart';

class ScamShieldApp extends StatefulWidget {
  const ScamShieldApp({
    super.key,
    this.authRepository,
    this.userQuotaRepository,
    this.disputeRepository,
    this.myReportsRepository,
    this.restoreSessionOnStart = true,
    this.callAnalysisGateway = const MethodChannelCallAnalysisGateway(),
  });

  final AuthRepository? authRepository;
  final UserQuotaRepository? userQuotaRepository;
  final DisputeRepository? disputeRepository;
  final MyReportsRepository? myReportsRepository;
  final bool restoreSessionOnStart;
  final CallAnalysisGateway callAnalysisGateway;

  @override
  State<ScamShieldApp> createState() => _ScamShieldAppState();
}

class _ScamShieldAppState extends State<ScamShieldApp> {
  static const _openCallDetailPrefix = 'open_call_detail:';

  final _navigatorKey = GlobalKey<NavigatorState>();
  final Set<String> _activeCallDetailIds = <String>{};

  late final AuthRepository _authRepository;
  late final UserQuotaRepository _userQuotaRepository;
  late final DisputeRepository _disputeRepository;
  late final MyReportsRepository _myReportsRepository;
  late final ValueNotifier<ThemeMode> _themeMode;
  late final AuthState _authState;

  StreamSubscription<String>? _callEventSub;

  @override
  void initState() {
    super.initState();
    _authRepository = widget.authRepository ?? AuthRepository();
    _authState = AuthState(authRepository: _authRepository);
    _userQuotaRepository =
        widget.userQuotaRepository ??
        UserQuotaRepository(
          apiService: UserQuotaApiService(
            resolveToken: _authState.resolveAccessToken,
          ),
        );
    _disputeRepository =
        widget.disputeRepository ??
        DisputeRepository(
          apiService: DisputeApiService(
            resolveToken: _authState.resolveAccessToken,
          ),
        );
    _myReportsRepository =
        widget.myReportsRepository ??
        MyReportsRepository(
          apiService: MyReportsApiService(
            resolveToken: _authState.resolveAccessToken,
          ),
        );
    _themeMode = ValueNotifier(ThemeMode.light);
    if (widget.restoreSessionOnStart) {
      _authState.initialize();
    }

    _subscribeCallEvents();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _consumePendingOpenCall();
    });
  }

  @override
  void didUpdateWidget(covariant ScamShieldApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.callAnalysisGateway != widget.callAnalysisGateway) {
      _callEventSub?.cancel();
      _subscribeCallEvents();
    }
  }

  @override
  void dispose() {
    _callEventSub?.cancel();
    _authState.dispose();
    _themeMode.dispose();
    super.dispose();
  }

  void _subscribeCallEvents() {
    _callEventSub = widget.callAnalysisGateway.events.listen((event) {
      if (!event.startsWith(_openCallDetailPrefix)) return;
      final recordId = event.substring(_openCallDetailPrefix.length).trim();
      if (recordId.isNotEmpty) {
        _openCallDetailById(recordId);
      }
    });
  }

  Future<void> _consumePendingOpenCall() async {
    if (!mounted) return;
    try {
      final pendingId =
          await widget.callAnalysisGateway.consumePendingOpenCallId();
      if (!mounted || pendingId == null || pendingId.trim().isEmpty) return;
      await _openCallDetailById(pendingId.trim());
    } catch (_) {
      // Ignored when native platform channel is unavailable.
    }
  }

  Future<void> _openCallDetailById(String recordId) async {
    if (recordId.isEmpty || !_activeCallDetailIds.add(recordId)) {
      return;
    }
    try {
      final snapshot = await widget.callAnalysisGateway.getStatus();
      if (!mounted) return;
      final item = snapshot.analyzedCalls
          .where((entry) => entry.id == recordId)
          .firstOrNull;
      final navigator = _navigatorKey.currentState;
      if (item == null || navigator == null) return;

      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => CallAnalysisDetailScreen(
            initialRecord: item,
            gateway: widget.callAnalysisGateway,
            initialBlacklisted: snapshot.isNumberBlacklisted(item.callNumber),
            initialCallScreeningRoleHeld: snapshot.callScreeningRoleHeld,
            accessToken: _authState.session?.accessToken,
          ),
        ),
      );
    } catch (_) {
      // Ignored on MissingPluginException or channel failures.
    } finally {
      _activeCallDetailIds.remove(recordId);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ListenableProvider<ValueNotifier<ThemeMode>>.value(value: _themeMode),
        Provider<AuthRepository>.value(value: _authRepository),
        Provider<UserQuotaRepository>.value(value: _userQuotaRepository),
        Provider<DisputeRepository>.value(value: _disputeRepository),
        Provider<MyReportsRepository>.value(value: _myReportsRepository),
        ChangeNotifierProvider<AuthState>.value(value: _authState),
        ChangeNotifierProxyProvider<AuthState, UserQuotaState>(
          create: (_) => UserQuotaState(quotaRepository: _userQuotaRepository),
          update: (_, authState, quotaState) {
            final state =
                quotaState ??
                UserQuotaState(quotaRepository: _userQuotaRepository);
            final token = authState.session?.accessToken;
            state.syncAccessToken(token);
            String? configuredApiBase;
            try {
              configuredApiBase = ApiConfig.baseUrl;
            } catch (_) {}
            widget.callAnalysisGateway.setAuthToken(
              token,
              apiBaseUrl: configuredApiBase,
            );
            return state;
          },
        ),
      ],
      child: Consumer<ValueNotifier<ThemeMode>>(
        builder: (_, mode, _) => MaterialApp(
          navigatorKey: _navigatorKey,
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
