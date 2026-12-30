import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tier2_analysis_model.dart';

enum AnnotatedSegmentKind {
  plain,
  urlDanger,
  urlSafe,
  phonePersonal,
  phoneHotline,
  urgency,
  tier2Danger,
  tier2Warning,
  tier2Info,
}

@immutable
class AnnotatedTextSegment {
  const AnnotatedTextSegment({
    required this.id,
    required this.phraseKey,
    required this.text,
    required this.kind,
    this.label,
    this.reason,
  });

  final String id;
  final String phraseKey;
  final String text;
  final AnnotatedSegmentKind kind;
  final String? label;
  final String? reason;

  bool get isInteractive => kind != AnnotatedSegmentKind.plain;
}

class _RawMatch {
  const _RawMatch({
    required this.start,
    required this.end,
    required this.priority,
    required this.kind,
    required this.phraseKey,
    required this.label,
    required this.reason,
  });

  final int start;
  final int end;
  final int priority;
  final AnnotatedSegmentKind kind;
  final String phraseKey;
  final String label;
  final String reason;
}

List<AnnotatedTextSegment> buildAnnotatedTextSegments(
  String rawText, {
  List<SensitiveHighlight> sensitiveHighlights = const [],
  List<String> detectedUrls = const [],
  bool isOfficialUrl = false,
  List<String> detectedPhones = const [],
  bool isOfficialHotline = false,
  List<String> urgencyKeywords = const [],
  List<String> fallbackKeywords = const [],
  bool isSafeVerdict = false,
}) {
  if (rawText.isEmpty) return const [];

  final candidates = <_RawMatch>[];

  void addMatches(
    RegExp pattern, {
    required int priority,
    required AnnotatedSegmentKind kind,
    required String label,
    required String reason,
    String? overridePhraseKey,
  }) {
    for (final match in pattern.allMatches(rawText)) {
      final matchedText = match.group(0) ?? '';
      if (matchedText.isEmpty) continue;
      candidates.add(
        _RawMatch(
          start: match.start,
          end: match.end,
          priority: priority,
          kind: kind,
          phraseKey: overridePhraseKey ?? matchedText.trim().toLowerCase(),
          label: label,
          reason: reason,
        ),
      );
    }
  }

  for (final url in detectedUrls) {
    final clean = url.trim();
    if (clean.length < 2) continue;
    addMatches(
      RegExp(RegExp.escape(clean), caseSensitive: false),
      priority: 6,
      kind: isOfficialUrl
          ? AnnotatedSegmentKind.urlSafe
          : AnnotatedSegmentKind.urlDanger,
      label: isOfficialUrl
          ? 'Tên miền chính thống'
          : 'Liên kết chưa chứng thực',
      reason: isOfficialUrl
          ? 'Tên miền thuộc danh bạ tổ chức / ngân hàng chính thức đã xác minh.'
          : 'Đường dẫn nằm ngoài danh bạ chính thức — kẻ gian thường dùng tên miền na ná ngân hàng để đánh cắp mật khẩu và OTP.',
    );
  }

  for (final phone in detectedPhones) {
    final trimmed = phone.trim();
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 7) continue;
    final flexible = digits.split('').join(r'[\s.\-()]*');
    final prefix = trimmed.startsWith('+') ? r'\+?' : '';
    addMatches(
      RegExp('$prefix$flexible'),
      priority: 5,
      kind: isOfficialHotline
          ? AnnotatedSegmentKind.phoneHotline
          : AnnotatedSegmentKind.phonePersonal,
      label: isOfficialHotline ? 'Đầu số tổng đài' : 'Đầu số cá nhân',
      reason: isOfficialHotline
          ? 'Đầu số 1800/1900 dạng tổng đài chăm sóc khách hàng.'
          : 'Số di động cá nhân, không phải đầu số tổng đài chính danh của ngân hàng hay cơ quan nhà nước.',
    );
  }

  for (final highlight in sensitiveHighlights) {
    final phrase = highlight.phrase.trim();
    if (isPlaceholderOrRedactedPhrase(phrase)) continue;
    final (
      kind,
      priority,
    ) = isSafeVerdict || highlight.severity == HighlightSeverity.info
        ? (AnnotatedSegmentKind.tier2Info, 3)
        : highlight.severity == HighlightSeverity.danger
        ? (AnnotatedSegmentKind.tier2Danger, 4)
        : (AnnotatedSegmentKind.tier2Warning, 3);
    addMatches(
      RegExp(RegExp.escape(phrase), caseSensitive: false),
      priority: priority,
      kind: kind,
      overridePhraseKey: highlight.phraseKey,
      label: highlight.effectiveLabel,
      reason: highlight.effectiveReason,
    );
  }

  for (final keyword in urgencyKeywords) {
    final clean = keyword.trim();
    if (isPlaceholderOrRedactedPhrase(clean)) continue;
    addMatches(
      RegExp(RegExp.escape(clean), caseSensitive: false),
      priority: 2,
      kind: isSafeVerdict
          ? AnnotatedSegmentKind.tier2Info
          : AnnotatedSegmentKind.urgency,
      label: 'Tạo áp lực thời gian',
      reason:
          'Cụm từ gây hoảng loạn hoặc thúc ép hành động gấp nhằm khiến người nhận không kịp kiểm chứng.',
    );
  }

  for (final keyword in fallbackKeywords) {
    final clean = keyword.trim();
    if (isPlaceholderOrRedactedPhrase(clean)) continue;
    addMatches(
      RegExp(RegExp.escape(clean), caseSensitive: false),
      priority: 2,
      kind: isSafeVerdict
          ? AnnotatedSegmentKind.tier2Info
          : AnnotatedSegmentKind.tier2Danger,
      overridePhraseKey: clean.toLowerCase(),
      label: isSafeVerdict ? 'Chi tiết cần lưu ý' : 'Dấu hiệu rủi ro từ AI',
      reason: isSafeVerdict
          ? 'Cụm từ được hệ thống AI ghi nhận để bạn đối chiếu trong nội dung gốc.'
          : 'Cụm từ khớp với dấu hiệu rủi ro được hệ thống phân tích trích xuất.',
    );
  }

  if (candidates.isEmpty) {
    return [
      AnnotatedTextSegment(
        id: 'plain-0',
        phraseKey: '',
        text: rawText,
        kind: AnnotatedSegmentKind.plain,
      ),
    ];
  }

  candidates.sort((a, b) {
    if (b.priority != a.priority) return b.priority.compareTo(a.priority);
    final lengthDiff = (b.end - b.start).compareTo(a.end - a.start);
    if (lengthDiff != 0) return lengthDiff;
    return a.start.compareTo(b.start);
  });

  final accepted = <_RawMatch>[];
  for (final candidate in candidates) {
    final overlaps = accepted.any(
      (existing) =>
          candidate.start < existing.end && candidate.end > existing.start,
    );
    if (!overlaps) accepted.add(candidate);
  }
  accepted.sort((a, b) => a.start.compareTo(b.start));

  final segments = <AnnotatedTextSegment>[];
  var cursor = 0;
  for (var i = 0; i < accepted.length; i++) {
    final match = accepted[i];
    if (match.start > cursor) {
      segments.add(
        AnnotatedTextSegment(
          id: 'plain-$cursor',
          phraseKey: '',
          text: rawText.substring(cursor, match.start),
          kind: AnnotatedSegmentKind.plain,
        ),
      );
    }
    segments.add(
      AnnotatedTextSegment(
        id: 'hl-$i-${match.start}',
        phraseKey: match.phraseKey,
        text: rawText.substring(match.start, match.end),
        kind: match.kind,
        label: match.label,
        reason: match.reason,
      ),
    );
    cursor = match.end;
  }
  if (cursor < rawText.length) {
    segments.add(
      AnnotatedTextSegment(
        id: 'plain-$cursor',
        phraseKey: '',
        text: rawText.substring(cursor),
        kind: AnnotatedSegmentKind.plain,
      ),
    );
  }
  return segments;
}

