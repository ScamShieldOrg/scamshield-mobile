import 'package:flutter_test/flutter_test.dart';
import 'package:scamshield_mobile/main.dart' as app;
import 'package:scamshield_mobile/ui/shared/scamshield_logo.dart';

void main() {
  testWidgets('launches the ScamShield home screen', (tester) async {
    await tester.runAsync(app.main);
    await tester.pumpAndSettle();

    expect(find.byType(ScamShieldLogo), findsOneWidget);
    expect(
      find.text('Dán tin nhắn, link, SĐT hoặc STK để kiểm tra.'),
      findsOneWidget,
    );
  });
}
