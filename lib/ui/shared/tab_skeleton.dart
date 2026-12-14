import 'package:flutter/material.dart';

class TabSkeleton extends StatelessWidget {
  const TabSkeleton({super.key, this.report = false, this.showHeader = false});

  final bool report;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget block(double height, {double width = 1, double radius = 8}) =>
        FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: width,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: colors.onSurface.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(radius),
            ),
          ),
        );

    return Semantics(
      label: 'Đang tải dữ liệu',
      liveRegion: true,
      excludeSemantics: true,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: report ? 420 : 600),
          child: ListView(
            primary: false,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (report) ...[
                block(200, radius: 24),
                const SizedBox(height: 18),
                block(48, radius: 14),
                const SizedBox(height: 16),
                block(16, width: .55),
              ] else if (showHeader) ...[
                block(28, width: .78),
                const SizedBox(height: 12),
                block(48, radius: 16),
                const SizedBox(height: 12),
                block(36, radius: 18),
              ],
              for (var i = 0; i < (report ? 3 : 8); i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Row(
                    children: [
                      SizedBox(
                        width: report ? 22 : 44,
                        child: block(report ? 22 : 44, radius: 22),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          children: [
                            block(15, width: i.isEven ? .56 : .7),
                            const SizedBox(height: 9),
                            block(12, width: i.isEven ? .89 : .75),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              if (report) ...[
                const Divider(height: 32),
                block(16, width: .6),
                const SizedBox(height: 16),
                block(50, radius: 14),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
