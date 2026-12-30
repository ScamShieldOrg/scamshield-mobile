import 'package:flutter/material.dart';

import 'tier2_analysis_model.dart';

enum Tier2SignalDotTone { danger, warning, safe, info, neutral }

@immutable
class Tier2SignalItem {
  const Tier2SignalItem({
    required this.title,
    required this.description,
    this.statusBadge,
    this.dotTone = Tier2SignalDotTone.neutral,
    this.badgeTone,
    this.extraWidget,
  });

  final String title;
  final String description;
  final String? statusBadge;
  final Tier2SignalDotTone dotTone;
  final Tier2SignalDotTone? badgeTone;
  final Widget? extraWidget;
}

typedef _SemanticToneStyle = ({Color fg, Color bg, Color border, Color dot});

_SemanticToneStyle _toneStyle(Tier2SignalDotTone tone, Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  return switch (tone) {
    Tier2SignalDotTone.danger =>
      isDark
          ? (
              fg: const Color(0xFFFECDD3),
              bg: const Color(0x2BF43F5E),
              border: const Color(0x4DFB7185),
              dot: const Color(0xFFFB7185),
            )
          : (
              fg: const Color(0xFF9F1239),
              bg: const Color(0x1AF43F5E),
              border: const Color(0x40F43F5E),
              dot: const Color(0xFFE11D48),
            ),
    Tier2SignalDotTone.warning =>
      isDark
          ? (
              fg: const Color(0xFFFDE68A),
              bg: const Color(0x2BF59E0B),
              border: const Color(0x4DFBBF24),
              dot: const Color(0xFFFBBF24),
            )
          : (
              fg: const Color(0xFF78350F),
              bg: const Color(0x1FF59E0B),
              border: const Color(0x40F59E0B),
              dot: const Color(0xFFF59E0B),
            ),
    Tier2SignalDotTone.safe =>
      isDark
          ? (
              fg: const Color(0xFFA7F3D0),
              bg: const Color(0x2910B981),
              border: const Color(0x4D34D399),
              dot: const Color(0xFF34D399),
            )
          : (
              fg: const Color(0xFF065F46),
              bg: const Color(0x1A10B981),
              border: const Color(0x4010B981),
              dot: const Color(0xFF059669),
            ),
    Tier2SignalDotTone.info =>
      isDark
          ? (
              fg: const Color(0xFF7DD3FC),
              bg: const Color(0x290EA5E9),
              border: const Color(0x4D38BDF8),
              dot: const Color(0xFF38BDF8),
            )
          : (
              fg: const Color(0xFF0369A1),
              bg: const Color(0x1A0EA5E9),
              border: const Color(0x400EA5E9),
              dot: const Color(0xFF0284C7),
            ),
    Tier2SignalDotTone.neutral =>
      isDark
          ? (
              fg: const Color(0xFFCBD5E1),
              bg: const Color(0xFF232F46),
              border: const Color(0xFF364663),
              dot: const Color(0xFF64748B),
            )
          : (
              fg: const Color(0xFF475569),
              bg: const Color(0xFFF1F5F9),
              border: const Color(0xFFE2E8F0),
              dot: const Color(0xFF94A3B8),
            ),
  };
}

enum _EvidenceTab { council, signals, technical }

class Tier2EvidenceCard extends StatefulWidget {
  const Tier2EvidenceCard({
    super.key,
    required this.data,
    this.signals = const [],
    this.extraTechnicalDetails = const [],
    this.embedded = false,
    this.collapsible = true,
    this.initiallyExpanded = false,
    this.dropdownTitle = 'Chi tiết phân tích',
  });

  final Tier2AnalysisData data;
  final List<Tier2SignalItem> signals;
  final List<String> extraTechnicalDetails;
  final bool embedded;
  final bool collapsible;
  final bool initiallyExpanded;
  final String dropdownTitle;

  @override
  State<Tier2EvidenceCard> createState() => _Tier2EvidenceCardState();
}

class _Tier2EvidenceCardState extends State<Tier2EvidenceCard> {
  late bool _expanded;
  late _EvidenceTab _activeTab;
  String? _openSpecialistId;

  bool get _showTechnical =>
      widget.data.leadModel.isNotEmpty ||
      (widget.data.finalSynthesis?.trim().isNotEmpty ?? false) ||
      widget.data.elapsedMs != null ||
      widget.data.brandIdentity != null ||
      widget.data.tokenAttributions.isNotEmpty ||
      widget.extraTechnicalDetails.isNotEmpty;

