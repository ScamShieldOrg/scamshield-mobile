import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'call_analysis_channel.dart';
import 'call_analysis_models.dart';

Future<void> showBlockedCallsHistorySheet(
  BuildContext context, {
  required CallAnalysisSnapshot initialSnapshot,
  required CallAnalysisGateway gateway,
  required Future<void> Function() onChanged,
  String? initialExpandedNumber,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    builder: (_) => BlockedCallsHistorySheet(
      initialSnapshot: initialSnapshot,
      gateway: gateway,
      onChanged: onChanged,
      initialExpandedNumber: initialExpandedNumber,
    ),
  );
}

class BlockedCallsHistorySheet extends StatefulWidget {
  const BlockedCallsHistorySheet({
    super.key,
    required this.initialSnapshot,
    required this.gateway,
    required this.onChanged,
    this.initialExpandedNumber,
  });

  final CallAnalysisSnapshot initialSnapshot;
  final CallAnalysisGateway gateway;
  final Future<void> Function() onChanged;
  final String? initialExpandedNumber;

  @override
  State<BlockedCallsHistorySheet> createState() =>
      _BlockedCallsHistorySheetState();
}

class _BlockedCallsHistorySheetState extends State<BlockedCallsHistorySheet> {
  static const double _initialExtent = 0.62;
  static const double _minExtent = 0.42;
  static const double _maxExtent = 1.0;
  static const double _fullScreenThreshold = 0.94;
  static const int _initialVisibleTimestamps = 5;

  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final Set<String> _showAllTimestampsFor = <String>{};

  late CallAnalysisSnapshot _snapshot;
  StreamSubscription<String>? _eventSub;
  bool _isFullScreen = false;
  bool _mutating = false;
  String _searchQuery = '';
  String? _expandedCanonicalNumber;
  String? _pendingInitialExpandNumber;

