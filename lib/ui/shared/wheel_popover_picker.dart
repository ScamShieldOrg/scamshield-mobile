import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';

@immutable
final class IosWheelItemTransform {
  const IosWheelItemTransform({
    required this.opacity,
    required this.scale,
    required this.rotateX,
    required this.zScale,
  });

  final double opacity;
  final double scale;
  final double rotateX;
  final double zScale;
}

IosWheelItemTransform computeIosWheelTransform({
  required double delta,
  required int visibleItems,
  required double itemHeight,
  double perspective = 1600.0,
}) {
  assert(visibleItems > 0 && itemHeight > 0 && perspective > 0);
  final radiusRel = visibleItems * 0.5;
  final radius = radiusRel * itemHeight;
  final clampedY = (delta / radiusRel).clamp(-1.0, 1.0);
  final rotateX = math.asin(clampedY);
  final z = radius * math.cos(rotateX) - radius;
  final zScale = perspective / (perspective - z);
  final absRatio = (delta.abs() / radiusRel).clamp(0.0, 1.0);
  final opacity = 1.0 - 0.80 * absRatio;
  final scale = 1.0 - 0.34 * absRatio;

  return IosWheelItemTransform(
    opacity: opacity,
    scale: scale,
    rotateX: rotateX,
    zScale: zScale,
  );
}

enum _WheelInteractionMode { tapOpen, holdScrub }

final class _ActiveWheelSession<T> {
  _ActiveWheelSession({
    required this.mode,
    required this.initialValue,
    required this.currentValue,
    required this.entry,
    required this.wheelController,
    required this.wheelFocusNode,
    required this.holdStartGlobalY,
    required this.lastGlobalY,
    required this.virtualOffset,
    required this.holdMoved,
  });

  _WheelInteractionMode mode;
  final T initialValue;
  T currentValue;
  final OverlayEntry entry;
  final ScrollController wheelController;
  final FocusNode wheelFocusNode;
  double holdStartGlobalY;
  double lastGlobalY;
  double virtualOffset;
  bool holdMoved;
}

final class _IosWheelSnapScrollPhysics extends ScrollPhysics {
  const _IosWheelSnapScrollPhysics({required this.itemExtent, super.parent});

  static const _velocityProjectionSeconds = 0.2;

  final double itemExtent;

  @override
  _IosWheelSnapScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _IosWheelSnapScrollPhysics(
      itemExtent: itemExtent,
      parent: buildParent(ancestor),
    );
  }

  double _targetPixels(ScrollMetrics position, double velocity) {
    final target = position.pixels + velocity * _velocityProjectionSeconds;
    final snapped = (target / itemExtent).roundToDouble() * itemExtent;
    return snapped.clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }

    final tolerance = toleranceFor(position);
    final target = _targetPixels(position, velocity);
    if ((target - position.pixels).abs() <= tolerance.distance) {
      return null;
    }

    return ScrollSpringSimulation(
      spring,
      position.pixels,
      target,
      velocity,
      tolerance: tolerance,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}

class WheelPopoverPicker<T> extends StatefulWidget {
  const WheelPopoverPicker({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    required this.itemLabelBuilder,
    required this.triggerLabelBuilder,
    required this.semanticsLabel,
    this.onPreviewChanged,
    this.enabled = true,
    this.popoverWidth = 136.0,
    this.scrubStepPixels = 28.0,
    this.itemFontSize = 16.0,
    this.wheelLeft,
    this.wheelWidth,
    this.suffixText,
    this.pageStep = 1,
    this.triggerKey,
    this.valueKey,
    this.backdropKey,
    this.popoverKey,
    this.wheelKey,
    this.debugLabelPrefix = 'wheel_popover_picker',
  }) : assert(items.length > 0);

  final List<T> items;
  final T value;
  final ValueChanged<T> onChanged;
  final ValueChanged<T>? onPreviewChanged;
  final String Function(T item) itemLabelBuilder;
  final String Function(T item) triggerLabelBuilder;
  final String semanticsLabel;
  final bool enabled;
  final double popoverWidth;
  final double scrubStepPixels;
  final double itemFontSize;
  final double? wheelLeft;
  final double? wheelWidth;
  final String? suffixText;
  final int pageStep;
  final Key? triggerKey;
  final Key? valueKey;
  final Key? backdropKey;
  final Key? popoverKey;
  final Key? wheelKey;
  final String debugLabelPrefix;

  @override
  State<WheelPopoverPicker<T>> createState() => _WheelPopoverPickerState<T>();
}

