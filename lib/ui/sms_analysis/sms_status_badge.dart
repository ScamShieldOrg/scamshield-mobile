import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'sms_analysis_models.dart';

class SmsStatusBadgeWidget extends StatelessWidget {
  const SmsStatusBadgeWidget({
    super.key,
    required this.badge,
    this.compact = true,
  });

  final SmsUiBadge badge;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = smsUiBadgeLabel(badge);

    final (
      Color bg,
      Color fg,
      Color border,
      IconData? icon,
      bool spinner,
    ) = switch (badge) {
      SmsUiBadge.scamRisk => (
        isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface,
        isDark ? const Color(0xFFFCA5A5) : AppTheme.error,
        isDark ? const Color(0xFF6B2A30) : AppTheme.errorBorder,
        Icons.gpp_bad_outlined,
        false,
      ),
      SmsUiBadge.safe => (
        isDark ? const Color(0xFF1D3352) : const Color(0xFFEAF3FF),
        isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid,
        isDark ? const Color(0xFF33527F) : const Color(0xFFBFD9FA),
        Icons.verified_user_outlined,
        false,
      ),
      SmsUiBadge.analyzing => (
        isDark ? const Color(0xFF1A2F4A) : const Color(0xFFE8F4FD),
        isDark ? AppTheme.shieldBlue : AppTheme.blue,
        isDark ? const Color(0xFF2D4C73) : const Color(0xFFB3DEF7),
        null,
        true,
      ),
      SmsUiBadge.unanalyzed => (
        isDark ? const Color(0xFF232D40) : AppTheme.muted,
        isDark ? const Color(0xFFAFBDD3) : AppTheme.mutedInk,
        isDark ? const Color(0xFF35435A) : AppTheme.border,
        Icons.help_outline_rounded,
        false,
      ),
    };

    final iconColor = badge == SmsUiBadge.safe && !isDark ? AppTheme.blue : fg;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 9 : 12,
        vertical: compact ? 3.5 : 5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (spinner) ...[
            SizedBox(
              width: compact ? 10 : 12,
              height: compact ? 10 : 12,
              child: CircularProgressIndicator(strokeWidth: 1.8, color: fg),
            ),
            const SizedBox(width: 6),
          ] else if (icon != null) ...[
            Icon(icon, size: compact ? 13 : 15, color: iconColor),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 11.5 : 12.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SmsSenderAvatar extends StatelessWidget {
  const SmsSenderAvatar({
    super.key,
    required this.displaySender,
    this.isScamRisk = false,
    this.radius = 22,
  });

  final String displaySender;
  final bool isScamRisk;
  final double radius;

  String? _extractInitials() {
    final trimmed = displaySender.trim();
    if (trimmed.isEmpty) return null;
    if (!RegExp(r'\p{L}', unicode: true).hasMatch(trimmed)) {
      return null;
    }
    final words = trimmed
        .split(RegExp(r'[\s\-_.]+'))
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
    if (words.isEmpty) return null;
    if (words.length == 1) {
      final chars = words.first.characters;
      return chars.take(2).toString().toUpperCase();
    }
    return '${words[0].characters.first}${words[1].characters.first}'
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isScamRisk
        ? (isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface)
        : (isDark ? const Color(0xFF22304A) : const Color(0xFFE7EDF7));
    final fg = isScamRisk
        ? (isDark ? const Color(0xFFFCA5A5) : AppTheme.error)
        : (isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid);

    final initials = _extractInitials();
    return CircleAvatar(
      radius: radius,
      backgroundColor: bg,
      foregroundColor: fg,
      child: isScamRisk
          ? Icon(Icons.gpp_bad_outlined, size: radius)
          : initials != null
          ? Text(
              initials,
              style: TextStyle(
                fontSize: radius * 0.62,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            )
          : Icon(Icons.sms_outlined, size: radius * 0.95),
    );
  }
}
