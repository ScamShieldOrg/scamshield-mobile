import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../core/config/api_config.dart';
import '../models/api_exception.dart';
import '../models/my_report_models.dart';
import 'session_request.dart';

class MyReportsApiService {
  MyReportsApiService({
    http.Client? client,
    this.resolveToken,
    String? baseUrl,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client(),
       _baseUrl = baseUrl;

  final http.Client _client;
  final SessionTokenResolver? resolveToken;
  final String? _baseUrl;
  final Duration timeout;

  Future<MyReportSummaryMetrics> getSummaryMetrics({
    required String accessToken,
  }) async {
    final data = await _getData('/user/reports/metrics', accessToken);
    if (data is Map<String, dynamic>) {
      return MyReportSummaryMetrics.fromJson(data);
    }
    return MyReportSummaryMetrics.empty;
  }

  Future<MyReportStatusCounts> getStatusCounts({
    required String accessToken,
  }) async {
    final data = await _getData('/user/reports/status-counts', accessToken);
    if (data is Map<String, dynamic>) {
      return MyReportStatusCounts.fromJson(data);
    }
    return MyReportStatusCounts.empty;
  }

  Future<List<MyReportCategory>> getCategories({
    required String accessToken,
  }) async {
    final data = await _getData('/user/reports/categories', accessToken);
    if (data is! List) return const [];
    return data
        .whereType<Map<String, dynamic>>()
        .map(MyReportCategory.fromJson)
        .toList();
  }

  Future<List<MyReportRegion>> getRegions() async {
    final uri = ApiConfig.resolve(
      '/dashboard/filters',
      baseUrlOverride: _baseUrl,
    );
    final response = await _send(
      () => _client.get(uri, headers: const {'Accept': 'application/json'}),
    );
    final body = _parseResponse(response, fallback: 'Không thể tải khu vực.');
    final regions = body['data']?['regions'];
    if (regions is! List) return const [];
    return regions
        .whereType<Map<String, dynamic>>()
        .map(MyReportRegion.fromJson)
        .toList();
  }

  Future<MyReportsPage> getTrackingReports({
    required String accessToken,
    String? search,
    MyReportStatus status = MyReportStatus.all,
    int? categoryId,
    int? days,
    int page = 0,
    int size = 10,
  }) async {
    final query = <String, String>{
      'page': '$page',
      'size': '$size',
      'sort': 'createdAt,desc',
    };
    final trimmedSearch = search?.trim();
    if (trimmedSearch != null && trimmedSearch.isNotEmpty) {
      query['search'] = trimmedSearch;
    }
    if (status != MyReportStatus.all && status.apiValue != null) {
      query['status'] = status.apiValue!;
    }
    if (categoryId != null && categoryId > 0) {
      query['categoryId'] = '$categoryId';
    }
    if (days != null && days > 0) {
      query['days'] = '$days';
    }

    final uri = ApiConfig.resolve(
      '/user/reports/tracking',
      baseUrlOverride: _baseUrl,
    ).replace(queryParameters: query);

    final response = await _sendAuthenticated(
      accessToken,
      (token) => _client.get(uri, headers: _authHeaders(token)),
    );
    final body = _parseResponse(
      response,
      fallback: 'Không thể tải danh sách báo cáo tiến trình.',
    );
    final data = body['data'];
    if (data is Map<String, dynamic>) {
      return MyReportsPage.fromJson(data);
    }
    return const MyReportsPage(
      items: [],
      currentPage: 0,
      totalItems: 0,
      totalPages: 1,
      hasNext: false,
      hasPrevious: false,
    );
  }

  Future<MyReportDetail> getReportDetail({
    required String accessToken,
    required int id,
  }) async {
    final data = await _getData('/user/reports/$id', accessToken);
    if (data is! Map<String, dynamic>) {
      throw const ApiException('Không thể tải chi tiết báo cáo.');
    }
    return MyReportDetail.fromJson(data);
  }

  Future<MyReportDetail> updateOwnReport({
    required String accessToken,
    required int id,
    required String description,
    int? categoryId,
    String? regionCode,
    List<MyReportEvidence>? evidences,
    bool? detachAudioRecording,
  }) async {
    final uri = ApiConfig.resolve(
      '/user/reports/$id',
      baseUrlOverride: _baseUrl,
    );
    final payloadMap = <String, dynamic>{
      'detachAudioRecording': ?detachAudioRecording,
      'description': description.trim(),
      'categoryId': (categoryId != null && categoryId > 0) ? categoryId : null,
      'regionCode': (regionCode != null && regionCode.trim().isNotEmpty)
          ? regionCode.trim()
          : null,
    };
    if (evidences != null) {
      payloadMap['evidences'] = evidences.map((e) => e.toUpdateJson()).toList();
    }
    final payload = jsonEncode(payloadMap);
    final response = await _sendAuthenticated(
      accessToken,
      (token) => _client.put(
        uri,
        headers: {..._authHeaders(token), 'Content-Type': 'application/json'},
        body: payload,
      ),
    );
    final body = _parseResponse(
      response,
      fallback:
          'Không thể cập nhật báo cáo. Vui lòng kiểm tra lại thông tin và thử lại.',
    );
    final data = body['data'];
    if (data is! Map<String, dynamic>) {
      throw const ApiException('Máy chủ không trả về dữ liệu báo cáo mới.');
    }
    return MyReportDetail.fromJson(data);
  }

  Future<MyReportDetail> restoreOriginalEvidence({
    required String accessToken,
    required int id,
    required int evidenceId,
  }) async {
    final uri = ApiConfig.resolve(
      '/user/reports/$id/evidence/$evidenceId/original',
      baseUrlOverride: _baseUrl,
    );
    final response = await _sendAuthenticated(
      accessToken,
      (token) => _client.put(uri, headers: _authHeaders(token)),
    );
    final data = _parseResponse(
      response,
      fallback: 'Không thể khôi phục ảnh gốc.',
    )['data'];
    if (data is! Map<String, dynamic>) {
      throw const ApiException('Không nhận được kết quả khôi phục ảnh gốc.');
    }
    return MyReportDetail.fromJson(data);
  }

  Future<Uint8List> downloadEvidenceBytes(String readUrl) async {
    final uri = Uri.tryParse(readUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const ApiException('Đường dẫn tệp minh chứng không hợp lệ.');
    }
    final response = await _send(() => _client.get(uri));
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        response.bodyBytes.isEmpty) {
      throw ApiException(
        'Không thể tải tệp minh chứng.',
        statusCode: response.statusCode,
      );
    }
    return response.bodyBytes;
  }

  Future<MyReportEvidence> uploadEvidenceBytes({
    int? evidenceId,
    required String accessToken,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final extension = fileName.split('.').last.toLowerCase();
    final contentType = switch (extension) {
      'pdf' => 'application/pdf',
      'png' => 'image/png',
      _ => 'image/jpeg',
    };
    final presignUri = ApiConfig.resolve(
      '/reports/presigned-url',
      baseUrlOverride: _baseUrl,
    );
    final presignResponse = await _sendAuthenticated(
      accessToken,
      (token) => _client.post(
        presignUri,
        headers: {..._authHeaders(token), 'Content-Type': 'application/json'},
        body: jsonEncode({'fileName': fileName, 'contentType': contentType}),
      ),
    );
    final presignBody = _parseResponse(
      presignResponse,
      fallback: 'Không thể tải tệp minh chứng lên máy chủ. Vui lòng thử lại.',
    );
    final data = presignBody['data'];
    final uploadUrl = data is Map ? data['uploadUrl']?.toString() : null;
    final fileUrl = data is Map ? data['fileUrl']?.toString() : null;
    if (uploadUrl == null ||
        uploadUrl.isEmpty ||
        fileUrl == null ||
        fileUrl.isEmpty) {
      throw const ApiException('Không thể khởi tạo tải lên minh chứng.');
    }

    final putUri = Uri.parse(uploadUrl);
    final putResponse = await _send(
      () => _client.put(
        putUri,
        headers: {'Content-Type': contentType},
        body: bytes,
      ),
      requestTimeout: const Duration(minutes: 2),
    );
    if (putResponse.statusCode < 200 || putResponse.statusCode >= 300) {
      throw const ApiException('Tải tệp minh chứng lên máy chủ thất bại.');
    }

    return MyReportEvidence(
      id: evidenceId,
      evidenceType: extension == 'jpeg' ? 'JPG' : extension.toUpperCase(),
      fileUrl: fileUrl,
      fileName: fileName,
    );
  }

  Future<void> withdrawOwnReport({
    required String accessToken,
    required int id,
  }) async {
    final uri = ApiConfig.resolve(
      '/user/reports/$id',
      baseUrlOverride: _baseUrl,
    );
    final response = await _sendAuthenticated(
      accessToken,
      (token) => _client.delete(uri, headers: _authHeaders(token)),
    );
    _parseResponse(response, fallback: 'Không thể thu hồi báo cáo.');
  }

  Map<String, String> _authHeaders(String accessToken) => {
    'Accept': 'application/json',
    'Authorization': 'Bearer $accessToken',
  };

  void close() => _client.close();

  Future<Map<String, dynamic>> fetchAudioEvidence(
    String accessToken,
    int id, {
    bool playback = false,
  }) async {
    final suffix = playback ? '?playback=true' : '';
    final data = await _getData(
      '/user/reports/$id/audio-evidence$suffix',
      accessToken,
    );
    if (data is Map<String, dynamic>) return data;
    throw const ApiException('Chưa tải được bản ghi âm của báo cáo.');
  }

  Future<dynamic> _getData(String path, String accessToken) async {
    final uri = ApiConfig.resolve(path, baseUrlOverride: _baseUrl);
    final response = await _sendAuthenticated(
      accessToken,
      (token) => _client.get(uri, headers: _authHeaders(token)),
    );
    final body = _parseResponse(
      response,
      fallback: 'Không thể tải dữ liệu báo cáo.',
    );
    return body['data'];
  }

  Future<http.Response> _sendAuthenticated(
    String accessToken,
    Future<http.Response> Function(String token) request,
  ) => sendSessionRequest(
    resolveToken,
    accessToken,
    (token) => _send(() => request(token)),
  );

  Future<http.Response> _send(
    Future<http.Response> Function() request, {
    Duration? requestTimeout,
  }) async {
    try {
      return await request().timeout(requestTimeout ?? timeout);
    } on TimeoutException {
      throw const ApiException(
        'Máy chủ phản hồi quá lâu. Vui lòng kiểm tra kết nối và thử lại.',
      );
    } on ApiException {
      rethrow;
    } catch (_) {
      throw const ApiException(
        'Không thể kết nối đến máy chủ. Vui lòng kiểm tra mạng và thử lại.',
      );
    }
  }

  Map<String, dynamic> _parseResponse(
    http.Response response, {
    required String fallback,
  }) {
    if (response.statusCode == 401) {
      throw const ApiException(
        'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
        statusCode: 401,
      );
    }
    if (response.statusCode == 403) {
      throw const ApiException(
        'Bạn không có quyền thực hiện thao tác này.',
        statusCode: 403,
      );
    }
    if (response.statusCode == 409) {
      throw const ApiException(
        'Báo cáo đã bắt đầu được kiểm duyệt hoặc đã thu hồi. Trạng thái đã được cập nhật.',
        statusCode: 409,
      );
    }
    if (response.statusCode == 404) {
      throw const ApiException(
        'Không tìm thấy báo cáo hoặc bạn không có quyền truy cập.',
        statusCode: 404,
      );
    }
    if (response.statusCode == 413) {
      throw const ApiException(
        'Tệp minh chứng vượt quá dung lượng cho phép. Vui lòng chọn tệp nhỏ hơn.',
        statusCode: 413,
      );
    }
    if (response.statusCode >= 500) {
      throw ApiException(
        'Máy chủ đang bận hoặc gặp sự cố. Vui lòng thử lại sau ít phút.',
        statusCode: response.statusCode,
      );
    }

    Map<String, dynamic>? body;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        body = decoded;
      }
    } catch (_) {
      body = null;
    }

    final ok =
        response.statusCode >= 200 &&
        response.statusCode < 300 &&
        body != null &&
        ((body['isSuccess'] ?? body['success']) != false);

    if (!ok) {
      final details = body?['data'];
      final validationErrors = <String>{
        if (response.statusCode == 400 && details is Map<String, dynamic>)
          for (final value in details.values)
            if (value is String) _sanitizeServerMessage(value, fallback: ''),
      }..remove('');
      final friendly = validationErrors.isNotEmpty
          ? validationErrors.join(' ')
          : _sanitizeServerMessage(
              body?['message']?.toString(),
              fallback: fallback,
            );
      throw ApiException(friendly, statusCode: response.statusCode);
    }
    return body;
  }

  String _sanitizeServerMessage(String? raw, {required String fallback}) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return fallback;
    final technicalPattern = RegExp(
      r'\b(json|multipart|content-type|exception|sql|stack|http|socket|null|malformed|request body|request part)\b',
      caseSensitive: false,
    );
    final hasVietnameseDiacritics = RegExp(
      r'[Đđ\u00c0-\u1ef9]',
    ).hasMatch(trimmed);
    if (technicalPattern.hasMatch(trimmed) || !hasVietnameseDiacritics) {
      return fallback;
    }
    return trimmed;
  }
}