  List<({_EvidenceTab id, String label, String? badge})> get _tabs => [
    if (widget.data.isTier2Council)
      (
        id: _EvidenceTab.council,
        label: 'Chuyên gia AI',
        badge: '${widget.data.specialists.length}',
      ),
    if (widget.signals.isNotEmpty)
      (
        id: _EvidenceTab.signals,
        label: 'Tín hiệu',
        badge: '${widget.signals.length}',
      ),
    if (_showTechnical)
      (id: _EvidenceTab.technical, label: 'Kỹ thuật', badge: null),
  ];

  _EvidenceTab _defaultTab() {
    if (widget.data.isTier2Council) return _EvidenceTab.council;
    if (widget.signals.isNotEmpty) return _EvidenceTab.signals;
    return _EvidenceTab.technical;
  }

  @override
  void initState() {
    super.initState();
    _expanded = !widget.collapsible || widget.initiallyExpanded;
    _activeTab = _defaultTab();
    _openSpecialistId = widget.data.specialists.firstOrNull?.id;
  }

  @override
  void didUpdateWidget(covariant Tier2EvidenceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collapsible != widget.collapsible) {
      _expanded = !widget.collapsible || _expanded;
    }
    final availableIds = _tabs.map((tab) => tab.id).toSet();
    if (!availableIds.contains(_activeTab) ||
        oldWidget.data.isTier2Council != widget.data.isTier2Council) {
      _activeTab = _defaultTab();
    }
    if (oldWidget.data.specialists != widget.data.specialists) {
      final hasOpen = widget.data.specialists.any(
        (spec) => spec.id == _openSpecialistId,
      );
      if (!hasOpen) {
        _openSpecialistId = widget.data.specialists.firstOrNull?.id;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    if (tabs.isEmpty) return const SizedBox.shrink();

    final isExpanded = !widget.collapsible || _expanded;
    final currentTab = tabs.any((t) => t.id == _activeTab)
        ? _activeTab
        : tabs.first.id;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final cardBg = isDark ? const Color(0xFF171F30) : Colors.white;
    final headerBg = isDark ? const Color(0xFF1D273B) : const Color(0xFFF6F8FC);
    final trackBg = isDark ? const Color(0xFF121928) : const Color(0xFFEAEEF5);
    final borderColor = isDark
        ? const Color(0xFF2B3850)
        : const Color(0xFFE2E8F0);
    final skyStyle = _toneStyle(Tier2SignalDotTone.info, theme.brightness);
    final consensus = widget.data.consensusRatio?.trim() ?? '';
    final tabSummary = tabs.map((t) => t.label).join(' · ');

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(widget.embedded ? 14 : 16),
        border: Border.all(color: borderColor),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.embedded ? 13 : 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.collapsible)
              Semantics(
                button: true,
                expanded: isExpanded,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const Key('tier2_analysis_dropdown_toggle'),
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.notes_rounded,
                            size: 18,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.dropdownTitle,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: colors.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  tabSummary,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                if (!isExpanded &&
                                    widget.data.isTier2Council &&
                                    consensus.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: skyStyle.bg,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: skyStyle.border,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.balance_rounded,
                                          size: 13,
                                          color: skyStyle.fg,
                                        ),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(
                                            consensus,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: skyStyle.fg,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          AnimatedRotation(
                            turns: isExpanded ? 0.5 : 0.0,
                            duration: reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 180),
                            child: Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 20,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            AnimatedSize(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: isExpanded
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.collapsible)
                          Divider(height: 1, color: borderColor),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: headerBg,
                            border: Border(
                              bottom: BorderSide(color: borderColor),
                            ),
                          ),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: trackBg,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Wrap(
                                  spacing: 2,
                                  runSpacing: 4,
                                  children: [
                                    for (final tab in tabs)
                                      _SegmentedTabPill(
                                        key: Key('tier2_tab_${tab.id.name}'),
                                        label: tab.label,
                                        badge: tab.badge,
                                        selected: currentTab == tab.id,
                                        surfaceColor: cardBg,
                                        borderColor: borderColor,
                                        onTap: () =>
                                            setState(() => _activeTab = tab.id),
                                      ),
                                  ],
                                ),
                              ),
                              if (widget.data.isTier2Council &&
                                  consensus.isNotEmpty)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.balance_rounded,
                                      size: 14,
                                      color: skyStyle.fg,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        consensus,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: skyStyle.fg,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: AnimatedSwitcher(
                            duration: reduceMotion
                                ? Duration.zero
                                : const Duration(milliseconds: 160),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            child: switch (currentTab) {
                              _EvidenceTab.council => _CouncilTabPanel(
                                key: const ValueKey('panel_council'),
                                specialists: widget.data.specialists,
                                openSpecialistId: _openSpecialistId,
                                dividerColor: borderColor,
                                onToggle: (id) {
                                  setState(() {
                                    _openSpecialistId = _openSpecialistId == id
                                        ? null
                                        : id;
                                  });
                                },
                              ),
                              _EvidenceTab.signals => _SignalsTabPanel(
                                key: const ValueKey('panel_signals'),
                                signals: widget.signals,
                                dividerColor: borderColor,
                              ),
                              _EvidenceTab.technical => _TechnicalTabPanel(
                                key: const ValueKey('panel_technical'),
                                data: widget.data,
                                extraTechnicalDetails:
                                    widget.extraTechnicalDetails,
                                borderColor: borderColor,
                                mutedInk: colors.onSurfaceVariant,
                              ),
                            },
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentedTabPill extends StatelessWidget {
  const _SegmentedTabPill({
    super.key,
    required this.label,
    required this.badge,
    required this.selected,
    required this.surfaceColor,
    required this.borderColor,
    required this.onTap,
  });

  final String label;
  final String? badge;
  final bool selected;
  final Color surfaceColor;
  final Color borderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final badgeBg = isDark ? const Color(0xFF25324B) : const Color(0xFFE7ECF4);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? surfaceColor : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            border: selected ? Border.all(color: borderColor) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? colors.onSurface : colors.onSurfaceVariant,
                ),
              ),
              if (badge != null) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    badge!,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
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

class _CouncilTabPanel extends StatelessWidget {
  const _CouncilTabPanel({
    super.key,
    required this.specialists,
    required this.openSpecialistId,
    required this.dividerColor,
    required this.onToggle,
  });

  final List<SpecialistAssessment> specialists;
  final String? openSpecialistId;
  final Color dividerColor;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < specialists.length; i++) ...[
          if (i > 0) Divider(height: 22, color: dividerColor),
          _SpecialistAccordionTile(
            sourceIndex: i + 1,
            specialist: specialists[i],
            isOpen: openSpecialistId == specialists[i].id,
            onToggle: () => onToggle(specialists[i].id),
          ),
        ],
      ],
    );
  }
}