  @override
  void initState() {
    super.initState();
    _snapshot = widget.initialSnapshot;
    final requested = normalizeCanonicalCallNumber(
      widget.initialExpandedNumber ?? '',
    );
    if (requested.isNotEmpty) {
      if (_snapshot.blockedCallGroups.any(
        (g) => g.canonicalNumber == requested,
      )) {
        _expandedCanonicalNumber = requested;
      } else {
        _pendingInitialExpandNumber = requested;
      }
    }
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'records_changed') {
        _reloadSnapshot();
      }
    });
    _reloadSnapshot();
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  bool _onDraggableNotification(DraggableScrollableNotification notification) {
    _updateFullScreenState(notification.extent);
    return false;
  }

  void _updateFullScreenState(double extent) {
    final nextFullScreen = extent >= _fullScreenThreshold;
    if (nextFullScreen == _isFullScreen) return;
    if (!nextFullScreen) {
      _searchFocusNode.unfocus();
      if (_searchController.text.isNotEmpty) {
        _searchController.clear();
      }
      setState(() {
        _isFullScreen = false;
        _searchQuery = '';
      });
      return;
    }
    setState(() => _isFullScreen = true);
  }

  Future<void> _reloadSnapshot({bool notifyParent = false}) async {
    try {
      final fresh = await widget.gateway.getStatus();
      if (notifyParent) {
        await widget.onChanged();
      }
      if (!mounted) return;
      final groups = fresh.blockedCallGroups;
      var nextExpanded = _expandedCanonicalNumber;
      if (nextExpanded != null &&
          !groups.any((g) => g.canonicalNumber == nextExpanded)) {
        nextExpanded = null;
      }
      final pending = _pendingInitialExpandNumber;
      if (pending != null && groups.any((g) => g.canonicalNumber == pending)) {
        nextExpanded = pending;
        _pendingInitialExpandNumber = null;
      }
      setState(() {
        _snapshot = fresh;
        _expandedCanonicalNumber = nextExpanded;
      });
    } catch (_) {}
  }

  void _showSnackBar(String message, {SnackBarAction? action}) {
    final messenger =
        _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), action: action));
  }

  void _toggleExpanded(String canonicalNumber) {
    _pendingInitialExpandNumber = null;
    setState(() {
      _expandedCanonicalNumber = _expandedCanonicalNumber == canonicalNumber
          ? null
          : canonicalNumber;
    });
  }

  Future<void> _openCallScreeningSettings() async {
    try {
      final opened = await widget.gateway.openCallScreeningSettings();
      if (!mounted || opened) return;
      _showSnackBar(
        'Không thể mở cài đặt ứng dụng mặc định trên thiết bị này.',
      );
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
        'Không thể mở cài đặt ứng dụng mặc định trên thiết bị này.',
      );
    }
  }

  Future<void> _unblockNumber(BlockedCallHistoryGroup group) async {
    if (_mutating) return;
    setState(() => _mutating = true);
    try {
      final result = await widget.gateway.setNumberBlocked(
        group.canonicalNumber,
        blocked: false,
      );
      if (!mounted) return;
      if (result != false) {
        _showSnackBar('Không thể bỏ chặn số này. Vui lòng thử lại.');
        return;
      }
      await _reloadSnapshot(notifyParent: true);
      if (!mounted) return;
      _showSnackBar('Đã bỏ chặn ${group.formattedPhoneNumber}.');
    } catch (_) {
      if (!mounted) return;
      _showSnackBar('Không thể bỏ chặn số này. Vui lòng thử lại.');
    } finally {
      if (mounted) {
        setState(() => _mutating = false);
      }
    }
  }

  Future<void> _reblockNumber(BlockedCallHistoryGroup group) async {
    if (_mutating) return;
    if (!_snapshot.callScreeningRoleAvailable) {
      _showSnackBar(
        'Thiết bị hiện tại chưa hỗ trợ dịch vụ chặn cuộc gọi của Android.',
      );
      return;
    }
    setState(() => _mutating = true);
    try {
      if (!_snapshot.callScreeningRoleHeld) {
        final granted = await widget.gateway.requestCallScreeningRole();
        if (!mounted) return;
        if (!granted) {
          _showSnackBar(
            'Cần cấp quyền chặn cuộc gọi (Call Screening) để bật chặn tự động.',
            action: SnackBarAction(
              label: 'Mở cài đặt',
              onPressed: _openCallScreeningSettings,
            ),
          );
          return;
        }
      }

      final blocked = await widget.gateway.setNumberBlocked(
        group.canonicalNumber,
        blocked: true,
      );
      if (!mounted) return;
      if (blocked != true) {
        _showSnackBar(
          'Không thể thêm số này vào danh sách chặn. Vui lòng thử lại.',
        );
        return;
      }
      if (!_snapshot.contactsPermissionGranted) {
        try {
          await widget.gateway.requestContactsPermissionIfNeeded();
        } catch (_) {}
      }
      await _reloadSnapshot(notifyParent: true);
      if (!mounted) return;
      _showSnackBar('Đã bật chặn tự động cho ${group.formattedPhoneNumber}.');
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
        'Không thể cập nhật trạng thái chặn cuộc gọi. Vui lòng thử lại.',
      );
    } finally {
      if (mounted) {
        setState(() => _mutating = false);
      }
    }
  }

  Future<void> _deleteNumberHistory(BlockedCallHistoryGroup group) async {
    if (_mutating) return;
    setState(() => _mutating = true);
    try {
      final deleted = await widget.gateway.deleteBlockedCallHistory(
        group.canonicalNumber,
      );
      if (!mounted) return;
      if (!deleted) {
        _showSnackBar(
          'Không thể xóa lịch sử chặn của số này. Vui lòng thử lại.',
        );
        return;
      }
      if (_expandedCanonicalNumber == group.canonicalNumber) {
        _expandedCanonicalNumber = null;
      }
      _showAllTimestampsFor.remove(group.canonicalNumber);
      await _reloadSnapshot(notifyParent: true);
      if (!mounted) return;
      _showSnackBar('Đã xóa lịch sử chặn của ${group.formattedPhoneNumber}.');
    } catch (_) {
      if (!mounted) return;
      _showSnackBar('Không thể xóa lịch sử chặn của số này. Vui lòng thử lại.');
    } finally {
      if (mounted) {
        setState(() => _mutating = false);
      }
    }
  }

  Future<void> _confirmAndClearAll() async {
    if (_mutating) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Xóa lịch sử cuộc gọi đã chặn?',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'Xóa lịch sử chỉ xóa các mốc thời gian đã ghi lại và không bỏ chặn các số đang nằm trong danh sách chặn.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            key: const Key('blocked_history_confirm_clear_all'),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Xóa tất cả'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _mutating = true);
    try {
      final cleared = await widget.gateway.clearBlockedCallHistory();
      if (!mounted) return;
      if (!cleared) {
        _showSnackBar(
          'Không thể xóa lịch sử cuộc gọi đã chặn. Vui lòng thử lại.',
        );
        return;
      }
      _expandedCanonicalNumber = null;
      _showAllTimestampsFor.clear();
      _searchController.clear();
      _searchQuery = '';
      await _reloadSnapshot(notifyParent: true);
      if (!mounted) return;
      _showSnackBar('Đã xóa toàn bộ lịch sử cuộc gọi đã chặn.');
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
        'Không thể xóa lịch sử cuộc gọi đã chặn. Vui lòng thử lại.',
      );
    } finally {
      if (mounted) {
        setState(() => _mutating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor = isDark ? const Color(0xFF171F30) : Colors.white;
    final dividerColor = isDark ? const Color(0xFF233047) : AppTheme.border;
    final topInset = math.max(
      MediaQuery.paddingOf(context).top,
      MediaQuery.viewPaddingOf(context).top,
    );
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    final groups = _snapshot.blockedCallGroups;
    final totalBlocked = _snapshot.totalBlockedCallsCount;
    final activeQuery = _isFullScreen ? _searchQuery : '';
    final filteredGroups = activeQuery.trim().isEmpty
        ? groups
        : groups
              .where((group) => group.matchesSearch(activeQuery))
              .toList(growable: false);

    return NotificationListener<DraggableScrollableNotification>(
      onNotification: _onDraggableNotification,
      child: DraggableScrollableSheet(
        key: const Key('blocked_history_draggable_sheet'),
        initialChildSize: _initialExtent,
        minChildSize: _minExtent,
        maxChildSize: _maxExtent,
        snap: true,
        snapSizes: const [_initialExtent, _maxExtent],
        expand: false,
        builder: (sheetContext, scrollController) {
          return AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(_isFullScreen ? 0 : 24),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.12),
                  blurRadius: 20,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: ScaffoldMessenger(
              key: _messengerKey,
              child: Scaffold(
                backgroundColor: Colors.transparent,
                resizeToAvoidBottomInset: true,
                body: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      height: _isFullScreen ? topInset : 0,
                    ),
                    Expanded(
                      child: CustomScrollView(
                        controller: scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverToBoxAdapter(
                            child: _buildHeader(
                              context,
                              groupsCount: groups.length,
                              totalBlocked: totalBlocked,
                              isDark: isDark,
                              colors: colors,
                              dividerColor: dividerColor,
                            ),
                          ),
                          if (filteredGroups.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: _buildEmptyState(
                                context,
                                hasAnyHistory: groups.isNotEmpty,
                                colors: colors,
                              ),
                            )
                          else
                            SliverPadding(
                              padding: EdgeInsets.only(
                                bottom: bottomInset + 24,
                              ),
                              sliver: SliverList.separated(
                                itemCount: filteredGroups.length,
                                separatorBuilder: (_, _) => Divider(
                                  height: 1,
                                  indent: 72,
                                  endIndent: 16,
                                  color: dividerColor,
                                ),
                                itemBuilder: (context, index) {
                                  final group = filteredGroups[index];
                                  final isExpanded =
                                      _expandedCanonicalNumber ==
                                      group.canonicalNumber;
                                  final showAll = _showAllTimestampsFor
                                      .contains(group.canonicalNumber);
                                  return _BlockedHistoryRow(
                                    group: group,
                                    isExpanded: isExpanded,
                                    showAllTimestamps: showAll,
                                    initialVisibleTimestamps:
                                        _initialVisibleTimestamps,
                                    mutating: _mutating,
                                    onTap: () =>
                                        _toggleExpanded(group.canonicalNumber),
                                    onToggleShowAll: () => setState(() {
                                      if (showAll) {
                                        _showAllTimestampsFor.remove(
                                          group.canonicalNumber,
                                        );
                                      } else {
                                        _showAllTimestampsFor.add(
                                          group.canonicalNumber,
                                        );
                                      }
                                    }),
                                    onToggleBlock: () =>
                                        group.isCurrentlyBlacklisted
                                        ? _unblockNumber(group)
                                        : _reblockNumber(group),
                                    onDeleteHistory: () =>
                                        _deleteNumberHistory(group),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required int groupsCount,
    required int totalBlocked,
    required bool isDark,
    required ColorScheme colors,
    required Color dividerColor,
  }) {
    final dangerColor = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final subtitle = groupsCount == 0
        ? 'Chưa có cuộc gọi nào bị chặn'
        : '$groupsCount số · $totalBlocked lần chặn';

    return ColoredBox(
      key: const Key('blocked_history_header'),
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_isFullScreen)
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Center(
                child: Container(
                  key: const Key('blocked_history_drag_handle'),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF3A4964)
                        : const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              _isFullScreen ? 8 : 16,
              _isFullScreen ? 10 : 8,
              12,
              10,
            ),
            child: Row(
              children: [
                if (_isFullScreen)
                  IconButton(
                    key: const Key('blocked_history_close_button'),
                    tooltip: 'Đóng',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Lịch sử cuộc gọi đã chặn',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                if (groupsCount > 0)
                  TextButton(
                    key: const Key('blocked_history_clear_all_button'),
                    onPressed: _mutating ? null : _confirmAndClearAll,
                    style: TextButton.styleFrom(
                      foregroundColor: dangerColor,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text(
                      'Xóa tất cả',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ),
          ),
          if (_isFullScreen)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TextField(
                key: const Key('blocked_history_search_field'),
                controller: _searchController,
                focusNode: _searchFocusNode,
                onChanged: (value) => setState(() => _searchQuery = value),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Tìm số điện thoại đã chặn',
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          tooltip: 'Xóa tìm kiếm',
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF1A2438)
                      : const Color(0xFFEEF1F6),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          Divider(height: 1, color: dividerColor),
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context, {
    required bool hasAnyHistory,
    required ColorScheme colors,
  }) {
    final isSearchEmpty =
        hasAnyHistory && _isFullScreen && _searchQuery.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 44),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            isSearchEmpty
                ? Icons.search_off_rounded
                : Icons.phone_disabled_rounded,
            size: 44,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            isSearchEmpty
                ? 'Không tìm thấy số điện thoại phù hợp'
                : 'Chưa có cuộc gọi nào bị chặn',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            isSearchEmpty
                ? 'Thử nhập lại số điện thoại khác hoặc xóa từ khóa tìm kiếm.'
                : 'Khi cuộc gọi đến từ số trong danh sách chặn bị tự động từ chối, lịch sử sẽ hiển thị tại đây.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: colors.onSurfaceVariant,
            ),
          ),
          if (isSearchEmpty) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () {
                _searchController.clear();
                setState(() => _searchQuery = '');
              },
              child: const Text('Xóa tìm kiếm'),
            ),
          ],
        ],
      ),
    );
  }
}

class _BlockedHistoryRow extends StatelessWidget {
  const _BlockedHistoryRow({
    required this.group,
    required this.isExpanded,
    required this.showAllTimestamps,
    required this.initialVisibleTimestamps,
    required this.mutating,
    required this.onTap,
    required this.onToggleShowAll,
    required this.onToggleBlock,
    required this.onDeleteHistory,
  });

  final BlockedCallHistoryGroup group;
  final bool isExpanded;
  final bool showAllTimestamps;
  final int initialVisibleTimestamps;
  final bool mutating;
  final VoidCallback onTap;
  final VoidCallback onToggleShowAll;
  final VoidCallback onToggleBlock;
  final VoidCallback onDeleteHistory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isBlocked = group.isCurrentlyBlacklisted;

    final avatarBg = isBlocked
        ? (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface)
        : (isDark ? const Color(0xFF232D40) : AppTheme.muted);
    final avatarFg = isBlocked
        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
        : (isDark ? const Color(0xFFAFBDD3) : AppTheme.mutedInk);

    final statusBg = isBlocked
        ? (isDark ? const Color(0xFF3E2A14) : const Color(0xFFFFFBEB))
        : (isDark ? const Color(0xFF232D40) : AppTheme.muted);
    final statusFg = isBlocked
        ? (isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309))
        : (isDark ? const Color(0xFFAFBDD3) : AppTheme.mutedInk);
    final statusBorder = isBlocked
        ? (isDark
              ? const Color(0xFF6B481D)
              : AppTheme.accentAmber.withValues(alpha: 0.45))
        : (isDark ? const Color(0xFF35435A) : AppTheme.border);

    final countBg = isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF);
    final countFg = isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid;

    final panelBg = isDark ? const Color(0xFF121A2A) : const Color(0xFFF6F8FC);
    final panelBorder = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final dangerColor = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final reblockBg = isDark
        ? const Color(0xFF223859)
        : const Color(0xFFDCEBFF);
    final reblockFg = isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid;

    final totalTimestamps = group.timestampsMs.length;
    final visibleCount = showAllTimestamps
        ? totalTimestamps
        : math.min(initialVisibleTimestamps, totalTimestamps);
    final hiddenCount = totalTimestamps - visibleCount;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: Key('blocked_history_row_${group.canonicalNumber}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                CircleAvatar(
                  radius: 21,
                  backgroundColor: avatarBg,
                  foregroundColor: avatarFg,
                  child: const Icon(Icons.phone_disabled_rounded, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        group.formattedPhoneNumber,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: colors.onSurface,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: statusBg,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: statusBorder),
                            ),
                            child: Text(
                              isBlocked ? 'Đang chặn' : 'Đã bỏ chặn',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: statusFg,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: countBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${group.blockedCount} lần chặn',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: countFg,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatCallListTime(group.latestBlockedAt),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    AnimatedRotation(
                      turns: isExpanded ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (isExpanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Container(
              key: Key('blocked_history_dropdown_${group.canonicalNumber}'),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              decoration: BoxDecoration(
                color: panelBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: panelBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Các lần gọi bị chặn (${group.blockedCount})',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < visibleCount; i++) ...[
                    if (i > 0) const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.schedule_rounded,
                          size: 14,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            formatBlockedAttemptTimestamp(
                              DateTime.fromMillisecondsSinceEpoch(
                                group.timestampsMs[i],
                              ),
                            ),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: colors.onSurface,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (totalTimestamps > initialVisibleTimestamps) ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        key: Key(
                          'blocked_history_show_more_${group.canonicalNumber}',
                        ),
                        onPressed: onToggleShowAll,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: isDark
                              ? const Color(0xFF9ACCFF)
                              : AppTheme.blue,
                        ),
                        child: Text(
                          showAllTimestamps
                              ? 'Thu gọn'
                              : 'Xem thêm $hiddenCount lần trước đó',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Divider(height: 1, color: panelBorder),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (isBlocked)
                        OutlinedButton.icon(
                          key: Key(
                            'blocked_history_toggle_block_${group.canonicalNumber}',
                          ),
                          onPressed: mutating ? null : onToggleBlock,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colors.onSurface,
                            side: BorderSide(color: panelBorder),
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          icon: const Icon(Icons.lock_open_rounded, size: 16),
                          label: const Text(
                            'Bỏ chặn số này',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        )
                      else
                        FilledButton.tonalIcon(
                          key: Key(
                            'blocked_history_toggle_block_${group.canonicalNumber}',
                          ),
                          onPressed: mutating ? null : onToggleBlock,
                          style: FilledButton.styleFrom(
                            backgroundColor: reblockBg,
                            foregroundColor: reblockFg,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          icon: const Icon(Icons.block_rounded, size: 16),
                          label: const Text(
                            'Chặn lại số này',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      TextButton.icon(
                        key: Key(
                          'blocked_history_delete_${group.canonicalNumber}',
                        ),
                        onPressed: mutating ? null : onDeleteHistory,
                        style: TextButton.styleFrom(
                          foregroundColor: dangerColor,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 16,
                        ),
                        label: const Text(
                          'Xóa lịch sử',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
