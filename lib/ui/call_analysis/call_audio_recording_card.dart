import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/api_exception.dart';
import 'call_analysis_channel.dart';
import 'call_analysis_models.dart';

class CallAudioRecordingCard extends StatefulWidget {
  const CallAudioRecordingCard({
    super.key,
    required this.record,
    required this.gateway,
    this.resolveAudioUri,
    this.canPlay = true,
    this.showTranscript = true,
    this.embedded = false,
  });

  final AnalyzedCallItem record;
  final CallAnalysisGateway gateway;
  final Future<Uri> Function()? resolveAudioUri;
  final bool canPlay;
  final bool showTranscript;
  final bool embedded;

  @override
  State<CallAudioRecordingCard> createState() => _CallAudioRecordingCardState();
}

class _CallAudioRecordingCardState extends State<CallAudioRecordingCard> {
  static const _speeds = [1.0, 1.5, 2.0];
  AudioPlaybackState _playback = const AudioPlaybackState();
  bool _transcriptExpanded = false;
  bool _starting = false;
  bool _playbackFailed = false;
  double? _scrubMs;
  double _selectedSpeed = 1.0;
  StreamSubscription<String>? _events;
  Timer? _timer;

  AnalyzedCallItem get _record => widget.record;

  @override
  void initState() {
    super.initState();
    _syncPlaybackState();
    _events = widget.gateway.events.listen((event) {
      if (event == 'playback_changed') _syncPlaybackState();
    });
  }

  @override
  void dispose() {
    _events?.cancel();
    _timer?.cancel();
    if (_playback.isActiveFor(_record.id)) {
      unawaited(widget.gateway.stopAudio());
    }
    super.dispose();
  }

