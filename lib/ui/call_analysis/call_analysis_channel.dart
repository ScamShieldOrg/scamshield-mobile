import 'dart:async';

import 'package:flutter/services.dart';

import 'call_analysis_models.dart';

abstract class CallAnalysisGateway {
  Stream<String> get events;

  Future<String?> consumePendingOpenCallId();

  Future<CallAnalysisSnapshot> getStatus();

  Future<void> saveConfig({
    required bool autoSyncEnabled,
    required String apiBaseUrl,
  });

  Future<void> setAuthToken(String? token, {String? apiBaseUrl});

  Future<void> uploadWithTranscript({
    required String id,
    required String transcript,
  });

  Future<void> requestPermissions();

  Future<void> pickRecordingFolder();

  Future<void> clearRecordingFolder();

  Future<void> scanLatestNow();

  Future<void> retryAnalysis(String id);

  Future<bool> deleteAnalyzedCall(String id);

  Future<void> clearAnalyzedCalls();

  Future<bool> requestCallScreeningRole();

  Future<bool> toggleBlacklistNumber(String number);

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
              // Ignore platform stream error envelopes.
            }
          }
          return null;
        });
        try {
          await methodChannel.invokeMethod<void>('listen');
        } on MissingPluginException {
          // Ignored in non-Android test environments.
        } on PlatformException {
          // Ignored when native stream activation fails.
        }
      },
      onCancel: () async {
        _events.binaryMessenger.setMessageHandler(_events.name, null);
        try {
          await methodChannel.invokeMethod<void>('cancel');
        } on MissingPluginException {
          // Ignored in non-Android test environments.
        } on PlatformException {
          // Ignored when native stream cancellation fails.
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
  }) async {
    await _channel.invokeMethod<void>('saveConfig', {
      'autoSyncEnabled': autoSyncEnabled,
      'apiBaseUrl': apiBaseUrl,
    });
  }

  @override
  Future<void> setAuthToken(String? token, {String? apiBaseUrl}) async {
    try {
      await _channel.invokeMethod<void>('setAuthToken', {
        'token': token ?? '',
        if (apiBaseUrl != null && apiBaseUrl.trim().isNotEmpty)
          'apiBaseUrl': apiBaseUrl.trim(),
      });
    } on MissingPluginException {
      // Ignored in non-Android test environments.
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
  Future<void> requestPermissions() async {
    await _channel.invokeMethod<void>('requestPostCallPermissions');
  }

  @override
  Future<void> pickRecordingFolder() async {
    await _channel.invokeMethod<void>('pickRecordingFolder');
  }

  @override
  Future<void> clearRecordingFolder() async {
    await _channel.invokeMethod<void>('clearRecordingFolder');
  }

  @override
  Future<void> scanLatestNow() async {
    await _channel.invokeMethod<void>('scanLatestNow');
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
  Future<bool> toggleBlacklistNumber(String number) async {
    return (await _channel.invokeMethod<bool>('toggleBlacklistNumber', {
          'number': number,
        })) ==
        true;
  }

  @override
  Future<AudioPlaybackState> playAudio({
    required String recordId,
    required String audioUri,
    required String filename,
    double speed = 1.0,
  }) async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'playAudio',
      {
        'recordId': recordId,
        'audioUri': audioUri,
        'filename': filename,
        'speed': speed,
      },
    );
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
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
      'stopAudio',
    );
    return AudioPlaybackState.fromMap(_asMap(raw));
  }
}
