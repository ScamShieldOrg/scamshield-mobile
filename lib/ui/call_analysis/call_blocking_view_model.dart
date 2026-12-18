import 'package:flutter/foundation.dart';

import 'call_analysis_channel.dart';
import 'call_analysis_models.dart';

enum CallBlockActionOutcome {
  busy,
  unsupportedDevice,
  screeningRoleDenied,
  failed,
  blockedIncomingAndOutgoing,
  blockedIncomingOnlyMissingRedirectionRole,
  blockedIncomingOnly,
  blockedStatusUnverified,
  unblocked,
}

@immutable
class CallBlockActionResult {
  const CallBlockActionResult({
    required this.outcome,
    required this.formattedPhoneNumber,
    this.refreshedSnapshot,
    this.callScreeningRoleHeld = false,
    this.callRedirectionRoleHeld = false,
    this.contactsPermissionGranted = false,
  });

  final CallBlockActionOutcome outcome;
  final String formattedPhoneNumber;
  final CallAnalysisSnapshot? refreshedSnapshot;
  final bool callScreeningRoleHeld;
  final bool callRedirectionRoleHeld;
  final bool contactsPermissionGranted;

  bool get isBusy => outcome == CallBlockActionOutcome.busy;

  bool get isSuccess =>
      outcome == CallBlockActionOutcome.blockedIncomingAndOutgoing ||
      outcome ==
          CallBlockActionOutcome.blockedIncomingOnlyMissingRedirectionRole ||
      outcome == CallBlockActionOutcome.blockedIncomingOnly ||
      outcome == CallBlockActionOutcome.blockedStatusUnverified ||
      outcome == CallBlockActionOutcome.unblocked;

  bool get showOpenSettingsAction =>
      outcome == CallBlockActionOutcome.screeningRoleDenied ||
      outcome ==
          CallBlockActionOutcome.blockedIncomingOnlyMissingRedirectionRole;
}

class CallBlockingViewModel extends ChangeNotifier {
  CallBlockingViewModel({required this.gateway});

  final CallAnalysisGateway gateway;

  bool _isMutating = false;
  bool _disposed = false;

  bool get isMutating => _isMutating;

