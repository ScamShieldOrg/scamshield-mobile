import 'package:flutter/material.dart';

import '../../data/models/resource_entry.dart';
import 'public_report_evidence.dart';

class WarningDetails extends StatelessWidget {
  const WarningDetails({super.key, required this.entry, this.embedded = false});

  final ResourceEntry entry;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final updated = entry.date?.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final date = updated == null
        ? null
        : 'Cập nhật vào ${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(updated), alwaysUse24HourFormat: true)}, ${localizations.formatCompactDate(updated)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!embedded) ...[
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colors.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: colors.onErrorContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Chi tiết cảnh báo',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Đóng',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              colors.error.withValues(alpha: 0.10),
              colors.surface,
            ),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.typeLabel,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              SelectableText(
                entry.displayTitle,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: colors.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${entry.warnings} báo cáo đã được phê duyệt',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onErrorContainer,
                      ),
                    ),
                  ),
                  if (date != null)
                    Text(
                      date,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Detail(
                icon: Icons.category_outlined,
                label: 'Loại lừa đảo',
                value: entry.warningCategory.isEmpty
                    ? 'Chưa có thông tin về loại lừa đảo'
                    : entry.warningCategory,
              ),
              if (entry.warningCategoryDescription.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Divider(height: 1),
                const SizedBox(height: 12),
                _Detail(
                  icon: Icons.description_outlined,
                  label: 'Hành vi biểu hiện',
                  value: entry.warningCategoryDescription,
                ),
              ],
            ],
          ),
        ),
        if (entry.publicEvidenceId != null ||
            entry.publicReportDescription.isNotEmpty) ...[
          const SizedBox(height: 16),
          PublicReportEvidence(
            id: entry.publicEvidenceId,
            behaviorDescription: entry.publicReportDescription,
          ),
        ],
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: theme.colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              SelectableText(value, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ],
    );
  }
}
