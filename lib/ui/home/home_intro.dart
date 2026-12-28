import 'package:flutter/material.dart';

import '../shared/scamshield_logo.dart';
import 'scam_check_web_theme.dart';

class HomeIntro extends StatelessWidget {
  const HomeIntro({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ScamShieldLogo(size: 60),
          const SizedBox(height: 14),
          Text(
            'Dán tin nhắn, link, SĐT hoặc STK để kiểm tra.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: ScamCheckWebTheme.mutedInk(isDark),
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
