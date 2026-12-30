import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/user_quota_state.dart';

class AiQuotaBanner extends StatelessWidget {
  const AiQuotaBanner({super.key, this.usedCount, this.maxCount});

  /// Optional explicit overrides; when omitted, reads real quota from [UserQuotaState].
  final int? usedCount;
  final int? maxCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final quotaState = context.watch<UserQuotaState?>();
    final effectiveUsed = usedCount ?? quotaState?.quota?.used;
    final effectiveMax = maxCount ?? quotaState?.quota?.limit;
    final isLoading =
        usedCount == null &&
        maxCount == null &&
        (quotaState?.isLoading ?? false) &&
        effectiveUsed == null;
    final hasData = effectiveUsed != null && effectiveMax != null;

    double? progress;
    if (isLoading) {
      progress = null;
    } else if (hasData) {
      final safeMax = effectiveMax <= 0 ? 1 : effectiveMax;
      progress = (effectiveUsed.clamp(0, safeMax)) / safeMax;
    } else {
      progress = 0;
    }

    final ratio = progress ?? 0.0;
    final isExhausted = hasData && ratio >= 1.0;
    final isNearLimit = hasData && ratio >= 0.7 && !isExhausted;

    final (meterColor, badgeFg, badgeBg, badgeBorder, statusLabel) = isExhausted
        ? (
            isDark ? const Color(0xFFFB7185) : const Color(0xFFE11D48),
            isDark ? const Color(0xFFFECDD3) : const Color(0xFF9F1239),
            isDark ? const Color(0x2BF43F5E) : const Color(0xFFFFF1F2),
            isDark ? const Color(0x4DFB7185) : const Color(0xFFFECDD3),
            'Hết lượt',
          )
        : isNearLimit
        ? (
            isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
            isDark ? const Color(0xFFFDE68A) : const Color(0xFF92400E),
            isDark ? const Color(0x2BF59E0B) : const Color(0xFFFFFBEB),
            isDark ? const Color(0x4DFBBF24) : const Color(0xFFFDE68A),
            'Sắp đạt giới hạn',
          )
        : (
            isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
            isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857),
            isDark ? const Color(0x2610B981) : const Color(0xFFECFDF5),
            isDark ? const Color(0x4D34D399) : const Color(0xFFA7F3D0),
            null,
          );

    final trackColor = isDark
        ? const Color(0xFF25324B)
        : const Color(0xFFE8EEF5);
    final cardBorder = isExhausted || isNearLimit
        ? badgeBorder
        : colors.outlineVariant;

    return Card(
      margin: EdgeInsets.zero,
      color: colors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cardBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Icon(Icons.bolt_rounded, size: 15, color: meterColor),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Hạn mức tra cứu AI',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                if (statusLabel != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: badgeBorder),
                    ),
                    child: Text(
                      statusLabel,
                      style: TextStyle(
                        fontFamily: 'sans-serif',
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: badgeFg,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            if (isLoading)
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: null,
                  minHeight: 7,
                  backgroundColor: trackColor,
                  valueColor: AlwaysStoppedAnimation<Color>(meterColor),
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final targetWidth = constraints.maxWidth * ratio;
                  return Container(
                    height: 8,
                    decoration: BoxDecoration(
                      color: trackColor,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.centerLeft,
                    child: AnimatedContainer(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      width: targetWidth.clamp(0.0, constraints.maxWidth),
                      height: 8,
                      decoration: BoxDecoration(
                        color: meterColor,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  );
                },
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (isLoading)
                  Text(
                    'Đang tải...',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  )
                else if (hasData) ...[
                  Expanded(
                    child: Text(
                      'Đã dùng $effectiveUsed/$effectiveMax lượt hôm nay',
                      style: TextStyle(
                        fontFamily: 'sans-serif',
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Text(
                    '${(ratio * 100).round()}%',
                    style: TextStyle(
                      fontFamily: 'sans-serif',
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: meterColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ] else
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: quotaState?.refresh,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Chưa tải được',
                          style: TextStyle(
                            fontFamily: 'sans-serif',
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.refresh_rounded,
                          size: 14,
                          color: meterColor,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
