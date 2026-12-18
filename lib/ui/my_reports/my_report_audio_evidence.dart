import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../data/models/api_exception.dart';
import '../../data/services/audio_recording_service.dart';
import '../../data/services/my_reports_api_service.dart';
import '../call_analysis/call_ai_analysis_card.dart';
import '../call_analysis/call_analysis_channel.dart';
import '../call_analysis/call_analysis_models.dart';
import '../call_analysis/call_audio_recording_card.dart';

class MyReportAudioEvidence extends StatefulWidget {
  const MyReportAudioEvidence({
    super.key,
    required this.reportId,
    required this.accessToken,
    this.embedded = false,
  });

  final int reportId;
  final String accessToken;
  final bool embedded;

  @override
  State<MyReportAudioEvidence> createState() => _MyReportAudioEvidenceState();
}

class _MyReportAudioEvidenceState extends State<MyReportAudioEvidence> {
  late final _service = MyReportsApiService(
    resolveToken: context.read<AuthState?>()?.resolveAccessToken,
  );
  late var _metadata = _fetch();
  late var _recording = _fetchRecording(_metadata);

  @override
  void dispose() {
    _service.close();
    super.dispose();
  }

  Future<Map<String, dynamic>> _fetch({bool playback = false}) =>
      _service.fetchAudioEvidence(
        context.read<AuthState?>()?.session?.accessToken ?? widget.accessToken,
        widget.reportId,
        playback: playback,
      );

  Future<Uri> _playbackUrl() async {
    final data = await _fetch(playback: true);
    final playback = data['playback'];
    final url = playback is Map ? playback['playbackUrl'] : null;
    final uri = url is String ? Uri.tryParse(url) : null;
    if (uri == null || !uri.isScheme('https') || uri.host.isEmpty) {
      throw const ApiException(
        'Chưa lấy được đường dẫn phát. Vui lòng thử lại.',
      );
    }
    return uri;
  }

  Future<Map<String, dynamic>?> _fetchRecording(
    Future<Map<String, dynamic>> metadata,
  ) async {
    final auth = context.read<AuthState?>();
    final token = auth?.session?.accessToken ?? widget.accessToken;
    try {
      final data = await metadata;
      final id = _text(data['recordingId']);
      if (!mounted || id == null) return null;
      return await AudioRecordingService(
        resolveToken: auth?.resolveAccessToken,
      ).getRecording(token, recordingId: id, clientRecordingId: '');
    } on Exception {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _metadata,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator(
            semanticsLabel: 'Đang tải thông tin bản ghi âm',
          );
        }
        final data = snapshot.data;
        if (data == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Không tải được thông tin bản ghi âm.'),
              TextButton(
                onPressed: () => setState(() {
                  _metadata = _fetch();
                  _recording = _fetchRecording(_metadata);
                }),
                child: const Text('Thử lại'),
              ),
            ],
          );
        }
        return FutureBuilder<Map<String, dynamic>?>(
          future: _recording,
          builder: (context, recording) => _buildEvidence(data, recording),
        );
      },
    );
  }

  Widget _buildEvidence(
    Map<String, dynamic> data,
    AsyncSnapshot<Map<String, dynamic>?> recording,
  ) {
    final details = recording.data;
    final scamType = _text(data['scamType']);
    final summary = _text(data['summary']);
    final verdict = _text(data['verdict']);
    final score = data['riskScore'];
    final validScore =
        score is num && score.isFinite && score >= 0 && score <= 100;
    final transcript =
        _text(data['transcript']) ?? _text(details?['transcript']);
    final record = AnalyzedCallItem.fromMap({
      'id': 'report-audio-${widget.reportId}',
      'durationSec': data['durationSeconds'],
      'filename': 'Bản ghi âm báo cáo',
      'riskScore': validScore ? score : double.nan,
      'verdict': verdict,
      'scamType': scamType,
      'summary': summary,
      'tierExecuted': data['tierExecuted'] ?? details?['tierExecuted'],
      'evidence': data['evidence'] ?? details?['evidence'],
      'transcript': transcript,
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CallAudioRecordingCard(
          record: record,
          gateway: const MethodChannelCallAnalysisGateway(),
          resolveAudioUri: _playbackUrl,
          showTranscript: transcript != null,
          embedded: widget.embedded,
        ),
        if (transcript == null &&
            recording.connectionState == ConnectionState.done)
          TextButton.icon(
            onPressed: () =>
                setState(() => _recording = _fetchRecording(_metadata)),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Chưa có lời thoại. Kiểm tra lại'),
          ),
        if (scamType != null ||
            summary != null ||
            validScore ||
            verdict != null ||
            record.evidence.isNotEmpty) ...[
          const SizedBox(height: 12),
          CallAiAnalysisCard(
            record: record,
            showEmptySummary: false,
            showDisclaimer: true,
          ),
        ],
      ],
    );
  }

  String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
}
