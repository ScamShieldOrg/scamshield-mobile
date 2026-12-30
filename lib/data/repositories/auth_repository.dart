import '../models/api_exception.dart';
import '../models/auth_session.dart';
import '../models/auth_user.dart';
import '../services/auth_api_service.dart';
import '../services/jwt_decoder.dart';
import '../services/session_storage_service.dart';

sealed class SessionRevalidationResult {
  const SessionRevalidationResult();
}

final class SessionRevalidationUpdated extends SessionRevalidationResult {
  const SessionRevalidationUpdated(this.session);

  final AuthSession session;
}

final class SessionRevalidationPreserved extends SessionRevalidationResult {
  const SessionRevalidationPreserved(this.session);

  final AuthSession session;
}

final class SessionRevalidationUnconfirmed extends SessionRevalidationResult {
  const SessionRevalidationUnconfirmed();
}

final class SessionRevalidationRejected extends SessionRevalidationResult {
  const SessionRevalidationRejected();
}

final class SessionRevalidationStale extends SessionRevalidationResult {
  const SessionRevalidationStale();
}

class AuthRepository {
  static const Duration startupRevalidationTimeout = Duration(seconds: 8);

  AuthRepository({
    AuthApiService? apiService,
    SessionStorageService? storageService,
  }) : _apiService = apiService ?? AuthApiService(),
       _storageService = storageService ?? SecureSessionStorageService();

  final AuthApiService _apiService;
  final SessionStorageService _storageService;

  int _sessionEpoch = 0;
  Future<void> _storageQueue = Future<void>.value();

  Future<void> verifySession(String accessToken) async {
    await _apiService.getCurrentProfile(accessToken: accessToken);
  }

  Future<AuthSession?> register({
    required String phone,
    required String otp,
    required bool agreeTerms,
    required bool receiveAlerts,
    required String fullName,
    required String email,
    required String password,
    String? googleIdToken,
    String? googleEmail,
  }) async {
    final verification = await _apiService.verifyRegistrationPhone(phone, otp);
    final tokens = await _apiService.registerAccount({
      'phoneNumber': phone,
      'verificationToken': verification,
      'agreeTerms': agreeTerms,
      'receiveAlerts': receiveAlerts,
      if (googleIdToken != null)
        'idToken': googleIdToken
      else ...{
        'fullName': fullName,
        'email': email,
        'password': password,
      },
    }, withGoogle: googleIdToken != null);
    if (tokens == null) return null;
    return _completeLogin(
      tokens,
      fallbackIdentifier: googleEmail ?? email,
      rememberMe: true,
    );
  }

  Future<AuthSession> login({
    required String identifier,
    required String password,
    required bool rememberMe,
  }) async {
    final trimmedIdentifier = identifier.trim();
    final tokens = await _apiService.login(
      usernameOrPhoneNumber: trimmedIdentifier,
      password: password,
    );

    return _completeLogin(
      tokens,
      fallbackIdentifier: trimmedIdentifier,
      rememberMe: rememberMe,
      rememberedIdentifier: trimmedIdentifier,
    );
  }

  Future<AuthSession> loginWithGoogle({
    required String idToken,
    required String email,
    required bool rememberMe,
  }) async {
    final tokens = await _apiService.loginWithGoogle(idToken, email: email);
    return _completeLogin(
      tokens,
      fallbackIdentifier: email,
      rememberMe: rememberMe,
    );
  }

  Future<AuthSession> _completeLogin(
    AuthTokenBundle tokens, {
    required String fallbackIdentifier,
    required bool rememberMe,
    String? rememberedIdentifier,
  }) async {
    final user = await _resolveUserProfile(
      accessToken: tokens.accessToken,
      fallbackIdentifier: fallbackIdentifier,
    );

    final session = AuthSession(
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
      user: user,
      rememberMe: rememberMe,
    );

    await _serializeStorage(() async {
      _sessionEpoch++;
      if (rememberMe) {
        await _storageService.saveSession(session);
        if (rememberedIdentifier != null) {
          await _storageService.saveRememberedIdentifier(rememberedIdentifier);
        }
      } else {
        await _storageService.clearSession();
        await _storageService.saveRememberedIdentifier(null);
      }
    });

    return session;
  }

  bool get supportsOptimisticRestore => runtimeType == AuthRepository;

  Future<AuthSession?> restoreSession() => restoreSessionWithCache();

  Future<AuthSession?> restoreSessionWithCache({
    void Function(AuthSession cached)? onCachedSession,
    void Function(SessionRevalidationResult result)? onRevalidated,
    Duration? timeout,
  }) async {
    late int epoch;
    AuthSession? saved;
    await _serializeStorage(() async {
      epoch = _sessionEpoch;
      saved = await _storageService.readSession();
    });
    final candidate = saved;
    if (candidate == null || epoch != _sessionEpoch) {
      return null;
    }

    onCachedSession?.call(candidate);

    final result = await _revalidateSavedSession(
      candidate,
      epoch: epoch,
      timeout: timeout ?? startupRevalidationTimeout,
    );
    onRevalidated?.call(result);

    return switch (result) {
      SessionRevalidationUpdated(:final session) => session,
      SessionRevalidationPreserved(:final session) => session,
      SessionRevalidationUnconfirmed() ||
      SessionRevalidationRejected() ||
      SessionRevalidationStale() => null,
    };
  }

