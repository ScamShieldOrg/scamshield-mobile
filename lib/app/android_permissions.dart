import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'android_platform_stub.dart'
    if (dart.library.io) 'android_platform_io.dart';

enum AndroidPermissionState {
  granted,
  denied,
  permanentlyDenied,
  unavailable;

  static AndroidPermissionState fromWire(Object? raw) {
    return switch (raw?.toString()) {
      'granted' => AndroidPermissionState.granted,
      'permanently_denied' => AndroidPermissionState.permanentlyDenied,
      'unavailable' => AndroidPermissionState.unavailable,
      _ => AndroidPermissionState.denied,
    };
  }

  bool get isGranted => this == AndroidPermissionState.granted;
  bool get isPermanentlyDenied =>
      this == AndroidPermissionState.permanentlyDenied;
  bool get isUnavailable => this == AndroidPermissionState.unavailable;
}

enum AndroidPermissionScope {
  mandatory('mandatory'),
  callRuntime('call_runtime'),
  notification('notification');

  const AndroidPermissionScope(this.wireValue);

  final String wireValue;
}

@immutable
class AndroidPermissionSnapshot {
  const AndroidPermissionSnapshot({
    required this.supported,
    required this.termsAccepted,
    required this.notifications,
    required this.sms,
    required this.notificationListener,
    required this.phoneState,
    required this.callLog,
    required this.audio,
    required this.callScreeningRole,
    this.callRedirectionRole = AndroidPermissionState.unavailable,
    this.openedSettings = false,
    this.busy = false,
  });

  static const unsupported = AndroidPermissionSnapshot(
    supported: false,
    termsAccepted: true,
    notifications: AndroidPermissionState.granted,
    sms: AndroidPermissionState.granted,
    notificationListener: AndroidPermissionState.granted,
    phoneState: AndroidPermissionState.granted,
    callLog: AndroidPermissionState.granted,
    audio: AndroidPermissionState.granted,
    callScreeningRole: AndroidPermissionState.unavailable,
  );

  final bool supported;
  final bool termsAccepted;
  final AndroidPermissionState notifications;
  final AndroidPermissionState sms;
  final AndroidPermissionState notificationListener;
  final AndroidPermissionState phoneState;
  final AndroidPermissionState callLog;
  final AndroidPermissionState audio;
  final AndroidPermissionState callScreeningRole;
  final AndroidPermissionState callRedirectionRole;
  final bool openedSettings;
  final bool busy;

  bool get hasMandatoryPermissions => notifications.isGranted && sms.isGranted;

  bool get requiresTermsGate =>
      supported && (!termsAccepted || !hasMandatoryPermissions);

  bool get hasMandatoryPermanentlyDenied =>
      notifications.isPermanentlyDenied || sms.isPermanentlyDenied;

  List<String> get missingMandatoryLabels => [
    if (!notifications.isGranted) 'Thông báo',
    if (!sms.isGranted) 'Tin nhắn SMS',
  ];

  bool get hasCallRuntimePermissions =>
      phoneState.isGranted &&
      callLog.isGranted &&
      audio.isGranted &&
      notifications.isGranted;

  bool get hasCallScreeningRoleSatisfied =>
      callScreeningRole.isGranted || callScreeningRole.isUnavailable;

  bool get hasAllCallPermissions =>
      hasCallRuntimePermissions && hasCallScreeningRoleSatisfied;

  bool get hasCallRuntimePermanentlyDenied =>
      phoneState.isPermanentlyDenied ||
      callLog.isPermanentlyDenied ||
      audio.isPermanentlyDenied ||
      notifications.isPermanentlyDenied;

  List<String> get missingCallLabels => [
    if (!phoneState.isGranted) 'Cuộc gọi',
    if (!callLog.isGranted) 'Nhật ký cuộc gọi',
    if (!audio.isGranted) 'Âm thanh',
    if (!notifications.isGranted) 'Thông báo',
    if (!hasCallScreeningRoleSatisfied) 'Chặn cuộc gọi',
  ];

