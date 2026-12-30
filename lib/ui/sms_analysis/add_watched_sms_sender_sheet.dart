import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';
import 'sms_analysis_channel.dart';
import 'sms_analysis_models.dart';
import 'sms_status_badge.dart';

@immutable
class AddWatchedSmsSendersResult {
  const AddWatchedSmsSendersResult({
    required this.addedCount,
    required this.message,
  });

  final int addedCount;
  final String message;
}

Future<AddWatchedSmsSendersResult?> showAddWatchedSmsSenderSheet(
  BuildContext context, {
  required SmsAnalysisSnapshot initialSnapshot,
  required SmsAnalysisGateway gateway,
  AndroidPermissionController? permissionController,
  Future<void> Function()? onChanged,
  bool showResultSnackBar = true,
  int maxItems = 50,
}) async {
  final result = await showModalBottomSheet<AddWatchedSmsSendersResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    builder: (_) => AddWatchedSmsSenderSheet(
      initialSnapshot: initialSnapshot,
      gateway: gateway,
      permissionController: permissionController,
      onChanged: onChanged,
      maxItems: maxItems,
    ),
  );
  if (result != null && showResultSnackBar && context.mounted) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(result.message)));
  }
  return result;
}

class AddWatchedSmsSenderSheet extends StatefulWidget {
  const AddWatchedSmsSenderSheet({
    super.key,
    required this.initialSnapshot,
    required this.gateway,
    this.permissionController,
    this.onChanged,
    this.maxItems = 50,
  });

  final SmsAnalysisSnapshot initialSnapshot;
  final SmsAnalysisGateway gateway;
  final AndroidPermissionController? permissionController;
  final Future<void> Function()? onChanged;
  final int maxItems;

  @override
  State<AddWatchedSmsSenderSheet> createState() =>
      _AddWatchedSmsSenderSheetState();
}

enum _MultiSelectKind { unwatched, watched }

