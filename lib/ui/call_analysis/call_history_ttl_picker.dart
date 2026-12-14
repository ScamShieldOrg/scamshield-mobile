import 'package:flutter/material.dart';

import '../shared/wheel_popover_picker.dart';

export '../shared/wheel_popover_picker.dart'
    show IosWheelItemTransform, computeIosWheelTransform;

class CallHistoryTtlPicker extends StatelessWidget {
  const CallHistoryTtlPicker({
    super.key,
    required this.value,
    required this.minValue,
    required this.maxValue,
    required this.onChanged,
    this.onPreviewChanged,
    this.enabled = true,
  }) : assert(minValue <= maxValue);

  final int value;
  final int minValue;
  final int maxValue;
  final ValueChanged<int> onChanged;
  final ValueChanged<int>? onPreviewChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final items = List<int>.generate(
      maxValue - minValue + 1,
      (index) => minValue + index,
      growable: false,
    );
    return WheelPopoverPicker<int>(
      items: items,
      value: value.clamp(minValue, maxValue),
      enabled: enabled,
      onChanged: onChanged,
      onPreviewChanged: onPreviewChanged,
      itemLabelBuilder: (day) => '$day',
      triggerLabelBuilder: (day) => '$day ngày',
      semanticsLabel: 'Lưu lịch sử phân tích',
      popoverWidth: 122.0,
      scrubStepPixels: 24.0,
      itemFontSize: 21.0,
      wheelLeft: 8.0,
      wheelWidth: 60.0,
      suffixText: 'ngày',
      pageStep: 5,
      triggerKey: const Key('call_history_ttl_picker_trigger'),
      valueKey: const Key('call_history_ttl_value'),
      backdropKey: const Key('call_history_ttl_backdrop'),
      popoverKey: const Key('call_history_ttl_picker_popover'),
      wheelKey: const Key('call_history_ttl_wheel'),
      debugLabelPrefix: 'call_history_ttl_picker',
    );
  }
}
