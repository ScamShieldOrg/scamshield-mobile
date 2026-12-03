import 'package:flutter/material.dart';

import '../../data/models/my_report_models.dart';
import 'my_reports_formatting.dart';

enum MyReportCardAction { view, edit, withdraw }

class MyReportStatusBadge extends StatelessWidget {
  const MyReportStatusBadge({
    super.key,
    required this.status,
    this.useDetailLabel = false,
  });

  final MyReportStatus status;
  final bool useDetailLabel;

  @override
  Widget build(BuildContext context) {
    final palette = statusPaletteFor(status, Theme.of(context).brightness);
    final label = useDetailLabel ? status.badgeLabel : status.filterLabel;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6.5,
            height: 6.5,
            decoration: BoxDecoration(
              color: palette.dot,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: palette.foreground,
            ),
          ),
        ],
      ),
    );
  }
}

class MyReportCard extends StatelessWidget {
  const MyReportCard({
    super.key,
    required this.item,
    required this.onTap,
    required this.onAction,
  });

  final MyReportItem item;
  final VoidCallback onTap;
  final ValueChanged<MyReportCardAction> onAction;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final formattedTarget = formatReportTargetDisplay(
      item.targetValue,
      item.targetType,
    );

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          formatReportLabel(item.rawId, code: item.id),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: colors.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          item.submittedDate,
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  MyReportStatusBadge(
                    status: item.status,
                    useDetailLabel: true,
                  ),
                  PopupMenuButton<MyReportCardAction>(
                    tooltip:
                        'Quản lý ${formatReportLabel(item.rawId, code: item.id).toLowerCase()}',
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      color: colors.onSurfaceVariant,
                      size: 20,
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 36,
                      minHeight: 36,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onSelected: onAction,
                    itemBuilder: (menuContext) => [
                      const PopupMenuItem(
                        value: MyReportCardAction.view,
                        child: Row(
                          children: [
                            Icon(Icons.visibility_outlined, size: 18),
                            SizedBox(width: 10),
                            Text('Xem chi tiết'),
                          ],
                        ),
                      ),
                      if (item.isEditable) ...[
                        const PopupMenuItem(
                          value: MyReportCardAction.edit,
                          child: Row(
                            children: [
                              Icon(Icons.edit_outlined, size: 18),
                              SizedBox(width: 10),
                              Text('Chỉnh sửa'),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: MyReportCardAction.withdraw,
                          child: Row(
                            children: [
                              Icon(
                                Icons.undo_rounded,
                                size: 18,
                                color: colors.error,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'Thu hồi báo cáo',
                                style: TextStyle(
                                  color: colors.error,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: colors.secondaryContainer,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        targetTypeIcon(item.targetType),
                        size: 19,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            formattedTarget,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: colors.onSurface,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (item.targetSub.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              item.targetSub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _MetaChip(
                      label: item.category,
                      background: colors.secondaryContainer,
                      foreground: colors.onSecondaryContainer,
                    ),
                    _MetaChip(
                      icon: Icons.attach_file_rounded,
                      label: '${item.evidenceCount} minh chứng',
                      background: colors.secondaryContainer.withValues(
                        alpha: 0.65,
                      ),
                      foreground: colors.onSurfaceVariant,
                    ),
                    if (item.slaStatus != 'processing' &&
                        item.status != MyReportStatus.withdrawn)
                      _MetaChip(
                        icon: Icons.schedule_rounded,
                        label: item.slaTime,
                        background: colors.secondaryContainer.withValues(
                          alpha: 0.65,
                        ),
                        foreground: colors.onSurfaceVariant,
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({
    this.icon,
    required this.label,
    required this.background,
    required this.foreground,
  });

  final IconData? icon;
  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: foreground),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: foreground,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