typedef _HighlightColors = ({
  Color chipBg,
  Color chipText,
  Color underline,
  Color cardBg,
  Color cardBorder,
  Color cardText,
  Color dot,
});

_HighlightColors _highlightColorsForKind(
  AnnotatedSegmentKind kind,
  Brightness brightness,
) {
  final isDark = brightness == Brightness.dark;
  return switch (kind) {
    AnnotatedSegmentKind.urlDanger || AnnotatedSegmentKind.tier2Danger =>
      isDark
          ? (
              chipBg: const Color(0x33F43F5E),
              chipText: const Color(0xFFFECDD3),
              underline: const Color(0xFFFB7185),
              cardBg: const Color(0x26F43F5E),
              cardBorder: const Color(0x4DFB7185),
              cardText: const Color(0xFFFFE4E6),
              dot: const Color(0xFFFB7185),
            )
          : (
              chipBg: const Color(0x1FF43F5E),
              chipText: const Color(0xFF881337),
              underline: const Color(0xFFF43F5E),
              cardBg: const Color(0x14F43F5E),
              cardBorder: const Color(0x40F43F5E),
              cardText: const Color(0xFF881337),
              dot: const Color(0xFFE11D48),
            ),
    AnnotatedSegmentKind.urlSafe || AnnotatedSegmentKind.phoneHotline =>
      isDark
          ? (
              chipBg: const Color(0x3310B981),
              chipText: const Color(0xFFA7F3D0),
              underline: const Color(0xFF34D399),
              cardBg: const Color(0x2610B981),
              cardBorder: const Color(0x4D34D399),
              cardText: const Color(0xFFD1FAE5),
              dot: const Color(0xFF34D399),
            )
          : (
              chipBg: const Color(0x1F10B981),
              chipText: const Color(0xFF065F46),
              underline: const Color(0xFF10B981),
              cardBg: const Color(0x1410B981),
              cardBorder: const Color(0x4010B981),
              cardText: const Color(0xFF064E3B),
              dot: const Color(0xFF059669),
            ),
    AnnotatedSegmentKind.tier2Info =>
      isDark
          ? (
              chipBg: const Color(0x330EA5E9),
              chipText: const Color(0xFFBAE6FD),
              underline: const Color(0xFF38BDF8),
              cardBg: const Color(0x260EA5E9),
              cardBorder: const Color(0x4D38BDF8),
              cardText: const Color(0xFFE0F2FE),
              dot: const Color(0xFF38BDF8),
            )
          : (
              chipBg: const Color(0x1F0EA5E9),
              chipText: const Color(0xFF075985),
              underline: const Color(0xFF0EA5E9),
              cardBg: const Color(0x140EA5E9),
              cardBorder: const Color(0x400EA5E9),
              cardText: const Color(0xFF0C4A6E),
              dot: const Color(0xFF0284C7),
            ),
    AnnotatedSegmentKind.phonePersonal ||
    AnnotatedSegmentKind.urgency ||
    AnnotatedSegmentKind.tier2Warning ||
    AnnotatedSegmentKind.plain =>
      isDark
          ? (
              chipBg: const Color(0x33F59E0B),
              chipText: const Color(0xFFFDE68A),
              underline: const Color(0xFFFBBF24),
              cardBg: const Color(0x26F59E0B),
              cardBorder: const Color(0x4DFBBF24),
              cardText: const Color(0xFFFEF3C7),
              dot: const Color(0xFFFBBF24),
            )
          : (
              chipBg: const Color(0x24F59E0B),
              chipText: const Color(0xFF78350F),
              underline: const Color(0xFFF59E0B),
              cardBg: const Color(0x1AF59E0B),
              cardBorder: const Color(0x40F59E0B),
              cardText: const Color(0xFF78350F),
              dot: const Color(0xFFD97706),
            ),
  };
}

