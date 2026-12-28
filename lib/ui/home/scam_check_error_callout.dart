import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'scam_check_web_theme.dart';

class ScamCheckErrorCallout extends StatelessWidget {
  const ScamCheckErrorCallout({
    super.key,
    required this.title,
    required this.message,
    this.preserveDraftHint = false,
    this.isBusy = false,
    this.onRetry,
    this.onRefreshQuota,
  });

  final String title;
  final String message;
  final bool preserveDraftHint;
  final bool isBusy;
  final VoidCallback? onRetry;
  final VoidCallback? onRefreshQuota;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF28151A) : AppTheme.errorSurface;
    final border = isDark ? const Color(0x55F87171) : AppTheme.errorBorder;

    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('scam_check_error_callout'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 19,
                  color: colors.error,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colors.error,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        message,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: ScamCheckWebTheme.ink(isDark),
                          height: 1.35,
                        ),
                      ),
                      if (preserveDraftHint) ...[
                        const SizedBox(height: 3),
                        Text(
                          'Nội dung bạn nhập vẫn được giữ ở ô bên dưới.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: ScamCheckWebTheme.mutedInk(isDark),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (onRetry != null || onRefreshQuota != null) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (onRetry != null)
                    FilledButton.icon(
                      key: const Key('scam_check_retry_button'),
                      onPressed: isBusy ? null : onRetry,
                      style: FilledButton.styleFrom(
                        backgroundColor: ScamCheckWebTheme.ctaBg(isDark),
                        foregroundColor: ScamCheckWebTheme.ctaFg(isDark),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Thử lại'),
                    ),
                  if (onRefreshQuota != null)
                    OutlinedButton.icon(
                      onPressed: isBusy ? null : onRefreshQuota,
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Làm mới hạn mức'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
