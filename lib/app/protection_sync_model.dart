import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../data/repositories/protection_sync_repository.dart';
import 'auth_state.dart';

class ProtectionSyncModel extends ChangeNotifier {
  ProtectionSyncModel(
    this.auth,
    this.prompt, {
    this.repository = const ProtectionSyncRepository(),
  });
  final AuthState auth;
  final Future<bool> Function(String) prompt;
  final ProtectionSyncRepository repository;
  String? owner;
  Set<String>? options;
  late int historyDays;
  Timer? _timer;
  int _generation = 0;
  int _delay = 2;
  bool _visible = true;
  bool failed = false;
  bool busy = false;

  void listenForChanges() {
    repository.service.listen((event) {
      if (_visible && !busy && owner != null && (options?.length ?? 0) > 1) {
        if (event == 'online') {
          restart();
        } else if (event == 'changed' && !failed) {
          final version = _generation;
          _timer?.cancel();
          _timer = Timer(const Duration(seconds: 2), () => _run(version));
        }
      }
    });
  }

  void sessionChanged() {
    final id = auth.isAuthenticated ? auth.user?.id : null;
    final next = id == null ? null : 'user:$id';
    if (owner == next) return;
    owner = next;
    options = null;
    failed = false;
    _delay = 2;
    restart();
  }

  void foreground(bool value) {
    _visible = value;
    restart();
  }

  void restart() {
    _timer?.cancel();
    final version = ++_generation;
    busy = false;
    if (owner != null && _visible) {
      _timer = Timer(Duration.zero, () => _run(version));
    }
    notifyListeners();
  }

  Future<void> save(String account, Set<String> selected, {int? days}) async {
    if (owner != account) return;
    _timer?.cancel();
    final version = ++_generation;
    try {
      await repository.configure(account, selected, days);
      if (version == _generation && days != null) historyDays = days;
      if (version == _generation) options = {'ASKED', ...selected};
    } finally {
      if (version == _generation) restart();
    }
  }

  Future<void> _run(int version) async {
    bool active() => version == _generation;
    if (!active()) return;
    final account = owner!;
    var seconds = 60;
    busy = true;
    notifyListeners();
    try {
      final groups = await repository.options(account);
      if (!active()) return;
      final storedDays = await repository.historyDays(account);
      if (!active()) return;
      historyDays = storedDays;
      options = groups;
      failed = false;
      notifyListeners();
      if (!groups.contains('ASKED')) {
        if (!await prompt(account)) seconds = 2;
        return;
      }
      var token = auth.session!.accessToken;
      await repository.sync(account, groups, active, (rejected) async {
        if (!active()) throw StateError('Session changed');
        token = await auth.resolveAccessToken(token, rejected: rejected);
        if (!active()) throw StateError('Session changed');
        return token;
      });
      if (active() && groups.contains('TTL')) {
        final updated = await repository.historyDays(account);
        if (active()) historyDays = updated;
      }
      if (active()) _delay = 2;
    } on MissingPluginException {
      seconds = 0;
    } catch (_) {
      if (active()) {
        failed = true;
        seconds = _delay;
        _delay = (_delay * 2).clamp(2, 300);
      }
    } finally {
      if (active()) {
        busy = false;
        if (seconds > 0) {
          _timer = Timer(Duration(seconds: seconds), () => _run(version));
        }
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    repository.service.listen(null);
    super.dispose();
  }
}
