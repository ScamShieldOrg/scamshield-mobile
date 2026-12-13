import 'dart:async';

import 'package:flutter/material.dart';

const Duration kSwipeDeleteUndoDuration = Duration(seconds: 10);

class DeferredSwipeDeleteController {
  DeferredSwipeDeleteController({
    required this.onStateChanged,
    required this.onCommitDelete,
    this.onCommitted,
    this.onCommitFailed,
    this.undoDuration = kSwipeDeleteUndoDuration,
  });

  final VoidCallback onStateChanged;
  final Future<bool> Function(String key) onCommitDelete;
  final Future<void> Function()? onCommitted;
  final VoidCallback? onCommitFailed;
  final Duration undoDuration;

  String? _pendingKey;
  final Set<String> _committingKeys = <String>{};
  Timer? _timer;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
  _snackBarController;
  ScaffoldMessengerState? _messenger;
  int _generation = 0;
  bool _settled = true;
  bool _disposed = false;

  bool isHidden(String key) =>
      _pendingKey == key || _committingKeys.contains(key);

  bool get hasPending => !_settled && _pendingKey != null;

  void schedule({
    required String key,
    required String message,
    required ScaffoldMessengerState? messenger,
  }) {
    if (_disposed) return;
    if (hasPending) {
      flushPending(hideSnackBar: false);
    }

    final token = ++_generation;
    _pendingKey = key;
    _settled = false;
    onStateChanged();

    _timer = Timer(
      undoDuration,
      () => _settleCommit(token, hideSnackBar: true),
    );

    if (messenger != null) {
      messenger
        ..clearSnackBars()
        ..removeCurrentSnackBar();
      final controller = messenger.showSnackBar(
        SnackBar(
          duration: undoDuration,
          content: Text(message),
          action: SnackBarAction(
            label: 'Hoàn tác',
            onPressed: () => _settleUndo(token),
          ),
        ),
      );
      _snackBarController = controller;
      _messenger = messenger;
      controller.closed.then((reason) {
        if (reason != SnackBarClosedReason.action) {
          _settleCommit(token, hideSnackBar: false);
        }
      });
    }
  }

  void _settleUndo(int token) {
    if (_disposed || _settled || token != _generation) return;
    _settled = true;
    _timer?.cancel();
    _timer = null;
    _pendingKey = null;
    _snackBarController = null;
    _messenger = null;
    onStateChanged();
  }

  void _settleCommit(
    int token, {
    required bool hideSnackBar,
    bool immediateHide = false,
  }) {
    if (_settled || token != _generation) return;
    final key = _pendingKey;
    if (key == null) return;

    _settled = true;
    _timer?.cancel();
    _timer = null;
    _pendingKey = null;

    final controller = _snackBarController;
    final messenger = _messenger;
    _snackBarController = null;
    _messenger = null;
    if (hideSnackBar && controller != null) {
      _closeSnackBar(controller, messenger, immediate: immediateHide);
    }

    _committingKeys.add(key);
    if (!_disposed) {
      onStateChanged();
    }
    unawaited(_runCommit(key));
  }

  void _closeSnackBar(
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason> controller,
    ScaffoldMessengerState? messenger, {
    required bool immediate,
  }) {
    void closeNow() {
      try {
        if (immediate && messenger != null && messenger.mounted) {
          messenger.removeCurrentSnackBar();
        } else {
          controller.close();
        }
      } catch (_) {}
    }

    if (_disposed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => closeNow());
      return;
    }
    closeNow();
  }

  Future<void> _runCommit(String key) async {
    var deleted = false;
    try {
      deleted = await onCommitDelete(key);
      if (deleted) {
        try {
          await onCommitted?.call();
        } catch (_) {}
      }
    } catch (_) {
      deleted = false;
    } finally {
      _committingKeys.remove(key);
      if (!_disposed) {
        onStateChanged();
        if (!deleted) {
          onCommitFailed?.call();
        }
      }
    }
  }

  void flushPending({bool hideSnackBar = true}) {
    _settleCommit(_generation, hideSnackBar: hideSnackBar, immediateHide: true);
  }

  void cancelPendingWithoutCommit() {
    _timer?.cancel();
    _timer = null;
    _pendingKey = null;
    _settled = true;
    _generation++;
    final controller = _snackBarController;
    final messenger = _messenger;
    _snackBarController = null;
    _messenger = null;
    if (controller != null) {
      _closeSnackBar(controller, messenger, immediate: true);
    }
    if (!_disposed) {
      onStateChanged();
    }
  }

  void dispose() {
    _disposed = true;
    flushPending(hideSnackBar: true);
  }
}