class _SpecialistAccordionTile extends StatelessWidget {
  const _SpecialistAccordionTile({
    required this.sourceIndex,
    required this.specialist,
    required this.isOpen,
    required this.onToggle,
  });

  final int sourceIndex;
  final SpecialistAssessment specialist;
  final bool isOpen;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final (iconData, roleTone) = switch (specialist.role) {
      SpecialistRole.finance => (
        Icons.account_balance_rounded,
        Tier2SignalDotTone.info,
      ),
      SpecialistRole.psycho => (
        Icons.psychology_rounded,
        Tier2SignalDotTone.warning,
      ),
      SpecialistRole.defender => (
        Icons.balance_rounded,
        Tier2SignalDotTone.safe,
      ),
      SpecialistRole.other => (
        Icons.auto_awesome_rounded,
        Tier2SignalDotTone.info,
      ),
    };
    final roleStyle = _toneStyle(roleTone, brightness);

    final stanceTone = switch (specialist.stance) {
      SpecialistStance.scam => Tier2SignalDotTone.danger,
      SpecialistStance.suspicious => Tier2SignalDotTone.warning,
      SpecialistStance.benign => Tier2SignalDotTone.safe,
    };
    final stanceStyle = _toneStyle(stanceTone, brightness);
    final stanceLabel = specialistStanceLabel(specialist.stance);

