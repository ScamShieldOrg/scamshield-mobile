import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../app/user_quota_state.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/dispute_models.dart';
import '../../data/repositories/dispute_repository.dart';
import '../auth/login_screen.dart';
import '../auth/protected_session_guard.dart';
import '../auth/session_expired_dialog.dart';
import '../shared/ai_quota_banner.dart';
import '../shared/empty_state_card.dart';
import '../shared/guest_menu.dart';
import '../shared/scamshield_header.dart';
import '../shared/scamshield_navigation.dart';
import '../shared/scamshield_toast.dart';
import 'dispute_tracking_viewmodel.dart';
import 'submit_dispute_screen.dart';

class DisputeTrackingScreen extends StatefulWidget {
  const DisputeTrackingScreen({super.key});

  @override
  State<DisputeTrackingScreen> createState() => _DisputeTrackingScreenState();
}

class _DisputeTrackingScreenState extends State<DisputeTrackingScreen> {
  late final DisputeTrackingViewModel _viewModel;
  String? _loadedAccessToken;
  bool _showingSessionExpired = false;

  Color _emerald(bool isDark) =>
      isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
  Color _emeraldSoftBg(bool isDark) =>
      isDark ? const Color(0x2610B981) : const Color(0xFFECFDF5);
  Color _infoFg(bool isDark) =>
      isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0369A1);
  Color _infoBg(bool isDark) =>
      isDark ? const Color(0x290EA5E9) : const Color(0xFFE0F2FE);
  Color _reviewFg(bool isDark) =>
      isDark ? const Color(0xFF93C5FD) : const Color(0xFF2563EB);
  Color _reviewBg(bool isDark) =>
      isDark ? const Color(0x293B82F6) : const Color(0xFFE8EEFF);
  Color _errorFg(bool isDark) =>
      isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
  Color _errorBg(bool isDark) =>
      isDark ? const Color(0x2BF43F5E) : const Color(0xFFFEE2E2);
  Color _errorBorder(bool isDark) =>
      isDark ? const Color(0x4DFB7185) : AppTheme.errorBorder;
  Color _tabTrackBg(bool isDark) =>
      isDark ? const Color(0xFF121928) : const Color(0xFFEEF2FA);
  Color _subtleBoxBg(bool isDark) =>
      isDark ? const Color(0xFF11192A) : AppTheme.page;
  Color _innerCardBg(bool isDark) =>
      isDark ? const Color(0xFF1D283E) : Colors.white;
  Color _ctaBg(bool isDark) => isDark ? const Color(0xFF10B981) : AppTheme.navy;
  Color _ctaFg(bool isDark) => isDark ? const Color(0xFF020617) : Colors.white;

  @override
  void initState() {
    super.initState();
    final repository =
        context.read<DisputeRepository?>() ?? DisputeRepository();
    _viewModel = DisputeTrackingViewModel(disputeRepository: repository)
      ..addListener(_onDisputeUpdate);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _syncAndLoad();
    });
  }

  @override
  void dispose() {
    _viewModel.dispose();
    super.dispose();
  }

  Future<void> _onDisputeUpdate() async {
    final token = _viewModel.expiredToken;
    if (!mounted || token == null || _showingSessionExpired) return;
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
    final authState = context.read<AuthState?>();
    final user = authState?.user;
    final token = authState?.session?.accessToken;
    final isRegisteredUser =
        user != null && user.role.toUpperCase() == 'REGISTERED_USER';
    if (!isRegisteredUser || token == null || token.isEmpty) {
      return;
    }

    final quotaState = context.read<UserQuotaState?>();
    if (quotaState != null && !quotaState.isLoading) {
      quotaState.refresh();
    }

    if (_loadedAccessToken != token) {
      _loadedAccessToken = token;
      _viewModel.loadAll(accessToken: token);
    }
  }

  void _showNotice(
    String message, {
    ScamShieldToastTone tone = ScamShieldToastTone.info,
  }) {
    ScamShieldToast.show(context, message: message, tone: tone);
  }

  Future<void> _openSubmitDispute() async {
    final token = await verifyProtectedSession(context);
    if (!mounted || token == null) return;
    Navigator.of(context).pushReplacement<void, void>(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => const SubmitDisputeScreen(),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );
  }

  Future<void> _handleSignOut(AuthState authState) async {
    await authState.signOut();
    if (!mounted) {
      return;
    }
    _showNotice('Đã đăng xuất an toàn.', tone: ScamShieldToastTone.success);
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    }
  }

  void _openDisputeDetailSheet(DisputeRecord item) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        final sheetColors = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: sheetColors.outlineVariant,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Chi tiết hồ sơ ${item.displayCode}',
                        style: TextStyle(
                          fontFamily: 'sans-serif',
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: sheetColors.onSurface,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: sheetColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                Divider(color: sheetColors.outlineVariant),
                const SizedBox(height: 8),
                if (item.indicator != null) ...[
                  Text(
                    '${item.indicator!.fieldLabel} ${item.indicator!.displayValue}',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: sheetColors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  formatDisputeSubmittedAt(item.createdAt),
                  style: TextStyle(
                    fontFamily: 'sans-serif',
                    fontSize: 12.5,
                    color: sheetColors.onSurfaceVariant,
                  ),
                ),
                if (item.reason.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Nội dung giải trình',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: sheetColors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.reason,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13.5,
                      color: sheetColors.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ],
                if (item.progressMessage != null &&
                    item.progressMessage!.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Trạng thái xử lý gần nhất',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: sheetColors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.progressMessage!,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13.5,
                      color: sheetColors.onSurface,
                      height: 1.45,
                    ),
                  ),
                ],
                if (item.resolutionReason != null &&
                    item.resolutionReason!.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Kết luận thẩm định',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: sheetColors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.resolutionReason!,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13.5,
                      color: sheetColors.onSurface,
                      height: 1.45,
                    ),
                  ),
                ],
                if (item.attachments.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Tệp minh chứng (${item.attachments.length})',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: sheetColors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final att in item.attachments)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(
                        children: [
                          Icon(
                            Icons.attach_file_rounded,
                            size: 16,
                            color: sheetColors.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              att.fileName?.isNotEmpty == true
                                  ? att.fileName!
                                  : 'Tài liệu #${att.id ?? ''}',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'sans-serif',
                                fontSize: 13,
                                color: sheetColors.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final pageTheme = baseTheme.copyWith(
      textTheme: baseTheme.textTheme.apply(fontFamily: 'sans-serif'),
    );
    final authState = context.watch<AuthState?>();
    final user = authState?.user;
    final accessToken = authState?.session?.accessToken;
    final isRegisteredUser =
        user != null && user.role.toUpperCase() == 'REGISTERED_USER';

    if (isRegisteredUser &&
        accessToken != null &&
        accessToken.isNotEmpty &&
        _loadedAccessToken != accessToken) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _syncAndLoad();
        }
      });
    }

    return ChangeNotifierProvider<DisputeTrackingViewModel>.value(
      value: _viewModel,
      child: Theme(
        data: pageTheme,
        child: Scaffold(
          extendBody: true,
          backgroundColor: pageTheme.scaffoldBackgroundColor,
          appBar: const ScamShieldHeader(pageTitle: 'Khiếu Nại & Gỡ Nhãn Sai'),
          endDrawer: GuestMenu(
            user: user,
            isDisputeOpen: true,
            onLogin: () => Navigator.of(context).push<bool>(
              MaterialPageRoute(builder: (_) => const LoginScreen()),
            ),
            onSignOut: authState != null && user != null
                ? () => _handleSignOut(authState)
                : null,
          ),
          body: SafeArea(
            top: false,
            child: isRegisteredUser
                ? _buildTrackingBody(accessToken ?? '')
                : _buildAccessRestrictedBody(user != null),
          ),
          bottomNavigationBar: ScamShieldNavigation(
            selected: ScamShieldTab.menu,
            onSignOut: authState != null && user != null
                ? () => _handleSignOut(authState)
                : null,
          ),
        ),
      ),
    );
  }

  Widget _buildAccessRestrictedBody(bool isSignedInOtherRole) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 100),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            margin: EdgeInsets.zero,
            color: colors.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: colors.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: _emeraldSoftBg(isDark),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        Icons.gavel_outlined,
                        color: _emerald(isDark),
                        size: 26,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Tính năng dành cho Thành viên',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isSignedInOtherRole
                        ? 'Tài khoản hiện tại không thuộc nhóm Thành viên đã đăng ký (Registered User) nên không thể theo dõi đơn khiếu nại.'
                        : 'Vui lòng đăng nhập bằng tài khoản Thành viên đã đăng ký để theo dõi tiến trình hồ sơ khiếu nại.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13.5,
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (!isSignedInOtherRole)
                    FilledButton(
                      onPressed: () {
                        Navigator.of(context).push<bool>(
                          MaterialPageRoute(
                            builder: (_) => const LoginScreen(),
                          ),
                        );
                      },
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        backgroundColor: _ctaBg(isDark),
                        foregroundColor: _ctaFg(isDark),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Đăng nhập ngay',
                        style: TextStyle(
                          fontFamily: 'sans-serif',
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  else
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        foregroundColor: colors.onSurface,
                        side: BorderSide(color: colors.outlineVariant),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Quay lại',
                        style: TextStyle(
                          fontFamily: 'sans-serif',
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTrackingBody(String accessToken) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Consumer<DisputeTrackingViewModel>(
      builder: (context, viewModel, _) {
        final summary = viewModel.summary;
        final totalCount = summary?.totalSubmitted ?? viewModel.items.length;
        final inProgressCount = summary?.inProgressTotal ?? 0;
        final resolvedCount = summary?.approved ?? 0;

        return RefreshIndicator(
          color: _emerald(isDark),
          onRefresh: () async {
            if (accessToken.isNotEmpty) {
              await Future.wait([
                viewModel.loadAll(accessToken: accessToken),
                if (context.read<UserQuotaState?>() case final quotaState?)
                  quotaState.refresh(),
              ]);
            }
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 104),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const AiQuotaBanner(),
                    const SizedBox(height: 18),
                    Text(
                      'Khiếu Nại & Gỡ Nhãn Sai',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'sans-serif',
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 16),
                    _buildSegmentedTabs(totalCount),
                    const SizedBox(height: 14),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildFilterPill(
                            key: const ValueKey('dispute_filter_all'),
                            label: 'Tất cả ($totalCount)',
                            selected:
                                viewModel.activeFilter == DisputeFilterTab.all,
                            onTap: () => viewModel.selectFilter(
                              filter: DisputeFilterTab.all,
                              accessToken: accessToken,
                            ),
                          ),
                          const SizedBox(width: 8),
                          _buildFilterPill(
                            key: const ValueKey('dispute_filter_in_progress'),
                            label: 'Đang xử lý ($inProgressCount)',
                            selected:
                                viewModel.activeFilter ==
                                DisputeFilterTab.inProgress,
                            onTap: () => viewModel.selectFilter(
                              filter: DisputeFilterTab.inProgress,
                              accessToken: accessToken,
                            ),
                          ),
                          const SizedBox(width: 8),
                          _buildFilterPill(
                            key: const ValueKey('dispute_filter_resolved'),
                            label: 'Đã gỡ ($resolvedCount)',
                            selected:
                                viewModel.activeFilter ==
                                DisputeFilterTab.resolved,
                            onTap: () => viewModel.selectFilter(
                              filter: DisputeFilterTab.resolved,
                              accessToken: accessToken,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (viewModel.isLoading && viewModel.items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: CircularProgressIndicator(
                            color: _emerald(isDark),
                          ),
                        ),
                      )
                    else if (viewModel.errorMessage != null &&
                        viewModel.items.isEmpty)
                      _buildErrorCard(viewModel.errorMessage!, accessToken)
                    else if (viewModel.items.isEmpty)
                      _buildEmptyCard(viewModel.activeFilter)
                    else ...[
                      for (final item in viewModel.items) ...[
                        _buildDisputeCard(item),
                        const SizedBox(height: 14),
                      ],
                      if (viewModel.hasNext) ...[
                        OutlinedButton(
                          onPressed: viewModel.isLoadingMore
                              ? null
                              : () => viewModel.loadMore(
                                  accessToken: accessToken,
                                ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(44),
                            foregroundColor: colors.onSurface,
                            side: BorderSide(color: colors.outlineVariant),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: viewModel.isLoadingMore
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: _emerald(isDark),
                                  ),
                                )
                              : const Text(
                                  'Tải thêm hồ sơ',
                                  style: TextStyle(
                                    fontFamily: 'sans-serif',
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                        const SizedBox(height: 14),
                      ],
                    ],
                    const SizedBox(height: 6),
                    _buildCreateNewCtaCard(),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSegmentedTabs(int totalCount) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _tabTrackBg(isDark),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              key: const ValueKey('tracking_tab_submit'),
              onTap: _openSubmitDispute,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  vertical: 11,
                  horizontal: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Text(
                  'Nộp Đơn Phản Chứng',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'sans-serif',
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Container(
              key: const ValueKey('tracking_tab_progress'),
              padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(11),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.28 : 0.06),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: _emerald(isDark),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Tiến Trình Đơn ($totalCount)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'sans-serif',
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterPill({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Material(
      color: selected ? _ctaBg(isDark) : colors.surface,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: selected ? null : Border.all(color: colors.outlineVariant),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'sans-serif',
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: selected ? _ctaFg(isDark) : colors.onSurface,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDisputeCard(DisputeRecord item) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final topAccentColor = switch (item.status) {
      DisputeRecordStatus.approved => _emerald(isDark),
      DisputeRecordStatus.needsMoreInfo ||
      DisputeRecordStatus.rejected => _errorFg(isDark),
      _ => _reviewFg(isDark),
    };

    return Card(
      margin: EdgeInsets.zero,
      color: colors.surface,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(height: 4, color: topAccentColor),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: switch (item.status) {
              DisputeRecordStatus.approved => _buildApprovedCardContent(item),
              DisputeRecordStatus.needsMoreInfo =>
                _buildNeedsMoreInfoCardContent(item),
              DisputeRecordStatus.rejected => _buildRejectedCardContent(item),
              _ => _buildInProgressCardContent(item),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildInProgressCardContent(DisputeRecord item) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final statusLabel = item.status == DisputeRecordStatus.pending
        ? 'Chờ Thẩm Định'
        : 'Đang Xử Lý';
    final estimatedText = formatEstimatedResolution(item.estimatedResolutionAt);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    item.displayCode,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: colors.onSurface,
                    ),
                  ),
                  if (item.isHighPriority)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colors.secondaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Ưu tiên cao',
                        style: TextStyle(
                          fontFamily: 'sans-serif',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: colors.onSecondaryContainer,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _reviewBg(isDark),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: _reviewFg(isDark),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    statusLabel,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _reviewFg(isDark),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          formatDisputeSubmittedAt(item.createdAt),
          style: TextStyle(
            fontFamily: 'sans-serif',
            fontSize: 12,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _subtleBoxBg(isDark),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (item.indicator != null)
                _buildInfoRow(
                  item.indicator!.fieldLabel,
                  item.indicator!.displayValue,
                ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Hồ sơ đính kèm:',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 12.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Icon(
                          Icons.attach_file_rounded,
                          size: 14,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            item.attachmentsSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              fontFamily: 'sans-serif',
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (item.progressMessage != null &&
                  item.progressMessage!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _innerCardBg(isDark),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          Icons.manage_search_rounded,
                          size: 17,
                          color: _infoFg(isDark),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item.progressMessage!,
                          style: TextStyle(
                            fontFamily: 'sans-serif',
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: colors.onSurface,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (estimatedText.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 15,
                      color: _infoFg(isDark),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        estimatedText,
                        style: TextStyle(
                          fontFamily: 'sans-serif',
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: _infoFg(isDark),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _openDisputeDetailSheet(item),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(42),
                  backgroundColor: _tabTrackBg(isDark),
                  foregroundColor: colors.onSurface,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.receipt_long_outlined, size: 16),
                label: const Text(
                  'Xem log đối soát',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'sans-serif',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _showNotice(
                  'Bổ sung chứng cứ cho ${item.displayCode} đang được phát triển.',
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(42),
                  backgroundColor: _ctaBg(isDark),
                  foregroundColor: _ctaFg(isDark),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.add_circle_outline_rounded, size: 16),
                label: const Text(
                  'Bổ sung chứng cứ',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'sans-serif',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildApprovedCardContent(DisputeRecord item) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final summaryNote = item.resolutionReason?.isNotEmpty == true
        ? item.resolutionReason!
        : (item.progressMessage ?? 'Đã hoàn tất thẩm định và giải tỏa nhãn.');
    final hasDocument =
        item.resolutionDocumentUrl != null &&
        item.resolutionDocumentUrl!.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              item.displayCode,
              style: TextStyle(
                fontFamily: 'sans-serif',
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.verified_outlined, size: 18, color: _emerald(isDark)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _emeraldSoftBg(isDark),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.check_circle_outline_rounded,
                    size: 14,
                    color: _emerald(isDark),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Đã Gỡ Blacklist',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _emerald(isDark),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Hoàn tất ngày ${formatDisputeDate(item.resolvedAt ?? item.createdAt)}',
          style: TextStyle(
            fontFamily: 'sans-serif',
            fontSize: 12,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _subtleBoxBg(isDark),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (item.indicator != null)
                _buildInfoRow(
                  item.indicator!.fieldLabel,
                  item.indicator!.displayValue,
                ),
              if (hasDocument) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      'Biên bản thẩm định:',
                      style: TextStyle(
                        fontFamily: 'sans-serif',
                        fontSize: 12.5,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '#QĐ-${item.id}/SCS-A05',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontFamily: 'sans-serif',
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: _emerald(isDark),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _innerCardBg(isDark),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Text(
                  summaryNote,
                  style: TextStyle(
                    fontFamily: 'sans-serif',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: hasDocument
              ? () => _showNotice(
                  'Đang chuẩn bị biên bản giải tỏa cho ${item.displayCode}.',
                )
              : () => _openDisputeDetailSheet(item),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(44),
            backgroundColor: _infoBg(isDark),
            foregroundColor: _infoFg(isDark),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          icon: Icon(
            hasDocument ? Icons.download_rounded : Icons.visibility_outlined,
            size: 17,
          ),
          label: Text(
            hasDocument
                ? 'Tải biên bản giải tỏa chính thức (.PDF)'
                : 'Xem chi tiết kết quả giải tỏa',
            style: const TextStyle(
              fontFamily: 'sans-serif',
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNeedsMoreInfoCardContent(DisputeRecord item) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final remainingText = formatSupplementRemaining(item.supplementDeadline);
    final quote = item.supplementReason?.isNotEmpty == true
        ? item.supplementReason!
        : (item.progressMessage ??
              'Vui lòng bổ sung thêm tài liệu xác minh chính chủ.');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        item.displayCode,
                        style: TextStyle(
                          fontFamily: 'sans-serif',
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: colors.onSurface,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: _errorBg(isDark),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          remainingText,
                          style: TextStyle(
                            fontFamily: 'sans-serif',
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _errorFg(isDark),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formatDisputeSubmittedAt(item.createdAt),
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: _errorBg(isDark),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 15,
                    color: _errorFg(isDark),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Cần Bổ Sung\nMinh Chứng',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: _errorFg(isDark),
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _subtleBoxBg(isDark),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (item.indicator != null)
                _buildInfoRow(
                  item.indicator!.fieldLabel,
                  item.indicator!.displayValue,
                ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: _innerCardBg(isDark),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _errorBorder(isDark)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Yêu cầu từ kiểm duyệt viên A05:',
                      style: TextStyle(
                        fontFamily: 'sans-serif',
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '“$quote”',
                      style: TextStyle(
                        fontFamily: 'sans-serif',
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _errorFg(isDark),
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    'Thời hạn hoàn thiện:',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 12.5,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    remainingText,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: _errorFg(isDark),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => _showNotice(
            'Cập nhật chứng cứ cho ${item.displayCode} đang được phát triển.',
          ),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(44),
            backgroundColor: _ctaBg(isDark),
            foregroundColor: _ctaFg(isDark),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          icon: const Icon(Icons.photo_camera_outlined, size: 17),
          label: const Text(
            'Cập nhật chứng cứ ngay',
            style: TextStyle(
              fontFamily: 'sans-serif',
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRejectedCardContent(DisputeRecord item) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final reason = item.resolutionReason?.isNotEmpty == true
        ? item.resolutionReason!
        : (item.progressMessage ?? 'Hồ sơ khiếu nại chưa được chấp nhận.');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              item.displayCode,
              style: TextStyle(
                fontFamily: 'sans-serif',
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: colors.onSurface,
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _errorBg(isDark),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cancel_outlined,
                    size: 14,
                    color: _errorFg(isDark),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Từ Chối',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: _errorFg(isDark),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Hoàn tất ngày ${formatDisputeDate(item.resolvedAt ?? item.createdAt)}',
          style: TextStyle(
            fontFamily: 'sans-serif',
            fontSize: 12,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _subtleBoxBg(isDark),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (item.indicator != null)
                _buildInfoRow(
                  item.indicator!.fieldLabel,
                  item.indicator!.displayValue,
                ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _innerCardBg(isDark),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Text(
                  reason,
                  style: TextStyle(
                    fontFamily: 'sans-serif',
                    fontSize: 12.5,
                    color: colors.onSurface,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => _openDisputeDetailSheet(item),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(42),
            backgroundColor: _tabTrackBg(isDark),
            foregroundColor: colors.onSurface,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          icon: const Icon(Icons.description_outlined, size: 16),
          label: const Text(
            'Xem chi tiết kết luận',
            style: TextStyle(
              fontFamily: 'sans-serif',
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInfoRow(String label, String value) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontFamily: 'sans-serif',
            fontSize: 12.5,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontFamily: 'sans-serif',
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: colors.onSurface,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildErrorCard(String message, String accessToken) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: EmptyStateCard(
        icon: Icons.error_outline_rounded,
        tone: EmptyStateTone.error,
        title: 'Không thể tải danh sách hồ sơ',
        description: message,
        actionLabel: 'Thử lại',
        actionIcon: Icons.refresh_rounded,
        onAction: () => _viewModel.loadAll(accessToken: accessToken),
      ),
    );
  }

  Widget _buildEmptyCard(DisputeFilterTab filter) {
    final description = switch (filter) {
      DisputeFilterTab.inProgress =>
        'Hiện chưa có hồ sơ khiếu nại nào đang xử lý.',
      DisputeFilterTab.resolved =>
        'Hiện chưa có hồ sơ nào đã được gỡ nhãn blacklist.',
      DisputeFilterTab.all =>
        'Bạn chưa gửi hồ sơ khiếu nại nào. Nếu có chỉ số bị gắn nhãn nhầm, hãy tạo đơn khiếu nại mới.',
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: EmptyStateCard(
        icon: Icons.inbox_outlined,
        tone: EmptyStateTone.emerald,
        title: 'Chưa có hồ sơ khiếu nại',
        description: description,
      ),
    );
  }

  Widget _buildCreateNewCtaCard() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF132238) : AppTheme.navy,
        borderRadius: BorderRadius.circular(20),
        border: isDark ? Border.all(color: const Color(0x3834D399)) : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0x2610B981),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.verified_user_outlined,
                  color: Color(0xFF34D399),
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Cần gỡ nhầm hotline hoặc website?',
                  style: TextStyle(
                    fontFamily: 'sans-serif',
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            key: const ValueKey('tracking_create_new_dispute_button'),
            onPressed: _openSubmitDispute,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(46),
              backgroundColor: isDark ? const Color(0xFF10B981) : Colors.white,
              foregroundColor: isDark ? const Color(0xFF020617) : AppTheme.ink,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
            label: const Text(
              'Tạo Đơn Khiếu Nại Mới',
              style: TextStyle(
                fontFamily: 'sans-serif',
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
