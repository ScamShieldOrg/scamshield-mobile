import 'package:flutter/widgets.dart';

class ScamShieldLogo extends StatelessWidget {
  const ScamShieldLogo({super.key, this.size = 28, this.decorative = true});

  static const String assetPath = 'assets/images/scamshield_logo.png';

  final double size;
  final bool decorative;

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      assetPath,
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      excludeFromSemantics: decorative,
      semanticLabel: decorative ? null : 'Logo ScamShield',
    );
  }
}
