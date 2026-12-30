import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:scamshield_mobile/app/protection_sync_model.dart';
import 'package:scamshield_mobile/ui/shared/protection_options.dart';
import 'package:scamshield_mobile/app/android_permissions.dart';
import 'package:scamshield_mobile/app/auth_state.dart';
import 'package:scamshield_mobile/app/main_tab_controller.dart';
import 'package:scamshield_mobile/app/share_check_channel.dart';
import 'package:scamshield_mobile/app/user_quota_state.dart';
import 'package:scamshield_mobile/core/config/api_config.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/data/repositories/auth_repository.dart';
import 'package:scamshield_mobile/data/repositories/dispute_repository.dart';
import 'package:scamshield_mobile/data/repositories/my_reports_repository.dart';
import 'package:scamshield_mobile/data/repositories/user_quota_repository.dart';
import 'package:scamshield_mobile/ui/auth/login_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_models.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_screen.dart';
import 'package:scamshield_mobile/ui/home/home_screen.dart';
import 'package:scamshield_mobile/ui/onboarding/terms_consent_screen.dart';
import 'package:scamshield_mobile/ui/shared/scam_shield_startup_splash.dart';
import 'package:scamshield_mobile/ui/shared/scamshield_navigation.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_channel.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_detail_screen.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_models.dart';
import '../data/services/dispute_api_service.dart';
import '../data/services/my_reports_api_service.dart';
import '../data/services/report_service.dart';
import '../data/services/user_quota_api_service.dart';

sealed class _DeferredLaunchAction {
  const _DeferredLaunchAction();
}

final class _DeferredOpenCallDetail extends _DeferredLaunchAction {
  const _DeferredOpenCallDetail(this.recordId);

  final String recordId;
}

final class _DeferredOpenSmsDetail extends _DeferredLaunchAction {
  const _DeferredOpenSmsDetail(this.recordId);

  final String recordId;
}

final class _DeferredOpenSmsAnalysis extends _DeferredLaunchAction {
  const _DeferredOpenSmsAnalysis();
}

final class _DeferredOpenBlockedHistory extends _DeferredLaunchAction {
  const _DeferredOpenBlockedHistory(this.request);

  final PendingBlockedHistoryRequest request;
}

final class _DeferredShareEvent extends _DeferredLaunchAction {
  const _DeferredShareEvent(this.event);

  final SharedCheckEvent event;
}

class ScamShieldApp extends StatefulWidget {
  const ScamShieldApp({
    super.key,
    this.authRepository,
    this.userQuotaRepository,
    this.disputeRepository,
    this.myReportsRepository,
    this.restoreSessionOnStart = true,
    this.callAnalysisGateway = const MethodChannelCallAnalysisGateway(),
    this.smsAnalysisGateway = const MethodChannelSmsAnalysisGateway(),
    this.permissionGateway = const MethodChannelAndroidPermissionGateway(),
    this.shareCheckGateway = const MethodChannelShareCheckGateway(),
  });

  final AuthRepository? authRepository;
  final UserQuotaRepository? userQuotaRepository;
  final DisputeRepository? disputeRepository;
  final MyReportsRepository? myReportsRepository;
  final bool restoreSessionOnStart;
  final CallAnalysisGateway callAnalysisGateway;
  final SmsAnalysisGateway smsAnalysisGateway;
  final AndroidPermissionGateway permissionGateway;
  final ShareCheckGateway shareCheckGateway;

  @override
  State<ScamShieldApp> createState() => _ScamShieldAppState();
}

