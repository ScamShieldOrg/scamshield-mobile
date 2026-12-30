import 'dart:async';

import 'package:flutter/material.dart';

import 'scam_check_validation.dart';
import 'scam_check_web_theme.dart';

class ScamCheckLoadingCard extends StatefulWidget {
  const ScamCheckLoadingCard({super.key, required this.inputType});

  final ScamCheckType inputType;

  @override
  State<ScamCheckLoadingCard> createState() => _ScamCheckLoadingCardState();
}

class _ScamCheckLoadingCardState extends State<ScamCheckLoadingCard>
    with SingleTickerProviderStateMixin {
  Timer? _timer;
  int _seconds = 0;
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _seconds++);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      if (_pulseController.isAnimating) {
        _pulseController.stop();
      }
      _pulseController.value = 0.5;
    } else if (!_pulseController.isAnimating) {
      _pulseController.repeat();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final emerald = ScamCheckWebTheme.emerald(isDark);
    final emeraldStrong = ScamCheckWebTheme.emeraldStrong(isDark);
    final ink = ScamCheckWebTheme.ink(isDark);
    final mutedInk = ScamCheckWebTheme.mutedInk(isDark);
    final aiEligible = widget.inputType == ScamCheckType.text;

    final headline = switch (widget.inputType) {
      ScamCheckType.phone => 'Đang tra cứu số điện thoại…',
      ScamCheckType.bankAccount => 'Đang tra cứu số tài khoản…',
      ScamCheckType.url => 'Đang kiểm tra đường dẫn…',
      ScamCheckType.text => 'Đang phân tích nội dung…',
    };

    final subtitle = !aiEligible
        ? 'Đối chiếu danh sách cảnh báo & danh bạ xác minh.'
        : _seconds >= 5
        ? 'Chuyên gia AI đang đối soát đa chiều (5–15 giây).'
        : 'Đang rà soát cảnh báo, đường dẫn và dấu hiệu thao túng.';

    final steps = aiEligible
        ? const [
            'Đối chiếu danh sách cảnh báo & danh bạ xác minh',
            'Phân tích chuyên sâu từ chuyên gia AI',
          ]
        : const ['Đối chiếu danh sách cảnh báo & danh bạ xác minh'];

    final activeIndex = aiEligible && _seconds >= 2 ? 1 : 0;
    final stepFraction = (activeIndex + 1) / steps.length;
    final thinkingCaption = aiEligible
        ? (activeIndex == 0
              ? 'Đang trích xuất chỉ số & kiểm tra danh bạ xác minh…'
              : 'Hội đồng chuyên gia AI đang tổng hợp chứng cứ…')
        : 'Đang truy vấn cơ sở dữ liệu cộng đồng…';

    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('scam_check_loading_card'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: ScamCheckWebTheme.cardSurface(isDark),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: ScamCheckWebTheme.emeraldBorder(isDark)),
          boxShadow: ScamCheckWebTheme.cardShadow(isDark),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _PulsingShieldBadge(
                  controller: _pulseController,
                  reduceMotion: reduceMotion,
                  emerald: emerald,
                  softBg: ScamCheckWebTheme.emeraldSoftBg(isDark),
                  borderColor: ScamCheckWebTheme.emeraldBorder(isDark),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            headline,
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: ink,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: ScamCheckWebTheme.emeraldSoftBg(isDark),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: ScamCheckWebTheme.emeraldBorder(isDark),
                              ),
                            ),
                            child: Text(
                              'Bước ${activeIndex + 1}/${steps.length}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: emeraldStrong,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mutedInk,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: ScamCheckWebTheme.subtleSurface(isDark),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: ScamCheckWebTheme.border(isDark)),
                  ),
                  child: Text(
                    '${_seconds}s',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      color: mutedInk,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _EmeraldGradientProgressTrack(
              controller: _pulseController,
              reduceMotion: reduceMotion,
              progress: stepFraction,
              emerald: emerald,
              emeraldStrong: emeraldStrong,
              trackBg: isDark
                  ? const Color(0xFF1E293B)
                  : const Color(0xFFE2E8F0),
            ),
            const SizedBox(height: 12),
            for (var index = 0; index < steps.length; index++) ...[
              if (index > 0) const SizedBox(height: 8),
              _LoadingStepRow(
                label: steps[index],
                state: index < activeIndex
                    ? _StepState.done
                    : index == activeIndex
                    ? _StepState.active
                    : _StepState.pending,
                accent: emerald,
                ink: ink,
                mutedInk: mutedInk,
                isDark: isDark,
                reduceMotion: reduceMotion,
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: ScamCheckWebTheme.subtleSurface(isDark),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: ScamCheckWebTheme.border(isDark)),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.auto_awesome_rounded,
                    size: 14,
                    color: emeraldStrong,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      thinkingCaption,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mutedInk,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PulsingShieldBadge extends StatelessWidget {
  const _PulsingShieldBadge({
    required this.controller,
    required this.reduceMotion,
    required this.emerald,
    required this.softBg,
    required this.borderColor,
  });

  final AnimationController controller;
  final bool reduceMotion;
  final Color emerald;
  final Color softBg;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 38,
      height: 38,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (!reduceMotion)
            AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                final t = controller.value;
                final scale = 0.88 + (0.28 * t);
                final opacity = (1.0 - t).clamp(0.0, 1.0) * 0.45;
                return Transform.scale(
                  scale: scale,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: emerald.withValues(alpha: opacity),
                        width: 2,
                      ),
                    ),
                  ),
                );
              },
            ),
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: softBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor),
            ),
            child: Center(
              child: reduceMotion
                  ? Icon(Icons.shield_outlined, size: 18, color: emerald)
                  : SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: emerald,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmeraldGradientProgressTrack extends StatelessWidget {
  const _EmeraldGradientProgressTrack({
    required this.controller,
    required this.reduceMotion,
    required this.progress,
    required this.emerald,
    required this.emeraldStrong,
    required this.trackBg,
  });

  final AnimationController controller;
  final bool reduceMotion;
  final double progress;
  final Color emerald;
  final Color emeraldStrong;
  final Color trackBg;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final targetWidth = (constraints.maxWidth * progress).clamp(
            24.0,
            constraints.maxWidth,
          );
          return Container(
            height: 6,
            color: trackBg,
            alignment: Alignment.centerLeft,
            child: AnimatedContainer(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 360),
              curve: Curves.easeOutCubic,
              width: targetWidth,
              height: 6,
              child: reduceMotion
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: emerald,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    )
                  : AnimatedBuilder(
                      animation: controller,
                      builder: (context, _) {
                        final shift = -1.0 + (controller.value * 2.0);
                        return DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            gradient: LinearGradient(
                              begin: Alignment(shift - 0.6, 0),
                              end: Alignment(shift + 0.6, 0),
                              colors: [
                                emerald,
                                const Color(0xFF6EE7B7),
                                emeraldStrong,
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          );
        },
      ),
    );
  }
}

