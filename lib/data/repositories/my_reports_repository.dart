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
  }) {
    return _apiService.updateOwnReport(
      accessToken: accessToken,
      id: id,
      description: description,
      categoryId: categoryId,
      regionCode: regionCode,
    );
  }

  Future<void> withdrawReport({required String accessToken, required int id}) {
    return _apiService.withdrawOwnReport(accessToken: accessToken, id: id);
  }
}
