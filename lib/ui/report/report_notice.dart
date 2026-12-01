import 'package:flutter/material.dart';

class ReportNotice extends StatelessWidget {
  const ReportNotice({
    super.key,
    required this.icon,
    required this.color,
    required this.content,
    this.background,
    this.onLearnMore,
  });

  const ReportNotice.privacy({
    super.key,
    required this.color,
    required this.background,
    this.onLearnMore,
  }) : icon = Icons.lock_outline,
       content = const TextSpan(
         text:
             'Che thông tin cá nhân không liên quan trên ảnh đính kèm. '
             'Với PDF, hãy che thông tin trước khi chọn tệp.',
       );

  final IconData icon;
  final Color color;
  final TextSpan content;
  final Color? background;
  final VoidCallback? onLearnMore;

  @override
  Widget build(BuildContext context) {
    final notice = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                content,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  height: 1.4,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (onLearnMore case final learnMore?) ...[
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: learnMore,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                  label: const Text('Bảo vệ thông tin Zero-PII'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final fill = background;
    if (fill == null) return notice;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(padding: const EdgeInsets.all(10), child: notice),
    );
  }
}
