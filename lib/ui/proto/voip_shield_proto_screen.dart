import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class VoipShieldProtoScreen extends StatefulWidget {
  const VoipShieldProtoScreen({super.key});

  @override
  State<VoipShieldProtoScreen> createState() => _VoipShieldProtoScreenState();
}

class _VoipShieldProtoScreenState extends State<VoipShieldProtoScreen> {
  static const _channel = MethodChannel('scamshield/voip_shield');

  final _apiBaseController = TextEditingController(
    text: 'http://10.0.2.2:8090',
  );

  bool _autoSyncEnabled = true;
  bool _phoneStateGranted = false;
  bool _callLogGranted = false;
  bool _audioGranted = false;
  bool _notifGranted = false;
  String _recordingTreeUri = '';
  String _lastScanStatus = '';
  String? _playingKey;
  bool _loading = true;
  List<Map<String, dynamic>> _callHistory = const [];
  List<Map<String, dynamic>> _transcripts = const [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _channel.invokeMethod<void>('stopAudio');
    _apiBaseController.dispose();
    super.dispose();
  }

  Future<void> _togglePlayback(Map<String, dynamic> transcript) async {
    final uri = (transcript['audioUri'] as String?) ?? '';
    final filename = (transcript['filename'] as String?) ?? '';
    final key = uri.isNotEmpty ? uri : filename;
    if (_playingKey == key) {
      await _channel.invokeMethod('stopAudio');
      if (mounted) setState(() => _playingKey = null);
      return;
    }
    final ok = await _channel.invokeMethod<bool>('playAudio', {
      'audioUri': uri,
      'filename': filename,
    });
    if (!mounted) return;
    if (ok == true) {
      setState(() => _playingKey = key);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không phát được file ghi âm: $filename')),
      );
    }
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final status = Map<String, dynamic>.from(
        (await _channel.invokeMethod<Map<Object?, Object?>>('getStatus')) ?? {},
      );
      final rawHistory = status['callHistory'] as List<Object?>? ?? const [];
      final rawTranscripts =
          status['transcripts'] as List<Object?>? ?? const [];
      if (!mounted) return;
      setState(() {
        _autoSyncEnabled = status['autoSyncEnabled'] == true;
        _apiBaseController.text =
            (status['apiBaseUrl'] as String?) ?? 'http://10.0.2.2:8090';
        _recordingTreeUri = (status['recordingTreeUri'] as String?) ?? '';
        _lastScanStatus = (status['lastScanStatus'] as String?) ?? '';
        final activeUri = status['playingUri'] as String?;
        if (activeUri == null || activeUri.isEmpty) {
          _playingKey = null;
        }
        _phoneStateGranted = status['phoneStatePermissionGranted'] == true;
        _callLogGranted = status['callLogPermissionGranted'] == true;
        _audioGranted = status['audioPermissionGranted'] == true;
        _notifGranted = status['notificationPermissionGranted'] == true;
        _callHistory = rawHistory
            .whereType<Map<Object?, Object?>>()
            .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
        _transcripts = rawTranscripts
            .whereType<Map<Object?, Object?>>()
            .map((e) => e.map((k, v) => MapEntry(k.toString(), v)))
            .toList();
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveConfig() async {
    await _channel.invokeMethod('saveConfig', {
      'autoSyncEnabled': _autoSyncEnabled,
      'apiBaseUrl': _apiBaseController.text.trim(),
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đã lưu cấu hình hậu kiểm cuộc gọi.')),
    );
    await _refresh();
  }

  Future<void> _requestPermissions() async {
    await _channel.invokeMethod('requestPostCallPermissions');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await _refresh();
  }

  Future<void> _pickFolder() async {
    await _channel.invokeMethod('pickRecordingFolder');
    await _refresh();
  }

  Future<void> _scanLatestNow() async {
    await _channel.invokeMethod('scanLatestNow');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Đang quét & phân tích file ghi âm mới nhất...'),
      ),
    );
    await Future<void>.delayed(const Duration(seconds: 3));
    await _refresh();
  }

  String _formatTimestamp(Object? rawMs) {
    final ms = (rawMs as num?)?.toInt();
    if (ms == null || ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)} ${two(dt.day)}/${two(dt.month)}';
  }

