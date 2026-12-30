import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/ui/shared/collapsible_scroll_fab.dart';

class _ScrollFabTestHarness extends StatefulWidget {
  const _ScrollFabTestHarness();

  @override
  State<_ScrollFabTestHarness> createState() => _ScrollFabTestHarnessState();
}

class _ScrollFabTestHarnessState extends State<_ScrollFabTestHarness> {
  final ScrollFabVisibilityTracker _tracker = ScrollFabVisibilityTracker();
  int _taps = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: CollapsibleScrollFab(
        key: const Key('test_collapsible_fab'),
        isExtended: _tracker.isExtended,
        onPressed: () => setState(() => _taps++),
        tooltip: 'Theo dõi số',
        backgroundColor: const Color(0xFFDCEBFF),
        foregroundColor: AppTheme.navyMid,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Theo dõi số'),
      ),
      body: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (_tracker.handleScrollNotification(notification)) {
            setState(() {});
          }
          return false;
        },
        child: ListView.builder(
          itemCount: 40,
          itemBuilder: (context, index) =>
              ListTile(title: Text('Row $index (taps: $_taps)')),
        ),
      ),
    );
  }
}

void main() {
  group('CollapsibleScrollFab & ScrollFabVisibilityTracker', () {
    testWidgets(
      'collapses and expands reliably across repeated scroll down/up/down cycles and keeps right edge anchored',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: const _ScrollFabTestHarness(),
          ),
        );
        await tester.pumpAndSettle();

        final fabFinder = find.byKey(const Key('test_collapsible_fab'));
        final listFinder = find.byType(ListView);

        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isTrue,
        );
        final expandedRect = tester.getRect(fabFinder);
        expect(expandedRect.height, closeTo(56.0, 0.5));
        expect(expandedRect.width, greaterThan(120.0));

        await tester.drag(listFinder, const Offset(0, -320));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));

        final midCollapseRect = tester.getRect(fabFinder);
        expect(midCollapseRect.width, lessThan(expandedRect.width));
        expect(midCollapseRect.width, greaterThan(56.0));
        expect(midCollapseRect.right, closeTo(expandedRect.right, 0.5));

        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isFalse,
        );
        final collapsedRect = tester.getRect(fabFinder);
        expect(collapsedRect.width, closeTo(56.0, 0.5));
        expect(collapsedRect.height, closeTo(56.0, 0.5));
        expect(collapsedRect.right, closeTo(expandedRect.right, 0.5));

        await tester.drag(listFinder, const Offset(0, 180));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isTrue,
        );
        expect(
          tester.getRect(fabFinder).width,
          closeTo(expandedRect.width, 0.5),
        );

        await tester.drag(listFinder, const Offset(0, -240));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isFalse,
        );
        expect(tester.getRect(fabFinder).width, closeTo(56.0, 0.5));

        await tester.drag(listFinder, const Offset(0, 140));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isTrue,
        );

        await tester.drag(listFinder, const Offset(0, -180));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isFalse,
        );
      },
    );

    testWidgets(
      'tracks direction reversals continuously within a single drag gesture',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: const _ScrollFabTestHarness(),
          ),
        );
        await tester.pumpAndSettle();

        final fabFinder = find.byKey(const Key('test_collapsible_fab'));
        final center = tester.getCenter(find.byType(ListView));
        final gesture = await tester.startGesture(center);

        await gesture.moveBy(const Offset(0, -180));
        await tester.pump();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isFalse,
        );

        await gesture.moveBy(const Offset(0, 80));
        await tester.pump();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isTrue,
        );

        await gesture.moveBy(const Offset(0, -90));
        await tester.pump();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isFalse,
        );

        await gesture.up();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'ignores tiny jitter below threshold and expands when returning to top',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: const _ScrollFabTestHarness(),
          ),
        );
        await tester.pumpAndSettle();

        final fabFinder = find.byKey(const Key('test_collapsible_fab'));
        final listFinder = find.byType(ListView);

        await tester.drag(listFinder, const Offset(0, -10));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isTrue,
        );

        await tester.drag(listFinder, const Offset(0, -300));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isFalse,
        );

        await tester.drag(listFinder, const Offset(0, 10));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isFalse,
        );

        await tester.drag(listFinder, const Offset(0, 400));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CollapsibleScrollFab>(fabFinder).isExtended,
          isTrue,
        );
      },
    );
  });
}
