import 'dart:async';

import 'package:flutter/services.dart';

import 'call_analysis_models.dart';

abstract class CallAnalysisGateway {
  Stream<String> get events;

  Future<String?> consumePendingOpenCallId();

  Future<PendingBlockedHistoryRequest?> consumePendingOpenBlockedHistory();

  Future<CallAnalysisSnapshot> getStatus();

  Future<void> saveConfig({
    required bool autoSyncEnabled,
    required String apiBaseUrl,
    int? historyTtlDays,
    bool? autoBlockOnScam,
    bool? callerIdEnabled,
  });

  Future<void> setActiveAccount(String? accountKey);

  Future<void> setAuthToken(String? token, {String? apiBaseUrl});

  Future<void> uploadWithTranscript({
    required String id,
    required String transcript,
  });

  Future<CallRecordingListResult> listCallRecordings({
    int maxItems = 20,
    int maxAgeDays = 30,
  });

  Future<StartRecordingAnalysisResult> analyzeSelectedRecording(
    CallRecordingCandidate candidate,
  );

  Future<void> retryAnalysis(String id);

  Future<bool> deleteAnalyzedCall(String id);

  Future<void> clearAnalyzedCalls();

  Future<bool> requestCallScreeningRole();

  Future<bool> requestCallRedirectionRole();

  Future<bool?> setNumberBlocked(String number, {required bool blocked});

  Future<List<String>> setNumbersBlocked(
    List<String> numbers, {
    required bool blocked,
  });

  Future<RecentCallListResult> listRecentCallNumbers({
    int maxItems = 20,
    int maxAgeDays = 30,
  });

  Future<String?> lookupContactName(String number);

  Future<bool> deleteBlockedCallHistory(
    String number, {
    List<int>? recordIds,
    int? maxTimestampMs,
  });

  Future<bool> clearBlockedCallHistory();

  Future<bool> openCallScreeningSettings();

  Future<bool> openOverlaySettings();

  Future<bool> configureCallerId({
    required String apiBaseUrl,
    bool triggerSync = true,
  });

  Future<bool> requestContactsPermissionIfNeeded({bool force = false});

  Future<AudioPlaybackState> playAudio({
    required String recordId,
    required String audioUri,
    required String filename,
    double speed = 1.0,
  });

  Future<AudioPlaybackState> pauseAudio();

  Future<AudioPlaybackState> resumeAudio();

  Future<AudioPlaybackState> seekAudio(int positionMs);

  Future<AudioPlaybackState> setAudioSpeed(double speed);

  Future<AudioPlaybackState> getPlaybackState();

  Future<AudioPlaybackState> stopAudio();
}

class MethodChannelCallAnalysisGateway implements CallAnalysisGateway {
  const MethodChannelCallAnalysisGateway();

  static const _channel = MethodChannel('scamshield/voip_shield');
  static const _events = EventChannel('scamshield/call_analysis_events');
  static Stream<String>? _sharedEvents;

  static Stream<String> _createSharedEventsStream() {
    final methodChannel = MethodChannel(_events.name, _events.codec);
    late StreamController<String> controller;
    late final Stream<String> stream;
    controller = StreamController<String>.broadcast(
      onListen: () async {
        _events.binaryMessenger.setMessageHandler(_events.name, (
          ByteData? reply,
        ) async {
          if (reply == null) {
            if (identical(_sharedEvents, stream)) {
              _sharedEvents = null;
            }
            if (!controller.isClosed) {
              await controller.close();
            }
          } else if (!controller.isClosed) {
            try {
              final decoded = _events.codec.decodeEnvelope(reply);
              controller.add(decoded?.toString() ?? '');
            } on PlatformException {
              return null;
            }
          }
          return null;
        });
        try {
          await methodChannel.invokeMethod<void>('listen');
        } on MissingPluginException {
          return;
        } on PlatformException {
          return;
        }
      },
      onCancel: () async {
        _events.binaryMessenger.setMessageHandler(_events.name, null);
        try {
          await methodChannel.invokeMethod<void>('cancel');
        } on MissingPluginException {
          return;
        } on PlatformException {
          return;
        }
      },
    );
    stream = controller.stream.handleError((_) {});
    return stream;
  }

  @override
  Stream<String> get events => _sharedEvents ??= _createSharedEventsStream();

