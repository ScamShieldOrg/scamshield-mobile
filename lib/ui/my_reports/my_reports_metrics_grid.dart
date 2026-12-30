import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/my_report_models.dart';
import '../shared/tab_skeleton.dart';
import 'my_reports_formatting.dart';

class MyReportsMetricsGrid extends StatelessWidget {
  const MyReportsMetricsGrid({
    super.key,
    required this.metrics,
    this.isLoading = false,
  });

  final MyReportSummaryMetrics metrics;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final blueTint = isDark ? const Color(0xFF0C2D48) : const Color(0xFFE0F2FE);
    final blueFg = isDark ? AppTheme.shieldBlue : const Color(0xFF0369A1);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _MetricTile(
            isLoading: isLoading,
            label: 'Tổng báo cáo đã gửi',
            value: formatVietnameseCount(metrics.totalReports),
            caption:
                '+${formatVietnameseCount(metrics.recentReports7Days)} trong 7 ngày qua',
            icon: Icons.description_outlined,
            iconBg: blueTint,
            iconFg: blueFg,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MetricTile(
            isLoading: isLoading,
            label: 'Đã duyệt vào Blacklist',
            value: formatVietnameseCount(metrics.blacklistedCount),
            valueColor: blueFg,
            caption:
                'Bảo vệ ~${formatVietnameseCount(metrics.queriesProtected)} lượt tra cứu',
            icon: Icons.verified_user_outlined,
            iconBg: blueTint,
            iconFg: blueFg,
          ),
        ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.isLoading,
    required this.label,
    required this.value,
    required this.caption,
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    this.valueColor,
  });

  final bool isLoading;
  final String label;
  final String value;
  final String caption;
  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurfaceVariant,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 17, color: iconFg),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (isLoading)
            ShimmerSweep(
              child: Container(
                height: 28,
                width: 64,
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            )
          else
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.6,
                color: valueColor ?? colors.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          const SizedBox(height: 4),
          Text(
            isLoading ? 'Đang cập nhật...' : caption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: colors.onSurfaceVariant,
              height: 1.3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