class _WheelPopoverPickerState<T> extends State<WheelPopoverPicker<T>> {
  static const _itemExtent = 36.0;
  static const _visibleRows = 5;
  static const _sideRowCount = _visibleRows ~/ 2;
  static const _viewportHeight = _itemExtent * _visibleRows;
  static const _perspective = 1600.0;
  static const _edgeMargin = 12.0;
  static const _holdMoveThreshold = 6.0;
  static const _entranceDuration = Duration(milliseconds: 140);
  static const _tapScrollDuration = Duration(milliseconds: 220);
  static const _snapCurve = Cubic(0.22, 1, 0.36, 1);

  final _triggerBoxKey = GlobalKey();
  late final FocusNode _triggerFocusNode = FocusNode(
    debugLabel: '${widget.debugLabelPrefix}_trigger',
  );
  bool _triggerFocused = false;
  _ActiveWheelSession<T>? _session;

  int get _itemCount => widget.items.length;

  int _indexOf(T value) {
    final idx = widget.items.indexOf(value);
    return idx >= 0 ? idx : 0;
  }

  T _itemAt(int index) {
    return widget.items[index.clamp(0, _itemCount - 1)];
  }

  void _disposeSession(_ActiveWheelSession<T> session) {
    session.wheelController.removeListener(_handleWheelScroll);
    session.entry.remove();
    session.wheelController.dispose();
    session.wheelFocusNode.dispose();
  }

