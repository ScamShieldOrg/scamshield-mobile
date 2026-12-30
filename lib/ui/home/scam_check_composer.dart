import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/scam_check_service.dart';
import 'scam_check_quota_widgets.dart';
import 'scam_check_validation.dart';
import 'scam_check_web_theme.dart';

class ScamCheckComposer extends StatefulWidget {
  const ScamCheckComposer({
    super.key,
    required this.formKey,
    required this.controller,
    required this.focusNode,
    required this.manualType,
    required this.effectiveType,
    required this.isAuthenticated,
    required this.quota,
    required this.quotaLoading,
    required this.quotaError,
    required this.busy,
    required this.scanning,
    required this.exhausted,
    required this.shareLoading,
    required this.showStarterChips,
    required this.hasUndoSnapshot,
    required this.formatPhoneInput,
    required this.validate,
    required this.onInputChanged,
    required this.onModeChanged,
    required this.onPaste,
    required this.onClear,
    required this.onUndoClear,
    required this.onSelectScenario,
    required this.onRefreshQuota,
    required this.onSubmit,
  });

  final GlobalKey<FormState> formKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ScamCheckType? manualType;
  final ScamCheckType effectiveType;
  final bool isAuthenticated;
  final ScamCheckQuota? quota;
  final bool quotaLoading;
  final String? quotaError;
  final bool busy;
  final bool scanning;
  final bool exhausted;
  final bool shareLoading;
  final bool showStarterChips;
  final bool hasUndoSnapshot;
  final TextEditingValue Function(TextEditingValue) formatPhoneInput;
  final FormFieldValidator<String> validate;
  final VoidCallback onInputChanged;
  final ValueChanged<ScamCheckType?> onModeChanged;
  final VoidCallback onPaste;
  final VoidCallback onClear;
  final VoidCallback onUndoClear;
  final ValueChanged<ScamCheckQuickScenario> onSelectScenario;
  final VoidCallback onRefreshQuota;
  final VoidCallback onSubmit;

  @override
  State<ScamCheckComposer> createState() => _ScamCheckComposerState();
}

