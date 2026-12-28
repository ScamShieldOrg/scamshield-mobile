import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/config/api_config.dart';
import '../../ui/shared/tier2_analysis_model.dart';
import '../models/api_exception.dart';
import 'session_request.dart';

typedef ScamCheckQuota = ({
  int remaining,
  int limit,
  String? rankName,
  String? resetsAt,
});
typedef ScamCheckTechnical = ({
  String model,
  int elapsedMs,
  String? aiVerdict,
  String? consensus,
  String? synthesis,
});

typedef ScamCheckResult = ({
  ScamCheckTechnical? technical,
  Tier2AnalysisData? tier2Analysis,
  String verdict,
  String? decidedByStage,
  ({String type, String value})? matchedIndicator,
  String? explanation,
  String? guidance,
  List<String> urgencyKeywords,
  String? technicalExplanation,
  num? confidence,
  num? riskScore,
  String? scamType,
  List<String> recommendations,
});

enum ScamCheckFailureKind { network, analysis }

class ScamCheckApiException implements Exception {
  const ScamCheckApiException(
    this.message, [
    this.statusCode,
    this.failureKind = ScamCheckFailureKind.analysis,
  ]);

  final String message;
  final int? statusCode;
  final ScamCheckFailureKind failureKind;
}

class ScamCheckService {
  ScamCheckService({
    this.resolveToken,
    this.retryDelay = const Duration(milliseconds: 1200),
  });

  final SessionTokenResolver? resolveToken;
  final Duration retryDelay;

  static const _transientGatewayStatusCodes = {408, 502, 503, 504};

  Future<String> restoreSession(String? token) async {
    final data = await _request(
      '/guest/sessions',
      body: {'sessionToken': token},
    );
    final sessionToken = data['sessionToken'];
    if (sessionToken is String && sessionToken.isNotEmpty) return sessionToken;
    throw const ScamCheckApiException('Máy chủ chưa cấp phiên khách.');
  }

  Future<ScamCheckQuota> quota(String token) async {
    final data = await _request('/guest/quota', token: token);
    final remaining = data['remaining'];
    final limit = data['limit'];
    if (remaining is int &&
        limit is int &&
        remaining >= 0 &&
        remaining <= limit) {
      return (
        remaining: remaining,
        limit: limit,
        rankName: null,
        resetsAt: _nonEmptyText(data['resetsAt']),
      );
    }
    throw const ScamCheckApiException('Máy chủ trả về hạn mức không hợp lệ.');
  }

