import 'package:flutter/material.dart';

class ScrollFabVisibilityTracker {
  ScrollFabVisibilityTracker({
    bool initialExtended = true,
    this.collapseThreshold = 16.0,
    this.expandThreshold = 16.0,
    this.topSnapPixels = 8.0,
  }) : _isExtended = initialExtended;

  final double collapseThreshold;
  final double expandThreshold;
  final double topSnapPixels;

  bool _isExtended;
  double _accumulatedDelta = 0.0;

  bool get isExtended => _isExtended;

  bool reset({bool extended = true}) {
    _accumulatedDelta = 0.0;
    if (_isExtended == extended) {
      return false;
    }
    _isExtended = extended;
    return true;
  }

  bool handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }

    if (notification is ScrollStartNotification ||
        notification is ScrollEndNotification) {
      _accumulatedDelta = 0.0;
      return false;
    }

    if (notification is! ScrollUpdateNotification) {
      return false;
    }

    final metrics = notification.metrics;
    if (metrics.maxScrollExtent <= 0 || metrics.pixels <= topSnapPixels) {
      return reset(extended: true);
    }

    if (metrics.pixels > metrics.maxScrollExtent) {
      return false;
    }

    final delta = notification.scrollDelta;
    if (delta == null || delta == 0.0) {
      return false;
    }

    if ((delta > 0 && _accumulatedDelta < 0) ||
        (delta < 0 && _accumulatedDelta > 0)) {
      _accumulatedDelta = 0.0;
    }
    _accumulatedDelta += delta;

    if (_accumulatedDelta >= collapseThreshold && _isExtended) {
      _isExtended = false;
      _accumulatedDelta = 0.0;
      return true;
    }

    if (_accumulatedDelta <= -expandThreshold && !_isExtended) {
      _isExtended = true;
      _accumulatedDelta = 0.0;
      return true;
    }

    return false;
  }
}

class CollapsibleScrollFab extends StatefulWidget {
  const CollapsibleScrollFab({
    super.key,
    required this.isExtended,
    required this.onPressed,
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    this.tooltip,
    this.elevation = 3.0,
    this.borderRadius = 16.0,
  });

  final bool isExtended;
  final VoidCallback? onPressed;
  final Widget icon;
  final Widget label;
  final Color backgroundColor;
  final Color foregroundColor;
  final String? tooltip;
  final double elevation;
  final double borderRadius;

  @override
  State<CollapsibleScrollFab> createState() => _CollapsibleScrollFabState();
}

class _CollapsibleScrollFabState extends State<CollapsibleScrollFab>
    with SingleTickerProviderStateMixin {
  static const _expandDuration = Duration(milliseconds: 220);
  static const _collapseDuration = Duration(milliseconds: 200);

  late final AnimationController _controller;
  late final Animation<double> _sizeAnimation;
  late final Animation<double> _labelOpacityAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _expandDuration,
      reverseDuration: _collapseDuration,
      value: widget.isExtended ? 1.0 : 0.0,
    );
    _sizeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInOutCubic,
    );
    _labelOpacityAnimation = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.42, 1.0, curve: Curves.easeOut),
      reverseCurve: const Interval(0.45, 1.0, curve: Curves.easeIn),
    );
  }

  @override
  void didUpdateWidget(covariant CollapsibleScrollFab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isExtended == widget.isExtended) {
      return;
    }
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      _controller.value = widget.isExtended ? 1.0 : 0.0;
    } else if (widget.isExtended) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.borderRadius);
    final labelStyle =
        Theme.of(context).textTheme.labelLarge?.copyWith(
          color: widget.foregroundColor,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.1,
        ) ??
        TextStyle(
          color: widget.foregroundColor,
          fontWeight: FontWeight.w700,
          fontSize: 14,
          letterSpacing: 0.1,
        );

    Widget button = Material(
      color: widget.backgroundColor,
      elevation: widget.elevation,
      shadowColor: Colors.black.withValues(alpha: 0.24),
      shape: RoundedRectangleBorder(borderRadius: radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onPressed,
        borderRadius: radius,
        splashColor: widget.foregroundColor.withValues(alpha: 0.12),
        highlightColor: widget.foregroundColor.withValues(alpha: 0.06),
        child: SizedBox(
          height: 56,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconTheme(
                      data: IconThemeData(
                        color: widget.foregroundColor,
                        size: 24,
                      ),
                      child: widget.icon,
                    ),
                    ClipRect(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        widthFactor: _sizeAnimation.value.clamp(0.0, 1.0),
                        child: FadeTransition(
                          opacity: _labelOpacityAnimation,
                          child: child,
                        ),
                      ),
                    ),
                  ],
                );
              },
              child: ExcludeSemantics(
                excluding: !widget.isExtended,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 10, end: 4),
                  child: DefaultTextStyle(
                    style: labelStyle,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    child: widget.label,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }

    return Semantics(
      button: true,
      enabled: widget.onPressed != null,
      label: widget.tooltip,
      child: button,
    );
  }
}