  @override
  void didUpdateWidget(covariant WheelPopoverPicker<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _session != null) {
      _closeSession(commit: false);
    }
  }

  @override
  void dispose() {
    final session = _session;
    if (session != null) {
      _session = null;
      _disposeSession(session);
    }
    _triggerFocusNode.dispose();
    super.dispose();
  }

  void _handleWheelScroll() {
    final session = _session;
    if (session == null || !session.wheelController.hasClients) return;
    final offset = session.wheelController.offset;
    session.virtualOffset = offset;
    final index = (offset / _itemExtent).round().clamp(0, _itemCount - 1);
    _updateSessionValue(_itemAt(index));
  }

  void _openSession({
    required _WheelInteractionMode mode,
    required double holdStartGlobalY,
  }) {
    if (!widget.enabled || _session != null) return;
    final overlayState = Overlay.of(context, rootOverlay: true);
    final triggerBox =
        _triggerBoxKey.currentContext?.findRenderObject() as RenderBox?;
    final overlayBox = overlayState.context.findRenderObject() as RenderBox?;
    if (triggerBox == null ||
        overlayBox == null ||
        !triggerBox.attached ||
        !overlayBox.attached) {
      return;
    }

    final initialIndex = _indexOf(widget.value);
    final initialValue = _itemAt(initialIndex);
    final initialOffset = initialIndex * _itemExtent;
    final pillTopLeft = triggerBox.localToGlobal(
      Offset.zero,
      ancestor: overlayBox,
    );
    final pillSize = triggerBox.size;
    final pillCenterY = pillTopLeft.dy + pillSize.height / 2;
    final pillRight = pillTopLeft.dx + pillSize.width;

    final safePadding = MediaQuery.paddingOf(overlayState.context);
    final bottomInset = MediaQuery.viewInsetsOf(overlayState.context).bottom;
    final overlaySize = overlayBox.size;
    final minLeft = safePadding.left + _edgeMargin;
    final maxLeft = math.max(
      minLeft,
      overlaySize.width - safePadding.right - _edgeMargin - widget.popoverWidth,
    );
    final minTop = safePadding.top + _edgeMargin;
    final maxTop = math.max(
      minTop,
      overlaySize.height -
          math.max(safePadding.bottom, bottomInset) -
          _edgeMargin -
          _viewportHeight,
    );

    final anchorLeft = (pillRight - widget.popoverWidth).clamp(
      minLeft,
      maxLeft,
    );
    final anchorTop = (pillCenterY - _viewportHeight / 2).clamp(minTop, maxTop);

    final wheelController = ScrollController(
      initialScrollOffset: initialOffset,
    );
    wheelController.addListener(_handleWheelScroll);
    final wheelFocusNode = FocusNode(
      debugLabel: '${widget.debugLabelPrefix}_wheel',
    );

    final entry = OverlayEntry(
      builder: (overlayContext) => _buildPopoverOverlay(
        overlayContext,
        anchorLeft: anchorLeft,
        anchorTop: anchorTop,
      ),
    );
    _session = _ActiveWheelSession<T>(
      mode: mode,
      initialValue: initialValue,
      currentValue: initialValue,
      entry: entry,
      wheelController: wheelController,
      wheelFocusNode: wheelFocusNode,
      holdStartGlobalY: holdStartGlobalY,
      lastGlobalY: holdStartGlobalY,
      virtualOffset: initialOffset,
      holdMoved: false,
    );
    overlayState.insert(entry);
    if (mounted) {
      setState(() {});
    }
    if (mode == _WheelInteractionMode.tapOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_session?.wheelFocusNode == wheelFocusNode) {
          wheelFocusNode.requestFocus();
        }
      });
    }
  }

  void _updateSessionValue(T nextValue) {
    final session = _session;
    if (session == null || nextValue == session.currentValue) return;
    session.currentValue = nextValue;
    HapticFeedback.selectionClick();
    widget.onPreviewChanged?.call(nextValue);
  }

  void _closeSession({required bool commit, bool restoreTriggerFocus = false}) {
    final session = _session;
    if (session == null) return;
    _session = null;
    _disposeSession(session);
    if (mounted) {
      setState(() {});
    }

    if (!commit) {
      widget.onPreviewChanged?.call(session.initialValue);
    } else if (session.currentValue != session.initialValue) {
      HapticFeedback.lightImpact();
      widget.onChanged(session.currentValue);
    }

    if (restoreTriggerFocus && mounted) {
      _triggerFocusNode.requestFocus();
    }
  }

  void _selectSessionIndex(int targetIndex) {
    final session = _session;
    if (session == null) return;
    final clampedIndex = targetIndex.clamp(0, _itemCount - 1);
    final nextValue = _itemAt(clampedIndex);
    final targetOffset = clampedIndex * _itemExtent;
    session.virtualOffset = targetOffset;
    _updateSessionValue(nextValue);
    if (session.wheelController.hasClients) {
      session.wheelController.jumpTo(targetOffset);
    }
    session.entry.markNeedsBuild();
  }

  void _stepSessionIndex(int delta) {
    final session = _session;
    if (session == null) return;
    _selectSessionIndex(_indexOf(session.currentValue) + delta);
  }

  KeyEventResult _handleTriggerKeyEvent(FocusNode node, KeyEvent event) {
    if (!widget.enabled) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) {
        _handleTap();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft) {
      if (_session == null) {
        _handleTap();
      }
      _stepSessionIndex(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowRight) {
      if (_session == null) {
        _handleTap();
      }
      _stepSessionIndex(1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleWheelKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft) {
      _stepSessionIndex(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowRight) {
      _stepSessionIndex(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      _stepSessionIndex(-widget.pageStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      _stepSessionIndex(widget.pageStep);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      _selectSessionIndex(0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      _selectSessionIndex(_itemCount - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) {
        _closeSession(commit: true, restoreTriggerFocus: true);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) {
        _closeSession(commit: false, restoreTriggerFocus: true);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleTap() {
    if (!widget.enabled || _session != null) return;
    HapticFeedback.selectionClick();
    _openSession(mode: _WheelInteractionMode.tapOpen, holdStartGlobalY: 0);
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (!widget.enabled || _session != null) return;
    HapticFeedback.mediumImpact();
    _openSession(
      mode: _WheelInteractionMode.holdScrub,
      holdStartGlobalY: details.globalPosition.dy,
    );
  }

  void _handleLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    final session = _session;
    if (session == null || session.mode != _WheelInteractionMode.holdScrub) {
      return;
    }

    final currentY = details.globalPosition.dy;
    if (!session.holdMoved &&
        (currentY - session.holdStartGlobalY).abs() >= _holdMoveThreshold) {
      session.holdMoved = true;
    }

    final deltaOffset =
        (session.lastGlobalY - currentY) *
        (_itemExtent / widget.scrubStepPixels);
    session.lastGlobalY = currentY;
    final maxOffset = (_itemCount - 1) * _itemExtent;
    session.virtualOffset = (session.virtualOffset + deltaOffset).clamp(
      0.0,
      maxOffset,
    );

    if (session.wheelController.hasClients) {
      session.wheelController.jumpTo(session.virtualOffset);
    } else {
      final nextIndex = (session.virtualOffset / _itemExtent).round().clamp(
        0,
        _itemCount - 1,
      );
      _updateSessionValue(_itemAt(nextIndex));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_session == session &&
            session.mode == _WheelInteractionMode.holdScrub &&
            session.wheelController.hasClients) {
          session.wheelController.jumpTo(session.virtualOffset);
        }
      });
    }
  }

  void _handleLongPressEnd(LongPressEndDetails _) {
    final session = _session;
    if (session == null || session.mode != _WheelInteractionMode.holdScrub) {
      return;
    }

    if (session.holdMoved || session.currentValue != session.initialValue) {
      _closeSession(commit: true);
      return;
    }

    session.mode = _WheelInteractionMode.tapOpen;
    final targetOffset = _indexOf(session.currentValue) * _itemExtent;
    if (session.wheelController.hasClients) {
      session.wheelController.jumpTo(targetOffset);
    }
    session.entry.markNeedsBuild();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_session == session &&
          session.mode == _WheelInteractionMode.tapOpen) {
        session.wheelFocusNode.requestFocus();
      }
    });
  }

  void _handleLongPressCancel() {
    final session = _session;
    if (session == null || session.mode != _WheelInteractionMode.holdScrub) {
      return;
    }
    _closeSession(commit: false);
  }

  void _handleWheelItemTap(int index, T item) {
    final session = _session;
    if (session == null || session.mode != _WheelInteractionMode.tapOpen) {
      return;
    }
    if (item == session.currentValue) {
      _closeSession(commit: true);
      return;
    }
    if (!session.wheelController.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      session.wheelController.jumpTo(index * _itemExtent);
    } else {
      session.wheelController.animateTo(
        index * _itemExtent,
        duration: _tapScrollDuration,
        curve: _snapCurve,
      );
    }
  }

  Widget _buildWheelItem({
    required _ActiveWheelSession<T> session,
    required int index,
    required Color selectedFg,
    required Color unselectedFg,
  }) {
    final item = _itemAt(index);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _handleWheelItemTap(index, item),
      child: AnimatedBuilder(
        animation: session.wheelController,
        builder: (context, _) {
          final scrollIndex = session.wheelController.hasClients
              ? session.wheelController.offset / _itemExtent
              : session.virtualOffset / _itemExtent;
          final delta = index - scrollIndex;
          final transform = computeIosWheelTransform(
            delta: delta,
            visibleItems: _visibleRows,
            itemHeight: _itemExtent,
            perspective: _perspective,
          );
          final totalScale = transform.scale * transform.zScale;
          final matrix = Matrix4.identity()
            ..setEntry(3, 2, 1 / _perspective)
            ..rotateX(transform.rotateX)
            ..multiply(Matrix4.diagonal3Values(totalScale, totalScale, 1.0));
          final focus = (1.0 - delta.abs()).clamp(0.0, 1.0);
          final isSelected = delta.abs() < 0.5;
          final foreground = Color.lerp(unselectedFg, selectedFg, focus)!;

          final itemWidget = Opacity(
            opacity: transform.opacity,
            child: Transform(
              alignment: Alignment.center,
              transform: matrix,
              child: Center(
                child: Text(
                  widget.itemLabelBuilder(item),
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: widget.itemFontSize,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: foreground,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          );

          if (widget.wheelLeft != null && widget.wheelWidth != null) {
            return Padding(
              padding: EdgeInsets.only(left: widget.wheelLeft!),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(width: widget.wheelWidth!, child: itemWidget),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: itemWidget,
          );
        },
      ),
    );
  }

  Widget _buildPopoverOverlay(
    BuildContext overlayContext, {
    required double anchorLeft,
    required double anchorTop,
  }) {
    final session = _session;
    if (session == null) return const SizedBox.shrink();

    final isDark = Theme.of(overlayContext).brightness == Brightness.dark;
    final surfaceColor = isDark ? const Color(0xFF1E293D) : Colors.white;
    final borderColor = isDark ? const Color(0xFF3E557B) : AppTheme.border;
    final shadowColor = AppTheme.navy.withValues(alpha: isDark ? 0.52 : 0.16);
    final highlightBg = isDark
        ? const Color(0xFF9ACCFF).withValues(alpha: 0.12)
        : AppTheme.blue.withValues(alpha: 0.08);
    final highlightDivider = isDark
        ? const Color(0xFF9ACCFF).withValues(alpha: 0.22)
        : AppTheme.navy.withValues(alpha: 0.12);
    final selectedFg = isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid;
    final unselectedFg = isDark ? const Color(0xFFAFBDD3) : AppTheme.mutedInk;
    final highlightTop = (_viewportHeight - _itemExtent) / 2;

    return IgnorePointer(
      ignoring: session.mode == _WheelInteractionMode.holdScrub,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: widget.backdropKey,
              behavior: HitTestBehavior.opaque,
              onTap: () => _closeSession(commit: true),
            ),
          ),
          Positioned(
            left: anchorLeft,
            top: anchorTop,
            width: widget.popoverWidth,
            height: _viewportHeight,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0.0, end: 1.0),
              duration: MediaQuery.disableAnimationsOf(overlayContext)
                  ? Duration.zero
                  : _entranceDuration,
              curve: Curves.easeOutCubic,
              builder: (context, progress, child) {
                final scale = 0.90 + 0.10 * progress;
                return Opacity(
                  opacity: progress,
                  child: Transform.scale(
                    scale: scale,
                    alignment: Alignment.centerRight,
                    child: child,
                  ),
                );
              },
              child: Focus(
                focusNode: session.wheelFocusNode,
                autofocus: session.mode == _WheelInteractionMode.tapOpen,
                onKeyEvent: _handleWheelKeyEvent,
                child: Container(
                  key: widget.popoverKey,
                  decoration: BoxDecoration(
                    color: surfaceColor,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: shadowColor,
                        blurRadius: 22,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: borderColor),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Material(
                      type: MaterialType.transparency,
                      child: Stack(
                        children: [
                          Positioned(
                            left: 8,
                            right: 8,
                            top: highlightTop,
                            height: _itemExtent,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: highlightBg,
                                  border: Border.symmetric(
                                    horizontal: BorderSide(
                                      color: highlightDivider,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned.fill(
                            child: ScrollConfiguration(
                              behavior: ScrollConfiguration.of(
                                overlayContext,
                              ).copyWith(scrollbars: false, overscroll: false),
                              child: ListView.builder(
                                key: widget.wheelKey,
                                controller: session.wheelController,
                                itemExtent: _itemExtent,
                                padding: const EdgeInsets.symmetric(
                                  vertical: _itemExtent * _sideRowCount,
                                ),
                                physics: const _IosWheelSnapScrollPhysics(
                                  itemExtent: _itemExtent,
                                  parent: ClampingScrollPhysics(),
                                ),
                                itemCount: _itemCount,
                                itemBuilder: (context, index) =>
                                    _buildWheelItem(
                                      session: session,
                                      index: index,
                                      selectedFg: selectedFg,
                                      unselectedFg: unselectedFg,
                                    ),
                              ),
                            ),
                          ),
                          if (widget.suffixText != null &&
                              widget.wheelLeft != null &&
                              widget.wheelWidth != null)
                            Positioned(
                              left: widget.wheelLeft! + widget.wheelWidth!,
                              right: 12,
                              top: highlightTop,
                              height: _itemExtent,
                              child: IgnorePointer(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    widget.suffixText!,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.fade,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w600,
                                      color: selectedFg,
                                    ),
                                  ),
                                ),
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
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fillColor = isDark
        ? const Color(0xFF1D3352)
        : const Color(0xFFEAF3FF);
    final borderColor = isDark
        ? const Color(0xFF355682)
        : const Color(0xFFC7DFFF);
    final foregroundColor = isDark ? const Color(0xFF9ACCFF) : AppTheme.navyMid;
    final displayText = widget.triggerLabelBuilder(widget.value);

    return PopScope(
      canPop: _session == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _session != null) {
          _closeSession(commit: false, restoreTriggerFocus: true);
        }
      },
      child: Semantics(
        button: true,
        enabled: widget.enabled,
        focusable: widget.enabled,
        focused: _triggerFocused,
        label: widget.semanticsLabel,
        value: displayText,
        child: Focus(
          focusNode: _triggerFocusNode,
          canRequestFocus: widget.enabled,
          onFocusChange: (focused) {
            if (_triggerFocused == focused) return;
            setState(() => _triggerFocused = focused);
          },
          onKeyEvent: _handleTriggerKeyEvent,
          child: Opacity(
            opacity: widget.enabled ? 1.0 : 0.55,
            child: GestureDetector(
              key: widget.triggerKey,
              behavior: HitTestBehavior.opaque,
              onTap: widget.enabled ? _handleTap : null,
              onLongPressStart: widget.enabled ? _handleLongPressStart : null,
              onLongPressMoveUpdate: widget.enabled
                  ? _handleLongPressMoveUpdate
                  : null,
              onLongPressEnd: widget.enabled ? _handleLongPressEnd : null,
              onLongPressCancel: widget.enabled ? _handleLongPressCancel : null,
              child: Container(
                key: _triggerBoxKey,
                constraints: const BoxConstraints(minHeight: 38),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: fillColor,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _triggerFocused ? foregroundColor : borderColor,
                    width: _triggerFocused ? 2 : 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      displayText,
                      key: widget.valueKey,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: foregroundColor,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 16,
                      color: foregroundColor,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
