import 'package:flutter/material.dart';

import '../../data/models/my_report_models.dart';
import 'my_reports_formatting.dart';

class MyReportsFilterBar extends StatefulWidget {
  const MyReportsFilterBar({
    super.key,
    required this.searchQuery,
    required this.selectedStatus,
    required this.selectedCategoryId,
    required this.selectedDays,
    required this.statusCounts,
    required this.categories,
    required this.onSearchChanged,
    required this.onStatusSelected,
    required this.onCategorySelected,
    required this.onDaysSelected,
  });

  final String searchQuery;
  final MyReportStatus selectedStatus;
  final int? selectedCategoryId;
  final int? selectedDays;
  final MyReportStatusCounts statusCounts;
  final List<MyReportCategory> categories;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<MyReportStatus> onStatusSelected;
  final ValueChanged<int?> onCategorySelected;
  final ValueChanged<int?> onDaysSelected;

  @override
  State<MyReportsFilterBar> createState() => _MyReportsFilterBarState();
}

class _MyReportsFilterBarState extends State<MyReportsFilterBar> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.searchQuery);
  }

  @override
  void didUpdateWidget(covariant MyReportsFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchQuery != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.searchQuery,
        selection: TextSelection.collapsed(offset: widget.searchQuery.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _categoryLabel {
    if (widget.selectedCategoryId == null) {
      return 'Tất cả danh mục';
    }
    for (final cat in widget.categories) {
      if (cat.id == widget.selectedCategoryId) {
        return cat.name;
      }
    }
    return 'Tất cả danh mục';
  }

  String get _daysLabel => switch (widget.selectedDays) {
    7 => '7 ngày qua',
    30 => '30 ngày qua',
    90 => '90 ngày qua',
    _ => 'Toàn bộ thời gian',
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _controller,
          onChanged: widget.onSearchChanged,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Tìm số điện thoại, tài khoản ngân hàng, tên miền...',
            hintStyle: TextStyle(
              fontSize: 13.5,
              color: colors.onSurfaceVariant,
            ),
            filled: true,
            fillColor: colors.surface,
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
            suffixIcon: widget.searchQuery.isNotEmpty
                ? IconButton(
                    tooltip: 'Xóa từ khóa tìm kiếm',
                    onPressed: () {
                      _controller.clear();
                      widget.onSearchChanged('');
                    },
                    icon: const Icon(Icons.close_rounded, size: 18),
                  )
                : null,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: colors.outlineVariant),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: colors.outlineVariant),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: colors.primary, width: 1.4),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _FilterDropdownButton(
                key: const ValueKey('my_reports_category_filter'),
                icon: Icons.category_outlined,
                label: _categoryLabel,
                onTap: () => _pickCategory(context),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _FilterDropdownButton(
                key: const ValueKey('my_reports_days_filter'),
                icon: Icons.calendar_today_outlined,
                label: _daysLabel,
                onTap: () => _pickDays(context),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final status in MyReportStatus.values) ...[
                _StatusFilterPill(
                  key: ValueKey('my_reports_status_${status.name}'),
                  status: status,
                  count: widget.statusCounts.countFor(status),
                  selected: widget.selectedStatus == status,
                  brightness: brightness,
                  onTap: () => widget.onStatusSelected(status),
                ),
                if (status != MyReportStatus.values.last)
                  const SizedBox(width: 8),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickCategory(BuildContext context) async {
    final chosen = await showModalBottomSheet<int?>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                Text(
                  'Lọc theo danh mục thủ đoạn',
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                _SelectionTile(
                  label: 'Tất cả danh mục thủ đoạn',
                  selected: widget.selectedCategoryId == null,
                  onTap: () => Navigator.of(sheetContext).pop(-1),
                ),
                for (final category in widget.categories)
                  _SelectionTile(
                    label: category.name,
                    selected: widget.selectedCategoryId == category.id,
                    onTap: () => Navigator.of(sheetContext).pop(category.id),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (chosen == null) return;
    widget.onCategorySelected(chosen == -1 ? null : chosen);
  }

  Future<void> _pickDays(BuildContext context) async {
    const options = <(int?, String)>[
      (30, '30 ngày qua'),
      (7, '7 ngày qua'),
      (90, '90 ngày qua'),
      (null, 'Toàn bộ thời gian'),
    ];
    final chosen = await showModalBottomSheet<int?>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Khoảng thời gian',
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                for (final (days, label) in options)
                  _SelectionTile(
                    label: label,
                    selected: widget.selectedDays == days,
                    onTap: () => Navigator.of(sheetContext).pop(days ?? -1),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (chosen == null) return;
    widget.onDaysSelected(chosen == -1 ? null : chosen);
  }
}

class _FilterDropdownButton extends StatelessWidget {
  const _FilterDropdownButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Row(
            children: [
              Icon(icon, size: 16, color: colors.onSurfaceVariant),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusFilterPill extends StatelessWidget {
  const _StatusFilterPill({
    super.key,
    required this.status,
    required this.count,
    required this.selected,
    required this.brightness,
    required this.onTap,
  });

  final MyReportStatus status;
  final int count;
  final bool selected;
  final Brightness brightness;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = statusPaletteFor(status, brightness);
    final dotColor = status == MyReportStatus.all
        ? (selected ? colors.onPrimary : colors.onSurfaceVariant)
        : (selected ? colors.onPrimary : palette.dot);

    return Material(
      color: selected ? colors.primary : colors.surface,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 38),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: selected ? null : Border.all(color: colors.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                status.filterLabel,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? colors.onPrimary : colors.onSurface,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: selected
                      ? colors.onPrimary.withValues(alpha: 0.16)
                      : colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  formatVietnameseCount(count),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? colors.onPrimary
                        : colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectionTile extends StatelessWidget {
  const _SelectionTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      selected: selected,
      selectedTileColor: colors.secondaryContainer,
      title: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: colors.onSurface,
        ),
      ),
      trailing: selected
          ? Icon(Icons.check_rounded, color: colors.primary, size: 20)
          : null,
      onTap: onTap,
    );
  }
}