class AnnotatedTextLine extends StatelessWidget {
  const AnnotatedTextLine({
    super.key,
    required this.segments,
    required this.baseStyle,
    this.selectedSegmentId,
    this.selectedPhraseKey,
    this.onTapSegment,
  });

  final List<AnnotatedTextSegment> segments;
  final TextStyle baseStyle;
  final String? selectedSegmentId;
  final String? selectedPhraseKey;
  final ValueChanged<AnnotatedTextSegment>? onTapSegment;

  @override
  Widget build(BuildContext context) {
    final hasInteractive = segments.any((seg) => seg.isInteractive);
    if (!hasInteractive) {
      return Text(segments.map((seg) => seg.text).join(), style: baseStyle);
    }

    final brightness = Theme.of(context).brightness;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          for (final seg in segments)
            if (!seg.isInteractive)
              TextSpan(text: seg.text)
            else
              _buildInteractiveSpan(seg, brightness, reduceMotion),
        ],
      ),
    );
  }

  WidgetSpan _buildInteractiveSpan(
    AnnotatedTextSegment segment,
    Brightness brightness,
    bool reduceMotion,
  ) {
    final palette = _highlightColorsForKind(segment.kind, brightness);
    final isSelected =
        (selectedSegmentId != null && selectedSegmentId == segment.id) ||
        (selectedPhraseKey != null &&
            selectedPhraseKey!.isNotEmpty &&
            selectedPhraseKey == segment.phraseKey);

    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTapSegment == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTapSegment!(segment);
              },
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: isSelected ? 1.0 : 0.0),
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (context, progress, child) {
            final activeBg = Color.lerp(
              palette.chipBg,
              palette.underline.withValues(
                alpha: brightness == Brightness.dark ? 0.34 : 0.24,
              ),
              progress,
            )!;
            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: activeBg,
                borderRadius: BorderRadius.circular(5),
                boxShadow: progress > 0.05
                    ? [
                        BoxShadow(
                          color: palette.underline.withValues(
                            alpha: 0.42 * progress,
                          ),
                          spreadRadius: 1.2 * progress,
                          blurRadius: 4 * progress,
                        ),
                      ]
                    : null,
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: child,
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 2.2,
                    child: Stack(
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            color: palette.underline.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: 0.35 + (0.65 * progress),
                          child: Container(
                            decoration: BoxDecoration(
                              color: palette.underline,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
          child: Text(
            segment.text,
            style: baseStyle.copyWith(
              color: palette.chipText,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
              height: 1.3,
            ),
          ),
        ),
      ),
    );
  }
}