  AndroidPermissionSnapshot copyWith({
    bool? supported,
    bool? termsAccepted,
    AndroidPermissionState? notifications,
    AndroidPermissionState? sms,
    AndroidPermissionState? notificationListener,
    AndroidPermissionState? phoneState,
    AndroidPermissionState? callLog,
    AndroidPermissionState? audio,
    AndroidPermissionState? callScreeningRole,
    AndroidPermissionState? callRedirectionRole,
    bool? openedSettings,
    bool? busy,
  }) {
    return AndroidPermissionSnapshot(
      supported: supported ?? this.supported,
      termsAccepted: termsAccepted ?? this.termsAccepted,
      notifications: notifications ?? this.notifications,
      sms: sms ?? this.sms,
      notificationListener: notificationListener ?? this.notificationListener,
      phoneState: phoneState ?? this.phoneState,
      callLog: callLog ?? this.callLog,
      audio: audio ?? this.audio,
      callScreeningRole: callScreeningRole ?? this.callScreeningRole,
      callRedirectionRole: callRedirectionRole ?? this.callRedirectionRole,
      openedSettings: openedSettings ?? this.openedSettings,
      busy: busy ?? this.busy,
    );
  }

  factory AndroidPermissionSnapshot.fromMap(Map<String, dynamic> map) {
    if (map['supported'] != true) {
      return unsupported;
    }
    return AndroidPermissionSnapshot(
      supported: true,
      termsAccepted: map['termsAccepted'] == true,
      notifications: AndroidPermissionState.fromWire(map['notifications']),
      sms: AndroidPermissionState.fromWire(map['sms']),
      notificationListener: AndroidPermissionState.fromWire(
        map['notificationListener'],
      ),
      phoneState: AndroidPermissionState.fromWire(map['phoneState']),
      callLog: AndroidPermissionState.fromWire(map['callLog']),
      audio: AndroidPermissionState.fromWire(map['audio']),
      callScreeningRole: AndroidPermissionState.fromWire(
        map['callScreeningRole'],
      ),
      callRedirectionRole: map.containsKey('callRedirectionRole')
          ? AndroidPermissionState.fromWire(map['callRedirectionRole'])
          : AndroidPermissionState.unavailable,
      openedSettings: map['openedSettings'] == true,
      busy: map['busy'] == true,
    );
  }
}

abstract class AndroidPermissionGateway {
  Future<AndroidPermissionSnapshot> getStatus();

  Future<AndroidPermissionSnapshot> setTermsAccepted(bool accepted);

  Future<AndroidPermissionSnapshot> requestScope(AndroidPermissionScope scope);

  Future<AndroidPermissionSnapshot> requestCallScreeningRole();

  Future<bool> openNotificationListenerSettings();

  Future<bool> openAppSettings();
}

