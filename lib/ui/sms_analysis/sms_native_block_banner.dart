import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'sms_analysis_channel.dart';

const kSmsNativeBlockUnavailableMessage =
    'Không thể mở ứng dụng Tin nhắn mặc định trên thiết bị này.';

Future<void> openNativeSmsBlockWithFeedback({
  required BuildContext context,
  required SmsAnalysisGateway gateway,
  required String rawSender,
  required String canonicalSender,
  required ValueChanged<bool> setBusy,
  required bool Function() isMounted,
}) async {
  final target = rawSender.trim().isNotEmpty
      ? rawSender.trim()
      : canonicalSender.trim();
  if (target.isEmpty) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text(kSmsNativeBlockUnavailableMessage)),
      );
    return;
  }
  setBusy(true);
  var opened = false;
  try {
    opened = await gateway.openNativeSmsBlock(target);
  } catch (_) {
    opened = false;
  } finally {
    if (isMounted()) {
      setBusy(false);
    }
  }
  if (!isMounted() || opened || !context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(content: Text(kSmsNativeBlockUnavailableMessage)),
    );
}

class SmsNativeBlockBanner extends StatelessWidget {
  const SmsNativeBlockBanner({
    super.key,
    required this.buttonKey,
    required this.onBlockPressed,
    this.busy = false,
  });

  final Key buttonKey;
  final VoidCallback onBlockPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? const Color(0xFF3E181E) : AppTheme.errorSurface;
    final border = isDark ? const Color(0xFF6B2A30) : AppTheme.errorBorder;
    final accent = isDark ? const Color(0xFFFCA5A5) : AppTheme.error;
    final textColor = isDark ? const Color(0xFFFEE2E2) : AppTheme.ink;
    final buttonFg = isDark ? const Color(0xFF3E181E) : Colors.white;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.gpp_maybe_outlined, size: 18, color: accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Phát hiện nguy cơ lừa đảo từ đầu số này. Khuyến nghị chặn số trực tiếp trong ứng dụng Tin nhắn của điện thoại.',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: textColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: buttonKey,
            onPressed: busy ? null : onBlockPressed,
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: buttonFg,
              minimumSize: const Size(0, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.block_rounded, size: 16),
            label: const Text(
              'Chặn trên điện thoại',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
