import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/resource_entry.dart';
import 'verified_resource_details.dart';
import 'warning_details.dart';

class ResourceCard extends StatelessWidget {
  const ResourceCard({super.key, required this.entry, required this.list});

  final ResourceEntry entry;
  final ResourceList list;

  bool get _isWarning => list == ResourceList.warnings;

  String? _dateLabel(BuildContext context) {
    final date = entry.date?.toLocal();
    if (date == null) return null;
    final localizations = MaterialLocalizations.of(context);
    final formatted = localizations.formatCompactDate(date);
    return _isWarning ? 'Cập nhật $formatted' : 'Xác thực $formatted';
  }

  void _showDetails(BuildContext context) {
    final date = _dateLabel(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: SizedBox(
            width: double.infinity,
            child: _isWarning
                ? WarningDetails(entry: entry)
                : VerifiedResourceDetails(entry: entry, date: date),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final date = _dateLabel(context);
    final verified = AppTheme.verifiedColors(theme.brightness);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showDetails(context),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _isWarning
                      ? colors.errorContainer
                      : verified.background,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  _isWarning
                      ? Icons.warning_amber_rounded
                      : Icons.verified_outlined,
                  color: _isWarning
                      ? colors.onErrorContainer
                      : verified.foreground,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.displayTitle,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (!_isWarning) ...[
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: verified.background,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'Đã xác minh',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: verified.foreground,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    if (_isWarning || date != null) ...[
                      const SizedBox(height: 8),
                      if (_isWarning)
                        Text(
                          entry.warningCategory.isEmpty
                              ? entry.typeLabel
                              : '${entry.typeLabel} · ${entry.warningCategory}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      if (date != null || _isWarning) const SizedBox(height: 4),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: [
                          if (_isWarning)
                            Text(
                              '${entry.warnings} lượt cảnh báo',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.error,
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
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
