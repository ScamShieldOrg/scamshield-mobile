import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum SharedCheckSource { text, image }

sealed class SharedCheckEvent {
  const SharedCheckEvent({required this.id, required this.source});

  final int id;
  final SharedCheckSource source;
}

final class SharedCheckLoading extends SharedCheckEvent {
  const SharedCheckLoading({required super.id, required super.source});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SharedCheckLoading && id == other.id && source == other.source;

  @override
  int get hashCode => Object.hash(SharedCheckLoading, id, source);

  @override
  String toString() => 'SharedCheckLoading(id: $id, source: $source)';
}

final class SharedCheckReady extends SharedCheckEvent {
  const SharedCheckReady({
    required super.id,
    required super.source,
    required this.text,
  });

  final String text;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SharedCheckReady &&
          id == other.id &&
          source == other.source &&
          text == other.text;

  @override
  int get hashCode => Object.hash(SharedCheckReady, id, source, text);

  @override
  String toString() =>
      'SharedCheckReady(id: $id, source: $source, textLength: ${text.length})';
}

final class SharedCheckFailed extends SharedCheckEvent {
  const SharedCheckFailed({
    required super.id,
    required super.source,
    required this.message,
  });

  final String message;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SharedCheckFailed &&
          id == other.id &&
          source == other.source &&
          message == other.message;

  @override
  int get hashCode => Object.hash(SharedCheckFailed, id, source, message);

  @override
  String toString() =>
      'SharedCheckFailed(id: $id, source: $source, message: $message)';
}

const _defaultShareErrorMessage =
    'Không thể đọc nội dung đã chia sẻ. Vui lòng thử lại.';

SharedCheckEvent? parseSharedCheckEvent(Object? raw) {
  if (raw is! Map<Object?, Object?>) {
    return null;
  }
  final rawId = raw['id'];
  final int? id;
  if (rawId is int) {
    id = rawId;
  } else if (rawId is num && rawId.toInt() == rawId) {
    id = rawId.toInt();
  } else {
    id = null;
  }
  if (id == null || id <= 0) {
    return null;
  }

  final rawSource = (raw['source'] as String?)?.trim().toLowerCase();
  final SharedCheckSource? source = switch (rawSource) {
    'text' => SharedCheckSource.text,
    'image' => SharedCheckSource.image,
    _ => null,
  };
  if (source == null) {
    return null;
  }

  final status = (raw['status'] as String?)?.trim().toLowerCase();
  switch (status) {
    case 'loading':
      return SharedCheckLoading(id: id, source: source);
    case 'ready':
      final text = (raw['text'] as String?)?.trim();
      if (text == null || text.isEmpty) {
        return null;
      }
      return SharedCheckReady(id: id, source: source, text: text);
    case 'error':
      final rawMessage = (raw['errorMessage'] as String?)?.trim();
      final message = (rawMessage == null || rawMessage.isEmpty)
          ? _defaultShareErrorMessage
          : rawMessage;
      return SharedCheckFailed(id: id, source: source, message: message);
    default:
      return null;
  }
}

abstract class ShareCheckGateway {
  Stream<SharedCheckEvent> get events;

  Future<SharedCheckEvent?> consumePendingShare();
}

class MethodChannelShareCheckGateway implements ShareCheckGateway {
  const MethodChannelShareCheckGateway();

  static const _channel = MethodChannel('scamshield/share_check');
  static const _events = EventChannel('scamshield/share_check_events');
  static Stream<SharedCheckEvent>? _sharedEvents;

  static Stream<SharedCheckEvent> _createSharedEventsStream() {
    final methodChannel = MethodChannel(_events.name, _events.codec);
    late StreamController<SharedCheckEvent> controller;
    late final Stream<SharedCheckEvent> stream;
    controller = StreamController<SharedCheckEvent>.broadcast(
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
              final parsed = parseSharedCheckEvent(decoded);
              if (parsed != null) {
                controller.add(parsed);
              }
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
  Stream<SharedCheckEvent> get events =>
      _sharedEvents ??= _createSharedEventsStream();

  @override
  Future<SharedCheckEvent?> consumePendingShare() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('consumePendingShare');
      return parseSharedCheckEvent(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

class ShareCheckController extends ChangeNotifier {
  SharedCheckEvent? _activeEvent;
  int _latestEventId = 0;
  final Set<int> _acknowledgedIds = <int>{};

  SharedCheckEvent? get activeEvent => _activeEvent;

  bool shouldAccept(SharedCheckEvent event) {
    if (_acknowledgedIds.contains(event.id) || event.id < _latestEventId) {
      return false;
    }
    final current = _activeEvent;
    if (current != null && current.id == event.id) {
      return current is SharedCheckLoading && event is! SharedCheckLoading;
    }
    return true;
  }

  bool receive(SharedCheckEvent event) {
    if (!shouldAccept(event)) {
      return false;
    }
    _latestEventId = event.id;
    _activeEvent = event;
    notifyListeners();
    return true;
  }

  void acknowledge(int id) {
    final current = _activeEvent;
    if (current == null || current.id != id || current is SharedCheckLoading) {
      return;
    }
    _acknowledgedIds.add(id);
    _activeEvent = null;
    notifyListeners();
  }
}
