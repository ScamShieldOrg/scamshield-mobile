import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'scam_check_validation.dart';
import 'scam_check_web_theme.dart';

class ScamCheckSubmittedBubble extends StatelessWidget {
  const ScamCheckSubmittedBubble({
    super.key,
    required this.inputType,
    required this.content,
    required this.isLoading,
    required this.onReset,
  });

  final ScamCheckType inputType;
  final String content;
  final bool isLoading;
  final VoidCallback onReset;

  static IconData _icon(ScamCheckType type) => switch (type) {
    ScamCheckType.text => Icons.chat_bubble_outline_rounded,
    ScamCheckType.url => Icons.link_rounded,
    ScamCheckType.phone => Icons.phone_outlined,
    ScamCheckType.bankAccount => Icons.account_balance_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final emerald = ScamCheckWebTheme.emeraldStrong(isDark);

    return Container(
      key: const Key('scam_check_submitted_bubble'),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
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
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: ScamCheckWebTheme.emeraldSoftBg(isDark),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(_icon(inputType), size: 14, color: emerald),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            inputType.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: emerald,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              if (content.trim().isNotEmpty)
                Tooltip(
                  message: 'Sao chép nội dung',
                  child: IconButton(
                    key: const Key('scam_check_copy_submitted_button'),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: content.trim()),
                      );
                      if (!context.mounted) return;
                      final messenger = ScaffoldMessenger.maybeOf(context);
                      messenger
                        ?..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(
                            content: Text('Đã sao chép nội dung.'),
                          ),
                        );
                    },
                    visualDensity: VisualDensity.compact,
                    iconSize: 17,
                    color: ScamCheckWebTheme.mutedInk(isDark),
                    icon: const Icon(Icons.copy_rounded),
                  ),
                ),
              TextButton.icon(
                key: const Key('scam_check_reset_button'),
                onPressed: isLoading ? null : onReset,
                style: TextButton.styleFrom(
                  foregroundColor: ScamCheckWebTheme.ink(isDark),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                ),
                icon: const Icon(Icons.add_circle_outline_rounded, size: 16),
                label: const Text('Kiểm tra mới'),
              ),
            ],
          ),
          if (content.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              content.trim(),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: ScamCheckWebTheme.ink(isDark),
                height: 1.4,
                fontFamily:
                    inputType == ScamCheckType.phone ||
                        inputType == ScamCheckType.bankAccount
                    ? 'monospace'
                    : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
