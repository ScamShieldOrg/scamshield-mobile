import 'package:flutter/foundation.dart';

import '../../app/auth_state.dart';
import '../../data/models/api_exception.dart';
import '../../data/models/auth_session.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/services/google_account_service.dart';

class LoginViewModel extends ChangeNotifier {
  LoginViewModel({
    required AuthRepository authRepository,
    required AuthState authState,
  }) : _authRepository = authRepository,
       _authState = authState;

  final AuthRepository _authRepository;
  final AuthState _authState;

  bool _isSubmitting = false;
  bool _rememberMe = true;
  String? _errorMessage;
  bool _disposed = false;

  bool get isSubmitting => _isSubmitting;
  bool get rememberMe => _rememberMe;
  String? get errorMessage => _errorMessage;

  Future<String?> loadRememberedIdentifier() {
    return _authRepository.loadRememberedIdentifier();
  }

  void setRememberMe(bool value) {
    if (_rememberMe == value) {
      return;
    }
    _rememberMe = value;
    _safeNotify();
  }

  void clearError() {
    if (_errorMessage == null) {
      return;
    }
    _errorMessage = null;
    _safeNotify();
  }

  Future<bool> submit({required String identifier, required String password}) =>
      _authenticate(
        () => _authRepository.login(
          identifier: identifier,
          password: password,
          rememberMe: _rememberMe,
        ),
      );

  Future<bool> submitGoogle() => _authenticate(
    () async {
      final rememberMe = _rememberMe;
      final account = await GoogleAccountService.selectAccount();
      if (account == null || _disposed) return null;
      return _authRepository.loginWithGoogle(
        idToken: account.idToken,
        email: account.email,
        rememberMe: rememberMe,
      );
    },
    unexpectedError:
        'Không thể hoàn tất đăng nhập Google trên thiết bị này. Vui lòng thử lại.',
  );

  Future<bool> _authenticate(
    Future<AuthSession?> Function() login, {
    String unexpectedError = 'Đã có lỗi xảy ra. Vui lòng thử lại sau.',
  }) async {
    if (_isSubmitting) {
      return false;
    }
    _isSubmitting = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final session = await login();
      if (_disposed || session == null) return false;
      _authState.setAuthenticatedSession(session);
      return true;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      return false;
    } catch (_) {
      _errorMessage = unexpectedError;
      return false;
    } finally {
      _isSubmitting = false;
      _safeNotify();
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
