import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:scamshield_mobile/ui/home/scam_check_card.dart';
import 'package:scamshield_mobile/ui/home/scam_check_validation.dart';

void main() {
  const cases = {
    '0912 345 678': ScamCheckType.phone,
    '+84 912 345 678': ScamCheckType.phone,
    '1900 1234': ScamCheckType.phone,
    '1800 123456': ScamCheckType.phone,
    '024 1234 5678': ScamCheckType.phone,
    '000987650121': ScamCheckType.bankAccount,
    'https://example.com/path?q=1': ScamCheckType.url,
    'example.vn': ScamCheckType.url,
    'Nhận quà tại https://example.vn': ScamCheckType.text,
    'Gọi 0912 345 678': ScamCheckType.text,
    '0912\n345 678': ScamCheckType.text,
    '': ScamCheckType.text,
  };

  for (final entry in cases.entries) {
    test('recognizes ${entry.key} as ${entry.value.name}', () {
      expect(inferCheckTypeFromContent(entry.key), entry.value);
      expect(getScamCheckFormatError(entry.key, entry.value), isNull);
    });
  }

  test('validates the effective type and keeps the mobile API mapping', () {
    expect(ScamCheckType.text.apiType, 'MESSAGE');
    expect(
      getScamCheckFormatError('example.vn', ScamCheckType.phone),
      isNotNull,
    );
    expect(
      getScamCheckFormatError('https://user@example.vn', ScamCheckType.url),
      isNotNull,
    );
    expect(
      getScamCheckFormatError('0912 345 678', ScamCheckType.bankAccount),
      isNull,
    );
  });

  testWidgets('keeps the draft across automatic and manual selection', (
    tester,
  ) async {
    const storage = MethodChannel('scamshield/guest_session');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      storage,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        storage,
        null,
      ),
    );
    final submissions = <String>[];
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: ScamCheckCard())),
          ),
        );
        await tester.pumpAndSettle();
        final field = find.byType(TextFormField);
        await tester.enterText(field, '0912345678');
        await tester.pumpAndSettle();
        expect(find.byTooltip('Tự nhận diện: Số điện thoại'), findsOneWidget);
        expect(find.byTooltip('Tra cứu số này'), findsOneWidget);

        await tester.tap(find.byKey(const Key('scam_check_mode_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Số tài khoản').last);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextFormField>(field).controller!.text,
          '0912 345 678',
        );
        expect(find.byTooltip('Tra cứu tài khoản'), findsOneWidget);

        await tester.enterText(field, 'https://example.vn');
        await tester.pumpAndSettle();
        expect(find.byTooltip('Tra cứu tài khoản'), findsOneWidget);
        expect(find.textContaining('Số tài khoản cần gồm'), findsOneWidget);
        expect(submissions, isEmpty);

        await tester.tap(find.byKey(const Key('scam_check_mode_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tự nhận diện').last);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextFormField>(field).controller!.text,
          'https://example.vn',
        );
        expect(find.byTooltip('Tự nhận diện: Đường dẫn'), findsOneWidget);
        expect(submissions, isEmpty);
        final submit = find.byKey(const Key('scam_check_submit_button'));
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(
          submissions.single,
          '{"inputType":"URL","content":"https://example.vn"}',
        );

        await tester.enterText(field, '');
        await tester.pumpAndSettle();
        expect(find.byTooltip('Tự nhận diện'), findsOneWidget);
        expect(submissions, hasLength(1));
      },
      () => MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/scam-checks')) {
          submissions.add(request.body);
          return http.Response(
            '{"isSuccess":true,"data":{"verdict":"SAFE"}}',
            200,
          );
        }
        if (path.endsWith('/guest/sessions')) {
          return http.Response(
            '{"isSuccess":true,"data":{"sessionToken":"guest"}}',
            200,
          );
        }
        return http.Response(
          '{"isSuccess":true,"data":{"remaining":5,"limit":5}}',
          200,
        );
      }),
    );
  });

  testWidgets(
    'preserves per-type drafts when switching between manual input types',
    (tester) async {
      const storage = MethodChannel('scamshield/guest_session');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        storage,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          storage,
          null,
        ),
      );
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(child: ScamCheckCard()),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final field = find.byType(TextFormField);

          // Select Tin nhắn and type draft
          await tester.tap(find.byKey(const Key('scam_check_mode_selector')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Tin nhắn').last);
          await tester.pumpAndSettle();
          await tester.enterText(field, 'Tin nhắn thử nghiệm cần giữ lại');
          await tester.pumpAndSettle();

          // Switch to Đường dẫn -> starts empty, enter URL draft
          await tester.tap(find.byKey(const Key('scam_check_mode_selector')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Đường dẫn').last);
          await tester.pumpAndSettle();
          expect(tester.widget<TextFormField>(field).controller!.text, isEmpty);
          await tester.enterText(field, 'https://example.vn');
          await tester.pumpAndSettle();

          // Switch back to Tin nhắn -> restores SMS draft
          await tester.tap(find.byKey(const Key('scam_check_mode_selector')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Tin nhắn').last);
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextFormField>(field).controller!.text,
            'Tin nhắn thử nghiệm cần giữ lại',
          );

          // Switch back to Đường dẫn -> restores URL draft
          await tester.tap(find.byKey(const Key('scam_check_mode_selector')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Đường dẫn').last);
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextFormField>(field).controller!.text,
            'https://example.vn',
          );
        },
        () => MockClient((request) async {
          if (request.url.path.endsWith('/guest/sessions')) {
            return http.Response(
              '{"isSuccess":true,"data":{"sessionToken":"guest"}}',
              200,
            );
          }
          return http.Response(
            '{"isSuccess":true,"data":{"remaining":5,"limit":5}}',
            200,
          );
        }),
      );
    },
  );

  test('accepts a domain and rejects credentials in a URL', () {
    expect(parseScamCheckLink('example.com/path')?.host, 'example.com');
    expect(parseScamCheckLink('https://user@example.com'), isNull);
  });

  test('validates phone numbers after removing formatting', () {
    expect(normalizeScamCheckPhone('+84 (90) 123-4567'), '+84901234567');
    expect(isScamCheckPhone('+84 (90) 123-4567'), isTrue);
    expect(isScamCheckPhone('abc123'), isFalse);
    expect(isScamCheckPhone('1900 1234'), isTrue);
    expect(isScamCheckPhone('1800 12'), isFalse);
    expect(isScamCheckPhone('+84 0912 345 678'), isFalse);
  });

  test('accepts formatted bank accounts within the supported length', () {
    expect(isScamCheckBankAccount('0123.456-789'), isTrue);
    expect(isScamCheckBankAccount('12345'), isFalse);
    expect(isScamCheckBankAccount('0123/456'), isFalse);
    expect(isScamCheckBankAccount(List.filled(31, '1').join()), isFalse);
  });

  test('counts distinct links and phone occurrences in a message', () {
    expect(
      countScamCheckIndicators(
        'example.com example.com https://example.vn 0912345678 khac.Do',
      ),
      (links: 2, phones: 1),
    );
    expect(
      countScamCheckIndicators(
        'Truy cap Https://vcb-xacthuc.xyz hoac goi 0912 345 678 va 1900 5454',
      ),
      (links: 1, phones: 2),
    );
  });
}