class MethodChannelAndroidPermissionGateway
    implements AndroidPermissionGateway {
  const MethodChannelAndroidPermissionGateway({this.forceChannel = false});

  static const _channel = MethodChannel('scamshield/android_permissions');

  final bool forceChannel;

  bool get _canUseChannel => forceChannel || (!kIsWeb && isAndroidHostPlatform);

  Map<String, dynamic> _asMap(Object? raw) {
    if (raw is Map<Object?, Object?>) {
      return raw.map((key, value) => MapEntry(key.toString(), value));
    }
    return const {};
  }

  Future<AndroidPermissionSnapshot> _invokeSnapshot(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    if (!_canUseChannel) {
      return AndroidPermissionSnapshot.unsupported;
    }
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        method,
        arguments,
      );
      return AndroidPermissionSnapshot.fromMap(_asMap(raw));
    } on MissingPluginException {
      return AndroidPermissionSnapshot.unsupported;
    }
  }

  @override
  Future<AndroidPermissionSnapshot> getStatus() => _invokeSnapshot('getStatus');

  @override
  Future<AndroidPermissionSnapshot> setTermsAccepted(bool accepted) =>
      _invokeSnapshot('setTermsAccepted', {'accepted': accepted});

  @override
  Future<AndroidPermissionSnapshot> requestScope(
    AndroidPermissionScope scope,
  ) => _invokeSnapshot('requestScope', {'scope': scope.wireValue});

  @override
  Future<AndroidPermissionSnapshot> requestCallScreeningRole() =>
      _invokeSnapshot('requestCallScreeningRole');

  @override
  Future<bool> openNotificationListenerSettings() async {
    if (!_canUseChannel) return false;
    try {
      return (await _channel.invokeMethod<bool>(
            'openNotificationListenerSettings',
          )) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> openAppSettings() async {
    if (!_canUseChannel) return false;
    try {
      return (await _channel.invokeMethod<bool>('openAppSettings')) == true;
    } on MissingPluginException {
      return false;
    }
  }
}

class AndroidPermissionController extends ChangeNotifier {
  AndroidPermissionController({
    this.gateway = const MethodChannelAndroidPermissionGateway(),
  });

  final AndroidPermissionGateway gateway;

  AndroidPermissionSnapshot? _snapshot;
  bool _initialized = false;
  bool _requestInFlight = false;
  bool _awaitingTermsConfirmation = false;
  bool _disposed = false;

  AndroidPermissionSnapshot? get snapshot => _snapshot;
  bool get initialized => _initialized;
  bool get requestInFlight => _requestInFlight;
  bool get requiresTermsGate {
    final current = _snapshot;
    if (current == null || !current.supported) return false;
    return current.requiresTermsGate || _awaitingTermsConfirmation;
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _applySnapshot(AndroidPermissionSnapshot latest) {
    _snapshot = latest;
    _initialized = true;
    if (latest.requiresTermsGate) {
      _awaitingTermsConfirmation = true;
    } else if (!latest.supported) {
      _awaitingTermsConfirmation = false;
    }
  }

  Future<AndroidPermissionSnapshot> initialize() => refresh();

  Future<AndroidPermissionSnapshot> refresh() async {
    if (_requestInFlight) {
      return _snapshot ?? AndroidPermissionSnapshot.unsupported;
    }
    final latest = await gateway.getStatus();
    _applySnapshot(latest);
    _safeNotify();
    return latest;
  }

  Future<AndroidPermissionSnapshot> _runExclusive(
    Future<AndroidPermissionSnapshot> Function() action, {
    bool clearTermsConfirmationOnSuccess = false,
  }) async {
    if (_requestInFlight) {
      return _snapshot ?? AndroidPermissionSnapshot.unsupported;
    }
    _requestInFlight = true;
    _safeNotify();
    try {
      final latest = await action();
      _applySnapshot(latest);
      if (clearTermsConfirmationOnSuccess &&
          latest.supported &&
          latest.termsAccepted &&
          latest.hasMandatoryPermissions) {
        _awaitingTermsConfirmation = false;
      }
      return latest;
    } finally {
      _requestInFlight = false;
      _safeNotify();
    }
  }

  Future<AndroidPermissionSnapshot> requestMandatoryPermissions() {
    return _runExclusive(() async {
      var latest = await gateway.getStatus();
      if (latest.supported && !latest.hasMandatoryPermissions) {
        latest = await gateway.requestScope(AndroidPermissionScope.mandatory);
      }
      return latest;
    });
  }

  Future<AndroidPermissionSnapshot> confirmTerms() {
    return _runExclusive(() async {
      var latest = await gateway.getStatus();
      if (latest.supported && latest.hasMandatoryPermissions) {
        latest = await gateway.setTermsAccepted(true);
      }
      return latest;
    }, clearTermsConfirmationOnSuccess: true);
  }

  Future<AndroidPermissionSnapshot> ensureCallTabPermissions() {
    return _runExclusive(() async {
      var latest = await gateway.getStatus();
      if (!latest.supported) return latest;
      if (!latest.hasCallRuntimePermissions) {
        latest = await gateway.requestScope(AndroidPermissionScope.callRuntime);
        if (latest.openedSettings || latest.busy) {
          return latest;
        }
      }
      if (!latest.hasCallScreeningRoleSatisfied) {
        latest = await gateway.requestCallScreeningRole();
      }
      return latest;
    });
  }

  Future<AndroidPermissionSnapshot> ensureScanPermissions() {
    return _runExclusive(() async {
      var latest = await gateway.getStatus();
      if (latest.supported && !latest.hasCallRuntimePermissions) {
        latest = await gateway.requestScope(AndroidPermissionScope.callRuntime);
      }
      return latest;
    });
  }

  Future<AndroidPermissionSnapshot> ensureMessageWatcherPermissions() {
    return _runExclusive(() async {
      var latest = await gateway.getStatus();
      if (!latest.supported) return latest;
      if (!latest.hasMandatoryPermissions) {
        latest = await gateway.requestScope(AndroidPermissionScope.mandatory);
        if (latest.openedSettings || latest.busy) {
          return latest;
        }
      }
      if (!latest.notificationListener.isGranted) {
        final opened = await gateway.openNotificationListenerSettings();
        latest = latest.copyWith(openedSettings: opened);
      }
      return latest;
    });
  }

  Future<AndroidPermissionSnapshot> ensureCallScreeningProtoPermissions() {
    return _runExclusive(() async {
      var latest = await gateway.getStatus();
      if (!latest.supported) return latest;
      if (!latest.notifications.isGranted) {
        latest = await gateway.requestScope(
          AndroidPermissionScope.notification,
        );
        if (latest.openedSettings || latest.busy) {
          return latest;
        }
      }
      if (!latest.hasCallScreeningRoleSatisfied) {
        latest = await gateway.requestCallScreeningRole();
      }
      return latest;
    });
  }
}
