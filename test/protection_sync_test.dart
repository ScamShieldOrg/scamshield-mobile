import 'package:flutter/material.dart';
import 'package:scamshield_mobile/app/protection_sync_model.dart';
import 'package:scamshield_mobile/ui/shared/protection_options.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scamshield_mobile/data/repositories/protection_sync_repository.dart';
import 'package:scamshield_mobile/data/services/protection_sync_service.dart';
import 'package:scamshield_mobile/ui/sms_analysis/sms_analysis_models.dart';

class FakeSync extends ProtectionSyncService {
  final applied = <Map<String, dynamic>>[];
  final requested = <String>[];
  int cursor = 0;
  bool pending = true;
  bool active = true;
  bool switchAccount = false;
  @override
  Future<dynamic> local(String method, Map<String, dynamic> args) async {
    expect(args['owner'], 'user:7');
    switch (method) {
      case 'pending':
        return pending
            ? [
                {'operationId': 'id'},
              ]
            : [];
      case 'cursor':
        return cursor;
      case 'apply':
        applied.add(args);
        if (args.containsKey('sent')) pending = false;
        cursor = args['cursor'] ?? cursor;
        return true;
    }
    throw StateError(method);
  }

  @override
  Future<Map<String, dynamic>> exchange(
    String group,
    int cursor,
    List<dynamic> changes,
    Future<String> Function(bool) token,
  ) async {
    requested.add(group);
    if (switchAccount) active = false;
    return {'cursor': cursor + 1, 'hasMore': cursor == 0, 'items': changes};
  }
}

class FakeOptions extends Fake implements ProtectionSyncModel {
  @override
  Set<String>? options = {};
  @override
  int historyDays = 7;
  Set<String>? selected;
  @override
  Future<void> save(String account, Set<String> groups, {int? days}) async {
    if (days != null) historyDays = days;
    expect(account, 'user:7');
    selected = groups;
  }
}

void main() {
  testWidgets('consent starts off and only saves the selected groups', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final model = FakeOptions();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showProtectionOptions(context, model, 'user:7'),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsNWidgets(5));
    expect(model.selected, isNull);
    expect(find.text('7 ngày'), findsOneWidget);
    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();
    expect(model.selected, isEmpty);
    model.options = {'ASKED'};
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Số điện thoại bị chặn'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Số điện thoại bị chặn'));
    await tester.pumpAndSettle();
    final trigger = find.byKey(const Key('call_history_ttl_picker_trigger'));
    await tester.ensureVisible(trigger);
    await tester.pumpAndSettle();
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    final wheel = find.byKey(const Key('call_history_ttl_wheel'));
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.descendant(of: wheel, matching: find.text('6')));
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('trong 6 ngày'), findsOneWidget);
    expect(model.historyDays, 7);
    await tester.tap(find.text('Lưu lựa chọn'));
    await tester.pumpAndSettle();
    expect(find.text('Rút ngắn thời hạn lưu?'), findsOneWidget);
    expect(model.historyDays, 7);
    await tester.tap(find.text('Áp dụng'));
    await tester.pumpAndSettle();
    expect(model.selected, {'BLOCK'});
    expect(model.historyDays, 6);
  });
  late FakeSync service;
  setUp(() => service = FakeSync());
  Future<void> sync(Set<String> groups) => ProtectionSyncRepository(
    service,
  ).sync('user:7', groups, () => service.active, (_) async => 'token');
  test('disabled groups do not send or pull', () async {
    await sync({'ASKED'});
    expect(service.requested, isEmpty);
  });
  test('acknowledges the submitted operation and saves each page', () async {
    await sync({'BLOCK'});
    expect(service.requested, ['BLOCK', 'BLOCK', 'BLOCK']);
    expect(service.applied.last['sent'], ['id']);
    expect(service.cursor, 2);
  });
  test('a response for a previous session cannot modify Room', () async {
    service.switchAccount = true;
    await sync({'WATCH'});
    expect(service.applied, isEmpty);
  });
  test('archived SMS conversation does not enable monitoring', () {
    final snapshot = SmsAnalysisSnapshot.fromMap({
      'watchedSenders': [
        {'canonicalSender': 'BANK', 'isWatched': false},
      ],
    });
    expect(snapshot.watchedSenders, hasLength(1));
    expect(snapshot.isSenderWatched('BANK'), isFalse);
  });
}
