import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/config/api_config.dart';
import '../models/api_exception.dart';
import '../models/auth_user.dart';

class AuthTokenBundle {
  const AuthTokenBundle({required this.accessToken, this.refreshToken});

  final String accessToken;
  final String? refreshToken;
}

class AuthApiService {
  AuthApiService({
    http.Client? client,
    String? baseUrl,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client(),
       _baseUrl = baseUrl;

  final http.Client _client;
  final String? _baseUrl;
  final Duration timeout;

  Future<AuthTokenBundle> login({
    required String usernameOrPhoneNumber,
    required String password,
  }) => _login('/auth/login', {
    'usernameOrPhoneNumber': usernameOrPhoneNumber.trim(),
    'password': password,
  });

  Future<AuthTokenBundle> loginWithGoogle(String idToken, {String? email}) =>
      _login(
        '/auth/login/google',
        {'idToken': idToken},
        google: true,
        googleEmail: email,
      );

  Future<String> verifyRegistrationPhone(String phone, String otp) async {
    final (body, _) = await _registrationRequest('/auth/verify-contacts', {
      'phoneNumber': phone,
      'phoneOtp': otp,
    }, 'Không xác thực được mã OTP. Hãy kiểm tra mã và thử lại.');
    final data = body['data'];
    final token = data is Map ? data['verificationToken'] : null;
    if (token is String && RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token)) {
      return token;
    }
    throw const ApiException(
      'Không xác nhận được số điện thoại. Vui lòng thử lại.',
    );
  }

  Future<AuthTokenBundle?> registerAccount(
    Map<String, Object> payload, {
    required bool withGoogle,
  }) async {
    final (body, response) = await _registrationRequest(
      withGoogle ? '/auth/register/google' : '/auth/register/personal',
      payload,
      'Không tạo được tài khoản. Hãy kiểm tra thông tin hoặc thử đăng nhập nếu đã có tài khoản.',
    );
    if (!withGoogle) return null;
    final accessToken = _extractAccessToken(body);
    if (accessToken == null || accessToken.isEmpty) {
      throw const ApiException(
        'Tài khoản đã được tạo. Hãy đăng nhập bằng Google để tiếp tục.',
      );
    }
    return AuthTokenBundle(
      accessToken: accessToken,
      refreshToken: extractCookieValue(
        response.headers['set-cookie'],
        'refreshToken',
      ),
    );
  }

  Future<(Map<String, dynamic>, http.Response)> _registrationRequest(
    String path,
    Map<String, Object> payload,
    String failure,
  ) async {
    final response = await _send(
      () => _client.post(
        ApiConfig.resolve(path, baseUrlOverride: _baseUrl),
        headers: const {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(payload),
      ),
    );
    final body = _decodeJsonMap(response.bodyBytes);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        body == null ||
        (body['isSuccess'] ?? body['success']) != true) {
      throw ApiException(failure);
    }
    return (body, response);
  }

  Future<AuthTokenBundle> _login(
    String path,
    Map<String, String> payload, {
    bool google = false,
    String? googleEmail,
  }) async {
    final uri = ApiConfig.resolve(path, baseUrlOverride: _baseUrl);
    final response = await _send(
      () => _client.post(
        uri,
        headers: const {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(payload),
      ),
    );

    final body = _decodeJsonMap(response.bodyBytes);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        google
            ? _mapGoogleLoginError(response.statusCode, body, googleEmail)
            : _mapLoginErrorMessage(response.statusCode, body),
        statusCode: response.statusCode,
      );
    }

    final accessToken = _extractAccessToken(body);
    if (accessToken == null || accessToken.isEmpty) {
      throw const ApiException('Không nhận được mã xác thực từ máy chủ.');
    }

    return AuthTokenBundle(
      accessToken: accessToken,
      refreshToken: extractCookieValue(
        response.headers['set-cookie'],
        'refreshToken',
      ),
    );
  }