  Future<ScamCheckResult> analyze(
    String token,
    String type,
    String content, {
    bool authenticated = false,
  }) async {
    final timer = Stopwatch()..start();
    final data = await _request(
      '/scam-checks',
      token: token,
      authenticated: authenticated,
      body: {'inputType': type, 'content': content},
      timeout: const Duration(seconds: 90),
      retryOnTransportFailure: false,
      isAnalysisRequest: true,
    );
    timer.stop();
    final ai = data['aiDetails'];
    final aiVerdict = ai is Map ? ai['verdict'] : null;
    final stage = data['decidedByStage'];
    final indicator = data['matchedIndicator'];
    final indicatorType = indicator is Map ? indicator['type'] : null;
    final indicatorValue = indicator is Map ? indicator['value'] : null;
    final verdict =
        (stage == 'BLACKLIST' ? data['verdict'] : null) ??
        (aiVerdict is Map ? aiVerdict['riskLevel'] : null) ??
        data['verdict'];
    if (verdict is! String || verdict.isEmpty) {
      throw const ScamCheckApiException(
        'Máy chủ chưa trả về kết quả kiểm tra.',
      );
    }
    final summary = aiVerdict is Map ? aiVerdict['summary'] : null;
    final explanation = summary ?? data['explanation'];
    final guidance = data['safetyGuidance'];
    final features = ai is Map
        ? ai['deterministicFeatures'] ?? ai['deterministic_features']
        : null;
    final urgency = features is Map ? features['urgency_indicators'] : null;
    final keywords = urgency is Map ? urgency['matched_keywords'] : null;
    final List<String> urgencyKeywords =
        type == 'MESSAGE' && keywords is List<Object?>
        ? keywords
              .whereType<String>()
              .map((word) => word.trim())
              .where((word) => word.isNotEmpty)
              .toSet()
              .toList()
        : const <String>[];
    final confidence =
        (aiVerdict is Map ? aiVerdict['confidence'] : null) ??
        data['confidence'];
    final technicalExplanation = data['explanation'];
    final score = aiVerdict is Map ? aiVerdict['riskScore'] : null;
    final scamType = aiVerdict is Map ? aiVerdict['scamType'] : null;
    final recommendations = ai is Map ? ai['recommendations'] : null;
    final audit = ai is Map ? ai['councilAudit'] : null;
    final deliberation = ai is Map
        ? ai['councilDeliberation'] ?? ai['council_deliberation']
        : null;
    final synthesis = _nonEmptyText(
      deliberation is Map
          ? deliberation['final_synthesis'] ?? deliberation['finalSynthesis']
          : null,
    );
    final consensus = synthesis == null
        ? null
        : RegExp(
            r'Tỷ lệ đồng thuận[^:.]*:\s*\**\s*(\d+(?:[.,]\d+)?\s*%)',
            caseSensitive: false,
          ).firstMatch(synthesis)?.group(1);
    final auditRatio = _nonEmptyText(
      audit is Map ? audit['consensusRatio'] : null,
    );
    final tier2Analysis = ai is Map
        ? Tier2AnalysisData.fromAiDetailsMap(
            ai.map((key, value) => MapEntry(key.toString(), value)),
            elapsedMs: timer.elapsedMilliseconds,
            fallbackVerdict: verdict,
            fallbackSummary: explanation is String ? explanation : null,
          )
        : null;
    return (
      technical: (
        model:
            _nonEmptyText(audit is Map ? audit['leadModel'] : null) ??
            'ScamShield Core',
        elapsedMs: timer.elapsedMilliseconds,
        aiVerdict: _nonEmptyText(
          aiVerdict is Map ? aiVerdict['riskLevel'] : null,
        ),
        consensus: consensus ?? auditRatio,
        synthesis: synthesis,
      ),
      tier2Analysis: tier2Analysis,
      verdict: verdict,
      decidedByStage: stage is String ? stage : null,
      matchedIndicator:
          indicatorType is String &&
              indicatorValue is String &&
              indicatorValue.trim().isNotEmpty
          ? (type: indicatorType, value: indicatorValue.trim())
          : null,
      explanation: explanation is String ? explanation : null,
      guidance: guidance is String ? guidance : null,
      urgencyKeywords: urgencyKeywords,
      technicalExplanation: technicalExplanation is String
          ? technicalExplanation
          : null,
      confidence: confidence is num && confidence >= 0 && confidence <= 1
          ? confidence
          : null,
      riskScore:
          verdict.toUpperCase() != 'UNKNOWN' &&
              score is num &&
              score >= 0 &&
              score <= 100
          ? score
          : null,
      scamType: scamType is String && scamType.trim().isNotEmpty
          ? scamType.trim()
          : null,
      recommendations: recommendations is List<Object?>
          ? recommendations
                .whereType<String>()
                .map((step) => step.trim())
                .where((step) => step.isNotEmpty)
                .toSet()
                .toList()
          : const <String>[],
    );
  }

