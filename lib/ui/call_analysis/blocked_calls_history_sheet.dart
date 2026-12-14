import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';
import 'add_blocked_number_sheet.dart';
import 'call_analysis_channel.dart';
import 'call_analysis_models.dart';
import 'call_block_dialog.dart';
import 'call_blocking_view_model.dart';
import '../shared/deferred_swipe_delete.dart';

enum _BlockedSheetTab { history, blacklist }

enum _BlacklistMultiSelectMode { none, longPress, headerButton }

@immutable
class _PendingHistoryDeleteBoundary {
  const _PendingHistoryDeleteBoundary({
    required this.canonicalNumber,
    required this.recordIds,
    required this.maxTimestampMs,
  });

  final String canonicalNumber;
  final Set<int> recordIds;
  final int maxTimestampMs;

  bool matchesLog(BlockedCallLogEntry entry) {
    var canonical = entry.normalizedNumber.trim().isNotEmpty
        ? normalizeCanonicalCallNumber(entry.normalizedNumber)
        : '';
    if (canonical.isEmpty && entry.rawNumber.trim().isNotEmpty) {
      canonical = normalizeCanonicalCallNumber(entry.rawNumber);
    }
    if (canonical != canonicalNumber) return false;
    if (recordIds.isNotEmpty) {
      final id = entry.id;
      if (id != null && id > 0) {
        return recordIds.contains(id);
      }
    }
    return entry.timestampMs <= maxTimestampMs;
  }
}

@immutable
class _BlacklistEntry {
  const _BlacklistEntry({
    required this.canonicalNumber,
    required this.rawNumber,
    required this.blockedCount,
    this.contactName = '',
  });

  final String canonicalNumber;
  final String rawNumber;
  final int blockedCount;
  final String contactName;

  bool get hasContactName => contactName.trim().isNotEmpty;

  String get formattedPhoneNumber => formatVietnamesePhone(
    canonicalNumber.isNotEmpty ? canonicalNumber : rawNumber,
  );

  String get displayTitle =>
      hasContactName ? contactName.trim() : formattedPhoneNumber;

  bool matchesSearch(String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;
    if (hasContactName && contactName.trim().toLowerCase().contains(trimmed)) {
      return true;
    }
    final digitsQuery = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    final canonicalQuery = normalizeCanonicalCallNumber(trimmed);
    final rawDigits = rawNumber.replaceAll(RegExp(r'[^0-9]'), '');
    if (digitsQuery.isNotEmpty &&
        (canonicalNumber.contains(digitsQuery) ||
            rawDigits.contains(digitsQuery))) {
      return true;
    }
    if (canonicalQuery.isNotEmpty && canonicalNumber.contains(canonicalQuery)) {
      return true;
    }
    return formattedPhoneNumber.toLowerCase().contains(trimmed) ||
        rawNumber.toLowerCase().contains(trimmed) ||
        canonicalNumber.toLowerCase().contains(trimmed);
  }
}

Future<void> showBlockedCallsHistorySheet(
  BuildContext context, {
  required CallAnalysisSnapshot initialSnapshot,
  required CallAnalysisGateway gateway,
  required Future<void> Function() onChanged,
  AndroidPermissionController? permissionController,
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
      permissionController: permissionController,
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
    this.permissionController,
    this.initialExpandedNumber,
  });

  final CallAnalysisSnapshot initialSnapshot;
  final CallAnalysisGateway gateway;
  final Future<void> Function() onChanged;
  final AndroidPermissionController? permissionController;
  final String? initialExpandedNumber;

  @override
  State<BlockedCallsHistorySheet> createState() =>
      _BlockedCallsHistorySheetState();
}

