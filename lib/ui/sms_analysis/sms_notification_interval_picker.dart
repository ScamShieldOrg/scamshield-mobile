import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../call_analysis/call_history_ttl_picker.dart';
import 'sms_analysis_models.dart';

enum _IntervalPickerMode { tapOpen, holdScrub }

final class _ActiveIntervalSession {
  _ActiveIntervalSession({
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

  _IntervalPickerMode mode;
  final SmsNotificationInterval initialValue;
  SmsNotificationInterval currentValue;
  final OverlayEntry entry;
  final ScrollController wheelController;
  final FocusNode wheelFocusNode;
  double holdStartGlobalY;
  double lastGlobalY;
  double virtualOffset;
  bool holdMoved;
}

final class _IntervalWheelSnapScrollPhysics extends ScrollPhysics {
  const _IntervalWheelSnapScrollPhysics({
    required this.itemExtent,
    super.parent,
  });

  static const _velocityProjectionSeconds = 0.2;

  final double itemExtent;

  @override
  _IntervalWheelSnapScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _IntervalWheelSnapScrollPhysics(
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

class SmsNotificationIntervalPicker extends StatefulWidget {
  const SmsNotificationIntervalPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.onPreviewChanged,
  });

  final SmsNotificationInterval value;
  final ValueChanged<SmsNotificationInterval> onChanged;
  final bool enabled;
  final ValueChanged<SmsNotificationInterval>? onPreviewChanged;

  @override
  State<SmsNotificationIntervalPicker> createState() =>
      _SmsNotificationIntervalPickerState();
}

class _SmsNotificationIntervalPickerState
    extends State<SmsNotificationIntervalPicker> {
  static const _options = SmsNotificationInterval.values;
  static const _itemExtent = 36.0;
  static const _visibleRows = 5;
  static const _sideRowCount = _visibleRows ~/ 2;
  static const _viewportHeight = _itemExtent * _visibleRows;
  static const _popoverWidth = 136.0;
  static const _scrubStepPixels = 28.0;
  static const _perspective = 1600.0;
  static const _edgeMargin = 12.0;
  static const _holdMoveThreshold = 6.0;
  static const _entranceDuration = Duration(milliseconds: 140);
  static const _tapScrollDuration = Duration(milliseconds: 220);
  static const _snapCurve = Cubic(0.22, 1, 0.36, 1);

  final _triggerKey = GlobalKey();
  final _triggerFocusNode = FocusNode(
    debugLabel: 'sms_notification_interval_picker_trigger',
  );
  bool _triggerFocused = false;
  _ActiveIntervalSession? _session;

  int get _itemCount => _options.length;

  int _indexOf(SmsNotificationInterval value) {
    final idx = _options.indexOf(value);
    return idx >= 0 ? idx : 0;
  }

  SmsNotificationInterval _optionAt(int index) {
    return _options[index.clamp(0, _itemCount - 1)];
  }

  void _disposeSession(_ActiveIntervalSession session) {
    session.wheelController.removeListener(_handleWheelScroll);
    session.entry.remove();
    session.wheelController.dispose();
    session.wheelFocusNode.dispose();
  }

  @override
  void didUpdateWidget(covariant SmsNotificationIntervalPicker oldWidget) {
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
    _updateSessionValue(_optionAt(index));
  }

  void _openSession({
    required _IntervalPickerMode mode,
    required double holdStartGlobalY,
  }) {
    if (!widget.enabled || _session != null) return;
    final overlayState = Overlay.of(context, rootOverlay: true);
    final triggerBox =
        _triggerKey.currentContext?.findRenderObject() as RenderBox?;
    final overlayBox = overlayState.context.findRenderObject() as RenderBox?;
    if (triggerBox == null ||
        overlayBox == null ||
        !triggerBox.attached ||
        !overlayBox.attached) {
      return;
    }

    final initialValue = widget.value;
    final initialIndex = _indexOf(initialValue);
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
      overlaySize.width - safePadding.right - _edgeMargin - _popoverWidth,
    );
    final minTop = safePadding.top + _edgeMargin;
    final maxTop = math.max(
      minTop,
      overlaySize.height -
          math.max(safePadding.bottom, bottomInset) -
          _edgeMargin -
          _viewportHeight,
    );

    final anchorLeft = (pillRight - _popoverWidth).clamp(minLeft, maxLeft);
    final anchorTop = (pillCenterY - _viewportHeight / 2).clamp(minTop, maxTop);

    final wheelController = ScrollController(
      initialScrollOffset: initialOffset,
    );
    wheelController.addListener(_handleWheelScroll);
    final wheelFocusNode = FocusNode(
      debugLabel: 'sms_notification_interval_wheel',
    );

    final entry = OverlayEntry(
      builder: (overlayContext) => _buildPopoverOverlay(
        overlayContext,
        anchorLeft: anchorLeft,
        anchorTop: anchorTop,
      ),
    );
    _session = _ActiveIntervalSession(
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
    if (mode == _IntervalPickerMode.tapOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_session?.wheelFocusNode == wheelFocusNode) {
          wheelFocusNode.requestFocus();
        }
      });
    }
  }

  void _updateSessionValue(SmsNotificationInterval nextValue) {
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

    if (!commit) {
      widget.onPreviewChanged?.call(session.initialValue);
    } else if (session.currentValue != session.initialValue) {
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
    final targetOffset = clampedIndex * _itemExtent;
    session.virtualOffset = targetOffset;
    _updateSessionValue(_optionAt(clampedIndex));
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
    if (key == LogicalKeyboardKey.home || key == LogicalKeyboardKey.pageUp) {
      _selectSessionIndex(0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end || key == LogicalKeyboardKey.pageDown) {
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
    _openSession(mode: _IntervalPickerMode.tapOpen, holdStartGlobalY: 0);
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (!widget.enabled || _session != null) return;
    HapticFeedback.mediumImpact();
    _openSession(
      mode: _IntervalPickerMode.holdScrub,
      holdStartGlobalY: details.globalPosition.dy,
    );
  }

  void _handleLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    final session = _session;
    if (session == null || session.mode != _IntervalPickerMode.holdScrub) {
      return;
    }

    final currentY = details.globalPosition.dy;
    if (!session.holdMoved &&
        (currentY - session.holdStartGlobalY).abs() >= _holdMoveThreshold) {
      session.holdMoved = true;
    }

    final deltaOffset =
        (session.lastGlobalY - currentY) * (_itemExtent / _scrubStepPixels);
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
      _updateSessionValue(_optionAt(nextIndex));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_session == session &&
            session.mode == _IntervalPickerMode.holdScrub &&
            session.wheelController.hasClients) {
          session.wheelController.jumpTo(session.virtualOffset);
        }
      });
    }
  }

  void _handleLongPressEnd(LongPressEndDetails _) {
    final session = _session;
    if (session == null || session.mode != _IntervalPickerMode.holdScrub) {
      return;
    }

    if (session.holdMoved || session.currentValue != session.initialValue) {
      _closeSession(commit: true);
      return;
    }

    session.mode = _IntervalPickerMode.tapOpen;
    final targetOffset = _indexOf(session.currentValue) * _itemExtent;
    if (session.wheelController.hasClients) {
      session.wheelController.jumpTo(targetOffset);
    }
    session.entry.markNeedsBuild();
  }

  void _handleLongPressCancel() {
    final session = _session;
    if (session == null || session.mode != _IntervalPickerMode.holdScrub) {
      return;
    }
    _closeSession(commit: false);
  }

  void _handleWheelItemTap(int index, SmsNotificationInterval interval) {
    final session = _session;
    if (session == null || session.mode != _IntervalPickerMode.tapOpen) {
      return;
    }
    if (interval == session.currentValue) {
      _closeSession(commit: true);
      return;
    }
    if (!session.wheelController.hasClients) return;
    session.wheelController.animateTo(
      index * _itemExtent,
      duration: _tapScrollDuration,
      curve: _snapCurve,
    );
  }

  Widget _buildWheelItem({
    required _ActiveIntervalSession session,
    required int index,
    required Color selectedFg,
    required Color unselectedFg,
  }) {
    final interval = _options[index];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _handleWheelItemTap(index, interval),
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

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Opacity(
              opacity: transform.opacity,
              child: Transform(
                alignment: Alignment.center,
                transform: matrix,
                child: Center(
                  child: Text(
                    interval.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: isSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: foreground,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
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
      ignoring: session.mode == _IntervalPickerMode.holdScrub,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const Key('sms_notification_interval_backdrop'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _closeSession(commit: true),
            ),
          ),
          Positioned(
            left: anchorLeft,
            top: anchorTop,
            width: _popoverWidth,
            height: _viewportHeight,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0.0, end: 1.0),
              duration: _entranceDuration,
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
                autofocus: session.mode == _IntervalPickerMode.tapOpen,
                onKeyEvent: _handleWheelKeyEvent,
                child: Container(
                  key: const Key('sms_notification_interval_picker_popover'),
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
                                key: const Key(
                                  'sms_notification_interval_wheel',
                                ),
                                controller: session.wheelController,
                                itemExtent: _itemExtent,
                                padding: const EdgeInsets.symmetric(
                                  vertical: _itemExtent * _sideRowCount,
                                ),
                                physics: const _IntervalWheelSnapScrollPhysics(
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

    return Semantics(
      button: true,
      enabled: widget.enabled,
      focusable: widget.enabled,
      focused: _triggerFocused,
      label: 'Tần suất thông báo',
      value: widget.value.label,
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
            key: const Key('sms_notification_interval_picker_trigger'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.enabled ? _handleTap : null,
            onLongPressStart: widget.enabled ? _handleLongPressStart : null,
            onLongPressMoveUpdate: widget.enabled
                ? _handleLongPressMoveUpdate
                : null,
            onLongPressEnd: widget.enabled ? _handleLongPressEnd : null,
            onLongPressCancel: widget.enabled ? _handleLongPressCancel : null,
            child: Container(
              key: _triggerKey,
              constraints: const BoxConstraints(minHeight: 38),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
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
                    widget.value.label,
                    key: const Key('sms_notification_interval_value'),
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
    );
  }
}
