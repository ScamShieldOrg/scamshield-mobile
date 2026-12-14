import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scamshield_mobile/app/android_permissions.dart';
import 'package:scamshield_mobile/core/theme/app_theme.dart';
import 'package:scamshield_mobile/ui/call_analysis/add_blocked_number_sheet.dart';
import 'package:scamshield_mobile/ui/call_analysis/blocked_calls_history_sheet.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_channel.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_analysis_models.dart';
import 'package:scamshield_mobile/ui/call_analysis/call_block_dialog.dart';

class _FakePermissionGateway implements AndroidPermissionGateway {
  _FakePermissionGateway(this.snapshot);

  AndroidPermissionSnapshot snapshot;
  final List<AndroidPermissionScope> requestedScopes = [];
  AndroidPermissionSnapshot Function(
    AndroidPermissionScope scope,
    AndroidPermissionSnapshot current,
  )?
  onRequestScope;

  @override
  Future<AndroidPermissionSnapshot> getStatus() async => snapshot;

  @override
  Future<AndroidPermissionSnapshot> setTermsAccepted(bool accepted) async =>
      snapshot;

  @override
  Future<AndroidPermissionSnapshot> requestScope(
    AndroidPermissionScope scope,
  ) async {
    requestedScopes.add(scope);
    if (onRequestScope != null) {
      snapshot = onRequestScope!(scope, snapshot);
    }
    return snapshot;
  }

  @override
  Future<AndroidPermissionSnapshot> requestCallScreeningRole() async =>
      snapshot;

  @override
  Future<bool> openNotificationListenerSettings() async => true;

  @override
  Future<bool> openOverlaySettings() async => true;

  @override
  Future<bool> openAppSettings() async => true;
}

class _FakeAddBlockedGateway implements CallAnalysisGateway {
  _FakeAddBlockedGateway({
    List<String> blacklist = const [],
    this.recentResult = const RecentCallListResult(items: []),
    Map<String, String> contactsByCanonical = const {},
    this.callScreeningRoleAvailable = true,
    this.callScreeningRoleHeld = true,
    this.grantScreeningRoleOnRequest = true,
    this.callRedirectionRoleAvailable = true,
    this.callRedirectionRoleHeld = true,
    this.grantRedirectionRoleOnRequest = true,
  }) : _blacklist = List<String>.from(blacklist),
       _contactsByCanonical = Map<String, String>.from(contactsByCanonical);

  final _events = StreamController<String>.broadcast();
  final List<String> _blacklist;
  final Map<String, String> _contactsByCanonical;

  RecentCallListResult recentResult;
  bool callScreeningRoleAvailable;
  bool callScreeningRoleHeld;
  bool grantScreeningRoleOnRequest;
  bool callRedirectionRoleAvailable;
  bool callRedirectionRoleHeld;
  bool grantRedirectionRoleOnRequest;

  int listRecentCallsCount = 0;
  int screeningRoleRequests = 0;
  int redirectionRoleRequests = 0;
  int openSettingsCount = 0;
  final List<String> lookupContactCalls = [];
  final List<(String, bool)> singleBlockCalls = [];
  final List<(List<String>, bool)> batchBlockCalls = [];

  List<String> get currentBlacklist => List<String>.unmodifiable(_blacklist);

  void dispose() => _events.close();

  @override
  Stream<String> get events => _events.stream;

  @override
  Future<String?> consumePendingOpenCallId() async => null;

  @override
  Future<PendingBlockedHistoryRequest?>
  consumePendingOpenBlockedHistory() async => null;

  @override
  Future<CallAnalysisSnapshot> getStatus() async {
    return CallAnalysisSnapshot(
      autoSyncEnabled: true,
      apiBaseUrl: 'http://127.0.0.1:8080',
      recordingTreeUri: '',
      lastScanStatus: 'OK',
      phoneStateGranted: true,
      callLogGranted: recentResult.callLogPermissionGranted,
      audioGranted: true,
      notificationGranted: true,
      callScreeningRoleAvailable: callScreeningRoleAvailable,
      callScreeningRoleHeld: callScreeningRoleHeld,
      callRedirectionRoleAvailable: callRedirectionRoleAvailable,
      callRedirectionRoleHeld: callRedirectionRoleHeld,
      callScreeningEnabled: true,
      contactsPermissionGranted: recentResult.contactsPermissionGranted,
      analyzedCalls: const [],
      playbackState: const AudioPlaybackState(),
      blacklistedNumbers: List<String>.unmodifiable(_blacklist),
      blockedCallLogs: const [],
      contactNamesByCanonical: Map<String, String>.unmodifiable(
        _contactsByCanonical,
      ),
    );
  }

  @override
  Future<void> saveConfig({
    required bool autoSyncEnabled,
    required String apiBaseUrl,
    int? historyTtlDays,
    bool? autoBlockOnScam,
    bool? callerIdEnabled,
  }) async {}

  @override
  Future<void> setActiveAccount(String? accountKey) async {}

  @override
  Future<void> setAuthToken(String? token, {String? apiBaseUrl}) async {}

  @override
  Future<void> uploadWithTranscript({
    required String id,
    required String transcript,
  }) async {}

  @override
  Future<CallRecordingListResult> listCallRecordings({
    int maxItems = 20,
    int maxAgeDays = 30,
  }) async => const CallRecordingListResult(items: []);

  @override
  Future<StartRecordingAnalysisResult> analyzeSelectedRecording(
    CallRecordingCandidate candidate,
  ) async => const StartRecordingAnalysisResult(ok: false);

  @override
  Future<void> retryAnalysis(String id) async {}

  @override
  Future<bool> deleteAnalyzedCall(String id) async => true;

  @override
  Future<void> clearAnalyzedCalls() async {}

  @override
  Future<bool> requestCallScreeningRole() async {
    screeningRoleRequests += 1;
    if (grantScreeningRoleOnRequest) {
      callScreeningRoleHeld = true;
    }
    return callScreeningRoleHeld;
  }

  @override
  Future<bool> requestCallRedirectionRole() async {
    redirectionRoleRequests += 1;
    if (grantRedirectionRoleOnRequest) {
      callRedirectionRoleHeld = true;
    }
    return callRedirectionRoleHeld;
  }

  @override
  Future<bool?> setNumberBlocked(String number, {required bool blocked}) async {
    singleBlockCalls.add((number, blocked));
    final canonical = normalizeCanonicalCallNumber(number);
    if (canonical.isEmpty) return null;
    _blacklist.removeWhere((n) => normalizeCanonicalCallNumber(n) == canonical);
    if (blocked) {
      _blacklist.add(canonical);
      return true;
    }
    return false;
  }

  @override
  Future<List<String>> setNumbersBlocked(
    List<String> numbers, {
    required bool blocked,
  }) async {
    batchBlockCalls.add((List<String>.from(numbers), blocked));
    final updated = <String>[];
    for (final raw in numbers) {
      final canonical = normalizeCanonicalCallNumber(raw);
      if (canonical.isEmpty) continue;
      _blacklist.removeWhere(
        (n) => normalizeCanonicalCallNumber(n) == canonical,
      );
      if (blocked) {
        _blacklist.add(canonical);
      }
      if (!updated.contains(canonical)) {
        updated.add(canonical);
      }
    }
    return updated;
  }

  @override
  Future<RecentCallListResult> listRecentCallNumbers({
    int maxItems = 20,
    int maxAgeDays = 30,
  }) async {
    listRecentCallsCount += 1;
    return recentResult;
  }

  @override
  Future<String?> lookupContactName(String number) async {
    lookupContactCalls.add(number);
    final canonical = normalizeCanonicalCallNumber(number);
    return _contactsByCanonical[canonical];
  }

  @override
  Future<bool> deleteBlockedCallHistory(
    String number, {
    List<int>? recordIds,
    int? maxTimestampMs,
  }) async => true;

  @override
  Future<bool> clearBlockedCallHistory() async => true;

  @override
  Future<bool> openCallScreeningSettings() async {
    openSettingsCount += 1;
    return true;
  }

  @override
  Future<bool> openOverlaySettings() async => true;