  String _readableFolderLabel() {
    if (_recordingTreeUri.isEmpty) return 'Tự động (MediaStore)';
    final decoded = Uri.decodeFull(_recordingTreeUri);
    final idx = decoded.lastIndexOf(':');
    return idx >= 0 ? decoded.substring(idx + 1) : decoded;
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Hậu kiểm ghi âm cuộc gọi'),
          actions: [
            IconButton(icon: const Icon(Icons.refresh), onPressed: _refresh),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: 'Lịch sử cuộc gọi (${_callHistory.length})'),
              Tab(text: 'Lời thoại & AI (${_transcripts.length})'),
            ],
          ),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Tự động phân tích sau khi cúp máy',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Tự đồng bộ cuộc gọi thật, không cần bấm nút tay.',
                        ),
                        value: _autoSyncEnabled,
                        onChanged: (value) {
                          setState(() => _autoSyncEnabled = value);
                          _saveConfig();
                        },
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          Chip(
                            label: Text(
                              'Phone: ${_phoneStateGranted ? "OK" : "Thiếu"}',
                            ),
                          ),
                          Chip(
                            label: Text(
                              'CallLog: ${_callLogGranted ? "OK" : "Thiếu"}',
                            ),
                          ),
                          Chip(
                            label: Text(
                              'Audio: ${_audioGranted ? "OK" : "Thiếu"}',
                            ),
                          ),
                          Chip(
                            label: Text(
                              'Notif: ${_notifGranted ? "OK" : "Thiếu"}',
                            ),
                          ),
                          Chip(
                            label: Text('Nguồn: ${_readableFolderLabel()}'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonal(
                              onPressed: _requestPermissions,
                              child: const Text('Xin quyền Gọi + Audio'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _pickFolder,
                              child: const Text('Chọn thư mục (dự phòng)'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _apiBaseController,
                              decoration: const InputDecoration(
                                labelText: 'URL máy chủ STT/AI (cổng 8090)',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: _saveConfig,
                            child: const Text('Lưu'),
                          ),
                        ],
                      ),
                      if (_lastScanStatus.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Trạng thái: $_lastScanStatus',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : TabBarView(
                      children: [_buildHistoryTab(), _buildTranscriptsTab()],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryTab() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Chỉ ghi 3 mốc: RINGING / ANSWERED / ENDED',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            TextButton(
              onPressed: () async {
                await _channel.invokeMethod('clearCallHistory');
                await _refresh();
              },
              child: const Text('Xóa lịch sử'),
            ),
          ],
        ),
        if (_callHistory.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: Text('Chưa có cuộc gọi nào được ghi nhận.')),
          ),
        for (final item in _callHistory)
          Card(
            child: ListTile(
              title: Text('[${item['state']}] ${item['number']}'),
              subtitle: Text(
                'Thời điểm: ${_formatTimestamp(item['timestampMs'])} | Thời lượng: ${item['durationSec']}s',
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTranscriptsTab() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            OutlinedButton.icon(
              onPressed: _scanLatestNow,
              icon: const Icon(Icons.manage_search, size: 18),
              label: const Text('Quét file mới nhất'),
            ),
            TextButton(
              onPressed: () async {
                await _channel.invokeMethod('clearTranscripts');
                await _refresh();
              },
              child: const Text('Xóa lời thoại'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (_transcripts.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'Chưa có bản ghi âm nào được phân tích. Kết thúc một cuộc gọi có bật ghi âm của máy để hệ thống tự xử lý.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        for (final t in _transcripts)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '[${t['verdict']}] ${t['callNumber']} (Tier ${t['tierExecuted']})',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'File: ${t['filename']} | ${_formatTimestamp(t['timestampMs'])} | STT ${(t['sttLatencyMs'] as num?)?.toInt() ?? 0}ms | AI ${(t['aiLatencyMs'] as num?)?.toInt() ?? 0}ms',
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Lời thoại: "${(t['transcript'] as String? ?? '').isEmpty ? '(Không có lời nói)' : t['transcript']}"',
                  ),
                  const SizedBox(height: 6),
                  Text('Nhận định: ${t['summary'] ?? ''}'),
                  if ((t['evidence'] as List<Object?>? ?? const []).isNotEmpty)
                    Text('Dấu hiệu: ${(t['evidence'] as List).join(', ')}'),
                  const SizedBox(height: 8),
                  Builder(
                    builder: (_) {
                      final uri = (t['audioUri'] as String?) ?? '';
                      final filename = (t['filename'] as String?) ?? '';
                      final key = uri.isNotEmpty ? uri : filename;
                      final isPlaying = _playingKey == key && key.isNotEmpty;
                      return OutlinedButton.icon(
                        onPressed: () => _togglePlayback(t),
                        icon: Icon(
                          isPlaying ? Icons.stop_circle_outlined : Icons.play_arrow,
                          size: 18,
                        ),
                        label: Text(
                          isPlaying ? 'Dừng phát bản ghi' : 'Nghe bản ghi gốc',
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
