import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../app/share_check_channel.dart';
import '../../data/repositories/scam_check_repository.dart';
import '../../data/services/scam_check_service.dart';
import '../auth/session_expired_dialog.dart';
import '../dispute/submit_dispute_screen.dart';
import '../dispute/submit_dispute_validation.dart';
import '../report/report_screen.dart';
import '../report/report_target_validation.dart';
import '../shared/scamshield_navigation.dart';
import '../shared/scamshield_toast.dart';
import 'scam_check_composer.dart';
import 'scam_check_error_callout.dart';
import 'scam_check_loading_card.dart';
import 'scam_check_quick_demo.dart';
import 'scam_check_quota_widgets.dart';
import 'scam_check_result_card.dart';
import 'scam_check_submitted_bubble.dart';
import 'scam_check_validation.dart';

class ScamCheckCard extends StatefulWidget {
  const ScamCheckCard({
    super.key,
    this.accessToken,
    this.deferQuotaLoad = false,
    this.onFollowUpTabChanged,
    this.onOpenLogin,
    this.idleHeader,
    this.idleFooter,
  });

  final String? accessToken;
  final bool deferQuotaLoad;
  final ValueChanged<ScamShieldTab>? onFollowUpTabChanged;
  final VoidCallback? onOpenLogin;
  final Widget? idleHeader;
  final Widget? idleFooter;

  @override
  State<ScamCheckCard> createState() => _ScamCheckCardState();
}

class _ScamCheckCardState extends State<ScamCheckCard> {
  static const _undoTimeout = Duration(seconds: 7);
  static const double _collapseScrollThreshold = 24;
  static const double _expandScrollThreshold = 16;

  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _formKey = GlobalKey<FormState>();
  final _activeScrollController = ScrollController();

  ScamCheckType? _manualType;
  final Map<ScamCheckType, String> _draftsByType = {};
  ScamCheckType get _type =>
      _manualType ?? inferCheckTypeFromContent(_controller.text);

  late final ScamCheckRepository _repository;
  ScamCheckQuota? _quota;
  ScamCheckResult? _result;
  String? _quotaError;
  String? _scanError;
  String _lastSubmittedContent = '';
  ScamCheckType? _lastSubmittedType;
  ({String text, ScamCheckType? manualType})? _undoSnapshot;
  Timer? _undoTimer;

  bool _busy = false;
  bool _quotaLoading = false;
  bool _checking = false;
  bool _scanning = false;
  bool _openingFollowUp = false;
  bool _shareLoading = false;
  bool _composerCollapsed = false;
  double _scrollDragAccumulator = 0;
  int _sessionVersion = 0;
  ShareCheckController? _shareController;

  bool _isCurrent(int version) => mounted && version == _sessionVersion;

  bool get _exhausted => _quota?.remaining == 0 && _quotaError == null;

  bool get _hasActiveView =>
      _scanning || _result != null || (_scanError != null && !_exhausted);

  bool get _isResultStale =>
      _result != null &&
      _controller.text.trim() != _lastSubmittedContent.trim();