class _ScamShieldAppState extends State<ScamShieldApp>
    with WidgetsBindingObserver {
  static const _openCallDetailPrefix = 'open_call_detail:';
  static const _openBlockedHistoryPrefix = 'open_blocked_history:';
  static const _openSmsDetailPrefix = 'open_sms_detail:';
  static const _openSmsAnalysisEvent = 'open_sms_analysis';

  final _navigatorKey = GlobalKey<NavigatorState>();
  final Set<String> _activeCallDetailIds = <String>{};
  final Set<String> _activeSmsDetailIds = <String>{};

  late final AuthRepository _authRepository;
  late final UserQuotaRepository _userQuotaRepository;
  late final DisputeRepository _disputeRepository;
  late final MyReportsRepository _myReportsRepository;
  late final ValueNotifier<ThemeMode> _themeMode;
  late final AuthState _authState;
  late final MainTabController _mainTabController;
  late final ProtectionSyncModel _sync;
  String? _lastMainTabAccountId;
  bool _asking = false;

  Future<bool> _prompt(String owner) async {
    final navigator = _navigatorKey.currentState;
    if (!mounted ||
        _asking ||
        navigator == null ||
        _isPermissionGateBlocking ||
        _authState.isLoginScreenOpen) {
      return false;
    }
    _asking = true;
    try {
      await showProtectionOptions(navigator.overlay!.context, _sync, owner);
      return true;
    } finally {
      _asking = false;
    }
  }

  late AndroidPermissionController _permissionController;
  late final ShareCheckController _shareCheckController;

  StreamSubscription<String>? _callEventSub;
  StreamSubscription<String>? _smsEventSub;
  StreamSubscription<SharedCheckEvent>? _shareEventSub;
  _DeferredLaunchAction? _deferredLaunchAction;
  Future<void>? _authInitFuture;
  bool _redirectingToLogin = false;
  bool _replayingDeferredAction = false;
  bool _openingBlockedHistory = false;
  bool _openingSmsAnalysis = false;
  bool _firstFrameDrawn = false;
  bool _pendingPostFrameAuthSync = false;
  bool _callerIdConfigured = false;
  bool _hasSyncedCallAuth = false;
  String? _lastSyncedAccountKey;
  String? _lastSyncedAccessToken;
  String? _lastSyncedApiBase;
  int _smsAuthSyncGeneration = 0;
  bool _hasSyncedSmsAccount = false;
  bool _hasSyncedSmsToken = false;
  String? _lastSyncedSmsAccountKey;
  String? _lastSyncedSmsAccessToken;
  String? _lastSyncedSmsTokenAccountKey;
  String? _lastSyncedSmsApiBase;
  Future<bool>? _smsAccountSyncFuture;
  String? _smsAccountSyncTargetKey;

  bool get _isPermissionGateBlocking =>
      !_permissionController.initialized ||
      _permissionController.requiresTermsGate;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _authRepository = widget.authRepository ?? AuthRepository();
    _authState = AuthState(authRepository: _authRepository);
    _mainTabController = MainTabController();
    _sync = ProtectionSyncModel(_authState, _prompt);
    _sync.listenForChanges();
    _authState.addListener(_onAuthStateChanged);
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
    _permissionController = AndroidPermissionController(
      gateway: widget.permissionGateway,
    );
    _permissionController.addListener(_onPermissionStateChanged);
    _permissionController.initialize();
    _shareCheckController = ShareCheckController();
    if (widget.restoreSessionOnStart) {
      _authInitFuture = _authState.initialize();
    }

    _subscribeCallEvents();
    _subscribeSmsEvents();
    _subscribeShareCheckEvents();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _firstFrameDrawn = true;
      _configureNativeCallerIdIfPermitted();
      if (_pendingPostFrameAuthSync) {
        _pendingPostFrameAuthSync = false;
        _flushAuthSync();
      }
      _consumePendingShare();
      _consumePendingOpenCall();
      _consumePendingOpenSms();
    });
  }

  @override
  void didUpdateWidget(covariant ScamShieldApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    var shouldCheckCallerId = false;
    if (oldWidget.callAnalysisGateway != widget.callAnalysisGateway) {
      _hasSyncedCallAuth = false;
      _lastSyncedAccountKey = null;
      _lastSyncedAccessToken = null;
      _lastSyncedApiBase = null;
      _callerIdConfigured = false;
      shouldCheckCallerId = true;
      _callEventSub?.cancel();
      _subscribeCallEvents();
      _syncNativeCallAuth(_authState);
    }
    if (oldWidget.smsAnalysisGateway != widget.smsAnalysisGateway) {
      _smsAuthSyncGeneration += 1;
      _hasSyncedSmsAccount = false;
      _hasSyncedSmsToken = false;
      _lastSyncedSmsAccountKey = null;
      _lastSyncedSmsAccessToken = null;
      _lastSyncedSmsTokenAccountKey = null;
      _lastSyncedSmsApiBase = null;
      _smsAccountSyncFuture = null;
      _smsAccountSyncTargetKey = null;
      _smsEventSub?.cancel();
      _subscribeSmsEvents();
      _syncNativeSmsAuth(_authState);
    }
    if (oldWidget.permissionGateway != widget.permissionGateway) {
      _callerIdConfigured = false;
      shouldCheckCallerId = true;
      _permissionController.removeListener(_onPermissionStateChanged);
      _permissionController.dispose();
      _permissionController = AndroidPermissionController(
        gateway: widget.permissionGateway,
      );
      _permissionController.addListener(_onPermissionStateChanged);
      _permissionController.initialize();
    }
    if (shouldCheckCallerId) {
      _configureNativeCallerIdIfPermitted();
    }
    if (oldWidget.shareCheckGateway != widget.shareCheckGateway) {
      _shareEventSub?.cancel();
      _subscribeShareCheckEvents();
      _consumePendingShare();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.inactive) {
      _sync.foreground(state == AppLifecycleState.resumed);
    }
    if (state == AppLifecycleState.resumed) {
      _permissionController.refresh();
      _consumePendingOpenSms();
      _consumePendingShare();
    }
  }

  @override
  Future<bool> didPopRoute() async {
    if (_isPermissionGateBlocking) {
      return true;
    }
    return super.didPopRoute();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _callEventSub?.cancel();
    _smsEventSub?.cancel();
    _shareEventSub?.cancel();
    _permissionController.removeListener(_onPermissionStateChanged);
    _permissionController.dispose();
    _shareCheckController.dispose();
    _authState.removeListener(_onAuthStateChanged);
    _mainTabController.dispose();
    _sync.dispose();
    _authState.dispose();
    _themeMode.dispose();
    super.dispose();
  }

  void _onPermissionStateChanged() {
    _configureNativeCallerIdIfPermitted();
    _replayDeferredLaunchActionIfReady();
  }

  void _replayDeferredLaunchActionIfReady() {
    if (_isPermissionGateBlocking || _redirectingToLogin) return;
    final pending = _deferredLaunchAction;
    if (pending == null) return;
    _deferredLaunchAction = null;
    _replayingDeferredAction = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted) return;
        switch (pending) {
          case _DeferredShareEvent(:final event):
            _applyShareCheckEvent(event);
          case _DeferredOpenCallDetail(:final recordId):
            await _openCallDetailById(recordId);
          case _DeferredOpenSmsDetail(:final recordId):
            await _openSmsDetailById(recordId);
          case _DeferredOpenSmsAnalysis():
            await _openSmsAnalysisScreen();
          case _DeferredOpenBlockedHistory(:final request):
            await _openBlockedCallHistory(request);
        }
      } finally {
        _replayingDeferredAction = false;
      }
    });
  }

  Future<void> _handleTermsConfirmed() async {
    if (_redirectingToLogin) return;
    if (_hasPendingDeferredNavigation()) {
      return;
    }
    setState(() => _redirectingToLogin = true);
    try {
      final authInit = _authInitFuture;
      if (authInit != null) {
        try {
          await authInit;
        } catch (_) {}
      }
      if (!mounted ||
          _isPermissionGateBlocking ||
          _authState.isAuthenticated ||
          _authState.isLoginScreenOpen) {
        return;
      }
      if (_hasPendingDeferredNavigation()) {
        return;
      }
      final navigator = _navigatorKey.currentState;
      if (navigator == null) return;
      // Reveal login in the same frame that removes the onboarding overlay.
      unawaited(
        navigator.push<bool>(
          PageRouteBuilder<bool>(
            settings: const RouteSettings(name: '/login'),
            transitionDuration: Duration.zero,
            pageBuilder: (_, _, _) => const LoginScreen(),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _redirectingToLogin = false);
        _replayDeferredLaunchActionIfReady();
      }
    }
  }

  bool _hasPendingDeferredNavigation() =>
      _deferredLaunchAction != null || _replayingDeferredAction;

  void _subscribeShareCheckEvents() {
    _shareEventSub = widget.shareCheckGateway.events.listen(
      _handleShareCheckEvent,
    );
  }

  Future<void> _consumePendingShare() async {
    if (!mounted) return;
    try {
      final pending = await widget.shareCheckGateway.consumePendingShare();
      if (!mounted || pending == null) return;
      _handleShareCheckEvent(pending);
    } catch (_) {
      return;
    }
  }

  void _handleShareCheckEvent(SharedCheckEvent event) {
    if (!mounted) return;
    if (_isPermissionGateBlocking || _redirectingToLogin) {
      final current = _deferredLaunchAction;
      if (current is _DeferredShareEvent) {
        final deferred = current.event;
        if (event.id > deferred.id ||
            (event.id == deferred.id &&
                deferred is SharedCheckLoading &&
                event is! SharedCheckLoading)) {
          _deferredLaunchAction = _DeferredShareEvent(event);
        }
      } else {
        _deferredLaunchAction = _DeferredShareEvent(event);
      }
      return;
    }
    _applyShareCheckEvent(event);
  }

  void _applyShareCheckEvent(SharedCheckEvent event) {
    if (!mounted || !_shareCheckController.shouldAccept(event)) return;
    _mainTabController.selectTab(ScamShieldTab.check);
    final navigator = _navigatorKey.currentState;
    if (navigator != null) {
      navigator.popUntil((route) => route.isFirst);
    }
    _shareCheckController.receive(event);
  }

  void _subscribeCallEvents() {
    _callEventSub = widget.callAnalysisGateway.events.listen((event) {
      if (event.startsWith(_openCallDetailPrefix)) {
        final recordId = event.substring(_openCallDetailPrefix.length).trim();
        if (recordId.isNotEmpty) {
          _openCallDetailById(recordId);
        }
        return;
      }
      if (event.startsWith(_openBlockedHistoryPrefix)) {
        final number = event.substring(_openBlockedHistoryPrefix.length).trim();
        _openBlockedCallHistory(
          PendingBlockedHistoryRequest(
            expandedNumber: number.isEmpty ? null : number,
          ),
        );
      }
    });
  }

  Future<void> _consumePendingOpenCall() async {
    if (!mounted) return;
    try {
      final pendingId = await widget.callAnalysisGateway
          .consumePendingOpenCallId();
      if (!mounted) return;
      if (pendingId != null && pendingId.trim().isNotEmpty) {
        await _openCallDetailById(pendingId.trim());
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    try {
      final pendingBlocked = await widget.callAnalysisGateway
          .consumePendingOpenBlockedHistory();
      if (!mounted || pendingBlocked == null) return;
      await _openBlockedCallHistory(pendingBlocked);
    } catch (_) {
      return;
    }
  }

  Future<void> _openBlockedCallHistory(
    PendingBlockedHistoryRequest request,
  ) async {
    if (_isPermissionGateBlocking) {
      _deferredLaunchAction = _DeferredOpenBlockedHistory(request);
      return;
    }
    if (_openingBlockedHistory) {
      return;
    }
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    _openingBlockedHistory = true;
    try {
      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => CallAnalysisScreen(
            gateway: widget.callAnalysisGateway,
            accessToken: _authState.session?.accessToken,
            initialOpenBlockedHistory: true,
            initialExpandedBlockedNumber: request.expandedNumber,
          ),
        ),
      );
    } catch (_) {
      return;
    } finally {
      _openingBlockedHistory = false;
    }
  }

  Future<void> _openCallDetailById(String recordId) async {
    if (recordId.isEmpty) {
      return;
    }
    if (_isPermissionGateBlocking) {
      _deferredLaunchAction = _DeferredOpenCallDetail(recordId);
      return;
    }
    if (!_activeCallDetailIds.add(recordId)) {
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
            initialCallScreeningRoleAvailable:
                snapshot.callScreeningRoleAvailable,
            initialCallScreeningRoleHeld: snapshot.callScreeningRoleHeld,
            initialCallRedirectionRoleAvailable:
                snapshot.callRedirectionRoleAvailable,
            initialCallRedirectionRoleHeld: snapshot.callRedirectionRoleHeld,
            initialCallScreeningEnabled: snapshot.callScreeningEnabled,
            initialContactsPermissionGranted:
                snapshot.contactsPermissionGranted,
            accessToken: _authState.session?.accessToken,
          ),
        ),
      );
    } catch (_) {
      return;
    } finally {
      _activeCallDetailIds.remove(recordId);
    }
  }

  void _subscribeSmsEvents() {
    _smsEventSub = widget.smsAnalysisGateway.events.listen((event) {
      if (event.startsWith(_openSmsDetailPrefix)) {
        final recordId = event.substring(_openSmsDetailPrefix.length).trim();
        if (recordId.isNotEmpty) {
          _openSmsDetailById(recordId);
        }
        return;
      }
      if (event == _openSmsAnalysisEvent) {
        _openSmsAnalysisScreen();
      }
    });
  }

  Future<void> _consumePendingOpenSms() async {
    if (!mounted) return;
    try {
      final pendingId = await widget.smsAnalysisGateway
          .consumePendingOpenSmsId();
      if (!mounted) return;
      if (pendingId != null && pendingId.trim().isNotEmpty) {
        await _openSmsDetailById(pendingId.trim());
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    try {
      final pendingAnalysis = await widget.smsAnalysisGateway
          .consumePendingOpenSmsAnalysis();
      if (!mounted || !pendingAnalysis) return;
      await _openSmsAnalysisScreen();
    } catch (_) {
      return;
    }
  }

  Future<void> _openSmsAnalysisScreen() async {
    if (_isPermissionGateBlocking) {
      _deferredLaunchAction = const _DeferredOpenSmsAnalysis();
      return;
    }
    if (_openingSmsAnalysis) {
      return;
    }
    _openingSmsAnalysis = true;
    try {
      final authInit = _authInitFuture;
      if (authInit != null) {
        try {
          await authInit;
        } catch (_) {}
      }
      if (!mounted ||
          _authState.status == AuthStatus.initial ||
          !_authState.isAuthenticated) {
        return;
      }
      final accountKey = resolveSmsAccountKey(_authState.user);
      if (accountKey == null) return;
      final synced = await _ensureSmsAccountSynced(accountKey);
      if (!mounted ||
          !synced ||
          !_authState.isAuthenticated ||
          resolveSmsAccountKey(_authState.user) != accountKey) {
        return;
      }
      final navigator = _navigatorKey.currentState;
      if (navigator == null) return;

      _mainTabController.selectTab(ScamShieldTab.smsAnalysis);
      navigator.popUntil((route) => route.isFirst);
    } catch (_) {
      return;
    } finally {
      _openingSmsAnalysis = false;
    }
  }

  Future<void> _openSmsDetailById(String recordId) async {
    if (recordId.isEmpty) {
      return;
    }
    if (_isPermissionGateBlocking) {
      _deferredLaunchAction = _DeferredOpenSmsDetail(recordId);
      return;
    }
    if (!_activeSmsDetailIds.add(recordId)) {
      return;
    }
    try {
      final authInit = _authInitFuture;
      if (authInit != null) {
        try {
          await authInit;
        } catch (_) {}
      }
      if (!mounted ||
          _authState.status == AuthStatus.initial ||
          !_authState.isAuthenticated) {
        return;
      }
      final accountKey = resolveSmsAccountKey(_authState.user);
      if (accountKey == null) return;
      final synced = await _ensureSmsAccountSynced(accountKey);
      if (!mounted ||
          !synced ||
          !_authState.isAuthenticated ||
          resolveSmsAccountKey(_authState.user) != accountKey) {
        return;
      }
      final item = await widget.smsAnalysisGateway.getMessageById(recordId);
      if (!mounted ||
          !_authState.isAuthenticated ||
          resolveSmsAccountKey(_authState.user) != accountKey) {
        return;
      }
      final navigator = _navigatorKey.currentState;
      if (item == null || navigator == null) return;

      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => SmsAnalysisDetailScreen(
            initialRecord: item,
            gateway: widget.smsAnalysisGateway,
            accessToken: _authState.session?.accessToken,
          ),
        ),
      );
    } catch (_) {
      return;
    } finally {
      _activeSmsDetailIds.remove(recordId);
    }
  }

  Future<bool> _ensureSmsAccountSynced(String accountKey) async {
    if (_hasSyncedSmsAccount && _lastSyncedSmsAccountKey == accountKey) {
      return true;
    }
    var syncFuture = _smsAccountSyncTargetKey == accountKey
        ? _smsAccountSyncFuture
        : null;
    if (syncFuture == null) {
      _syncNativeSmsAuth(_authState);
      syncFuture = _smsAccountSyncTargetKey == accountKey
          ? _smsAccountSyncFuture
          : null;
    }
    if (syncFuture == null) {
      return _hasSyncedSmsAccount && _lastSyncedSmsAccountKey == accountKey;
    }
    final ok = await syncFuture;
    return ok &&
        mounted &&
        _hasSyncedSmsAccount &&
        _lastSyncedSmsAccountKey == accountKey;
  }

  void _onAuthStateChanged() {
    final currentAccountId = _authState.isAuthenticated
        ? (_authState.user?.id?.toString() ?? _authState.user?.username)
        : null;
    if (currentAccountId != _lastMainTabAccountId) {
      if (_lastMainTabAccountId != null || currentAccountId == null) {
        _mainTabController.resetProtectedTabs();
        ReportService.clearCache();
      }
      _lastMainTabAccountId = currentAccountId;
    }
    if (!_firstFrameDrawn) {
      _pendingPostFrameAuthSync = true;
      return;
    }
    _flushAuthSync();
  }

  void _flushAuthSync() {
    _sync.sessionChanged();
    _syncNativeCallAuth(_authState);
    _syncNativeSmsAuth(_authState);
  }

  void _syncNativeSmsAuth(AuthState authState) {
    if (authState.status == AuthStatus.initial) {
      return;
    }
    final isAuthenticated = authState.status == AuthStatus.authenticated;
    final accountKey = isAuthenticated
        ? resolveSmsAccountKey(authState.user)
        : null;
    final token = isAuthenticated ? authState.session?.accessToken : null;
    String? configuredApiBase;
    try {
      configuredApiBase = ApiConfig.baseUrl;
    } catch (_) {}

    final accountChanged =
        !_hasSyncedSmsAccount || _lastSyncedSmsAccountKey != accountKey;
    final tokenChanged =
        !_hasSyncedSmsToken ||
        _lastSyncedSmsAccessToken != token ||
        _lastSyncedSmsTokenAccountKey != accountKey ||
        _lastSyncedSmsApiBase != configuredApiBase;

    if (!accountChanged && !tokenChanged) {
      return;
    }

    final generation = ++_smsAuthSyncGeneration;

    if (accountChanged) {
      final accountSync = _runSmsAccountSync(
        accountKey: accountKey,
        generation: generation,
      );
      _smsAccountSyncFuture = accountSync;
      _smsAccountSyncTargetKey = accountKey;
      unawaited(accountSync);
    }
    if (tokenChanged) {
      unawaited(
        _runSmsTokenSync(
          token: token,
          accountKey: accountKey,
          apiBaseUrl: configuredApiBase,
          generation: generation,
        ),
      );
    }
  }

  Future<bool> _runSmsAccountSync({
    required String? accountKey,
    required int generation,
  }) async {
    try {
      final ok = await widget.smsAnalysisGateway.setActiveAccount(accountKey);
      if (ok && mounted && _smsAuthSyncGeneration == generation) {
        _hasSyncedSmsAccount = true;
        _lastSyncedSmsAccountKey = accountKey;
      }
      return ok;
    } catch (_) {
      return false;
    } finally {
      if (_smsAuthSyncGeneration == generation) {
        _smsAccountSyncFuture = null;
        _smsAccountSyncTargetKey = null;
      }
    }
  }

  Future<bool> _runSmsTokenSync({
    required String? token,
    required String? accountKey,
    required String? apiBaseUrl,
    required int generation,
  }) async {
    try {
      final ok = await widget.smsAnalysisGateway.setAuthToken(
        token,
        accountKey: accountKey,
        apiBaseUrl: apiBaseUrl,
      );
      if (ok && mounted && _smsAuthSyncGeneration == generation) {
        _hasSyncedSmsToken = true;
        _lastSyncedSmsAccessToken = token;
        _lastSyncedSmsTokenAccountKey = accountKey;
        _lastSyncedSmsApiBase = apiBaseUrl;
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  void _configureNativeCallerIdIfPermitted() {
    if (!_firstFrameDrawn) {
      return;
    }
    final permSnapshot = _permissionController.snapshot;
    if (permSnapshot == null ||
        permSnapshot.requiresTermsGate ||
        _permissionController.requiresTermsGate) {
      return;
    }
    if (_callerIdConfigured) {
      return;
    }
    _callerIdConfigured = true;
    unawaited(_configureNativeCallerId());
  }

  Future<void> _configureNativeCallerId() async {
    String configuredApiBase;
    try {
      configuredApiBase = ApiConfig.baseUrl;
    } on FormatException {
      return;
    } catch (_) {
      return;
    }
    try {
      await widget.callAnalysisGateway.configureCallerId(
        apiBaseUrl: configuredApiBase,
      );
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    } catch (_) {
      return;
    }
  }

  void _syncNativeCallAuth(AuthState authState) {
    if (authState.status == AuthStatus.initial) {
      return;
    }
    final isAuthenticated = authState.status == AuthStatus.authenticated;
    final accountKey = isAuthenticated
        ? resolveCallAccountKey(authState.user)
        : null;
    final token = isAuthenticated ? authState.session?.accessToken : null;
    String? configuredApiBase;
    try {
      configuredApiBase = ApiConfig.baseUrl;
    } catch (_) {}

    final accountChanged =
        !_hasSyncedCallAuth || _lastSyncedAccountKey != accountKey;
    final tokenChanged =
        !_hasSyncedCallAuth ||
        _lastSyncedAccessToken != token ||
        _lastSyncedApiBase != configuredApiBase;

    _hasSyncedCallAuth = true;
    _lastSyncedAccountKey = accountKey;
    _lastSyncedAccessToken = token;
    _lastSyncedApiBase = configuredApiBase;

    if (accountChanged) {
      unawaited(
        widget.callAnalysisGateway.setActiveAccount(accountKey).catchError((_) {
          if (_lastSyncedAccountKey == accountKey) {
            _hasSyncedCallAuth = false;
            _lastSyncedAccountKey = null;
          }
        }),
      );
    }
    if (tokenChanged) {
      unawaited(
        widget.callAnalysisGateway
            .setAuthToken(token, apiBaseUrl: configuredApiBase)
            .catchError((_) {
              if (_lastSyncedAccessToken == token &&
                  _lastSyncedApiBase == configuredApiBase) {
                _hasSyncedCallAuth = false;
                _lastSyncedAccessToken = null;
                _lastSyncedApiBase = null;
              }
            }),
      );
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
        Provider<CallAnalysisGateway>.value(value: widget.callAnalysisGateway),
        Provider<SmsAnalysisGateway>.value(value: widget.smsAnalysisGateway),
        ChangeNotifierProvider<MainTabController>.value(
          value: _mainTabController,
        ),
        ChangeNotifierProvider<ProtectionSyncModel>.value(value: _sync),
        ChangeNotifierProvider<AuthState>.value(value: _authState),
        ChangeNotifierProvider<AndroidPermissionController>.value(
          value: _permissionController,
        ),
        ChangeNotifierProvider<ShareCheckController>.value(
          value: _shareCheckController,
        ),
        ChangeNotifierProxyProvider<AuthState, UserQuotaState>(
          create: (_) => UserQuotaState(quotaRepository: _userQuotaRepository),
          update: (_, authState, quotaState) {
            final state =
                quotaState ??
                UserQuotaState(quotaRepository: _userQuotaRepository);
            final token = authState.session?.accessToken;
            state.syncAccessToken(token);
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
          builder: (context, child) {
            final base = child ?? const SizedBox.shrink();
            return AnimatedBuilder(
              animation: _permissionController,
              builder: (context, _) {
                final blocked = _isPermissionGateBlocking;
                if (!blocked && !_redirectingToLogin) {
                  return base;
                }
                return Stack(
                  children: [
                    ExcludeFocus(
                      child: ExcludeSemantics(
                        child: AbsorbPointer(child: base),
                      ),
                    ),
                    Positioned.fill(
                      child: blocked && _permissionController.initialized
                          ? TermsConsentScreen(
                              controller: _permissionController,
                              onConfirmed: _handleTermsConfirmed,
                            )
                          : const ScamShieldStartupSplash(),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
