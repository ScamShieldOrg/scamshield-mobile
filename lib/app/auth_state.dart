import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/models/api_exception.dart';
import '../data/models/auth_session.dart';
import '../data/models/auth_user.dart';
import '../data/repositories/auth_repository.dart';
import '../data/services/jwt_decoder.dart';

enum AuthStatus { initial, authenticated, unauthenticated }

class AuthState extends ChangeNotifier {
  AuthState({required AuthRepository authRepository})
    : _authRepository = authRepository;

  final AuthRepository _authRepository;

  AuthStatus _status = AuthStatus.initial;
  AuthSession? _session;
  bool _isInitializing = false;
  bool _isSigningOut = false;
  int _sessionGeneration = 0;
  int _activeLoginScreenCount = 0;

  AuthStatus get status => _status;
  AuthSession? get session => _session;
  AuthUser? get user => _session?.user;
  bool get isAuthenticated => _session != null;
  bool get isInitializing => _isInitializing;
  bool get isBusy => _isInitializing || _isSigningOut;
  bool get isLoginScreenOpen => _activeLoginScreenCount > 0;

  void setLoginScreenOpen(bool active) {
    if (active) {
      _activeLoginScreenCount++;
    } else if (_activeLoginScreenCount > 0) {
      _activeLoginScreenCount--;
    }
  }

  final _previousTokens = <String>{};
  Future<AuthSession?>? _renewal;
  Future<void>? _revalidationFuture;
  bool _refreshRejected = false;
  bool _disposed = false;

  @visibleForTesting
  Future<void>? get pendingRevalidation => _revalidationFuture;

  static const _expired = ApiException(
    'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
    statusCode: 401,
  );

  bool ownsAccessToken(String? token) =>
      token != null &&
      (_session?.accessToken == token || _previousTokens.contains(token));

  Future<String> resolveAccessToken(
    String token, {
    required bool rejected,
  }) async {
    final current = _session;
    if (current == null ||
        _isSigningOut ||
        !ownsAccessToken(token) ||
        _refreshRejected) {
      throw _expired;
    }
    final generation = _sessionGeneration;
    final expiresAt = decodeJwtPayload(current.accessToken)?['exp'];
    final expiring =
        expiresAt is num &&
        expiresAt * 1000 <= DateTime.now().millisecondsSinceEpoch + 30000;

    if (_renewal == null &&
        !(rejected && token == current.accessToken) &&
        !expiring) {
      return current.accessToken;
    }

    final pending = _renewal ??= _refresh(current, generation);
    try {
      final renewed = await pending;
      if (generation != _sessionGeneration || renewed == null) throw _expired;
      return renewed.accessToken;
    } finally {
      if (identical(_renewal, pending)) _renewal = null;
    }
  }

  Future<AuthSession?> _refresh(AuthSession current, int generation) async {
    final AuthSession? renewed;
    try {
      renewed = await _authRepository.renewSession(current);
    } on Exception {
      if (generation != _sessionGeneration) return null;
      throw const ApiException(
        'Chưa thể làm mới phiên đăng nhập. Vui lòng thử lại.',
      );
    }
    if (generation != _sessionGeneration) return null;
    if (renewed == null) {
      _refreshRejected = true;
      return null;
    }
    _previousTokens.add(current.accessToken);
    _session = renewed;
    _notifySessionListeners();
    return renewed;
  }

  Future<String> verifySession(String accessToken) async {
    final token = await resolveAccessToken(accessToken, rejected: false);
    try {
      await _authRepository.verifySession(token);
      return token;
    } on ApiException catch (error) {
      if (error.statusCode != 401) rethrow;
      final renewed = await resolveAccessToken(token, rejected: true);
      await _authRepository.verifySession(renewed);
      return renewed;
    }
  }

  Future<void> initialize() async {
    if (_status != AuthStatus.initial || _isInitializing) {
      return;
    }
    final generation = _sessionGeneration;
    _isInitializing = true;
    _notifySessionListeners();

    final ready = Completer<void>();
    var emittedCached = false;
    String? cachedAccessToken;
    SessionRevalidationResult? revalidationResult;

    final restoreFuture = _authRepository.supportsOptimisticRestore
        ? _authRepository.restoreSessionWithCache(
            onCachedSession: (cached) {
              if (generation != _sessionGeneration) {
                if (!ready.isCompleted) ready.complete();
                return;
              }
              emittedCached = true;
              cachedAccessToken = cached.accessToken;
              _session = cached;
              _status = AuthStatus.authenticated;
              _isInitializing = false;
              _notifySessionListeners();
              if (!ready.isCompleted) ready.complete();
            },
            onRevalidated: (result) {
              revalidationResult = result;
            },
          )
        : _authRepository.restoreSession();

    final backgroundFuture = restoreFuture
        .then((restored) {
          if (generation != _sessionGeneration) {
            return;
          }
          if (emittedCached) {
            if (_session?.accessToken != cachedAccessToken) return;
            switch (revalidationResult) {
              case SessionRevalidationUpdated(:final session):
                if (_session != null &&
                    _session!.accessToken != session.accessToken) {
                  _previousTokens.add(_session!.accessToken);
                }
                _session = session;
                _status = AuthStatus.authenticated;
                _notifySessionListeners();
              case SessionRevalidationRejected():
                _previousTokens.clear();
                _renewal = null;
                _refreshRejected = false;
                _session = null;
                _status = AuthStatus.unauthenticated;
                _notifySessionListeners();
              case SessionRevalidationPreserved():
              case SessionRevalidationUnconfirmed():
              case SessionRevalidationStale():
              case null:
                break;
            }
            return;
          }
          _session = restored;
          _status = restored != null
              ? AuthStatus.authenticated
              : AuthStatus.unauthenticated;
          _isInitializing = false;
          _notifySessionListeners();
        })
        .catchError((Object _) {
          if (generation != _sessionGeneration || emittedCached) {
            return;
          }
          _session = null;
          _status = AuthStatus.unauthenticated;
          _isInitializing = false;
          _notifySessionListeners();
        })
        .whenComplete(() {
          if (!ready.isCompleted) {
            ready.complete();
          }
        });

    _revalidationFuture = backgroundFuture;
    await ready.future;
  }

  void setAuthenticatedSession(AuthSession session) {
    _sessionGeneration++;
    _previousTokens.clear();
    _renewal = null;
    _refreshRejected = false;
    _session = session;
    _status = AuthStatus.authenticated;
    _notifySessionListeners();
  }

  Future<void> signOut() async {
    if (_isSigningOut) {
      return;
    }
    final current = _session;
    _sessionGeneration++;
    _previousTokens.clear();
    _renewal = null;
    _refreshRejected = false;
    final generation = _sessionGeneration;
    _isSigningOut = true;
    _notifySessionListeners();
    try {
      await _authRepository.logout(current);
    } finally {
      if (generation == _sessionGeneration) {
        _session = null;
        _status = AuthStatus.unauthenticated;
      }
      _isSigningOut = false;
      _notifySessionListeners();
    }
  }

  void _notifySessionListeners() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionGeneration++;
    super.dispose();
  }
}