  Future<SessionRevalidationResult> _revalidateSavedSession(
    AuthSession candidate, {
    required int epoch,
    required Duration timeout,
  }) async {
    try {
      final refreshedUser = await _apiService.getCurrentProfile(
        accessToken: candidate.accessToken,
        timeout: timeout,
      );
      final updated = candidate.copyWith(user: refreshedUser);
      final persisted = await _saveSessionIfUnchanged(updated, epoch);
      return persisted
          ? SessionRevalidationUpdated(updated)
          : const SessionRevalidationStale();
    } catch (error) {
      if (epoch != _sessionEpoch) {
        return const SessionRevalidationStale();
      }
      if (!_isAuthRejection(error)) {
        // Transport/transient error: preserve saved session for offline use.
        return SessionRevalidationPreserved(candidate);
      }

      final refreshToken = candidate.refreshToken;
      if (refreshToken == null || refreshToken.isEmpty) {
        await _clearSessionIfUnchanged(epoch);
        return const SessionRevalidationRejected();
      }

      try {
        final newTokens = await _apiService.refreshToken(
          refreshToken: refreshToken,
          timeout: timeout,
        );
        final refreshedUser = await _resolveUserProfile(
          accessToken: newTokens.accessToken,
          fallbackIdentifier: candidate.user.username,
          timeout: timeout,
        );
        final updated = candidate.copyWith(
          accessToken: newTokens.accessToken,
          refreshToken: newTokens.refreshToken ?? refreshToken,
          user: refreshedUser,
        );
        final persisted = await _saveSessionIfUnchanged(updated, epoch);
        return persisted
            ? SessionRevalidationUpdated(updated)
            : const SessionRevalidationStale();
      } catch (refreshError) {
        if (epoch != _sessionEpoch) {
          return const SessionRevalidationStale();
        }
        if (_isAuthRejection(refreshError)) {
          await _clearSessionIfUnchanged(epoch);
          return const SessionRevalidationRejected();
        }
        // On transport failures (statusCode == null) or transient server errors,
        // keep the stored session intact so it can be restored once online.
        return const SessionRevalidationUnconfirmed();
      }
    }
  }

  Future<AuthSession?> renewSession(AuthSession session) async {
    final epoch = _sessionEpoch;
    final refresh = session.refreshToken;
    if (refresh == null || refresh.isEmpty) {
      await _clearSessionIfUnchanged(epoch);
      return null;
    }
    try {
      final tokens = await _apiService.refreshToken(refreshToken: refresh);
      final renewed = session.copyWith(
        accessToken: tokens.accessToken,
        refreshToken: tokens.refreshToken,
      );
      var committed = false;
      await _serializeStorage(() async {
        if (epoch != _sessionEpoch) return;
        _sessionEpoch++;
        if (session.rememberMe) await _storageService.saveSession(renewed);
        committed = true;
      });
      return committed ? renewed : null;
    } on ApiException catch (error) {
      if (!_isAuthRejection(error)) rethrow;
      await _clearSessionIfUnchanged(epoch);
      return null;
    }
  }

  Future<void> logout(AuthSession? session) async {
    await _serializeStorage(() async {
      _sessionEpoch++;
      await _storageService.clearSession();
    });
    if (session != null) {
      try {
        await _apiService.logout(
          accessToken: session.accessToken,
          refreshToken: session.refreshToken,
        );
      } catch (_) {
        // Local logout is already complete.
      }
    }
  }

  Future<String?> loadRememberedIdentifier() {
    return _storageService.readRememberedIdentifier();
  }

  Future<AuthUser> _resolveUserProfile({
    required String accessToken,
    required String fallbackIdentifier,
    Duration? timeout,
  }) async {
    try {
      return await _apiService.getCurrentProfile(
        accessToken: accessToken,
        timeout: timeout,
      );
    } catch (_) {
      final claims = decodeJwtPayload(accessToken);
      if (claims != null) {
        return AuthUser.fromJwtClaims(
          claims,
          fallbackIdentifier: fallbackIdentifier,
        );
      }
      return AuthUser(username: fallbackIdentifier, role: 'REGISTERED_USER');
    }
  }

  bool _isAuthRejection(Object error) {
    return error is ApiException &&
        (error.statusCode == 401 || error.statusCode == 403);
  }

  Future<bool> _saveSessionIfUnchanged(AuthSession session, int epoch) async {
    var saved = false;
    await _serializeStorage(() async {
      if (epoch != _sessionEpoch) {
        return;
      }
      await _storageService.saveSession(session);
      saved = true;
    });
    return saved;
  }

  Future<void> _clearSessionIfUnchanged(int epoch) async {
    await _serializeStorage(() async {
      if (epoch != _sessionEpoch) {
        return;
      }
      await _storageService.clearSession();
    });
  }

  Future<void> _serializeStorage(Future<void> Function() action) {
    final next = _storageQueue.then((_) => action());
    _storageQueue = next.catchError((_) {});
    return next;
  }
}
