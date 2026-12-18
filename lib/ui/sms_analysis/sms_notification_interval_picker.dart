import 'package:flutter/material.dart';

import '../shared/wheel_popover_picker.dart';
import 'sms_analysis_models.dart';

class SmsNotificationIntervalPicker extends StatelessWidget {
  const SmsNotificationIntervalPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final SmsNotificationInterval value;
  final ValueChanged<SmsNotificationInterval> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return WheelPopoverPicker<SmsNotificationInterval>(
      items: SmsNotificationInterval.values,
      value: value,
      enabled: enabled,
      onChanged: onChanged,
      itemLabelBuilder: (interval) => interval.label,
      triggerLabelBuilder: (interval) => interval.label,
      semanticsLabel: 'Tần suất thông báo',
      popoverWidth: 136.0,
      scrubStepPixels: 28.0,
      itemFontSize: 16.0,
      triggerKey: const Key('sms_notification_interval_picker_trigger'),
      valueKey: const Key('sms_notification_interval_value'),
      backdropKey: const Key('sms_notification_interval_backdrop'),
      popoverKey: const Key('sms_notification_interval_picker_popover'),
      wheelKey: const Key('sms_notification_interval_wheel'),
      debugLabelPrefix: 'sms_notification_interval_picker',
    );
  }
}