    final detailBg = isDark ? const Color(0xFF1D283E) : const Color(0xFFF8FAFC);
    final detailBorder = isDark
        ? const Color(0xFF2E3D58)
        : const Color(0xFFE5EAF2);
    final provenanceTag = switch (specialist.role) {
      SpecialistRole.finance => 'Nguồn: Tài chính',
      SpecialistRole.psycho => 'Nguồn: Tâm lý học',
      SpecialistRole.defender => 'Nguồn: Phản biện',
      SpecialistRole.other => 'Nguồn: Hội đồng AI',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          key: Key('tier2_specialist_header_${specialist.id}'),
          onTap: onToggle,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: roleStyle.bg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: roleStyle.border),
                  ),
                  child: Icon(iconData, size: 19, color: roleStyle.fg),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: roleStyle.bg,
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: roleStyle.border),
                            ),
                            child: Text(
                              '[$sourceIndex]',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w800,
                                color: roleStyle.fg,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              specialist.title,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        specialist.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: stanceStyle.bg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: stanceStyle.border),
                            ),
                            child: Text(
                              stanceLabel,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: stanceStyle.fg,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: detailBg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: detailBorder),
                            ),
                            child: Text(
                              provenanceTag,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                          if (specialist.modelUsed != null &&
                              specialist.modelUsed!.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: detailBg,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: detailBorder),
                              ),
                              child: Text(
                                specialist.modelUsed!,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w600,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: AnimatedRotation(
                    turns: isOpen ? 0.5 : 0.0,
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedCrossFade(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 180),
          sizeCurve: Curves.easeOutCubic,
          crossFadeState: isOpen
              ? CrossFadeState.showSecond
              : CrossFadeState.showFirst,
          firstChild: const SizedBox.shrink(),
          secondChild: Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: detailBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: detailBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (specialist.highlightText != null &&
                    specialist.highlightText!.isNotEmpty) ...[
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${specialist.highlightLabel ?? 'Điểm nhấn'}: ',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: colors.onSurface,
                          ),
                        ),
                        TextSpan(
                          text: specialist.highlightText,
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                    style: const TextStyle(fontSize: 12.5, height: 1.45),
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  specialist.rationale,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.5,
                    color: colors.onSurface.withValues(alpha: 0.9),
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

class _SignalsTabPanel extends StatelessWidget {
  const _SignalsTabPanel({
    super.key,
    required this.signals,
    required this.dividerColor,
  });

  final List<Tier2SignalItem> signals;
  final Color dividerColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < signals.length; i++) ...[
          if (i > 0) Divider(height: 22, color: dividerColor),
          Builder(
            builder: (context) {
              final item = signals[i];
              final dotStyle = _toneStyle(item.dotTone, brightness);
              final badgeStyle = _toneStyle(
                item.badgeTone ?? item.dotTone,
                brightness,
              );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: dotStyle.bg,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: dotStyle.border),
                    ),
                    child: Text(
                      '[${i + 1}]',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w800,
                        color: dotStyle.fg,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                item.title,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: colors.onSurface,
                                ),
                              ),
                            ),
                            if (item.statusBadge != null &&
                                item.statusBadge!.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: badgeStyle.bg,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: badgeStyle.border),
                                ),
                                child: Text(
                                  item.statusBadge!,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: badgeStyle.fg,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (item.description.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            item.description,
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (item.extraWidget != null) ...[
                          const SizedBox(height: 6),
                          item.extraWidget!,
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ],
    );
  }
}

class _TechnicalTabPanel extends StatelessWidget {
  const _TechnicalTabPanel({
    super.key,
    required this.data,
    required this.extraTechnicalDetails,
    required this.borderColor,
    required this.mutedInk,
  });

  final Tier2AnalysisData data;
  final List<String> extraTechnicalDetails;
  final Color borderColor;
  final Color mutedInk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    final metricBg = isDark ? const Color(0xFF1D283E) : const Color(0xFFF6F8FC);
    final skyStyle = _toneStyle(Tier2SignalDotTone.info, brightness);
    final synthesis = data.finalSynthesis?.trim() ?? '';
    final parsed = synthesis.isNotEmpty ? parseSynthesisBlock(synthesis) : null;

