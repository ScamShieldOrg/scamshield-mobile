import 'dart:math' as math;

import 'package:flutter/material.dart';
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

class _AddWatchedSmsSenderSheetState extends State<AddWatchedSmsSenderSheet>
    with WidgetsBindingObserver {
  final _inputController = TextEditingController();
  final _inputFocusNode = FocusNode();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  late SmsAnalysisSnapshot _snapshot;
  List<RecentSmsSenderItem> _recentItems = const [];
  final Set<String> _selectedRecentCanonicals = <String>{};
  final Map<String, ({String rawSender, String displaySender})> _manualSenders =
      {};

  String _query = '';
  bool _loading = true;
  bool _loadFailed = false;
  bool _smsPermissionGranted = true;
  bool _requestingPermission = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _snapshot = widget.initialSnapshot;
    _loadRecentSenders();
  }

  @override
  void didUpdateWidget(covariant AddWatchedSmsSenderSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSnapshot != oldWidget.initialSnapshot) {
      _snapshot = widget.initialSnapshot;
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
    _inputController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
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
      final availableCanonicals = result.items
          .where((item) => !_snapshot.isSenderWatched(item.canonicalSender))
          .map((item) => item.canonicalSender)
          .toSet();
      setState(() {
        _recentItems = result.items;
        _smsPermissionGranted = result.smsPermissionGranted;
        _selectedRecentCanonicals.removeWhere(
          (canonical) => !availableCanonicals.contains(canonical),
        );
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

  void _toggleRecentSelection(RecentSmsSenderItem item) {
    if (_submitting || _snapshot.isSenderWatched(item.canonicalSender)) {
      return;
    }
    setState(() {
      if (!_selectedRecentCanonicals.add(item.canonicalSender)) {
        _selectedRecentCanonicals.remove(item.canonicalSender);
      } else {
        _manualSenders.remove(item.canonicalSender);
      }
    });
  }

  void _addManualSender(ManualSmsSenderValidation validation) {
    if (_submitting || !validation.isValid) return;
    final canonical = validation.canonicalSender;
    if (_snapshot.isSenderWatched(canonical)) {
      _showSnackBar(
        'Đầu số ${validation.displaySender} đã có trong danh sách theo dõi.',
      );
      return;
    }
    final matchingRecent = _recentItems
        .where((item) => item.canonicalSender == canonical)
        .firstOrNull;
    setState(() {
      if (matchingRecent != null) {
        _selectedRecentCanonicals.add(matchingRecent.canonicalSender);
        _manualSenders.remove(canonical);
      } else {
        _manualSenders[canonical] = (
          rawSender: validation.cleanedInput,
          displaySender: validation.displaySender,
        );
      }
      _inputController.clear();
      _query = '';
    });
  }

  void _removeManualSender(String canonical) {
    if (_submitting) return;
    setState(() {
      _manualSenders.remove(canonical);
    });
  }

  void _clearAllSelections() {
    if (_submitting) return;
    setState(() {
      _selectedRecentCanonicals.clear();
      _manualSenders.clear();
    });
  }

  List<({String rawSender, String contactName})> _collectTargetsToSubmit(
    ManualSmsSenderValidation validation,
  ) {
    final targetsByCanonical =
        <String, ({String rawSender, String contactName})>{};

    for (final item in _recentItems) {
      if (_selectedRecentCanonicals.contains(item.canonicalSender) &&
          !_snapshot.isSenderWatched(item.canonicalSender)) {
        targetsByCanonical[item.canonicalSender] = (
          rawSender: item.rawSender,
          contactName: item.contactName,
        );
      }
    }

    for (final entry in _manualSenders.entries) {
      if (!_snapshot.isSenderWatched(entry.key)) {
        targetsByCanonical.putIfAbsent(
          entry.key,
          () => (rawSender: entry.value.rawSender, contactName: ''),
        );
      }
    }

    if (validation.isValid &&
        !_snapshot.isSenderWatched(validation.canonicalSender)) {
      final matchingRecent = _recentItems
          .where((item) => item.canonicalSender == validation.canonicalSender)
          .firstOrNull;
      targetsByCanonical.putIfAbsent(
        validation.canonicalSender,
        () => (
          rawSender: matchingRecent?.rawSender ?? validation.cleanedInput,
          contactName: matchingRecent?.contactName ?? '',
        ),
      );
    }

    return targetsByCanonical.values.toList(growable: false);
  }

  Future<void> _submitSelection(ManualSmsSenderValidation validation) async {
    if (_submitting) return;
    final targets = _collectTargetsToSubmit(validation);
    if (targets.isEmpty) return;
    _inputFocusNode.unfocus();

    setState(() => _submitting = true);
    try {
      final addedCount = await widget.gateway.addWatchedSenders(targets);
      if (!mounted) return;
      if (addedCount <= 0) {
        _showSnackBar('Không thể thêm đầu số theo dõi. Vui lòng thử lại.');
        return;
      }
      if (widget.onChanged != null) {
        try {
          await widget.onChanged!();
        } catch (_) {}
      }
      if (!mounted) return;
      final message = addedCount == 1
          ? 'Đã thêm ${formatSmsSenderDisplay(targets.first.rawSender)} vào danh sách theo dõi SMS.'
          : 'Đã thêm $addedCount đầu số vào danh sách theo dõi SMS.';
      Navigator.of(context).pop(
        AddWatchedSmsSendersResult(addedCount: addedCount, message: message),
      );
    } catch (_) {
      if (!mounted) return;
      _showSnackBar('Không thể lưu danh sách theo dõi SMS. Vui lòng thử lại.');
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
    final viewInsetsBottom = media.viewInsets.bottom;
    final safeBottom = viewInsetsBottom > 0 ? 0.0 : media.padding.bottom;
    final availableHeight = math.max(
      0.0,
      media.size.height - media.padding.top - viewInsetsBottom - 16,
    );
    final sheetHeight = math.min(availableHeight, media.size.height * 0.88);

    final surfaceColor = isDark ? const Color(0xFF171F30) : Colors.white;
    final dividerColor = isDark ? const Color(0xFF233047) : AppTheme.border;
    final inputFill = isDark
        ? const Color(0xFF1A2438)
        : const Color(0xFFEEF1F6);

    final validation = validateManualSmsSender(_query);
    final filteredRecent = _query.trim().isEmpty
        ? _recentItems
        : _recentItems
              .where((item) => item.matchesQuery(_query))
              .toList(growable: false);

    final manualAlreadyWatched =
        validation.isValid &&
        _snapshot.isSenderWatched(validation.canonicalSender);
    final manualAlreadyQueued =
        validation.isValid &&
        (_manualSenders.containsKey(validation.canonicalSender) ||
            _selectedRecentCanonicals.contains(validation.canonicalSender));
    final canAddManual =
        validation.isValid && !manualAlreadyWatched && !manualAlreadyQueued;

    final pendingTargets = _collectTargetsToSubmit(validation);
    final hasAnySelection =
        _selectedRecentCanonicals.isNotEmpty || _manualSenders.isNotEmpty;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: viewInsetsBottom),
      child: SizedBox(
        height: sheetHeight,
        child: Container(
          key: const Key('add_watched_sms_sender_sheet'),
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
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
              resizeToAvoidBottomInset: false,
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(colors, isDark),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('add_watched_sms_input'),
                            controller: _inputController,
                            focusNode: _inputFocusNode,
                            keyboardType: TextInputType.text,
                            textInputAction: TextInputAction.done,
                            onChanged: (value) =>
                                setState(() => _query = value),
                            onSubmitted: (_) {
                              if (canAddManual) {
                                _addManualSender(validation);
                              }
                            },
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                            decoration: InputDecoration(
                              hintText:
                                  'Nhập số, đầu số hoặc tên (VD: MobiFone)',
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
                        const SizedBox(width: 8),
                        FilledButton(
                          key: const Key('add_watched_sms_manual_add_button'),
                          onPressed: (!_submitting && canAddManual)
                              ? () => _addManualSender(validation)
                              : null,
                          style: FilledButton.styleFrom(
                            backgroundColor: isDark
                                ? const Color(0xFF9ACCFF)
                                : AppTheme.navy,
                            foregroundColor: isDark
                                ? const Color(0xFF0B2545)
                                : Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'Thêm',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (validation.isInvalid)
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
                    )
                  else if (manualAlreadyWatched)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        '${validation.displaySender} đã có trong danh sách theo dõi.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Divider(height: 1, color: dividerColor),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.only(
                        top: 10,
                        bottom: pendingTargets.isNotEmpty
                            ? 16
                            : safeBottom + 20,
                      ),
                      children: [
                        if (_manualSenders.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Đầu số nhập thủ công (${_manualSenders.length})',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final entry in _manualSenders.entries)
                                      InputChip(
                                        key: Key(
                                          'manual_sms_chip_${entry.key}',
                                        ),
                                        label: Text(
                                          entry.value.displaySender,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            color: isDark
                                                ? const Color(0xFFEAF1FF)
                                                : AppTheme.navyMid,
                                          ),
                                        ),
                                        backgroundColor: isDark
                                            ? const Color(0xFF1D3352)
                                            : const Color(0xFFEAF3FF),
                                        side: BorderSide(
                                          color: isDark
                                              ? const Color(0xFF33527F)
                                              : const Color(0xFFBFD9FA),
                                        ),
                                        onDeleted: _submitting
                                            ? null
                                            : () => _removeManualSender(
                                                entry.key,
                                              ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Divider(height: 1, color: dividerColor),
                          const SizedBox(height: 10),
                        ],
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Đầu số SMS gần đây',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              if (hasAnySelection)
                                TextButton(
                                  key: const Key('add_watched_sms_clear_all'),
                                  onPressed: _submitting
                                      ? null
                                      : _clearAllSelections,
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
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
                          _buildEmptyRecent(colors)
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
                              selected: _selectedRecentCanonicals.contains(
                                filteredRecent[i].canonicalSender,
                              ),
                              disabled: _submitting,
                              onTap: () =>
                                  _toggleRecentSelection(filteredRecent[i]),
                            ),
                          ],
                      ],
                    ),
                  ),
                  if (pendingTargets.isNotEmpty)
                    _buildBottomCtaBar(
                      isDark: isDark,
                      dividerColor: dividerColor,
                      safeBottom: safeBottom,
                      targetCount: pendingTargets.length,
                      onSubmit: () => _submitSelection(validation),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ColorScheme colors, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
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

  Widget _buildEmptyRecent(ColorScheme colors) {
    final isFiltered = _query.trim().isNotEmpty;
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
                ? 'Bạn có thể nhấn nút "Thêm" ở ô phía trên để theo dõi trực tiếp đầu số này.'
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
    required int targetCount,
    required VoidCallback onSubmit,
  }) {
    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, safeBottom + 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171F30) : Colors.white,
        border: Border(top: BorderSide(color: dividerColor)),
      ),
      child: FilledButton(
        key: const Key('add_watched_sms_submit_button'),
        onPressed: _submitting ? null : onSubmit,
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
                'Theo dõi ($targetCount) đầu số',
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
    required this.selected,
    required this.disabled,
    required this.onTap,
  });

  final RecentSmsSenderItem item;
  final bool alreadyWatched;
  final bool selected;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final latestAt = item.latestAt;
    final timeLabel = latestAt != null ? formatSmsListTime(latestAt) : '';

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
          Expanded(
            child: alreadyWatched
                ? Opacity(opacity: 0.62, child: details)
                : details,
          ),
          const SizedBox(width: 8),
          if (alreadyWatched)
            Container(
              key: Key('recent_sms_watched_badge_${item.canonicalSender}'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1D3352)
                    : const Color(0xFFEAF3FF),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: isDark
                      ? const Color(0xFF33527F)
                      : const Color(0xFFBFD9FA),
                ),
              ),
              child: Text(
                'Đang theo dõi',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid,
                ),
              ),
            )
          else
            Checkbox(
              key: Key('recent_sms_checkbox_${item.canonicalSender}'),
              value: selected,
              onChanged: disabled ? null : (_) => onTap(),
              activeColor: isDark ? const Color(0xFF9ACCFF) : AppTheme.navy,
              checkColor: isDark ? const Color(0xFF0B2545) : Colors.white,
              visualDensity: VisualDensity.compact,
            ),
        ],
      ),
    );

    return KeyedSubtree(
      key: Key('recent_sms_row_${item.canonicalSender}'),
      child: alreadyWatched
          ? rowContent
          : InkWell(
              onTap: disabled ? null : onTap,
              child: ColoredBox(
                color: selected
                    ? (isDark
                          ? const Color(0xFF1D3352).withValues(alpha: 0.55)
                          : const Color(0xFFEAF3FF).withValues(alpha: 0.7))
                    : Colors.transparent,
                child: rowContent,
              ),
            ),
    );
  }
}