class HighlightReasonCard extends StatelessWidget {
  const HighlightReasonCard({
    super.key,
    required this.segment,
    required this.onClose,
  });

  final AnnotatedTextSegment segment;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = _highlightColorsForKind(segment.kind, theme.brightness);

    return Container(
      key: const Key('highlight_reason_card'),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: palette.cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.cardBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: palette.dot,
                        shape: BoxShape.circle,
                      ),
                    ),
                    if (segment.label != null && segment.label!.isNotEmpty)
                      Text(
                        segment.label!,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: palette.cardText,
                        ),
                      ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surface.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        segment.text,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                if (segment.reason != null && segment.reason!.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    segment.reason!,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: palette.cardText.withValues(alpha: 0.92),
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            key: const Key('highlight_reason_close_button'),
            tooltip: 'Đóng giải thích cụm từ',
            onPressed: onClose,
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: Icon(
              Icons.close_rounded,
              size: 16,
              color: palette.cardText.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
    );
  }
}

class AnnotatedSensitiveMessageBox extends StatefulWidget {
  const AnnotatedSensitiveMessageBox({
    super.key,
    required this.rawText,
    this.sensitiveHighlights = const [],
    this.detectedUrls = const [],
    this.isOfficialUrl = false,
    this.detectedPhones = const [],
    this.isOfficialHotline = false,
    this.urgencyKeywords = const [],
    this.isSafeVerdict = false,
  });

  final String rawText;
  final List<SensitiveHighlight> sensitiveHighlights;
  final List<String> detectedUrls;
  final bool isOfficialUrl;
  final List<String> detectedPhones;
  final bool isOfficialHotline;
  final List<String> urgencyKeywords;
  final bool isSafeVerdict;

  @override
  State<AnnotatedSensitiveMessageBox> createState() =>
      _AnnotatedSensitiveMessageBoxState();
}

