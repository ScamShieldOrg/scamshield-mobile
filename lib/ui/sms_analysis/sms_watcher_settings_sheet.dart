import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';
import 'sms_analysis_channel.dart';
import 'sms_analysis_models.dart';
import 'sms_notification_interval_picker.dart';

class SmsWatcherSettingsSheet extends StatefulWidget {
  const SmsWatcherSettingsSheet({
    super.key,
    required this.initialSnapshot,
    required this.permissionController,
    required this.gateway,
    required this.onChanged,
  });

  final SmsAnalysisSnapshot initialSnapshot;
  final AndroidPermissionController permissionController;
  final SmsAnalysisGateway gateway;
  final Future<void> Function() onChanged;

  @override
  State<SmsWatcherSettingsSheet> createState() =>
      _SmsWatcherSettingsSheetState();
}

class _SmsWatcherSettingsSheetState extends State<SmsWatcherSettingsSheet>
    with WidgetsBindingObserver {
  late SmsAnalysisSnapshot _snapshot;
  late bool _smsEnabled;
  late bool _autoUnwatchOnScam;
  late SmsNotificationInterval _notificationInterval;
  late bool _zaloEnabled;
  late final TextEditingController _whitelistController;
  late List<String> _savedWhitelist;
  StreamSubscription<String>? _eventSub;
  int _saveGeneration = 0;
  bool _zaloWhitelistExpanded = false;
  bool _saving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _snapshot = widget.initialSnapshot;
    _smsEnabled = _snapshot.smsEnabled;
    _autoUnwatchOnScam = _snapshot.autoUnwatchOnScam;
    _notificationInterval = _snapshot.notificationInterval;
    _zaloEnabled = _snapshot.zaloEnabled;
    _savedWhitelist = List<String>.unmodifiable(_snapshot.zaloWhitelist);
    _whitelistController = TextEditingController(
      text: _snapshot.zaloWhitelist.join(', '),
    );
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
    if (_hasPendingWhitelistChanges) {
      unawaited(_flushPendingWhitelistOnClose());
    }
    _whitelistController.dispose();
    super.dispose();
  }

  bool get _hasPendingWhitelistChanges =>
      !listEquals(_parseWhitelist(), _savedWhitelist);

  Future<void> _refreshFromExternalChange() async {
    final generation = _saveGeneration;
    try {
      await widget.permissionController.refresh();
    } catch (_) {}
    try {
      await _reloadLocal(generation);
    } catch (_) {}
  }

  Future<void> _reloadLocal(int generation) async {
    final fresh = await widget.gateway.getStatus();
    await widget.onChanged();
    if (!mounted || generation != _saveGeneration) return;
    final hadPendingWhitelist = _hasPendingWhitelistChanges;
    setState(() {
      _snapshot = fresh;
      _smsEnabled = fresh.smsEnabled;
      _autoUnwatchOnScam = fresh.autoUnwatchOnScam;
      _notificationInterval = fresh.notificationInterval;
      _zaloEnabled = fresh.zaloEnabled;
      _savedWhitelist = List<String>.unmodifiable(fresh.zaloWhitelist);
      if (!hadPendingWhitelist) {
        _whitelistController.text = fresh.zaloWhitelist.join(', ');
      }
    });
  }

  List<String> _parseWhitelist() {
    return _whitelistController.text
        .split(RegExp(r'[,\n]'))
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> _flushPendingWhitelistOnClose() async {
    final targetWhitelist = _parseWhitelist();
    try {
      final saved = await widget.gateway.saveSettings(
        smsEnabled: _smsEnabled,
        zaloEnabled: _zaloEnabled,
        zaloWhitelist: targetWhitelist,
        autoUnwatchOnScam: _autoUnwatchOnScam,
        notificationIntervalMinutes: _notificationInterval.minutes,
      );
      if (saved) {
        await widget.onChanged();
      }
    } catch (_) {}
  }

  Future<void> _openNotificationListenerSettings() async {
    if (_errorMessage != null) {
      setState(() => _errorMessage = null);
    }
    var opened = false;
    try {
      opened = await widget.permissionController.gateway
          .openNotificationListenerSettings();
    } catch (_) {
      opened = false;
    }
    if (!mounted) return;
    if (!opened) {
      setState(() {
        _errorMessage =
            'Không thể mở Cài đặt truy cập thông báo trên thiết bị này.';
      });
    }
  }

  Future<void> _persistSettings() async {
    final generation = ++_saveGeneration;
    final targetSmsEnabled = _smsEnabled;
    final targetZaloEnabled = _zaloEnabled;
    final targetWhitelist = _parseWhitelist();
    final targetAutoUnwatch = _autoUnwatchOnScam;
    final targetInterval = _notificationInterval;
    if (mounted) {
      setState(() {
        _saving = true;
        _errorMessage = null;
      });
    }
    try {
      final saved = await widget.gateway.saveSettings(
        smsEnabled: targetSmsEnabled,
        zaloEnabled: targetZaloEnabled,
        zaloWhitelist: targetWhitelist,
        autoUnwatchOnScam: targetAutoUnwatch,
        notificationIntervalMinutes: targetInterval.minutes,
      );
      if (!mounted) {
        if (saved) {
          await widget.onChanged();
        }
        return;
      }
      if (!saved) {
        if (generation == _saveGeneration) {
          setState(() {
            _smsEnabled = _snapshot.smsEnabled;
            _autoUnwatchOnScam = _snapshot.autoUnwatchOnScam;
            _notificationInterval = _snapshot.notificationInterval;
            _zaloEnabled = _snapshot.zaloEnabled;
            _errorMessage =
                'Không thể lưu cài đặt phân tích tin nhắn. Vui lòng thử lại.';
          });
        }
        return;
      }
      _savedWhitelist = List<String>.unmodifiable(targetWhitelist);
      await _reloadLocal(generation);
    } catch (_) {
      if (!mounted || generation != _saveGeneration) return;
      setState(() {
        _smsEnabled = _snapshot.smsEnabled;
        _autoUnwatchOnScam = _snapshot.autoUnwatchOnScam;
        _notificationInterval = _snapshot.notificationInterval;
        _zaloEnabled = _snapshot.zaloEnabled;
        _errorMessage =
            'Không thể lưu cài đặt phân tích tin nhắn. Vui lòng thử lại.';
      });
    } finally {
      if (mounted && generation == _saveGeneration) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1A2438) : const Color(0xFFF5F7FC);
    final borderColor = isDark ? const Color(0xFF2B3850) : AppTheme.border;

    return AnimatedBuilder(
      animation: widget.permissionController,
      builder: (context, _) {
        final permSnapshot = widget.permissionController.snapshot;
        final usePermSnapshot = permSnapshot != null && permSnapshot.supported;
        final smsOk = usePermSnapshot
            ? permSnapshot.sms.isGranted
            : _snapshot.smsPermissionGranted;
        final notifOk = usePermSnapshot
            ? permSnapshot.notifications.isGranted
            : _snapshot.notificationPermissionGranted;
        final listenerOk = usePermSnapshot
            ? permSnapshot.notificationListener.isGranted
            : _snapshot.notificationListenerEnabled;
        final whitelistCount = _parseWhitelist().length;

        return Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, 22 + bottomInset),
          child: SingleChildScrollView(
            child: Column(
              key: const Key('sms_watcher_settings_sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Cài đặt phân tích tin nhắn',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 12),
                Material(
                  color: cardBg,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: borderColor),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SwitchListTile(
                          key: const Key('sms_settings_sms_enabled_switch'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Tự động phân tích SMS chạy nền',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            'Tự động quét tin nhắn mới từ các đầu số bạn đã đăng ký theo dõi.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          value: _smsEnabled,
                          onChanged: _saving
                              ? null
                              : (value) {
                                  setState(() => _smsEnabled = value);
                                  unawaited(_persistSettings());
                                },
                        ),
                        Divider(height: 16, color: borderColor),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Tần suất thông báo',
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _notificationInterval.isDigest
                                          ? 'Im lặng trong suốt ${_notificationInterval.label}, sau đó gửi 1 thông báo tổng hợp nếu có tin nhắn mới.'
                                          : 'Thông báo ngay mỗi khi phân tích xong tin nhắn.',
                                      key: const Key(
                                        'sms_settings_notification_interval_subtitle',
                                      ),
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              SmsNotificationIntervalPicker(
                                value: _notificationInterval,
                                enabled: !_saving,
                                onChanged: (next) {
                                  setState(() => _notificationInterval = next);
                                  unawaited(_persistSettings());
                                },
                              ),
                            ],
                          ),
                        ),
                        Divider(height: 16, color: borderColor),
                        SwitchListTile(
                          key: const Key('sms_settings_auto_unwatch_switch'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Tự động bỏ theo dõi khi phát hiện lừa đảo',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            'Dừng phân tích SMS từ đầu số đó sau cảnh báo lừa đảo đầu tiên. Khuyến nghị chặn số trực tiếp trong ứng dụng Tin nhắn của điện thoại.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          value: _autoUnwatchOnScam,
                          onChanged: _saving
                              ? null
                              : (value) {
                                  setState(() => _autoUnwatchOnScam = value);
                                  unawaited(_persistSettings());
                                },
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _SettingsPermChip(label: 'Tin nhắn SMS', ok: smsOk),
                            _SettingsPermChip(label: 'Thông báo', ok: notifOk),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Material(
                  color: cardBg,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: borderColor),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Ứng dụng nhắn tin được theo dõi',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Cần bật quyền Truy cập thông báo Android để cảnh báo tin nhắn đáng ngờ.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _SettingsPermChip(
                              key: const Key('sms_settings_listener_chip'),
                              label: 'Truy cập thông báo',
                              ok: listenerOk,
                            ),
                            OutlinedButton.icon(
                              key: const Key(
                                'sms_settings_open_listener_button',
                              ),
                              onPressed: _saving
                                  ? null
                                  : _openNotificationListenerSettings,
                              icon: const Icon(
                                Icons.notifications_active_outlined,
                                size: 17,
                              ),
                              label: const Text(
                                'Mở Cài đặt truy cập thông báo',
                              ),
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                foregroundColor: isDark
                                    ? const Color(0xFF9ACCFF)
                                    : AppTheme.navyMid,
                                side: BorderSide(color: borderColor),
                              ),
                            ),
                          ],
                        ),
                        if (_zaloEnabled && !listenerOk) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Hãy cấp quyền Truy cập thông báo để ScamShield có thể đọc cảnh báo Zalo.',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? const Color(0xFFFCA5A5)
                                  : AppTheme.error,
                            ),
                          ),
                        ],
                        Divider(height: 24, color: borderColor),
                        _MessagingAppRow(
                          icon: Icons.chat_bubble_outline_rounded,
                          title: 'Zalo',
                          subtitle: whitelistCount > 0
                              ? 'Đang bỏ qua $whitelistCount mục'
                              : 'Cảnh báo tin nhắn Zalo đáng ngờ',
                          enabled: true,
                          isDark: isDark,
                          borderColor: borderColor,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: const Key('sms_settings_zalo_gear_button'),
                                tooltip: 'Cài đặt danh sách bỏ qua',
                                onPressed: _saving
                                    ? null
                                    : () {
                                        final collapsing =
                                            _zaloWhitelistExpanded;
                                        setState(
                                          () => _zaloWhitelistExpanded =
                                              !_zaloWhitelistExpanded,
                                        );
                                        if (collapsing &&
                                            _hasPendingWhitelistChanges) {
                                          unawaited(_persistSettings());
                                        }
                                      },
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                  minWidth: 36,
                                  minHeight: 36,
                                ),
                                icon: Icon(
                                  Icons.settings_outlined,
                                  size: 20,
                                  color: _zaloWhitelistExpanded
                                      ? (isDark
                                            ? const Color(0xFF9ACCFF)
                                            : AppTheme.blue)
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                              Switch(
                                key: const Key(
                                  'sms_settings_zalo_enabled_switch',
                                ),
                                value: _zaloEnabled,
                                onChanged: _saving
                                    ? null
                                    : (value) {
                                        setState(() => _zaloEnabled = value);
                                        unawaited(_persistSettings());
                                      },
                              ),
                            ],
                          ),
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: _zaloWhitelistExpanded
                              ? Padding(
                                  padding: const EdgeInsets.only(
                                    top: 10,
                                    bottom: 4,
                                  ),
                                  child: TextField(
                                    key: const Key(
                                      'sms_settings_zalo_whitelist_field',
                                    ),
                                    controller: _whitelistController,
                                    enabled: !_saving,
                                    onChanged: (_) => setState(() {}),
                                    onSubmitted: (_) {
                                      if (_hasPendingWhitelistChanges) {
                                        unawaited(_persistSettings());
                                      }
                                    },
                                    decoration: InputDecoration(
                                      labelText:
                                          'Danh sách Zalo bỏ qua (phân cách bằng dấu phẩy)',
                                      hintText: 'VD: Gia đình, Mẹ, Công ty',
                                      filled: true,
                                      fillColor: isDark
                                          ? const Color(0xFF141D2E)
                                          : Colors.white,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                        Divider(height: 18, color: borderColor),
                        _MessagingAppRow(
                          icon: Icons.forum_outlined,
                          title: 'Messenger',
                          comingSoon: true,
                          enabled: false,
                          isDark: isDark,
                          borderColor: borderColor,
                          trailing: const Switch(
                            key: Key('sms_settings_messenger_switch'),
                            value: false,
                            onChanged: null,
                          ),
                        ),
                        Divider(height: 18, color: borderColor),
                        _MessagingAppRow(
                          icon: Icons.mark_chat_unread_outlined,
                          title: 'WhatsApp',
                          comingSoon: true,
                          enabled: false,
                          isDark: isDark,
                          borderColor: borderColor,
                          trailing: const Switch(
                            key: Key('sms_settings_whatsapp_switch'),
                            value: false,
                            onChanged: null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const Key('sms_settings_error_banner'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF3E181E)
                          : AppTheme.errorSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark
                            ? const Color(0xFF6B2A30)
                            : AppTheme.errorBorder,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 18,
                          color: isDark
                              ? const Color(0xFFFCA5A5)
                              : AppTheme.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.35,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? const Color(0xFFFEE2E2)
                                  : AppTheme.error,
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
}

class _MessagingAppRow extends StatelessWidget {
  const _MessagingAppRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.comingSoon = false,
    required this.enabled,
    required this.isDark,
    required this.borderColor,
    required this.trailing,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool comingSoon;
  final bool enabled;
  final bool isDark;
  final Color borderColor;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final badgeBg = enabled
        ? (isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF))
        : (isDark ? const Color(0xFF202B40) : AppTheme.muted);
    final badgeBorder = enabled
        ? (isDark ? const Color(0xFF33527F) : const Color(0xFFBFD9FA))
        : borderColor;
    final iconColor = enabled
        ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.blue)
        : colors.onSurfaceVariant;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: badgeBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: badgeBorder),
          ),
          child: Icon(icon, size: 18, color: iconColor),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: enabled ? FontWeight.w700 : FontWeight.w600,
                  color: enabled ? colors.onSurface : colors.onSurfaceVariant,
                ),
              ),
              if (comingSoon) ...[
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF232F46) : AppTheme.muted,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: borderColor),
                  ),
                  child: Text(
                    'Sắp ra mắt',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ] else if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 6),
        trailing,
      ],
    );
  }
}

class _SettingsPermChip extends StatelessWidget {
  const _SettingsPermChip({super.key, required this.label, required this.ok});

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
        ok ? '$label: OK' : '$label: Chưa cấp',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}