  @override
  Future<bool> configureCallerId({
    required String apiBaseUrl,
    bool triggerSync = true,
  }) async => true;

  @override
  Future<bool> requestContactsPermissionIfNeeded({bool force = false}) async =>
      false;

  @override
  Future<AudioPlaybackState> playAudio({
    required String recordId,
    required String audioUri,
    required String filename,
    double speed = 1.0,
  }) async => const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> pauseAudio() async => const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> resumeAudio() async => const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> seekAudio(int positionMs) async =>
      const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> setAudioSpeed(double speed) async =>
      const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> getPlaybackState() async =>
      const AudioPlaybackState();

  @override
  Future<AudioPlaybackState> stopAudio() async => const AudioPlaybackState();
}

List<RecentCallContactItem> _buildTwentyRecentCalls() {
  final baseMs = DateTime(2026, 12, 12, 10, 0).millisecondsSinceEpoch;
  return List<RecentCallContactItem>.generate(20, (index) {
    final suffix = (index + 1).toString().padLeft(2, '0');
    final number = '09123450$suffix';
    return RecentCallContactItem(
      canonicalNumber: number,
      rawNumber: number,
      contactName: index == 0 ? 'Anh Nam' : (index == 1 ? 'Chị Hoa' : ''),
      inContacts: index == 0 || index == 1,
      latestTimestampMs: baseMs - index * 60000,
      callCount: index == 0 ? 3 : 1,
      latestCallType: index.isEven
          ? RecentCallType.incoming
          : RecentCallType.missed,
    );
  });
}

