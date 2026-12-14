import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../app/share_check_channel.dart';

import '../../core/theme/app_theme.dart';
import '../../data/repositories/scam_check_repository.dart';
import '../../data/services/scam_check_service.dart';
import '../auth/session_expired_dialog.dart';
import '../dispute/submit_dispute_screen.dart';
import '../dispute/submit_dispute_validation.dart';
import '../report/report_screen.dart';
import '../report/report_target_validation.dart';
import '../shared/scamshield_navigation.dart';
import 'scam_check_result_card.dart';
import 'scam_check_validation.dart';

class ScamCheckCard extends StatefulWidget {
  const ScamCheckCard({super.key, this.accessToken, this.onFollowUpTabChanged});

  final String? accessToken;
  final ValueChanged<ScamShieldTab>? onFollowUpTabChanged;

  @override
  State<ScamCheckCard> createState() => _ScamCheckCardState();
}

class _ScamCheckCardState extends State<ScamCheckCard> {
  final _controller = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final _resultKey = GlobalKey();
  ScamCheckType? _manualType;
  ScamCheckType get _type =>
      _manualType ?? inferCheckTypeFromContent(_controller.text);
  late final ScamCheckRepository _repository;
  ScamCheckQuota? _quota;
  ScamCheckResult? _result;
  String? _quotaError;
  String? _scanError;
  bool _busy = false;
  bool _checking = false;
  bool _scanning = false;
  bool _openingFollowUp = false;
  bool _shareLoading = false;
  int _sessionVersion = 0;
  ShareCheckController? _shareController;

  bool _isCurrent(int version) => mounted && version == _sessionVersion;

