import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum ScamShieldToastTone { success, warning, error, info }

abstract final class ScamShieldToast {
  static OverlayEntry? _activeEntry;

  static void dismiss() {
    final entry = _activeEntry;
    _activeEntry = null;
    if (entry != null && entry.mounted) {
      entry.remove();
    }
  }

  static void show(
    BuildContext context, {
    required String message,
    ScamShieldToastTone tone = ScamShieldToastTone.info,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(seconds: 4),
    double bottomOffset = 96,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      return;
    }

    dismiss();

    late final OverlayEntry entry;
    void removeEntry() {
      if (_activeEntry == entry) {
        _activeEntry = null;
      }
      if (entry.mounted) {
        entry.remove();
      }
    }

    entry = OverlayEntry(
      builder: (overlayContext) => _FloatingPillToast(
        message: message,
        tone: tone,
        actionLabel: actionLabel,
        onAction: onAction,
        duration: duration,
        bottomOffset: bottomOffset,
        onDismissed: removeEntry,
      ),
    );
    _activeEntry = entry;
    overlay.insert(entry);
  }
}

class _FloatingPillToast extends StatefulWidget {
  const _FloatingPillToast({
    required this.message,
    required this.tone,
    required this.duration,
    required this.bottomOffset,
    required this.onDismissed,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final ScamShieldToastTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration duration;
  final double bottomOffset;
  final VoidCallback onDismissed;

  @override
  State<_FloatingPillToast> createState() => _FloatingPillToastState();
}

class _FloatingPillToastState extends State<_FloatingPillToast>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  Timer? _autoDismissTimer;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 160),
    );
    _opacity = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.28),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));

    _autoDismissTimer = Timer(widget.duration, _dismissAnimated);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_dismissing && _controller.status == AnimationStatus.dismissed) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1.0;
      } else {
        _controller.forward();
      }
    }
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _dismissAnimated() async {
    if (_dismissing || !mounted) return;
    _dismissing = true;
    _autoDismissTimer?.cancel();
    if (!MediaQuery.disableAnimationsOf(context)) {
      await _controller.reverse();
    }
    if (mounted) {
      widget.onDismissed();
    }
  }

  void _handleDismissImmediate() {
    if (_dismissing) return;
    _dismissing = true;
    _autoDismissTimer?.cancel();
    widget.onDismissed();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final effectiveBottom = (keyboardInset > 0
        ? keyboardInset + 16
        : safeBottom + widget.bottomOffset);

    final palette = _toastPalette(widget.tone, isDark);

    return Positioned(
      left: 16,
      right: 16,
      bottom: effectiveBottom,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: FadeTransition(
            opacity: _opacity,
            child: SlideTransition(
              position: _slide,
              child: Dismissible(
                key: ValueKey('scamshield_toast_${widget.message.hashCode}'),
                direction: DismissDirection.horizontal,
                onDismissed: (_) => _handleDismissImmediate(),
                child: Semantics(
                  liveRegion: true,
                  child: Material(
                    color: Colors.transparent,
                    child: Container(
                      key: const Key('scamshield_floating_toast'),
                      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: palette.border, width: 1.1),
                        boxShadow: [
                          BoxShadow(
                            color: isDark
                                ? const Color(0x88000000)
                                : const Color(0x220F172A),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: palette.iconBg,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              palette.icon,
                              size: 16,
                              color: palette.iconFg,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              widget.message,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'sans-serif',
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                height: 1.35,
                                color: palette.text,
                              ),
                            ),
                          ),
                          if (widget.actionLabel != null &&
                              widget.onAction != null) ...[
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                widget.onAction?.call();
                                _dismissAnimated();
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: palette.actionFg,
                                backgroundColor: palette.iconBg,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                              child: Text(
                                widget.actionLabel!,
                                style: const TextStyle(
                                  fontFamily: 'sans-serif',
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Đóng thông báo',
                            onPressed: _dismissAnimated,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            icon: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: palette.text.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

typedef _ToastPalette = ({
  Color surface,
  Color border,
  Color text,
  Color iconBg,
  Color iconFg,
  Color actionFg,
  IconData icon,
});

_ToastPalette _toastPalette(ScamShieldToastTone tone, bool isDark) {
  return switch (tone) {
    ScamShieldToastTone.success => (
      surface: isDark ? const Color(0xFF0E2220) : const Color(0xFF0B132B),
      border: isDark ? const Color(0x6634D399) : const Color(0x5510B981),
      text: Colors.white,
      iconBg: const Color(0x2E10B981),
      iconFg: const Color(0xFF34D399),
      actionFg: const Color(0xFF6EE7B7),
      icon: Icons.check_circle_rounded,
    ),
    ScamShieldToastTone.warning => (
      surface: isDark ? const Color(0xFF261D0D) : const Color(0xFF1E1B16),
      border: isDark ? const Color(0x66FBBF24) : const Color(0x55F59E0B),
      text: Colors.white,
      iconBg: const Color(0x2EF59E0B),
      iconFg: const Color(0xFFFBBF24),
      actionFg: const Color(0xFFFDE68A),
      icon: Icons.warning_amber_rounded,
    ),
    ScamShieldToastTone.error => (
      surface: isDark ? const Color(0xFF2A1219) : const Color(0xFF231016),
      border: isDark ? const Color(0x66FB7185) : const Color(0x55F43F5E),
      text: Colors.white,
      iconBg: const Color(0x2EF43F5E),
      iconFg: const Color(0xFFFB7185),
      actionFg: const Color(0xFFFECDD3),
      icon: Icons.error_outline_rounded,
    ),
    ScamShieldToastTone.info => (
      surface: isDark ? const Color(0xFF162236) : const Color(0xFF0F172A),
      border: isDark ? const Color(0x4D94A3B8) : const Color(0x3394A3B8),
      text: Colors.white,
      iconBg: const Color(0x2934D399),
      iconFg: const Color(0xFF34D399),
      actionFg: const Color(0xFF6EE7B7),
      icon: Icons.info_outline_rounded,
    ),
  };
}
