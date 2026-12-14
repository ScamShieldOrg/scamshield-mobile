import 'package:flutter/widgets.dart';

/// Animates the first appearance without replaying on background updates.
class TabContentReveal extends StatelessWidget {
  const TabContentReveal({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      duration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      tween: Tween(begin: reducedMotion ? 1.0 : 0.0, end: 1.0),
      child: child,
      builder: (_, progress, content) => Opacity(
        opacity: progress,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - progress)),
          child: content,
        ),
      ),
    );
  }
}
