import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/models/api_exception.dart';
import '../../data/models/my_report_models.dart';
import '../../data/repositories/my_reports_repository.dart';

class MyReportsViewModel extends ChangeNotifier {
  MyReportsViewModel(this._repository);

  final MyReportsRepository _repository;

  MyReportSummaryMetrics _metrics = MyReportSummaryMetrics.empty;
  MyReportStatusCounts _statusCounts = MyReportStatusCounts.empty;
  List<MyReportCategory> _categories = const [];
  List<MyReportItem> _items = const [];

  String _searchQuery = '';
  MyReportStatus _selectedStatus = MyReportStatus.all;
  int? _selectedCategoryId;
  int? _selectedDays = 30;

  int _currentPage = 0;
  int _totalItems = 0;
  bool _hasNext = false;
  bool _isLoadingMetrics = false;
  bool _isLoadingList = false;
  bool _isLoadingMore = false;
  String? _errorMessage;
  Timer? _searchDebounce;
  bool _disposed = false;
  int _listGeneration = 0;
  int _metaGeneration = 0;

  MyReportSummaryMetrics get metrics => _metrics;
  MyReportStatusCounts get statusCounts => _statusCounts;
  List<MyReportCategory> get categories => _categories;
  List<MyReportItem> get items => _items;
  String get searchQuery => _searchQuery;
  MyReportStatus get selectedStatus => _selectedStatus;
  int? get selectedCategoryId => _selectedCategoryId;
  int? get selectedDays => _selectedDays;
  int get totalItems => _totalItems;
  bool get hasNext => _hasNext;
  bool get isLoadingMetrics => _isLoadingMetrics;
  bool get isLoadingList => _isLoadingList;
  bool get isLoadingMore => _isLoadingMore;
  String? get errorMessage => _errorMessage;

  bool get hasActiveFilters =>
      _searchQuery.trim().isNotEmpty ||
      _selectedStatus != MyReportStatus.all ||
      _selectedCategoryId != null ||
      _selectedDays != 30;

  Future<void> loadAll({required String accessToken}) async {
    await Future.wait([
      _loadMeta(accessToken: accessToken),
      _loadReports(accessToken: accessToken, page: 0),
    ]);
  }

  Future<void> _loadMeta({required String accessToken}) async {
    final generation = ++_metaGeneration;
    _isLoadingMetrics = true;
    _safeNotify();

    try {
      final results = await Future.wait<Object>([
        _repository.fetchSummaryMetrics(accessToken: accessToken),
        _repository.fetchStatusCounts(accessToken: accessToken),
        _repository.fetchCategories(accessToken: accessToken),
      ]);
      if (_disposed || generation != _metaGeneration) return;
      _metrics = results[0] as MyReportSummaryMetrics;
      _statusCounts = results[1] as MyReportStatusCounts;
      _categories = results[2] as List<MyReportCategory>;
    } catch (_) {
      // Keep default/previous metrics if meta fetch fails so list remains usable.
    } finally {
      if (!_disposed && generation == _metaGeneration) {
        _isLoadingMetrics = false;
        _safeNotify();
      }
    }
  }

  String? _expiredToken;
  String? get expiredToken => _expiredToken;

  Future<void> _loadReports({
    required String accessToken,
    required int page,
  }) async {
    final generation = ++_listGeneration;
    _isLoadingMore = false;
    _isLoadingList = true;
    _errorMessage = null;
    _expiredToken = null;
    _safeNotify();

    try {
      final result = await _repository.fetchTrackingReports(
        accessToken: accessToken,
        search: _searchQuery,
        status: _selectedStatus,
        categoryId: _selectedCategoryId,
        days: _selectedDays,
        page: page,
        size: 10,
      );
      if (_disposed || generation != _listGeneration) return;
      _items = result.items;
      _currentPage = result.currentPage;
      _totalItems = result.totalItems;
      _hasNext = result.hasNext;
    } on ApiException catch (error) {
      if (_disposed || generation != _listGeneration) return;
      _errorMessage = error.message;
      if (error.statusCode == 401) _expiredToken = accessToken;
      _items = const [];
    } catch (_) {
      if (_disposed || generation != _listGeneration) return;
      _errorMessage =
          'Không thể tải danh sách báo cáo tiến trình. Vui lòng thử lại.';
      _items = const [];
    } finally {
      if (!_disposed && generation == _listGeneration) {
        _isLoadingList = false;
        _safeNotify();
      }
    }
  }

  void updateSearch(String value, {required String accessToken}) {
    if (_searchQuery == value) return;
    _searchQuery = value;
    _safeNotify();

    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 280), () {
      if (!_disposed) {
        _loadReports(accessToken: accessToken, page: 0);
      }
    });
  }

  Future<void> selectStatus(
    MyReportStatus status, {
    required String accessToken,
  }) async {
    if (_selectedStatus == status && _errorMessage == null) return;
    _selectedStatus = status;
    await _loadReports(accessToken: accessToken, page: 0);
  }

  Future<void> selectCategory(
    int? categoryId, {
    required String accessToken,
  }) async {
    if (_selectedCategoryId == categoryId && _errorMessage == null) return;
    _selectedCategoryId = categoryId;
    await _loadReports(accessToken: accessToken, page: 0);
  }

  Future<void> selectDays(int? days, {required String accessToken}) async {
    if (_selectedDays == days && _errorMessage == null) return;
    _selectedDays = days;
    await _loadReports(accessToken: accessToken, page: 0);
  }

  Future<void> resetFilters({required String accessToken}) async {
    _searchDebounce?.cancel();
    _searchQuery = '';
    _selectedStatus = MyReportStatus.all;
    _selectedCategoryId = null;
    _selectedDays = 30;
    await _loadReports(accessToken: accessToken, page: 0);
  }

  Future<void> loadMore({required String accessToken}) async {
    if (_isLoadingList || _isLoadingMore || !_hasNext) return;
    final generation = _listGeneration;
    _isLoadingMore = true;
    _safeNotify();

    try {
      final result = await _repository.fetchTrackingReports(
        accessToken: accessToken,
        search: _searchQuery,
        status: _selectedStatus,
        categoryId: _selectedCategoryId,
        days: _selectedDays,
        page: _currentPage + 1,
        size: 10,
      );
      if (_disposed || generation != _listGeneration) return;
      _items = [..._items, ...result.items];
      _currentPage = result.currentPage;
      _totalItems = result.totalItems;
      _hasNext = result.hasNext;
    } on ApiException catch (error) {
      if (!_disposed &&
          generation == _listGeneration &&
          error.statusCode == 401) {
        _expiredToken = accessToken;
      }
    } catch (_) {
      // Preserve existing loaded items if loading next page fails.
    } finally {
      if (!_disposed && generation == _listGeneration) {
        _isLoadingMore = false;
        _safeNotify();
      }
    }
  }

  Future<void> withdrawReport({
    required String accessToken,
    required int id,
  }) async {
    await _repository.withdrawReport(accessToken: accessToken, id: id);
    await loadAll(accessToken: accessToken);
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _searchDebounce?.cancel();
    super.dispose();
  }
}