  void _updatePlayback(AudioPlaybackState state) {
    if (!mounted) return;
    setState(() {
      _playback = state;
      if (state.failed && state.isActiveFor(_record.id)) _playbackFailed = true;
      if (state.isActiveFor(_record.id) && state.speed > 0) {
        _selectedSpeed = state.speed;
      }
    });
    if (state.isActiveFor(_record.id) && state.isPlaying) {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => _syncPlaybackState(),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _syncPlaybackState() async {
    try {
      _updatePlayback(await widget.gateway.getPlaybackState());
    } on Exception {
      // A subsequent playback event can refresh the controls.
    }
  }

  Future<void> _togglePlayPause() async {
    if (!widget.canPlay || _starting) return;
    setState(() {
      _starting = true;
      _playbackFailed = false;
    });
    final gateway = widget.gateway;
    final record = _record;
    try {
      final active = _playback.isActiveFor(record.id);
      if (active && _playback.isPlaying) {
        _updatePlayback(await gateway.pauseAudio());
        return;
      }
      if (active && _playback.isPaused) {
        _updatePlayback(await gateway.resumeAudio());
        return;
      }

      final resolve = widget.resolveAudioUri;
      final uri = resolve == null
          ? record.audioUri
          : (await resolve()).toString();
      if (!mounted) return;
      final next = await gateway.playAudio(
        recordId: record.id,
        audioUri: uri,
        filename: record.filename,
        speed: _selectedSpeed,
      );
      if (!mounted) {
        if (next.isActiveFor(record.id) &&
            (await gateway.getPlaybackState()).isActiveFor(record.id)) {
          await gateway.stopAudio();
        }
        return;
      }
      _updatePlayback(next);
      if (!next.isActiveFor(record.id) || next.failed) {
        throw const ApiException('Không phát được bản ghi âm.');
      }
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() => _playbackFailed = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is ApiException
                ? error.message
                : 'Không phát được bản ghi âm. Vui lòng thử lại.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _cycleSpeed() async {
    final current = _speeds.indexWhere(
      (speed) => (speed - _selectedSpeed).abs() < 0.05,
    );
    final next = _speeds[(current + 1) % _speeds.length];
    setState(() => _selectedSpeed = next);
    if (_playback.isActiveFor(_record.id)) {
      _updatePlayback(await widget.gateway.setAudioSpeed(next));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark
        ? const Color(0xFF171F30)
        : theme.colorScheme.surface;
    final borderColor = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final secondaryInk = theme.colorScheme.onSurfaceVariant;
    final audioSurface = isDark
        ? const Color(0xFF1F2A40)
        : const Color(0xFFF3F6FB);

    final embeddedBg = isDark
        ? const Color(0xFF1A2438)
        : theme.colorScheme.secondaryContainer.withValues(alpha: 0.35);

    return Container(
      key: const Key('call_audio_section_card'),
      decoration: BoxDecoration(
        color: widget.embedded ? embeddedBg : cardColor,
        borderRadius: BorderRadius.circular(widget.embedded ? 12 : 18),
        border: Border.all(
          color: widget.embedded
              ? theme.colorScheme.outlineVariant
              : borderColor,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: widget.embedded
                ? const EdgeInsets.fromLTRB(12, 12, 12, 8)
                : const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              children: [
                if (widget.embedded) ...[
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                const Expanded(
                  child: Text(
                    'Bản ghi âm cuộc gọi',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                ),
                if (!widget.embedded)
                  Icon(Icons.graphic_eq_rounded, size: 16, color: secondaryInk),
              ],
            ),
          ),
          if (!widget.embedded) Divider(height: 1, color: borderColor),
          Padding(
            padding: widget.embedded
                ? const EdgeInsets.fromLTRB(12, 2, 12, 12)
                : const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildAudioPlayerStrip(
                  context,
                  audioSurface: audioSurface,
                  borderColor: borderColor,
                  secondaryInk: secondaryInk,
                ),
                if (_playbackFailed)
                  TextButton(
                    onPressed: _starting ? null : _togglePlayPause,
                    child: Text(
                      widget.resolveAudioUri == null
                          ? 'Thử phát lại'
                          : 'Lấy đường dẫn mới và phát lại',
                    ),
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

  Widget _buildAudioPlayerStrip(
    BuildContext context, {
    required Color audioSurface,
    required Color borderColor,
    required Color secondaryInk,
  }) {
    final colors = Theme.of(context).colorScheme;
    final active = _playback.isActiveFor(_record.id) && !_playback.failed;
    final isPlaying = active && _playback.isPlaying;
    final totalMs = active && _playback.durationMs > 0
        ? _playback.durationMs
        : (_record.durationSec > 0 ? _record.durationSec * 1000 : 1000);
    final posMs = _scrubMs?.round() ?? (active ? _playback.positionMs : 0);
    final clampedPos = posMs.clamp(0, totalMs).toDouble();
    final speedLabel = _selectedSpeed == 1.0
        ? '1x'
        : (_selectedSpeed == 2.0 ? '2x' : '1.5x');

    final stripContent = LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth <
            200 + MediaQuery.textScalerOf(context).scale(42);
        final timeline = <Widget>[
          Semantics(
            button: true,
            label: isPlaying
                ? 'Tạm dừng bản ghi âm'
                : _playbackFailed
                ? 'Lấy đường dẫn mới và phát lại'
                : 'Phát bản ghi âm',
            child: InkWell(
              key: const Key('audio_play_pause_button'),
              onTap: widget.canPlay && !_starting ? _togglePlayPause : null,
              borderRadius: BorderRadius.circular(999),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: colors.primary,
                  shape: BoxShape.circle,
                ),
                child: _starting
                    ? Center(
                        child: SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onPrimary,
                          ),
                        ),
                      )
                    : Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: colors.onPrimary,
                        size: 23,
                      ),
              ),
            ),
          ),
          const SizedBox(width: 6),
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
                    semanticFormatterCallback: (value) =>
                        'Vị trí phát ${formatAudioClock(value.round())}',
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
                        _record.durationSec <= 0 && _playback.durationMs <= 0
                            ? 'Chưa rõ'
                            : formatAudioClock(totalMs),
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
        ];

        final speedButton = InkWell(
          key: const Key('audio_speed_button'),
          onTap: widget.canPlay && !_starting ? _cycleSpeed : null,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 44,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor),
            ),
            child: Text(
              speedLabel,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        );

        Widget buildTranscriptButton({required bool showLabel}) {
          return Tooltip(
            message: _transcriptExpanded ? 'Ẩn bản chép lời' : 'Bản chép lời',
            child: InkWell(
              key: const Key('transcript_dropdown_button'),
              onTap: () =>
                  setState(() => _transcriptExpanded = !_transcriptExpanded),
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                width: showLabel ? null : 40,
                height: 40,
                padding: showLabel
                    ? const EdgeInsets.symmetric(horizontal: 12)
                    : EdgeInsets.zero,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _transcriptExpanded ? colors.primary : colors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _transcriptExpanded ? colors.primary : borderColor,
                  ),
                ),
                child: showLabel
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _TranscriptMicIcon(
                            size: 17,
                            color: _transcriptExpanded
                                ? colors.onPrimary
                                : colors.onSurface,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _transcriptExpanded
                                ? 'Ẩn bản chép lời'
                                : 'Bản chép lời',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _transcriptExpanded
                                  ? colors.onPrimary
                                  : colors.onSurface,
                            ),
                          ),
                        ],
                      )
                    : _TranscriptMicIcon(
                        size: 19,
                        color: _transcriptExpanded
                            ? colors.onPrimary
                            : colors.onSurface,
                      ),
              ),
            ),
          );
        }

        if (!stacked) {
          return Row(
            children: [
              ...timeline,
              const SizedBox(width: 6),
              speedButton,
              if (widget.showTranscript) ...[
                const SizedBox(width: 6),
                buildTranscriptButton(showLabel: false),
              ],
            ],
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: timeline),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                speedButton,
                if (widget.showTranscript)
                  buildTranscriptButton(showLabel: true),
              ],
            ),
          ],
        );
      },
    );

    if (widget.embedded) return stripContent;

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: BoxDecoration(
        color: audioSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: stripContent,
    );
  }

  static const _lightSpeakerStyles = [
    (
      rowBg: Color(0xFFF0F9FF),
      rowBorder: Color(0xFFBAE6FD),
      badgeBg: Color(0xFFE0F2FE),
      badgeBorder: Color(0xFF7DD3FC),
      badgeFg: Color(0xFF0C4A6E),
    ),
    (
      rowBg: Color(0xFFF5F3FF),
      rowBorder: Color(0xFFDDD6FE),
      badgeBg: Color(0xFFEDE9FE),
      badgeBorder: Color(0xFFC4B5FD),
      badgeFg: Color(0xFF4C1D95),
    ),
    (
      rowBg: Color(0xFFFFFBEB),
      rowBorder: Color(0xFFFDE68A),
      badgeBg: Color(0xFFFEF3C7),
      badgeBorder: Color(0xFFFCD34D),
      badgeFg: Color(0xFF78350F),
    ),
  ];

  static const _darkSpeakerStyles = [
    (
      rowBg: Color(0xFF0C2438),
      rowBorder: Color(0xFF1E4968),
      badgeBg: Color(0xFF10334F),
      badgeBorder: Color(0xFF285E84),
      badgeFg: Color(0xFFBAE6FD),
    ),
    (
      rowBg: Color(0xFF22163B),
      rowBorder: Color(0xFF43306E),
      badgeBg: Color(0xFF2E1E52),
      badgeBorder: Color(0xFF5B438F),
      badgeFg: Color(0xFFDDD6FE),
    ),
    (
      rowBg: Color(0xFF2E1F0B),
      rowBorder: Color(0xFF664414),
      badgeBg: Color(0xFF422C0E),
      badgeBorder: Color(0xFF855A1A),
      badgeFg: Color(0xFFFDE68A),
    ),
  ];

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

    final styles = isDark ? _darkSpeakerStyles : _lightSpeakerStyles;

    return Container(
      key: const Key('transcript_dialogue_container'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surfaceColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(
                'BẢN CHÉP LỜI CUỘC GỌI',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: secondaryInk,
                ),
              ),
              Text(
                '${turns.length} lượt thoại',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: secondaryInk,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Divider(height: 1, thickness: 1, color: borderColor),
          const SizedBox(height: 12),
          for (var i = 0; i < turns.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _buildTurnRow(
              context,
              turn: turns[i],
              styles: styles,
              surfaceColor: surfaceColor,
              borderColor: borderColor,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTurnRow(
    BuildContext context, {
    required DialogueTurn turn,
    required List<
      ({
        Color rowBg,
        Color rowBorder,
        Color badgeBg,
        Color badgeBorder,
        Color badgeFg,
      })
    >
    styles,
    required Color surfaceColor,
    required Color borderColor,
  }) {
    final baseStyle = TextStyle(
      fontSize: 14,
      height: 1.5,
      color: Theme.of(context).colorScheme.onSurface,
    );
    final speaker = turn.speaker;
    if (speaker == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor),
        ),
        child: _HighlightedTranscriptText(
          text: turn.text,
          keywords: _record.evidence,
          baseStyle: baseStyle,
        ),
      );
    }

    final style = styles[turn.speakerIndex % styles.length];
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 10),
            decoration: BoxDecoration(
              color: style.rowBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: style.rowBorder),
            ),
            child: _HighlightedTranscriptText(
              text: turn.text,
              keywords: _record.evidence,
              baseStyle: baseStyle,
            ),
          ),
          Positioned(
            top: -10,
            left: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: style.badgeBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: style.badgeBorder),
              ),
              child: Text(
                speaker,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.1,
                  fontWeight: FontWeight.w800,
                  color: style.badgeFg,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HighlightedTranscriptText extends StatelessWidget {
  const _HighlightedTranscriptText({
    required this.text,
    required this.keywords,
    required this.baseStyle,
  });

  final String text;
  final List<String> keywords;
  final TextStyle baseStyle;

  @override
  Widget build(BuildContext context) {
    final activeKeywords = keywords
        .map((k) => k.trim())
        .where((k) => k.length >= 2)
        .toList(growable: false);
    if (activeKeywords.isEmpty) {
      return SelectableText(text, style: baseStyle);
    }

    final pattern = RegExp(
      activeKeywords.map(RegExp.escape).join('|'),
      caseSensitive: false,
    );
    final matches = pattern.allMatches(text).toList(growable: false);
    if (matches.isEmpty) {
      return SelectableText(text, style: baseStyle);
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final highlightBg = isDark
        ? const Color(0xFF5C242B)
        : const Color(0xFFFEE2E2);
    final highlightFg = isDark ? const Color(0xFFFECACA) : AppTheme.error;

    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in matches) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      spans.add(
        TextSpan(
          text: text.substring(match.start, match.end),
          style: baseStyle.copyWith(
            fontWeight: FontWeight.w700,
            color: highlightFg,
            backgroundColor: highlightBg,
          ),
        ),
      );
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }

    return SelectableText.rich(TextSpan(style: baseStyle, children: spans));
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
