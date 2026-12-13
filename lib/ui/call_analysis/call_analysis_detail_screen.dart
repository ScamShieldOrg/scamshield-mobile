import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../core/theme/app_theme.dart';
import '../report/report_screen.dart';
import '../shared/annotated_sensitive_text.dart';
import '../shared/tier2_analysis_model.dart';
import '../shared/tier2_analysis_panel.dart';
import 'call_analysis_channel.dart';
import 'call_analysis_models.dart';
import 'call_block_dialog.dart';

class CallAnalysisDetailScreen extends StatefulWidget {
  const CallAnalysisDetailScreen({
    super.key,
    required this.initialRecord,
    required this.gateway,
    this.initialBlacklisted = false,
    this.initialCallScreeningRoleAvailable = true,
    this.initialCallScreeningRoleHeld = false,
    this.initialCallRedirectionRoleAvailable = true,
    this.initialCallRedirectionRoleHeld = false,
    this.initialCallScreeningEnabled = true,
    this.initialContactsPermissionGranted = false,
    this.accessToken,
    this.onSignOut,
    this.onLightModeChanged,
  });

  final AnalyzedCallItem initialRecord;
  final CallAnalysisGateway gateway;
  final bool initialBlacklisted;
  final bool initialCallScreeningRoleAvailable;
  final bool initialCallScreeningRoleHeld;
  final bool initialCallRedirectionRoleAvailable;
  final bool initialCallRedirectionRoleHeld;
  final bool initialCallScreeningEnabled;
  final bool initialContactsPermissionGranted;
  final String? accessToken;
  final VoidCallback? onSignOut;
  final ValueChanged<bool>? onLightModeChanged;

  @override
  State<CallAnalysisDetailScreen> createState() =>
      _CallAnalysisDetailScreenState();
}

