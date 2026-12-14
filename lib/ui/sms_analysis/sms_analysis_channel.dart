import 'dart:async';

import 'package:flutter/services.dart';

import 'sms_analysis_models.dart';

abstract class SmsAnalysisGateway {
  Stream<String> get events;

  Future<SmsAnalysisSnapshot> getStatus();

  Future<List<AnalyzedSmsItem>> getMessagesForSender(String canonicalSender);

  Future<AnalyzedSmsItem?> getMessageById(String id);

  Future<RecentSmsSenderListResult> listRecentSmsSenders({int maxItems = 50});

  Future<int> addWatchedSenders(
    List<({String rawSender, String contactName})> senders,
  );

  Future<bool> removeWatchedSender(String canonicalSender);

  Future<bool> deleteMessagesForSender(
    String canonicalSender, {
    int? maxReceivedAtMs,
  });

  Future<bool> saveSettings({
    required bool smsEnabled,
    required bool zaloEnabled,
    required List<String> zaloWhitelist,
    String? apiBaseUrl,
    bool? autoUnwatchOnScam,
    int? notificationIntervalMinutes,
  });

  Future<bool> openNativeSmsBlock(String sender);

  Future<bool> retrySmsAnalysis(String id);

  Future<bool> deleteAnalyzedSms(String id);

  Future<bool> setActiveAccount(String? accountKey);

  Future<bool> setAuthToken(
    String? token, {
    String? accountKey,
    String? apiBaseUrl,
  });

  Future<String?> consumePendingOpenSmsId();

  Future<bool> consumePendingOpenSmsAnalysis();

  Future<bool> simulateZaloIncoming({
    required String sender,
    required String body,
  });
}

class MethodChannelSmsAnalysisGateway implements SmsAnalysisGateway {
  const MethodChannelSmsAnalysisGateway();

  static const _channel = MethodChannel('scamshield/sms_analysis');
  static const _events = EventChannel('scamshield/sms_analysis_events');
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

  Map<String, dynamic> _asMap(Object? raw) {
    if (raw is Map<Object?, Object?>) {
      return raw.map((key, value) => MapEntry(key.toString(), value));
    }
    return const {};
  }

  @override
  Future<SmsAnalysisSnapshot> getStatus() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getStatus',
      );
      if (raw == null) return const SmsAnalysisSnapshot.empty();
      return SmsAnalysisSnapshot.fromMap(_asMap(raw));
    } on MissingPluginException {
      return const SmsAnalysisSnapshot.empty();
    }
  }

  @override
  Future<List<AnalyzedSmsItem>> getMessagesForSender(
    String canonicalSender,
  ) async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>(
        'getMessagesForSender',
        {'canonicalSender': canonicalSender},
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map<Object?, Object?>>()
          .map((entry) => AnalyzedSmsItem.fromMap(_asMap(entry)))
          .where((item) => item.id.isNotEmpty)
          .toList(growable: false);
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<AnalyzedSmsItem?> getMessageById(String id) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getMessageById',
        {'id': id},
      );
      if (raw == null) return null;
      final item = AnalyzedSmsItem.fromMap(_asMap(raw));
      return item.id.isEmpty ? null : item;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<RecentSmsSenderListResult> listRecentSmsSenders({
    int maxItems = 50,
  }) async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'listRecentSmsSenders',
        {'maxItems': maxItems},
      );
      if (raw == null) {
        return const RecentSmsSenderListResult(items: []);
      }
      return RecentSmsSenderListResult.fromMap(_asMap(raw));
    } on MissingPluginException {
      return const RecentSmsSenderListResult(items: []);
    }
  }

  @override
  Future<int> addWatchedSenders(
    List<({String rawSender, String contactName})> senders,
  ) async {
    try {
      final count = await _channel.invokeMethod<int>('addWatchedSenders', {
        'senders': [
          for (final sender in senders)
            {
              'rawSender': sender.rawSender.trim(),
              'contactName': sender.contactName.trim(),
            },
        ],
      });
      return count ?? 0;
    } on MissingPluginException {
      return 0;
    }
  }

  @override
  Future<bool> removeWatchedSender(String canonicalSender) async {
    try {
      return (await _channel.invokeMethod<bool>('removeWatchedSender', {
            'canonicalSender': canonicalSender,
          })) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> deleteMessagesForSender(
    String canonicalSender, {
    int? maxReceivedAtMs,
  }) async {
    try {
      return (await _channel.invokeMethod<bool>('deleteMessagesForSender', {
            'canonicalSender': canonicalSender,
            'maxReceivedAtMs': ?maxReceivedAtMs,
          })) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> saveSettings({
    required bool smsEnabled,
    required bool zaloEnabled,
    required List<String> zaloWhitelist,
    String? apiBaseUrl,
    bool? autoUnwatchOnScam,
    int? notificationIntervalMinutes,
  }) async {
    try {
      return (await _channel.invokeMethod<bool>('saveSettings', {
            'smsEnabled': smsEnabled,
            'zaloEnabled': zaloEnabled,
            'zaloWhitelist': zaloWhitelist,
            if (apiBaseUrl != null && apiBaseUrl.trim().isNotEmpty)
              'apiBaseUrl': apiBaseUrl.trim(),
            'autoUnwatchOnScam': ?autoUnwatchOnScam,
            'notificationIntervalMinutes': ?notificationIntervalMinutes,
          })) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> openNativeSmsBlock(String sender) async {
    try {
      return (await _channel.invokeMethod<bool>('openNativeSmsBlock', {
            'sender': sender,
          })) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> retrySmsAnalysis(String id) async {
    try {
      return (await _channel.invokeMethod<bool>('retrySmsAnalysis', {
            'id': id,
          })) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> deleteAnalyzedSms(String id) async {
    try {
      return (await _channel.invokeMethod<bool>('deleteAnalyzedSms', {
            'id': id,
          })) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> setActiveAccount(String? accountKey) async {
    try {
      return (await _channel.invokeMethod<bool>('setActiveAccount', {
            'accountKey': accountKey,
          })) ==
          true;
    } on MissingPluginException {
      return true;
    }
  }

  @override
  Future<bool> setAuthToken(
    String? token, {
    String? accountKey,
    String? apiBaseUrl,
  }) async {
    try {
      return (await _channel.invokeMethod<bool>('setAuthToken', {
            'token': token ?? '',
            if (accountKey != null && accountKey.trim().isNotEmpty)
              'accountKey': accountKey.trim(),
            if (apiBaseUrl != null && apiBaseUrl.trim().isNotEmpty)
              'apiBaseUrl': apiBaseUrl.trim(),
          })) ==
          true;
    } on MissingPluginException {
      return true;
    }
  }

  @override
  Future<String?> consumePendingOpenSmsId() async {
    try {
      final raw = await _channel.invokeMethod<String>(
        'consumePendingOpenSmsId',
      );
      final trimmed = raw?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> consumePendingOpenSmsAnalysis() async {
    try {
      return (await _channel.invokeMethod<bool>(
            'consumePendingOpenSmsAnalysis',
          )) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> simulateZaloIncoming({
    required String sender,
    required String body,
  }) async {
    try {
      return (await _channel.invokeMethod<bool>('simulateZaloIncoming', {
            'sender': sender,
            'body': body,
          })) ==
          true;
    } on MissingPluginException {
      return false;
    }
  }
}