  void _setMutating(bool value) {
    if (_isMutating == value) return;
    _isMutating = value;
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<CallBlockActionResult> blockNumber({
    required String rawNumber,
    required String formattedPhoneNumber,
    required bool callScreeningRoleAvailable,
    required bool callScreeningRoleHeld,
    required bool callRedirectionRoleAvailable,
    required bool callRedirectionRoleHeld,
    required bool contactsPermissionGranted,
    Future<void> Function()? onChanged,
  }) async {
    if (_isMutating) {
      return CallBlockActionResult(
        outcome: CallBlockActionOutcome.busy,
        formattedPhoneNumber: formattedPhoneNumber,
        callScreeningRoleHeld: callScreeningRoleHeld,
        callRedirectionRoleHeld: callRedirectionRoleHeld,
        contactsPermissionGranted: contactsPermissionGranted,
      );
    }
    if (!callScreeningRoleAvailable) {
      return CallBlockActionResult(
        outcome: CallBlockActionOutcome.unsupportedDevice,
        formattedPhoneNumber: formattedPhoneNumber,
        callScreeningRoleHeld: callScreeningRoleHeld,
        callRedirectionRoleHeld: callRedirectionRoleHeld,
        contactsPermissionGranted: contactsPermissionGranted,
      );
    }

    _setMutating(true);
    var screeningHeld = callScreeningRoleHeld;
    var redirectionHeld = callRedirectionRoleHeld;
    var contactsGranted = contactsPermissionGranted;
    try {
      if (!screeningHeld) {
        screeningHeld = await gateway.requestCallScreeningRole();
        if (!screeningHeld) {
          return CallBlockActionResult(
            outcome: CallBlockActionOutcome.screeningRoleDenied,
            formattedPhoneNumber: formattedPhoneNumber,
            callScreeningRoleHeld: false,
            callRedirectionRoleHeld: redirectionHeld,
            contactsPermissionGranted: contactsGranted,
          );
        }
      }

      if (callRedirectionRoleAvailable && !redirectionHeld) {
        redirectionHeld = await gateway.requestCallRedirectionRole();
      }

      final blocked = await gateway.setNumberBlocked(rawNumber, blocked: true);
      if (blocked != true) {
        return CallBlockActionResult(
          outcome: CallBlockActionOutcome.failed,
          formattedPhoneNumber: formattedPhoneNumber,
          callScreeningRoleHeld: screeningHeld,
          callRedirectionRoleHeld: redirectionHeld,
          contactsPermissionGranted: contactsGranted,
        );
      }

      if (!contactsGranted) {
        try {
          final granted = await gateway.requestContactsPermissionIfNeeded();
          if (granted) {
            contactsGranted = true;
          }
        } catch (_) {}
      }

      CallAnalysisSnapshot? refreshed;
      try {
        refreshed = await gateway.getStatus();
      } catch (_) {
        refreshed = null;
      }

      if (onChanged != null) {
        try {
          await onChanged();
        } catch (_) {}
      }

      final CallBlockActionOutcome outcome;
      if (refreshed == null) {
        outcome = CallBlockActionOutcome.blockedStatusUnverified;
      } else {
        final missingOutgoingRole =
            refreshed.callRedirectionRoleAvailable &&
            !refreshed.callRedirectionRoleHeld;
        if (missingOutgoingRole) {
          outcome =
              CallBlockActionOutcome.blockedIncomingOnlyMissingRedirectionRole;
        } else if (refreshed.callRedirectionRoleAvailable) {
          outcome = CallBlockActionOutcome.blockedIncomingAndOutgoing;
        } else {
          outcome = CallBlockActionOutcome.blockedIncomingOnly;
        }
      }

      return CallBlockActionResult(
        outcome: outcome,
        formattedPhoneNumber: formattedPhoneNumber,
        refreshedSnapshot: refreshed,
        callScreeningRoleHeld:
            refreshed?.callScreeningRoleHeld ?? screeningHeld,
        callRedirectionRoleHeld:
            refreshed?.callRedirectionRoleHeld ?? redirectionHeld,
        contactsPermissionGranted:
            refreshed?.contactsPermissionGranted ?? contactsGranted,
      );
    } catch (_) {
      return CallBlockActionResult(
        outcome: CallBlockActionOutcome.failed,
        formattedPhoneNumber: formattedPhoneNumber,
        callScreeningRoleHeld: screeningHeld,
        callRedirectionRoleHeld: redirectionHeld,
        contactsPermissionGranted: contactsGranted,
      );
    } finally {
      _setMutating(false);
    }
  }

  Future<CallBlockActionResult> unblockNumber({
    required String rawNumber,
    required String formattedPhoneNumber,
    Future<void> Function()? onChanged,
  }) async {
    if (_isMutating) {
      return CallBlockActionResult(
        outcome: CallBlockActionOutcome.busy,
        formattedPhoneNumber: formattedPhoneNumber,
      );
    }

    _setMutating(true);
    try {
      final result = await gateway.setNumberBlocked(rawNumber, blocked: false);
      if (result != false) {
        return CallBlockActionResult(
          outcome: CallBlockActionOutcome.failed,
          formattedPhoneNumber: formattedPhoneNumber,
        );
      }

      CallAnalysisSnapshot? refreshed;
      try {
        refreshed = await gateway.getStatus();
      } catch (_) {
        refreshed = null;
      }

      if (onChanged != null) {
        try {
          await onChanged();
        } catch (_) {}
      }

      return CallBlockActionResult(
        outcome: CallBlockActionOutcome.unblocked,
        formattedPhoneNumber: formattedPhoneNumber,
        refreshedSnapshot: refreshed,
        callScreeningRoleHeld: refreshed?.callScreeningRoleHeld ?? false,
        callRedirectionRoleHeld: refreshed?.callRedirectionRoleHeld ?? false,
        contactsPermissionGranted:
            refreshed?.contactsPermissionGranted ?? false,
      );
    } catch (_) {
      return CallBlockActionResult(
        outcome: CallBlockActionOutcome.failed,
        formattedPhoneNumber: formattedPhoneNumber,
      );
    } finally {
      _setMutating(false);
    }
  }

  Future<bool> openCallScreeningSettings() async {
    try {
      return await gateway.openCallScreeningSettings();
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