class _CallAnalysisDetailScreenState extends State<CallAnalysisDetailScreen>
    with WidgetsBindingObserver {
  static const _speeds = [1.0, 1.5, 2.0];

  final _audioCardKey = GlobalKey();
  late AnalyzedCallItem _record;
  late bool _isBlacklisted;
  late bool _callScreeningRoleAvailable;
  late bool _callScreeningRoleHeld;
  late bool _callRedirectionRoleAvailable;
  late bool _callRedirectionRoleHeld;
  late bool _callScreeningEnabled;
  late bool _contactsPermissionGranted;
  AudioPlaybackState _playback = const AudioPlaybackState();
  bool _transcriptExpanded = false;
  AnnotatedTextSegment? _selectedTranscriptSegment;
  String? _selectedHighlightKey;
  bool _retrying = false;
  bool _updatingBlock = false;
  double? _scrubMs;
  double _selectedSpeed = 1.0;

  CallBlockState get _blockState => resolveCallBlockState(
    callNumber: _record.callNumber,
    isBlacklisted: _isBlacklisted,
    callScreeningRoleAvailable: _callScreeningRoleAvailable,
    callScreeningRoleHeld: _callScreeningRoleHeld,
    callScreeningEnabled: _callScreeningEnabled,
  );

  StreamSubscription<String>? _eventSub;
  Timer? _playbackTimer;
  Timer? _analyzingPollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _record = widget.initialRecord;
    _isBlacklisted = widget.initialBlacklisted;
    _callScreeningRoleAvailable = widget.initialCallScreeningRoleAvailable;
    _callScreeningRoleHeld = widget.initialCallScreeningRoleHeld;
    _callRedirectionRoleAvailable = widget.initialCallRedirectionRoleAvailable;
    _callRedirectionRoleHeld = widget.initialCallRedirectionRoleHeld;
    _callScreeningEnabled = widget.initialCallScreeningEnabled;
    _contactsPermissionGranted = widget.initialContactsPermissionGranted;
    _syncPlaybackState();
    _reloadRecord();
    _eventSub = widget.gateway.events.listen((event) {
      if (event == 'playback_changed') {
        _syncPlaybackState();
      } else if (event == 'records_changed') {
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
    _playbackTimer?.cancel();
    _analyzingPollTimer?.cancel();
    if (_playback.isActiveFor(_record.id)) {
      widget.gateway.stopAudio();
    }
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

  void _ensurePlaybackTimer() {
    _playbackTimer?.cancel();
    if (_playback.isActiveFor(_record.id) && _playback.isPlaying) {
      _playbackTimer = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _syncPlaybackState(),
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
        _callScreeningRoleAvailable = snapshot.callScreeningRoleAvailable;
        _callScreeningRoleHeld = snapshot.callScreeningRoleHeld;
        _callRedirectionRoleAvailable = snapshot.callRedirectionRoleAvailable;
        _callRedirectionRoleHeld = snapshot.callRedirectionRoleHeld;
        _callScreeningEnabled = snapshot.callScreeningEnabled;
        _contactsPermissionGranted = snapshot.contactsPermissionGranted;
        _playback = snapshot.playbackState;
        _retrying = false;
      });
      _ensureAnalyzingPoll();
      _ensurePlaybackTimer();
    } catch (_) {
      if (mounted) setState(() => _retrying = false);
    }
  }

  Future<void> _syncPlaybackState() async {
    try {
      final state = await widget.gateway.getPlaybackState();
      if (!mounted) return;
      setState(() {
        _playback = state;
        if (state.isActiveFor(_record.id) && state.speed > 0) {
          _selectedSpeed = state.speed;
        }
      });
      _ensurePlaybackTimer();
    } catch (_) {}
  }

  Future<void> _togglePlayPause() async {
    if (_playback.isActiveFor(_record.id)) {
      if (_playback.isPlaying) {
        final next = await widget.gateway.pauseAudio();
        if (!mounted) return;
        setState(() => _playback = next);
        _ensurePlaybackTimer();
        return;
      }
      if (_playback.isPaused) {
        final next = await widget.gateway.resumeAudio();
        if (!mounted) return;
        setState(() => _playback = next);
        _ensurePlaybackTimer();
        return;
      }
    }

    final next = await widget.gateway.playAudio(
      recordId: _record.id,
      audioUri: _record.audioUri,
      filename: _record.filename,
      speed: _selectedSpeed,
    );
    if (!mounted) return;
    setState(() => _playback = next);
    _ensurePlaybackTimer();
    if (!next.isActiveFor(_record.id) && !next.isPlaying) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Không phát được bản ghi âm gốc trên thiết bị.'),
        ),
      );
    }
  }

  Future<void> _cycleSpeed() async {
    final currentIdx = _speeds.indexWhere(
      (s) => (s - _selectedSpeed).abs() < 0.05,
    );
    final nextSpeed = _speeds[(currentIdx + 1) % _speeds.length];
    setState(() => _selectedSpeed = nextSpeed);
    final next = await widget.gateway.setAudioSpeed(nextSpeed);
    if (!mounted) return;
    setState(() => _playback = next);
  }

  Future<void> _retryAnalysis() async {
    setState(() => _retrying = true);
    await widget.gateway.retryAnalysis(_record.id);
    await _reloadRecord();
  }

  Future<void> _onBlockActionTap() async {
    if (_updatingBlock) return;
    switch (_blockState) {
      case CallBlockState.unavailableNumber:
        return;
      case CallBlockState.unsupportedDevice:
        if (_isBlacklisted) {
          await _unblockNumber();
        }
        return;
      case CallBlockState.blockedActive:
        await _unblockNumber();
        return;
      case CallBlockState.blockedPendingActivation:
      case CallBlockState.notBlockedReady:
      case CallBlockState.notBlockedNeedsRole:
        final confirmed = await showBlockNumberConfirmationDialog(
          context,
          formattedPhoneNumber: _record.formattedPhoneNumber,
        );
        if (!confirmed || !mounted) return;
        await _activateAndBlockNumber();
        return;
    }
  }

  Future<void> _activateAndBlockNumber() async {
    if (_updatingBlock) return;
    setState(() => _updatingBlock = true);
    try {
      if (!_callScreeningRoleHeld) {
        final granted = await widget.gateway.requestCallScreeningRole();
        if (!mounted) return;
        setState(() => _callScreeningRoleHeld = granted);
        if (!granted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: const Text(
                  'Cần cấp quyền chặn cuộc gọi (Call Screening) để bật chặn tự động.',
                ),
                action: SnackBarAction(
                  label: 'Mở cài đặt',
                  onPressed: _openCallScreeningSettings,
                ),
              ),
            );
          return;
        }
      }

      if (_callRedirectionRoleAvailable && !_callRedirectionRoleHeld) {
        final redirectionGranted = await widget.gateway
            .requestCallRedirectionRole();
        if (!mounted) return;
        setState(() => _callRedirectionRoleHeld = redirectionGranted);
      }

      final blocked = await widget.gateway.setNumberBlocked(
        _record.callNumber,
        blocked: true,
      );
      if (!mounted) return;
      if (blocked != true) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Không thể thêm số này vào danh sách chặn. Vui lòng thử lại.',
              ),
            ),
          );
        return;
      }
      setState(() {
        _isBlacklisted = true;
        _callScreeningEnabled = true;
      });
      if (!_contactsPermissionGranted) {
        try {
          final contactsGranted = await widget.gateway
              .requestContactsPermissionIfNeeded();
          if (mounted && contactsGranted) {
            setState(() => _contactsPermissionGranted = true);
          }
        } catch (_) {}
      }
      await _reloadRecord();
      if (!mounted) return;
      final missingOutgoingRole =
          _callRedirectionRoleAvailable && !_callRedirectionRoleHeld;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              missingOutgoingRole
                  ? 'Đã chặn cuộc gọi đến cho ${_record.formattedPhoneNumber}. Cấp quyền chuyển hướng cuộc gọi để chặn cả chiều đi.'
                  : _callRedirectionRoleAvailable
                  ? 'Đã bật chặn cuộc gọi đến và đi cho ${_record.formattedPhoneNumber}.'
                  : 'Đã bật chặn tự động cho ${_record.formattedPhoneNumber}.',
            ),
            action: missingOutgoingRole
                ? SnackBarAction(
                    label: 'Mở cài đặt',
                    onPressed: _openCallScreeningSettings,
                  )
                : null,
          ),
        );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể cập nhật trạng thái chặn cuộc gọi. Vui lòng thử lại.',
            ),
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _updatingBlock = false);
      }
    }
  }

  Future<void> _unblockNumber() async {
    if (_updatingBlock) return;
    setState(() => _updatingBlock = true);
    try {
      final result = await widget.gateway.setNumberBlocked(
        _record.callNumber,
        blocked: false,
      );
      if (!mounted) return;
      if (result != false) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Không thể bỏ chặn số này. Vui lòng thử lại.'),
            ),
          );
        return;
      }
      setState(() => _isBlacklisted = false);
      await _reloadRecord();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Đã bỏ chặn ${_record.formattedPhoneNumber}.'),
          ),
        );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Không thể bỏ chặn số này. Vui lòng thử lại.'),
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _updatingBlock = false);
      }
    }
  }

  Future<void> _openCallScreeningSettings() async {
    try {
      final opened = await widget.gateway.openCallScreeningSettings();
      if (!mounted || opened) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể mở cài đặt ứng dụng mặc định trên thiết bị này.',
            ),
          ),
        );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Không thể mở cài đặt ứng dụng mặc định trên thiết bị này.',
            ),
          ),
        );
    }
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

  void _openReportScreen() {
    final token =
        context.read<AuthState?>()?.session?.accessToken ?? widget.accessToken;
    if (token == null || token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vui lòng đăng nhập lại để gửi báo cáo số lừa đảo.'),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReportScreen(
          accessToken: token,
          initialPhoneNumber: _record.normalizedDigits.isNotEmpty
              ? _record.normalizedDigits
              : _record.callNumber,
          onSignOut: widget.onSignOut,
          onLightModeChanged: widget.onLightModeChanged,
        ),
      ),
    );
  }

  void _onSelectKeywordChip(SensitiveHighlight highlight) {
    final targetKey = highlight.phraseKey;
    final tier2 = _record.tier2Analysis;
    final isSafe = _record.verdict == CallVerdict.lowRisk;
    final turns = parseDialogueTurns(_record.transcript);
    AnnotatedTextSegment? matchedSegment;
    for (final turn in turns) {
      final segments = buildAnnotatedTextSegments(
        turn.text,
        sensitiveHighlights: tier2?.sensitiveHighlights ?? const [],
        fallbackKeywords: _record.evidence,
        isSafeVerdict: isSafe,
      );
      for (final seg in segments) {
        if (seg.isInteractive && seg.phraseKey == targetKey) {
          matchedSegment = seg;
          break;
        }
      }
      if (matchedSegment != null) break;
    }

    matchedSegment ??= AnnotatedTextSegment(
      id: 'chip-$targetKey',
      phraseKey: targetKey,
      text: highlight.phrase,
      kind: switch (highlight.severity) {
        HighlightSeverity.info => AnnotatedSegmentKind.tier2Info,
        HighlightSeverity.warning => AnnotatedSegmentKind.tier2Warning,
        HighlightSeverity.danger =>
          isSafe
              ? AnnotatedSegmentKind.tier2Info
              : AnnotatedSegmentKind.tier2Danger,
      },
      label: highlight.effectiveLabel,
      reason: highlight.effectiveReason,
    );

    setState(() {
      _transcriptExpanded = true;
      _selectedHighlightKey = targetKey;
      _selectedTranscriptSegment = matchedSegment;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final audioContext = _audioCardKey.currentContext;
      if (audioContext != null) {
        Scrollable.ensureVisible(
          audioContext,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          alignment: 0.08,
        );
      }
    });
  }

  void _onTapTranscriptSegment(AnnotatedTextSegment segment) {
    setState(() {
      final alreadySelected =
          _selectedHighlightKey == segment.phraseKey &&
          _selectedTranscriptSegment?.text == segment.text;
      if (alreadySelected) {
        _selectedHighlightKey = null;
        _selectedTranscriptSegment = null;
      } else {
        _selectedHighlightKey = segment.phraseKey;
        _selectedTranscriptSegment = segment;
      }
    });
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
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                KeyedSubtree(
                  key: _audioCardKey,
                  child: _buildAudioRecordingCard(
                    context,
                    cardColor: cardColor,
                    borderColor: borderColor,
                    secondaryInk: secondaryInk,
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _buildAnalysisCard(
                context,
                cardColor: cardColor,
                borderColor: borderColor,
                secondaryInk: secondaryInk,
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
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            _DetailStatusPill(record: _record),
            if (_blockState == CallBlockState.blockedActive)
              Container(
                key: const Key('call_detail_blocked_pill'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF3E2A14)
                      : const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF6B481D)
                        : AppTheme.accentAmber.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.block_rounded,
                      size: 13,
                      color: isDark
                          ? const Color(0xFFFCD34D)
                          : const Color(0xFFB45309),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Đã chặn',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isDark
                            ? const Color(0xFFFCD34D)
                            : const Color(0xFFB45309),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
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
                const Expanded(
                  child: Text(
                    'Lịch sử cuộc gọi',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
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

  Widget _buildAudioRecordingCard(
    BuildContext context, {
    required Color cardColor,
    required Color borderColor,
    required Color secondaryInk,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final audioSurface = isDark
        ? const Color(0xFF1F2A40)
        : const Color(0xFFF3F6FB);

    return Container(
      key: const Key('call_audio_section_card'),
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
                const Expanded(
                  child: Text(
                    'Bản ghi âm cuộc gọi',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(Icons.graphic_eq_rounded, size: 16, color: secondaryInk),
              ],
            ),
          ),
          Divider(height: 1, color: borderColor),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildAudioPlayerStrip(
                  context,
                  audioSurface: audioSurface,
                  borderColor: borderColor,
                  secondaryInk: secondaryInk,
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _transcriptExpanded
                      ? Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: _buildDialogueTranscript(
                            context,
                            surfaceColor: audioSurface,
                            borderColor: borderColor,
                            secondaryInk: secondaryInk,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnalysisCard(
    BuildContext context, {
    required Color cardColor,
    required Color borderColor,
    required Color secondaryInk,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final progressSurface = isDark
        ? const Color(0xFF1F2A40)
        : const Color(0xFFF3F6FB);

    return Container(
      key: const Key('call_ai_analysis_card'),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Kết quả phân tích AI',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                if (_record.status == CallAnalysisStatus.completed &&
                    _record.tierExecuted > 0)
                  Text(
                    'Tầng ${_record.tierExecuted} · ${_record.riskScore.round()}%',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: secondaryInk,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (_record.isAnalyzing)
              Builder(
                builder: (context) {
                  final pct = normalizeAnalysisProgressPercent(
                    _record.uploadProgress,
                  );
                  final progressValue = (pct / 100.0).clamp(0.0, 1.0);
                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: progressSurface,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: colors.primary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                formatAnalysisStageMessage(
                                  pct,
                                  isRetrying: _record.isRetrying,
                                ),
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  height: 1.35,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '$pct%',
                              key: const Key('analysis_progress_percent_text'),
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: colors.primary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: progressValue),
                            duration: const Duration(milliseconds: 300),
                            curve: Curves.easeOutCubic,
                            builder: (context, animatedValue, _) =>
                                LinearProgressIndicator(
                                  value: animatedValue > 0
                                      ? animatedValue
                                      : null,
                                  minHeight: 6,
                                ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              )
            else if (_record.isFailed)
              Builder(
                builder: (context) {
                  final isNetworkError =
                      _record.resolvedErrorType ==
                      CallAnalysisErrorType.network;
                  final displayError = _record.displayErrorMessage;
                  final boxBg = isNetworkError
                      ? (isDark
                            ? const Color(0xFF1E2B42)
                            : const Color(0xFFF1F5FB))
                      : (isDark
                            ? const Color(0xFF3A1B1E)
                            : AppTheme.errorSurface);
                  final boxBorder = isNetworkError
                      ? (isDark
                            ? const Color(0xFF354A6E)
                            : const Color(0xFFC8D7EE))
                      : (isDark
                            ? const Color(0xFF6B2A30)
                            : AppTheme.errorBorder);
                  final titleColor = isNetworkError
                      ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid)
                      : (isDark ? const Color(0xFFFCA5A5) : AppTheme.error);
                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: boxBg,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: boxBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          isNetworkError
                              ? 'Lỗi kết nối đường truyền'
                              : 'Không thể phân tích bản ghi âm này',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: titleColor,
                          ),
                        ),
                        if (displayError.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            displayError,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: secondaryInk,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          onPressed: _retrying ? null : _retryAnalysis,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: Text(
                            _retrying ? 'Đang gửi lại...' : 'Thử lại phân tích',
                          ),
                        ),
                      ],
                    ),
                  );
                },
              )
            else ...[
              _buildCompletedAnalysisContent(
                context,
                isDark: isDark,
                secondaryInk: secondaryInk,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCompletedAnalysisContent(
    BuildContext context, {
    required bool isDark,
    required Color secondaryInk,
  }) {
    final tier2 = _record.tier2Analysis;
    final highlights = _record.resolvedHighlights;
    final takeaway = _record.summary.trim().isNotEmpty
        ? stripCouncilMarkdownTakeaway(
            _record.summary,
            verdict: _record.verdictName,
          )
        : 'Chưa phát hiện dấu hiệu lừa đảo trong nội dung cuộc gọi.';

    final callSignals = <Tier2SignalItem>[
      Tier2SignalItem(
        title: 'Đánh giá tổng thể cuộc gọi',
        description: takeaway,
        dotTone: switch (_record.verdict) {
          CallVerdict.scamRisk => Tier2SignalDotTone.danger,
          CallVerdict.lowRisk => Tier2SignalDotTone.safe,
          _ => Tier2SignalDotTone.neutral,
        },
        statusBadge: '${_record.riskScore.round()}/100',
        badgeTone: Tier2SignalDotTone.neutral,
      ),
      if (highlights.isNotEmpty)
        Tier2SignalItem(
          title: 'Từ khóa nhạy cảm trích xuất',
          description:
              'Các cụm từ nổi bật đã được đánh dấu trực tiếp trong lời thoại cuộc gọi.',
          dotTone: _record.verdict == CallVerdict.lowRisk
              ? Tier2SignalDotTone.info
              : Tier2SignalDotTone.danger,
          statusBadge: '${highlights.length} cụm từ',
        ),
      if (_record.sttLatencyMs > 0 || _record.aiLatencyMs > 0)
        Tier2SignalItem(
          title: 'Xử lý giọng nói & AI',
          description:
              'Chuyển giọng nói: ${_record.sttLatencyMs.round()} ms · Phân tích AI: ${_record.aiLatencyMs.round()} ms',
          dotTone: Tier2SignalDotTone.info,
          statusBadge: _record.tierExecuted > 0
              ? 'Tầng ${_record.tierExecuted}'
              : null,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_record.scamType.isNotEmpty && _record.isScamRisk) ...[
          Text(
            _record.scamType,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: isDark ? const Color(0xFFFCA5A5) : AppTheme.error,
            ),
          ),
          const SizedBox(height: 4),
        ],
        Text(takeaway, style: const TextStyle(fontSize: 14, height: 1.45)),
        if (highlights.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.touch_app_outlined, size: 14, color: secondaryInk),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  'Từ khóa nhạy cảm · chạm để xem trong lời thoại',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: secondaryInk,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SensitiveKeywordChips(
            highlights: highlights,
            selectedPhraseKey: _selectedHighlightKey,
            onTapHighlight: _onSelectKeywordChip,
          ),
        ],
        if (tier2 != null) ...[
          const SizedBox(height: 14),
          Tier2EvidenceCard(
            key: ValueKey('call_tier2_${_record.id}'),
            data: tier2,
            signals: callSignals,
            embedded: true,
          ),
        ],
      ],
    );
  }

  Widget _buildAudioPlayerStrip(
    BuildContext context, {
    required Color audioSurface,
    required Color borderColor,
    required Color secondaryInk,
  }) {
    final colors = Theme.of(context).colorScheme;
    final active = _playback.isActiveFor(_record.id);
    final isPlaying = active && _playback.isPlaying;
    final totalMs = active && _playback.durationMs > 0
        ? _playback.durationMs
        : (_record.durationSec > 0 ? _record.durationSec * 1000 : 1000);
    final posMs = _scrubMs?.round() ?? (active ? _playback.positionMs : 0);
    final clampedPos = posMs.clamp(0, totalMs).toDouble();
    final speedLabel = _selectedSpeed == 1.0
        ? '1x'
        : (_selectedSpeed == 2.0 ? '2x' : '1.5x');

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
      decoration: BoxDecoration(
        color: audioSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          InkWell(
            key: const Key('audio_play_pause_button'),
            onTap: _togglePlayPause,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.primary,
                shape: BoxShape.circle,
              ),
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                color: colors.onPrimary,
                size: 24,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                  ),
                  child: Slider(
                    value: clampedPos,
                    min: 0,
                    max: totalMs.toDouble(),
                    onChanged: active
                        ? (value) => setState(() => _scrubMs = value)
                        : null,
                    onChangeEnd: active
                        ? (value) async {
                            final next = await widget.gateway.seekAudio(
                              value.round(),
                            );
                            if (!mounted) return;
                            setState(() {
                              _scrubMs = null;
                              _playback = next;
                            });
                          }
                        : null,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        formatAudioClock(posMs),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: secondaryInk,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        formatAudioClock(totalMs),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: secondaryInk,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          InkWell(
            key: const Key('audio_speed_button'),
            onTap: _cycleSpeed,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: borderColor),
              ),
              child: Text(
                speedLabel,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Tooltip(
            message: _transcriptExpanded ? 'Ẩn lời thoại' : 'Xem lời thoại',
            child: InkWell(
              key: const Key('transcript_dropdown_button'),
              onTap: () =>
                  setState(() => _transcriptExpanded = !_transcriptExpanded),
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _transcriptExpanded
                      ? colors.primary
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _transcriptExpanded ? colors.primary : borderColor,
                  ),
                ),
                child: _TranscriptMicIcon(
                  size: 20,
                  color: _transcriptExpanded
                      ? colors.onPrimary
                      : colors.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDialogueTranscript(
    BuildContext context, {
    required Color surfaceColor,
    required Color borderColor,
    required Color secondaryInk,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_record.isAnalyzing) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        child: Text(
          'Lời thoại sẽ hiển thị tại đây ngay khi phân tích hoàn tất.',
          style: TextStyle(fontSize: 13.5, color: secondaryInk),
        ),
      );
    }

    final turns = parseDialogueTurns(_record.transcript);
    if (turns.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        child: Text(
          'Không nhận diện được lời nói rõ ràng trong bản ghi âm này.',
          style: TextStyle(fontSize: 13.5, color: secondaryInk),
        ),
      );
    }

    final speakerABg = isDark
        ? const Color(0xFF23385A)
        : const Color(0xFFDCEBFF);
    final speakerAFg = isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid;
    final speakerBBg = isDark
        ? const Color(0xFF1A3D33)
        : const Color(0xFFD7F7E6);
    final speakerBFg = isDark
        ? const Color(0xFF6EE7B7)
        : const Color(0xFF047857);

    final tier2 = _record.tier2Analysis;
    final highlights =
        tier2?.sensitiveHighlights ?? const <SensitiveHighlight>[];
    final isSafe = _record.verdict == CallVerdict.lowRisk;

    return Container(
      key: const Key('transcript_dialogue_container'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Lời thoại cuộc gọi',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: secondaryInk,
                  ),
                ),
              ),
              Tooltip(
                message: 'Sao chép lời thoại',
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const Key('action_copy_transcript'),
                    onTap: _copyTranscript,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: borderColor),
                      ),
                      child: Icon(
                        Icons.copy_rounded,
                        size: 15,
                        color: secondaryInk,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < turns.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _buildTurnRow(
              context,
              turn: turns[i],
              highlights: highlights,
              isSafeVerdict: isSafe,
              speakerABg: speakerABg,
              speakerAFg: speakerAFg,
              speakerBBg: speakerBBg,
              speakerBFg: speakerBFg,
            ),
          ],
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: _selectedTranscriptSegment != null
                ? Padding(
                    key: ValueKey(_selectedTranscriptSegment!.id),
                    padding: const EdgeInsets.only(top: 12),
                    child: HighlightReasonCard(
                      segment: _selectedTranscriptSegment!,
                      onClose: () => setState(() {
                        _selectedHighlightKey = null;
                        _selectedTranscriptSegment = null;
                      }),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildTurnRow(
    BuildContext context, {
    required DialogueTurn turn,
    required List<SensitiveHighlight> highlights,
    required bool isSafeVerdict,
    required Color speakerABg,
    required Color speakerAFg,
    required Color speakerBBg,
    required Color speakerBFg,
  }) {
    final isB = turn.speaker == 'B';
    final badgeBg = isB ? speakerBBg : speakerABg;
    final badgeFg = isB ? speakerBFg : speakerAFg;
    final baseStyle = TextStyle(
      fontSize: 14,
      height: 1.55,
      color: Theme.of(context).colorScheme.onSurface,
    );
    final segments = buildAnnotatedTextSegments(
      turn.text,
      sensitiveHighlights: highlights,
      fallbackKeywords: _record.evidence,
      isSafeVerdict: isSafeVerdict,
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (turn.speaker != null) ...[
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: badgeBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              turn.speaker!,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: badgeFg,
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: AnnotatedTextLine(
              segments: segments,
              baseStyle: baseStyle,
              selectedPhraseKey: _selectedHighlightKey,
              onTapSegment: _onTapTranscriptSegment,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickActionsCard(
    BuildContext context, {
    required Color cardColor,
    required Color borderColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dangerColor = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;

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
            onTap: _openReportScreen,
          ),
          Divider(height: 1, indent: 54, color: borderColor),
          _buildBlockActionTile(context),
        ],
      ),
    );
  }

  Widget _buildBlockActionTile(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final state = _blockState;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final amberFg = isDark ? const Color(0xFFFCD34D) : AppTheme.accentAmber;

    final (
      IconData icon,
      Color iconColor,
      String title,
      String subtitle,
      bool enabled,
      Widget? trailing,
    ) = switch (state) {
      CallBlockState.unavailableNumber => (
        Icons.phone_disabled_rounded,
        colors.onSurfaceVariant,
        'Không thể chặn số này',
        'Cuộc gọi không có số điện thoại hợp lệ để chặn.',
        false,
        null,
      ),
      CallBlockState.unsupportedDevice =>
        _isBlacklisted
            ? (
                Icons.block_rounded,
                colors.onSurfaceVariant,
                'Đã lưu trong danh sách chặn (bấm để xóa)',
                'Thiết bị hiện tại chưa hỗ trợ dịch vụ chặn cuộc gọi của Android.',
                !_updatingBlock,
                null,
              )
            : (
                Icons.phone_disabled_rounded,
                colors.onSurfaceVariant,
                'Không hỗ trợ chặn cuộc gọi tự động',
                'Thiết bị hiện tại chưa hỗ trợ dịch vụ chặn cuộc gọi của Android.',
                false,
                null,
              ),
      CallBlockState.blockedActive => (
        Icons.block_rounded,
        amberFg,
        'Đang chặn số này (bấm để bỏ chặn)',
        'Cuộc gọi đến từ số này sẽ bị chặn tự động',
        !_updatingBlock,
        null,
      ),
      CallBlockState.blockedPendingActivation => (
        Icons.block_rounded,
        colors.onSurfaceVariant,
        'Đã lưu trong danh sách chặn (chưa kích hoạt)',
        _callScreeningRoleHeld
            ? 'Chặn cuộc gọi tự động đang tắt, chạm để kích hoạt lại'
            : 'Chặn cuộc gọi đang tắt, chạm để cấp quyền và kích hoạt chặn',
        !_updatingBlock,
        IconButton(
          key: const Key('action_remove_pending_blacklist'),
          icon: const Icon(Icons.close_rounded, size: 20),
          tooltip: 'Bỏ khỏi danh sách chặn',
          onPressed: _updatingBlock ? null : _unblockNumber,
        ),
      ),
      CallBlockState.notBlockedReady => (
        Icons.phone_disabled_rounded,
        colors.onSurface,
        'Chặn số này',
        'Tự động chặn cuộc gọi đến từ số này',
        !_updatingBlock,
        null,
      ),
      CallBlockState.notBlockedNeedsRole => (
        Icons.phone_disabled_rounded,
        colors.onSurface,
        'Chặn số này',
        'Chặn cuộc gọi chưa kích hoạt, chạm để cấp quyền và chặn',
        !_updatingBlock,
        null,
      ),
    };

    return ListTile(
      key: const Key('action_toggle_blacklist'),
      enabled: enabled,
      leading: Icon(icon, color: iconColor),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        subtitle,
        style: TextStyle(fontSize: 12.5, color: colors.onSurfaceVariant),
      ),
      trailing: _updatingBlock
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : trailing,
      onTap: enabled ? _onBlockActionTap : null,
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
      label = record.isRetrying ? 'Đang thử lại kết nối' : 'Đang phân tích';
      bg = isDark ? const Color(0xFF1F3250) : const Color(0xFFEAF3FF);
      fg = isDark ? const Color(0xFF9ACCFF) : AppTheme.blue;
    } else if (record.isFailed) {
      final isNetworkError =
          record.resolvedErrorType == CallAnalysisErrorType.network;
      label = isNetworkError ? 'Lỗi đường truyền' : 'Lỗi phân tích';
      bg = isNetworkError
          ? (isDark ? const Color(0xFF25324B) : const Color(0xFFE9EFF8))
          : (isDark ? const Color(0xFF3E2A14) : const Color(0xFFFFFBEB));
      fg = isNetworkError
          ? (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid)
          : (isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309));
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

class _TranscriptMicIcon extends StatelessWidget {
  const _TranscriptMicIcon({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _TranscriptMicPainter(color: color),
    );
  }
}

class _TranscriptMicPainter extends CustomPainter {
  const _TranscriptMicPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.85 * s
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Document outline with folded bottom-left corner and clear gap for mic
    final doc = Path()
      ..moveTo(17.2 * s, 8.2 * s)
      ..lineTo(17.2 * s, 3.8 * s)
      ..quadraticBezierTo(17.2 * s, 2.4 * s, 15.8 * s, 2.4 * s)
      ..lineTo(4.2 * s, 2.4 * s)
      ..quadraticBezierTo(2.8 * s, 2.4 * s, 2.8 * s, 3.8 * s)
      ..lineTo(2.8 * s, 17.2 * s)
      ..lineTo(6.2 * s, 20.6 * s)
      ..lineTo(12.8 * s, 20.6 * s);
    canvas.drawPath(doc, stroke);

    // Folded corner crease
    final fold = Path()
      ..moveTo(2.8 * s, 17.2 * s)
      ..lineTo(6.2 * s, 17.2 * s)
      ..lineTo(6.2 * s, 20.6 * s);
    canvas.drawPath(fold, stroke);

    // Transcript lines
    canvas.drawLine(
      Offset(6.2 * s, 6.8 * s),
      Offset(13.8 * s, 6.8 * s),
      stroke,
    );
    canvas.drawLine(
      Offset(6.2 * s, 10.6 * s),
      Offset(13.0 * s, 10.6 * s),
      stroke,
    );
    canvas.drawLine(
      Offset(6.2 * s, 14.4 * s),
      Offset(11.4 * s, 14.4 * s),
      stroke,
    );

    // Microphone capsule (bottom-right)
    final micCapsule = RRect.fromLTRBR(
      15.8 * s,
      10.2 * s,
      20.4 * s,
      16.6 * s,
      Radius.circular(2.3 * s),
    );
    canvas.drawRRect(micCapsule, stroke);

    // Microphone cradle arc, stem, and base
    final arcRect = Rect.fromLTRB(13.9 * s, 11.4 * s, 22.3 * s, 18.8 * s);
    canvas.drawArc(arcRect, 0, math.pi, false, stroke);
    canvas.drawLine(
      Offset(18.1 * s, 18.8 * s),
      Offset(18.1 * s, 21.5 * s),
      stroke,
    );
    canvas.drawLine(
      Offset(15.8 * s, 21.5 * s),
      Offset(20.4 * s, 21.5 * s),
      stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _TranscriptMicPainter oldDelegate) =>
      oldDelegate.color != color;
}
