import 'package:flutter/material.dart';

/// Design tokens extracted from Web's `scam-check-theme.ts` (Shield Emerald)
/// for the mobile Scam Check workspace.
abstract final class ScamCheckWebTheme {
  static Color canvasBg(bool isDark) =>
      isDark ? const Color(0xFF090F19) : const Color(0xFFEDF2F4);

  static Color cardSurface(bool isDark) =>
      isDark ? const Color(0xFF0B1320) : Colors.white;

  static Color composerSurface(bool isDark) =>
      isDark ? const Color(0xFF0F172A) : Colors.white;

  static Color subtleSurface(bool isDark) =>
      isDark ? const Color(0xFF131D31) : const Color(0xFFF8FBFC);

  static Color border(bool isDark) =>
      isDark ? const Color(0x2934D399) : const Color(0x1F0F172A);

  static Color focusBorder(bool isDark) =>
      isDark ? const Color(0x8C34D399) : const Color(0x8C059669);

  static Color emerald(bool isDark) =>
      isDark ? const Color(0xFF34D399) : const Color(0xFF059669);

  static Color emeraldStrong(bool isDark) =>
      isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857);

  static Color emeraldSoftBg(bool isDark) =>
      isDark ? const Color(0x2610B981) : const Color(0x1A10B981);

  static Color emeraldBorder(bool isDark) =>
      isDark ? const Color(0x4D34D399) : const Color(0x40059669);

  static Color ctaBg(bool isDark) =>
      isDark ? const Color(0xFF10B981) : const Color(0xFF0F172A);

  static Color ctaFg(bool isDark) =>
      isDark ? const Color(0xFF020617) : Colors.white;

  static Color ctaDisabledBg(bool isDark) =>
      isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);

  static Color ctaDisabledFg(bool isDark) =>
      isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);

  static Color ink(bool isDark) =>
      isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);

  static Color mutedInk(bool isDark) =>
      isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

  static List<BoxShadow> composerShadow(bool isDark, {bool focused = false}) {
    if (isDark) {
      return [
        BoxShadow(
          color: focused ? const Color(0x3810B981) : const Color(0x80000000),
          blurRadius: focused ? 28 : 22,
          offset: const Offset(0, 8),
        ),
      ];
    }
    return [
      BoxShadow(
        color: focused ? const Color(0x2610B981) : const Color(0x170F172A),
        blurRadius: focused ? 26 : 20,
        spreadRadius: focused ? 1 : -4,
        offset: const Offset(0, 8),
      ),
      const BoxShadow(
        color: Color(0x0D0F172A),
        blurRadius: 4,
        offset: Offset(0, 1),
      ),
    ];
  }

  static List<BoxShadow> cardShadow(bool isDark) => [
    BoxShadow(
      color: isDark ? const Color(0x55000000) : const Color(0x0F0F172A),
      blurRadius: 16,
      offset: const Offset(0, 4),
    ),
  ];
}