Future<void> _holdFor200Ms(WidgetTester tester, Finder target) async {
  final gesture = await tester.startGesture(tester.getCenter(target));
  await tester.pump(const Duration(milliseconds: 210));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  group('PhoneDialInputFormatter & validateManualBlockPhoneNumber', () {
    test(
      'blocks letters and dashes when typing and cleans + formats pasted numbers with stable cursor',
      () {
        const formatter = PhoneDialInputFormatter();

        // Typing letters or hyphen is stripped cleanly
        final afterDash = formatter.formatEditUpdate(
          const TextEditingValue(
            text: '0912',
            selection: TextSelection.collapsed(offset: 4),
          ),
          const TextEditingValue(
            text: '0912-',
            selection: TextSelection.collapsed(offset: 5),
          ),
        );
        expect(afterDash.text, '0912');
        expect(afterDash.selection, const TextSelection.collapsed(offset: 4));

        final afterLetter = formatter.formatEditUpdate(
          const TextEditingValue(
            text: '0912',
            selection: TextSelection.collapsed(offset: 4),
          ),
          const TextEditingValue(
            text: '0912a',
            selection: TextSelection.collapsed(offset: 5),
          ),
        );
        expect(afterLetter.text, '0912');
        expect(afterLetter.selection, const TextSelection.collapsed(offset: 4));

        // Leading plus allowed; mid-string plus rejected
        final leadingPlus = formatter.formatEditUpdate(
          TextEditingValue.empty,
          const TextEditingValue(
            text: '+',
            selection: TextSelection.collapsed(offset: 1),
          ),
        );
        expect(leadingPlus.text, '+');
        expect(leadingPlus.selection, const TextSelection.collapsed(offset: 1));

        final midPlus = formatter.formatEditUpdate(
          const TextEditingValue(
            text: '0912',
            selection: TextSelection.collapsed(offset: 4),
          ),
          const TextEditingValue(
            text: '0912+',
            selection: TextSelection.collapsed(offset: 5),
          ),
        );
        expect(midPlus.text, '0912');

        // Pasting formatted VN mobile, +84, hotline, international
        final pastedVn = formatter.formatEditUpdate(
          TextEditingValue.empty,
          const TextEditingValue(
            text: '(0912) 345-678',
            selection: TextSelection.collapsed(offset: 14),
          ),
        );
        expect(pastedVn.text, '0912 345 678');
        expect(pastedVn.selection, const TextSelection.collapsed(offset: 12));

        final pastedPlus84 = formatter.formatEditUpdate(
          TextEditingValue.empty,
          const TextEditingValue(
            text: '(+84) 912.345-678',
            selection: TextSelection.collapsed(offset: 17),
          ),
        );
        expect(pastedPlus84.text, '+84 912 345 678');
        expect(
          pastedPlus84.selection,
          const TextSelection.collapsed(offset: 15),
        );

        final pastedHotline = formatter.formatEditUpdate(
          TextEditingValue.empty,
          const TextEditingValue(
            text: '1800-1234',
            selection: TextSelection.collapsed(offset: 9),
          ),
        );
        expect(pastedHotline.text, '1800 1234');
        expect(
          pastedHotline.selection,
          const TextSelection.collapsed(offset: 9),
        );

        final pastedIntl = formatter.formatEditUpdate(
          TextEditingValue.empty,
          const TextEditingValue(
            text: '+1 (202) 555-0123',
            selection: TextSelection.collapsed(offset: 17),
          ),
        );
        expect(pastedIntl.text, '+120 255 501 23');
        expect(pastedIntl.selection, const TextSelection.collapsed(offset: 15));

        // Mid-string insertion preserves cursor right after inserted digit
        final inserted = formatter.formatEditUpdate(
          const TextEditingValue(
            text: '0912 345',
            selection: TextSelection.collapsed(offset: 2),
          ),
          const TextEditingValue(
            text: '09512 345',
            selection: TextSelection.collapsed(offset: 3),
          ),
        );
        expect(inserted.text, '0951 234 5');
        expect(inserted.selection, const TextSelection.collapsed(offset: 3));
      },
    );

    test(
      'validateManualBlockPhoneNumber validates VN, hotlines, landlines, international, and rejects invalid lengths',
      () {
        final vnMobile = validateManualBlockPhoneNumber('0912 345 678');
        expect(vnMobile.isValid, isTrue);
        expect(vnMobile.canonicalNumber, '0912345678');
        expect(vnMobile.formattedNumber, '0912 345 678');

        final vnPlus84 = validateManualBlockPhoneNumber('+84 912 345 678');
        expect(vnPlus84.isValid, isTrue);
        expect(vnPlus84.canonicalNumber, '0912345678');
        expect(vnPlus84.formattedNumber, '+84 912 345 678');

        final vn84 = validateManualBlockPhoneNumber('84 912 345 678');
        expect(vn84.isValid, isTrue);
        expect(vn84.canonicalNumber, '0912345678');

        final vnLandline = validateManualBlockPhoneNumber('02438251234');
        expect(vnLandline.isValid, isTrue);
        expect(vnLandline.canonicalNumber, '02438251234');
        expect(vnLandline.formattedNumber, '0243 825 1234');

        final hotline1800 = validateManualBlockPhoneNumber('1800 1234');
        expect(hotline1800.isValid, isTrue);
        expect(hotline1800.canonicalNumber, '18001234');

        final hotline1900 = validateManualBlockPhoneNumber('1900 5454 13');
        expect(hotline1900.isValid, isTrue);
        expect(hotline1900.canonicalNumber, '1900545413');

        final intlMin = validateManualBlockPhoneNumber('+1234567');
        expect(intlMin.isValid, isTrue);
        expect(intlMin.canonicalNumber, '1234567');

        final intlMax = validateManualBlockPhoneNumber('+123456789012345');
        expect(intlMax.isValid, isTrue);
        expect(intlMax.canonicalNumber, '123456789012345');

        expect(validateManualBlockPhoneNumber('').isEmpty, isTrue);
        expect(validateManualBlockPhoneNumber('+').isInvalid, isTrue);
        expect(validateManualBlockPhoneNumber('091234').isInvalid, isTrue);
        expect(validateManualBlockPhoneNumber('+123456').isInvalid, isTrue);
        expect(
          validateManualBlockPhoneNumber('+1234567890123456').isInvalid,
          isTrue,
        );
        expect(
          validateManualBlockPhoneNumber('091234567890').isInvalid,
          isTrue,
        );
        expect(validateManualBlockPhoneNumber('12345678').isInvalid, isTrue);
      },
    );
  });

  group('BlockedCallsHistorySheet Blacklist FAB & AddBlockedNumberSheet', () {
    testWidgets(
      'shows blacklist_add_number_fab only on Danh sách chặn tab and hides it on Lịch sử chặn tab',
      (tester) async {
        final gateway = _FakeAddBlockedGateway(blacklist: const ['0947979716']);
        addTearDown(gateway.dispose);
        final initialSnapshot = await gateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                initialSnapshot: initialSnapshot,
                gateway: gateway,
                onChanged: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('blacklist_add_number_fab')), findsNothing);

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();

        final fabFinder = find.byKey(const Key('blacklist_add_number_fab'));
        expect(fabFinder, findsOneWidget);
        expect(
          find.descendant(
            of: fabFinder,
            matching: find.byIcon(Icons.add_ic_call_rounded),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_history')));
        await tester.pumpAndSettle();
        expect(fabFinder, findsNothing);
      },
    );

    testWidgets(
      'default mode renders Chặn / Bỏ chặn with zero checkboxes, enters unblocked multi-select after 200ms hold with left-side tick only on selected items, blocks opposite-kind selection, supports Chọn hết, and batch blocks in place',
      (tester) async {
        final hapticEvents = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'HapticFeedback.vibrate') {
            hapticEvents.add(call.arguments?.toString() ?? '');
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );

        final recentCalls = _buildTwentyRecentCalls();
        final gateway = _FakeAddBlockedGateway(
          blacklist: const ['0912345003'],
          recentResult: RecentCallListResult(
            items: recentCalls,
            callLogPermissionGranted: true,
            contactsPermissionGranted: true,
          ),
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();
        var parentRefreshed = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                initialSnapshot: snapshot,
                gateway: gateway,
                onChanged: () async {
                  parentRefreshed += 1;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('blacklist_add_number_fab')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('add_blocked_number_sheet')),
          findsOneWidget,
        );
        expect(gateway.listRecentCallsCount, 1);

        // Default mode: zero checkboxes or selection ticks anywhere
        expect(find.byType(Checkbox), findsNothing);
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345001')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );

        // Unblocked row shows full-opacity row + "Chặn" button
        final unblockedRow1 = find.byKey(
          const Key('recent_call_row_0912345001'),
        );
        expect(unblockedRow1, findsOneWidget);
        expect(
          find.descendant(of: unblockedRow1, matching: find.byType(Opacity)),
          findsNothing,
        );
        final blockButton1 = find.byKey(
          const Key('recent_call_block_button_0912345001'),
        );
        expect(blockButton1, findsOneWidget);
        expect(
          find.descendant(of: blockButton1, matching: find.text('Chặn')),
          findsOneWidget,
        );

        // Already-blocked row dims left details (0.56) and shows full-opacity "Bỏ chặn" button
        final blockedRow = find.byKey(const Key('recent_call_row_0912345003'));
        expect(blockedRow, findsOneWidget);
        final blockedOpacityFinder = find.descendant(
          of: blockedRow,
          matching: find.byType(Opacity),
        );
        expect(blockedOpacityFinder, findsOneWidget);
        final opacity = tester.widget<Opacity>(blockedOpacityFinder);
        expect(opacity.opacity, closeTo(0.56, 0.01));
        expect(
          find.descendant(
            of: blockedOpacityFinder,
            matching: find.text('0912 345 003'),
          ),
          findsOneWidget,
        );
        final unblockButton = find.byKey(
          const Key('recent_call_unblock_button_0912345003'),
        );
        expect(unblockButton, findsOneWidget);
        expect(
          find.descendant(of: unblockButton, matching: find.text('Bỏ chặn')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: blockedOpacityFinder, matching: unblockButton),
          findsNothing,
        );

        // Tapping row details in default mode does not enter multi-select
        await tester.tap(
          find.descendant(of: unblockedRow1, matching: find.text('Anh Nam')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );

        // Filter recent calls to 0912345020 and verify 200ms long-press timing specifically
        await tester.enterText(
          find.byKey(const Key('add_blocked_phone_input')),
          '5020',
        );
        await tester.pumpAndSettle();
        final row20 = find.byKey(const Key('recent_call_row_0912345020'));
        expect(row20, findsOneWidget);
        expect(unblockedRow1, findsNothing);

        final hold20 = await tester.startGesture(tester.getCenter(row20));
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );
        await tester.pump(const Duration(milliseconds: 55));
        await hold20.up();
        await tester.pumpAndSettle();

        // Multi-select entered at 200ms (well below Flutter's 500ms default) with haptic feedback
        expect(hapticEvents, contains('HapticFeedbackType.selectionClick'));
        expect(find.text('Chặn (1) số'), findsOneWidget);
        final tick20 = find.byKey(
          const Key('recent_call_selected_tick_0912345020'),
        );
        expect(tick20, findsOneWidget);
        final avatar20 = find.descendant(
          of: row20,
          matching: find.byType(CircleAvatar),
        );
        expect(
          tester.getTopLeft(tick20).dx,
          lessThan(tester.getTopLeft(avatar20).dx),
        );
        expect(
          find.byKey(const Key('recent_call_block_button_0912345020')),
          findsNothing,
        );

        // Clear filter: trailing buttons stay hidden, unselected rows have NO tick, blocked row is dimmed (0.4) and disabled
        await tester.tap(
          find.byKey(const Key('add_blocked_phone_clear_button')),
        );
        await tester.pumpAndSettle();

        expect(blockButton1, findsNothing);
        expect(unblockButton, findsNothing);
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345001')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345003')),
          findsNothing,
        );
        final oppositeBlockedOpacity = tester.widget<Opacity>(
          find.descendant(of: blockedRow, matching: find.byType(Opacity)),
        );
        expect(oppositeBlockedOpacity.opacity, closeTo(0.4, 0.01));

        // Tapping and 200ms long-pressing opposite-kind blocked row does nothing
        await tester.tap(blockedRow, warnIfMissed: false);
        await tester.pumpAndSettle();
        await _holdFor200Ms(tester, blockedRow);
        expect(find.text('Chặn (1) số'), findsOneWidget);
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345003')),
          findsNothing,
        );

        // Tapping another unblocked row (0912345001 - Anh Nam) selects it and shows its left-side tick
        await tester.tap(unblockedRow1);
        await tester.pumpAndSettle();
        expect(find.text('Chặn (2) số'), findsOneWidget);
        final tick1 = find.byKey(
          const Key('recent_call_selected_tick_0912345001'),
        );
        expect(tick1, findsOneWidget);
        final avatar1 = find.descendant(
          of: unblockedRow1,
          matching: find.byType(CircleAvatar),
        );
        expect(
          tester.getTopLeft(tick1).dx,
          lessThan(tester.getTopLeft(avatar1).dx),
        );

        // "Chọn hết" selects only unblocked items (19 of 20) and toggles to "Bỏ chọn hết"
        final selectAllButton = find.byKey(
          const Key('add_blocked_select_all_button'),
        );
        expect(
          find.descendant(of: selectAllButton, matching: find.text('Chọn hết')),
          findsOneWidget,
        );
        await tester.tap(selectAllButton);
        await tester.pumpAndSettle();
        expect(find.text('Chặn (19) số'), findsOneWidget);
        expect(
          find.descendant(
            of: selectAllButton,
            matching: find.text('Bỏ chọn hết'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345003')),
          findsNothing,
        );

        // Clear all via "Bỏ chọn hết", re-select 0912345001 and 0912345002, and batch block
        await tester.tap(selectAllButton);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );

        await _holdFor200Ms(tester, unblockedRow1);
        await tester.tap(find.byKey(const Key('recent_call_row_0912345002')));
        await tester.pumpAndSettle();
        expect(find.text('Chặn (2) số'), findsOneWidget);

        // Tap CTA -> confirmation dialog warns clearly about contacts Anh Nam & Chị Hoa
        await tester.tap(
          find.byKey(const Key('add_blocked_submit_selected_button')),
        );
        await tester.pumpAndSettle();

        final contactsWarning = find.byKey(kBlockDialogContactsWarningKey);
        expect(contactsWarning, findsOneWidget);
        expect(
          find.descendant(
            of: contactsWarning,
            matching: find.textContaining('Có 2 số có trong danh bạ'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: contactsWarning,
            matching: find.textContaining('Anh Nam'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: contactsWarning,
            matching: find.textContaining('Chị Hoa'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
        await tester.pumpAndSettle();

        expect(gateway.batchBlockCalls.length, 1);
        expect(gateway.batchBlockCalls.single.$2, isTrue);
        expect(gateway.batchBlockCalls.single.$1.toSet(), {
          '0912345001',
          '0912345002',
        });
        expect(
          gateway.currentBlacklist,
          containsAll(['0912345001', '0912345002', '0912345003']),
        );
        expect(parentRefreshed, greaterThanOrEqualTo(1));
        // Stays open in-place, exits multi-select, newly blocked rows flip to "Bỏ chặn", SnackBar shown on sheet
        expect(
          find.byKey(const Key('add_blocked_number_sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_unblock_button_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_call_unblock_button_0912345002')),
          findsOneWidget,
        );
        expect(
          find.text('Đã bật chặn cuộc gọi đến và đi cho 2 số.'),
          findsOneWidget,
        );

        // Closing via X reveals updated blacklist on parent BlockedCallsHistorySheet
        await tester.tap(find.byKey(const Key('add_blocked_close_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('blocked_blacklist_row_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blocked_blacklist_row_0912345002')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'shows manual block card only when valid and not in recent calls, shows already-blocked notice for blacklisted manual number, and shows Contacts warning via lookupContactName',
      (tester) async {
        final gateway = _FakeAddBlockedGateway(
          blacklist: const ['0988777666'],
          recentResult: RecentCallListResult(
            items: [
              RecentCallContactItem(
                canonicalNumber: '0912345678',
                rawNumber: '0912345678',
                latestTimestampMs: DateTime(
                  2026,
                  12,
                  12,
                  9,
                  0,
                ).millisecondsSinceEpoch,
                callCount: 1,
                latestCallType: RecentCallType.incoming,
              ),
            ],
            callLogPermissionGranted: true,
            contactsPermissionGranted: true,
          ),
          contactsByCanonical: const {'0909888777': 'Mẹ'},
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => showAddBlockedNumberSheet(
                      context,
                      initialSnapshot: snapshot,
                      gateway: gateway,
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final input = find.byKey(const Key('add_blocked_phone_input'));

        // Exact match with loaded recent call -> do NOT show manual action card
        await tester.enterText(input, '+84912345678');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add_blocked_manual_action_card')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('add_blocked_manual_already_blocked_notice')),
          findsNothing,
        );

        // Valid number already in blacklist (and not in recent calls) -> show already-blocked notice
        await tester.enterText(input, '0988777666');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add_blocked_manual_action_card')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('add_blocked_manual_already_blocked_notice')),
          findsOneWidget,
        );
        expect(
          find.text('Số 0988 777 666 đã có trong danh sách chặn'),
          findsOneWidget,
        );

        // Valid number NOT in recent calls and NOT blacklisted -> show manual block card
        await tester.enterText(input, '0909888777');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add_blocked_manual_action_card')),
          findsOneWidget,
        );
        expect(find.text('Chặn số 0909 888 777'), findsOneWidget);

        // Tapping manual block queries lookupContactName and displays explicit Contacts warning
        await tester.tap(
          find.byKey(const Key('add_blocked_manual_block_button')),
        );
        await tester.pumpAndSettle();

        expect(gateway.lookupContactCalls, ['0909888777']);
        expect(find.byKey(kBlockDialogContactsWarningKey), findsOneWidget);
        expect(
          find.text(
            'Số này có trong danh bạ (Mẹ), bạn có chắc chắn muốn chặn không?',
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
        await tester.pumpAndSettle();

        expect(gateway.batchBlockCalls.length, 1);
        expect(gateway.batchBlockCalls.single.$1, ['0909888777']);
        expect(gateway.currentBlacklist, contains('0909888777'));
        expect(find.byKey(const Key('add_blocked_number_sheet')), findsNothing);
      },
    );

    testWidgets(
      'shows READ_CALL_LOG permission prompt card when denied while manual entry still works on narrow screen with keyboard open',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final permGateway = _FakePermissionGateway(
          const AndroidPermissionSnapshot(
            supported: true,
            termsAccepted: true,
            notifications: AndroidPermissionState.granted,
            sms: AndroidPermissionState.granted,
            notificationListener: AndroidPermissionState.denied,
            phoneState: AndroidPermissionState.granted,
            callLog: AndroidPermissionState.denied,
            audio: AndroidPermissionState.granted,
            callScreeningRole: AndroidPermissionState.granted,
          ),
        );
        final permController = AndroidPermissionController(
          gateway: permGateway,
        );
        addTearDown(permController.dispose);

        final gateway = _FakeAddBlockedGateway(
          recentResult: const RecentCallListResult(
            items: [],
            callLogPermissionGranted: false,
            contactsPermissionGranted: false,
          ),
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 640),
                viewInsets: EdgeInsets.only(bottom: 240),
              ),
              child: Scaffold(
                body: AddBlockedNumberSheet(
                  initialSnapshot: snapshot,
                  gateway: gateway,
                  permissionController: permController,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('add_blocked_call_log_permission_card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('add_blocked_grant_call_log_button')),
          findsOneWidget,
        );

        // Request permission button invokes AndroidPermissionController
        await tester.tap(
          find.byKey(const Key('add_blocked_grant_call_log_button')),
        );
        await tester.pumpAndSettle();
        expect(permGateway.requestedScopes, [
          AndroidPermissionScope.callRuntime,
        ]);

        // Manual entry still works even without READ_CALL_LOG permission
        await tester.enterText(
          find.byKey(const Key('add_blocked_phone_input')),
          '19001234',
        );
        await tester.pumpAndSettle();
        expect(find.text('Chặn số 1900 1234'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'handles missing CallScreeningRole, CallRedirectionRole fallback, and unavailable CallScreeningRole gracefully',
      (tester) async {
        final deniedGateway = _FakeAddBlockedGateway(
          callScreeningRoleAvailable: true,
          callScreeningRoleHeld: false,
          grantScreeningRoleOnRequest: false,
        );
        addTearDown(deniedGateway.dispose);
        final deniedSnapshot = await deniedGateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: AddBlockedNumberSheet(
                key: const ValueKey('sheet_denied_role'),
                initialSnapshot: deniedSnapshot,
                gateway: deniedGateway,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('add_blocked_phone_input')),
          '0912345678',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('add_blocked_manual_block_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
        await tester.pumpAndSettle();

        expect(deniedGateway.screeningRoleRequests, 1);
        expect(deniedGateway.batchBlockCalls, isEmpty);
        expect(
          find.text(
            'Cần cấp quyền chặn cuộc gọi (Call Screening) để bật chặn tự động.',
          ),
          findsOneWidget,
        );
        expect(find.text('Mở cài đặt'), findsOneWidget);

        // Unavailable CallScreeningRole stops immediately with clear message
        final unsupportedGateway = _FakeAddBlockedGateway(
          callScreeningRoleAvailable: false,
          callScreeningRoleHeld: false,
          callRedirectionRoleAvailable: false,
          callRedirectionRoleHeld: false,
        );
        addTearDown(unsupportedGateway.dispose);
        final unsupportedSnapshot = await unsupportedGateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: AddBlockedNumberSheet(
                key: const ValueKey('sheet_unsupported_role'),
                initialSnapshot: unsupportedSnapshot,
                gateway: unsupportedGateway,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('add_blocked_phone_input')),
          '0912345678',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('add_blocked_manual_block_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
        await tester.pumpAndSettle();

        expect(unsupportedGateway.screeningRoleRequests, 0);
        expect(unsupportedGateway.batchBlockCalls, isEmpty);
        expect(
          find.text(
            'Thiết bị hiện tại chưa hỗ trợ dịch vụ chặn cuộc gọi của Android.',
          ),
          findsOneWidget,
        );

        // Screening role held, redirection role requested and declined -> still blocks incoming & prompts settings
        final redirectDeclinedGateway = _FakeAddBlockedGateway(
          callScreeningRoleAvailable: true,
          callScreeningRoleHeld: true,
          callRedirectionRoleAvailable: true,
          callRedirectionRoleHeld: false,
          grantRedirectionRoleOnRequest: false,
        );
        addTearDown(redirectDeclinedGateway.dispose);
        final redirectSnapshot = await redirectDeclinedGateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => showAddBlockedNumberSheet(
                      context,
                      initialSnapshot: redirectSnapshot,
                      gateway: redirectDeclinedGateway,
                    ),
                    child: const Text('OpenRedirect'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OpenRedirect'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('add_blocked_phone_input')),
          '0912345678',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('add_blocked_manual_block_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
        await tester.pumpAndSettle();

        expect(redirectDeclinedGateway.redirectionRoleRequests, 1);
        expect(redirectDeclinedGateway.currentBlacklist, ['0912345678']);
        expect(
          find.text(
            'Đã chặn cuộc gọi đến cho 0912 345 678. Cấp quyền chuyển hướng cuộc gọi để chặn cả chiều đi.',
          ),
          findsOneWidget,
        );
      },
    );

    test(
      'MethodChannelCallAnalysisGateway parses listRecentCallNumbers, lookupContactName, and setNumbersBlocked wire contracts',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const channel = MethodChannel('scamshield/voip_shield');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'listRecentCallNumbers':
              return <String, Object?>{
                'callLogPermissionGranted': true,
                'contactsPermissionGranted': true,
                'items': [
                  <String, Object?>{
                    'canonicalNumber': '0912345678',
                    'rawNumber': '+84912345678',
                    'contactName': 'Anh Nam',
                    'inContacts': true,
                    'latestTimestampMs': 1750000000000,
                    'callCount': 2,
                    'latestCallType': 'MISSED',
                  },
                ],
              };
            case 'lookupContactName':
              return 'Mẹ';
            case 'setNumbersBlocked':
              return <Object?>['0912345678', '19001234'];
            default:
              return null;
          }
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        const gateway = MethodChannelCallAnalysisGateway();
        final recent = await gateway.listRecentCallNumbers(
          maxItems: 20,
          maxAgeDays: 30,
        );
        expect(recent.callLogPermissionGranted, isTrue);
        expect(recent.contactsPermissionGranted, isTrue);
        expect(recent.items.length, 1);
        expect(recent.items.single.canonicalNumber, '0912345678');
        expect(recent.items.single.contactName, 'Anh Nam');
        expect(recent.items.single.inContacts, isTrue);
        expect(recent.items.single.callCount, 2);
        expect(recent.items.single.latestCallType, RecentCallType.missed);

        final lookedUp = await gateway.lookupContactName('0909888777');
        expect(lookedUp, 'Mẹ');

        final blocked = await gateway.setNumbersBlocked(const [
          '0912345678',
          '19001234',
        ], blocked: true);
        expect(blocked, ['0912345678', '19001234']);

        expect(calls.map((c) => c.method).toList(), [
          'listRecentCallNumbers',
          'lookupContactName',
          'setNumbersBlocked',
        ]);
      },
    );

    testWidgets(
      'single Chặn blocks in place with Contacts warning and syncs parent, and single Bỏ chặn unblocks in place and flips row back to Chặn',
      (tester) async {
        final recentCalls = _buildTwentyRecentCalls().take(12).toList();
        final gateway = _FakeAddBlockedGateway(
          blacklist: const ['0912345003'],
          recentResult: RecentCallListResult(
            items: recentCalls,
            callLogPermissionGranted: true,
            contactsPermissionGranted: true,
          ),
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();
        var parentRefreshed = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                initialSnapshot: snapshot,
                gateway: gateway,
                onChanged: () async {
                  parentRefreshed += 1;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('blocked_blacklist_row_0912345003')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('blacklist_add_number_fab')));
        await tester.pumpAndSettle();

        // Single Chặn on contact row (0912345001 - Anh Nam) shows Contacts warning and flips row to dimmed + Bỏ chặn
        final blockButton1 = find.byKey(
          const Key('recent_call_block_button_0912345001'),
        );
        expect(blockButton1, findsOneWidget);
        await tester.tap(blockButton1);
        await tester.pumpAndSettle();
        expect(find.byKey(kBlockDialogContactsWarningKey), findsOneWidget);
        expect(
          find.text(
            'Số này có trong danh bạ (Anh Nam), bạn có chắc chắn muốn chặn không?',
          ),
          findsOneWidget,
        );
        await tester.tap(find.byKey(kConfirmBlockNumberDialogKey));
        await tester.pumpAndSettle();

        expect(gateway.batchBlockCalls.length, 1);
        expect(gateway.batchBlockCalls.single.$1, ['0912345001']);
        expect(gateway.batchBlockCalls.single.$2, isTrue);
        expect(
          find.byKey(const Key('add_blocked_number_sheet')),
          findsOneWidget,
        );
        expect(blockButton1, findsNothing);
        expect(
          find.byKey(const Key('recent_call_unblock_button_0912345001')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Opacity>(
                find.descendant(
                  of: find.byKey(const Key('recent_call_row_0912345001')),
                  matching: find.byType(Opacity),
                ),
              )
              .opacity,
          closeTo(0.56, 0.01),
        );
        expect(
          find.text('Đã bật chặn cuộc gọi đến và đi cho 0912 345 001.'),
          findsOneWidget,
        );

        // Single Bỏ chặn: cancel keeps row blocked
        final unblockButton3 = find.byKey(
          const Key('recent_call_unblock_button_0912345003'),
        );
        expect(unblockButton3, findsOneWidget);
        await tester.tap(unblockButton3);
        await tester.pumpAndSettle();
        expect(find.text('Bỏ chặn số này?'), findsOneWidget);
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();
        expect(gateway.batchBlockCalls.length, 1);
        expect(unblockButton3, findsOneWidget);

        // Confirm unblock updates row to full-opacity Chặn in place without closing sheet
        await tester.tap(unblockButton3);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(kConfirmUnblockNumberDialogKey));
        await tester.pumpAndSettle();

        expect(gateway.batchBlockCalls.length, 2);
        expect(gateway.batchBlockCalls.last.$1, ['0912345003']);
        expect(gateway.batchBlockCalls.last.$2, isFalse);
        expect(gateway.currentBlacklist, ['0912345001']);
        expect(parentRefreshed, greaterThanOrEqualTo(2));
        expect(
          find.byKey(const Key('add_blocked_number_sheet')),
          findsOneWidget,
        );
        expect(unblockButton3, findsNothing);
        expect(
          find.byKey(const Key('recent_call_block_button_0912345003')),
          findsOneWidget,
        );
        expect(find.byType(Checkbox), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('recent_call_row_0912345003')),
            matching: find.byType(Opacity),
          ),
          findsNothing,
        );
        expect(find.text('Đã bỏ chặn 0912 345 003.'), findsOneWidget);

        // Closing via X reflects both the block and unblock in BlockedCallsHistorySheet
        await tester.tap(find.byKey(const Key('add_blocked_close_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('add_blocked_number_sheet')), findsNothing);
        expect(
          find.byKey(const Key('blocked_blacklist_row_0912345003')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('blocked_blacklist_row_0912345001')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '200ms hold on blocked item enters blocked multi-select, locks out unblocked items, Chọn hết selects only blocked items, and batch unblocks > 3 via scrollable confirmation dialog',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final recentCalls = _buildTwentyRecentCalls().take(7).toList();
        final gateway = _FakeAddBlockedGateway(
          blacklist: const [
            '0912345001',
            '0912345002',
            '0912345004',
            '0912345005',
            '0912345006',
          ],
          recentResult: RecentCallListResult(
            items: recentCalls,
            callLogPermissionGranted: true,
            contactsPermissionGranted: true,
          ),
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();
        var parentRefreshed = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                initialSnapshot: snapshot,
                gateway: gateway,
                onChanged: () async {
                  parentRefreshed += 1;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('blacklist_add_number_fab')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Hold blocked item 0912345001 for 200ms (check not triggered at 150ms, triggered at 205ms)
        final blockedRow1 = find.byKey(const Key('recent_call_row_0912345001'));
        final hold1 = await tester.startGesture(tester.getCenter(blockedRow1));
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );
        await tester.pump(const Duration(milliseconds: 55));
        await hold1.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Blocked multi-select active with left tick only on selected item & zero trailing buttons
        expect(find.text('Bỏ chặn (1) số'), findsOneWidget);
        final tick1 = find.byKey(
          const Key('recent_call_selected_tick_0912345001'),
        );
        expect(tick1, findsOneWidget);
        final avatar1 = find.descendant(
          of: blockedRow1,
          matching: find.byType(CircleAvatar),
        );
        expect(
          tester.getTopLeft(tick1).dx,
          lessThan(tester.getTopLeft(avatar1).dx),
        );
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345002')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_unblock_button_0912345001')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_block_button_0912345003')),
          findsNothing,
        );

        // Unblocked row 0912345003 (opposite kind) is dimmed at 0.4 and ignores tap + 200ms long-press
        final unblockedRow3 = find.byKey(
          const Key('recent_call_row_0912345003'),
        );
        final oppositeOpacity = tester.widget<Opacity>(
          find.descendant(of: unblockedRow3, matching: find.byType(Opacity)),
        );
        expect(oppositeOpacity.opacity, closeTo(0.4, 0.01));
        await tester.tap(unblockedRow3, warnIfMissed: false);
        await tester.pumpAndSettle();
        await _holdFor200Ms(tester, unblockedRow3);
        expect(find.text('Bỏ chặn (1) số'), findsOneWidget);
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345003')),
          findsNothing,
        );

        // Tap another blocked row (0912345002) -> Bỏ chặn (2) số
        await tester.tap(find.byKey(const Key('recent_call_row_0912345002')));
        await tester.pumpAndSettle();
        expect(find.text('Bỏ chặn (2) số'), findsOneWidget);

        // Tap Chọn hết -> selects ONLY all 5 blocked items (never 0912345003 or 0912345007), zero 360px overflow
        await tester.tap(
          find.byKey(const Key('add_blocked_select_all_button')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Bỏ chặn (5) số'), findsOneWidget);
        expect(find.text('Bỏ chọn hết'), findsOneWidget);
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345003')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345007')),
          findsNothing,
        );

        // Tap Bỏ chặn (5) số -> showUnblockNumbersConfirmationDialog with scrollable bounded list (> 3)
        await tester.tap(
          find.byKey(const Key('add_blocked_submit_selected_button')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(find.text('Bỏ chặn 5 số này?'), findsOneWidget);
        expect(find.text('Bỏ chặn 5 số'), findsOneWidget);
        final unblockScroll = find.byKey(kUnblockDialogTargetsScrollListKey);
        expect(unblockScroll, findsOneWidget);
        expect(tester.getSize(unblockScroll).height, lessThanOrEqualTo(88.5));
        final scrollController = tester
            .widget<SingleChildScrollView>(unblockScroll)
            .controller!;
        expect(scrollController.position.maxScrollExtent, greaterThan(0));
        scrollController.jumpTo(scrollController.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: unblockScroll,
            matching: find.text('0912 345 006'),
          ),
          findsOneWidget,
        );

        // Confirm batch unblock -> calls setNumbersBlocked(..., blocked: false), updates in place & exits multi-select
        await tester.tap(find.byKey(kConfirmUnblockNumberDialogKey));
        await tester.pumpAndSettle();

        expect(gateway.batchBlockCalls.length, 1);
        expect(gateway.batchBlockCalls.single.$2, isFalse);
        expect(gateway.batchBlockCalls.single.$1.toSet(), {
          '0912345001',
          '0912345002',
          '0912345004',
          '0912345005',
          '0912345006',
        });
        expect(gateway.currentBlacklist, isEmpty);
        expect(parentRefreshed, greaterThanOrEqualTo(1));
        expect(
          find.byKey(const Key('add_blocked_number_sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_block_button_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_call_block_button_0912345002')),
          findsOneWidget,
        );
        expect(find.text('Đã bỏ chặn 5 số.'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Closing via X syncs empty blacklist to BlockedCallsHistorySheet
        await tester.tap(find.byKey(const Key('add_blocked_close_button')));
        await tester.pumpAndSettle();
        expect(find.text('Danh sách chặn đang trống'), findsOneWidget);
      },
    );

    testWidgets(
      'unselecting the last item or tapping Bỏ chọn exits multi-select and restores default Chặn / Bỏ chặn buttons cleanly on 360x640',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final recentCalls = _buildTwentyRecentCalls().take(12).toList();
        final gateway = _FakeAddBlockedGateway(
          blacklist: const ['0912345003'],
          recentResult: RecentCallListResult(
            items: recentCalls,
            callLogPermissionGranted: true,
            contactsPermissionGranted: true,
          ),
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: AddBlockedNumberSheet(
                initialSnapshot: snapshot,
                gateway: gateway,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Enter multi-select via 200ms hold on 0912345001
        final row1 = find.byKey(const Key('recent_call_row_0912345001'));
        await _holdFor200Ms(tester, row1);
        expect(find.text('Chặn (1) số'), findsOneWidget);
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_call_block_button_0912345001')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        // Tap the only selected item to unselect -> automatically exits multi-select
        await tester.tap(row1);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('add_blocked_select_all_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('add_blocked_clear_selection')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_selected_tick_0912345001')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_block_button_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_call_unblock_button_0912345003')),
          findsOneWidget,
        );

        // Re-enter via blocked row and exit via "Bỏ chọn"
        await _holdFor200Ms(
          tester,
          find.byKey(const Key('recent_call_row_0912345003')),
        );
        expect(find.text('Bỏ chặn (1) số'), findsOneWidget);
        await tester.tap(find.byKey(const Key('add_blocked_clear_selection')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_block_button_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('recent_call_unblock_button_0912345003')),
          findsOneWidget,
        );

        // Vertical drag starting on a row scrolls smoothly without entering multi-select
        await tester.drag(
          find.byKey(const Key('recent_call_row_0912345002')),
          const Offset(0, -450),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add_blocked_submit_selected_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('recent_call_row_0912345012')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'showBlockNumbersConfirmationDialog uses scrollable bounded lists only when > 3 items, renders all items with no truncation, and fits 360x640 without overflow',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final smallTargets = const [
          BlockNumberTarget(
            rawNumber: '0912345001',
            formattedPhoneNumber: '0912 345 001',
            contactName: 'Anh Một',
          ),
          BlockNumberTarget(
            rawNumber: '0912345002',
            formattedPhoneNumber: '0912 345 002',
            contactName: 'Chị Hai',
          ),
          BlockNumberTarget(
            rawNumber: '0912345003',
            formattedPhoneNumber: '0912 345 003',
          ),
        ];

        final largeTargets = const [
          BlockNumberTarget(
            rawNumber: '0912345001',
            formattedPhoneNumber: '0912 345 001',
            contactName: 'Anh Một',
          ),
          BlockNumberTarget(
            rawNumber: '0912345002',
            formattedPhoneNumber: '0912 345 002',
            contactName: 'Chị Hai',
          ),
          BlockNumberTarget(
            rawNumber: '0912345003',
            formattedPhoneNumber: '0912 345 003',
            contactName: 'Cô Ba',
          ),
          BlockNumberTarget(
            rawNumber: '0912345004',
            formattedPhoneNumber: '0912 345 004',
            contactName: 'Chú Bốn',
          ),
          BlockNumberTarget(
            rawNumber: '0912345005',
            formattedPhoneNumber: '0912 345 005',
            contactName: 'Bác Năm',
          ),
          BlockNumberTarget(
            rawNumber: '0912345006',
            formattedPhoneNumber: '0912 345 006',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    FilledButton(
                      onPressed: () => showBlockNumbersConfirmationDialog(
                        context,
                        targets: smallTargets,
                      ),
                      child: const Text('OpenSmall'),
                    ),
                    FilledButton(
                      onPressed: () => showBlockNumbersConfirmationDialog(
                        context,
                        targets: largeTargets,
                      ),
                      child: const Text('OpenLarge'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // <= 3 items: non-scrollable boxes
        await tester.tap(find.text('OpenSmall'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(kBlockDialogContactsScrollListKey), findsNothing);
        expect(find.byKey(kBlockDialogTargetsScrollListKey), findsNothing);
        expect(find.text('0912 345 003'), findsOneWidget);
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();

        // > 3 items & > 3 contact targets: both inner scroll lists exist, no truncation, and scrolling reveals tail items
        await tester.tap(find.text('OpenLarge'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final contactsScroll = find.byKey(kBlockDialogContactsScrollListKey);
        final targetsScroll = find.byKey(kBlockDialogTargetsScrollListKey);
        expect(contactsScroll, findsOneWidget);
        expect(targetsScroll, findsOneWidget);
        expect(find.textContaining('số khác'), findsNothing);

        final contactsListBox = tester.getSize(contactsScroll);
        final targetsListBox = tester.getSize(targetsScroll);
        expect(contactsListBox.height, lessThanOrEqualTo(84.5));
        expect(targetsListBox.height, lessThanOrEqualTo(88.5));

        final contactsScrollable = tester
            .widget<SingleChildScrollView>(contactsScroll)
            .controller!;
        expect(contactsScrollable.position.maxScrollExtent, greaterThan(0));
        contactsScrollable.jumpTo(contactsScrollable.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(find.text('• Bác Năm (0912 345 005)'), findsOneWidget);

        final targetsScrollable = tester
            .widget<SingleChildScrollView>(targetsScroll)
            .controller!;
        expect(targetsScrollable.position.maxScrollExtent, greaterThan(0));
        targetsScrollable.jumpTo(targetsScrollable.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(find.text('0912 345 006'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'showUnblockNumbersConfirmationDialog uses scrollable bounded list only when > 3 items and fits 360x640 without overflow',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const smallTargets = [
          BlockNumberTarget(
            rawNumber: '0912345001',
            formattedPhoneNumber: '0912 345 001',
            contactName: 'Anh Một',
          ),
          BlockNumberTarget(
            rawNumber: '0912345002',
            formattedPhoneNumber: '0912 345 002',
          ),
          BlockNumberTarget(
            rawNumber: '0912345003',
            formattedPhoneNumber: '0912 345 003',
          ),
        ];

        const largeTargets = [
          ...smallTargets,
          BlockNumberTarget(
            rawNumber: '0912345004',
            formattedPhoneNumber: '0912 345 004',
          ),
          BlockNumberTarget(
            rawNumber: '0912345005',
            formattedPhoneNumber: '0912 345 005',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    FilledButton(
                      onPressed: () => showUnblockNumbersConfirmationDialog(
                        context,
                        targets: smallTargets,
                      ),
                      child: const Text('UnblockSmall'),
                    ),
                    FilledButton(
                      onPressed: () => showUnblockNumbersConfirmationDialog(
                        context,
                        targets: largeTargets,
                      ),
                      child: const Text('UnblockLarge'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('UnblockSmall'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(kUnblockDialogTargetsScrollListKey), findsNothing);
        expect(find.text('Bỏ chặn 3 số này?'), findsOneWidget);
        expect(find.text('0912 345 001 · Anh Một'), findsOneWidget);
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('UnblockLarge'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final scrollFinder = find.byKey(kUnblockDialogTargetsScrollListKey);
        expect(scrollFinder, findsOneWidget);
        expect(tester.getSize(scrollFinder).height, lessThanOrEqualTo(88.5));
        final controller = tester
            .widget<SingleChildScrollView>(scrollFinder)
            .controller!;
        expect(controller.position.maxScrollExtent, greaterThan(0));
        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(find.text('0912 345 005'), findsOneWidget);
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();
      },
    );
  });

  group('BlockedCallsHistorySheet Danh sách chặn multi-select batch unblock', () {
    testWidgets(
      'default mode shows per-row Bỏ chặn, FAB, and Chọn nhiều only when blacklist is non-empty',
      (tester) async {
        final emptyGateway = _FakeAddBlockedGateway(blacklist: const []);
        addTearDown(emptyGateway.dispose);
        final emptySnapshot = await emptyGateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                key: const ValueKey('empty_blacklist_sheet'),
                initialSnapshot: emptySnapshot,
                gateway: emptyGateway,
                onChanged: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('blacklist_add_number_fab')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('blacklist_submit_unblock_selected_button')),
          findsNothing,
        );
        expect(find.byType(Checkbox), findsNothing);

        final gateway = _FakeAddBlockedGateway(
          blacklist: const ['0912345001', '0912345002'],
          contactsByCanonical: const {'0912345001': 'Anh Nam'},
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                key: const ValueKey('populated_blacklist_sheet'),
                initialSnapshot: snapshot,
                gateway: gateway,
                onChanged: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();

        final enterButton = find.byKey(
          const Key('blacklist_enter_multi_select_button'),
        );
        expect(enterButton, findsOneWidget);
        expect(
          find.descendant(of: enterButton, matching: find.text('Chọn nhiều')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blacklist_add_number_fab')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blocked_blacklist_unblock_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blocked_blacklist_unblock_0912345002')),
          findsOneWidget,
        );
        expect(find.byType(Checkbox), findsNothing);
        expect(
          find.byKey(const Key('blacklist_selected_tick_0912345001')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('blacklist_unselected_box_0912345001')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('blacklist_submit_unblock_selected_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Chọn nhiều enters multi-select, supports tapping rows and Chọn hết / Bỏ chọn hết, and batch unblocks > 3 items via scrollable confirmation dialog',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final gateway = _FakeAddBlockedGateway(
          blacklist: const [
            '0912345001',
            '0912345002',
            '0912345003',
            '0912345004',
            '0912345005',
          ],
          contactsByCanonical: const {
            '0912345001': 'Anh Nam',
            '0912345002': 'Chị Hoa',
          },
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();
        var parentRefreshed = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                initialSnapshot: snapshot,
                gateway: gateway,
                onChanged: () async {
                  parentRefreshed += 1;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
          findsNothing,
        );
        expect(find.byKey(const Key('blacklist_add_number_fab')), findsNothing);
        expect(
          find.byKey(const Key('blocked_blacklist_unblock_0912345001')),
          findsNothing,
        );
        expect(find.text('Chọn số cần bỏ chặn'), findsOneWidget);
        expect(
          find.byKey(const Key('blacklist_select_all_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blacklist_cancel_multi_select_button')),
          findsOneWidget,
        );

        final row1 = find.byKey(const Key('blocked_blacklist_row_0912345001'));
        final box1 = find.byKey(
          const Key('blacklist_unselected_box_0912345001'),
        );
        final avatar1 = find.descendant(
          of: row1,
          matching: find.byType(CircleAvatar),
        );
        expect(box1, findsOneWidget);
        expect(
          tester.getTopLeft(box1).dx,
          lessThan(tester.getTopLeft(avatar1).dx),
        );

        final submitFinder = find.byKey(
          const Key('blacklist_submit_unblock_selected_button'),
        );
        expect(submitFinder, findsOneWidget);
        expect(find.text('Bỏ chặn số đã chọn'), findsOneWidget);
        expect(tester.widget<FilledButton>(submitFinder).onPressed, isNull);

        await tester.tap(row1);
        await tester.pumpAndSettle();
        expect(find.text('Đã chọn 1 số'), findsOneWidget);
        expect(find.text('Bỏ chặn (1) số'), findsOneWidget);
        expect(tester.widget<FilledButton>(submitFinder).onPressed, isNotNull);
        final tick1 = find.byKey(
          const Key('blacklist_selected_tick_0912345001'),
        );
        expect(tick1, findsOneWidget);
        expect(
          tester.getTopLeft(tick1).dx,
          lessThan(tester.getTopLeft(avatar1).dx),
        );
        expect(
          find.byKey(const Key('blacklist_unselected_box_0912345001')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('blacklist_unselected_box_0912345002')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('blocked_blacklist_row_0912345002')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Đã chọn 2 số'), findsOneWidget);
        expect(find.text('Bỏ chặn (2) số'), findsOneWidget);
        expect(
          find.byKey(const Key('blacklist_selected_tick_0912345002')),
          findsOneWidget,
        );

        final selectAllButton = find.byKey(
          const Key('blacklist_select_all_button'),
        );
        await tester.tap(selectAllButton);
        await tester.pumpAndSettle();
        expect(find.text('Đã chọn 5 số'), findsOneWidget);
        expect(find.text('Bỏ chặn (5) số'), findsOneWidget);
        expect(
          find.descendant(
            of: selectAllButton,
            matching: find.text('Bỏ chọn hết'),
          ),
          findsOneWidget,
        );

        await tester.tap(selectAllButton);
        await tester.pumpAndSettle();
        expect(find.text('Chọn số cần bỏ chặn'), findsOneWidget);
        expect(find.text('Bỏ chặn số đã chọn'), findsOneWidget);
        expect(tester.widget<FilledButton>(submitFinder).onPressed, isNull);
        expect(
          find.descendant(of: selectAllButton, matching: find.text('Chọn hết')),
          findsOneWidget,
        );

        await tester.tap(selectAllButton);
        await tester.pumpAndSettle();
        await tester.tap(submitFinder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(find.text('Bỏ chặn 5 số này?'), findsOneWidget);
        expect(find.text('Bỏ chặn 5 số'), findsOneWidget);
        final scrollFinder = find.byKey(kUnblockDialogTargetsScrollListKey);
        expect(scrollFinder, findsOneWidget);
        expect(tester.getSize(scrollFinder).height, lessThanOrEqualTo(88.5));
        expect(
          find.descendant(
            of: scrollFinder,
            matching: find.text('0912 345 001 · Anh Nam'),
          ),
          findsOneWidget,
        );
        final scrollController = tester
            .widget<SingleChildScrollView>(scrollFinder)
            .controller!;
        expect(scrollController.position.maxScrollExtent, greaterThan(0));
        scrollController.jumpTo(scrollController.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: scrollFinder,
            matching: find.text('0912 345 005'),
          ),
          findsOneWidget,
        );

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Hủy'),
          ),
        );
        await tester.pumpAndSettle();
        expect(gateway.batchBlockCalls, isEmpty);
        expect(find.text('Đã chọn 5 số'), findsOneWidget);

        await tester.tap(submitFinder);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('blocked_blacklist_confirm_batch_unblock')),
        );
        await tester.pumpAndSettle();

        expect(gateway.batchBlockCalls.length, 1);
        expect(gateway.batchBlockCalls.single.$2, isFalse);
        expect(gateway.batchBlockCalls.single.$1, [
          '0912345001',
          '0912345002',
          '0912345003',
          '0912345004',
          '0912345005',
        ]);
        expect(gateway.currentBlacklist, isEmpty);
        expect(parentRefreshed, 1);
        expect(submitFinder, findsNothing);
        expect(
          find.byKey(const Key('blacklist_add_number_fab')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
          findsNothing,
        );
        expect(find.text('Danh sách chặn đang trống'), findsOneWidget);
        expect(find.text('Đã bỏ chặn 5 số.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'holding a blacklist row for 200ms enters multi-select with haptic feedback and deselecting the last item exits automatically',
      (tester) async {
        final hapticEvents = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'HapticFeedback.vibrate') {
            hapticEvents.add(call.arguments?.toString() ?? '');
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );

        final gateway = _FakeAddBlockedGateway(
          blacklist: const ['0912345001', '0912345002', '0912345003'],
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                initialSnapshot: snapshot,
                gateway: gateway,
                onChanged: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();

        final row1 = find.byKey(const Key('blocked_blacklist_row_0912345001'));
        final hold = await tester.startGesture(tester.getCenter(row1));
        await tester.pump(const Duration(milliseconds: 150));
        expect(
          find.byKey(const Key('blacklist_submit_unblock_selected_button')),
          findsNothing,
        );
        await tester.pump(const Duration(milliseconds: 55));
        await hold.up();
        await tester.pumpAndSettle();

        expect(hapticEvents, contains('HapticFeedbackType.selectionClick'));
        expect(find.text('Đã chọn 1 số'), findsOneWidget);
        expect(find.text('Bỏ chặn (1) số'), findsOneWidget);
        expect(
          find.byKey(const Key('blacklist_selected_tick_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blacklist_unselected_box_0912345002')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('blacklist_add_number_fab')), findsNothing);
        expect(
          find.byKey(const Key('blocked_blacklist_unblock_0912345001')),
          findsNothing,
        );

        await tester.tap(row1);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('blacklist_submit_unblock_selected_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('blacklist_add_number_fab')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blocked_blacklist_unblock_0912345001')),
          findsOneWidget,
        );

        await _holdFor200Ms(tester, row1);
        expect(find.text('Bỏ chặn (1) số'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('blacklist_submit_unblock_selected_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Bỏ chặn số này?'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('blocked_blacklist_confirm_batch_unblock')),
        );
        await tester.pumpAndSettle();

        expect(gateway.batchBlockCalls.length, 1);
        expect(gateway.batchBlockCalls.single.$1, ['0912345001']);
        expect(gateway.batchBlockCalls.single.$2, isFalse);
        expect(gateway.currentBlacklist, ['0912345002', '0912345003']);
        expect(find.text('Đã bỏ chặn 0912 345 001.'), findsOneWidget);
        expect(
          find.byKey(const Key('blacklist_submit_unblock_selected_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'switching tabs clears multi-select, search scopes Chọn hết to visible rows, and narrow light/dark layouts render without overflow',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final gateway = _FakeAddBlockedGateway(
          blacklist: const [
            '0912345001',
            '0912345002',
            '0912345003',
            '0912345004',
          ],
          contactsByCanonical: const {
            '0912345001': 'Anh Nam',
            '0912345002': 'Chị Hoa',
            '0912345003': 'Anh Nam Công Ty',
          },
        );
        addTearDown(gateway.dispose);
        final snapshot = await gateway.getStatus();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                initialSnapshot: snapshot,
                gateway: gateway,
                onChanged: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();

        await tester.drag(
          find.byKey(const Key('blocked_history_header')),
          const Offset(0, -320),
        );
        await tester.pumpAndSettle();
        final searchField = find.byKey(
          const Key('blocked_history_search_field'),
        );
        expect(searchField, findsOneWidget);

        await tester.enterText(searchField, 'Anh Nam');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('blocked_blacklist_row_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blocked_blacklist_row_0912345003')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blocked_blacklist_row_0912345002')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final selectAllButton = find.byKey(
          const Key('blacklist_select_all_button'),
        );
        await tester.tap(selectAllButton);
        await tester.pumpAndSettle();
        expect(find.text('Đã chọn 2 số'), findsOneWidget);
        expect(find.text('Bỏ chặn (2) số'), findsOneWidget);
        expect(
          find.descendant(
            of: selectAllButton,
            matching: find.text('Bỏ chọn hết'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byTooltip('Xóa tìm kiếm'));
        await tester.pumpAndSettle();
        expect(find.text('Đã chọn 2 số'), findsOneWidget);
        expect(
          find.byKey(const Key('blacklist_selected_tick_0912345001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blacklist_selected_tick_0912345003')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blacklist_unselected_box_0912345002')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: selectAllButton, matching: find.text('Chọn hết')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_history')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('blacklist_submit_unblock_selected_button')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('blacklist_submit_unblock_selected_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('blacklist_add_number_fab')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('blocked_blacklist_unblock_0912345001')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('blacklist_cancel_multi_select_button')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('blacklist_submit_unblock_selected_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('blacklist_add_number_fab')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.binding.setSurfaceSize(const Size(320, 640));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: BlockedCallsHistorySheet(
                key: const ValueKey('dark_narrow_blacklist_sheet'),
                initialSnapshot: snapshot,
                gateway: gateway,
                onChanged: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('blocked_sheet_tab_blacklist')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('blacklist_enter_multi_select_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Chọn số cần bỏ chặn'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