class _BlockedCallsHistorySheetState extends State<BlockedCallsHistorySheet>
    with WidgetsBindingObserver {
  static const double _initialExtent = 0.58;
  static const double _minExtent = 0.40;
  static const double _maxExtent = 0.90;
  static const double _expandedThreshold = 0.78;
  static const int _scrollableTimestampThreshold = 5;

  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  late final DeferredSwipeDeleteController<_PendingHistoryDeleteBoundary>
  _swipeDelete;
  late final CallBlockingViewModel _blockingViewModel;
  late CallAnalysisSnapshot _snapshot;
  StreamSubscription<String>? _eventSub;
  _BlockedSheetTab _activeTab = _BlockedSheetTab.history;
  _BlacklistMultiSelectMode _blacklistMultiSelectMode =
      _BlacklistMultiSelectMode.none;
  final Set<String> _selectedBlacklistCanonicals = <String>{};
  bool _isExpanded = false;
  bool _mutating = false;
  String _searchQuery = '';
  String? _expandedCanonicalNumber;
  String? _pendingInitialExpandNumber;

  bool get _isBusy => _mutating || _blockingViewModel.isMutating;

  bool get _isBlacklistMultiSelectActive =>
      _activeTab == _BlockedSheetTab.blacklist &&
      _blacklistMultiSelectMode != _BlacklistMultiSelectMode.none;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _snapshot = widget.initialSnapshot;
    _blockingViewModel = CallBlockingViewModel(gateway: widget.gateway);
    _swipeDelete = DeferredSwipeDeleteController<_PendingHistoryDeleteBoundary>(
      onStateChanged: () {
        if (mounted) {
          setState(() {});
        }
      },
      onCommitDelete: (boundary) => widget.gateway.deleteBlockedCallHistory(
        boundary.canonicalNumber,
        recordIds: boundary.recordIds.isEmpty
            ? null
            : boundary.recordIds.toList(growable: false),
        maxTimestampMs: boundary.maxTimestampMs > 0
            ? boundary.maxTimestampMs
            : null,
      ),
      onCommitted: () async {
        if (mounted) {
          await _reloadSnapshot(notifyParent: true);
        } else {
          await widget.onChanged();
        }
      },
      onCommitFailed: () {
        if (!mounted) return;
        _showSnackBar(
          'Không thể xóa lịch sử chặn của số này. Vui lòng thử lại.',
        );
      },
    );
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _swipeDelete.flushPending();
    } else if (state == AppLifecycleState.resumed) {
      _reloadSnapshot();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _swipeDelete.dispose();
    _blockingViewModel.dispose();
    _eventSub?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  bool _onDraggableNotification(DraggableScrollableNotification notification) {
    _updateExpandedState(notification.extent);
    return false;
  }

  void _updateExpandedState(double extent) {
    final nextExpanded = extent >= _expandedThreshold;
    if (nextExpanded == _isExpanded) return;
    if (!nextExpanded) {
      _searchFocusNode.unfocus();
      if (_searchController.text.isNotEmpty) {
        _searchController.clear();
      }
      setState(() {
        _isExpanded = false;
        _searchQuery = '';
      });
      return;
    }
    setState(() => _isExpanded = true);
  }

  void _clearBlacklistMultiSelectState() {
    _blacklistMultiSelectMode = _BlacklistMultiSelectMode.none;
    _selectedBlacklistCanonicals.clear();
  }

  void _enterBlacklistMultiSelectViaHeader() {
    if (_isBusy || _activeTab != _BlockedSheetTab.blacklist) return;
    final hasBlacklist = _snapshot.blacklistedNumbers.any(
      (raw) => normalizeCanonicalCallNumber(raw).isNotEmpty,
    );
    if (!hasBlacklist) return;
    setState(() {
      _blacklistMultiSelectMode = _BlacklistMultiSelectMode.headerButton;
      _selectedBlacklistCanonicals.clear();
    });
  }

  void _enterBlacklistMultiSelectViaLongPress(_BlacklistEntry entry) {
    if (_isBusy ||
        _activeTab != _BlockedSheetTab.blacklist ||
        _isBlacklistMultiSelectActive) {
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _blacklistMultiSelectMode = _BlacklistMultiSelectMode.longPress;
      _selectedBlacklistCanonicals.add(entry.canonicalNumber);
    });
  }

  void _toggleBlacklistSelection(_BlacklistEntry entry) {
    if (_isBusy || !_isBlacklistMultiSelectActive) return;
    setState(() {
      if (!_selectedBlacklistCanonicals.add(entry.canonicalNumber)) {
        _selectedBlacklistCanonicals.remove(entry.canonicalNumber);
        if (_selectedBlacklistCanonicals.isEmpty &&
            _blacklistMultiSelectMode == _BlacklistMultiSelectMode.longPress) {
          _blacklistMultiSelectMode = _BlacklistMultiSelectMode.none;
        }
      }
    });
  }

  void _toggleSelectAllBlacklistVisible(
    Set<String> visibleCanonicals, {
    required bool allSelected,
  }) {
    if (_isBusy ||
        !_isBlacklistMultiSelectActive ||
        visibleCanonicals.isEmpty) {
      return;
    }
    setState(() {
      if (allSelected) {
        _selectedBlacklistCanonicals.removeAll(visibleCanonicals);
        if (_selectedBlacklistCanonicals.isEmpty &&
            _blacklistMultiSelectMode == _BlacklistMultiSelectMode.longPress) {
          _blacklistMultiSelectMode = _BlacklistMultiSelectMode.none;
        }
      } else {
        _selectedBlacklistCanonicals.addAll(visibleCanonicals);
      }
    });
  }

  CallAnalysisSnapshot _snapshotWithoutBlacklisted(
    Iterable<String> removeCanonicals,
  ) {
    final removeSet = removeCanonicals
        .map(normalizeCanonicalCallNumber)
        .where((c) => c.isNotEmpty)
        .toSet();
    final nextBlacklist = <String>[
      for (final existing in _snapshot.blacklistedNumbers)
        if (!removeSet.contains(normalizeCanonicalCallNumber(existing)))
          existing,
    ];
    return CallAnalysisSnapshot(
      autoSyncEnabled: _snapshot.autoSyncEnabled,
      apiBaseUrl: _snapshot.apiBaseUrl,
      recordingTreeUri: _snapshot.recordingTreeUri,
      lastScanStatus: _snapshot.lastScanStatus,
      phoneStateGranted: _snapshot.phoneStateGranted,
      callLogGranted: _snapshot.callLogGranted,
      audioGranted: _snapshot.audioGranted,
      notificationGranted: _snapshot.notificationGranted,
      callScreeningRoleAvailable: _snapshot.callScreeningRoleAvailable,
      callScreeningRoleHeld: _snapshot.callScreeningRoleHeld,
      callRedirectionRoleAvailable: _snapshot.callRedirectionRoleAvailable,
      callRedirectionRoleHeld: _snapshot.callRedirectionRoleHeld,
      callScreeningEnabled: _snapshot.callScreeningEnabled,
      contactsPermissionGranted: _snapshot.contactsPermissionGranted,
      historyTtlDays: _snapshot.historyTtlDays,
      analyzedCalls: _snapshot.analyzedCalls,
      playbackState: _snapshot.playbackState,
      blacklistedNumbers: nextBlacklist,
      blockedCallLogs: _snapshot.blockedCallLogs,
      contactNamesByCanonical: _snapshot.contactNamesByCanonical,
    );
  }

  Future<void> _confirmAndBatchUnblockSelected(
    List<_BlacklistEntry> blacklistEntries,
  ) async {
    if (_isBusy ||
        !_isBlacklistMultiSelectActive ||
        _selectedBlacklistCanonicals.isEmpty) {
      return;
    }
    _searchFocusNode.unfocus();

    final targets = blacklistEntries
        .where(
          (entry) =>
              _selectedBlacklistCanonicals.contains(entry.canonicalNumber),
        )
        .map(
          (entry) => BlockNumberTarget(
            rawNumber: entry.canonicalNumber,
            formattedPhoneNumber: entry.formattedPhoneNumber,
            contactName: entry.hasContactName ? entry.contactName : null,
          ),
        )
        .toList(growable: false);
    if (targets.isEmpty) {
      setState(_clearBlacklistMultiSelectState);
      return;
    }

    final confirmed = await showUnblockNumbersConfirmationDialog(
      context,
      targets: targets,
      confirmButtonKey: const Key('blocked_blacklist_confirm_batch_unblock'),
    );
    if (!confirmed || !mounted) return;

    setState(() => _mutating = true);
    try {
      final canonicals = targets
          .map((target) => normalizeCanonicalCallNumber(target.rawNumber))
          .where((canonical) => canonical.isNotEmpty)
          .toList(growable: false);
      final unblockedCanonicals = await widget.gateway.setNumbersBlocked(
        canonicals,
        blocked: false,
      );
      if (!mounted) return;
      if (unblockedCanonicals.isEmpty) {
        _showSnackBar(
          targets.length == 1
              ? 'Không thể bỏ chặn số này. Vui lòng thử lại.'
              : 'Không thể bỏ chặn các số đã chọn. Vui lòng thử lại.',
        );
        return;
      }

      CallAnalysisSnapshot fresh;
      try {
        fresh = await widget.gateway.getStatus();
      } catch (_) {
        fresh = _snapshotWithoutBlacklisted(unblockedCanonicals);
      }
      if (!mounted) return;
      _clearBlacklistMultiSelectState();
      _applySnapshot(fresh);

      try {
        await widget.onChanged();
      } catch (_) {}
      if (!mounted) return;

      final message = targets.length == 1
          ? 'Đã bỏ chặn ${targets.single.formattedPhoneNumber}.'
          : 'Đã bỏ chặn ${unblockedCanonicals.length} số.';
      _showSnackBar(message);
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
        targets.length == 1
            ? 'Không thể bỏ chặn số này. Vui lòng thử lại.'
            : 'Không thể bỏ chặn các số đã chọn. Vui lòng thử lại.',
      );
    } finally {
      if (mounted) {
        setState(() => _mutating = false);
      }
    }
  }

  void _applySnapshot(CallAnalysisSnapshot fresh) {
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
    final freshBlacklistCanonicals = fresh.blacklistedNumbers
        .map(normalizeCanonicalCallNumber)
        .where((canonical) => canonical.isNotEmpty)
        .toSet();
    setState(() {
      _snapshot = fresh;
      _expandedCanonicalNumber = nextExpanded;
      _selectedBlacklistCanonicals.removeWhere(
        (canonical) => !freshBlacklistCanonicals.contains(canonical),
      );
      if (freshBlacklistCanonicals.isEmpty ||
          (_blacklistMultiSelectMode == _BlacklistMultiSelectMode.longPress &&
              _selectedBlacklistCanonicals.isEmpty)) {
        _clearBlacklistMultiSelectState();
      }
    });
  }

  Future<void> _reloadSnapshot({bool notifyParent = false}) async {
    try {
      final fresh = await widget.gateway.getStatus();
      if (notifyParent) {
        await widget.onChanged();
      }
      if (!mounted) return;
      _applySnapshot(fresh);
    } catch (_) {}
  }

  void _showSnackBar(String message, {SnackBarAction? action}) {
    final messenger =
        _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    _swipeDelete.showFeedbackSnackBar(
      messenger,
      SnackBar(content: Text(message), action: action),
    );
  }

  void _toggleExpanded(String canonicalNumber) {
    _pendingInitialExpandNumber = null;
    setState(() {
      _expandedCanonicalNumber = _expandedCanonicalNumber == canonicalNumber
          ? null
          : canonicalNumber;
    });
  }

  Future<void> _openAddBlockedNumberSheet() async {
    if (_isBusy) return;
    final result = await showAddBlockedNumberSheet(
      context,
      initialSnapshot: _snapshot,
      gateway: widget.gateway,
      permissionController: widget.permissionController,
      onChanged: () => _reloadSnapshot(notifyParent: true),
      showResultSnackBar: false,
    );
    if (!mounted || result == null) return;
    await _reloadSnapshot(notifyParent: true);
    if (!mounted) return;
    _showSnackBar(
      result.message,
      action: result.showOpenSettingsAction
          ? SnackBarAction(
              label: 'Mở cài đặt',
              onPressed: _openCallScreeningSettings,
            )
          : null,
    );
  }

  Future<void> _openCallScreeningSettings() async {
    final opened = await _blockingViewModel.openCallScreeningSettings();
    if (!mounted || opened) return;
    _showSnackBar('Không thể mở cài đặt ứng dụng mặc định trên thiết bị này.');
  }

  Future<void> _requestCallScreeningFromBlacklist() async {
    if (_isBusy) return;
    if (!_snapshot.callScreeningRoleAvailable) {
      _showSnackBar(
        'Thiết bị hiện tại chưa hỗ trợ dịch vụ chặn cuộc gọi của Android.',
      );
      return;
    }
    setState(() => _mutating = true);
    try {
      if (_snapshot.callScreeningRoleHeld && !_snapshot.callScreeningEnabled) {
        final firstNumber = _snapshot.blacklistedNumbers.firstOrNull?.trim();
        if (firstNumber != null && firstNumber.isNotEmpty) {
          try {
            await widget.gateway.setNumberBlocked(firstNumber, blocked: true);
          } catch (_) {}
        }
        await _reloadSnapshot(notifyParent: true);
        return;
      }
      var granted = false;
      try {
        granted = await widget.gateway.requestCallScreeningRole();
      } catch (_) {
        granted = false;
      }
      if (!granted && mounted) {
        await _openCallScreeningSettings();
      }
      try {
        await widget.permissionController?.refresh();
      } catch (_) {}
      await _reloadSnapshot(notifyParent: true);
    } finally {
      if (mounted) {
        setState(() => _mutating = false);
      }
    }
  }

  Future<void> _requestContactsFromBlacklist() async {
    if (_isBusy) return;
    setState(() => _mutating = true);
    try {
      try {
        await widget.gateway.requestContactsPermissionIfNeeded(force: true);
      } catch (_) {}
      try {
        await widget.permissionController?.refresh();
      } catch (_) {}
      await _reloadSnapshot(notifyParent: true);
    } finally {
      if (mounted) {
        setState(() => _mutating = false);
      }
    }
  }

  Future<void> _confirmAndUnblockNumber({
    required String canonicalNumber,
    required String formattedPhoneNumber,
  }) async {
    if (_isBusy) return;
    final confirmed = await showUnblockNumberConfirmationDialog(
      context,
      formattedPhoneNumber: formattedPhoneNumber,
    );
    if (!confirmed || !mounted) return;
    await _unblockNumber(
      canonicalNumber: canonicalNumber,
      formattedPhoneNumber: formattedPhoneNumber,
    );
  }

  Future<void> _confirmAndReblockNumber(BlockedCallHistoryGroup group) async {
    if (_isBusy) return;
    if (!_snapshot.callScreeningRoleAvailable) {
      _showSnackBar(
        'Thiết bị hiện tại chưa hỗ trợ dịch vụ chặn cuộc gọi của Android.',
      );
      return;
    }
    final confirmed = await showBlockNumberConfirmationDialog(
      context,
      formattedPhoneNumber: group.formattedPhoneNumber,
      contactName: _snapshot.contactNameFor(group.canonicalNumber),
      isReblock: true,
      callRedirectionRoleAvailable: _snapshot.callRedirectionRoleAvailable,
      confirmButtonKey: const Key('blocked_history_confirm_reblock'),
    );
    if (!confirmed || !mounted) return;
    await _reblockNumber(group);
  }

  void _showBlockResultSnackBar(
    CallBlockActionResult result, {
    bool isUnblock = false,
  }) {
    final message = formatCallBlockActionMessage(result, isUnblock: isUnblock);
    if (message.isEmpty) return;
    _showSnackBar(
      message,
      action: result.showOpenSettingsAction
          ? SnackBarAction(
              label: 'Mở cài đặt',
              onPressed: _openCallScreeningSettings,
            )
          : null,
    );
  }

  Future<void> _unblockNumber({
    required String canonicalNumber,
    required String formattedPhoneNumber,
  }) async {
    if (_isBusy) return;
    final result = await _blockingViewModel.unblockNumber(
      rawNumber: canonicalNumber,
      formattedPhoneNumber: formattedPhoneNumber,
      onChanged: widget.onChanged,
    );
    if (!mounted || result.isBusy) return;
    final refreshed = result.refreshedSnapshot;
    if (refreshed != null) {
      _applySnapshot(refreshed);
    }
    _showBlockResultSnackBar(result, isUnblock: true);
  }

  Future<void> _reblockNumber(BlockedCallHistoryGroup group) async {
    if (_isBusy) return;
    final result = await _blockingViewModel.blockNumber(
      rawNumber: group.canonicalNumber,
      formattedPhoneNumber: group.formattedPhoneNumber,
      callScreeningRoleAvailable: _snapshot.callScreeningRoleAvailable,
      callScreeningRoleHeld: _snapshot.callScreeningRoleHeld,
      callRedirectionRoleAvailable: _snapshot.callRedirectionRoleAvailable,
      callRedirectionRoleHeld: _snapshot.callRedirectionRoleHeld,
      contactsPermissionGranted: _snapshot.contactsPermissionGranted,
      onChanged: widget.onChanged,
    );
    if (!mounted || result.isBusy) return;
    final refreshed = result.refreshedSnapshot;
    if (refreshed != null) {
      _applySnapshot(refreshed);
    }
    _showBlockResultSnackBar(result);
  }

  void _scheduleDeleteNumberHistory(BlockedCallHistoryGroup group) {
    if (_expandedCanonicalNumber == group.canonicalNumber) {
      _expandedCanonicalNumber = null;
    }
    final boundary = _PendingHistoryDeleteBoundary(
      canonicalNumber: group.canonicalNumber,
      recordIds: group.recordIds.toSet(),
      maxTimestampMs: group.latestBlockedAtMs,
    );
    _swipeDelete.schedule(
      item: boundary,
      message: 'Đã xóa lịch sử chặn của ${group.formattedPhoneNumber}.',
      messenger:
          _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context),
    );
  }

  Future<void> _confirmAndClearAll() async {
    if (_isBusy) return;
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

    final hadPendingSwipe = _swipeDelete.suspendPending();
    setState(() => _mutating = true);
    var clearSucceeded = false;
    try {
      final cleared = await widget.gateway.clearBlockedCallHistory();
      if (!mounted) return;
      if (!cleared) {
        if (hadPendingSwipe) {
          _swipeDelete.restoreSuspended(
            messenger:
                _messengerKey.currentState ??
                ScaffoldMessenger.maybeOf(context),
          );
        }
        _showSnackBar(
          'Không thể xóa lịch sử cuộc gọi đã chặn. Vui lòng thử lại.',
        );
        return;
      }
      clearSucceeded = true;
      _swipeDelete.discardSuspended();
      _expandedCanonicalNumber = null;
      _searchController.clear();
      _searchQuery = '';
      await _reloadSnapshot(notifyParent: true);
      if (!mounted) return;
      _showSnackBar('Đã xóa toàn bộ lịch sử cuộc gọi đã chặn.');
    } catch (_) {
      if (!mounted) return;
      if (hadPendingSwipe) {
        _swipeDelete.restoreSuspended(
          messenger:
              _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context),
        );
      }
      _showSnackBar(
        'Không thể xóa lịch sử cuộc gọi đã chặn. Vui lòng thử lại.',
      );
    } finally {
      if (!clearSucceeded && hadPendingSwipe && !mounted) {
        _swipeDelete.discardSuspended();
      }
      if (mounted) {
        setState(() => _mutating = false);
      }
    }
  }

  List<_BlacklistEntry> _buildBlacklistEntries(
    List<BlockedCallHistoryGroup> groups,
  ) {
    final blockedCountByCanonical = <String, int>{
      for (final group in groups) group.canonicalNumber: group.blockedCount,
    };
    final seen = <String>{};
    final entries = <_BlacklistEntry>[];
    for (final raw in _snapshot.blacklistedNumbers) {
      final canonical = normalizeCanonicalCallNumber(raw);
      if (canonical.isEmpty || !seen.add(canonical)) continue;
      entries.add(
        _BlacklistEntry(
          canonicalNumber: canonical,
          rawNumber: raw.trim(),
          blockedCount: blockedCountByCanonical[canonical] ?? 0,
          contactName: _snapshot.contactNameFor(canonical),
        ),
      );
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final surfaceColor = isDark ? const Color(0xFF171F30) : Colors.white;
    final dividerColor = isDark ? const Color(0xFF233047) : AppTheme.border;
    final media = MediaQuery.of(context);
    final bottomInset = media.padding.bottom;
    final safeBottom = media.viewInsets.bottom > 0 ? 0.0 : bottomInset;

    final allGroups = _snapshot.blockedCallGroups;
    final hiddenBoundaries = _swipeDelete.hiddenItems.toList(growable: false);
    final visibleGroups = hiddenBoundaries.isEmpty
        ? allGroups
        : groupBlockedCallLogs(
            _snapshot.blockedCallLogs
                .where(
                  (entry) => !hiddenBoundaries.any((b) => b.matchesLog(entry)),
                )
                .toList(growable: false),
            blacklistedNumbers: _snapshot.blacklistedNumbers,
          );
    final activeQuery = _isExpanded ? _searchQuery : '';
    final filteredGroups = activeQuery.trim().isEmpty
        ? visibleGroups
        : visibleGroups
              .where((group) => group.matchesSearch(activeQuery))
              .toList(growable: false);
    final blacklistEntries = _buildBlacklistEntries(allGroups);
    final filteredBlacklist = activeQuery.trim().isEmpty
        ? blacklistEntries
        : blacklistEntries
              .where((entry) => entry.matchesSearch(activeQuery))
              .toList(growable: false);
    final blacklistMultiSelectActive = _isBlacklistMultiSelectActive;
    final visibleBlacklistCanonicals = filteredBlacklist
        .map((entry) => entry.canonicalNumber)
        .toSet();
    final allVisibleBlacklistSelected =
        visibleBlacklistCanonicals.isNotEmpty &&
        visibleBlacklistCanonicals.every(_selectedBlacklistCanonicals.contains);
    final callScreeningActive =
        _snapshot.callScreeningRoleHeld && _snapshot.callScreeningEnabled;
    final contactsGranted = _snapshot.contactsPermissionGranted;
    final hasContactInBlacklist = filteredBlacklist.any(
      (entry) => entry.hasContactName,
    );

    return ChangeNotifierProvider<CallBlockingViewModel>.value(
      value: _blockingViewModel,
      child: Consumer<CallBlockingViewModel>(
        builder: (context, _, _) {
          final isBusy = _isBusy;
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
                return Container(
                  key: const Key('blocked_history_sheet_container'),
                  decoration: BoxDecoration(
                    color: surfaceColor,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.36 : 0.12,
                        ),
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
                      floatingActionButton:
                          _activeTab == _BlockedSheetTab.blacklist &&
                              !blacklistMultiSelectActive
                          ? FloatingActionButton(
                              key: const Key('blacklist_add_number_fab'),
                              onPressed: isBusy
                                  ? null
                                  : _openAddBlockedNumberSheet,
                              tooltip: 'Thêm số vào danh sách chặn',
                              backgroundColor: isDark
                                  ? const Color(0xFF223859)
                                  : const Color(0xFFDCEBFF),
                              foregroundColor: isDark
                                  ? const Color(0xFF9ACCFF)
                                  : AppTheme.navyMid,
                              elevation: 3,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: const Icon(Icons.add_ic_call_rounded),
                            )
                          : null,
                      bottomNavigationBar: blacklistMultiSelectActive
                          ? _buildBlacklistBottomCtaBar(
                              blacklistEntries: blacklistEntries,
                              isBusy: isBusy,
                              isDark: isDark,
                              surfaceColor: surfaceColor,
                              dividerColor: dividerColor,
                              safeBottom: safeBottom,
                            )
                          : null,
                      body: CustomScrollView(
                        controller: scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        slivers: [
                          SliverToBoxAdapter(
                            child: _buildHeader(
                              context,
                              groupsCount: visibleGroups.length,
                              blacklistCount: blacklistEntries.length,
                              visibleBlacklistCanonicals:
                                  visibleBlacklistCanonicals,
                              allVisibleBlacklistSelected:
                                  allVisibleBlacklistSelected,
                              isDark: isDark,
                              colors: colors,
                              dividerColor: dividerColor,
                            ),
                          ),
                          if (_activeTab == _BlockedSheetTab.history) ...[
                            if (filteredGroups.isEmpty)
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: _buildHistoryEmptyState(
                                  context,
                                  hasAnyHistory: visibleGroups.isNotEmpty,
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
                                    return _SwipeableBlockedHistoryItem(
                                      key: ValueKey(
                                        'blocked_history_item_${group.canonicalNumber}',
                                      ),
                                      group: group,
                                      isExpanded: isExpanded,
                                      scrollableTimestampThreshold:
                                          _scrollableTimestampThreshold,
                                      mutating: isBusy,
                                      onTap: () => _toggleExpanded(
                                        group.canonicalNumber,
                                      ),
                                      onToggleBlock: () =>
                                          group.isCurrentlyBlacklisted
                                          ? _confirmAndUnblockNumber(
                                              canonicalNumber:
                                                  group.canonicalNumber,
                                              formattedPhoneNumber:
                                                  group.formattedPhoneNumber,
                                            )
                                          : _confirmAndReblockNumber(group),
                                      onDismissed: () =>
                                          _scheduleDeleteNumberHistory(group),
                                    );
                                  },
                                ),
                              ),
                          ] else ...[
                            if (!blacklistMultiSelectActive &&
                                blacklistEntries.isNotEmpty &&
                                (!callScreeningActive ||
                                    (hasContactInBlacklist &&
                                        !contactsGranted)))
                              SliverToBoxAdapter(
                                child: _buildBlacklistPermissionBanner(
                                  callScreeningActive: callScreeningActive,
                                  isDark: isDark,
                                  isBusy: isBusy,
                                ),
                              ),
                            if (filteredBlacklist.isEmpty)
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: _buildBlacklistEmptyState(
                                  context,
                                  hasAnyBlacklist: blacklistEntries.isNotEmpty,
                                  colors: colors,
                                ),
                              )
                            else
                              SliverPadding(
                                padding: EdgeInsets.only(
                                  bottom: blacklistMultiSelectActive
                                      ? 16
                                      : bottomInset + 96,
                                ),
                                sliver: SliverList.separated(
                                  itemCount: filteredBlacklist.length,
                                  separatorBuilder: (_, _) => Divider(
                                    height: 1,
                                    indent: blacklistMultiSelectActive
                                        ? 104
                                        : 72,
                                    endIndent: 16,
                                    color: dividerColor,
                                  ),
                                  itemBuilder: (context, index) {
                                    final entry = filteredBlacklist[index];
                                    return _BlacklistNumberRow(
                                      entry: entry,
                                      mutating: isBusy,
                                      multiSelectActive:
                                          blacklistMultiSelectActive,
                                      selected: _selectedBlacklistCanonicals
                                          .contains(entry.canonicalNumber),
                                      callScreeningActive: callScreeningActive,
                                      contactsPermissionGranted:
                                          contactsGranted,
                                      onTap: () =>
                                          _toggleBlacklistSelection(entry),
                                      onLongPress: () =>
                                          _enterBlacklistMultiSelectViaLongPress(
                                            entry,
                                          ),
                                      onUnblock: () => _confirmAndUnblockNumber(
                                        canonicalNumber: entry.canonicalNumber,
                                        formattedPhoneNumber:
                                            entry.formattedPhoneNumber,
                                      ),
                                    );
                                  },
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildBlacklistPermissionBanner({
    required bool callScreeningActive,
    required bool isDark,
    required bool isBusy,
  }) {
    final bg = isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface;
    final border = isDark ? const Color(0xFF6B2A30) : AppTheme.errorBorder;
    final fg = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final roleAvailable = _snapshot.callScreeningRoleAvailable;
    final screeningDisabledOnly =
        !callScreeningActive &&
        roleAvailable &&
        _snapshot.callScreeningRoleHeld &&
        !_snapshot.callScreeningEnabled;

    final bannerKey = callScreeningActive
        ? const Key('blacklist_missing_contacts_banner')
        : const Key('blacklist_missing_screening_banner');
    final buttonKey = callScreeningActive
        ? const Key('blacklist_grant_contacts_button')
        : const Key('blacklist_grant_screening_button');
    final message = callScreeningActive
        ? 'Số đã lưu trong Danh bạ chỉ bị chặn khi ScamShield có quyền Danh bạ.'
        : !roleAvailable
        ? 'Thiết bị này chưa hỗ trợ dịch vụ chặn cuộc gọi tự động của Android.'
        : screeningDisabledOnly
        ? 'Tính năng chặn cuộc gọi đang tạm tắt trong ScamShield.'
        : 'ScamShield chưa có quyền Chặn cuộc gọi nên chưa thể tự động chặn.';
    final showButton = callScreeningActive || roleAvailable;
    final buttonLabel = callScreeningActive
        ? 'Cấp quyền Danh bạ'
        : screeningDisabledOnly
        ? 'Bật lại chặn cuộc gọi'
        : 'Bật quyền chặn';
    final icon = callScreeningActive
        ? Icons.contacts_outlined
        : Icons.shield_outlined;
    final onPressed = isBusy
        ? null
        : (callScreeningActive
              ? _requestContactsFromBlacklist
              : _requestCallScreeningFromBlacklist);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: Container(
        key: bannerKey,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 17, color: fg),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message,
                    style: TextStyle(fontSize: 11.5, height: 1.3, color: fg),
                  ),
                  if (showButton) ...[
                    const SizedBox(height: 2),
                    TextButton(
                      key: buttonKey,
                      onPressed: onPressed,
                      style: TextButton.styleFrom(
                        foregroundColor: fg,
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(vertical: 2),
                      ),
                      child: Text(
                        buttonLabel,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBlacklistBottomCtaBar({
    required List<_BlacklistEntry> blacklistEntries,
    required bool isBusy,
    required bool isDark,
    required Color surfaceColor,
    required Color dividerColor,
    required double safeBottom,
  }) {
    final selectedCount = _selectedBlacklistCanonicals.length;
    final hasSelection = selectedCount > 0;
    final label = hasSelection
        ? 'Bỏ chặn ($selectedCount) số'
        : 'Bỏ chặn số đã chọn';

    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, safeBottom + 12),
      decoration: BoxDecoration(
        color: surfaceColor,
        border: Border(top: BorderSide(color: dividerColor)),
      ),
      child: FilledButton(
        key: const Key('blacklist_submit_unblock_selected_button'),
        onPressed: (!hasSelection || isBusy)
            ? null
            : () => _confirmAndBatchUnblockSelected(blacklistEntries),
        style: FilledButton.styleFrom(
          backgroundColor: isDark ? const Color(0xFF223859) : AppTheme.navy,
          foregroundColor: isDark ? const Color(0xFFEAF1FF) : Colors.white,
          disabledBackgroundColor: isDark
              ? const Color(0xFF232D40)
              : AppTheme.muted,
          disabledForegroundColor: isDark
              ? const Color(0xFF64748B)
              : AppTheme.mutedInk,
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: _mutating && hasSelection
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              )
            : Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context, {
    required int groupsCount,
    required int blacklistCount,
    required Set<String> visibleBlacklistCanonicals,
    required bool allVisibleBlacklistSelected,
    required bool isDark,
    required ColorScheme colors,
    required Color dividerColor,
  }) {
    final dangerColor = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final accentColor = isDark ? const Color(0xFF9ACCFF) : AppTheme.navy;
    final isHistoryTab = _activeTab == _BlockedSheetTab.history;
    final blacklistMultiSelectActive = _isBlacklistMultiSelectActive;

    return ColoredBox(
      key: const Key('blocked_history_header'),
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
            padding: const EdgeInsets.fromLTRB(16, 8, 12, 10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 36),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      isHistoryTab
                          ? 'Lịch sử cuộc gọi đã chặn'
                          : 'Danh sách chặn',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  if (isHistoryTab && groupsCount > 0)
                    TextButton(
                      key: const Key('blocked_history_clear_all_button'),
                      onPressed: _isBusy ? null : _confirmAndClearAll,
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
                    )
                  else if (!isHistoryTab &&
                      blacklistCount > 0 &&
                      !blacklistMultiSelectActive)
                    TextButton(
                      key: const Key('blacklist_enter_multi_select_button'),
                      onPressed: _isBusy
                          ? null
                          : _enterBlacklistMultiSelectViaHeader,
                      style: TextButton.styleFrom(
                        foregroundColor: accentColor,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text(
                        'Chọn nhiều',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: _BlockedSheetSegmentedTabs(
              selected: _activeTab,
              onSelected: (next) {
                if (next == _activeTab) return;
                setState(() {
                  _activeTab = next;
                  if (next != _BlockedSheetTab.blacklist) {
                    _clearBlacklistMultiSelectState();
                  }
                });
              },
            ),
          ),
          if (_isExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TextField(
                key: const Key('blocked_history_search_field'),
                controller: _searchController,
                focusNode: _searchFocusNode,
                onChanged: (value) => setState(() => _searchQuery = value),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: isHistoryTab
                      ? 'Tìm số điện thoại đã chặn'
                      : 'Tìm tên hoặc số trong danh sách chặn',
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
          if (blacklistMultiSelectActive)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _selectedBlacklistCanonicals.isEmpty
                          ? 'Chọn số cần bỏ chặn'
                          : 'Đã chọn ${_selectedBlacklistCanonicals.length} số',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: accentColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (visibleBlacklistCanonicals.isNotEmpty)
                    TextButton(
                      key: const Key('blacklist_select_all_button'),
                      onPressed: _isBusy
                          ? null
                          : () => _toggleSelectAllBlacklistVisible(
                              visibleBlacklistCanonicals,
                              allSelected: allVisibleBlacklistSelected,
                            ),
                      style: TextButton.styleFrom(
                        foregroundColor: accentColor,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(
                        allVisibleBlacklistSelected
                            ? 'Bỏ chọn hết'
                            : 'Chọn hết',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  TextButton(
                    key: const Key('blacklist_cancel_multi_select_button'),
                    onPressed: _isBusy
                        ? null
                        : () => setState(_clearBlacklistMultiSelectState),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.onSurfaceVariant,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text(
                      'Hủy',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Divider(height: 1, color: dividerColor),
        ],
      ),
    );
  }

  Widget _buildHistoryEmptyState(
    BuildContext context, {
    required bool hasAnyHistory,
    required ColorScheme colors,
  }) {
    final isSearchEmpty =
        hasAnyHistory && _isExpanded && _searchQuery.trim().isNotEmpty;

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

  Widget _buildBlacklistEmptyState(
    BuildContext context, {
    required bool hasAnyBlacklist,
    required ColorScheme colors,
  }) {
    final isSearchEmpty =
        hasAnyBlacklist && _isExpanded && _searchQuery.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 44),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            isSearchEmpty ? Icons.search_off_rounded : Icons.block_rounded,
            size: 44,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            isSearchEmpty
                ? 'Không tìm thấy số điện thoại phù hợp'
                : 'Danh sách chặn đang trống',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            isSearchEmpty
                ? 'Thử nhập lại số điện thoại khác hoặc xóa từ khóa tìm kiếm.'
                : 'Chạm nút thêm ở góc dưới để chọn số từ lịch sử cuộc gọi hoặc nhập thủ công, hoặc chặn số từ màn hình phân tích cuộc gọi.',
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

class _BlockedSheetSegmentedTabs extends StatelessWidget {
  const _BlockedSheetSegmentedTabs({
    required this.selected,
    required this.onSelected,
  });

  final _BlockedSheetTab selected;
  final ValueChanged<_BlockedSheetTab> onSelected;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = isDark
        ? const Color(0xFF1A2438)
        : const Color(0xFFEEF1F6);
    final activeBg = isDark ? const Color(0xFF2B3B58) : Colors.white;
    final activeFg = Theme.of(context).colorScheme.onSurface;
    final inactiveFg = Theme.of(context).colorScheme.onSurfaceVariant;

    Widget buildTab(_BlockedSheetTab tab, String label, Key key) {
      final active = tab == selected;
      return Expanded(
        child: GestureDetector(
          key: key,
          onTap: () => onSelected(tab),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: active ? activeBg : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              boxShadow: active && !isDark
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? activeFg : inactiveFg,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          buildTab(
            _BlockedSheetTab.history,
            'Lịch sử chặn',
            const Key('blocked_sheet_tab_history'),
          ),
          buildTab(
            _BlockedSheetTab.blacklist,
            'Danh sách chặn',
            const Key('blocked_sheet_tab_blacklist'),
          ),
        ],
      ),
    );
  }
}

class _BlacklistNumberRow extends StatelessWidget {
  const _BlacklistNumberRow({
    required this.entry,
    required this.mutating,
    required this.multiSelectActive,
    required this.selected,
    required this.callScreeningActive,
    required this.contactsPermissionGranted,
    required this.onTap,
    required this.onLongPress,
    required this.onUnblock,
  });

  static const _kLongPressDuration = Duration(milliseconds: 200);

  final _BlacklistEntry entry;
  final bool mutating;
  final bool multiSelectActive;
  final bool selected;
  final bool callScreeningActive;
  final bool contactsPermissionGranted;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onUnblock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final avatarBg = isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface;
    final avatarFg = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final borderColor = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final String subtitle;
    final bool isWarningSubtitle;
    if (entry.blockedCount > 0) {
      subtitle = 'Đã chặn ${entry.blockedCount} lần';
      isWarningSubtitle = false;
    } else if (!callScreeningActive) {
      subtitle = 'Chưa kích hoạt quyền chặn cuộc gọi';
      isWarningSubtitle = true;
    } else if (entry.hasContactName && !contactsPermissionGranted) {
      subtitle = 'Cần quyền Danh bạ để chặn số đã lưu';
      isWarningSubtitle = true;
    } else {
      subtitle = 'Đang chặn tự động';
      isWarningSubtitle = false;
    }
    final subtitleColor = isWarningSubtitle
        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
        : colors.onSurfaceVariant;

    final canLongPress = !multiSelectActive && !mutating;
    final canTap = multiSelectActive && !mutating;

    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          if (multiSelectActive) ...[
            if (selected)
              Container(
                key: Key('blacklist_selected_tick_${entry.canonicalNumber}'),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF9ACCFF) : AppTheme.navy,
                  borderRadius: BorderRadius.circular(6),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.check_rounded,
                  size: 16,
                  color: isDark ? const Color(0xFF0B2545) : Colors.white,
                ),
              )
            else
              Container(
                key: Key('blacklist_unselected_box_${entry.canonicalNumber}'),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF5A6D8C)
                        : const Color(0xFF94A3B8),
                    width: 1.8,
                  ),
                ),
              ),
            const SizedBox(width: 10),
          ],
          CircleAvatar(
            radius: 21,
            backgroundColor: avatarBg,
            foregroundColor: avatarFg,
            child: const Icon(Icons.block_rounded, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: colors.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (entry.hasContactName) ...[
                  const SizedBox(height: 2),
                  Text(
                    entry.formattedPhoneNumber,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: isWarningSubtitle
                        ? FontWeight.w600
                        : FontWeight.w400,
                    color: subtitleColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (!multiSelectActive) ...[
            const SizedBox(width: 8),
            OutlinedButton(
              key: Key('blocked_blacklist_unblock_${entry.canonicalNumber}'),
              onPressed: mutating ? null : onUnblock,
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.onSurface,
                side: BorderSide(color: borderColor),
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
              ),
              child: const Text(
                'Bỏ chặn',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ],
      ),
    );

    final rowBody = Material(
      color: multiSelectActive && selected
          ? (isDark
                ? const Color(0xFF1D3352).withValues(alpha: 0.55)
                : const Color(0xFFEAF3FF).withValues(alpha: 0.7))
          : Colors.transparent,
      child: InkWell(onTap: canTap ? onTap : null, child: rowContent),
    );

    return KeyedSubtree(
      key: Key('blocked_blacklist_row_${entry.canonicalNumber}'),
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: canLongPress
            ? <Type, GestureRecognizerFactory>{
                LongPressGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      LongPressGestureRecognizer
                    >(
                      () => LongPressGestureRecognizer(
                        duration: _kLongPressDuration,
                      ),
                      (instance) {
                        instance.onLongPress = onLongPress;
                      },
                    ),
              }
            : const <Type, GestureRecognizerFactory>{},
        child: rowBody,
      ),
    );
  }
}

class _SwipeableBlockedHistoryItem extends StatefulWidget {
  const _SwipeableBlockedHistoryItem({
    super.key,
    required this.group,
    required this.isExpanded,
    required this.scrollableTimestampThreshold,
    required this.mutating,
    required this.onTap,
    required this.onToggleBlock,
    required this.onDismissed,
  });

  final BlockedCallHistoryGroup group;
  final bool isExpanded;
  final int scrollableTimestampThreshold;
  final bool mutating;
  final VoidCallback onTap;
  final VoidCallback onToggleBlock;
  final VoidCallback onDismissed;

  @override
  State<_SwipeableBlockedHistoryItem> createState() =>
      _SwipeableBlockedHistoryItemState();
}

class _SwipeableBlockedHistoryItemState
    extends State<_SwipeableBlockedHistoryItem> {
  double _headerHeight = 72.0;

  void _handleHeaderHeightChanged(double height) {
    if (!mounted || (_headerHeight - height).abs() <= 0.5) return;
    setState(() => _headerHeight = height);
  }

  @override
  Widget build(BuildContext context) {
    final deleteBackground = Container(
      key: Key('blocked_history_dismiss_bg_${widget.group.canonicalNumber}'),
      color: AppTheme.error,
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
    );

    return Dismissible(
      key: ValueKey('blocked_history_dismiss_${widget.group.canonicalNumber}'),
      direction: DismissDirection.endToStart,
      background: widget.isExpanded
          ? Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                height: _headerHeight,
                width: double.infinity,
                child: deleteBackground,
              ),
            )
          : deleteBackground,
      onDismissed: (_) => widget.onDismissed(),
      child: _BlockedHistoryRow(
        group: widget.group,
        isExpanded: widget.isExpanded,
        scrollableTimestampThreshold: widget.scrollableTimestampThreshold,
        mutating: widget.mutating,
        onHeaderHeightChanged: _handleHeaderHeightChanged,
        onTap: widget.onTap,
        onToggleBlock: widget.onToggleBlock,
      ),
    );
  }
}

class _HeaderHeightReporter extends SingleChildRenderObjectWidget {
  const _HeaderHeightReporter({required this.onHeightChanged, super.child});

  final ValueChanged<double> onHeightChanged;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderHeaderHeightReporter(onHeightChanged);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHeaderHeightReporter renderObject,
  ) {
    renderObject.onHeightChanged = onHeightChanged;
  }
}

class _RenderHeaderHeightReporter extends RenderProxyBox {
  _RenderHeaderHeightReporter(this.onHeightChanged);

  ValueChanged<double> onHeightChanged;
  double? _lastReportedHeight;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (height > 0 &&
        (_lastReportedHeight == null ||
            (_lastReportedHeight! - height).abs() > 0.5)) {
      _lastReportedHeight = height;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onHeightChanged(height);
      });
    }
  }
}

class _BlockedHistoryRow extends StatelessWidget {
  const _BlockedHistoryRow({
    required this.group,
    required this.isExpanded,
    required this.scrollableTimestampThreshold,
    required this.mutating,
    required this.onHeaderHeightChanged,
    required this.onTap,
    required this.onToggleBlock,
  });

  final BlockedCallHistoryGroup group;
  final bool isExpanded;
  final int scrollableTimestampThreshold;
  final bool mutating;
  final ValueChanged<double> onHeaderHeightChanged;
  final VoidCallback onTap;
  final VoidCallback onToggleBlock;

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

    final panelBg = isDark ? const Color(0xFF121A2A) : const Color(0xFFF6F8FC);
    final panelBorder = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final dangerColor = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final reblockBg = isDark
        ? const Color(0xFF223859)
        : const Color(0xFFDCEBFF);
    final reblockFg = isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _HeaderHeightReporter(
          onHeightChanged: onHeaderHeightChanged,
          child: InkWell(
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
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                group.formattedPhoneNumber,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                  color: colors.onSurface,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Semantics(
                              label: '${group.blockedCount} lần chặn',
                              excludeSemantics: true,
                              child: Text(
                                '(${group.blockedCount})',
                                key: Key(
                                  'blocked_history_count_${group.canonicalNumber}',
                                ),
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: dangerColor,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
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
                  if (group.timestampsMs.length <= scrollableTimestampThreshold)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < group.timestampsMs.length; i++) ...[
                          if (i > 0) const SizedBox(height: 6),
                          _BlockedTimestampRow(
                            timestampMs: group.timestampsMs[i],
                          ),
                        ],
                      ],
                    )
                  else
                    _ScrollableTimestampList(
                      canonicalNumber: group.canonicalNumber,
                      timestampsMs: group.timestampsMs,
                    ),
                  const SizedBox(height: 10),
                  Divider(height: 1, color: panelBorder),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: isBlocked
                        ? OutlinedButton.icon(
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
                        : FilledButton.tonalIcon(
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
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ScrollableTimestampList extends StatefulWidget {
  const _ScrollableTimestampList({
    required this.canonicalNumber,
    required this.timestampsMs,
  });

  final String canonicalNumber;
  final List<int> timestampsMs;

  @override
  State<_ScrollableTimestampList> createState() =>
      _ScrollableTimestampListState();
}

class _ScrollableTimestampListState extends State<_ScrollableTimestampList> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 148),
      child: Scrollbar(
        controller: _controller,
        thumbVisibility: true,
        child: ListView.separated(
          key: Key('blocked_history_timestamps_list_${widget.canonicalNumber}'),
          controller: _controller,
          primary: false,
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.only(right: 10),
          itemCount: widget.timestampsMs.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (_, index) =>
              _BlockedTimestampRow(timestampMs: widget.timestampsMs[index]),
        ),
      ),
    );
  }
}

class _BlockedTimestampRow extends StatelessWidget {
  const _BlockedTimestampRow({required this.timestampMs});

  final int timestampMs;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 24),
      child: Row(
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
                DateTime.fromMillisecondsSinceEpoch(timestampMs),
              ),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: colors.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
