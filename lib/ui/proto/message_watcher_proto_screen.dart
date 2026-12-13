import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/android_permissions.dart';
import '../../core/theme/app_theme.dart';

class MessageWatcherProtoScreen extends StatefulWidget {
  const MessageWatcherProtoScreen({super.key, this.permissionGateway});

  final AndroidPermissionGateway? permissionGateway;

  @override
  State<MessageWatcherProtoScreen> createState() =>
      _MessageWatcherProtoScreenState();
}

class _MessageWatcherProtoScreenState extends State<MessageWatcherProtoScreen>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('scamshield/message_watcher');

  final _apiBaseController = TextEditingController();
  final _prefixesController = TextEditingController();
  final _whitelistController = TextEditingController();

  late AndroidPermissionController _permissionController;
  AndroidPermissionController? _ownedPermissionController;
  bool _didAutoRequestOnEntry = false;

  bool _enabled = true;
  bool _smsGranted = false;
  bool _notifGranted = false;
  bool _listenerEnabled = false;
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
    await _permissionController.ensureMessageWatcherPermissions();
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
    _apiBaseController.dispose();
    _prefixesController.dispose();
    _whitelistController.dispose();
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
        _apiBaseController.text =
            (status['apiBaseUrl'] as String?) ?? 'http://10.0.2.2:8080/api';
        final prefixes = (status['smsPrefixes'] as List<Object?>? ?? const [])
            .map((e) => e.toString())
            .toList();
        final whitelist =
            (status['zaloWhitelist'] as List<Object?>? ?? const [])
                .map((e) => e.toString())
                .toList();
        _prefixesController.text = prefixes.join(', ');
        _whitelistController.text = whitelist.join(', ');
        _smsGranted = status['smsPermissionGranted'] == true;
        _notifGranted = status['notificationPermissionGranted'] == true;
        _listenerEnabled = status['notificationListenerEnabled'] == true;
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
            content: Text('Không đọc được trạng thái bộ theo dõi tin nhắn.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveConfig() async {
    final prefixes = _prefixesController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final whitelist = _whitelistController.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    await _channel.invokeMethod('saveConfig', {
      'enabled': _enabled,
      'apiBaseUrl': _apiBaseController.text.trim(),
      'smsPrefixes': prefixes,
      'zaloWhitelist': whitelist,
    });
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Đã lưu cấu hình watcher.')));
    await _refresh();
  }

  Future<void> _simulateZalo(String sender, String body) async {
    await _channel.invokeMethod('simulateIncoming', {
      'source': 'ZALO',
      'sender': sender,
      'body': body,
      'isGroupSummary': false,
    });
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await _refresh();
  }

  Future<void> _clearLogs() async {
    await _channel.invokeMethod('clearLogs');
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final permSnapshot = _permissionController.snapshot;
    final usePermSnapshot = permSnapshot != null && permSnapshot.supported;
    final smsOk = usePermSnapshot ? permSnapshot.sms.isGranted : _smsGranted;
    final notifOk = usePermSnapshot
        ? permSnapshot.notifications.isGranted
        : _notifGranted;
    final listenerOk = usePermSnapshot
        ? permSnapshot.notificationListener.isGranted
        : _listenerEnabled;
    final missingLabels = [
      if (!smsOk) 'Tin nhắn SMS',
      if (!notifOk) 'Thông báo',
      if (!listenerOk) 'Truy cập thông báo',
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Proto P1: SMS & Zalo Watcher'),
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
                  title: const Text('Bật Watcher chạy nền'),
                  value: _enabled,
                  onChanged: (value) => setState(() => _enabled = value),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _ProtoStatusChip(label: 'SMS', ok: smsOk),
                    _ProtoStatusChip(label: 'Thông báo', ok: notifOk),
                    _ProtoStatusChip(label: 'Listener', ok: listenerOk),
                  ],
                ),
                if (missingLabels.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Thiếu quyền: ${missingLabels.join(', ')}. Hệ thống tự động yêu cầu khi mở màn hình này hoặc bật bổ sung trong Cài đặt Android.',
                    key: const Key('proto_watcher_missing_hint'),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                TextField(
                  controller: _apiBaseController,
                  decoration: const InputDecoration(
                    labelText: 'API Base URL',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _prefixesController,
                  decoration: const InputDecoration(
                    labelText: 'Đầu số SMS theo dõi (phân cách bằng dấu phẩy)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _whitelistController,
                  decoration: const InputDecoration(
                    labelText: 'Zalo Whitelist (bỏ qua, phân cách dấu phẩy)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _saveConfig,
                  child: const Text('Lưu cấu hình'),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Giả lập nhanh Zalo',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => _simulateZalo(
                        'Nguoi la Zalo',
                        'Chuc mung ban trung thuong, truy cap http://bit.ly/fake',
                      ),
                      child: const Text('Zalo Scam URL'),
                    ),
                    OutlinedButton(
                      onPressed: () =>
                          _simulateZalo('Nguoi la Zalo', 'Bạn có tin nhắn mới'),
                      child: const Text('Zalo ẩn nội dung'),
                    ),
                    OutlinedButton(
                      onPressed: _clearLogs,
                      child: const Text('Xóa log'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  'Log gần nhất (${_logs.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                for (final log in _logs)
                  Card(
                    child: ListTile(
                      title: Text(
                        '[${log['source']}] ${log['sender']} (${log['action']})',
                      ),
                      subtitle: Text(
                        'Verdict: ${log['verdict'] ?? '-'} | ${log['detail'] ?? ''}\n'
                        'Local: ${log['localLatencyMs']} ms | ${log['bodyPreview']}',
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _ProtoStatusChip extends StatelessWidget {
  const _ProtoStatusChip({required this.label, required this.ok});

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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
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
