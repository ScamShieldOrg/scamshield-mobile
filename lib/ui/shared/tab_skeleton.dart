import 'package:flutter/material.dart';

class ShimmerSweep extends StatefulWidget {
  const ShimmerSweep({super.key, required this.child});

  final Widget child;

  @override
  State<ShimmerSweep> createState() => _ShimmerSweepState();
}

class _ShimmerSweepState extends State<ShimmerSweep>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = isDark
        ? const Color(0xFF1F2B42)
        : const Color(0xFFE5EAF2);
    final highlightColor = isDark
        ? const Color(0xFF334768)
        : const Color(0xFFF8FAFC);

    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final slide = -1.2 + (_controller.value * 2.4);
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (bounds) {
            return LinearGradient(
              begin: Alignment(slide - 0.8, -0.25),
              end: Alignment(slide + 0.8, 0.25),
              colors: [baseColor, highlightColor, baseColor],
              stops: const [0.15, 0.5, 0.85],
            ).createShader(bounds);
          },
          child: child,
        );
      },
    );
  }
}

class TabSkeleton extends StatelessWidget {
  const TabSkeleton({super.key, this.report = false, this.showHeader = false});

  final bool report;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final blockColor = isDark
        ? const Color(0xFF1F2B42)
        : const Color(0xFFE5EAF2);

    Widget block(double height, {double width = 1, double radius = 8}) =>
        FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: width,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: blockColor,
              borderRadius: BorderRadius.circular(radius),
            ),
          ),
        );

    return Semantics(
      label: 'Đang tải dữ liệu',
      liveRegion: true,
      excludeSemantics: true,
      child: ShimmerSweep(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: report ? 420 : 600),
            child: ListView(
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                if (report) ...[
                  block(200, radius: 24),
                  const SizedBox(height: 18),
                  block(48, radius: 14),
                  const SizedBox(height: 16),
                  block(16, width: .55),
                ] else if (showHeader) ...[
                  block(28, width: .78),
                  const SizedBox(height: 12),
                  block(48, radius: 16),
                  const SizedBox(height: 12),
                  block(36, radius: 18),
                ],
                for (var i = 0; i < (report ? 3 : 8); i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Row(
                      children: [
                        SizedBox(
                          width: report ? 22 : 44,
                          child: block(report ? 22 : 44, radius: 22),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            children: [
                              block(15, width: i.isEven ? .56 : .7),
                              const SizedBox(height: 9),
                              block(12, width: i.isEven ? .89 : .75),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                if (report) ...[
                  const Divider(height: 32),
                  block(16, width: .6),
                  const SizedBox(height: 16),
                  block(50, radius: 14),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
