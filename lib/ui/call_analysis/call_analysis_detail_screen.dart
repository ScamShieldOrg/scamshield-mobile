import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/api_exception.dart';
import '../../data/services/audio_recording_service.dart';
import '../report/report_screen.dart';
import 'call_ai_analysis_card.dart';
import 'call_analysis_channel.dart';
import 'call_audio_recording_card.dart';
import 'call_analysis_models.dart';

class CallAnalysisDetailScreen extends StatefulWidget {
  const CallAnalysisDetailScreen({
    super.key,
    required this.initialRecord,
    required this.gateway,
    this.initialBlacklisted = false,
    this.initialCallScreeningRoleHeld = false,
    this.accessToken,
    this.onSignOut,
    this.onLightModeChanged,
  });

  final AnalyzedCallItem initialRecord;
  final CallAnalysisGateway gateway;
  final bool initialBlacklisted;
  final bool initialCallScreeningRoleHeld;
  final String? accessToken;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  State<CallAnalysisDetailScreen> createState() =>
      _CallAnalysisDetailScreenState();
}

class _CallAnalysisDetailScreenState extends State<CallAnalysisDetailScreen>
    with WidgetsBindingObserver {
  late AnalyzedCallItem _record;
  late bool _isBlacklisted;
  late bool _callScreeningRoleHeld;
  bool _retrying = false;
  bool _openingReport = false;

  StreamSubscription<String>? _eventSub;
  Timer? _analyzingPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _record = widget.initialRecord;
    _isBlacklisted = widget.initialBlacklisted;
    _callScreeningRoleHeld = widget.initialCallScreeningRoleHeld;
    _reloadRecord();
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'records_changed') {
        _reloadRecord();
      }
    });
    _ensureAnalyzingPoll();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reloadRecord();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _eventSub?.cancel();
    _analyzingPollTimer?.cancel();
    super.dispose();
  }

  void _ensureAnalyzingPoll() {
    _analyzingPollTimer?.cancel();
    if (_record.isAnalyzing) {
      _analyzingPollTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _reloadRecord(),
      );
    }
  }

  Future<void> _reloadRecord() async {
    try {
      final snapshot = await widget.gateway.getStatus();
      if (!mounted) return;
      final match = snapshot.analyzedCalls
          .where((item) => item.id == _record.id)
          .firstOrNull;
      setState(() {
        if (match != null) {
          _record = match;
        }
        _isBlacklisted = snapshot.isNumberBlacklisted(_record.callNumber);
        _callScreeningRoleHeld = snapshot.callScreeningRoleHeld;
        _retrying = false;
      });
      _ensureAnalyzingPoll();
    } catch (_) {
      if (mounted) setState(() => _retrying = false);
    }
  }

  Future<void> _retryAnalysis() async {
    setState(() => _retrying = true);
    await widget.gateway.retryAnalysis(_record.id);
    await _reloadRecord();
  }

  Future<void> _requestCallScreeningRole() async {
    final granted = await widget.gateway.requestCallScreeningRole();
    if (!mounted) return;
    setState(() => _callScreeningRoleHeld = granted);
    await _reloadRecord();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            granted
                ? 'Đã bật quyền chặn cuộc gọi tự động.'
                : 'Chưa cấp quyền chặn cuộc gọi (Call Screening). Tính năng chặn hiện chưa hoạt động.',
          ),
        ),
      );
  }

  Future<void> _toggleBlacklist() async {
    if (!_isBlacklisted && !_callScreeningRoleHeld) {
      final granted = await widget.gateway.requestCallScreeningRole();
      if (!mounted) return;
      setState(() => _callScreeningRoleHeld = granted);
      if (!granted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Cần cấp quyền chặn cuộc gọi (Call Screening) để bật chặn tự động.',
              ),
            ),
          );
        return;
      }
    }

    final added = await widget.gateway.toggleBlacklistNumber(
      _record.callNumber,
    );
    if (!mounted) return;
    setState(() => _isBlacklisted = added);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            added
                ? (_callScreeningRoleHeld
                      ? 'Đã bật chặn tự động cho ${_record.formattedPhoneNumber}.'
                      : 'Đã lưu ${_record.formattedPhoneNumber} vào danh sách chặn (chưa kích hoạt chặn tự động).')
                : 'Đã bỏ chặn ${_record.formattedPhoneNumber}.',
          ),
        ),
      );
  }

  Future<void> _copyTranscript() async {
    final text = _record.transcript.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Đã sao chép lời thoại vào bộ nhớ tạm.')),
      );
  }

  Future<void> _openReportScreen() async {
    if (_openingReport) return;
    final auth = context.read<AuthState?>();
    final token = auth?.session?.accessToken ?? widget.accessToken;
    if (token == null || token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng đăng nhập lại để gửi báo cáo số lừa đảo.'),
        ),
      );
      return;
    }
    final record = _record;
    final gateway = widget.gateway;
    final service = AudioRecordingService(
      resolveToken: auth?.resolveAccessToken,
    );
    setState(() => _openingReport = true);
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ReportScreen(
            accessToken: token,
            initialPhoneNumber: record.normalizedDigits.isNotEmpty
                ? record.normalizedDigits
                : record.callNumber,
            loadCallEvidence: (token) async {
              final data = await service.getRecording(
                token,
                recordingId: record.serverRecordingId.trim(),
                clientRecordingId: record.clientRecordingId.trim(),
              );
              final id = data['recordingId'];
              if (id is! String || id.isEmpty) {
                throw const ApiException(
                  'Bản ghi âm thiếu mã nhận diện trên máy chủ.',
                );
              }
              final serverRecord = AnalyzedCallItem.fromMap({
                ...data,
                'id': id,
                'serverRecordingId': id,
                'callNumber': data['callerNumber'] ?? record.callNumber,
                'direction': data['callDirection'],
                'durationSec': data['durationSeconds'],
                'filename': data['originalFilename'],
                'riskScore': data['riskScore'] ?? double.nan,
              });
              return (
                recording: serverRecord,
                gateway: gateway,
                resolveAudioUri: data['status'] == 'READY'
                    ? () => service.playbackUrl(
                        auth?.session?.accessToken ?? token,
                        id,
                      )
                    : null,
              );
            },
            onSignOut: widget.onSignOut,
            onLightModeChanged: widget.onLightModeChanged,
          ),
        ),
      );
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Không thể chuẩn bị minh chứng. Vui lòng thử lại.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _openingReport = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF171F30) : Colors.white;
    final borderColor = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final secondaryInk = colors.onSurfaceVariant;

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        title: const Text(
          'Chi tiết cuộc gọi',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          children: [
            _buildHeaderIdentity(context, secondaryInk),
            const SizedBox(height: 18),
            _buildCallHistoryCard(
              context,
              cardColor: cardColor,
              borderColor: borderColor,
              secondaryInk: secondaryInk,
            ),
            if (_record.hasAudio) ...[
              const SizedBox(height: 14),
              CallAudioRecordingCard(
                key: ValueKey(_record.id),
                record: _record,
                gateway: widget.gateway,
              ),
            ],
            const SizedBox(height: 14),
            CallAiAnalysisCard(
              showDisclaimer: true,
              record: _record,
              onRetry: _retryAnalysis,
              retrying: _retrying,
            ),
            const SizedBox(height: 14),
            _buildQuickActionsCard(
              context,
              cardColor: cardColor,
              borderColor: borderColor,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderIdentity(BuildContext context, Color secondaryInk) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final avatarBg = _record.isScamRisk
        ? (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface)
        : (isDark ? const Color(0xFF22304A) : const Color(0xFFE7EDF7));
    final avatarFg = _record.isScamRisk
        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
        : (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid);

    return Column(
      children: [
        CircleAvatar(
          radius: 30,
          backgroundColor: avatarBg,
          foregroundColor: avatarFg,
          child: Icon(
            _record.isScamRisk ? Icons.gpp_bad_outlined : Icons.person_rounded,
            size: 32,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _record.formattedPhoneNumber,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 6),
        _DetailStatusPill(record: _record),
      ],
    );
  }

  Widget _buildCallHistoryCard(
    BuildContext context, {
    required Color cardColor,
    required Color borderColor,
    required Color secondaryInk,
  }) {
    final isOutgoing = _record.direction == CallDirection.outgoing;
    final timeRange = formatCallTimeRange(_record.answeredAt, _record.endedAt);

    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                const Text(
                  'Lịch sử cuộc gọi',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                Icon(
                  isOutgoing
                      ? Icons.call_made_rounded
                      : Icons.call_received_rounded,
                  size: 16,
                  color: secondaryInk,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: borderColor),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _record.directionLabel,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        formatCallDuration(_record.durationSec),
                        style: TextStyle(
                          fontSize: 14,
                          color: secondaryInk,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatCallDetailTimestamp(_record.answeredAt),
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (timeRange.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        timeRange,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: secondaryInk,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsCard(
    BuildContext context, {
    required Color cardColor,
    required Color borderColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dangerColor = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final hasTranscript = _record.transcript.trim().isNotEmpty;

    return Material(
      color: cardColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: borderColor),
      ),
      child: Column(
        children: [
          ListTile(
            key: const Key('action_report_scam'),
            leading: Icon(
              Icons.report_gmailerrorred_rounded,
              color: dangerColor,
            ),
            title: Text(
              'Báo cáo số lừa đảo',
              style: TextStyle(fontWeight: FontWeight.w600, color: dangerColor),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            onTap: _openingReport ? null : _openReportScreen,
          ),
          Divider(height: 1, indent: 54, color: borderColor),
          ListTile(
            key: const Key('action_toggle_blacklist'),
            leading: Icon(
              _isBlacklisted
                  ? Icons.block_rounded
                  : Icons.phone_disabled_rounded,
              color: _isBlacklisted
                  ? (_callScreeningRoleHeld
                        ? AppTheme.accentAmber
                        : Theme.of(context).colorScheme.onSurfaceVariant)
                  : Theme.of(context).colorScheme.onSurface,
            ),
            title: Text(
              _isBlacklisted
                  ? (_callScreeningRoleHeld
                        ? 'Đang chặn số này (bấm để bỏ chặn)'
                        : 'Đã lưu trong danh sách chặn (chưa kích hoạt)')
                  : 'Chặn số này',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _callScreeningRoleHeld
                  ? (_isBlacklisted
                        ? 'Cuộc gọi đến từ số này sẽ bị chặn tự động'
                        : 'Tự động chặn cuộc gọi đến từ số này')
                  : (_isBlacklisted
                        ? 'Chặn cuộc gọi đang tắt vì chưa cấp quyền Call Screening'
                        : 'Chặn cuộc gọi chưa kích hoạt, chạm để cấp quyền và chặn'),
              style: TextStyle(
                fontSize: 12.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            trailing: _isBlacklisted && !_callScreeningRoleHeld
                ? TextButton(
                    key: const Key('action_enable_call_screening_role'),
                    onPressed: _requestCallScreeningRole,
                    child: const Text('Bật chặn'),
                  )
                : null,
            onTap: _toggleBlacklist,
          ),
          Divider(height: 1, indent: 54, color: borderColor),
          ListTile(
            key: const Key('action_copy_transcript'),
            enabled: hasTranscript,
            leading: const Icon(Icons.copy_rounded),
            title: const Text(
              'Sao chép lời thoại',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            onTap: hasTranscript ? _copyTranscript : null,
          ),
        ],
      ),
    );
  }
}

class _DetailStatusPill extends StatelessWidget {
  const _DetailStatusPill({required this.record});

  final AnalyzedCallItem record;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final verified = AppTheme.verifiedColors(brightness);

    late final String label;
    late final Color bg;
    late final Color fg;

    if (record.isAnalyzing) {
      label = 'Đang phân tích';
      bg = isDark ? const Color(0xFF1F3250) : const Color(0xFFEAF3FF);
      fg = isDark ? const Color(0xFF9ACCFF) : AppTheme.blue;
    } else if (record.isFailed) {
      label = 'Lỗi phân tích';
      bg = isDark ? const Color(0xFF3E2A14) : const Color(0xFFFFFBEB);
      fg = isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309);
    } else if (record.verdict == CallVerdict.scamRisk) {
      label = 'Nguy cơ lừa đảo';
      bg = isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface;
      fg = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    } else if (record.verdict == CallVerdict.lowRisk) {
      label = 'Đã phân tích · An toàn';
      bg = verified.background;
      fg = verified.foreground;
    } else {
      label = 'Đã phân tích · Chưa rõ';
      bg = isDark ? const Color(0xFF232D40) : AppTheme.muted;
      fg = Theme.of(context).colorScheme.onSurfaceVariant;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