  Future<AuthUser> getCurrentProfile({
    required String accessToken,
    Duration? timeout,
  }) async {
    final uri = ApiConfig.resolve('/auth/me', baseUrlOverride: _baseUrl);
    final response = await _send(
      () => _client.get(
        uri,
        headers: {
          'Accept': 'application/json',
          'Authorization': 'Bearer $accessToken',
        },
      ),
      timeoutOverride: timeout,
    );

    final body = _decodeJsonMap(response.bodyBytes);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _mapGeneralErrorMessage(
          response.statusCode,
          body,
          fallback: 'Không thể tải thông tin tài khoản.',
        ),
        statusCode: response.statusCode,
      );
    }

    final data = body?['data'];
    if (data is! Map<String, dynamic>) {
      throw const ApiException('Dữ liệu tài khoản trả về không hợp lệ.');
    }
    return AuthUser.fromJson(data);
  }

  Future<AuthTokenBundle> refreshToken({
    required String refreshToken,
    Duration? timeout,
  }) async {
    final uri = ApiConfig.resolve(
      '/auth/refresh-token',
      baseUrlOverride: _baseUrl,
    );
    final response = await _send(
      () => _client.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Cookie': 'refreshToken=$refreshToken',
        },
        body: '{}',
      ),
      timeoutOverride: timeout,
    );

    final body = _decodeJsonMap(response.bodyBytes);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _mapGeneralErrorMessage(
          response.statusCode,
          body,
          fallback: 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
        ),
        statusCode: response.statusCode,
      );
    }

    final accessToken = _extractAccessToken(body);
    if (accessToken == null || accessToken.isEmpty) {
      throw const ApiException('Không thể làm mới phiên đăng nhập.');
    }

    return AuthTokenBundle(
      accessToken: accessToken,
      refreshToken:
          extractCookieValue(response.headers['set-cookie'], 'refreshToken') ??
          refreshToken,
    );
  }

  Future<void> logout({String? accessToken, String? refreshToken}) async {
    final uri = ApiConfig.resolve('/auth/logout', baseUrlOverride: _baseUrl);
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (accessToken != null && accessToken.isNotEmpty)
        'Authorization': 'Bearer $accessToken',
      if (refreshToken != null && refreshToken.isNotEmpty)
        'Cookie': 'refreshToken=$refreshToken',
    };
    await _send(() => _client.post(uri, headers: headers, body: '{}'));
  }

  Future<http.Response> _send(
    Future<http.Response> Function() request, {
    Duration? timeoutOverride,
  }) async {
    try {
      return await request().timeout(timeoutOverride ?? timeout);
    } on TimeoutException {
      throw const ApiException(
        'Máy chủ phản hồi quá lâu. Vui lòng kiểm tra kết nối và thử lại.',
      );
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException(
        'Không thể kết nối đến máy chủ. Vui lòng kiểm tra mạng hoặc dịch vụ backend.',
      );
    }
  }

  static String? extractCookieValue(String? setCookieHeader, String name) {
    if (setCookieHeader == null || setCookieHeader.isEmpty) {
      return null;
    }
    final pattern = RegExp('(?:^|[,;\\s])${RegExp.escape(name)}=([^;,]+)');
    final match = pattern.firstMatch(setCookieHeader);
    final value = match?.group(1)?.trim();
    return (value == null || value.isEmpty) ? null : value;
  }

  static Map<String, dynamic>? _decodeJsonMap(List<int> bodyBytes) {
    if (bodyBytes.isEmpty) {
      return null;
    }
    try {
      final rawBody = utf8.decode(bodyBytes, allowMalformed: true);
      if (rawBody.trim().isEmpty) {
        return null;
      }
      final decoded = jsonDecode(rawBody);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static String? _extractAccessToken(Map<String, dynamic>? body) {
    final data = body?['data'];
    if (data is Map<String, dynamic>) {
      final nested = data['accessToken'];
      if (nested is String && nested.isNotEmpty) {
        return nested;
      }
    }
    final topLevel = body?['accessToken'];
    return topLevel is String && topLevel.isNotEmpty ? topLevel : null;
  }

  static String _mapGoogleLoginError(
    int statusCode,
    Map<String, dynamic>? body,
    String? googleEmail,
  ) {
    final message = body?['message']?.toString().toLowerCase() ?? '';
    if (statusCode >= 500) {
      return 'Máy chủ ScamShield đang gặp sự cố. Vui lòng thử đăng nhập lại sau.';
    }
    if (statusCode == 404) {
      if (message.contains('chưa được đăng ký') ||
          message.contains('not registered')) {
        final email = googleEmail?.trim() ?? '';
        final account = email.isEmpty
            ? 'Tài khoản Google này'
            : "Tài khoản với email '$email'";
        return '$account chưa được đăng ký trong hệ thống. Vui lòng đăng ký trước.';
      }
      return 'Máy chủ ScamShield chưa hỗ trợ đăng nhập Google tại địa chỉ API này.';
    }
    if (RegExp(r'(banned|inactive|suspended)').hasMatch(message)) {
      return 'Tài khoản ScamShield đang bị khóa hoặc tạm ngưng. Vui lòng liên hệ hỗ trợ.';
    }
    if (statusCode == 401 || statusCode == 400) {
      return message.contains('chưa được xác thực')
          ? 'Email Google chưa được xác minh. Hãy xác minh email rồi thử lại.'
          : 'Máy chủ ScamShield không xác thực được mã Google. Hãy đăng nhập lại.';
    }
    return _mapGeneralErrorMessage(
      statusCode,
      null,
      fallback:
          'Máy chủ ScamShield không thể hoàn tất đăng nhập Google. Vui lòng thử lại.',
    );
  }

  static String _mapLoginErrorMessage(
    int statusCode,
    Map<String, dynamic>? body,
  ) {
    final rawMessage = (body?['message'] as String?)?.trim() ?? '';
    final lower = rawMessage.toLowerCase();

    if (lower.contains('banned') ||
        lower.contains('suspended') ||
        lower.contains('inactive')) {
      return 'Tài khoản của bạn đang bị khóa hoặc tạm ngưng. Vui lòng liên hệ hỗ trợ.';
    }
    if (statusCode == 401 ||
        lower.contains('invalid username') ||
        lower.contains('bad credentials')) {
      return 'Số điện thoại, email hoặc mật khẩu không chính xác.';
    }
    return _mapGeneralErrorMessage(
      statusCode,
      body,
      fallback: 'Đăng nhập thất bại. Vui lòng thử lại.',
    );
  }

  static String _mapGeneralErrorMessage(
    int statusCode,
    Map<String, dynamic>? body, {
    required String fallback,
  }) {
    final rawMessage = (body?['message'] as String?)?.trim();
    if (rawMessage != null && _hasVietnameseDiacritics(rawMessage)) {
      return rawMessage;
    }
    if (statusCode == 400) {
      return 'Thông tin chưa hợp lệ. Vui lòng kiểm tra lại.';
    }
    if (statusCode == 401) {
      return 'Phiên đăng nhập không hợp lệ hoặc đã hết hạn.';
    }
    if (statusCode == 403) {
      return 'Bạn không có quyền thực hiện thao tác này.';
    }
    if (statusCode == 429) {
      return 'Bạn đã thao tác quá nhiều lần. Vui lòng chờ một lúc rồi thử lại.';
    }
    if (statusCode >= 500) {
      return 'Máy chủ đang gặp sự cố. Vui lòng thử lại sau.';
    }
    return fallback;
  }

  static bool _hasVietnameseDiacritics(String value) {
    return RegExp(r'[À-ÖØ-öø-ÿĂăĐđĨĩŨũƠơƯư\u1EA0-\u1EF9]').hasMatch(value);
  }
}
