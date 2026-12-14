import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/my_report_models.dart';
import '../report/report_target_validation.dart';

String formatReportLabel(int rawId, {String? code}) {
  final match = RegExp(
    r'^#?(?:RPT-)?([0-9]+)$',
    caseSensitive: false,
  ).firstMatch(code?.trim() ?? '');
  final parsedId = int.tryParse(match?.group(1) ?? '') ?? 0;
  final number = rawId > 0 ? rawId : parsedId;
  return number > 0 ? 'Báo cáo $number' : 'Báo cáo';
}

typedef MyReportStatusPalette = ({
  Color foreground,
  Color background,
  Color border,
  Color dot,
});

/// Maps report statuses to their light and dark palettes.
MyReportStatusPalette statusPaletteFor(
  MyReportStatus status,
  Brightness brightness,
) {
  final isDark = brightness == Brightness.dark;
  return switch (status) {
    MyReportStatus.pending => (
      foreground: isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309),
      background: isDark ? const Color(0xFF332610) : const Color(0xFFFFFBEB),
      border: isDark ? const Color(0xFF6B4E1B) : const Color(0xFFFDE68A),
      dot: AppTheme.accentAmber,
    ),
    MyReportStatus.inReview => (
      foreground: isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8),
      background: isDark ? const Color(0xFF172554) : const Color(0xFFE8EEFF),
      border: isDark ? const Color(0xFF1E40AF) : const Color(0xFFBFDBFE),
      dot: isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
    ),
    MyReportStatus.approved => (
      foreground: isDark ? const Color(0xFF86EFAC) : const Color(0xFF166534),
      background: isDark ? const Color(0xFF142D21) : const Color(0xFFDCFCE7),
      border: isDark ? const Color(0xFF166534) : const Color(0xFFBBF7D0),
      dot: isDark ? const Color(0xFF86EFAC) : const Color(0xFF15803D),
    ),
    MyReportStatus.rejected => (
      foreground: isDark ? const Color(0xFFFCA5A5) : AppTheme.error,
      background: isDark ? const Color(0xFF3B1519) : AppTheme.errorSurface,
      border: isDark ? const Color(0xFF7F1D1D) : AppTheme.errorBorder,
      dot: isDark ? const Color(0xFFF87171) : AppTheme.error,
    ),
    MyReportStatus.withdrawn || MyReportStatus.all => (
      foreground: isDark ? const Color(0xFFAFBDD3) : AppTheme.mutedInk,
      background: isDark ? const Color(0xFF253047) : AppTheme.muted,
      border: isDark ? const Color(0xFF35435A) : AppTheme.border,
      dot: isDark ? const Color(0xFF94A3B8) : AppTheme.mutedInk,
    ),
  };
}

IconData targetTypeIcon(MyReportTargetType type) => switch (type) {
  MyReportTargetType.phone => Icons.phone_outlined,
  MyReportTargetType.bank => Icons.account_balance_outlined,
  MyReportTargetType.website => Icons.language_rounded,
  MyReportTargetType.telegram => Icons.send_outlined,
  MyReportTargetType.apk => Icons.android_outlined,
};

String formatReportTargetDisplay(String value, MyReportTargetType type) {
  final trimmed = value.trim();
  if (type != MyReportTargetType.phone || trimmed.isEmpty) {
    return trimmed;
  }
  if (RegExp(r'[A-Za-z*]').hasMatch(trimmed)) {
    return trimmed;
  }
  return formatReportPhoneInput(trimmed);
}

String formatVietnameseCount(int value) {
  final sign = value < 0 ? '-' : '';
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    final fromRight = digits.length - i;
    if (i > 0 && fromRight % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(digits[i]);
  }
  return '$sign$buffer';
}

String formatAccuracyRate(double value) {
  if (value % 1 == 0) {
    return '${value.toInt()}%';
  }
  return '${value.toStringAsFixed(1)}%';
}

String formatReportDateTime(DateTime? dateTime) {
  if (dateTime == null) return '---';
  final local = dateTime.toLocal();
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  final dd = local.day.toString().padLeft(2, '0');
  final mo = local.month.toString().padLeft(2, '0');
  return '$hh:$mm, $dd/$mo/${local.year}';
}
