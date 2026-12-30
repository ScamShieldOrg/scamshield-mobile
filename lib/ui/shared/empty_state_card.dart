import 'package:flutter/material.dart';

enum EmptyStateTone { neutral, error, emerald }

class EmptyStateCard extends StatelessWidget {
  const EmptyStateCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.tone = EmptyStateTone.neutral,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String description;
  final EmptyStateTone tone;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final (iconFg, iconBg, iconRing, cardBorder) = switch (tone) {
      EmptyStateTone.error =>
        isDark
            ? (
                const Color(0xFFFCA5A5),
                const Color(0x2BF43F5E),
                const Color(0x4DFB7185),
                const Color(0x4DFB7185),
              )
            : (
                const Color(0xFFDC2626),
                const Color(0xFFFEF2F2),
                const Color(0xFFFECACA),
                const Color(0xFFFECACA),
              ),
      EmptyStateTone.emerald =>
        isDark
            ? (
                const Color(0xFF34D399),
                const Color(0x2610B981),
                const Color(0x4D34D399),
                colors.outlineVariant,
              )
            : (
                const Color(0xFF059669),
                const Color(0xFFECFDF5),
                const Color(0xFFA7F3D0),
                colors.outlineVariant,
              ),
      EmptyStateTone.neutral =>
        isDark
            ? (
                const Color(0xFF34D399),
                const Color(0x1F10B981),
                const Color(0x3834D399),
                colors.outlineVariant,
              )
            : (
                const Color(0xFF059669),
                const Color(0xFFECFDF5),
                const Color(0xFFA7F3D0),
                colors.outlineVariant,
              ),
    };

    return Card(
      margin: EdgeInsets.zero,
      color: colors.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: cardBorder),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: iconBg,
                shape: BoxShape.circle,
                border: Border.all(color: iconRing, width: 1.2),
              ),
              child: Center(
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: iconFg.withValues(alpha: isDark ? 0.16 : 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 24, color: iconFg),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontFamily: 'sans-serif',
                fontWeight: FontWeight.w800,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              description,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'sans-serif',
                fontSize: 13.5,
                height: 1.45,
                color: colors.onSurfaceVariant,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: onAction,
                style: FilledButton.styleFrom(
                  backgroundColor: tone == EmptyStateTone.error
                      ? (isDark
                            ? const Color(0xFFFB7185)
                            : const Color(0xFFDC2626))
                      : (isDark
                            ? const Color(0xFF10B981)
                            : const Color(0xFF059669)),
                  foregroundColor: isDark
                      ? const Color(0xFF020617)
                      : Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: Icon(actionIcon ?? Icons.refresh_rounded, size: 18),
                label: Text(
                  actionLabel!,
                  style: const TextStyle(
                    fontFamily: 'sans-serif',
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
