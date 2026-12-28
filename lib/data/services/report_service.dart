import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../../core/config/api_config.dart';
import '../models/api_exception.dart';
import 'session_request.dart';

typedef ReportOption = ({String code, String name});
typedef ReportEvidence = ({String name, Uint8List bytes});

class ReportService {
  ReportService({this.resolveToken});

  final SessionTokenResolver? resolveToken;

  static const Duration _regionsCacheTtl = Duration(minutes: 30);

  static ({List<ReportOption> items, DateTime fetchedAt})? _cachedRegions;

  static void clearCache({bool includeRegions = false}) {
    if (includeRegions) {
      _cachedRegions = null;
    }
  }

  @visibleForTesting
  static void clearAllCacheForTesting() {
    _cachedRegions = null;
  }

  Map<String, dynamic> _body(http.Response response) {
    if (response.statusCode == 401) {
      throw const ApiException(
        'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
        statusCode: 401,
      );
    }
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Máy chủ trả về dữ liệu không hợp lệ.');
    }
    if (response.statusCode >= 400 ||
        (data['isSuccess'] ?? data['success']) == false) {
      throw FormatException(data['message']?.toString() ?? 'Yêu cầu thất bại.');
    }
    return data;
  }

  Future<List<ReportOption>> categories(String token) async {
    final response = await sendSessionRequest(
      resolveToken,
      token,
      (token) => http
          .get(
            ApiConfig.endpoint('/user/reports/categories'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 20)),
    );
    return _options(_body(response)['data']);
  }

  Future<List<ReportOption>> regions({bool forceRefresh = false}) async {
    final cached = _cachedRegions;
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.fetchedAt) < _regionsCacheTtl) {
      return cached.items;
    }
    final response = await http
        .get(ApiConfig.endpoint('/dashboard/filters'))
        .timeout(const Duration(seconds: 20));
    final items = List<ReportOption>.unmodifiable(
      _options(_body(response)['data']?['regions']),
    );
    if (items.isNotEmpty) {
      _cachedRegions = (items: items, fetchedAt: DateTime.now());
    }
    return items;
  }

  List<ReportOption> _options(dynamic data) {
    if (data is! List) {
      throw const FormatException('Không tải được danh sách lựa chọn.');
    }
    return [
      for (final item in data)
        (code: item['code'].toString(), name: item['name'] as String),
    ];
  }

  Future<({int id, String code})> submit(
    String token,
    Map<String, Object> payload,
    List<ReportEvidence> evidence, {
    Map<int, ReportEvidence> originalImages = const {},
  }) async {
    final client = http.Client();
    Future<http.Response> send(String token) async {
      final request =
          http.MultipartRequest('POST', ApiConfig.endpoint('/reports'))
            ..headers['Authorization'] = 'Bearer $token'
            ..files.add(
              http.MultipartFile.fromString(
                'request',
                jsonEncode({
                  ...payload,
                  if (originalImages.isNotEmpty)
                    'originalImageIndexes': originalImages.keys.toList(),
                }),
                contentType: MediaType('application', 'json'),
              ),
            );
      request.files.addAll([
        for (final file in evidence) _attachment('files', file),
        for (final original in originalImages.values)
          _attachment('originalImages', original),
      ]);
      return client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(minutes: 2));
    }

    try {
      final response = await sendSessionRequest(resolveToken, token, send);
      final body = _body(response);
      final data = body['data'];
      if ((body['isSuccess'] ?? body['success']) != true ||
          data is! Map ||
          (data['id'] is! int || (data['id'] as int) <= 0)) {
        throw const FormatException('Chưa nhận được xác nhận lưu báo cáo.');
      }
      return (
        id: data['id'] as int,
        code: data['reportCode']?.toString() ?? '#RPT-${data['id']}',
      );
    } finally {
      client.close();
    }
  }

  http.MultipartFile _attachment(String field, ReportEvidence file) {
    final mime = switch (file.name.split('.').last.toLowerCase()) {
      'pdf' => MediaType('application', 'pdf'),
      'png' => MediaType('image', 'png'),
      _ => MediaType('image', 'jpeg'),
    };
    return http.MultipartFile.fromBytes(
      field,
      file.bytes,
      filename: file.name,
      contentType: mime,
    );
  }
}
