import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class VoipShieldProtoScreen extends StatefulWidget {
  const VoipShieldProtoScreen({super.key});

  @override
  State<VoipShieldProtoScreen> createState() => _VoipShieldProtoScreenState();
}

class _VoipShieldProtoScreenState extends State<VoipShieldProtoScreen> {
  static const _channel = MethodChannel('scamshield/voip_shield');

  final _wsUrlController = TextEditingController(
    text: 'ws://10.0.2.2:8090/ws/voice-stream',
  );

  bool _connected = false;
  bool _overlayGranted = false;
  bool _overlayShowing = false;
  int _lastRenderLatencyMs = -1;
  List<Map<String, dynamic>> _events = const [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _wsUrlController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final status = Map<String, dynamic>.from(
      (await _channel.invokeMethod<Map<Object?, Object?>>('getStatus')) ?? {},
    );
    final rawEvents = status['events'] as List<Object?>? ?? const [];
    if (!mounted) return;
    setState(() {
      _connected = status['connected'] == true;
      _overlayGranted = status['overlayPermissionGranted'] == true;
      _overlayShowing = status['overlayShowing'] == true;
      _lastRenderLatencyMs =
          (status['lastRenderLatencyMs'] as num?)?.toInt() ?? -1;
      _events = rawEvents
          .whereType<Map<Object?, Object?>>()
          .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
          .toList();
    });
  }

  Future<void> _startSession() async {
    await _channel.invokeMethod('startSession', {
      'wsUrl': _wsUrlController.text.trim(),
    });
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await _refresh();
  }

  Future<void> _sendUtterance(String text) async {
    await _channel.invokeMethod('sendUtterance', {
      'text': text,
      'tsSeconds': 2.5,
    });
    await Future<void>.delayed(const Duration(milliseconds: 800));
    await _refresh();
  }

  Future<void> _stopSession() async {
    await _channel.invokeMethod('stopSession');
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Proto P4: VoIP Red Alert'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _refresh),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Chip(label: Text('WS: ${_connected ? "Đang kết nối" : "Ngắt"}')),
              Chip(
                label: Text(
                  'Overlay quyền: ${_overlayGranted ? "OK" : "Chưa cấp"}',
                ),
              ),
              Chip(
                label: Text(
                  'Overlay hiển thị: ${_overlayShowing ? "ĐANG HIỆN" : "Ẩn"}',
                ),
              ),
              if (_lastRenderLatencyMs >= 0)
                Chip(label: Text('Render: $_lastRenderLatencyMs ms')),
            ],
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => _channel.invokeMethod('openOverlaySettings'),
            child: const Text('Cấp quyền hiển thị trên ứng dụng khác'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _wsUrlController,
            decoration: const InputDecoration(
              labelText: 'P3 Voice Gateway WebSocket URL',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: _startSession,
                  child: const Text('Bắt đầu phiên gọi'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _stopSession,
                child: const Text('Kết thúc'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            'Phát luồng thoại thử nghiệm tới P3',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                onPressed: () => _sendUtterance(
                  'Tôi gọi từ công an điều tra rửa tiền, anh phải chuyển tiền xác minh vào tài khoản tạm giữ và đọc mã OTP ngay.',
                ),
                child: const Text('Phát kịch bản giả danh công an'),
              ),
              OutlinedButton(
                onPressed: () => _sendUtterance(
                  'Alo anh ơi, khoảng ba giờ chiều em giao đơn sách tới cổng chung cư nhé.',
                ),
                child: const Text('Phát cuộc gọi thường'),
              ),
              OutlinedButton(
                onPressed: () async {
                  await _channel.invokeMethod('dismissOverlay');
                  await _refresh();
                },
                child: const Text('Ẩn cảnh báo đỏ'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Sự kiện WebSocket (${_events.length})',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          for (final e in _events)
            Card(
              child: ListTile(
                title: Text('[${e['type']}] ${e['verdict']}'),
                subtitle: Text(
                  '${e['reason'] ?? ''}\nTier-1: ${e['tier1LatencyMs']} ms | Bằng chứng: ${e['evidence']}',
                ),
              ),
            ),
        ],
      ),
    );
  }
}
