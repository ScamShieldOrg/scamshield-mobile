import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../app/auth_state.dart';
import '../../core/config/api_config.dart';
import '../../data/models/api_exception.dart';
import '../../data/models/auth_session.dart';
import '../../data/repositories/auth_repository.dart';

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

  static final _googleSignIn = GoogleSignIn(
    scopes: ['email'],
    serverClientId: ApiConfig.googleServerClientId,
  );

  Future<bool> submitGoogle() => _authenticate(() async {
    if (ApiConfig.googleServerClientId.trim().isEmpty) {
      throw const ApiException('Ứng dụng chưa được cấu hình đăng nhập Google.');
    }
    final rememberMe = _rememberMe;
    // Clear the SDK's cached selection so another ScamShield user can choose an account.
    await _googleSignIn.signOut();
    final account = await _googleSignIn.signIn();
    if (account == null || _disposed) return null;
    final token = (await account.authentication).idToken;
    if (_disposed) return null;
    if (token == null || token.isEmpty) {
      throw const ApiException('Không nhận được mã xác thực từ Google.');
    }
    return _authRepository.loginWithGoogle(
      idToken: token,
      email: account.email,
      rememberMe: rememberMe,
    );
  });

  Future<bool> _authenticate(Future<AuthSession?> Function() login) async {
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
      _errorMessage = 'Đã có lỗi xảy ra. Vui lòng thử lại sau.';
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
