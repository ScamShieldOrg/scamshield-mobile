import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';
import 'call_analysis_channel.dart';
import 'call_analysis_models.dart';
import 'call_block_dialog.dart';

class PhoneDialInputFormatter extends TextInputFormatter {
  const PhoneDialInputFormatter({this.maxDigits = kMaxManualPhoneDigits});

  final int maxDigits;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    final oldExtracted = extractManualPhoneComponents(oldValue.text);
    final newExtracted = extractManualPhoneComponents(newValue.text);

    if (newExtracted.digits.length > maxDigits &&
        oldExtracted.digits.length >= maxDigits &&
        newExtracted.digits.length > oldExtracted.digits.length) {
      return oldValue;
    }

    final formatted = formatManualPhoneInput(newValue.text);
    if (!newValue.selection.isValid) {
      return TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
    }

    int mapOffset(int rawOffset) {
      final clamped = rawOffset.clamp(0, newValue.text.length);
      final prefix = newValue.text.substring(0, clamped);
      var targetTokens = 0;
      var sawDigitInPrefix = false;
      var countedPlus = false;
      var digitBudget = maxDigits;
      for (var i = 0; i < prefix.length; i++) {
        final code = prefix.codeUnitAt(i);
        if (code >= 0x30 && code <= 0x39) {
          sawDigitInPrefix = true;
          if (digitBudget > 0) {
            targetTokens += 1;
            digitBudget -= 1;
          }
        } else if (code == 0x2B &&
            !sawDigitInPrefix &&
            !countedPlus &&
            newExtracted.hasLeadingPlus) {
          countedPlus = true;
          targetTokens += 1;
        }
      }

      var pos = 0;
      var seen = 0;
      while (pos < formatted.length && seen < targetTokens) {
        final code = formatted.codeUnitAt(pos);
        if ((code >= 0x30 && code <= 0x39) || (code == 0x2B && pos == 0)) {
          seen += 1;
        }
        pos += 1;
      }
      return pos;
    }

    return TextEditingValue(
      text: formatted,
      selection: TextSelection(
        baseOffset: mapOffset(newValue.selection.baseOffset),
        extentOffset: mapOffset(newValue.selection.extentOffset),
      ),
    );
  }
}

@immutable
class AddBlockedNumbersResult {
  const AddBlockedNumbersResult({
    required this.blockedCanonicals,
    required this.message,
    this.showOpenSettingsAction = false,
  });

  final List<String> blockedCanonicals;
  final String message;
  final bool showOpenSettingsAction;
}

Future<AddBlockedNumbersResult?> showAddBlockedNumberSheet(
  BuildContext context, {
  required CallAnalysisSnapshot initialSnapshot,
  required CallAnalysisGateway gateway,
  AndroidPermissionController? permissionController,
  Future<void> Function()? onChanged,
  bool showResultSnackBar = true,
  int maxItems = 20,
  int maxAgeDays = 30,
}) async {
  final result = await showModalBottomSheet<AddBlockedNumbersResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    backgroundColor: Colors.transparent,
    builder: (_) => AddBlockedNumberSheet(
      initialSnapshot: initialSnapshot,
      gateway: gateway,
      permissionController: permissionController,
      onChanged: onChanged,
      maxItems: maxItems,
      maxAgeDays: maxAgeDays,
    ),
  );
  if (result != null && showResultSnackBar && context.mounted) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(result.message),
          action: result.showOpenSettingsAction
              ? SnackBarAction(
                  label: 'Mở cài đặt',
                  onPressed: () {
                    gateway.openCallScreeningSettings();
                  },
                )
              : null,
        ),
      );
  }
  return result;
}

class AddBlockedNumberSheet extends StatefulWidget {
  const AddBlockedNumberSheet({
    super.key,
    required this.initialSnapshot,
    required this.gateway,
    this.permissionController,
    this.onChanged,
    this.maxItems = 20,
    this.maxAgeDays = 30,
  });