    final metrics = <({IconData icon, String label, String value})>[
      if (data.leadModel.isNotEmpty)
        (
          icon: Icons.memory_rounded,
          label: 'Mô hình thực thi',
          value: data.leadModel,
        ),
      if (data.elapsedMs != null)
        (
          icon: Icons.timer_outlined,
          label: 'Thời gian phản hồi',
          value: '${data.elapsedMs} ms',
        ),
      if (data.scanId != null && data.scanId!.isNotEmpty)
        (
          icon: Icons.verified_user_outlined,
          label: 'Mã phiên quét',
          value: data.scanId!,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (metrics.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < metrics.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: metricBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            metrics[i].icon,
                            size: 14,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              metrics[i].label,
                              style: TextStyle(fontSize: 12, color: mutedInk),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        metrics[i].value,
                        style: TextStyle(
                          fontSize: 13,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          color: colors.onSurface,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        if (parsed != null) ...[
          if (metrics.isNotEmpty) Divider(height: 24, color: borderColor),
          Row(
            children: [
              Icon(Icons.description_outlined, size: 16, color: colors.primary),
              const SizedBox(width: 6),
              Text(
                'Toàn văn tổng hợp AI',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (parsed.verdictBadge != null || parsed.aiRiskScore != null) ...[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (parsed.verdictBadge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: metricBg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: borderColor),
                    ),
                    child: Text(
                      parsed.verdictBadge!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                if (parsed.aiRiskScore != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: skyStyle.bg,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: skyStyle.border),
                    ),
                    child: Text(
                      'Điểm rủi ro AI: ${parsed.aiRiskScore}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: skyStyle.fg,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          if (parsed.specialists.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < parsed.specialists.length; i++) ...[
                  Divider(height: 18, color: borderColor),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        parsed.specialists[i].title,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: colors.onSurface,
                        ),
                      ),
                      if (parsed.specialists[i].model != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: borderColor),
                          ),
                          child: Text(
                            parsed.specialists[i].model!,
                            style: TextStyle(
                              fontSize: 11,
                              fontFamily: 'monospace',
                              color: mutedInk,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    parsed.specialists[i].content,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: mutedInk,
                    ),
                  ),
                ],
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in parsed.plainLines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      line,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: colors.onSurface.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
              ],
            ),
        ] else if (extraTechnicalDetails.isNotEmpty) ...[
          if (metrics.isNotEmpty) Divider(height: 24, color: borderColor),
          for (final detail in extraTechnicalDetails)
            for (final line
                in detail
                    .split(RegExp(r'\r?\n'))
                    .map((l) => l.replaceAll('**', '').trim())
                    .where((l) => l.isNotEmpty))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  line,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: colors.onSurface.withValues(alpha: 0.9),
                  ),
                ),
              ),
        ],
        if (data.brandIdentity case final brand?) ...[
          Divider(height: 24, color: borderColor),
          _TechnicalBrandIdentitySection(
            brand: brand,
            brightness: brightness,
            borderColor: borderColor,
            mutedInk: mutedInk,
          ),
        ],
        if (data.tokenAttributions.isNotEmpty) ...[
          Divider(height: 24, color: borderColor),
          _TechnicalTokenAttributionSection(
            tokens: data.tokenAttributions,
            brightness: brightness,
            borderColor: borderColor,
          ),
        ],
      ],
    );
  }
}

class _TechnicalBrandIdentitySection extends StatelessWidget {
  const _TechnicalBrandIdentitySection({
    required this.brand,
    required this.brightness,
    required this.borderColor,
    required this.mutedInk,
  });

  final BrandIdentitySignal brand;
  final Brightness brightness;
  final Color borderColor;
  final Color mutedInk;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final toneStyle = _toneStyle(
      brand.isRegisteredBrandname
          ? Tier2SignalDotTone.safe
          : Tier2SignalDotTone.warning,
      brightness,
    );
    final baseLabel = brand.isRegisteredBrandname
        ? 'Đầu số thương hiệu'
        : 'Số gửi chưa định danh';
    final title = brand.senderHeader != null
        ? '$baseLabel (${brand.senderHeader})'
        : baseLabel;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              brand.isRegisteredBrandname
                  ? Icons.verified_outlined
                  : Icons.badge_outlined,
              size: 15,
              color: toneStyle.fg,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Định danh nguồn gửi (Brandname)',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: toneStyle.bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: toneStyle.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: toneStyle.fg,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                brand.isRegisteredBrandname
                    ? 'Đầu số đã được nhà mạng tại Việt Nam định danh chính thức.'
                    : 'Không phải đầu số thương hiệu chính thức của ngân hàng hay cơ quan nhà nước.',
                style: TextStyle(fontSize: 12, height: 1.4, color: mutedInk),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TechnicalTokenAttributionSection extends StatelessWidget {
  const _TechnicalTokenAttributionSection({
    required this.tokens,
    required this.brightness,
    required this.borderColor,
  });

  final List<TokenAttribution> tokens;
  final Brightness brightness;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dangerStyle = _toneStyle(Tier2SignalDotTone.danger, brightness);
    final topTokens = tokens.take(8).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Trọng số từ khóa (ViSoBERT Attention)',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final item in topTokens)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: borderColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        '“${item.token}”',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: dangerStyle.bg,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '+${item.weight.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          color: dangerStyle.fg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}
