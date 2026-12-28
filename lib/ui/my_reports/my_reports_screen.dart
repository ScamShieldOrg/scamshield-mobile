import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../data/models/api_exception.dart';
import '../../data/models/my_report_models.dart';
import '../../data/repositories/my_reports_repository.dart';
import '../auth/login_screen.dart';
import '../auth/session_expired_dialog.dart';
import '../report/report_screen.dart';
import '../auth/protected_session_guard.dart';
import '../shared/guest_menu.dart';
import '../shared/scamshield_header.dart';
import '../shared/scamshield_navigation.dart';
import 'my_report_card.dart';
import 'my_report_detail_screen.dart';
import 'my_reports_filter_bar.dart';
import 'my_reports_formatting.dart';
import 'my_reports_metrics_grid.dart';
import 'my_reports_viewmodel.dart';
import 'withdraw_report_dialog.dart';

class MyReportsScreen extends StatefulWidget {
  const MyReportsScreen({super.key, this.onSignOut, this.onLightModeChanged});

  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  State<MyReportsScreen> createState() => _MyReportsScreenState();
}

class _MyReportsScreenState extends State<MyReportsScreen> {
  late final MyReportsViewModel _viewModel;
  String? _loadedToken;
  bool _showingSessionExpired = false;

  @override
  void initState() {
    super.initState();
    final repository =
        context.read<MyReportsRepository?>() ?? MyReportsRepository();
    _viewModel = MyReportsViewModel(repository)..addListener(_onReportUpdate);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncAndLoad();
    });
  }

  @override
  void dispose() {
    _viewModel.dispose();
    super.dispose();
  }

  void _onReportUpdate() {
    final token = _viewModel.expiredToken;
    if (token != null) _handleSessionExpired(token);
  }

  Future<void> _handleSessionExpired(String token) async {
    if (!mounted || _showingSessionExpired) return;
    _showingSessionExpired = true;
    try {
      await showSessionExpiredDialog(
        context,
        expiredToken: token,
        leaveOnCancel: true,
      );
    } finally {
      _showingSessionExpired = false;
    }
  }

  void _syncAndLoad() {
    final token = context.read<AuthState?>()?.session?.accessToken;
    if (token == null || token.isEmpty) return;
    if (_loadedToken != token) {
      _loadedToken = token;
      _viewModel.loadAll(accessToken: token);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openCreateReport() async {
    final verifiedToken = await verifyProtectedSession(context);
    if (!mounted || verifiedToken == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReportScreen(
          accessToken: verifiedToken,
          onSignOut: widget.onSignOut,
          onLightModeChanged: widget.onLightModeChanged,
        ),
      ),
    );
    if (mounted) {
      final currentToken = context.read<AuthState?>()?.session?.accessToken;
      if (currentToken != null) {
        await _viewModel.loadAll(accessToken: currentToken);
      }
    }
  }

  Future<void> _openDetail(
    MyReportItem item,
    String token, {
    bool startInEdit = false,
  }) async {
    final reportId = item.rawId > 0
        ? item.rawId
        : int.tryParse(item.id.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (reportId <= 0) {
      _showSnack('Mã báo cáo không hợp lệ.');
      return;
    }

    final verifiedToken = await verifyProtectedSession(context);
    if (!mounted || verifiedToken != token) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MyReportDetailScreen(
          reportId: reportId,
          accessToken: token,
          initialEdit: startInEdit,
        ),
      ),
    );
    if (changed == true && mounted) {
      await _viewModel.loadAll(accessToken: token);
    }
  }

  Future<void> _confirmWithdraw(MyReportItem item, String token) async {
    final confirmed = await showWithdrawReportDialog(
      context,
      reportCode: formatReportLabel(item.rawId, code: item.id),
      targetDisplay: formatReportTargetDisplay(
        item.targetValue,
        item.targetType,
      ),
    );

    if (confirmed != true || !mounted) return;
    final reportId = item.rawId > 0
        ? item.rawId
        : int.tryParse(item.id.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (reportId <= 0) return;

    try {
      await _viewModel.withdrawReport(accessToken: token, id: reportId);
      if (mounted) _showSnack('Đã thu hồi báo cáo.');
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        await _handleSessionExpired(token);
        return;
      }
      _showSnack(error.message);
      if (error.statusCode == 409 && mounted) {
        await _viewModel.loadAll(accessToken: token);
      }
    } catch (_) {
      if (mounted) _showSnack('Không thể thu hồi báo cáo. Vui lòng thử lại.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = context.watch<AuthState?>();
    final user = authState?.user;
    final token = authState?.session?.accessToken;
    final isAuthenticated = token != null && token.isNotEmpty;

    if (isAuthenticated && _loadedToken != token) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncAndLoad();
      });
    }

    return ChangeNotifierProvider<MyReportsViewModel>.value(
      value: _viewModel,
      child: Scaffold(
        extendBody: true,
        appBar: const ScamShieldHeader(pageTitle: 'Báo cáo của tôi'),
        endDrawer: GuestMenu(
          user: user,
          onSignOut: widget.onSignOut,
          onLightModeChanged: widget.onLightModeChanged,
          isMyReportsOpen: true,
        ),
        bottomNavigationBar: ScamShieldNavigation(
          selected: ScamShieldTab.menu,
          onSignOut: widget.onSignOut,
          onLightModeChanged: widget.onLightModeChanged,
        ),
        body: SafeArea(
          top: false,
          child: isAuthenticated
              ? _buildBody(token)
              : _buildSignInRequired(context),
        ),
      ),
    );
  }

  Widget _buildSignInRequired(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.folder_shared_outlined,
                      size: 26,
                      color: colors.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Đăng nhập để xem báo cáo',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  'Theo dõi trạng thái kiểm duyệt, điểm uy tín và lịch sử các báo cáo bạn đã gửi.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: colors.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).push<bool>(
                      MaterialPageRoute(builder: (_) => const LoginScreen()),
                    );
                  },
                  icon: const Icon(Icons.login_rounded, size: 18),
                  label: const Text('Đăng nhập'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(String token) {
    return Consumer<MyReportsViewModel>(
      builder: (context, viewModel, _) {
        final colors = Theme.of(context).colorScheme;
        return RefreshIndicator(
          color: colors.primary,
          onRefresh: () => viewModel.loadAll(accessToken: token),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('my_reports_create_button'),
                      onPressed: () => _openCreateReport(),
                      icon: const Icon(Icons.add_rounded, size: 19),
                      label: const Text(
                        'Gửi báo cáo mới',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    MyReportsMetricsGrid(
                      metrics: viewModel.metrics,
                      isLoading: viewModel.isLoadingMetrics,
                    ),
                    const SizedBox(height: 18),
                    MyReportsFilterBar(
                      searchQuery: viewModel.searchQuery,
                      selectedStatus: viewModel.selectedStatus,
                      selectedCategoryId: viewModel.selectedCategoryId,
                      selectedDays: viewModel.selectedDays,
                      statusCounts: viewModel.statusCounts,
                      categories: viewModel.categories,
                      onSearchChanged: (value) =>
                          viewModel.updateSearch(value, accessToken: token),
                      onStatusSelected: (status) =>
                          viewModel.selectStatus(status, accessToken: token),
                      onCategorySelected: (catId) =>
                          viewModel.selectCategory(catId, accessToken: token),
                      onDaysSelected: (days) =>
                          viewModel.selectDays(days, accessToken: token),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  'Tổng kết quả',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: colors.onSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.secondaryContainer,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${formatVietnameseCount(viewModel.totalItems)} mục',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: colors.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Làm mới danh sách',
                          onPressed: viewModel.isLoadingList
                              ? null
                              : () => viewModel.loadAll(accessToken: token),
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (viewModel.isLoadingList && viewModel.items.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 40),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (viewModel.errorMessage != null &&
                        viewModel.items.isEmpty)
                      _buildErrorState(
                        context,
                        viewModel.errorMessage!,
                        () => viewModel.loadAll(accessToken: token),
                      )
                    else if (viewModel.items.isEmpty)
                      _buildEmptyState(context, viewModel, token)
                    else ...[
                      for (final item in viewModel.items) ...[
                        MyReportCard(
                          item: item,
                          onTap: () => _openDetail(item, token),
                          onAction: (action) => switch (action) {
                            MyReportCardAction.view => _openDetail(item, token),
                            MyReportCardAction.edit => _openDetail(
                              item,
                              token,
                              startInEdit: true,
                            ),
                            MyReportCardAction.withdraw => _confirmWithdraw(
                              item,
                              token,
                            ),
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (viewModel.hasNext)
                        OutlinedButton(
                          onPressed: viewModel.isLoadingMore
                              ? null
                              : () => viewModel.loadMore(accessToken: token),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(44),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: viewModel.isLoadingMore
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text(
                                  'Tải thêm báo cáo',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildErrorState(
    BuildContext context,
    String message,
    VoidCallback onRetry,
  ) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.error.withValues(alpha: 0.4)),
      ),
      child: Column(
        children: [
          Icon(Icons.error_outline_rounded, size: 30, color: colors.error),
          const SizedBox(height: 10),
          const Text(
            'Chưa thể tải danh sách báo cáo',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Thử lại'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    MyReportsViewModel viewModel,
    String token,
  ) {
    final colors = Theme.of(context).colorScheme;
    final hasFilters = viewModel.hasActiveFilters;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              hasFilters
                  ? Icons.filter_alt_off_outlined
                  : Icons.folder_open_outlined,
              size: 24,
              color: colors.primary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            hasFilters
                ? 'Không tìm thấy báo cáo phù hợp với bộ lọc hiện tại.'
                : 'Bạn chưa gửi báo cáo nào.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            hasFilters
                ? 'Thử xóa bớt bộ lọc hoặc đổi từ khóa tìm kiếm.'
                : 'Khi phát hiện số điện thoại, tài khoản ngân hàng hoặc website lừa đảo, hãy gửi báo cáo để bảo vệ cộng đồng.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: colors.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          if (hasFilters)
            OutlinedButton.icon(
              onPressed: () => viewModel.resetFilters(accessToken: token),
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text('Xóa bộ lọc'),
            )
          else
            FilledButton.icon(
              onPressed: () => _openCreateReport(),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Gửi báo cáo mới'),
            ),
        ],
      ),
    );
  }
}