  final CallAnalysisSnapshot initialSnapshot;
  final CallAnalysisGateway gateway;
  final AndroidPermissionController? permissionController;
  final Future<void> Function()? onChanged;
  final int maxItems;
  final int maxAgeDays;

  @override
  State<AddBlockedNumberSheet> createState() => _AddBlockedNumberSheetState();
}

enum _MultiSelectKind { unblocked, blocked }

class _AddBlockedNumberSheetState extends State<AddBlockedNumberSheet>
    with WidgetsBindingObserver {
  final _phoneController = TextEditingController();
  final _phoneFocusNode = FocusNode();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final _phoneFormatter = const PhoneDialInputFormatter();

  late CallAnalysisSnapshot _snapshot;
  List<RecentCallContactItem> _recentItems = const [];
  _MultiSelectKind? _selectionKind;
  final Set<String> _selectedCanonicals = <String>{};

  String _phoneQuery = '';
  bool _loading = true;
  bool _loadFailed = false;
  bool _callLogPermissionGranted = true;
  bool _requestingPermission = false;
  bool _submitting = false;

  bool get _isMultiSelectActive =>
      _selectionKind != null && _selectedCanonicals.isNotEmpty;

  _MultiSelectKind _kindForItem(RecentCallContactItem item) {
    return _snapshot.isNumberBlacklisted(item.canonicalNumber)
        ? _MultiSelectKind.blocked
        : _MultiSelectKind.unblocked;
  }

  void _clearMultiSelectState() {
    _selectionKind = null;
    _selectedCanonicals.clear();
  }

  void _reconcileSelectionWithItems(List<RecentCallContactItem> items) {
    final kind = _selectionKind;
    if (kind == null) {
      _selectedCanonicals.clear();
      return;
    }
    final validCanonicals = items
        .where((item) => _kindForItem(item) == kind)
        .map((item) => item.canonicalNumber)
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
    _loadRecentCalls();
  }

  @override
  void didUpdateWidget(covariant AddBlockedNumberSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSnapshot != oldWidget.initialSnapshot) {
      _snapshot = widget.initialSnapshot;
      _reconcileSelectionWithItems(_recentItems);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_callLogPermissionGranted) {
      _resolvePermissionController()?.refresh();
      _loadRecentCalls();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _phoneController.dispose();
    _phoneFocusNode.dispose();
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

  void _showSnackBar(String message, {SnackBarAction? action}) {
    final messenger =
        _messengerKey.currentState ?? ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), action: action));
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

  Future<void> _loadRecentCalls() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final result = await widget.gateway.listRecentCallNumbers(
        maxItems: widget.maxItems,
        maxAgeDays: widget.maxAgeDays,
      );
      if (!mounted) return;
      setState(() {
        _recentItems = result.items;
        _callLogPermissionGranted = result.callLogPermissionGranted;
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

  Future<void> _requestCallLogPermission() async {
    if (_requestingPermission) return;
    setState(() => _requestingPermission = true);
    try {
      final controller = _resolvePermissionController();
      if (controller != null) {
        final latest = await controller.ensureScanPermissions();
        if (!mounted) return;
        if (latest.openedSettings) {
          _showSnackBar(
            'Vui lòng bật quyền Nhật ký cuộc gọi trong Cài đặt Android rồi quay lại.',
          );
        }
      }
      await _loadRecentCalls();
    } catch (_) {
      if (!mounted) return;
      _showSnackBar('Không thể yêu cầu quyền Nhật ký cuộc gọi lúc này.');
    } finally {
      if (mounted) {
        setState(() => _requestingPermission = false);
      }
    }
  }

  void _enterMultiSelect(RecentCallContactItem item) {
    if (_submitting) return;
    final itemKind = _kindForItem(item);
    if (_selectionKind != null && _selectionKind != itemKind) {
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _selectionKind = itemKind;
      _selectedCanonicals.add(item.canonicalNumber);
    });
  }

  void _toggleSelection(RecentCallContactItem item) {
    final kind = _selectionKind;
    if (_submitting || kind == null || _kindForItem(item) != kind) {
      return;
    }
    setState(() {
      if (!_selectedCanonicals.add(item.canonicalNumber)) {
        _selectedCanonicals.remove(item.canonicalNumber);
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

  BlockNumberTarget _blockTargetForRecentItem(RecentCallContactItem item) {
    return BlockNumberTarget(
      rawNumber: item.rawNumber,
      formattedPhoneNumber: item.formattedPhoneNumber,
      contactName: item.hasContactName
          ? item.contactName
          : (item.inContacts ? item.formattedPhoneNumber : null),
    );
  }

  BlockNumberTarget _unblockTargetForRecentItem(RecentCallContactItem item) {
    return BlockNumberTarget(
      rawNumber: item.canonicalNumber,
      formattedPhoneNumber: item.formattedPhoneNumber,
      contactName: item.hasContactName ? item.contactName : null,
    );
  }

  CallAnalysisSnapshot _snapshotWithBlacklistDelta({
    Iterable<String> addCanonicals = const [],
    Iterable<String> removeCanonicals = const [],
    bool? callScreeningRoleHeld,
    bool? callRedirectionRoleHeld,
  }) {
    final removeSet = removeCanonicals
        .map(normalizeCanonicalCallNumber)
        .where((c) => c.isNotEmpty)
        .toSet();
    final nextBlacklist = <String>[
      for (final existing in _snapshot.blacklistedNumbers)
        if (!removeSet.contains(normalizeCanonicalCallNumber(existing)))
          existing,
    ];
    final existingCanonicals = nextBlacklist
        .map(normalizeCanonicalCallNumber)
        .toSet();
    for (final added in addCanonicals) {
      final canonical = normalizeCanonicalCallNumber(added);
      if (canonical.isNotEmpty && existingCanonicals.add(canonical)) {
        nextBlacklist.add(canonical);
      }
    }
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
      callScreeningRoleHeld:
          callScreeningRoleHeld ?? _snapshot.callScreeningRoleHeld,
      callRedirectionRoleAvailable: _snapshot.callRedirectionRoleAvailable,
      callRedirectionRoleHeld:
          callRedirectionRoleHeld ?? _snapshot.callRedirectionRoleHeld,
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

  Future<void> _confirmAndBlockRecentItem(RecentCallContactItem item) async {
    if (_submitting) return;
    _phoneFocusNode.unfocus();
    final target = _blockTargetForRecentItem(item);
    final confirmed = await showBlockNumbersConfirmationDialog(
      context,
      targets: [target],
      callRedirectionRoleAvailable: _snapshot.callRedirectionRoleAvailable,
      confirmButtonKey: kConfirmBlockNumberDialogKey,
    );
    if (!confirmed || !mounted) return;
    await _executeBlockTargets([target], closeOnSuccess: false);
  }

  Future<void> _confirmAndUnblockRecentItem(RecentCallContactItem item) async {
    if (_submitting) return;
    _phoneFocusNode.unfocus();
    final target = _unblockTargetForRecentItem(item);
    final confirmed = await showUnblockNumbersConfirmationDialog(
      context,
      targets: [target],
    );
    if (!confirmed || !mounted) return;
    await _executeUnblockTargets([target]);
  }

  Future<void> _confirmAndBlockManual(ManualPhoneValidation validation) async {
    if (_submitting || !validation.isValid) return;
    _phoneFocusNode.unfocus();

    setState(() => _submitting = true);
    String? contactName;
    try {
      contactName = await widget.gateway.lookupContactName(
        validation.cleanedInput,
      );
    } catch (_) {
      contactName = null;
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
    if (!mounted) return;

    final target = BlockNumberTarget(
      rawNumber: validation.cleanedInput,
      formattedPhoneNumber: validation.formattedNumber,
      contactName: contactName,
    );
    final confirmed = await showBlockNumbersConfirmationDialog(
      context,
      targets: [target],
      callRedirectionRoleAvailable: _snapshot.callRedirectionRoleAvailable,
      confirmButtonKey: kConfirmBlockNumberDialogKey,
    );
    if (!confirmed || !mounted) return;
    await _executeBlockTargets([target], closeOnSuccess: true);
  }

  Future<void> _confirmAndSubmitSelected() async {
    final kind = _selectionKind;
    if (_submitting || kind == null || _selectedCanonicals.isEmpty) return;
    _phoneFocusNode.unfocus();

    final selectedItems = _recentItems
        .where(
          (item) =>
              _selectedCanonicals.contains(item.canonicalNumber) &&
              _kindForItem(item) == kind,
        )
        .toList(growable: false);
    if (selectedItems.isEmpty) {
      setState(_clearMultiSelectState);
      return;
    }

    switch (kind) {
      case _MultiSelectKind.unblocked:
        final targets = selectedItems
            .map(_blockTargetForRecentItem)
            .toList(growable: false);
        final confirmed = await showBlockNumbersConfirmationDialog(
          context,
          targets: targets,
          callRedirectionRoleAvailable: _snapshot.callRedirectionRoleAvailable,
          confirmButtonKey: kConfirmBlockNumberDialogKey,
        );
        if (!confirmed || !mounted) return;
        await _executeBlockTargets(targets, closeOnSuccess: false);
      case _MultiSelectKind.blocked:
        final targets = selectedItems
            .map(_unblockTargetForRecentItem)
            .toList(growable: false);
        final confirmed = await showUnblockNumbersConfirmationDialog(
          context,
          targets: targets,
        );
        if (!confirmed || !mounted) return;
        await _executeUnblockTargets(targets);
    }
  }

  Future<void> _executeBlockTargets(
    List<BlockNumberTarget> targets, {
    required bool closeOnSuccess,
  }) async {
    if (_submitting || targets.isEmpty) return;
    if (!_snapshot.callScreeningRoleAvailable) {
      _showSnackBar(
        'Thiết bị hiện tại chưa hỗ trợ dịch vụ chặn cuộc gọi của Android.',
      );
      return;
    }

    setState(() => _submitting = true);
    try {
      var screeningHeld = _snapshot.callScreeningRoleHeld;
      if (!screeningHeld) {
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
        screeningHeld = true;
      }

      var redirectionHeld = _snapshot.callRedirectionRoleHeld;
      if (_snapshot.callRedirectionRoleAvailable && !redirectionHeld) {
        redirectionHeld = await widget.gateway.requestCallRedirectionRole();
        if (!mounted) return;
      }

      final blockedCanonicals = await widget.gateway.setNumbersBlocked(
        targets.map((target) => target.rawNumber).toList(growable: false),
        blocked: true,
      );
      if (!mounted) return;
      if (blockedCanonicals.isEmpty) {
        _showSnackBar(
          'Không thể thêm số vào danh sách chặn. Vui lòng thử lại.',
        );
        return;
      }

      final missingOutgoingRole =
          _snapshot.callRedirectionRoleAvailable && !redirectionHeld;
      final String message;
      if (targets.length == 1) {
        final display = targets.single.formattedPhoneNumber;
        message = missingOutgoingRole
            ? 'Đã chặn cuộc gọi đến cho $display. Cấp quyền chuyển hướng cuộc gọi để chặn cả chiều đi.'
            : _snapshot.callRedirectionRoleAvailable
            ? 'Đã bật chặn cuộc gọi đến và đi cho $display.'
            : 'Đã thêm $display vào danh sách chặn.';
      } else {
        final count = blockedCanonicals.length;
        message = missingOutgoingRole
            ? 'Đã chặn cuộc gọi đến cho $count số. Cấp quyền chuyển hướng cuộc gọi để chặn cả chiều đi.'
            : _snapshot.callRedirectionRoleAvailable
            ? 'Đã bật chặn cuộc gọi đến và đi cho $count số.'
            : 'Đã thêm $count số vào danh sách chặn.';
      }

      if (closeOnSuccess) {
        if (widget.onChanged != null) {
          try {
            await widget.onChanged!();
          } catch (_) {}
        }
        if (!mounted) return;
        Navigator.of(context).pop(
          AddBlockedNumbersResult(
            blockedCanonicals: blockedCanonicals,
            message: message,
            showOpenSettingsAction: missingOutgoingRole,
          ),
        );
        return;
      }

      CallAnalysisSnapshot nextSnapshot;
      try {
        nextSnapshot = await widget.gateway.getStatus();
      } catch (_) {
        nextSnapshot = _snapshotWithBlacklistDelta(
          addCanonicals: blockedCanonicals,
          callScreeningRoleHeld: screeningHeld,
          callRedirectionRoleHeld: redirectionHeld,
        );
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
      _showSnackBar(
        message,
        action: missingOutgoingRole
            ? SnackBarAction(
                label: 'Mở cài đặt',
                onPressed: _openCallScreeningSettings,
              )
            : null,
      );
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(
        'Không thể cập nhật trạng thái chặn cuộc gọi. Vui lòng thử lại.',
      );
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _executeUnblockTargets(List<BlockNumberTarget> targets) async {
    if (_submitting || targets.isEmpty) return;

    setState(() => _submitting = true);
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

      CallAnalysisSnapshot nextSnapshot;
      try {
        nextSnapshot = await widget.gateway.getStatus();
      } catch (_) {
        nextSnapshot = _snapshotWithBlacklistDelta(
          removeCanonicals: unblockedCanonicals,
        );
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

    final validation = validateManualBlockPhoneNumber(_phoneQuery);
    final filteredRecent = _phoneQuery.trim().isEmpty
        ? _recentItems
        : _recentItems
              .where((item) => item.matchesPhoneQuery(_phoneQuery))
              .toList(growable: false);
    final exactMatchesRecent =
        validation.isValid &&
        _recentItems.any(
          (item) => item.canonicalNumber == validation.canonicalNumber,
        );
    final showManualPanel = validation.isValid && !exactMatchesRecent;
    final manualAlreadyBlacklisted =
        showManualPanel &&
        _snapshot.isNumberBlacklisted(validation.canonicalNumber);
    final multiSelectActive = _isMultiSelectActive;
    final activeSelectionKind = multiSelectActive ? _selectionKind : null;
    final visibleEligibleCanonicals = activeSelectionKind == null
        ? const <String>{}
        : filteredRecent
              .where((item) => _kindForItem(item) == activeSelectionKind)
              .map((item) => item.canonicalNumber)
              .toSet();
    final allVisibleEligibleSelected =
        visibleEligibleCanonicals.isNotEmpty &&
        visibleEligibleCanonicals.every(_selectedCanonicals.contains);

    return AnimatedPadding(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: viewInsetsBottom),
      child: SizedBox(
        height: sheetHeight,
        child: Container(
          key: const Key('add_blocked_number_sheet'),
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
                    child: TextField(
                      key: const Key('add_blocked_phone_input'),
                      controller: _phoneController,
                      focusNode: _phoneFocusNode,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.done,
                      inputFormatters: [_phoneFormatter],
                      onChanged: (value) => setState(() => _phoneQuery = value),
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                      decoration: InputDecoration(
                        hintText: 'Nhập số điện thoại hoặc tìm gần đây',
                        prefixIcon: Icon(
                          Icons.dialpad_rounded,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                        suffixIcon: _phoneQuery.isNotEmpty
                            ? IconButton(
                                key: const Key(
                                  'add_blocked_phone_clear_button',
                                ),
                                tooltip: 'Xóa số vừa nhập',
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  _phoneController.clear();
                                  setState(() => _phoneQuery = '');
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
                  Divider(height: 1, color: dividerColor),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.only(
                        top: 10,
                        bottom: multiSelectActive ? 16 : safeBottom + 20,
                      ),
                      children: [
                        if (showManualPanel)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: manualAlreadyBlacklisted
                                ? _ManualAlreadyBlockedNotice(
                                    formattedPhoneNumber:
                                        validation.formattedNumber,
                                  )
                                : _ManualBlockActionCard(
                                    formattedPhoneNumber:
                                        validation.formattedNumber,
                                    busy: _submitting,
                                    onBlock: () =>
                                        _confirmAndBlockManual(validation),
                                  ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 2, 12, 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  multiSelectActive
                                      ? 'Đã chọn ${_selectedCanonicals.length} số'
                                      : 'Cuộc gọi gần đây (${widget.maxAgeDays} ngày qua)',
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
                                      'add_blocked_select_all_button',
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
                                  key: const Key('add_blocked_clear_selection'),
                                  onPressed: _submitting
                                      ? null
                                      : () => setState(_clearMultiSelectState),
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
                                  Text('Đang tải cuộc gọi gần đây...'),
                                ],
                              ),
                            ),
                          )
                        else if (_loadFailed)
                          _buildLoadError(colors)
                        else if (!_callLogPermissionGranted)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                            child: _CallLogPermissionPromptCard(
                              requesting: _requestingPermission,
                              onRequestPermission: _requestCallLogPermission,
                            ),
                          )
                        else if (filteredRecent.isEmpty)
                          _buildRecentEmpty(
                            colors: colors,
                            hasAnyRecent: _recentItems.isNotEmpty,
                            validation: validation,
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
                            _RecentCallSelectableRow(
                              item: filteredRecent[i],
                              alreadyBlocked: _snapshot.isNumberBlacklisted(
                                filteredRecent[i].canonicalNumber,
                              ),
                              selectionKind: activeSelectionKind,
                              selected:
                                  activeSelectionKind ==
                                      _kindForItem(filteredRecent[i]) &&
                                  _selectedCanonicals.contains(
                                    filteredRecent[i].canonicalNumber,
                                  ),
                              disabled: _submitting,
                              onTap: () => _toggleSelection(filteredRecent[i]),
                              onLongPress: () =>
                                  _enterMultiSelect(filteredRecent[i]),
                              onBlock: () =>
                                  _confirmAndBlockRecentItem(filteredRecent[i]),
                              onUnblock: () => _confirmAndUnblockRecentItem(
                                filteredRecent[i],
                              ),
                            ),
                          ],
                      ],
                    ),
                  ),
                  if (multiSelectActive)
                    _buildBottomCtaBar(
                      isDark: isDark,
                      dividerColor: dividerColor,
                      safeBottom: safeBottom,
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
                child: Text(
                  'Thêm số vào danh sách chặn',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              IconButton(
                key: const Key('add_blocked_close_button'),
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
            'Không thể đọc danh sách cuộc gọi gần đây',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            'Bạn vẫn có thể nhập số điện thoại trực tiếp ở ô phía trên hoặc thử tải lại.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _loadRecentCalls,
            child: const Text('Thử lại'),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentEmpty({
    required ColorScheme colors,
    required bool hasAnyRecent,
    required ManualPhoneValidation validation,
    required bool showManualPanel,
  }) {
    final isFiltered = _phoneQuery.trim().isNotEmpty;
    if (isFiltered && showManualPanel) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: Text(
          'Không tìm thấy số này trong danh sách cuộc gọi ${widget.maxAgeDays} ngày qua.',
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
            isFiltered ? Icons.search_off_rounded : Icons.history_rounded,
            size: 40,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(height: 10),
          Text(
            isFiltered
                ? 'Không tìm thấy cuộc gọi phù hợp'
                : 'Chưa có cuộc gọi gần đây',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            isFiltered
                ? (validation.errorMessage ??
                      'Nhập đủ số điện thoại hợp lệ ở ô phía trên để chặn trực tiếp.')
                : hasAnyRecent
                ? 'Thử nhập từ khóa khác hoặc nhập số trực tiếp ở ô phía trên.'
                : 'Chưa có cuộc gọi nào trong ${widget.maxAgeDays} ngày qua. Bạn có thể nhập số điện thoại trực tiếp ở ô phía trên.',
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
      _MultiSelectKind.unblocked => 'Chặn ($count) số',
      _MultiSelectKind.blocked => 'Bỏ chặn ($count) số',
    };
    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, safeBottom + 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171F30) : Colors.white,
        border: Border(top: BorderSide(color: dividerColor)),
      ),
      child: FilledButton(
        key: const Key('add_blocked_submit_selected_button'),
        onPressed: _submitting ? null : _confirmAndSubmitSelected,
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

class _ManualBlockActionCard extends StatelessWidget {
  const _ManualBlockActionCard({
    required this.formattedPhoneNumber,
    required this.busy,
    required this.onBlock,
  });

  final String formattedPhoneNumber;
  final bool busy;
  final VoidCallback onBlock;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF);
    final border = isDark ? const Color(0xFF33527F) : const Color(0xFFBFD9FA);
    final titleColor = isDark ? const Color(0xFFEAF1FF) : AppTheme.navy;
    final subtitleColor = isDark ? const Color(0xFFBED8F8) : AppTheme.navyLight;

    return Material(
      key: const Key('add_blocked_manual_action_card'),
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : onBlock,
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
                child: const Icon(Icons.add_ic_call_rounded, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Chặn số $formattedPhoneNumber',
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
                      'Thêm trực tiếp số vừa nhập vào danh sách chặn',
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
              FilledButton(
                key: const Key('add_blocked_manual_block_button'),
                onPressed: busy ? null : onBlock,
                style: FilledButton.styleFrom(
                  backgroundColor: isDark
                      ? const Color(0xFF9ACCFF)
                      : AppTheme.navy,
                  foregroundColor: isDark
                      ? const Color(0xFF0B2545)
                      : Colors.white,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                ),
                child: const Text(
                  'Chặn',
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

class _ManualAlreadyBlockedNotice extends StatelessWidget {
  const _ManualAlreadyBlockedNotice({required this.formattedPhoneNumber});

  final String formattedPhoneNumber;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF232D40) : AppTheme.muted;
    final border = isDark ? const Color(0xFF35435A) : AppTheme.border;
    final fg = isDark ? const Color(0xFFCFD8E6) : AppTheme.mutedInk;

    return Container(
      key: const Key('add_blocked_manual_already_blocked_notice'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Icon(Icons.block_rounded, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Số $formattedPhoneNumber đã có trong danh sách chặn',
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

class _CallLogPermissionPromptCard extends StatelessWidget {
  const _CallLogPermissionPromptCard({
    required this.requesting,
    required this.onRequestPermission,
  });

  final bool requesting;
  final VoidCallback onRequestPermission;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF3A2B16) : const Color(0xFFFFFBEB);
    final border = isDark ? const Color(0xFF6B4E23) : const Color(0xFFFDE68A);
    final fg = isDark ? const Color(0xFFFCD34D) : const Color(0xFF92400E);

    return Container(
      key: const Key('add_blocked_call_log_permission_card'),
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
            child: Icon(Icons.history_toggle_off_rounded, size: 20, color: fg),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cần quyền Nhật ký cuộc gọi để hiển thị 20 số gần nhất',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Bạn vẫn có thể nhập trực tiếp số điện thoại ở ô phía trên để chặn ngay.',
                  style: TextStyle(fontSize: 12.5, height: 1.4, color: fg),
                ),
                const SizedBox(height: 10),
                FilledButton.tonal(
                  key: const Key('add_blocked_grant_call_log_button'),
                  onPressed: requesting ? null : onRequestPermission,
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
                      vertical: 6,
                    ),
                  ),
                  child: Text(
                    requesting ? 'Đang kiểm tra...' : 'Cấp quyền Nhật ký',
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

class _RecentCallSelectableRow extends StatelessWidget {
  const _RecentCallSelectableRow({
    required this.item,
    required this.alreadyBlocked,
    required this.selectionKind,
    required this.selected,
    required this.disabled,
    required this.onTap,
    required this.onLongPress,
    required this.onBlock,
    required this.onUnblock,
  });

  static const _kLongPressDuration = Duration(milliseconds: 200);

  final RecentCallContactItem item;
  final bool alreadyBlocked;
  final _MultiSelectKind? selectionKind;
  final bool selected;
  final bool disabled;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onBlock;
  final VoidCallback onUnblock;

  IconData _callTypeIcon() {
    return switch (item.latestCallType) {
      RecentCallType.incoming => Icons.call_received_rounded,
      RecentCallType.outgoing => Icons.call_made_rounded,
      RecentCallType.missed => Icons.call_missed_rounded,
      RecentCallType.rejected => Icons.call_end_rounded,
      RecentCallType.blocked => Icons.phone_disabled_rounded,
      RecentCallType.other => Icons.call_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final borderColor = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final isMissedOrBlocked =
        item.latestCallType == RecentCallType.missed ||
        item.latestCallType == RecentCallType.rejected ||
        item.latestCallType == RecentCallType.blocked;

    final itemKind = alreadyBlocked
        ? _MultiSelectKind.blocked
        : _MultiSelectKind.unblocked;
    final inMultiSelect = selectionKind != null;
    final isEligibleInMultiSelect = inMultiSelect && selectionKind == itemKind;
    final isOppositeKind = inMultiSelect && selectionKind != itemKind;
    final canLongPress = !inMultiSelect && !disabled;
    final canTap = isEligibleInMultiSelect && !disabled;

    final avatarBg = alreadyBlocked
        ? (isDark ? const Color(0xFF232D40) : AppTheme.muted)
        : isMissedOrBlocked
        ? (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface)
        : (isDark ? const Color(0xFF22304A) : const Color(0xFFE7EDF7));
    final avatarFg = alreadyBlocked
        ? colors.onSurfaceVariant
        : isMissedOrBlocked
        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
        : (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid);

    final countSuffix = item.callCount > 1 ? ' (${item.callCount} lần)' : '';
    final timeLabel = formatCallListTime(item.latestCallAt);
    final metaText = timeLabel.isNotEmpty
        ? '${item.latestCallType.label}$countSuffix · $timeLabel'
        : '${item.latestCallType.label}$countSuffix';

    final detailsRow = Row(
      children: [
        CircleAvatar(
          radius: 20,
          backgroundColor: avatarBg,
          foregroundColor: avatarFg,
          child: Icon(
            item.isInContacts ? Icons.person_rounded : _callTypeIcon(),
            size: 20,
          ),
        ),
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
                  item.formattedPhoneNumber,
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
              Row(
                children: [
                  Icon(
                    _callTypeIcon(),
                    size: 13.5,
                    color: isMissedOrBlocked && !alreadyBlocked
                        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
                        : colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      metaText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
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
              key: Key('recent_call_selected_tick_${item.canonicalNumber}'),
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
            child: !inMultiSelect && alreadyBlocked
                ? Opacity(opacity: 0.56, child: detailsRow)
                : detailsRow,
          ),
          if (!inMultiSelect) ...[
            const SizedBox(width: 8),
            if (alreadyBlocked)
              OutlinedButton(
                key: Key('recent_call_unblock_button_${item.canonicalNumber}'),
                onPressed: disabled ? null : onUnblock,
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
              )
            else
              FilledButton(
                key: Key('recent_call_block_button_${item.canonicalNumber}'),
                onPressed: disabled ? null : onBlock,
                style: FilledButton.styleFrom(
                  backgroundColor: isDark
                      ? const Color(0xFF223859)
                      : AppTheme.navy,
                  foregroundColor: isDark
                      ? const Color(0xFFEAF1FF)
                      : Colors.white,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                ),
                child: const Text(
                  'Chặn',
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
      key: Key('recent_call_row_${item.canonicalNumber}'),
      child: isOppositeKind
          ? Opacity(opacity: 0.4, child: interactiveRow)
          : interactiveRow,
    );
  }
}