  static String? _nonEmptyText(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;

  static bool _hasStructuredFailureEnvelope(List<int> bodyBytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bodyBytes));
      return decoded is Map && decoded['isSuccess'] == false;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    String? token,
    bool authenticated = false,
    Map<String, Object?>? body,
    Duration timeout = const Duration(seconds: 20),
    bool retryOnTransportFailure = false,
    bool isAnalysisRequest = false,
  }) async {
    final maxAttempts = retryOnTransportFailure ? 2 : 1;
    late final Uri uri;
    try {
      uri = ApiConfig.endpoint(path);
    } on FormatException {
      throw ScamCheckApiException(
        retryOnTransportFailure
            ? 'Lỗi phân tích: Chưa thể hoàn tất phân tích AI. Vui lòng thử lại.'
            : 'Chưa thể xử lý yêu cầu kiểm tra.',
        null,
        ScamCheckFailureKind.analysis,
      );
    }

    var attempt = 0;
    while (true) {
      final canRetry = attempt + 1 < maxAttempts;
      int? responseStatus;
      final client = http.Client();
      try {
        Future<http.Response> send(String? requestToken) {
          final headers = {
            'Accept': 'application/json',
            if (attempt > 0) 'Connection': 'close',
            if (requestToken != null && authenticated)
              'Authorization': 'Bearer $requestToken',
            if (requestToken != null && !authenticated)
              'X-Guest-Session': requestToken,
            if (body != null) 'Content-Type': 'application/json',
          };
          return (body == null
                  ? client.get(uri, headers: headers)
                  : client.post(uri, headers: headers, body: jsonEncode(body)))
              .timeout(timeout);
        }

        final response = authenticated && token != null
            ? await sendSessionRequest(resolveToken, token, send)
            : await send(token);
        final status = response.statusCode;
        responseStatus = status;
        if (status == 429) {
          throw ScamCheckApiException(
            'Bạn đã hết lượt kiểm tra hôm nay.',
            status,
          );
        }
        if (status == 401) {
          throw ScamCheckApiException(
            authenticated
                ? 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.'
                : 'Phiên khách đã hết hạn. Vui lòng cập nhật số lượt rồi thử lại.',
            status,
          );
        }
        if (_transientGatewayStatusCodes.contains(status)) {
          if (_hasStructuredFailureEnvelope(response.bodyBytes)) {
            throw ScamCheckApiException(
              'Lỗi phân tích: Chưa thể hoàn tất phân tích AI. Vui lòng thử lại sau.',
              status,
              ScamCheckFailureKind.analysis,
            );
          }
          if (!canRetry) {
            throw ScamCheckApiException(
              isAnalysisRequest
                  ? (attempt > 0
                        ? 'Lỗi đường truyền: Mất kết nối tới máy chủ phân tích sau khi đã tự động thử lại. Vui lòng kiểm tra mạng và thử lại.'
                        : 'Lỗi đường truyền: Mất kết nối tới máy chủ phân tích. Vui lòng kiểm tra mạng và thử lại.')
                  : 'Không kết nối được máy chủ. Vui lòng thử lại.',
              status,
              ScamCheckFailureKind.network,
            );
          }
        } else {
          final envelope = jsonDecode(utf8.decode(response.bodyBytes));
          if (envelope is Map<String, dynamic>) {
            final data = envelope['data'];
            if (status >= 200 &&
                status < 300 &&
                envelope['isSuccess'] == true &&
                data is Map<String, dynamic>) {
              return data;
            }
          }
          throw ScamCheckApiException(
            isAnalysisRequest
                ? 'Lỗi phân tích: Chưa thể hoàn tất phân tích AI. Vui lòng thử lại.'
                : 'Chưa thể xử lý yêu cầu kiểm tra.',
            status,
            ScamCheckFailureKind.analysis,
          );
        }
      } on ScamCheckApiException {
        rethrow;
      } on ApiException catch (error) {
        throw ScamCheckApiException(
          error.message,
          error.statusCode,
          error.statusCode == null
              ? ScamCheckFailureKind.network
              : ScamCheckFailureKind.analysis,
        );
      } on TimeoutException {
        throw const ScamCheckApiException(
          'Lỗi đường truyền: Máy chủ phản hồi quá lâu. Hãy kiểm tra số lượt trước khi thử lại.',
          null,
          ScamCheckFailureKind.network,
        );
      } on http.ClientException {
        if (!canRetry) {
          throw ScamCheckApiException(
            isAnalysisRequest
                ? (attempt > 0
                      ? 'Lỗi đường truyền: Không thể kết nối máy chủ sau khi đã tự động thử lại. Vui lòng kiểm tra mạng và thử lại.'
                      : 'Lỗi đường truyền: Không thể kết nối máy chủ phân tích. Vui lòng kiểm tra mạng và thử lại.')
                : 'Không kết nối được máy chủ. Vui lòng thử lại.',
            null,
            ScamCheckFailureKind.network,
          );
        }
      } on FormatException {
        throw ScamCheckApiException(
          isAnalysisRequest
              ? 'Lỗi phân tích: Chưa thể hoàn tất phân tích AI. Vui lòng thử lại.'
              : 'Chưa thể xử lý yêu cầu kiểm tra.',
          responseStatus,
          ScamCheckFailureKind.analysis,
        );
      } finally {
        client.close();
      }
      attempt++;
      if (retryDelay > Duration.zero) {
        await Future<void>.delayed(retryDelay);
      }
    }
  }
}
