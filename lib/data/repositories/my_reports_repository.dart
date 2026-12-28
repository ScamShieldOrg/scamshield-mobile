import 'dart:typed_data';

import '../models/api_exception.dart';
import '../models/my_report_models.dart';
import '../services/my_reports_api_service.dart';

class MyReportsRepository {
  MyReportsRepository({MyReportsApiService? apiService})
    : _apiService = apiService ?? MyReportsApiService();

  final MyReportsApiService _apiService;

  Future<MyReportSummaryMetrics> fetchSummaryMetrics({
    required String accessToken,
  }) {
    return _apiService.getSummaryMetrics(accessToken: accessToken);
  }

  Future<MyReportStatusCounts> fetchStatusCounts({
    required String accessToken,
  }) {
    return _apiService.getStatusCounts(accessToken: accessToken);
  }

  Future<List<MyReportCategory>> fetchCategories({
    required String accessToken,
  }) {
    return _apiService.getCategories(accessToken: accessToken);
  }

  Future<List<MyReportRegion>> fetchRegions() {
    return _apiService.getRegions();
  }

  Future<MyReportsPage> fetchTrackingReports({
    required String accessToken,
    String? search,
    MyReportStatus status = MyReportStatus.all,
    int? categoryId,
    int? days,
    int page = 0,
    int size = 10,
  }) {
    return _apiService.getTrackingReports(
      accessToken: accessToken,
      search: search,
      status: status,
      categoryId: categoryId,
      days: days,
      page: page,
      size: size,
    );
  }

  Future<MyReportDetail> fetchReportDetail({
    required String accessToken,
    required int id,
  }) {
    return _apiService.getReportDetail(accessToken: accessToken, id: id);
  }

  Future<MyReportDetail> updateReport({
    required String accessToken,
    required int id,
    required String description,
    int? categoryId,
    String? regionCode,
    List<MyReportEvidence>? evidences,
    bool? detachAudioRecording,
  }) {
    return _apiService.updateOwnReport(
      accessToken: accessToken,
      id: id,
      description: description,
      categoryId: categoryId,
      regionCode: regionCode,
      evidences: evidences,
      detachAudioRecording: detachAudioRecording,
    );
  }

  Future<MyReportDetail> restoreOriginalEvidence({
    required String accessToken,
    required int id,
    required int evidenceId,
  }) => _apiService.restoreOriginalEvidence(
    accessToken: accessToken,
    id: id,
    evidenceId: evidenceId,
  );

  Future<({Uint8List bytes, String readUrl})> loadEvidence({
    required String accessToken,
    required int reportId,
    required MyReportEvidence evidence,
    bool original = false,
    bool published = false,
  }) async {
    String readUrl(MyReportEvidence? item) {
      final url = published
          ? item?.publishedReadUrl
          : original
          ? item?.originalReadUrl
          : item?.readUrl;
      if (url == null || url.isEmpty) {
        throw const ApiException('Tệp minh chứng chưa có liên kết đọc.');
      }
      return url;
    }

    Future<({Uint8List bytes, String readUrl})> download(
      MyReportEvidence? item,
    ) async {
      final url = readUrl(item);
      return (
        bytes: await _apiService.downloadEvidenceBytes(url),
        readUrl: url,
      );
    }

    try {
      return await download(evidence);
    } on ApiException catch (error) {
      if (evidence.id == null ||
          !const {400, 401, 403, 404, 410}.contains(error.statusCode)) {
        rethrow;
      }
    }

    final detail = await fetchReportDetail(
      accessToken: accessToken,
      id: reportId,
    );
    final refreshed = detail.evidences
        .where((item) => item.id == evidence.id)
        .firstOrNull;
    return download(refreshed);
  }

  Future<MyReportEvidence> uploadEvidenceBytes({
    int? evidenceId,
    required String accessToken,
    required String fileName,
    required Uint8List bytes,
  }) {
    return _apiService.uploadEvidenceBytes(
      evidenceId: evidenceId,
      accessToken: accessToken,
      fileName: fileName,
      bytes: bytes,
    );
  }

  Future<void> withdrawReport({required String accessToken, required int id}) {
    return _apiService.withdrawOwnReport(accessToken: accessToken, id: id);
  }
}
