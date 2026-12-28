import 'package:flutter/material.dart';

import 'scamshield_logo.dart';

class ScamShieldStartupSplash extends StatelessWidget {
  const ScamShieldStartupSplash({super.key});

  static const Color lightBackground = Color(0xFFFFFFFF);
  static const Color darkBackground = Color(0xFF0F1523);
  static const Color lightBrandColor = Color(0xFF187858);
  static const Color darkBrandColor = Color(0xFF4CC998);

  @override
  Widget build(BuildContext context) {
    final isDark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final background = isDark ? darkBackground : lightBackground;
    final brandColor = isDark ? darkBrandColor : lightBrandColor;

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ScamShieldLogo(size: 96),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: brandColor,
                    ),
                  ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 36),
                child: Text(
                  'ScamShield VN',
                  style: TextStyle(
                    fontFamily: 'sans-serif',
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                    color: brandColor,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
