import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/config/api_config.dart';
import '../models/api_exception.dart';
import 'session_request.dart';

class AudioRecordingService {
  AudioRecordingService({this.resolveToken});

  final SessionTokenResolver? resolveToken;
  static const _path = '/audio/recordings';

  Future<Map<String, dynamic>> getRecording(
    String token, {
    required String recordingId,
    required String clientRecordingId,
  }) async {
    if (recordingId.isNotEmpty) {
      return _object(
        await _get(token, '$_path/${Uri.encodeComponent(recordingId)}'),
      );
    }
    if (clientRecordingId.isNotEmpty) {
      final items = await _get(token, '$_path?limit=100');
      if (items is List) {
        for (final item in items.whereType<Map<String, dynamic>>()) {
          final id = item['recordingId'];
          if (item['clientRecordingId'] == clientRecordingId &&
              id is String &&
              id.isNotEmpty) {
            return _object(
              await _get(token, '$_path/${Uri.encodeComponent(id)}'),
            );
          }
        }
      }
    }
    throw const ApiException('Chưa tìm thấy bản ghi cuộc gọi trên máy chủ.');
  }

  Future<Uri> playbackUrl(String token, String recordingId) async {
    final data = _object(
      await _get(
        token,
        '$_path/${Uri.encodeComponent(recordingId)}/playback-url',
      ),
    );
    final url = Uri.tryParse(data['playbackUrl']?.toString() ?? '');
    if (url == null || !url.isScheme('https') || url.host.isEmpty) {
      throw const ApiException('Đường dẫn phát bản ghi âm không hợp lệ.');
    }
    return url;
  }

  Future<Object?> _get(String token, String path) async {
    final response = await sendSessionRequest(resolveToken, token, (token) {
      return http
          .get(
            ApiConfig.endpoint(path),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 20));
    });
    if (response.statusCode >= 400) {
      throw ApiException(
        response.statusCode == 401
            ? 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.'
            : 'Không thể lấy bản ghi cuộc gọi từ máy chủ.',
        statusCode: response.statusCode,
      );
    }
    final body = _object(jsonDecode(utf8.decode(response.bodyBytes)));
    if ((body['success'] ?? body['isSuccess']) == false) {
      throw const ApiException('Không thể lấy bản ghi cuộc gọi từ máy chủ.');
    }
    return body['data'];
  }

  Map<String, dynamic> _object(Object? data) {
    if (data is Map<String, dynamic>) return data;
    throw const FormatException('Dữ liệu bản ghi âm không hợp lệ.');
  }
}
