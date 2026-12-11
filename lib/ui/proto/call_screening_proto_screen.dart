import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class CallScreeningProtoScreen extends StatefulWidget {
  const CallScreeningProtoScreen({super.key});

  @override
  State<CallScreeningProtoScreen> createState() =>
      _CallScreeningProtoScreenState();
}

class _CallScreeningProtoScreenState extends State<CallScreeningProtoScreen> {
  static const _channel = MethodChannel('scamshield/call_screening');

  final _blacklistController = TextEditingController();

  bool _enabled = true;
  bool _roleHeld = false;
  bool _notifGranted = false;
  bool _loading = true;
  List<Map<String, dynamic>> _logs = const [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _blacklistController.dispose();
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
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Lỗi đọc trạng thái sàng lọc cuộc gọi: $error')),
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
    await _channel.invokeMethod('saveConfig', {
      'enabled': _enabled,
      'blacklist': blacklist,
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã lưu danh sách chặn cuộc gọi.')),
    );
    await _refresh();
  }

  Future<void> _requestRole() async {
    await _channel.invokeMethod('requestCallScreeningRole');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await _refresh();
  }

  Future<void> _requestNotif() async {
    await _channel.invokeMethod('requestNotificationPermission');
    await Future<void>.delayed(const Duration(milliseconds: 500));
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
        title: const Text('Proto P2: Call Screening'),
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
                  title: const Text('Bật chặn cuộc gọi trước khi đổ chuông'),
                  value: _enabled,
                  onChanged: (value) => setState(() => _enabled = value),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(
                      label: Text(
                        'Call Screening Role: ${_roleHeld ? "OK" : "Chưa cấp"}',
                      ),
                    ),
                    Chip(
                      label: Text(
                        'Notif: ${_notifGranted ? "OK" : "Chưa cấp"}',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _requestRole,
                        child: const Text('Xin quyền Call Screening'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _requestNotif,
                        child: const Text('Xin quyền Thông báo'),
                      ),
                    ),
                  ],
                ),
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