  @override
  void didUpdateWidget(covariant ScamCheckCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken == widget.accessToken ||
        (widget.accessToken != null &&
            context.read<AuthState?>()?.ownsAccessToken(
                  oldWidget.accessToken,
                ) ==
                true)) {
      return;
    }
    _sessionVersion++;
    _busy = false;
    _scanning = false;
    _quota = null;
    _quotaError = null;
    if (!_openingFollowUp || oldWidget.accessToken != null) _result = null;
    _scanError = null;
    _refreshQuota();
  }

  @override
  void initState() {
    super.initState();
    _repository = ScamCheckRepository(
      resolveToken: context.read<AuthState?>()?.resolveAccessToken,
    );
    _refreshQuota();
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
    _shareController?.removeListener(_onShareCheckChanged);
    _shareController = null;
    _controller.dispose();
    super.dispose();
  }

  void _onShareCheckChanged() {
    if (!mounted) return;
    _applyActiveShareEvent(_shareController?.activeEvent);
  }

  void _applyActiveShareEvent(SharedCheckEvent? event) {
    if (!mounted) return;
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
        _shareLoading = false;
        _manualType = null;
        _controller.value = _formatPhoneInput(
          TextEditingValue(
            text: sharedText,
            selection: TextSelection.collapsed(offset: sharedText.length),
          ),
        );
        _shareController?.acknowledge(id);
        _inputChanged();
        if (wasChecking) {
          _refreshQuota();
        }
        _showShareSnackBar(
          source == SharedCheckSource.image
              ? 'Đã nhận nội dung từ ảnh chia sẻ.'
              : 'Đã nhận nội dung từ chia sẻ.',
        );
      case SharedCheckFailed(:final id, :final message):
        if (_shareLoading) {
          setState(() => _shareLoading = false);
        }
        _shareController?.acknowledge(id);
        _showShareSnackBar(message);
    }
  }

  void _showShareSnackBar(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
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
    setState(() {
      _result = null;
      _scanError = null;
    });
  }

  Future<void> _refreshQuota({bool promptOnExpired = false}) async {
    if (_busy) return;
    final version = _sessionVersion;
    setState(() => _busy = true);
    try {
      await _updateQuota(
        _repository.refreshQuota(accessToken: widget.accessToken),
        version,
        signInOnRejection: promptOnExpired ? widget.accessToken : null,
      );
    } finally {
      if (_isCurrent(version)) setState(() => _busy = false);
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

  Future<void> _check() async {
    if (_busy) return;
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final version = _sessionVersion;
    final accessToken = widget.accessToken;
    final input = _controller.text.trim();
    final type = _type.apiType;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _checking = true;
      _result = null;
      _scanError = null;
    });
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
      setState(() => _scanning = true);
      var restoreSession = false;
      try {
        final result = await _repository.analyze(
          type,
          input,
          accessToken: accessToken,
        );
        if (_isCurrent(version)) {
          setState(() => _result = result);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final resultContext = _resultKey.currentContext;
            if (resultContext == null || !identical(_result, result)) return;
            Scrollable.ensureVisible(
              resultContext,
              duration: const Duration(milliseconds: 350),
              alignment: 0.08,
              curve: Curves.easeOut,
            );
          });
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
    final input = _controller.text.trim();
    final matched = _result?.matchedIndicator;
    final target = switch (_type) {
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
    final value = _type == ScamCheckType.text ? matched?.value.trim() : input;
    if (target == null ||
        value == null ||
        !matchesReportTarget(target, value)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không có đối tượng cảnh báo.')),
      );
      return;
    }
    _openFollowUp(
      ScamShieldTab.report,
      (token) => ReportScreen(
        accessToken: token,
        initialTarget: target,
        initialValue: value,
        initialDescription: _type == ScamCheckType.text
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Không đọc được bộ nhớ tạm. Hãy dán trực tiếp vào ô nhập.',
            ),
          ),
        );
      }
      return;
    }
    if (!mounted || _busy || _manualType != mode || draft.value != previous) {
      return;
    }
    final value = clipboard?.text?.trim();
    if (value == null || value.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bạn chưa sao chép nội dung.')),
      );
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quota = _quota;
    final result = _result;
    final matched = result?.matchedIndicator;
    final disputeValue = matched?.value ?? _controller.text.trim();
    final disputeType = switch (matched?.type ?? _type.apiType) {
      'PHONE' => DisputeIndicatorType.phone,
      'URL' || 'DOMAIN' => DisputeIndicatorType.url,
      'BANK_ACCOUNT' => DisputeIndicatorType.bankAccount,
      _ => null,
    };
    final exhausted = quota?.remaining == 0;
    final colors = theme.colorScheme;
    final accent = theme.brightness == Brightness.dark
        ? AppTheme.shieldBlue
        : const Color(0xFF036B9C);
    final input = _controller.text;
    final indicators = _type == ScamCheckType.text
        ? countScamCheckIndicators(input)
        : null;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(12, 4, 6, 12),
                decoration: BoxDecoration(
                  color: Color.alphaBlend(
                    accent.withValues(alpha: 0.12),
                    colors.surface,
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.bolt_outlined, color: accent, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.accessToken == null
                                      ? 'Lượt kiểm tra miễn phí'
                                      : 'Lượt kiểm tra của tài khoản',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  quota == null
                                      ? (_busy
                                            ? 'Đang tải số lượt…'
                                            : 'Chưa tải được số lượt')
                                      : 'Còn ${quota.remaining}/${quota.limit} lượt hôm nay',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Cập nhật số lượt',
                          color: accent,
                          onPressed: _busy
                              ? null
                              : () => _refreshQuota(promptOnExpired: true),
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                    if (quota != null && quota.limit > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: LinearProgressIndicator(
                          value: quota.remaining / quota.limit,
                          semanticsLabel: 'Tỷ lệ lượt kiểm tra còn lại',
                          color: accent,
                          backgroundColor: colors.surface,
                          minHeight: 6,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                  ],
                ),
              ),
              if (_quotaError case final error?)
                Text(error, style: TextStyle(color: colors.error)),
              if (exhausted)
                Text(
                  'Bạn đã hết lượt kiểm tra hôm nay.',
                  style: TextStyle(color: colors.error),
                ),
              const SizedBox(height: 8),
              const SizedBox(height: 8),
              if (_shareLoading) ...[
                Semantics(
                  liveRegion: true,
                  child: Container(
                    key: const Key('share_check_loading_banner'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Color.alphaBlend(
                        accent.withValues(alpha: 0.10),
                        colors.surface,
                      ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: accent.withValues(alpha: 0.32)),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Đang đọc nội dung từ ảnh đã chia sẻ…',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              TextFormField(
                controller: _controller,
                readOnly: _busy,
                minLines: 4,
                maxLines: 5,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                inputFormatters: [
                  TextInputFormatter.withFunction(
                    (_, value) => _formatPhoneInput(value),
                  ),
                ],
                onChanged: (_) => _inputChanged(),
                forceErrorText: getScamCheckFormatError(input, _type),
                validator: _validate,
                decoration: InputDecoration(
                  hintText:
                      'Nhập hoặc dán tin nhắn, URL, số điện thoại hoặc tài khoản ngân hàng.',
                  errorMaxLines: 3,
                  counterText: '',
                  filled: true,
                  fillColor: theme.brightness == Brightness.light
                      ? AppTheme.page
                      : colors.surfaceContainerHigh,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: Theme.of(context).colorScheme.primary,
                      width: 2,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: _CheckModeSelector(
                  manualType: _manualType,
                  effectiveType: _type,
                  hasInput: input.trim().isNotEmpty,
                  enabled: !_busy,
                  onChanged: (type) {
                    _manualType = type;
                    _inputChanged();
                  },
                ),
              ),
              if (indicators != null) ...[
                const SizedBox(height: 8),
                Text(
                  '${input.characters.length}/$scamCheckInputLimit ký tự · '
                  '${indicators.links} liên kết · ${indicators.phones} số điện thoại',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (_type == ScamCheckType.bankAccount) ...[
                const SizedBox(height: 8),
                Text(
                  '${input.characters.length} ký tự',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              const Divider(height: 24),
              Wrap(
                spacing: 6,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: accent),
                    onPressed: _busy ? null : _paste,
                    icon: const Icon(Icons.content_paste_outlined, size: 18),
                    label: const Text('Dán nhanh'),
                  ),
                  TextButton.icon(
                    onPressed: _busy || input.isEmpty
                        ? null
                        : () {
                            _controller.clear();
                            _inputChanged();
                          },
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Xóa nội dung'),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              FilledButton.icon(
                onPressed: _busy || exhausted || input.trim().isEmpty
                    ? null
                    : _check,
                icon: const Icon(Icons.bolt),
                label: Text(_scanning ? 'Đang kiểm tra…' : _type.submitLabel),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: AppTheme.blue,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              if (_scanError case final error?) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(error, style: TextStyle(color: colors.error)),
                ),
              ],
              if (result != null) ...[
                const SizedBox(height: 16),
                ScamCheckResultCard(
                  key: _resultKey,
                  result: result,
                  inputLabel: _type.label,
                  checkedMessage: _type == ScamCheckType.text
                      ? input.trim()
                      : null,
                  checkedPhone: _type == ScamCheckType.phone
                      ? input.trim()
                      : null,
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
            ],
          ),
        ),
      ),
    );
  }
}

class _CheckModeSelector extends StatelessWidget {
  const _CheckModeSelector({
    required this.manualType,
    required this.effectiveType,
    required this.hasInput,
    required this.enabled,
    required this.onChanged,
  });

  final ScamCheckType? manualType;
  final ScamCheckType effectiveType;
  final bool hasInput;
  final bool enabled;
  final ValueChanged<ScamCheckType?> onChanged;

  static IconData _icon(ScamCheckType? type) => switch (type) {
    null => Icons.auto_awesome_outlined,
    ScamCheckType.text => Icons.chat_bubble_outline_rounded,
    ScamCheckType.url => Icons.link_rounded,
    ScamCheckType.phone => Icons.phone_outlined,
    ScamCheckType.bankAccount => Icons.account_balance_outlined,
  };

  PopupMenuItem<({ScamCheckType? type})> _item(
    BuildContext context,
    ScamCheckType? type,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = theme.brightness == Brightness.dark
        ? AppTheme.shieldBlue
        : const Color(0xFF036B9C);
    final selected = manualType == type;
    return PopupMenuItem(
      value: (type: type),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Semantics(
        selected: selected,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(_icon(type), size: 19, color: accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        type?.label ?? 'Tự nhận diện',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (type == null)
                        Text(
                          'Phân loại theo nội dung bạn nhập',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 18,
                  child: selected
                      ? Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: colors.primary,
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = theme.brightness == Brightness.dark
        ? AppTheme.shieldBlue
        : const Color(0xFF036B9C);
    final detected = manualType == null && hasInput;
    final label =
        manualType?.label ??
        (detected ? 'Tự nhận diện: ${effectiveType.label}' : 'Tự nhận diện');
    final foreground = enabled ? accent : colors.onSurfaceVariant;

    return PopupMenuButton<({ScamCheckType? type})>(
      enabled: enabled,
      tooltip: 'Chọn loại nội dung',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 4),
      color: colors.surface,
      elevation: 6,
      constraints: const BoxConstraints(minWidth: 224, maxWidth: 288),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant),
      ),
      borderRadius: BorderRadius.circular(12),
      onSelected: (mode) => onChanged(mode.type),
      itemBuilder: (context) => [
        _item(context, null),
        const PopupMenuDivider(height: 9),
        for (final type in ScamCheckType.values) _item(context, type),
      ],
      child: Ink(
        decoration: BoxDecoration(
          color: enabled
              ? Color.alphaBlend(
                  accent.withValues(alpha: detected ? 0.16 : 0.09),
                  colors.surface,
                )
              : colors.surface,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(12),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _icon(manualType ?? (detected ? effectiveType : null)),
                  size: 18,
                  color: foreground,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: foreground,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