  @override
  void didUpdateWidget(covariant ScamCheckCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.deferQuotaLoad) {
      return;
    }
    final becameReady = oldWidget.deferQuotaLoad && !widget.deferQuotaLoad;
    final tokenUnchanged =
        oldWidget.accessToken == widget.accessToken ||
        (widget.accessToken != null &&
            context.read<AuthState?>()?.ownsAccessToken(
                  oldWidget.accessToken,
                ) ==
                true);
    if (!becameReady && tokenUnchanged) {
      return;
    }
    if (!tokenUnchanged) {
      _sessionVersion++;
      _busy = false;
      _quotaLoading = false;
      _checking = false;
      _scanning = false;
      _quota = null;
      _quotaError = null;
      if (!_openingFollowUp || oldWidget.accessToken != null) {
        _result = null;
        _lastSubmittedContent = '';
        _lastSubmittedType = null;
      }
      _scanError = null;
    }
    _refreshQuota();
  }

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
    _repository = ScamCheckRepository(
      resolveToken: context.read<AuthState?>()?.resolveAccessToken,
    );
    if (!widget.deferQuotaLoad) {
      _refreshQuota();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextShareController = context.read<ShareCheckController?>();
    if (!identical(_shareController, nextShareController)) {
      _shareController?.removeListener(_onShareCheckChanged);
      _shareController = nextShareController;
      _shareController?.addListener(_onShareCheckChanged);
      final active = _shareController?.activeEvent;
      _shareLoading = active is SharedCheckLoading;
      if (active != null && active is! SharedCheckLoading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _applyActiveShareEvent(_shareController?.activeEvent);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _undoTimer?.cancel();
    _focusNode.removeListener(_onFocusChanged);
    _shareController?.removeListener(_onShareCheckChanged);
    _shareController = null;
    _controller.dispose();
    _focusNode.dispose();
    _activeScrollController.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus && _composerCollapsed && mounted) {
      _setComposerCollapsed(false);
    }
  }

  void _setComposerCollapsed(bool collapsed) {
    if (_composerCollapsed == collapsed) return;
    setState(() => _composerCollapsed = collapsed);
  }

  bool _handleResultScroll(ScrollNotification notification) {
    if (_result == null || _scanning || _exhausted || _focusNode.hasFocus) {
      return false;
    }
    if (notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final metrics = notification.metrics;
    final canScrollContent = metrics.maxScrollExtent > _collapseScrollThreshold;

    if (notification is ScrollEndNotification) {
      _scrollDragAccumulator = 0;
      if (canScrollContent && metrics.pixels <= 8 && _composerCollapsed) {
        _setComposerCollapsed(false);
      }
      return false;
    }

    final double delta;
    if (notification is ScrollUpdateNotification) {
      if (canScrollContent && metrics.pixels <= 8) {
        _scrollDragAccumulator = 0;
        if (_composerCollapsed) {
          _setComposerCollapsed(false);
        }
        return false;
      }
      if (notification.dragDetails == null) return false;
      delta = notification.scrollDelta ?? 0;
    } else if (notification is OverscrollNotification) {
      if (notification.dragDetails == null) return false;
      delta = notification.overscroll;
    } else {
      return false;
    }

    if (delta == 0) return false;
    if ((delta > 0 && _scrollDragAccumulator < 0) ||
        (delta < 0 && _scrollDragAccumulator > 0)) {
      _scrollDragAccumulator = 0;
    }
    _scrollDragAccumulator += delta;

    if (!_composerCollapsed &&
        _scrollDragAccumulator >= _collapseScrollThreshold) {
      _scrollDragAccumulator = 0;
      _setComposerCollapsed(true);
    } else if (_composerCollapsed &&
        _scrollDragAccumulator <= -_expandScrollThreshold) {
      _scrollDragAccumulator = 0;
      _setComposerCollapsed(false);
    }
    return false;
  }

  void _clearUndoSnapshot() {
    _undoTimer?.cancel();
    _undoTimer = null;
    _undoSnapshot = null;
  }

  void _onShareCheckChanged() {
    if (!mounted) return;
    _applyActiveShareEvent(_shareController?.activeEvent);
  }

  void _applyActiveShareEvent(SharedCheckEvent? event) {
    if (!mounted) return;
    if (event != null) {
      _composerCollapsed = false;
      _scrollDragAccumulator = 0;
    }
    switch (event) {
      case null:
        if (_shareLoading) {
          setState(() => _shareLoading = false);
        }
      case SharedCheckLoading():
        if (!_shareLoading) {
          setState(() => _shareLoading = true);
        }
      case SharedCheckReady(:final id, :final source, :final text):
        final sharedText = text.trim();
        final wasChecking = _checking || _scanning;
        if (wasChecking) {
          _sessionVersion++;
          _busy = false;
          _checking = false;
          _scanning = false;
        }
        _clearUndoSnapshot();
        _shareLoading = false;
        _manualType = null;
        _controller.value = _formatPhoneInput(
          TextEditingValue(
            text: sharedText,
            selection: TextSelection.collapsed(offset: sharedText.length),
          ),
        );
        _shareController?.acknowledge(id);
        setState(() {
          _result = null;
          _scanError = null;
          _lastSubmittedContent = '';
          _lastSubmittedType = null;
        });
        if (wasChecking) {
          _refreshQuota();
        }
        _showSnackBar(
          source == SharedCheckSource.image
              ? 'Đã nhận nội dung từ ảnh chia sẻ.'
              : 'Đã nhận nội dung từ chia sẻ.',
          duration: const Duration(milliseconds: 1500),
        );
      case SharedCheckFailed(:final id, :final message):
        if (_shareLoading) {
          setState(() => _shareLoading = false);
        }
        _shareController?.acknowledge(id);
        _showSnackBar(message);
    }
  }

  void _showSnackBar(
    String message, {
    Duration duration = const Duration(milliseconds: 4000),
  }) {
    if (Overlay.maybeOf(context, rootOverlay: true) != null) {
      ScamShieldToast.show(context, message: message, duration: duration);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: duration));
  }

  String? _validate(String? value) {
    final input = value?.trim() ?? '';
    return input.isEmpty
        ? 'Hãy nhập nội dung cần kiểm tra.'
        : getScamCheckFormatError(input, _type);
  }

  TextEditingValue _formatPhoneInput(TextEditingValue value) {
    if (!value.composing.isCollapsed ||
        (_manualType != null && _manualType != ScamCheckType.phone) ||
        inferCheckTypeFromContent(value.text) != ScamCheckType.phone) {
      return value;
    }

    final formatted = formatReportPhoneInput(value.text);
    if (formatted == value.text) return value;
    final digits = RegExp(r'\d');
    int mapOffset(int offset) {
      if (offset < 0 || offset >= value.text.length) return formatted.length;
      final count = digits.allMatches(value.text.substring(0, offset)).length;
      if (count == 0) return formatted.startsWith('+') && offset > 0 ? 1 : 0;
      return digits.allMatches(formatted).elementAt(count - 1).end;
    }

    return TextEditingValue(
      text: formatted,
      selection: value.selection.copyWith(
        baseOffset: mapOffset(value.selection.baseOffset),
        extentOffset: mapOffset(value.selection.extentOffset),
      ),
    );
  }

  void _inputChanged() {
    _formKey.currentState?.clearError();
    _draftsByType[_type] = _controller.text;
    if (_controller.text.isNotEmpty && _undoSnapshot != null) {
      _clearUndoSnapshot();
    }
    setState(() {
      if (_result == null) {
        _scanError = null;
      }
    });
  }

  void _handleModeChanged(ScamCheckType? nextType) {
    final previousManual = _manualType;
    final currentText = _controller.text;
    if (previousManual == nextType) return;

    if (previousManual != null) {
      _draftsByType[previousManual] = currentText;
    } else if (currentText.isNotEmpty) {
      _draftsByType[_type] = currentText;
    }

    _manualType = nextType;

    String? restoredText;
    if (nextType != null) {
      final savedForNext = _draftsByType[nextType] ?? '';
      if (previousManual != null) {
        restoredText = savedForNext;
      } else if (savedForNext.isNotEmpty && savedForNext != currentText) {
        restoredText = savedForNext;
      } else if (currentText.isNotEmpty &&
          getScamCheckFormatError(currentText, nextType) != null) {
        restoredText = savedForNext;
      }
    }

    if (restoredText != null && restoredText != currentText) {
      _clearUndoSnapshot();
      _controller.value = _formatPhoneInput(
        TextEditingValue(
          text: restoredText,
          selection: TextSelection.collapsed(offset: restoredText.length),
        ),
      );
    }

    _inputChanged();
  }

  void _handleClear() {
    final currentText = _controller.text;
    if (currentText.isEmpty) return;
    _undoTimer?.cancel();
    _undoSnapshot = (text: currentText, manualType: _manualType);
    _undoTimer = Timer(_undoTimeout, () {
      if (mounted) {
        setState(() => _undoSnapshot = null);
      }
    });
    _controller.clear();
    _formKey.currentState?.clearError();
    setState(() {});
    _focusNode.requestFocus();
  }

  void _handleUndoClear() {
    final snapshot = _undoSnapshot;
    if (snapshot == null) return;
    _clearUndoSnapshot();
    _manualType = snapshot.manualType;
    _controller.value = TextEditingValue(
      text: snapshot.text,
      selection: TextSelection.collapsed(offset: snapshot.text.length),
    );
    _formKey.currentState?.clearError();
    setState(() {});
    _focusNode.requestFocus();
  }

  void _handleSelectScenario(ScamCheckQuickScenario scenario) {
    _clearUndoSnapshot();
    _manualType = null;
    _controller.value = _formatPhoneInput(
      TextEditingValue(
        text: scenario.sample,
        selection: TextSelection.collapsed(offset: scenario.sample.length),
      ),
    );
    _formKey.currentState?.clearError();
    setState(() {
      _scanError = null;
    });
    _focusNode.requestFocus();
  }

  void _handleReset() {
    _clearUndoSnapshot();
    _draftsByType.clear();
    _controller.clear();
    _manualType = null;
    _formKey.currentState?.clearError();
    setState(() {
      _result = null;
      _composerCollapsed = false;
      _scrollDragAccumulator = 0;
      _scanError = null;
      _lastSubmittedContent = '';
      _lastSubmittedType = null;
    });
  }

  Future<void> _refreshQuota({bool promptOnExpired = false}) async {
    if (_busy || _quotaLoading) return;
    final version = _sessionVersion;
    setState(() => _quotaLoading = true);
    try {
      await _updateQuota(
        _repository.refreshQuota(accessToken: widget.accessToken),
        version,
        signInOnRejection: promptOnExpired ? widget.accessToken : null,
      );
    } finally {
      if (_isCurrent(version)) setState(() => _quotaLoading = false);
    }
  }

  Future<bool> _updateQuota(
    Future<ScamCheckQuota> request,
    int version, {
    String? signInOnRejection,
  }) async {
    try {
      final quota = await request;
      if (_isCurrent(version)) {
        setState(() {
          _quota = quota;
          _quotaError = null;
        });
      }
      return true;
    } on Exception catch (error) {
      if (_isCurrent(version)) {
        setState(() {
          _quota = null;
          _quotaError = error is ScamCheckApiException
              ? error.message
              : 'Chưa tải được số lượt kiểm tra. Vui lòng cập nhật lại.';
        });
      }
      if (signInOnRejection != null &&
          _isCurrent(version) &&
          error is ScamCheckApiException &&
          error.statusCode == 401) {
        await _promptExpiredSession(signInOnRejection);
      }
      return false;
    }
  }

  Future<void> _promptExpiredSession(String token) async {
    final auth = context.read<AuthState?>();
    if (auth == null || !auth.ownsAccessToken(token)) return;
    await showSessionExpiredDialog(
      context,
      expiredToken: auth.session!.accessToken,
    );
  }

  Future<void> _check({
    String? overrideContent,
    ScamCheckType? overrideType,
  }) async {
    if (_busy) return;
    final rawInput = overrideContent ?? _controller.text.trim();
    final checkType = overrideType ?? _type;
    if (overrideContent == null && !_formKey.currentState!.validate()) {
      return;
    }
    if (rawInput.isEmpty) return;

    final demoResult = findScamCheckQuickDemo(checkType, rawInput);
    if (demoResult != null) {
      FocusScope.of(context).unfocus();
      _clearUndoSnapshot();
      setState(() {
        _result = demoResult;
        _scanError = null;
        _composerCollapsed = false;
        _scrollDragAccumulator = 0;
        _lastSubmittedContent = rawInput;
        _lastSubmittedType = checkType;
      });
      _scrollActiveTop();
      return;
    }

    final version = _sessionVersion;
    final accessToken = widget.accessToken;
    FocusScope.of(context).unfocus();
    _clearUndoSnapshot();
    setState(() {
      _busy = true;
      _checking = true;
      _scanning = true;
      _result = null;
      _scanError = null;
      _composerCollapsed = false;
      _scrollDragAccumulator = 0;
      _lastSubmittedContent = rawInput;
      _lastSubmittedType = checkType;
    });
    _scrollActiveTop();
    try {
      if (!await _updateQuota(
            _repository.refreshQuota(accessToken: accessToken),
            version,
            signInOnRejection: accessToken,
          ) ||
          !_isCurrent(version) ||
          _quota!.remaining == 0) {
        return;
      }
      var restoreSession = false;
      try {
        final result = await _repository.analyze(
          checkType.apiType,
          rawInput,
          accessToken: accessToken,
        );
        if (_isCurrent(version)) {
          setState(() => _result = result);
          _scrollActiveTop();
        }
      } on ScamCheckApiException catch (error) {
        restoreSession = accessToken == null && error.statusCode == 401;
        if (_isCurrent(version)) {
          setState(() => _scanError = error.message);
          if (accessToken != null && error.statusCode == 401) {
            await _promptExpiredSession(accessToken);
          }
        }
      } on Exception {
        if (_isCurrent(version)) {
          setState(
            () => _scanError = 'Không thể hoàn tất kiểm tra. Vui lòng thử lại.',
          );
        }
      } finally {
        if (_isCurrent(version)) {
          await _updateQuota(
            restoreSession
                ? _repository.refreshQuota()
                : _repository.currentQuota(accessToken: accessToken),
            version,
            signInOnRejection: accessToken,
          );
        }
      }
    } finally {
      if (_isCurrent(version)) {
        setState(() {
          _busy = false;
          _checking = false;
          _scanning = false;
        });
      }
    }
  }

  void _scrollActiveTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_activeScrollController.hasClients) {
        _activeScrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _handleRetry() {
    final content = _controller.text.trim().isNotEmpty
        ? _controller.text.trim()
        : _lastSubmittedContent.trim();
    if (content.isEmpty) return;
    _check(overrideContent: content, overrideType: _lastSubmittedType ?? _type);
  }

  Future<void> _openFollowUp(
    ScamShieldTab tab,
    Widget Function(String accessToken) buildScreen, {
    String? loginPromptMessage,
  }) async {
    if (_openingFollowUp) return;
    _openingFollowUp = true;
    try {
      final token = await authorizeScamShieldTab(
        context,
        tab,
        loginPromptMessage: loginPromptMessage,
      );
      if (!mounted || token == null) return;
      widget.onFollowUpTabChanged?.call(tab);
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => buildScreen(token)));
    } finally {
      _openingFollowUp = false;
      if (mounted) widget.onFollowUpTabChanged?.call(ScamShieldTab.check);
    }
  }

  void _openReport() {
    final resultType = _lastSubmittedType ?? _type;
    final input = _lastSubmittedContent.trim().isNotEmpty
        ? _lastSubmittedContent.trim()
        : _controller.text.trim();
    final matched = _result?.matchedIndicator;
    final target = switch (resultType) {
      ScamCheckType.phone => ReportTargetType.phone,
      ScamCheckType.url => ReportTargetType.website,
      ScamCheckType.bankAccount => ReportTargetType.bank,
      ScamCheckType.text => switch (matched?.type.toUpperCase()) {
        'PHONE' => ReportTargetType.phone,
        'URL' || 'DOMAIN' => ReportTargetType.website,
        'BANK_ACCOUNT' => ReportTargetType.bank,
        _ => null,
      },
    };
    final value = resultType == ScamCheckType.text
        ? matched?.value.trim()
        : input;
    if (target == null ||
        value == null ||
        !matchesReportTarget(target, value)) {
      _showSnackBar('Không có đối tượng cảnh báo.');
      return;
    }
    _openFollowUp(
      ScamShieldTab.report,
      (token) => ReportScreen(
        accessToken: token,
        initialTarget: target,
        initialValue: value,
        initialDescription: resultType == ScamCheckType.text
            ? input.characters.take(2000).toString()
            : null,
      ),
    );
  }

  Future<void> _paste() async {
    final mode = _manualType;
    final draft = _controller;
    final previous = draft.value;
    ClipboardData? clipboard;
    try {
      clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    } on PlatformException {
      if (mounted && _manualType == mode) {
        _showSnackBar(
          'Không đọc được bộ nhớ tạm. Hãy dán trực tiếp vào ô nhập.',
        );
      }
      return;
    }
    if (!mounted || _busy || _manualType != mode || draft.value != previous) {
      return;
    }
    final value = clipboard?.text?.trim();
    if (value == null || value.isEmpty) {
      _showSnackBar('Bạn chưa sao chép nội dung.');
      return;
    }
    _controller.value = _formatPhoneInput(
      TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      ),
    );
    _inputChanged();
  }

  Widget _buildComposer({required bool showStarterChips}) {
    return ScamCheckComposer(
      formKey: _formKey,
      controller: _controller,
      focusNode: _focusNode,
      manualType: _manualType,
      effectiveType: _type,
      isAuthenticated: widget.accessToken != null,
      quota: _quota,
      quotaLoading: _quotaLoading,
      quotaError: _quotaError,
      busy: _busy,
      scanning: _scanning,
      exhausted:
          _exhausted && !isScamCheckQuickDemo(_type, _controller.text.trim()),
      shareLoading: _shareLoading,
      showStarterChips: showStarterChips,
      hasUndoSnapshot: _undoSnapshot != null,
      formatPhoneInput: _formatPhoneInput,
      validate: _validate,
      onInputChanged: _inputChanged,
      onModeChanged: _handleModeChanged,
      onPaste: _paste,
      onClear: _handleClear,
      onUndoClear: _handleUndoClear,
      onSelectScenario: _handleSelectScenario,
      onRefreshQuota: () => _refreshQuota(promptOnExpired: true),
      onSubmit: _check,
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final resultType = _lastSubmittedType ?? _type;
    final resultContent = _lastSubmittedContent.trim().isNotEmpty
        ? _lastSubmittedContent.trim()
        : _controller.text.trim();
    final matched = result?.matchedIndicator;
    final disputeValue = matched?.value ?? resultContent;
    final disputeType = switch (matched?.type ?? resultType.apiType) {
      'PHONE' => DisputeIndicatorType.phone,
      'URL' || 'DOMAIN' => DisputeIndicatorType.url,
      'BANK_ACCOUNT' => DisputeIndicatorType.bankAccount,
      _ => null,
    };

    final activeContent = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ScamCheckSubmittedBubble(
              inputType: resultType,
              content: resultContent,
              isLoading: _scanning,
              onReset: _handleReset,
            ),
            const SizedBox(height: 12),
            if (_scanning)
              ScamCheckLoadingCard(inputType: resultType)
            else if (_scanError case final error?)
              ScamCheckErrorCallout(
                title: 'Chưa thể hoàn tất kiểm tra',
                message: error,
                preserveDraftHint: true,
                isBusy: _busy || _quotaLoading,
                onRetry: _handleRetry,
                onRefreshQuota: _quotaError != null
                    ? () => _refreshQuota(promptOnExpired: true)
                    : null,
              )
            else if (result != null)
              ScamCheckResultCard(
                result: result,
                inputLabel: resultType.label,
                inputType: resultType,
                checkedMessage: resultType == ScamCheckType.text
                    ? resultContent
                    : null,
                checkedPhone: resultType == ScamCheckType.phone
                    ? resultContent
                    : null,
                isStale: _isResultStale,
                onReport: _openReport,
                onAppeal: disputeType == null || disputeValue.isEmpty
                    ? null
                    : () => _openFollowUp(
                        ScamShieldTab.menu,
                        (_) => SubmitDisputeScreen(
                          initialType: disputeType,
                          initialValue: disputeValue,
                        ),
                        loginPromptMessage:
                            'Vui lòng đăng nhập để gửi khiếu nại.',
                      ),
              ),
          ],
        ),
      ),
    );

    final bottomDock = Padding(
      key: const Key('scam_check_bottom_dock'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_exhausted) ...[
                ScamCheckQuotaExhaustedBanner(
                  isAuthenticated: widget.accessToken != null,
                  resetsAt: _quota?.resetsAt,
                  onOpenLogin: widget.onOpenLogin,
                ),
                const SizedBox(height: 8),
              ] else if (!_hasActiveView && _quotaError != null) ...[
                ScamCheckErrorCallout(
                  title: 'Chưa thể tải hạn mức',
                  message: _quotaError!,
                  isBusy: _quotaLoading,
                  onRefreshQuota: () => _refreshQuota(promptOnExpired: true),
                ),
                const SizedBox(height: 8),
              ],
              _buildComposer(showStarterChips: !_hasActiveView),
            ],
          ),
        ),
      ),
    );

    final isDockCollapsed =
        _composerCollapsed &&
        result != null &&
        !_scanning &&
        !_exhausted &&
        !_focusNode.hasFocus;
    final dockAnimDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 740);
    final animatedBottomDock = ClipRect(
      key: const Key('scam_check_bottom_dock_animated'),
      child: AnimatedAlign(
        duration: dockAnimDuration,
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        heightFactor: isDockCollapsed ? 0.0 : 1.0,
        child: AnimatedSlide(
          duration: dockAnimDuration,
          curve: Curves.easeOutCubic,
          offset: isDockCollapsed ? const Offset(0, 0.25) : Offset.zero,
          child: AnimatedOpacity(
            duration: dockAnimDuration,
            curve: Curves.easeOutCubic,
            opacity: isDockCollapsed ? 0.0 : 1.0,
            child: IgnorePointer(
              ignoring: isDockCollapsed,
              child: ExcludeFocus(
                excluding: isDockCollapsed,
                child: bottomDock,
              ),
            ),
          ),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedHeight) {
          return Column(
            key: _hasActiveView ? const Key('scam_check_active_layout') : null,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_hasActiveView)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: activeContent,
                )
              else if (widget.idleHeader != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(child: widget.idleHeader!),
                ),
              bottomDock,
            ],
          );
        }

        if (_hasActiveView) {
          return Stack(
            key: const Key('scam_check_active_layout'),
            children: [
              Positioned.fill(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleResultScroll,
                  child: SingleChildScrollView(
                    controller: _activeScrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                    child: activeContent,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: animatedBottomDock,
              ),
            ],
          );
        }

        return Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: widget.idleHeader ?? const SizedBox.shrink(),
                ),
              ),
            ),
            animatedBottomDock,
          ],
        );
      },
    );
  }
}
