import 'dart:async';

import 'package:flutter/material.dart';

const Duration kSwipeDeleteUndoDuration = Duration(seconds: 10);

class DeferredSwipeDeleteController<T> {
  DeferredSwipeDeleteController({
    required this.onStateChanged,
    required this.onCommitDelete,
    this.onCommitted,
    this.onCommitFailed,
    this.undoDuration = kSwipeDeleteUndoDuration,
  });

  final VoidCallback onStateChanged;
  final Future<bool> Function(T item) onCommitDelete;
  final Future<void> Function()? onCommitted;
  final VoidCallback? onCommitFailed;
  final Duration undoDuration;

  T? _pendingItem;
  String? _pendingMessage;
  DateTime? _pendingDeadline;
  Duration? _suspendedRemaining;
  bool _suspended = false;
  final List<T> _committingItems = <T>[];
  Timer? _timer;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
  _snackBarController;
  ScaffoldMessengerState? _messenger;
  int _generation = 0;
  bool _settled = true;
  bool _disposed = false;

  Iterable<T> get hiddenItems sync* {
    final pending = _pendingItem;
    if (pending != null) {
      yield pending;
    }
    yield* _committingItems;
  }

  bool isHidden(T item) =>
      _pendingItem == item || _committingItems.contains(item);

  bool get hasPending => !_settled && _pendingItem != null;

  bool get isSuspended => _suspended && hasPending;

  bool get hasActiveUndoBanner => hasPending && !_suspended;

  void showFeedbackSnackBar(
    ScaffoldMessengerState? messenger,
    SnackBar snackBar,
  ) {
    if (messenger == null) return;
    if (hasActiveUndoBanner) {
      messenger.showSnackBar(snackBar);
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(snackBar);
  }

  void schedule({
    required T item,
    required String message,
    required ScaffoldMessengerState? messenger,
  }) {
    if (_disposed) return;
    if (hasPending) {
      flushPending(hideSnackBar: false);
    }

    final token = ++_generation;
    _pendingItem = item;
    _pendingMessage = message;
    _suspended = false;
    _suspendedRemaining = null;
    _settled = false;
    onStateChanged();

    _startPendingWindow(
      token: token,
      duration: undoDuration,
      message: message,
      messenger: messenger,
      clearExistingSnackBars: true,
    );
  }

  void _startPendingWindow({
    required int token,
    required Duration duration,
    required String message,
    required ScaffoldMessengerState? messenger,
    required bool clearExistingSnackBars,
  }) {
    _timer?.cancel();
    _pendingDeadline = DateTime.now().add(duration);
    _timer = Timer(duration, () => _settleCommit(token, hideSnackBar: true));

    if (messenger != null) {
      if (clearExistingSnackBars) {
        messenger
          ..clearSnackBars()
          ..removeCurrentSnackBar();
      } else {
        messenger.removeCurrentSnackBar();
      }
      final controller = messenger.showSnackBar(
        SnackBar(
          duration: duration,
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
        if (_suspended || _settled || token != _generation) return;
        if (reason == SnackBarClosedReason.swipe ||
            reason == SnackBarClosedReason.timeout) {
          _settleCommit(token, hideSnackBar: false);
        }
      });
    }
  }

  void _settleUndo(int token) {
    if (_disposed || _settled || _suspended || token != _generation) return;
    _settled = true;
    _timer?.cancel();
    _timer = null;
    _pendingItem = null;
    _pendingMessage = null;
    _pendingDeadline = null;
    _suspendedRemaining = null;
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
    final item = _pendingItem;
    if (item == null) return;

    _settled = true;
    _suspended = false;
    _suspendedRemaining = null;
    _timer?.cancel();
    _timer = null;
    _pendingItem = null;
    _pendingMessage = null;
    _pendingDeadline = null;

    final controller = _snackBarController;
    final messenger = _messenger;
    _snackBarController = null;
    _messenger = null;
    if (hideSnackBar && controller != null) {
      _closeSnackBar(controller, messenger, immediate: immediateHide);
    }

    _committingItems.add(item);
    if (!_disposed) {
      onStateChanged();
    }
    unawaited(_runCommit(item));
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

  Future<void> _runCommit(T item) async {
    var deleted = false;
    try {
      deleted = await onCommitDelete(item);
      if (deleted) {
        try {
          await onCommitted?.call();
        } catch (_) {}
      }
    } catch (_) {
      deleted = false;
    } finally {
      _committingItems.remove(item);
      if (!_disposed) {
        onStateChanged();
        if (!deleted) {
          onCommitFailed?.call();
        }
      }
    }
  }

  bool suspendPending() {
    if (_disposed || !hasPending || _suspended) return false;
    _suspended = true;
    final deadline = _pendingDeadline;
    if (deadline != null) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining > const Duration(milliseconds: 500)) {
        _suspendedRemaining = remaining < undoDuration
            ? remaining
            : undoDuration;
      } else {
        _suspendedRemaining = const Duration(milliseconds: 500);
      }
    } else {
      _suspendedRemaining = undoDuration;
    }
    _timer?.cancel();
    _timer = null;
    _pendingDeadline = null;

    final controller = _snackBarController;
    final messenger = _messenger;
    _snackBarController = null;
    _messenger = null;
    if (controller != null) {
      _closeSnackBar(controller, messenger, immediate: true);
    }
    onStateChanged();
    return true;
  }

  void restoreSuspended({required ScaffoldMessengerState? messenger}) {
    if (_disposed || !_suspended || !hasPending) return;
    final message = _pendingMessage;
    if (message == null) return;
    _suspended = false;
    final remaining = _suspendedRemaining ?? undoDuration;
    _suspendedRemaining = null;
    final token = ++_generation;
    _startPendingWindow(
      token: token,
      duration: remaining,
      message: message,
      messenger: messenger,
      clearExistingSnackBars: false,
    );
    onStateChanged();
  }

  void discardSuspended() {
    cancelPendingWithoutCommit();
  }

  void flushPending({bool hideSnackBar = true}) {
    _settleCommit(_generation, hideSnackBar: hideSnackBar, immediateHide: true);
  }

  void cancelPendingWithoutCommit() {
    _timer?.cancel();
    _timer = null;
    _pendingItem = null;
    _pendingMessage = null;
    _pendingDeadline = null;
    _suspendedRemaining = null;
    _suspended = false;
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
