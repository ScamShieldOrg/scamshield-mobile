import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';
import 'call_analysis_channel.dart';
import 'call_analysis_models.dart';

class CallAnalysisSettingsSheet extends StatefulWidget {
  const CallAnalysisSettingsSheet({
    super.key,
    required this.initialSnapshot,
    required this.permissionController,
    required this.gateway,
    required this.onChanged,
    required this.onConfirmClearHistory,
  });

  final CallAnalysisSnapshot initialSnapshot;
  final AndroidPermissionController permissionController;
  final CallAnalysisGateway gateway;
  final Future<void> Function() onChanged;
  final Future<bool> Function(BuildContext context) onConfirmClearHistory;

  @override
  State<CallAnalysisSettingsSheet> createState() =>
      _CallAnalysisSettingsSheetState();
}

class _CallAnalysisSettingsSheetState extends State<CallAnalysisSettingsSheet>
    with WidgetsBindingObserver {
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();

  late bool _autoSync;
  late bool _autoBlockOnScam;
  late bool _callerIdEnabled;
  late CallAnalysisSnapshot _snapshot;
  StreamSubscription<String>? _eventSub;
  int _saveGeneration = 0;
  bool _togglingAutoBlock = false;
  bool _togglingCallerId = false;
  bool _requestingContacts = false;
  bool _openingOverlaySettings = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _snapshot = widget.initialSnapshot;
    _autoSync = _snapshot.autoSyncEnabled;
    _autoBlockOnScam = _snapshot.autoBlockOnScam;
    _callerIdEnabled = _snapshot.callerIdEnabled;
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'records_changed') {
        _refreshFromExternalChange();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshFromExternalChange();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _eventSub?.cancel();
    super.dispose();
  }

  Future<void> _refreshFromExternalChange() async {
    final generation = _saveGeneration;
    try {
      await widget.permissionController.refresh();
    } catch (_) {}
    try {
      await _reloadLocal(generation);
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

  bool _resolveOverlayGranted(AndroidPermissionSnapshot? permSnapshot) {
    final usePermSnapshot = permSnapshot != null && permSnapshot.supported;
    return usePermSnapshot && !permSnapshot.overlay.isUnavailable
        ? permSnapshot.overlay.isGranted
        : _snapshot.overlayPermissionGranted;
  }

  Future<void> _reloadLocal(int generation) async {
    final fresh = await widget.gateway.getStatus();
    await widget.onChanged();
    if (!mounted || generation != _saveGeneration) return;
    setState(() {
      _snapshot = fresh;
      _autoSync = fresh.autoSyncEnabled;
      _autoBlockOnScam = fresh.autoBlockOnScam;
      _callerIdEnabled = fresh.callerIdEnabled;
    });
  }

  Future<void> _openCallScreeningSettingsWithFeedback() async {
    var opened = false;
    try {
      opened = await widget.gateway.openCallScreeningSettings();
    } catch (_) {
      opened = false;
    }
    if (!mounted || opened) return;
    _showSnackBar('Không thể mở cài đặt ứng dụng mặc định trên thiết bị này.');
  }

  Future<void> _openOverlaySettingsWithFeedback() async {
    if (_togglingAutoBlock || _togglingCallerId || _openingOverlaySettings) {
      return;
    }
    setState(() => _openingOverlaySettings = true);
    var opened = false;
    try {
      opened = await widget.permissionController.openOverlaySettings();
    } catch (_) {
      opened = false;
    } finally {
      if (mounted) {
        setState(() => _openingOverlaySettings = false);
      }
    }
    if (!mounted || opened) return;
    _showSnackBar(
      'Không thể mở cài đặt Hiển thị trên ứng dụng khác trên thiết bị này.',
    );
  }

  Future<void> _save({
    bool checkContactsAfterAutoBlock = false,
    bool callerIdToggled = false,
  }) async {
    final generation = ++_saveGeneration;
    final targetAutoSync = _autoSync;
    final targetAutoBlock = _autoBlockOnScam;
    final targetCallerId = _callerIdEnabled;
    try {
      await widget.gateway.saveConfig(
        autoSyncEnabled: targetAutoSync,
        apiBaseUrl: _snapshot.apiBaseUrl,
        autoBlockOnScam: targetAutoBlock,
        callerIdEnabled: callerIdToggled ? targetCallerId : null,
      );
      await _reloadLocal(generation);
      if (!mounted || generation != _saveGeneration) return;
      final String message;
      if (callerIdToggled) {
        if (!targetCallerId) {
          message = 'Đã tắt nhận diện cuộc gọi đến (Caller ID).';
        } else if (!_resolveOverlayGranted(
          widget.permissionController.snapshot,
        )) {
          message =
              'Đã bật nhận diện cuộc gọi đến. Hãy cấp quyền Hiển thị trên ứng dụng khác để hiện thẻ cảnh báo khi đổ chuông.';
        } else {
          message = 'Đã bật nhận diện cuộc gọi đến (Caller ID).';
        }
      } else if (checkContactsAfterAutoBlock &&
          targetAutoBlock &&
          !_snapshot.contactsPermissionGranted) {
        message =
            'Đã bật tự động chặn. Hãy cấp thêm quyền Danh bạ để chặn cả số đã lưu.';
      } else {
        message = 'Đã lưu cài đặt phân tích cuộc gọi.';
      }
      _showSnackBar(message);
    } catch (_) {
      var reloaded = false;
      try {
        await _reloadLocal(generation);
        reloaded = true;
      } catch (_) {}
      if (!mounted || generation != _saveGeneration) return;
      if (!reloaded) {
        setState(() {
          _autoSync = _snapshot.autoSyncEnabled;
          _autoBlockOnScam = _snapshot.autoBlockOnScam;
          _callerIdEnabled = _snapshot.callerIdEnabled;
        });
      }
      _showSnackBar(
        'Không thể lưu cài đặt phân tích cuộc gọi. Vui lòng thử lại.',
      );
    }
  }

  Future<void> _onCallerIdChanged(bool value) async {
    if (_togglingAutoBlock || _togglingCallerId) return;
    setState(() {
      _togglingCallerId = true;
      _callerIdEnabled = value;
    });
    try {
      await _save(callerIdToggled: true);
    } finally {
      if (mounted) {
        setState(() => _togglingCallerId = false);
      }
    }
  }

  Future<void> _onAutoBlockChanged(bool value) async {
    if (_togglingAutoBlock || _togglingCallerId) return;
    if (!value) {
      setState(() => _autoBlockOnScam = false);
      await _save();
      return;
    }
    if (!_snapshot.callScreeningRoleAvailable) {
      setState(() => _autoBlockOnScam = false);
      _showSnackBar('Thiết bị này chưa hỗ trợ quyền chặn cuộc gọi tự động.');
      return;
    }

    setState(() => _togglingAutoBlock = true);
    try {
      final permSnapshot = widget.permissionController.snapshot;
      final usePermSnapshot = permSnapshot != null && permSnapshot.supported;
      final screeningHeld = usePermSnapshot
          ? permSnapshot.callScreeningRole.isGranted
          : _snapshot.callScreeningRoleHeld;
      if (!screeningHeld) {
        var granted = false;
        try {
          granted = await widget.gateway.requestCallScreeningRole();
        } catch (_) {
          granted = false;
        }
        if (!granted) {
          try {
            await widget.permissionController.refresh();
          } catch (_) {}
          try {
            await _reloadLocal(_saveGeneration);
          } catch (_) {}
          if (!mounted) return;
          setState(() => _autoBlockOnScam = false);
          _showSnackBar(
            'Cần cấp quyền Chặn cuộc gọi để bật tự động chặn.',
            action: SnackBarAction(
              label: 'Mở cài đặt',
              onPressed: () {
                unawaited(_openCallScreeningSettingsWithFeedback());
              },
            ),
          );
          return;
        }
      }

      if (!mounted) return;
      final redirectionHeld = usePermSnapshot
          ? permSnapshot.callRedirectionRole.isGranted
          : _snapshot.callRedirectionRoleHeld;
      if (_snapshot.callRedirectionRoleAvailable && !redirectionHeld) {
        try {
          await widget.gateway.requestCallRedirectionRole();
        } catch (_) {}
      }

      if (!mounted) return;
      if (!_snapshot.contactsPermissionGranted) {
        try {
          await widget.gateway.requestContactsPermissionIfNeeded(force: true);
        } catch (_) {}
      }

      try {
        await widget.permissionController.refresh();
      } catch (_) {}

      if (!mounted) return;
      setState(() => _autoBlockOnScam = true);
      await _save(checkContactsAfterAutoBlock: true);
    } finally {
      if (mounted) {
        setState(() => _togglingAutoBlock = false);
      }
    }
  }

  Future<void> _requestContactsPermission() async {
    if (_togglingAutoBlock || _togglingCallerId || _requestingContacts) return;
    setState(() => _requestingContacts = true);
    try {
      try {
        await widget.gateway.requestContactsPermissionIfNeeded(force: true);
      } catch (_) {}
      try {
        await widget.permissionController.refresh();
      } catch (_) {}
      try {
        await _reloadLocal(_saveGeneration);
      } catch (_) {}
    } finally {
      if (mounted) {
        setState(() => _requestingContacts = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return AnimatedBuilder(
      animation: widget.permissionController,
      builder: (context, _) {
        final permSnapshot = widget.permissionController.snapshot;
        final usePermSnapshot = permSnapshot != null && permSnapshot.supported;
        final phoneOk = usePermSnapshot
            ? permSnapshot.phoneState.isGranted
            : _snapshot.phoneStateGranted;
        final callLogOk = usePermSnapshot
            ? permSnapshot.callLog.isGranted
            : _snapshot.callLogGranted;
        final audioOk = usePermSnapshot
            ? permSnapshot.audio.isGranted
            : _snapshot.audioGranted;
        final notifOk = usePermSnapshot
            ? permSnapshot.notifications.isGranted
            : _snapshot.notificationGranted;
        final showCallScreeningChip =
            usePermSnapshot && !permSnapshot.callScreeningRole.isUnavailable;
        final overlayOk = _resolveOverlayGranted(permSnapshot);

        final sheetSurfaceColor = isDark
            ? const Color(0xFF171F30)
            : Colors.white;
        final handleColor = isDark
            ? const Color(0xFF3A4964)
            : const Color(0xFFCBD5E1);

        return ScaffoldMessenger(
          key: _messengerKey,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            resizeToAvoidBottomInset: true,
            body: LayoutBuilder(
              builder: (context, constraints) {
                final maxSheetHeight = (constraints.maxHeight * 0.9).clamp(
                  0.0,
                  constraints.maxHeight,
                );
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).pop(),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: GestureDetector(
                      onTap: () {},
                      child: Material(
                        color: sheetSurfaceColor,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(28),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: maxSheetHeight,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 12,
                                  bottom: 8,
                                ),
                                child: Center(
                                  child: Container(
                                    width: 36,
                                    height: 4,
                                    decoration: BoxDecoration(
                                      color: handleColor,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                  ),
                                ),
                              ),
                              Flexible(
                                child: SingleChildScrollView(
                                  padding: EdgeInsets.fromLTRB(
                                    18,
                                    0,
                                    18,
                                    22 + safeBottom,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(
                                        children: [
                                          const Flexible(
                                            child: Text(
                                              'Cài đặt phân tích cuộc gọi',
                                              style: TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Tooltip(
                                            key: const Key(
                                              'call_analysis_settings_tooltip',
                                            ),
                                            triggerMode: TooltipTriggerMode.tap,
                                            showDuration: const Duration(
                                              seconds: 6,
                                            ),
                                            preferBelow: true,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 12,
                                            ),
                                            margin: const EdgeInsets.symmetric(
                                              horizontal: 20,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isDark
                                                  ? const Color(0xFF243451)
                                                  : AppTheme.navyMid,
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                              border: isDark
                                                  ? Border.all(
                                                      color: const Color(
                                                        0xFF3E557B,
                                                      ),
                                                    )
                                                  : null,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(
                                                        alpha: isDark
                                                            ? 0.38
                                                            : 0.18,
                                                      ),
                                                  blurRadius: 16,
                                                  offset: const Offset(0, 6),
                                                ),
                                              ],
                                            ),
                                            richMessage: const TextSpan(
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 12.5,
                                                height: 1.45,
                                              ),
                                              children: [
                                                TextSpan(
                                                  text:
                                                      'Tự động phân tích sau khi cúp máy\n',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                TextSpan(
                                                  text:
                                                      'Tự quét file ghi âm của máy và phân tích ngay khi kết thúc cuộc gọi.\n\n',
                                                ),
                                                TextSpan(
                                                  text:
                                                      'Tự động chặn số khi phát hiện lừa đảo\n',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                TextSpan(
                                                  text:
                                                      'Tự động đưa số điện thoại vào danh sách chặn ScamShield ngay sau cảnh báo lừa đảo đầu tiên.\n\n',
                                                ),
                                                TextSpan(
                                                  text:
                                                      'Nhận diện cuộc gọi đến (Caller ID)\n',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                TextSpan(
                                                  text:
                                                      'Hiện thẻ cảnh báo lừa đảo hoặc nhãn Đã xác minh của ScamShield ngay khi điện thoại đổ chuông.',
                                                ),
                                              ],
                                            ),
                                            child: Semantics(
                                              button: true,
                                              label: 'Xem mô tả cài đặt',
                                              child: Padding(
                                                key: const Key(
                                                  'call_analysis_settings_tooltip_button',
                                                ),
                                                padding: const EdgeInsets.all(
                                                  6,
                                                ),
                                                child: Icon(
                                                  Icons.info_outline_rounded,
                                                  size: 19,
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      SwitchListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text(
                                          'Tự động phân tích sau khi cúp máy',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        value: _autoSync,
                                        onChanged:
                                            (_togglingAutoBlock ||
                                                _togglingCallerId)
                                            ? null
                                            : (value) {
                                                setState(
                                                  () => _autoSync = value,
                                                );
                                                _save();
                                              },
                                      ),
                                      SwitchListTile(
                                        key: const Key(
                                          'call_settings_auto_block_switch',
                                        ),
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text(
                                          'Tự động chặn số khi phát hiện lừa đảo',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        subtitle: Text(
                                          'Tự động thêm số điện thoại vào danh sách chặn ScamShield ngay khi cuộc gọi đầu tiên có nguy cơ lừa đảo.',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                        value: _autoBlockOnScam,
                                        onChanged:
                                            (_togglingAutoBlock ||
                                                _togglingCallerId)
                                            ? null
                                            : _onAutoBlockChanged,
                                      ),
                                      SwitchListTile(
                                        key: const Key(
                                          'call_settings_caller_id_switch',
                                        ),
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text(
                                          'Nhận diện cuộc gọi đến (Caller ID)',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        subtitle: Text(
                                          'Hiển thị cảnh báo lừa đảo hoặc nhãn Đã xác minh từ ScamShield trên màn hình đổ chuông và thông báo gọi đến.',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                        value: _callerIdEnabled,
                                        onChanged:
                                            (_togglingAutoBlock ||
                                                _togglingCallerId)
                                            ? null
                                            : _onCallerIdChanged,
                                      ),
                                      const SizedBox(height: 12),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          _CallSettingsPermChip(
                                            label: 'Cuộc gọi',
                                            ok: phoneOk,
                                          ),
                                          _CallSettingsPermChip(
                                            label: 'Nhật ký',
                                            ok: callLogOk,
                                          ),
                                          _CallSettingsPermChip(
                                            label: 'Âm thanh',
                                            ok: audioOk,
                                          ),
                                          _CallSettingsPermChip(
                                            label: 'Thông báo',
                                            ok: notifOk,
                                          ),
                                          if (showCallScreeningChip)
                                            _CallSettingsPermChip(
                                              label: 'Chặn cuộc gọi',
                                              ok: permSnapshot
                                                  .callScreeningRole
                                                  .isGranted,
                                            ),
                                          _CallSettingsPermChip(
                                            label: 'Danh bạ',
                                            ok: _snapshot
                                                .contactsPermissionGranted,
                                          ),
                                          _CallSettingsPermChip(
                                            label: 'Hiển thị nổi',
                                            ok: overlayOk,
                                          ),
                                        ],
                                      ),
                                      if (_autoBlockOnScam &&
                                          !_snapshot
                                              .contactsPermissionGranted) ...[
                                        const SizedBox(height: 10),
                                        _CallSettingsPermissionWarningCard(
                                          cardKey: const Key(
                                            'call_settings_missing_contacts_warning',
                                          ),
                                          buttonKey: const Key(
                                            'call_settings_grant_contacts_button',
                                          ),
                                          icon: Icons.contacts_outlined,
                                          message:
                                              'Cần quyền Danh bạ để chặn cả cuộc gọi từ số đã lưu.',
                                          buttonLabel: 'Cấp quyền Danh bạ',
                                          onPressed:
                                              (_togglingAutoBlock ||
                                                  _togglingCallerId ||
                                                  _requestingContacts)
                                              ? null
                                              : _requestContactsPermission,
                                        ),
                                      ],
                                      if (_callerIdEnabled && !overlayOk) ...[
                                        const SizedBox(height: 10),
                                        _CallSettingsPermissionWarningCard(
                                          cardKey: const Key(
                                            'call_settings_missing_overlay_warning',
                                          ),
                                          buttonKey: const Key(
                                            'call_settings_grant_overlay_button',
                                          ),
                                          icon: Icons.layers_outlined,
                                          message:
                                              'Cần quyền Hiển thị trên ứng dụng khác để hiện thẻ cảnh báo trên màn hình đổ chuông.',
                                          buttonLabel: 'Cấp quyền hiển thị nổi',
                                          onPressed:
                                              (_togglingAutoBlock ||
                                                  _togglingCallerId ||
                                                  _openingOverlaySettings)
                                              ? null
                                              : _openOverlaySettingsWithFeedback,
                                        ),
                                      ],
                                      const SizedBox(height: 12),
                                      TextButton(
                                        onPressed: () async {
                                          if (!await widget
                                                  .onConfirmClearHistory(
                                                    context,
                                                  ) ||
                                              !mounted) {
                                            return;
                                          }
                                          await widget.gateway
                                              .clearAnalyzedCalls();
                                          await widget.onChanged();
                                          if (!context.mounted) return;
                                          Navigator.of(context).pop();
                                        },
                                        style: TextButton.styleFrom(
                                          foregroundColor: AppTheme.error,
                                        ),
                                        child: const Text(
                                          'Xóa toàn bộ lịch sử phân tích',
                                        ),
                                      ),
                                    ],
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
              },
            ),
          ),
        );
      },
    );
  }
}

class _CallSettingsPermissionWarningCard extends StatelessWidget {
  const _CallSettingsPermissionWarningCard({
    required this.cardKey,
    required this.buttonKey,
    required this.icon,
    required this.message,
    required this.buttonLabel,
    required this.onPressed,
  });

  final Key cardKey;
  final Key buttonKey;
  final IconData icon;
  final String message;
  final String buttonLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final borderColor = isDark ? const Color(0xFF6B2A30) : AppTheme.errorBorder;

    return Container(
      key: cardKey,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon, size: 18, color: foreground),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: buttonKey,
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: foreground,
              side: BorderSide(color: borderColor),
              visualDensity: VisualDensity.compact,
            ),
            icon: Icon(icon, size: 16),
            label: Text(
              buttonLabel,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CallSettingsPermChip extends StatelessWidget {
  const _CallSettingsPermChip({required this.label, required this.ok});

  final String label;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = ok
        ? (isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF))
        : (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface);
    final fg = ok
        ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid)
        : (isDark ? const Color(0xFFFCA5A5) : AppTheme.error);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        ok ? '$label: OK' : '$label: Thiếu',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}
