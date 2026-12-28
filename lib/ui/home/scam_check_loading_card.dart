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

class _ScamCheckLoadingCardState extends State<ScamCheckLoadingCard> {
  Timer? _timer;
  int _seconds = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _seconds++);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final emerald = ScamCheckWebTheme.emerald(isDark);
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

    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('scam_check_loading_card'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: ScamCheckWebTheme.cardSurface(isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: ScamCheckWebTheme.border(isDark)),
          boxShadow: ScamCheckWebTheme.cardShadow(isDark),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: ScamCheckWebTheme.emeraldSoftBg(isDark),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: ScamCheckWebTheme.emeraldBorder(isDark),
                    ),
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: emerald,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        headline,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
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
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                minHeight: 3,
                color: emerald,
                backgroundColor: ScamCheckWebTheme.border(isDark),
              ),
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
              ),
            ],
          ],
        ),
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
  });

  final String label;
  final _StepState state;
  final Color accent;
  final Color ink;
  final Color mutedInk;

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
          _StepState.active => SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: accent),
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
        Text(
          statusText,
          style: theme.textTheme.labelSmall?.copyWith(
            color: state == _StepState.active ? accent : mutedInk,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
