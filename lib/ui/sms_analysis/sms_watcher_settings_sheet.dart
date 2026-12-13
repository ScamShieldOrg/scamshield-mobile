import 'package:flutter/material.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';
import 'sms_analysis_channel.dart';
import 'sms_analysis_models.dart';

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

class _SmsWatcherSettingsSheetState extends State<SmsWatcherSettingsSheet> {
  late bool _smsEnabled;
  late bool _zaloEnabled;
  late final TextEditingController _whitelistController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _smsEnabled = widget.initialSnapshot.smsEnabled;
    _zaloEnabled = widget.initialSnapshot.zaloEnabled;
    _whitelistController = TextEditingController(
      text: widget.initialSnapshot.zaloWhitelist.join(', '),
    );
  }

  @override
  void dispose() {
    _whitelistController.dispose();
    super.dispose();
  }

  List<String> _parseWhitelist() {
    return _whitelistController.text
        .split(RegExp(r'[,\n]'))
        .map((entry) => entry.trim())
        .where((entry) => entry.isNotEmpty)
        .toList(growable: false);
  }

  Future<void> _openNotificationListenerSettings() async {
    final opened = await widget.permissionController.gateway
        .openNotificationListenerSettings();
    if (!mounted) return;
    if (!opened) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể mở Cài đặt truy cập thông báo trên thiết bị này.',
            ),
          ),
        );
    }
  }

  Future<void> _saveSettings() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final saved = await widget.gateway.saveSettings(
        smsEnabled: _smsEnabled,
        zaloEnabled: _zaloEnabled,
        zaloWhitelist: _parseWhitelist(),
        apiBaseUrl: widget.initialSnapshot.apiBaseUrl.isNotEmpty
            ? widget.initialSnapshot.apiBaseUrl
            : null,
      );
      if (!mounted) return;
      if (!saved) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Không thể lưu cài đặt phân tích tin nhắn. Vui lòng thử lại.',
              ),
            ),
          );
        return;
      }
      await widget.onChanged();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Đã lưu cài đặt phân tích tin nhắn.')),
        );
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể lưu cài đặt phân tích tin nhắn. Vui lòng thử lại.',
            ),
          ),
        );
    } finally {
      if (mounted) {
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
            : widget.initialSnapshot.smsPermissionGranted;
        final notifOk = usePermSnapshot
            ? permSnapshot.notifications.isGranted
            : widget.initialSnapshot.notificationPermissionGranted;
        final listenerOk = usePermSnapshot
            ? permSnapshot.notificationListener.isGranted
            : widget.initialSnapshot.notificationListenerEnabled;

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
                              : (value) => setState(() => _smsEnabled = value),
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
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Theo dõi tin nhắn Zalo',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SwitchListTile(
                          key: const Key('sms_settings_zalo_enabled_switch'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Bật theo dõi thông báo Zalo',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            'Cần bật quyền Truy cập thông báo Android để cảnh báo tin nhắn Zalo đáng ngờ.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          value: _zaloEnabled,
                          onChanged: _saving
                              ? null
                              : (value) => setState(() => _zaloEnabled = value),
                        ),
                        const SizedBox(height: 8),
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
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('sms_settings_zalo_whitelist_field'),
                          controller: _whitelistController,
                          enabled: !_saving,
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
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('sms_settings_save_button'),
                  onPressed: _saving ? null : _saveSettings,
                  style: FilledButton.styleFrom(
                    backgroundColor: isDark
                        ? const Color(0xFF9ACCFF)
                        : AppTheme.navy,
                    foregroundColor: isDark
                        ? const Color(0xFF0B2545)
                        : Colors.white,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.2),
                        )
                      : const Text(
                          'Lưu cài đặt',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ],
            ),
          ),
        );
      },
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