enum _StepState { done, active, pending }

class _LoadingStepRow extends StatelessWidget {
  const _LoadingStepRow({
    required this.label,
    required this.state,
    required this.accent,
    required this.ink,
    required this.mutedInk,
    required this.isDark,
    required this.reduceMotion,
  });

  final String label;
  final _StepState state;
  final Color accent;
  final Color ink;
  final Color mutedInk;
  final bool isDark;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusText = switch (state) {
      _StepState.done => 'Hoàn tất',
      _StepState.active => 'Đang xử lý',
      _StepState.pending => 'Chờ',
    };

    return Row(
      children: [
        switch (state) {
          _StepState.done => Icon(
            Icons.check_circle_rounded,
            size: 16,
            color: accent,
          ),
          _StepState.active =>
            reduceMotion
                ? Icon(Icons.radio_button_checked, size: 16, color: accent)
                : SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: accent,
                    ),
                  ),
          _StepState.pending => Icon(
            Icons.schedule_rounded,
            size: 16,
            color: mutedInk,
          ),
        },
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: state == _StepState.pending ? mutedInk : ink,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: state == _StepState.active
                ? ScamCheckWebTheme.emeraldSoftBg(isDark)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            statusText,
            style: theme.textTheme.labelSmall?.copyWith(
              color: state == _StepState.active ? accent : mutedInk,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}
