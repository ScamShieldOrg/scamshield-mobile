import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'call_analysis_models.dart';

class CallAiAnalysisCard extends StatelessWidget {
  const CallAiAnalysisCard({
    super.key,
    required this.record,
    this.onRetry,
    this.retrying = false,
    this.actions,
    this.showEmptySummary = true,
    this.showDisclaimer = false,
  });

  final AnalyzedCallItem record;
  final VoidCallback? onRetry;
  final bool retrying;
  final Widget? actions;
  final bool showEmptySummary;
  final bool showDisclaimer;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final cardColor = isDark ? const Color(0xFF171F30) : colors.surface;
    final borderColor = isDark ? const Color(0xFF2B3850) : AppTheme.border;
    final secondaryInk = colors.onSurfaceVariant;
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
                if (record.status == CallAnalysisStatus.completed &&
                    record.riskScore.isFinite &&
                    (record.tierExecuted > 0 || !showEmptySummary))
                  Text(
                    record.tierExecuted > 0
                        ? 'Tầng ${record.tierExecuted} · ${record.riskScore.round()}%'
                        : '${record.riskScore.round()}/100',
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
            if (record.isAnalyzing)
              Builder(
                builder: (context) {
                  final pct = normalizeAnalysisProgressPercent(
                    record.uploadProgress,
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
                                formatAnalysisStageMessage(pct),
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
            else if (record.isFailed)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF3A1B1E)
                      : AppTheme.errorSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF6B2A30)
                        : AppTheme.errorBorder,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Không thể phân tích bản ghi âm này',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: isDark
                            ? const Color(0xFFFCA5A5)
                            : AppTheme.error,
                      ),
                    ),
                    if (record.errorMessage.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        record.errorMessage,
                        style: TextStyle(fontSize: 12.5, color: secondaryInk),
                      ),
                    ],
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: retrying ? null : onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(
                        retrying ? 'Đang gửi lại...' : 'Thử lại phân tích',
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              if (record.scamType.isNotEmpty &&
                  (record.isScamRisk || !showEmptySummary)) ...[
                Text(
                  record.scamType,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: record.isScamRisk
                        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
                        : colors.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              if (record.summary.isNotEmpty || showEmptySummary)
                Text(
                  record.summary.isNotEmpty
                      ? record.summary
                      : 'Chưa phát hiện dấu hiệu lừa đảo trong nội dung cuộc gọi.',
                  style: const TextStyle(fontSize: 14, height: 1.45),
                ),
              if (!showEmptySummary &&
                  record.summary.isEmpty &&
                  record.scamType.isEmpty &&
                  record.verdict != CallVerdict.none)
                Text(switch (record.verdict) {
                  CallVerdict.scamRisk => 'Có dấu hiệu lừa đảo',
                  CallVerdict.lowRisk => 'Rủi ro thấp',
                  _ => 'Chưa đủ căn cứ',
                }),
              if (record.evidence.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final cue in record.evidence)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF3E181E)
                              : AppTheme.errorSurface,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF6B2A30)
                                : AppTheme.errorBorder,
                          ),
                        ),
                        child: Text(
                          cue,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? const Color(0xFFFCA5A5)
                                : AppTheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (showDisclaimer &&
                  record.status == CallAnalysisStatus.completed) ...[
                Divider(height: 24, thickness: 1, color: borderColor),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline, size: 17, color: secondaryInk),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Kết quả do AI phân tích nên có thể mắc sai sót.',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: secondaryInk,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
            if (actions case final actions?) ...[
              const SizedBox(height: 12),
              actions,
            ],
          ],
        ),
      ),
    );
  }
}
