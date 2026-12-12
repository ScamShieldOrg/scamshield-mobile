import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';

class CallScreeningProtoScreen extends StatefulWidget {
  const CallScreeningProtoScreen({super.key, this.permissionGateway});

  final AndroidPermissionGateway? permissionGateway;

  @override
  State<CallScreeningProtoScreen> createState() =>
      _CallScreeningProtoScreenState();
}

class _CallScreeningProtoScreenState extends State<CallScreeningProtoScreen>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('scamshield/call_screening');

  final _blacklistController = TextEditingController();

  late AndroidPermissionController _permissionController;
  AndroidPermissionController? _ownedPermissionController;
  bool _didAutoRequestOnEntry = false;

  bool _enabled = true;
  bool _roleHeld = false;
  bool _notifGranted = false;
  bool _loading = true;
  List<Map<String, dynamic>> _logs = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _attachPermissionController();
    _refresh();
    _autoRequestPermissions();
  }

  void _attachPermissionController() {
    if (widget.permissionGateway != null) {
      _ownedPermissionController = AndroidPermissionController(
        gateway: widget.permissionGateway!,
      );
      _permissionController = _ownedPermissionController!;
    } else {
      final provided = context.read<AndroidPermissionController?>();
      if (provided != null) {
        _permissionController = provided;
      } else {
        _ownedPermissionController = AndroidPermissionController();
        _permissionController = _ownedPermissionController!;
      }
    }
    _permissionController.addListener(_onPermissionChanged);
  }

  void _onPermissionChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _autoRequestPermissions() async {
    if (_didAutoRequestOnEntry) return;
    _didAutoRequestOnEntry = true;
    await _permissionController.ensureCallScreeningProtoPermissions();
    if (!mounted) return;
    await _refresh(showLoader: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _permissionController.refresh();
      _refresh(showLoader: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _permissionController.removeListener(_onPermissionChanged);
    _ownedPermissionController?.dispose();
    _blacklistController.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool showLoader = true}) async {
    if (showLoader && mounted) {
      setState(() => _loading = true);
    }
    try {
      final status = Map<String, dynamic>.from(
        (await _channel.invokeMethod<Map<Object?, Object?>>('getStatus')) ?? {},
      );
      final rawLogs =
          (await _channel.invokeMethod<List<Object?>>('getLogs')) ?? const [];
      if (!mounted) return;
      setState(() {
        _enabled = status['enabled'] == true;
        final blacklist = (status['blacklist'] as List<Object?>? ?? const [])
            .map((e) => e.toString())
            .toList();
        _blacklistController.text = blacklist.join(', ');
        _roleHeld = status['callScreeningRoleHeld'] == true;
        _notifGranted = status['notificationPermissionGranted'] == true;
        _logs = rawLogs
            .whereType<Map<Object?, Object?>>()
            .map((entry) => entry.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
      });
    } on MissingPluginException {
      return;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không đọc được trạng thái sàng lọc cuộc gọi.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveConfig() async {
    final blacklist = _blacklistController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    try {
      final saved = await _channel.invokeMethod<bool>('saveConfig', {
        'enabled': _enabled,
        'blacklist': blacklist,
      });
      if (!mounted) return;
      if (saved != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể lưu danh sách chặn cuộc gọi. Vui lòng thử lại.',
            ),
          ),
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã lưu danh sách chặn cuộc gọi.')),
      );
      await _refresh();
    } on MissingPluginException {
      return;
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Không thể lưu danh sách chặn cuộc gọi. Vui lòng thử lại.',
          ),
        ),
      );
    }
  }

  Future<void> _clearLogs() async {
    try {
      final cleared = await _channel.invokeMethod<bool>('clearLogs');
      if (!mounted) return;
      if (cleared != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không thể xóa nhật ký sàng lọc cuộc gọi.'),
          ),
        );
        return;
      }
      await _refresh();
    } on MissingPluginException {
      return;
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không thể xóa nhật ký sàng lọc cuộc gọi.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final permSnapshot = _permissionController.snapshot;
    final usePermSnapshot = permSnapshot != null && permSnapshot.supported;
    final roleOk = usePermSnapshot
        ? permSnapshot.callScreeningRole.isGranted
        : _roleHeld;
    final roleUnavailable =
        usePermSnapshot && permSnapshot.callScreeningRole.isUnavailable;
    final notifOk = usePermSnapshot
        ? permSnapshot.notifications.isGranted
        : _notifGranted;
    final missingLabels = [
      if (!roleOk && !roleUnavailable) 'Call Screening',
      if (!notifOk) 'Thông báo',
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Proto P2: Call Screening'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _permissionController.refresh();
              _refresh();
            },
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SwitchListTile(
                  title: const Text('Chặn cuộc gọi trước khi đổ chuông'),
                  value: _enabled,
                  onChanged: (value) => setState(() => _enabled = value),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _ProtoStatusChip(
                      label: 'Call Screening Role',
                      ok: roleOk,
                      unavailable: roleUnavailable,
                    ),
                    _ProtoStatusChip(label: 'Thông báo', ok: notifOk),
                  ],
                ),
                if (missingLabels.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Thiếu quyền: ${missingLabels.join(', ')}. Hệ thống tự động yêu cầu khi mở màn hình này hoặc bật bổ sung trong Cài đặt Android.',
                    key: const Key('proto_call_screening_missing_hint'),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                TextField(
                  controller: _blacklistController,
                  decoration: const InputDecoration(
                    labelText: 'Danh sách đen thử nghiệm (phân cách dấu phẩy)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: _saveConfig,
                        child: const Text('Lưu danh sách chặn'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _clearLogs,
                      child: const Text('Xóa log'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Log cuộc gọi đã sàng lọc (${_logs.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                for (final log in _logs)
                  Card(
                    child: ListTile(
                      title: Text('${log['rawNumber']} (${log['action']})'),
                      subtitle: Text(
                        'Chuẩn hóa: ${log['normalizedNumber']} | ${log['reason']}\n'
                        'Độ trễ: ${log['latencyMs']} ms',
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _ProtoStatusChip extends StatelessWidget {
  const _ProtoStatusChip({
    required this.label,
    required this.ok,
    this.unavailable = false,
  });

  final String label;
  final bool ok;
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = unavailable
        ? (isDark ? const Color(0xFF232D40) : AppTheme.muted)
        : ok
        ? (isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF))
        : (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface);
    final fg = unavailable
        ? Theme.of(context).colorScheme.onSurfaceVariant
        : ok
        ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid)
        : (isDark ? const Color(0xFFFCA5A5) : AppTheme.error);
    final statusText = unavailable
        ? '$label: Không hỗ trợ'
        : ok
        ? '$label: OK'
        : '$label: Chưa cấp';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        statusText,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}