class _AddWatchedSmsSenderSheetState extends State<AddWatchedSmsSenderSheet>
    with WidgetsBindingObserver {
  static const double _initialExtent = 0.58;
  static const double _minExtent = 0.40;
  static const double _maxExtent = 0.90;
  static const double _expandedThreshold = 0.78;

  final _inputController = TextEditingController();
  final _inputFocusNode = FocusNode();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  late SmsAnalysisSnapshot _snapshot;
  List<RecentSmsSenderItem> _recentItems = const [];
  _MultiSelectKind? _selectionKind;
  final Set<String> _selectedCanonicals = <String>{};

  bool _isExpanded = false;
  String _query = '';
  bool _loading = true;
  bool _loadFailed = false;
  bool _smsPermissionGranted = true;
  bool _requestingPermission = false;
  bool _submitting = false;
  StreamSubscription<String>? _eventSub;

  bool get _isMultiSelectActive =>
      _selectionKind != null && _selectedCanonicals.isNotEmpty;

  _MultiSelectKind _kindForItem(RecentSmsSenderItem item) {
    return _snapshot.isSenderWatched(item.canonicalSender)
        ? _MultiSelectKind.watched
        : _MultiSelectKind.unwatched;
  }

  void _clearMultiSelectState() {
    _selectionKind = null;
    _selectedCanonicals.clear();
  }

  void _reconcileSelectionWithItems(List<RecentSmsSenderItem> items) {
    final kind = _selectionKind;
    if (kind == null) {
      _selectedCanonicals.clear();
      return;
    }
    final validCanonicals = items
        .where((item) => _kindForItem(item) == kind)
        .map((item) => item.canonicalSender)
        .toSet();
    _selectedCanonicals.removeWhere((c) => !validCanonicals.contains(c));
    if (_selectedCanonicals.isEmpty) {
      _selectionKind = null;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _snapshot = widget.initialSnapshot;
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'records_changed') {
        _refreshSnapshot();
      }
    });
    _loadRecentSenders();
  }

  @override
  void didUpdateWidget(covariant AddWatchedSmsSenderSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSnapshot != oldWidget.initialSnapshot) {
      _snapshot = widget.initialSnapshot;
      _reconcileSelectionWithItems(_recentItems);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_smsPermissionGranted) {
      _resolvePermissionController()?.refresh();
      _loadRecentSenders();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _eventSub?.cancel();
    _inputController.dispose();
    _inputFocusNode.dispose();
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
      _inputFocusNode.unfocus();
    }
    setState(() => _isExpanded = nextExpanded);
  }

  Future<void> _refreshSnapshot() async {
    try {
      final fresh = await widget.gateway.getStatus();
      if (!mounted) return;
      setState(() {
        _snapshot = fresh;
        _reconcileSelectionWithItems(_recentItems);
      });
    } catch (_) {}
  }

  AndroidPermissionController? _resolvePermissionController() {
    if (widget.permissionController != null) {
      return widget.permissionController;
    }
    try {
      return context.read<AndroidPermissionController?>();
    } catch (_) {
      return null;
    }
  }

  void _showSnackBar(String message) {
    final messenger =
        _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _loadRecentSenders() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final result = await widget.gateway.listRecentSmsSenders(
        maxItems: widget.maxItems,
      );
      if (!mounted) return;
      setState(() {
        _recentItems = result.items;
        _smsPermissionGranted = result.smsPermissionGranted;
        _reconcileSelectionWithItems(result.items);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _requestSmsPermission() async {
    if (_requestingPermission) return;
    setState(() => _requestingPermission = true);
    try {
      final controller = _resolvePermissionController();
      if (controller != null) {
        final latest = await controller.ensureSmsTabPermissions();
        if (!mounted) return;
        if (latest.openedSettings) {
          _showSnackBar(
            'Vui lòng bật quyền Tin nhắn SMS trong Cài đặt Android rồi quay lại.',
          );
        }
      }
      await _loadRecentSenders();
    } catch (_) {
      if (!mounted) return;
      _showSnackBar('Không thể yêu cầu quyền Tin nhắn SMS lúc này.');
    } finally {
      if (mounted) {
        setState(() => _requestingPermission = false);
      }
    }
  }

  void _enterMultiSelect(RecentSmsSenderItem item) {
    if (_submitting) return;
    final itemKind = _kindForItem(item);
    if (_selectionKind != null && _selectionKind != itemKind) {
      return;
    }
    _messengerKey.currentState?.hideCurrentSnackBar();
    HapticFeedback.selectionClick();
    setState(() {
      _selectionKind = itemKind;
      _selectedCanonicals.add(item.canonicalSender);
    });
  }

  void _toggleSelection(RecentSmsSenderItem item) {
    final kind = _selectionKind;
    if (_submitting || kind == null || _kindForItem(item) != kind) {
      return;
    }
    setState(() {
      if (!_selectedCanonicals.add(item.canonicalSender)) {
        _selectedCanonicals.remove(item.canonicalSender);
        if (_selectedCanonicals.isEmpty) {
          _selectionKind = null;
        }
      }
    });
  }

  void _toggleSelectAllVisible(
    Set<String> visibleEligibleCanonicals, {
    required bool allSelected,
  }) {
    if (_submitting ||
        _selectionKind == null ||
        visibleEligibleCanonicals.isEmpty) {
      return;
    }
    setState(() {
      if (allSelected) {
        _selectedCanonicals.removeAll(visibleEligibleCanonicals);
        if (_selectedCanonicals.isEmpty) {
          _selectionKind = null;
        }
      } else {
        _selectedCanonicals.addAll(visibleEligibleCanonicals);
      }
    });
  }

  SmsAnalysisSnapshot _snapshotWithWatchedDelta({
    Iterable<({String rawSender, String contactName})> addedTargets = const [],
    Iterable<String> removedCanonicals = const [],
  }) {
    final removeSet = removedCanonicals
        .map(normalizeSmsSender)
        .where((c) => c.isNotEmpty)
        .toSet();
    final nextSenders = <WatchedSmsSenderSummary>[
      for (final existing in _snapshot.watchedSenders)
        if (existing.isZalo ||
            !removeSet.contains(normalizeSmsSender(existing.canonicalSender)))
          existing,
    ];
    final existingCanonicals = nextSenders
        .where((s) => !s.isZalo)
        .map((s) => normalizeSmsSender(s.canonicalSender))
        .toSet();
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final added in addedTargets) {
      final canonical = normalizeSmsSender(added.rawSender);
      if (canonical.isNotEmpty && existingCanonicals.add(canonical)) {
        nextSenders.add(
          WatchedSmsSenderSummary(
            canonicalSender: canonical,
            rawSender: added.rawSender,
            contactName: added.contactName,
            addedAtMs: nowMs,
          ),
        );
      }
    }
    return SmsAnalysisSnapshot(
      smsEnabled: _snapshot.smsEnabled,
      zaloEnabled: _snapshot.zaloEnabled,
      zaloWhitelist: _snapshot.zaloWhitelist,
      apiBaseUrl: _snapshot.apiBaseUrl,
      smsPermissionGranted: _snapshot.smsPermissionGranted,
      notificationPermissionGranted: _snapshot.notificationPermissionGranted,
      notificationListenerEnabled: _snapshot.notificationListenerEnabled,
      contactsPermissionGranted: _snapshot.contactsPermissionGranted,
      watchedSenders: List<WatchedSmsSenderSummary>.unmodifiable(nextSenders),
    );
  }

  Future<bool> _confirmUnwatchDialog({
    required String title,
    required String content,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: Text(title),
          content: Text(content),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              key: const Key('confirm_unwatch_sms_dialog_button'),
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Bỏ theo dõi'),
            ),
          ],
        );
      },
    );
    return confirmed == true;
  }

  Future<void> _watchSingleRecentItem(RecentSmsSenderItem item) async {
    if (_submitting || _snapshot.isSenderWatched(item.canonicalSender)) return;
    _inputFocusNode.unfocus();
    await _executeWatchTargets([
      (rawSender: item.rawSender, contactName: item.contactName),
    ], singleDisplayLabel: item.displayTitle);
  }

  Future<void> _watchManualSender(ManualSmsSenderValidation validation) async {
    if (_submitting || !validation.isValid) return;
    if (_snapshot.isSenderWatched(validation.canonicalSender)) {
      _showSnackBar(
        '${validation.displaySender} đã có trong danh sách theo dõi.',
      );
      return;
    }
    _inputFocusNode.unfocus();
    final ok = await _executeWatchTargets([
      (rawSender: validation.cleanedInput, contactName: ''),
    ], singleDisplayLabel: validation.displaySender);
    if (ok && mounted) {
      _inputController.clear();
      setState(() => _query = '');
    }
  }

  Future<void> _confirmAndUnwatchRecentItem(RecentSmsSenderItem item) async {
    if (_submitting || !_snapshot.isSenderWatched(item.canonicalSender)) return;
    _inputFocusNode.unfocus();
    final confirmed = await _confirmUnwatchDialog(
      title: 'Bỏ theo dõi đầu số này?',
      content:
          'ScamShield sẽ dừng tự động phân tích tin nhắn mới và giữ lịch sử phân tích của ${item.displayTitle}.',
    );
    if (!confirmed || !mounted) return;
    await _executeUnwatchCanonicals([
      item.canonicalSender,
    ], singleDisplayLabel: item.displayTitle);
  }

  Future<void> _submitSelected() async {
    final kind = _selectionKind;
    if (_submitting || kind == null || _selectedCanonicals.isEmpty) return;
    _inputFocusNode.unfocus();

    final selectedItems = _recentItems
        .where(
          (item) =>
              _selectedCanonicals.contains(item.canonicalSender) &&
              _kindForItem(item) == kind,
        )
        .toList(growable: false);
    if (selectedItems.isEmpty) {
      setState(_clearMultiSelectState);
      return;
    }

    switch (kind) {
      case _MultiSelectKind.unwatched:
        final targets = [
          for (final item in selectedItems)
            (rawSender: item.rawSender, contactName: item.contactName),
        ];
        await _executeWatchTargets(
          targets,
          singleDisplayLabel: selectedItems.length == 1
              ? selectedItems.single.displayTitle
              : null,
        );
      case _MultiSelectKind.watched:
        final count = selectedItems.length;
        final confirmed = await _confirmUnwatchDialog(
          title: 'Bỏ theo dõi $count đầu số này?',
          content:
              'ScamShield sẽ dừng tự động phân tích tin nhắn mới và giữ lịch sử phân tích của $count đầu số đã chọn.',
        );
        if (!confirmed || !mounted) return;
        await _executeUnwatchCanonicals(
          selectedItems.map((item) => item.canonicalSender).toList(),
          singleDisplayLabel: count == 1
              ? selectedItems.single.displayTitle
              : null,
        );
    }
  }

  Future<bool> _executeWatchTargets(
    List<({String rawSender, String contactName})> targets, {
    String? singleDisplayLabel,
  }) async {
    if (_submitting || targets.isEmpty) return false;
    setState(() => _submitting = true);
    try {
      final addedCount = await widget.gateway.addWatchedSenders(targets);
      if (!mounted) return false;
      if (addedCount <= 0) {
        _showSnackBar('Không thể thêm đầu số theo dõi. Vui lòng thử lại.');
        return false;
      }

      SmsAnalysisSnapshot nextSnapshot;
      try {
        nextSnapshot = await widget.gateway.getStatus();
      } catch (_) {
        nextSnapshot = _snapshotWithWatchedDelta(addedTargets: targets);
      }
      if (!mounted) return true;
      setState(() {
        _snapshot = nextSnapshot;
        _clearMultiSelectState();
      });

      if (widget.onChanged != null) {
        try {
          await widget.onChanged!();
        } catch (_) {}
      }
      if (!mounted) return true;
      final message = targets.length == 1
          ? 'Đã thêm ${singleDisplayLabel ?? formatSmsSenderDisplay(targets.single.rawSender)} vào danh sách theo dõi.'
          : 'Đã thêm $addedCount đầu số vào danh sách theo dõi.';
      _showSnackBar(message);
      return true;
    } catch (_) {
      if (!mounted) return false;
      _showSnackBar('Không thể lưu danh sách theo dõi SMS. Vui lòng thử lại.');
      return false;
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _executeUnwatchCanonicals(
    List<String> canonicals, {
    String? singleDisplayLabel,
  }) async {
    if (_submitting || canonicals.isEmpty) return;
    setState(() => _submitting = true);
    try {
      final removed = <String>[];
      for (final canonical in canonicals) {
        final ok = await widget.gateway.removeWatchedSender(canonical);
        if (ok) {
          removed.add(canonical);
        }
      }
      if (!mounted) return;
      if (removed.isEmpty) {
        _showSnackBar(
          canonicals.length == 1
              ? 'Không thể bỏ theo dõi đầu số này. Vui lòng thử lại.'
              : 'Không thể bỏ theo dõi các đầu số đã chọn. Vui lòng thử lại.',
        );
        return;
      }

      SmsAnalysisSnapshot nextSnapshot;
      try {
        nextSnapshot = await widget.gateway.getStatus();
      } catch (_) {
        nextSnapshot = _snapshotWithWatchedDelta(removedCanonicals: removed);
      }
      if (!mounted) return;
      setState(() {
        _snapshot = nextSnapshot;
        _clearMultiSelectState();
      });

      if (widget.onChanged != null) {
        try {
          await widget.onChanged!();
        } catch (_) {}
      }
      if (!mounted) return;
      final message = canonicals.length == 1
          ? 'Đã bỏ theo dõi ${singleDisplayLabel ?? formatSmsSenderDisplay(canonicals.single)}.'
          : 'Đã bỏ theo dõi ${removed.length} đầu số.';
      _showSnackBar(message);
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
        canonicals.length == 1
            ? 'Không thể bỏ theo dõi đầu số này. Vui lòng thử lại.'
            : 'Không thể bỏ theo dõi các đầu số đã chọn. Vui lòng thử lại.',
      );
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final bottomInset = media.padding.bottom;
    final safeBottom = media.viewInsets.bottom > 0 ? 0.0 : bottomInset;

    final surfaceColor = isDark ? const Color(0xFF171F30) : Colors.white;
    final dividerColor = isDark ? const Color(0xFF233047) : AppTheme.border;
    final inputFill = isDark
        ? const Color(0xFF1A2438)
        : const Color(0xFFEEF1F6);

    final activeQuery = _isExpanded ? _query : '';
    final validation = validateManualSmsSender(activeQuery);
    final filteredRecent = activeQuery.trim().isEmpty
        ? _recentItems
        : _recentItems
              .where((item) => item.matchesQuery(activeQuery))
              .toList(growable: false);
    final exactMatchesRecent =
        validation.isValid &&
        _recentItems.any(
          (item) => item.canonicalSender == validation.canonicalSender,
        );
    final showManualPanel =
        _isExpanded && validation.isValid && !exactMatchesRecent;
    final manualAlreadyWatched =
        showManualPanel &&
        _snapshot.isSenderWatched(validation.canonicalSender);

    final multiSelectActive = _isMultiSelectActive;
    final activeSelectionKind = multiSelectActive ? _selectionKind : null;
    final visibleEligibleCanonicals = activeSelectionKind == null
        ? const <String>{}
        : filteredRecent
              .where((item) => _kindForItem(item) == activeSelectionKind)
              .map((item) => item.canonicalSender)
              .toSet();
    final allVisibleEligibleSelected =
        visibleEligibleCanonicals.isNotEmpty &&
        visibleEligibleCanonicals.every(_selectedCanonicals.contains);

    return NotificationListener<DraggableScrollableNotification>(
      onNotification: _onDraggableNotification,
      child: DraggableScrollableSheet(
        key: const Key('add_watched_sms_draggable_sheet'),
        initialChildSize: _initialExtent,
        minChildSize: _minExtent,
        maxChildSize: _maxExtent,
        snap: true,
        snapSizes: const [_initialExtent, _maxExtent],
        expand: false,
        builder: (sheetContext, scrollController) {
          return Container(
            key: const Key('add_watched_sms_sender_sheet'),
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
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
                bottomNavigationBar: multiSelectActive
                    ? _buildBottomCtaBar(
                        isDark: isDark,
                        dividerColor: dividerColor,
                        safeBottom: safeBottom,
                      )
                    : null,
                body: CustomScrollView(
                  controller: scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildHeader(colors, isDark),
                          if (_isExpanded)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                              child: TextField(
                                key: const Key('add_watched_sms_input'),
                                controller: _inputController,
                                focusNode: _inputFocusNode,
                                keyboardType: TextInputType.text,
                                textInputAction: TextInputAction.done,
                                onChanged: (value) =>
                                    setState(() => _query = value),
                                onSubmitted: (_) {
                                  if (showManualPanel &&
                                      !manualAlreadyWatched) {
                                    _watchManualSender(validation);
                                  }
                                },
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                                decoration: InputDecoration(
                                  hintText: 'Nhập số, đầu số hoặc tên',
                                  hintStyle: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w400,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  prefixIcon: Icon(
                                    Icons.sms_outlined,
                                    size: 20,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  suffixIcon: _query.isNotEmpty
                                      ? IconButton(
                                          key: const Key(
                                            'add_watched_sms_clear_input',
                                          ),
                                          tooltip: 'Xóa nội dung nhập',
                                          icon: const Icon(
                                            Icons.close_rounded,
                                            size: 18,
                                          ),
                                          onPressed: () {
                                            _inputController.clear();
                                            setState(() => _query = '');
                                          },
                                        )
                                      : null,
                                  filled: true,
                                  fillColor: inputFill,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                            ),
                          if (_isExpanded && validation.isInvalid)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                              child: Text(
                                validation.errorMessage ?? '',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: isDark
                                      ? const Color(0xFFFCA5A5)
                                      : AppTheme.error,
                                ),
                              ),
                            ),
                          Divider(height: 1, color: dividerColor),
                        ],
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.only(
                        top: 10,
                        bottom: multiSelectActive ? 16 : safeBottom + 20,
                      ),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          if (showManualPanel)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                              child: manualAlreadyWatched
                                  ? _ManualAlreadyWatchedNotice(
                                      displaySender: validation.displaySender,
                                    )
                                  : _ManualWatchActionCard(
                                      displaySender: validation.displaySender,
                                      busy: _submitting,
                                      onWatch: () =>
                                          _watchManualSender(validation),
                                    ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 2, 12, 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    multiSelectActive
                                        ? 'Đã chọn ${_selectedCanonicals.length} đầu số'
                                        : 'Đầu số SMS gần đây',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: multiSelectActive
                                          ? (isDark
                                                ? const Color(0xFF9ACCFF)
                                                : AppTheme.navy)
                                          : colors.onSurfaceVariant,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                                if (multiSelectActive) ...[
                                  if (visibleEligibleCanonicals.isNotEmpty)
                                    TextButton(
                                      key: const Key(
                                        'add_watched_select_all_button',
                                      ),
                                      onPressed: _submitting
                                          ? null
                                          : () => _toggleSelectAllVisible(
                                              visibleEligibleCanonicals,
                                              allSelected:
                                                  allVisibleEligibleSelected,
                                            ),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      child: Text(
                                        allVisibleEligibleSelected
                                            ? 'Bỏ chọn hết'
                                            : 'Chọn hết',
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  TextButton(
                                    key: const Key(
                                      'add_watched_clear_selection',
                                    ),
                                    onPressed: _submitting
                                        ? null
                                        : () =>
                                              setState(_clearMultiSelectState),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    child: const Text(
                                      'Bỏ chọn',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (_loading)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 36),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircularProgressIndicator(),
                                    SizedBox(height: 12),
                                    Text('Đang tải danh sách đầu số SMS...'),
                                  ],
                                ),
                              ),
                            )
                          else if (_loadFailed)
                            _buildLoadError(colors)
                          else if (!_smsPermissionGranted)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                              child: _SmsPermissionPromptCard(
                                requesting: _requestingPermission,
                                onRequestPermission: _requestSmsPermission,
                              ),
                            )
                          else if (filteredRecent.isEmpty)
                            _buildEmptyRecent(
                              colors,
                              showManualPanel: showManualPanel,
                            )
                          else
                            for (var i = 0; i < filteredRecent.length; i++) ...[
                              if (i > 0)
                                Divider(
                                  height: 1,
                                  indent: 70,
                                  endIndent: 16,
                                  color: dividerColor,
                                ),
                              _RecentSmsSenderRow(
                                item: filteredRecent[i],
                                alreadyWatched: _snapshot.isSenderWatched(
                                  filteredRecent[i].canonicalSender,
                                ),
                                selectionKind: activeSelectionKind,
                                selected:
                                    activeSelectionKind ==
                                        _kindForItem(filteredRecent[i]) &&
                                    _selectedCanonicals.contains(
                                      filteredRecent[i].canonicalSender,
                                    ),
                                disabled: _submitting,
                                onTap: () =>
                                    _toggleSelection(filteredRecent[i]),
                                onLongPress: () =>
                                    _enterMultiSelect(filteredRecent[i]),
                                onWatch: () =>
                                    _watchSingleRecentItem(filteredRecent[i]),
                                onUnwatch: () => _confirmAndUnwatchRecentItem(
                                  filteredRecent[i],
                                ),
                              ),
                            ],
                        ]),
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

  Widget _buildHeader(ColorScheme colors, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            key: const Key('add_watched_sms_drag_handle'),
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF3A4964) : const Color(0xFFCBD5E1),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 8, 6),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Theo dõi đầu số SMS',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Chỉ đọc tên/số người gửi, không đọc tin nhắn cũ.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.mutedInk,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('add_watched_sms_close_button'),
                tooltip: 'Đóng',
                onPressed: _submitting
                    ? null
                    : () => Navigator.of(context).pop(),
                icon: Icon(
                  Icons.close_rounded,
                  size: 22,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLoadError(ColorScheme colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 38,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(height: 10),
          const Text(
            'Không thể đọc danh sách đầu số SMS gần đây',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            'Bạn vẫn có thể nhập trực tiếp số điện thoại hoặc tên người gửi ở ô phía trên.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _loadRecentSenders,
            child: const Text('Thử lại'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyRecent(
    ColorScheme colors, {
    required bool showManualPanel,
  }) {
    final isFiltered = _query.trim().isNotEmpty;
    if (isFiltered && showManualPanel) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: Text(
          'Không tìm thấy đầu số này trong lịch sử SMS gần đây.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: colors.onSurfaceVariant,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isFiltered ? Icons.search_off_rounded : Icons.sms_outlined,
            size: 40,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(height: 10),
          Text(
            isFiltered
                ? 'Không có trong lịch sử SMS gần đây'
                : 'Chưa có đầu số SMS gần đây',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            isFiltered
                ? 'Nhập số điện thoại, đầu số hoặc tên người gửi hợp lệ ở ô phía trên để theo dõi trực tiếp.'
                : 'Bạn có thể nhập trực tiếp số điện thoại, đầu số (VD: 1899) hoặc tên người gửi (VD: MobiFone) ở ô phía trên.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomCtaBar({
    required bool isDark,
    required Color dividerColor,
    required double safeBottom,
  }) {
    final kind = _selectionKind;
    if (kind == null || _selectedCanonicals.isEmpty) {
      return const SizedBox.shrink();
    }
    final count = _selectedCanonicals.length;
    final label = switch (kind) {
      _MultiSelectKind.unwatched => 'Theo dõi ($count) đầu số',
      _MultiSelectKind.watched => 'Bỏ theo dõi ($count) đầu số',
    };
    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, safeBottom + 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171F30) : Colors.white,
        border: Border(top: BorderSide(color: dividerColor)),
      ),
      child: FilledButton(
        key: const Key('add_watched_sms_submit_button'),
        onPressed: _submitting ? null : _submitSelected,
        style: FilledButton.styleFrom(
          backgroundColor: isDark ? const Color(0xFF223859) : AppTheme.navy,
          foregroundColor: isDark ? const Color(0xFFEAF1FF) : Colors.white,
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: _submitting
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
      ),
    );
  }
}

class _ManualWatchActionCard extends StatelessWidget {
  const _ManualWatchActionCard({
    required this.displaySender,
    required this.busy,
    required this.onWatch,
  });

  final String displaySender;
  final bool busy;
  final VoidCallback onWatch;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF);
    final border = isDark ? const Color(0xFF33527F) : const Color(0xFFBFD9FA);
    final titleColor = isDark ? const Color(0xFFEAF1FF) : AppTheme.navy;
    final subtitleColor = isDark ? const Color(0xFFBED8F8) : AppTheme.navyLight;

    return Material(
      key: const Key('add_watched_manual_action_card'),
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : onWatch,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: isDark
                    ? const Color(0xFF29466E)
                    : const Color(0xFFD5E8FF),
                foregroundColor: isDark
                    ? const Color(0xFF9ACCFF)
                    : AppTheme.navyMid,
                child: const Icon(Icons.sms_outlined, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Theo dõi $displaySender',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Thêm trực tiếp đầu số hoặc tên người gửi vừa nhập',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        color: subtitleColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('add_watched_manual_watch_button'),
                onPressed: busy ? null : onWatch,
                style: FilledButton.styleFrom(
                  backgroundColor: isDark
                      ? const Color(0xFF9ACCFF)
                      : AppTheme.navy,
                  foregroundColor: isDark
                      ? const Color(0xFF0B2545)
                      : Colors.white,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text(
                  'Theo dõi',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ManualAlreadyWatchedNotice extends StatelessWidget {
  const _ManualAlreadyWatchedNotice({required this.displaySender});

  final String displaySender;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF232D40) : AppTheme.muted;
    final border = isDark ? const Color(0xFF35435A) : AppTheme.border;
    final fg = isDark ? const Color(0xFFCFD8E6) : AppTheme.mutedInk;

    return Container(
      key: const Key('add_watched_manual_already_watched_notice'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Icon(Icons.notifications_active_outlined, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$displaySender đã có trong danh sách theo dõi.',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SmsPermissionPromptCard extends StatelessWidget {
  const _SmsPermissionPromptCard({
    required this.requesting,
    required this.onRequestPermission,
  });

  final bool requesting;
  final VoidCallback onRequestPermission;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF);
    final border = isDark ? const Color(0xFF33527F) : const Color(0xFFBFD9FA);
    final fg = isDark ? const Color(0xFFEAF1FF) : AppTheme.navyMid;

    return Container(
      key: const Key('add_watched_sms_permission_card'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.sms_failed_outlined, size: 20, color: fg),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cần quyền Tin nhắn SMS để hiển thị đầu số gần đây',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Bạn vẫn có thể nhập trực tiếp số điện thoại hoặc tên người gửi ở ô phía trên.',
                  style: TextStyle(fontSize: 12.5, height: 1.4, color: fg),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  key: const Key('add_watched_sms_grant_permission_button'),
                  onPressed: requesting ? null : onRequestPermission,
                  style: FilledButton.styleFrom(
                    backgroundColor: isDark
                        ? const Color(0xFF9ACCFF)
                        : AppTheme.navy,
                    foregroundColor: isDark
                        ? const Color(0xFF0B2545)
                        : Colors.white,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                  child: Text(
                    requesting ? 'Đang kiểm tra...' : 'Cấp quyền Tin nhắn SMS',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentSmsSenderRow extends StatelessWidget {
  const _RecentSmsSenderRow({
    required this.item,
    required this.alreadyWatched,
    required this.selectionKind,
    required this.selected,
    required this.disabled,
    required this.onTap,
    required this.onLongPress,
    required this.onWatch,
    required this.onUnwatch,
  });

  static const _kLongPressDuration = Duration(milliseconds: 200);

  final RecentSmsSenderItem item;
  final bool alreadyWatched;
  final _MultiSelectKind? selectionKind;
  final bool selected;
  final bool disabled;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onWatch;
  final VoidCallback onUnwatch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final latestAt = item.latestAt;
    final timeLabel = latestAt != null ? formatSmsListTime(latestAt) : '';

    final itemKind = alreadyWatched
        ? _MultiSelectKind.watched
        : _MultiSelectKind.unwatched;
    final inMultiSelect = selectionKind != null;
    final isEligibleInMultiSelect = inMultiSelect && selectionKind == itemKind;
    final isOppositeKind = inMultiSelect && selectionKind != itemKind;
    final canLongPress = !inMultiSelect && !disabled;
    final canTap = isEligibleInMultiSelect && !disabled;

    final details = Row(
      children: [
        SmsSenderAvatar(displaySender: item.displayTitle, radius: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (item.hasContactName) ...[
                const SizedBox(height: 2),
                Text(
                  item.formattedSender,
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
              if (timeLabel.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  'Liên hệ gần nhất · $timeLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );

    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          if (inMultiSelect && selected) ...[
            Container(
              key: Key('recent_sms_selected_tick_${item.canonicalSender}'),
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
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: !inMultiSelect && alreadyWatched
                ? Opacity(opacity: 0.56, child: details)
                : details,
          ),
          if (!inMultiSelect) ...[
            const SizedBox(width: 8),
            if (alreadyWatched)
              OutlinedButton(
                key: Key('recent_sms_unwatch_button_${item.canonicalSender}'),
                onPressed: disabled ? null : onUnwatch,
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
                  'Đang theo dõi',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              )
            else
              FilledButton.icon(
                key: Key('recent_sms_watch_button_${item.canonicalSender}'),
                onPressed: disabled ? null : onWatch,
                style: FilledButton.styleFrom(
                  backgroundColor: isDark
                      ? const Color(0xFF223859)
                      : AppTheme.navy,
                  foregroundColor: isDark
                      ? const Color(0xFFEAF1FF)
                      : Colors.white,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text(
                  'Theo dõi',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ],
      ),
    );

    final rowBody = Material(
      color: selected
          ? (isDark
                ? const Color(0xFF1D3352).withValues(alpha: 0.55)
                : const Color(0xFFEAF3FF).withValues(alpha: 0.7))
          : Colors.transparent,
      child: InkWell(onTap: canTap ? onTap : null, child: rowContent),
    );

    final interactiveRow = RawGestureDetector(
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
    );

    return KeyedSubtree(
      key: Key('recent_sms_row_${item.canonicalSender}'),
      child: isOppositeKind
          ? Opacity(opacity: 0.4, child: interactiveRow)
          : interactiveRow,
    );
  }
}
