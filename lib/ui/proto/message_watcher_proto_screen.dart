import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class MessageWatcherProtoScreen extends StatefulWidget {
  const MessageWatcherProtoScreen({super.key});

  @override
  State<MessageWatcherProtoScreen> createState() =>
      _MessageWatcherProtoScreenState();
}

class _MessageWatcherProtoScreenState extends State<MessageWatcherProtoScreen> {
  static const _channel = MethodChannel('scamshield/message_watcher');

  final _apiBaseController = TextEditingController();
  final _prefixesController = TextEditingController();
  final _whitelistController = TextEditingController();

  bool _enabled = true;
  bool _smsGranted = false;
  bool _notifGranted = false;
  bool _listenerEnabled = false;
  bool _loading = true;
  List<Map<String, dynamic>> _logs = const [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _apiBaseController.dispose();
    _prefixesController.dispose();
    _whitelistController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final status = Map<String, dynamic>.from(
        (await _channel.invokeMethod<Map<Object?, Object?>>('getStatus')) ?? {},
      );
      final rawLogs =
          (await _channel.invokeMethod<List<Object?>>('getLogs')) ?? const [];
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
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi đọc trạng thái watcher: $error')),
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

  Future<void> _requestRuntimePermissions() async {
    await _channel.invokeMethod('requestRuntimePermissions');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await _refresh();
  }

  Future<void> _openListenerSettings() async {
    await _channel.invokeMethod('openNotificationListenerSettings');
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Proto P1: SMS & Zalo Watcher'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _refresh),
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
                    Chip(
                      label: Text('SMS: ${_smsGranted ? "OK" : "Chưa cấp"}'),
                    ),
                    Chip(
                      label: Text(
                        'Notif: ${_notifGranted ? "OK" : "Chưa cấp"}',
                      ),
                    ),
                    Chip(
                      label: Text(
                        'Listener: ${_listenerEnabled ? "OK" : "Chưa bật"}',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _requestRuntimePermissions,
                        child: const Text('Xin quyền SMS + Notif'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _openListenerSettings,
                        child: const Text('Mở Notification Access'),
                      ),
                    ),
                  ],
                ),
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
