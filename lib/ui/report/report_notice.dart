import 'package:flutter/material.dart';

class ReportNotice extends StatefulWidget {
  const ReportNotice({
    super.key,
    required this.icon,
    required this.color,
    required this.content,
    this.background,
    this.onLearnMore,
    this.collapsibleTitle,
  });

  const ReportNotice.privacy({
    super.key,
    required this.color,
    required this.background,
    this.onLearnMore,
  }) : icon = Icons.lock_outline,
       collapsibleTitle = 'Bảo vệ thông tin Zero-PII',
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
  final String? collapsibleTitle;

  @override
  State<ReportNotice> createState() => _ReportNoticeState();
}

class _ReportNoticeState extends State<ReportNotice> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final collapsibleTitle = widget.collapsibleTitle;
    if (collapsibleTitle != null) {
      return _buildCollapsible(context, collapsibleTitle);
    }

    final notice = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(widget.icon, size: 18, color: widget.color),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                widget.content,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  height: 1.4,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              if (widget.onLearnMore case final learnMore?) ...[
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: learnMore,
                  icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                  label: const Text('Tìm hiểu thêm'),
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
    final fill = widget.background;
    if (fill == null) return notice;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(padding: const EdgeInsets.all(10), child: notice),
    );
  }

  Widget _buildCollapsible(BuildContext context, String title) {
    final colors = Theme.of(context).colorScheme;
    final fill = widget.background ?? colors.secondaryContainer;
    final borderRadius = BorderRadius.circular(10);

    return Material(
      color: fill,
      shape: RoundedRectangleBorder(
        borderRadius: borderRadius,
        side: BorderSide(color: widget.color.withValues(alpha: 0.2)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _expanded,
            label: title,
            hint: _expanded ? 'Nhấn để thu gọn' : 'Nhấn để xem hướng dẫn',
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(widget.icon, size: 17, color: widget.color),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: widget.color,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 20,
                          color: widget.color,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Divider(
                        height: 1,
                        thickness: 1,
                        indent: 12,
                        endIndent: 12,
                        color: widget.color.withValues(alpha: 0.14),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text.rich(
                              widget.content,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    height: 1.45,
                                    color: colors.onSurfaceVariant,
                                  ),
                            ),
                            if (widget.onLearnMore case final learnMore?) ...[
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: OutlinedButton.icon(
                                  onPressed: learnMore,
                                  iconAlignment: IconAlignment.end,
                                  icon: const Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 16,
                                  ),
                                  label: const Text(
                                    'Tìm hiểu thêm',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: colors.surface,
                                    foregroundColor: widget.color,
                                    side: BorderSide(
                                      color: widget.color.withValues(
                                        alpha: 0.28,
                                      ),
                                    ),
                                    minimumSize: const Size(0, 40),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    tapTargetSize: MaterialTapTargetSize.padded,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
