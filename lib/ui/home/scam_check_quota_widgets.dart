import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/scam_check_service.dart';
import 'scam_check_web_theme.dart';

String formatQuotaResetTime(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return '00:00';
  final hasZone = RegExp(
    r'(?:Z|[+-]\d{2}:\d{2})$',
    caseSensitive: false,
  ).hasMatch(value);
  final parsed = DateTime.tryParse(hasZone ? value : '$value+07:00');
  if (parsed == null) return '00:00';
  final vn = parsed.toUtc().add(const Duration(hours: 7));
  final hh = vn.hour.toString().padLeft(2, '0');
  final mm = vn.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

class ScamCheckQuotaBadge extends StatelessWidget {
  const ScamCheckQuotaBadge({
    super.key,
    required this.isAuthenticated,
    required this.quota,
    required this.loading,
    required this.busy,
    required this.error,
    required this.onRefresh,
  });

  final bool isAuthenticated;
  final ScamCheckQuota? quota;
  final bool loading;
  final bool busy;
  final String? error;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final emerald = ScamCheckWebTheme.emerald(isDark);
    final mutedInk = ScamCheckWebTheme.mutedInk(isDark);
    final exhausted = quota != null && quota!.remaining <= 0 && error == null;
    final lowQuota = quota != null && quota!.remaining == 1 && error == null;
    final rankName = isAuthenticated ? quota?.rankName?.trim() : null;

    final dotColor = error != null || exhausted
        ? colors.error
        : lowQuota
        ? AppTheme.accentAmber
        : quota != null
        ? emerald
        : mutedInk.withValues(alpha: 0.5);

    final resetSuffix = quota?.resetsAt != null
        ? ' · Đặt lại ${formatQuotaResetTime(quota!.resetsAt)}'
        : '';
    final tooltip = quota != null
        ? '${rankName != null && rankName.isNotEmpty ? '$rankName · ' : ''}'
              'Còn ${quota!.remaining}/${quota!.limit} lượt hôm nay$resetSuffix. Chạm để làm mới.'
        : error != null
        ? 'Chưa tải được hạn mức. Chạm để thử lại.'
        : 'Đang tải hạn mức kiểm tra';

    final textColor = exhausted || error != null
        ? colors.error
        : lowQuota
        ? (isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309))
        : ScamCheckWebTheme.ink(isDark);

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        liveRegion: true,
        label: tooltip,
        child: InkWell(
          key: const Key('scam_check_quota_badge'),
          onTap: busy || loading ? null : onRefresh,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  quota != null
                      ? '${quota!.remaining}/${quota!.limit}'
                      : (loading ? '…' : '--'),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: textColor,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ScamCheckQuotaExhaustedBanner extends StatelessWidget {
  const ScamCheckQuotaExhaustedBanner({
    super.key,
    required this.isAuthenticated,
    required this.resetsAt,
    this.onOpenLogin,
  });

  final bool isAuthenticated;
  final String? resetsAt;
  final VoidCallback? onOpenLogin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1E170C) : const Color(0xFFFFFBEB);
    final border = isDark ? const Color(0x55FBBF24) : const Color(0x55D97706);
    final fg = isDark ? const Color(0xFFFDE68A) : const Color(0xFF78350F);
    final iconColor = isDark
        ? const Color(0xFFFBBF24)
        : const Color(0xFFB45309);

    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('scam_check_quota_exhausted_banner'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: border),
        ),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, size: 18, color: iconColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isAuthenticated
                    ? 'Hết lượt hôm nay · Đặt lại lúc ${formatQuotaResetTime(resetsAt)}'
                    : 'Hết lượt miễn phí · Đăng nhập để tiếp tục',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (!isAuthenticated && onOpenLogin != null) ...[
              const SizedBox(width: 8),
              FilledButton(
                onPressed: onOpenLogin,
                style: FilledButton.styleFrom(
                  backgroundColor: ScamCheckWebTheme.ctaBg(isDark),
                  foregroundColor: ScamCheckWebTheme.ctaFg(isDark),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                ),
                child: const Text('Đăng nhập'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