class _ScamCheckComposerState extends State<ScamCheckComposer> {
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focused = widget.focusNode.hasFocus;
    widget.focusNode.addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(covariant ScamCheckComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_handleFocusChange);
      _focused = widget.focusNode.hasFocus;
      widget.focusNode.addListener(_handleFocusChange);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_handleFocusChange);
    super.dispose();
  }

  void _handleFocusChange() {
    if (!mounted) return;
    final next = widget.focusNode.hasFocus;
    if (next != _focused) {
      setState(() => _focused = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final emerald = ScamCheckWebTheme.emerald(isDark);
    final ink = ScamCheckWebTheme.ink(isDark);
    final mutedInk = ScamCheckWebTheme.mutedInk(isDark);

    final input = widget.controller.text;
    final trimmed = input.trim();
    final formatError = getScamCheckFormatError(input, widget.effectiveType);
    final indicators =
        widget.effectiveType == ScamCheckType.text && trimmed.isNotEmpty
        ? countScamCheckIndicators(input)
        : null;
    final hasEntityPills =
        indicators != null && (indicators.links > 0 || indicators.phones > 0);
    final scopeNote = widget.effectiveType.scopeNote;
    final canSubmit =
        !widget.busy &&
        !widget.exhausted &&
        trimmed.isNotEmpty &&
        formatError == null;

    final borderColor = formatError != null
        ? colors.error.withValues(alpha: 0.65)
        : _focused
        ? ScamCheckWebTheme.focusBorder(isDark)
        : ScamCheckWebTheme.border(isDark);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.shareLoading) ...[
          Semantics(
            liveRegion: true,
            child: Container(
              key: const Key('share_check_loading_banner'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: ScamCheckWebTheme.cardSurface(isDark),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: ScamCheckWebTheme.emeraldBorder(isDark),
                ),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: emerald,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Đang đọc nội dung từ ảnh đã chia sẻ…',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (widget.showStarterChips && trimmed.isEmpty && !widget.scanning) ...[
          _StarterScenarioRow(onSelect: widget.onSelectScenario),
          const SizedBox(height: 10),
        ],
        AnimatedContainer(
          key: const Key('scam_check_composer_shell'),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: ScamCheckWebTheme.composerSurface(isDark),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: borderColor, width: _focused ? 1.4 : 1),
            boxShadow: ScamCheckWebTheme.composerShadow(
              isDark,
              focused: _focused,
            ),
          ),
          child: Form(
            key: widget.formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: TextFormField(
                    key: const Key('scam_check_input_field'),
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    readOnly: widget.busy,
                    minLines: 1,
                    maxLines: 5,
                    keyboardType: TextInputType.multiline,
                    autocorrect: false,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: ink,
                      height: 1.45,
                      fontFamily:
                          (widget.effectiveType == ScamCheckType.phone ||
                                  widget.effectiveType ==
                                      ScamCheckType.bankAccount) &&
                              trimmed.isNotEmpty
                          ? 'monospace'
                          : null,
                    ),
                    inputFormatters: [
                      TextInputFormatter.withFunction(
                        (_, value) => widget.formatPhoneInput(value),
                      ),
                    ],
                    onChanged: (_) => widget.onInputChanged(),
                    forceErrorText: formatError,
                    validator: widget.validate,
                    decoration: InputDecoration(
                      isCollapsed: true,
                      hintText: 'Dán tin nhắn, link, SĐT hoặc STK…',
                      hintStyle: theme.textTheme.bodyMedium?.copyWith(
                        color: mutedInk.withValues(alpha: 0.85),
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      errorMaxLines: 2,
                      counterText: '',
                      contentPadding: const EdgeInsets.symmetric(vertical: 4),
                    ),
                  ),
                ),
                if (widget.hasUndoSnapshot && input.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
                    child: Container(
                      key: const Key('scam_check_undo_bar'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: ScamCheckWebTheme.subtleSurface(isDark),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: ScamCheckWebTheme.border(isDark),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Đã xóa nội dung vừa nhập.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: ink,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('scam_check_undo_button'),
                            onPressed: widget.onUndoClear,
                            style: TextButton.styleFrom(
                              foregroundColor: ScamCheckWebTheme.emeraldStrong(
                                isDark,
                              ),
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                            ),
                            icon: const Icon(Icons.undo_rounded, size: 15),
                            label: const Text('Hoàn tác'),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (scopeNote != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: Text(
                      scopeNote,
                      key: const Key('scam_check_scope_note'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mutedInk,
                        height: 1.35,
                      ),
                    ),
                  ),
                if (hasEntityPills)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (indicators.links > 0)
                          _EntityPill(
                            label: '${indicators.links} liên kết',
                            fg: ScamCheckWebTheme.emeraldStrong(isDark),
                            bg: ScamCheckWebTheme.emeraldSoftBg(isDark),
                          ),
                        if (indicators.phones > 0)
                          _EntityPill(
                            label: '${indicators.phones} SĐT',
                            fg: isDark
                                ? const Color(0xFFFDE68A)
                                : const Color(0xFF92400E),
                            bg: AppTheme.accentAmber.withValues(alpha: 0.14),
                          ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                  child: Row(
                    children: [
                      _CheckModeIconSelector(
                        manualType: widget.manualType,
                        effectiveType: widget.effectiveType,
                        hasInput: trimmed.isNotEmpty,
                        enabled: !widget.busy,
                        onChanged: widget.onModeChanged,
                      ),
                      const SizedBox(width: 6),
                      ScamCheckQuotaBadge(
                        isAuthenticated: widget.isAuthenticated,
                        quota: widget.quota,
                        loading: widget.quotaLoading,
                        busy: widget.busy,
                        error: widget.quotaError,
                        onRefresh: widget.onRefreshQuota,
                      ),
                      const Spacer(),
                      if (input.isNotEmpty) ...[
                        _ComposerIconButton(
                          key: const Key('scam_check_clear_button'),
                          tooltip: 'Xóa nội dung',
                          icon: Icons.close_rounded,
                          enabled: !widget.busy,
                          onPressed: widget.onClear,
                        ),
                        const SizedBox(width: 4),
                      ],
                      _ComposerIconButton(
                        key: const Key('scam_check_paste_button'),
                        tooltip: 'Dán nhanh',
                        icon: Icons.content_paste_rounded,
                        enabled: !widget.busy,
                        onPressed: widget.onPaste,
                      ),
                      const SizedBox(width: 8),
                      _SendCircleButton(
                        canSubmit: canSubmit,
                        scanning: widget.scanning,
                        label: widget.effectiveType.submitLabel,
                        onPressed: widget.onSubmit,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ComposerIconButton extends StatelessWidget {
  const _ComposerIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.enabled,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = enabled
        ? ScamCheckWebTheme.mutedInk(isDark)
        : ScamCheckWebTheme.mutedInk(isDark).withValues(alpha: 0.45);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, size: 19, color: fg),
          ),
        ),
      ),
    );
  }
}

class _SendCircleButton extends StatelessWidget {
  const _SendCircleButton({
    required this.canSubmit,
    required this.scanning,
    required this.label,
    required this.onPressed,
  });

  final bool canSubmit;
  final bool scanning;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeBg = ScamCheckWebTheme.ctaBg(isDark);
    final activeFg = ScamCheckWebTheme.ctaFg(isDark);
    final disabledBg = ScamCheckWebTheme.ctaDisabledBg(isDark);
    final disabledFg = ScamCheckWebTheme.ctaDisabledFg(isDark);

    return Tooltip(
      message: scanning ? 'Đang kiểm tra…' : label,
      child: Semantics(
        button: true,
        enabled: canSubmit,
        label: scanning ? 'Đang kiểm tra…' : label,
        child: Material(
          color: canSubmit || scanning ? activeBg : disabledBg,
          shape: const CircleBorder(),
          child: InkWell(
            key: const Key('scam_check_submit_button'),
            onTap: canSubmit
                ? () {
                    HapticFeedback.lightImpact();
                    onPressed();
                  }
                : null,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 38,
              height: 38,
              child: Center(
                child: scanning
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: activeFg,
                        ),
                      )
                    : Icon(
                        Icons.arrow_upward_rounded,
                        size: 20,
                        color: canSubmit ? activeFg : disabledFg,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EntityPill extends StatelessWidget {
  const _EntityPill({required this.label, required this.fg, required this.bg});

  final String label;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _StarterScenarioRow extends StatelessWidget {
  const _StarterScenarioRow({required this.onSelect});

  final ValueChanged<ScamCheckQuickScenario> onSelect;

  static IconData _icon(ScamCheckType type) => switch (type) {
    ScamCheckType.text => Icons.chat_bubble_outline_rounded,
    ScamCheckType.url => Icons.link_rounded,
    ScamCheckType.phone => Icons.phone_outlined,
    ScamCheckType.bankAccount => Icons.account_balance_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final emerald = ScamCheckWebTheme.emeraldStrong(isDark);
    final ink = ScamCheckWebTheme.ink(isDark);

    return Row(
      key: const Key('scam_check_starter_chips'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < scamCheckQuickScenarios.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Flexible(
            child: Material(
              color: ScamCheckWebTheme.cardSurface(isDark),
              shape: StadiumBorder(
                side: BorderSide(color: ScamCheckWebTheme.border(isDark)),
              ),
              child: InkWell(
                key: Key('starter_chip_${scamCheckQuickScenarios[i].id}'),
                customBorder: const StadiumBorder(),
                onTap: () => onSelect(scamCheckQuickScenarios[i]),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _icon(scamCheckQuickScenarios[i].type),
                        size: 14,
                        color: emerald,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          scamCheckQuickScenarios[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _CheckModeIconSelector extends StatelessWidget {
  const _CheckModeIconSelector({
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
    final isDark = theme.brightness == Brightness.dark;
    final emerald = ScamCheckWebTheme.emeraldStrong(isDark);
    final ink = ScamCheckWebTheme.ink(isDark);
    final mutedInk = ScamCheckWebTheme.mutedInk(isDark);
    final selected = manualType == type;
    return PopupMenuItem(
      value: (type: type),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Semantics(
        selected: selected,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected
                ? ScamCheckWebTheme.emeraldSoftBg(isDark)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(_icon(type), size: 18, color: emerald),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        type?.label ?? 'Tự nhận diện',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (type == null)
                        Text(
                          'Phân loại theo nội dung bạn nhập',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: mutedInk,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 18,
                  child: selected
                      ? Icon(Icons.check_rounded, size: 18, color: emerald)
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final detected = manualType == null && hasInput;
    final isHighlighted = manualType != null || detected;
    final semanticLabel =
        manualType?.label ??
        (detected ? 'Tự nhận diện: ${effectiveType.label}' : 'Tự nhận diện');
    final activeColor = ScamCheckWebTheme.emeraldStrong(isDark);
    final idleColor = ScamCheckWebTheme.mutedInk(isDark);
    final fg = enabled
        ? (isHighlighted ? activeColor : idleColor)
        : idleColor.withValues(alpha: 0.45);
    final bg = isHighlighted
        ? ScamCheckWebTheme.emeraldSoftBg(isDark)
        : ScamCheckWebTheme.subtleSurface(isDark);
    final border = isHighlighted
        ? ScamCheckWebTheme.emeraldBorder(isDark)
        : ScamCheckWebTheme.border(isDark);

    return Semantics(
      button: true,
      label: semanticLabel,
      child: PopupMenuButton<({ScamCheckType? type})>(
        key: const Key('scam_check_mode_selector'),
        enabled: enabled,
        tooltip: semanticLabel,
        position: PopupMenuPosition.over,
        color: ScamCheckWebTheme.cardSurface(isDark),
        elevation: 8,
        constraints: const BoxConstraints(minWidth: 224, maxWidth: 280),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: ScamCheckWebTheme.border(isDark)),
        ),
        borderRadius: BorderRadius.circular(10),
        onSelected: (mode) => onChanged(mode.type),
        itemBuilder: (context) => [
          _item(context, null),
          const PopupMenuDivider(height: 9),
          for (final type in ScamCheckType.values) _item(context, type),
        ],
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: border),
          ),
          child: Icon(
            _icon(manualType ?? (detected ? effectiveType : null)),
            size: 18,
            color: fg,
          ),
        ),
      ),
    );
  }
}
