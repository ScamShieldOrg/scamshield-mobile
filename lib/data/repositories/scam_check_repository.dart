import 'package:flutter/services.dart';

import '../models/api_exception.dart';
import '../services/scam_check_service.dart';
import 'user_quota_repository.dart';

class ScamCheckRepository {
  final _service = ScamCheckService();
  final _userQuotaRepository = UserQuotaRepository();
  static const _storage = MethodChannel('scamshield/guest_session');
  String? _token;

  Future<ScamCheckQuota> refreshQuota({String? accessToken}) async {
    if (accessToken != null) return currentQuota(accessToken: accessToken);
    final previous = _token ?? await _storage.invokeMethod<String>('read');
    final token = await _service.restoreSession(previous);
    _token = token;
    if (previous != token) await _storage.invokeMethod<void>('write', token);
    return _service.quota(token);
  }

  Future<ScamCheckQuota> currentQuota({String? accessToken}) async {
    if (accessToken == null) return _service.quota(_token!);
    try {
      final quota = await _userQuotaRepository.fetchMyQuota(
        accessToken: accessToken,
      );
      return (
        remaining: quota.remaining.clamp(0, quota.limit),
        limit: quota.limit,
      );
    } on ApiException catch (error) {
      if (error.statusCode == 401) {
        throw const ScamCheckApiException(
          'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
          401,
        );
      }
      rethrow;
    }
  }

  Future<ScamCheckResult> analyze(
    String type,
    String content, {
    String? accessToken,
  }) => _service.analyze(
    accessToken ?? _token!,
    type,
    content,
    authenticated: accessToken != null,
  );
}