  @override
  Future<String?> consumePendingOpenCallId() async {
    try {
      final raw = await _channel.invokeMethod<String>(
        'consumePendingOpenCallId',
      );
      final trimmed = raw?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<PendingBlockedHistoryRequest?>
  consumePendingOpenBlockedHistory() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'consumePendingOpenBlockedHistory',
      );
      return PendingBlockedHistoryRequest.fromWire(raw);
    } on MissingPluginException {
      return null;
    }
  }

  Map<String, dynamic> _asMap(Object? raw) {
    if (raw is Map<Object?, Object?>) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    return const {};
  }

  @override
  Future<CallAnalysisSnapshot> getStatus() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>('getStatus');
    return CallAnalysisSnapshot.fromMap(_asMap(raw));
  }

  @override
  Future<void> saveConfig({
    required bool autoSyncEnabled,
    required String apiBaseUrl,
    int? historyTtlDays,
    bool? autoBlockOnScam,
    bool? callerIdEnabled,
  }) async {
    final saved = await _channel.invokeMethod<bool>('saveConfig', {
      'autoSyncEnabled': autoSyncEnabled,
      'apiBaseUrl': apiBaseUrl,
      if (historyTtlDays != null)
        'historyTtlDays': clampAnalyzedCallTtlDays(historyTtlDays),
      'autoBlockOnScam': ?autoBlockOnScam,
      'callerIdEnabled': ?callerIdEnabled,
    });
    if (saved == false) {
      throw PlatformException(
        code: 'save_config_failed',
        message: 'Không thể lưu cài đặt phân tích cuộc gọi.',
      );
    }
  }

  @override
  Future<void> setActiveAccount(String? accountKey) async {
    try {
      await _channel.invokeMethod<bool>('setActiveAccount', {
        'accountKey': accountKey,
      });
    } on MissingPluginException {
      return;
    }
  }

  @override
  Future<void> setAuthToken(String? token, {String? apiBaseUrl}) async {
    try {
      await _channel.invokeMethod<bool>('setAuthToken', {
        'token': token ?? '',
        if (apiBaseUrl != null && apiBaseUrl.trim().isNotEmpty)
          'apiBaseUrl': apiBaseUrl.trim(),
      });
    } on MissingPluginException {
      return;
    }
  }

  @override
  Future<void> uploadWithTranscript({
    required String id,
    required String transcript,
  }) async {
    await _channel.invokeMethod<void>('uploadWithTranscript', {
      'id': id,
      'transcript': transcript,
    });
  }

  @override
  Future<CallRecordingListResult> listCallRecordings({
    int maxItems = 20,
    int maxAgeDays = 30,
  }) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'listCallRecordings',
        {'maxItems': maxItems, 'maxAgeDays': maxAgeDays},
      );
      if (raw == null) {
        return const CallRecordingListResult(items: []);
      }
      return CallRecordingListResult.fromMap(_asMap(raw));
    } on MissingPluginException {
      return const CallRecordingListResult(items: []);
    }
  }

  @override
  Future<StartRecordingAnalysisResult> analyzeSelectedRecording(
    CallRecordingCandidate candidate,
  ) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'analyzeSelectedRecording',
        candidate.toAnalyzePayload(),
      );
      if (raw == null) {
        return const StartRecordingAnalysisResult(
          ok: false,
          message:
              'Không thể bắt đầu phân tích bản ghi âm này. Vui lòng thử lại.',
        );
      }
      return StartRecordingAnalysisResult.fromMap(_asMap(raw));
    } on MissingPluginException {
      return const StartRecordingAnalysisResult(
        ok: false,
        message: 'Tính năng phân tích bản ghi âm chỉ khả dụng trên Android.',
      );
    } on PlatformException {
      return const StartRecordingAnalysisResult(
        ok: false,
        message:
            'Không thể bắt đầu phân tích bản ghi âm này. Vui lòng thử lại.',
      );
    }
  }

  @override
  Future<void> retryAnalysis(String id) async {
    await _channel.invokeMethod<void>('retryAnalysis', {'id': id});
  }

  @override
  Future<bool> deleteAnalyzedCall(String id) async {
    return (await _channel.invokeMethod<bool>('deleteAnalyzedCall', {
          'id': id,
        })) ==
        true;
  }

  @override
  Future<void> clearAnalyzedCalls() async {
    await _channel.invokeMethod<void>('clearAnalyzedCalls');
  }

  @override
  Future<bool> requestCallScreeningRole() async {
    try {
      return (await _channel.invokeMethod<bool>('requestCallScreeningRole')) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> requestCallRedirectionRole() async {
    try {
      return (await _channel.invokeMethod<bool>(
            'requestCallRedirectionRole',
          )) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool?> setNumberBlocked(String number, {required bool blocked}) async {
    try {
      return await _channel.invokeMethod<bool>('setNumberBlocked', {
        'number': number,
        'blocked': blocked,
        'enableScreening': blocked,
      });
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<List<String>> setNumbersBlocked(
    List<String> numbers, {
    required bool blocked,
  }) async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>(
        'setNumbersBlocked',
        {'numbers': numbers, 'blocked': blocked, 'enableScreening': blocked},
      );
      if (raw == null) return const [];
      return raw
          .map((e) => e?.toString().trim() ?? '')
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<RecentCallListResult> listRecentCallNumbers({
    int maxItems = 20,
    int maxAgeDays = 30,
  }) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'listRecentCallNumbers',
        {'maxItems': maxItems, 'maxAgeDays': maxAgeDays},
      );
      if (raw == null) {
        return const RecentCallListResult(items: []);
      }
      return RecentCallListResult.fromMap(_asMap(raw));
    } on MissingPluginException {
      return const RecentCallListResult(items: []);
    }
  }

  @override
  Future<String?> lookupContactName(String number) async {
    try {
      final raw = await _channel.invokeMethod<String>('lookupContactName', {
        'number': number,
      });
      final trimmed = raw?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> deleteBlockedCallHistory(
    String number, {
    List<int>? recordIds,
    int? maxTimestampMs,
  }) async {
    try {
      final args = <String, Object?>{'number': number};
      if (recordIds != null && recordIds.isNotEmpty) {
        args['recordIds'] = recordIds;
      }
      if (maxTimestampMs != null && maxTimestampMs > 0) {
        args['maxTimestampMs'] = maxTimestampMs;
      }
      return (await _channel.invokeMethod<bool>(
            'deleteBlockedCallHistory',
            args,
          )) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> clearBlockedCallHistory() async {
    try {
      return (await _channel.invokeMethod<bool>('clearBlockedCallHistory')) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> openCallScreeningSettings() async {
    try {
      return (await _channel.invokeMethod<bool>('openCallScreeningSettings')) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> openOverlaySettings() async {
    try {
      return (await _channel.invokeMethod<bool>('openOverlaySettings')) == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> configureCallerId({
    required String apiBaseUrl,
    bool triggerSync = true,
  }) async {
    final trimmedBase = apiBaseUrl.trim();
    if (trimmedBase.isEmpty) return false;
    try {
      return (await _channel.invokeMethod<bool>('configureCallerId', {
            'apiBaseUrl': trimmedBase,
            'triggerSync': triggerSync,
          })) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> requestContactsPermissionIfNeeded({bool force = false}) async {
    try {
      return (await _channel.invokeMethod<bool>(
            'requestContactsPermissionIfNeeded',
            force ? const {'force': true} : null,
          )) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<AudioPlaybackState> playAudio({
    required String recordId,
    required String audioUri,
    required String filename,
    double speed = 1.0,
  }) async {
    final raw = await _channel
        .invokeMethod<Map<Object?, Object?>>('playAudio', {
          'recordId': recordId,
          'audioUri': audioUri,
          'filename': filename,
          'speed': speed,
        });
    return AudioPlaybackState.fromMap(_asMap(raw));
  }

  @override
  Future<AudioPlaybackState> pauseAudio() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'pauseAudio',
    );
    return AudioPlaybackState.fromMap(_asMap(raw));
  }

  @override
  Future<AudioPlaybackState> resumeAudio() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'resumeAudio',
    );
    return AudioPlaybackState.fromMap(_asMap(raw));
  }

  @override
  Future<AudioPlaybackState> seekAudio(int positionMs) async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'seekAudio',
      {'positionMs': positionMs},
    );
    return AudioPlaybackState.fromMap(_asMap(raw));
  }

  @override
  Future<AudioPlaybackState> setAudioSpeed(double speed) async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'setAudioSpeed',
      {'speed': speed},
    );
    return AudioPlaybackState.fromMap(_asMap(raw));
  }

  @override
  Future<AudioPlaybackState> getPlaybackState() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'getPlaybackState',
    );
    return AudioPlaybackState.fromMap(_asMap(raw));
  }

  @override
  Future<AudioPlaybackState> stopAudio() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>('stopAudio');
    return AudioPlaybackState.fromMap(_asMap(raw));
  }
}