class _AnnotatedSensitiveMessageBoxState
    extends State<AnnotatedSensitiveMessageBox> {
  late List<AnnotatedTextSegment> _segments;
  String? _selectedId;

  @override
  void initState() {
    super.initState();
    _rebuildSegments(autoSelectFirst: true);
  }

  @override
  void didUpdateWidget(covariant AnnotatedSensitiveMessageBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rawText != widget.rawText ||
        oldWidget.sensitiveHighlights != widget.sensitiveHighlights ||
        oldWidget.detectedUrls != widget.detectedUrls ||
        oldWidget.detectedPhones != widget.detectedPhones ||
        oldWidget.urgencyKeywords != widget.urgencyKeywords ||
        oldWidget.isSafeVerdict != widget.isSafeVerdict ||
        oldWidget.isOfficialUrl != widget.isOfficialUrl ||
        oldWidget.isOfficialHotline != widget.isOfficialHotline) {
      _rebuildSegments(autoSelectFirst: true);
    }
  }

  void _rebuildSegments({required bool autoSelectFirst}) {
    _segments = buildAnnotatedTextSegments(
      widget.rawText,
      sensitiveHighlights: widget.sensitiveHighlights,
      detectedUrls: widget.detectedUrls,
      isOfficialUrl: widget.isOfficialUrl,
      detectedPhones: widget.detectedPhones,
      isOfficialHotline: widget.isOfficialHotline,
      urgencyKeywords: widget.urgencyKeywords,
      isSafeVerdict: widget.isSafeVerdict,
    );
    final interactive = _segments
        .where((seg) => seg.isInteractive)
        .toList(growable: false);
    if (autoSelectFirst) {
      _selectedId = interactive.firstOrNull?.id;
    } else if (_selectedId != null &&
        !interactive.any((seg) => seg.id == _selectedId)) {
      _selectedId = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.rawText.trim().isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final interactive = _segments
        .where((seg) => seg.isInteractive)
        .toList(growable: false);
    final activeSegment = interactive
        .where((seg) => seg.id == _selectedId)
        .firstOrNull;
    final baseStyle =
        theme.textTheme.bodyMedium?.copyWith(
          height: 1.65,
          color: colors.onSurface,
        ) ??
        TextStyle(fontSize: 14, height: 1.65, color: colors.onSurface);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Nội dung đã kiểm tra',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.onSurfaceVariant,
              ),
            ),
            if (interactive.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.touch_app_outlined,
                    size: 14,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '${interactive.length} cụm từ nổi bật · chạm để xem lý do',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1F2A40) : const Color(0xFFF4F6FA),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark ? const Color(0xFF30405C) : colors.outlineVariant,
            ),
          ),
          child: AnnotatedTextLine(
            segments: _segments,
            baseStyle: baseStyle,
            selectedSegmentId: activeSegment?.id,
            onTapSegment: (segment) {
              setState(() {
                _selectedId = _selectedId == segment.id ? null : segment.id;
              });
            },
          ),
        ),
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: activeSegment != null
              ? Padding(
                  key: ValueKey(activeSegment.id),
                  padding: const EdgeInsets.only(top: 10),
                  child: HighlightReasonCard(
                    segment: activeSegment,
                    onClose: () => setState(() => _selectedId = null),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class SensitiveKeywordChips extends StatelessWidget {
  const SensitiveKeywordChips({
    super.key,
    required this.highlights,
    required this.onTapHighlight,
    this.selectedPhraseKey,
  });

  final List<SensitiveHighlight> highlights;
  final String? selectedPhraseKey;
  final ValueChanged<SensitiveHighlight> onTapHighlight;

  @override
  Widget build(BuildContext context) {
    final unique = <String, SensitiveHighlight>{};
    for (final item in highlights) {
      if (isPlaceholderOrRedactedPhrase(item.phrase)) continue;
      unique.putIfAbsent(item.phraseKey, () => item);
    }
    if (unique.isEmpty) return const SizedBox.shrink();

    final brightness = Theme.of(context).brightness;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final highlight in unique.values)
          _KeywordChipItem(
            highlight: highlight,
            isSelected:
                selectedPhraseKey != null &&
                selectedPhraseKey == highlight.phraseKey,
            brightness: brightness,
            onTap: () => onTapHighlight(highlight),
          ),
      ],
    );
  }
}

class _KeywordChipItem extends StatelessWidget {
  const _KeywordChipItem({
    required this.highlight,
    required this.isSelected,
    required this.brightness,
    required this.onTap,
  });

  final SensitiveHighlight highlight;
  final bool isSelected;
  final Brightness brightness;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final kind = switch (highlight.severity) {
      HighlightSeverity.danger => AnnotatedSegmentKind.tier2Danger,
      HighlightSeverity.warning => AnnotatedSegmentKind.tier2Warning,
      HighlightSeverity.info => AnnotatedSegmentKind.tier2Info,
    };
    final palette = _highlightColorsForKind(kind, brightness);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('sensitive_keyword_chip_${highlight.phraseKey}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: palette.chipBg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isSelected ? palette.underline : palette.cardBorder,
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: palette.dot,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  highlight.phrase,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: palette.chipText,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
