import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/api_exception.dart';
import '../../data/models/my_report_models.dart';
import '../../data/repositories/my_reports_repository.dart';
import 'my_report_card.dart';
import 'my_reports_formatting.dart';

class MyReportDetailScreen extends StatefulWidget {
  const MyReportDetailScreen({
    super.key,
    required this.reportId,
    required this.accessToken,
    this.initialEdit = false,
  });

  final int reportId;
  final String accessToken;
  final bool initialEdit;

  @override
  State<MyReportDetailScreen> createState() => _MyReportDetailScreenState();
}

class _MyReportDetailScreenState extends State<MyReportDetailScreen> {
  late final MyReportsRepository _repository;
  MyReportDetail? _detail;
  List<MyReportCategory> _categories = const [];
  List<MyReportRegion> _regions = const [];
  bool _loading = true;
  bool _busy = false;
  bool _hasMutated = false;
  bool _openedInitialEdit = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _repository = context.read<MyReportsRepository?>() ?? MyReportsRepository();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<Object>([
        _repository.fetchReportDetail(
          accessToken: widget.accessToken,
          id: widget.reportId,
        ),
        _repository
            .fetchCategories(accessToken: widget.accessToken)
            .catchError((_) => const <MyReportCategory>[]),
        _repository.fetchRegions().catchError((_) => const <MyReportRegion>[]),
      ]);
      if (!mounted) return;
      final detail = results[0] as MyReportDetail;
      setState(() {
        _detail = detail;
        _categories = results[1] as List<MyReportCategory>;
        _regions = results[2] as List<MyReportRegion>;
        _loading = false;
      });
      if (widget.initialEdit && detail.isEditable && !_openedInitialEdit) {
        _openedInitialEdit = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openEditSheet(detail);
        });
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Không thể tải báo cáo.';
      });
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyTarget(String targetValue) async {
    await Clipboard.setData(ClipboardData(text: targetValue));
    if (mounted) {
      _showSnack('Đã sao chép đối tượng bị báo cáo.');
    }
  }

  String _regionLabel(String? regionCode) {
    if (regionCode == null || regionCode.isEmpty) return 'Chưa cung cấp';
    for (final region in _regions) {
      if (region.code == regionCode) return region.name;
    }
    return regionCode;
  }

  Future<void> _confirmWithdraw(MyReportDetail detail) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            'Thu hồi báo cáo?',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          content: const Text(
            'Báo cáo sẽ ngừng chờ kiểm duyệt. Bạn vẫn có thể xem lại lịch sử, '
            'nhưng không thể chỉnh sửa hoặc khôi phục báo cáo đã thu hồi.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Giữ báo cáo'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Xác nhận thu hồi'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _repository.withdrawReport(
        accessToken: widget.accessToken,
        id: widget.reportId,
      );
      if (!mounted) return;
      _hasMutated = true;
      _showSnack('Đã thu hồi báo cáo.');
      await _load();
    } on ApiException catch (error) {
      if (!mounted) return;
      _showSnack(error.message);
      if (error.statusCode == 409) {
        _hasMutated = true;
        await _load();
      }
    } catch (_) {
      if (mounted) _showSnack('Không thể thu hồi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openEditSheet(MyReportDetail detail) async {
    final updated = await showModalBottomSheet<MyReportDetail>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _EditReportSheet(
        detail: detail,
        categories: _categories,
        regions: _regions,
        onSave: (description, categoryId, regionCode) {
          return _repository.updateReport(
            accessToken: widget.accessToken,
            id: widget.reportId,
            description: description,
            categoryId: categoryId,
            regionCode: regionCode,
          );
        },
      ),
    );
    if (!mounted || updated == null) return;
    setState(() {
      _detail = updated;
      _hasMutated = true;
    });
    _showSnack('Đã cập nhật báo cáo.');
  }

  void _previewEvidenceImage(MyReportEvidence evidence) {
    final url = evidence.fileUrl;
    if (url == null || url.isEmpty) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      evidence.fileName ?? 'Tệp minh chứng',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Đóng',
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.65,
              ),
              child: InteractiveViewer(
                child: Image.network(
                  url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Không tải được hình ảnh minh chứng.'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final detail = _detail;

    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_hasMutated);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Danh sách báo cáo',
            onPressed: () => Navigator.of(context).pop(_hasMutated),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          title: Text(
            formatReportLabel(widget.reportId),
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          actions: [
            IconButton(
              tooltip: 'Làm mới',
              onPressed: (_loading || _busy) ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? _buildError(colors)
              : detail == null
              ? const SizedBox.shrink()
              : _buildDetailBody(context, detail),
        ),
      ),
    );
  }

  Widget _buildError(ColorScheme colors) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.error.withValues(alpha: 0.45)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 30,
                  color: colors.error,
                ),
                const SizedBox(height: 10),
                Text(
                  _error ?? 'Không thể tải báo cáo.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Thử lại'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetailBody(BuildContext context, MyReportDetail detail) {
    final colors = Theme.of(context).colorScheme;
    final formattedTarget = formatReportTargetDisplay(
      detail.targetValue,
      detail.targetType,
    );

    return RefreshIndicator(
      color: colors.primary,
      onRefresh: _load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeroCard(context, detail, formattedTarget),
                const SizedBox(height: 14),
                _buildMetadataCard(context, detail),
                const SizedBox(height: 14),
                _buildDescriptionCard(context, detail),
                const SizedBox(height: 14),
                _buildEvidenceCard(context, detail),
                const SizedBox(height: 14),
                _buildHistoryCard(context, detail),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroCard(
    BuildContext context,
    MyReportDetail detail,
    String formattedTarget,
  ) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppTheme.navy, AppTheme.navyLight],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.assignment_outlined,
                      size: 18,
                      color: AppTheme.shieldBlue,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        formatReportLabel(detail.rawId, code: detail.id),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    MyReportStatusBadge(
                      status: detail.status,
                      useDetailLabel: true,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(color: Colors.white24, height: 1),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppTheme.shieldBlue.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.shieldBlue.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Icon(
                        targetTypeIcon(detail.targetType),
                        size: 20,
                        color: AppTheme.shieldBlue,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Đối tượng bị báo cáo',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFFCBD5E1),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            formattedTarget,
                            style: const TextStyle(
                              fontSize: 17.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Sao chép',
                      onPressed: () => _copyTarget(detail.targetValue),
                      icon: const Icon(
                        Icons.copy_rounded,
                        size: 18,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
                if (detail.status == MyReportStatus.inReview ||
                    detail.status == MyReportStatus.withdrawn) ...[
                  const SizedBox(height: 12),
                  Text(
                    detail.status == MyReportStatus.withdrawn
                        ? 'Bạn đã thu hồi báo cáo. Dữ liệu được giữ để tra cứu lịch sử.'
                        : 'Báo cáo đã bắt đầu được xử lý nên không thể chỉnh sửa hoặc thu hồi.',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFFCBD5E1),
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (detail.isEditable)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : () => _confirmWithdraw(detail),
                      icon: Icon(
                        Icons.undo_rounded,
                        size: 17,
                        color: colors.error,
                      ),
                      label: Text(
                        'Thu hồi',
                        style: TextStyle(
                          color: colors.error,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        side: BorderSide(
                          color: colors.error.withValues(alpha: 0.4),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy ? null : () => _openEditSheet(detail),
                      icon: const Icon(Icons.edit_outlined, size: 17),
                      label: const Text(
                        'Chỉnh sửa',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMetadataCard(BuildContext context, MyReportDetail detail) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        children: [
          _InfoRow(
            icon: Icons.category_outlined,
            label: 'Danh mục thủ đoạn',
            value: detail.category,
          ),
          const Divider(height: 20),
          _InfoRow(
            icon: Icons.calendar_today_outlined,
            label: 'Ngày gửi',
            value: formatReportDateTime(detail.createdAt),
          ),
          const Divider(height: 20),
          _InfoRow(
            icon: Icons.location_on_outlined,
            label: 'Khu vực',
            value: _regionLabel(detail.regionCode),
          ),
        ],
      ),
    );
  }

  Widget _buildDescriptionCard(BuildContext context, MyReportDetail detail) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SectionHeader(
            icon: Icons.description_outlined,
            title: 'Mô tả ngắn gọn hành vi',
          ),
          const SizedBox(height: 12),
          Text(
            detail.description ?? 'Chưa có mô tả.',
            style: TextStyle(
              fontSize: 14,
              color: colors.onSurface,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                Icons.history_rounded,
                size: 15,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Cập nhật lần cuối: ${formatReportDateTime(detail.updatedAt)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEvidenceCard(BuildContext context, MyReportDetail detail) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SectionHeader(
            icon: Icons.attach_file_rounded,
            title: 'Tệp minh chứng',
            trailingCount: detail.evidences.length,
          ),
          const SizedBox(height: 12),
          if (detail.evidences.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.secondaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Text(
                'Chưa có bằng chứng đính kèm.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
            )
          else
            for (var i = 0; i < detail.evidences.length; i++) ...[
              _EvidenceTile(
                evidence: detail.evidences[i],
                fallbackName: 'Minh chứng ${i + 1}',
                onTap:
                    detail.evidences[i].isImage &&
                        detail.evidences[i].fileUrl != null
                    ? () => _previewEvidenceImage(detail.evidences[i])
                    : null,
              ),
              if (i < detail.evidences.length - 1) const SizedBox(height: 8),
            ],
        ],
      ),
    );
  }

  Widget _buildHistoryCard(BuildContext context, MyReportDetail detail) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _SectionHeader(
            icon: Icons.timeline_rounded,
            title: 'Lịch sử kiểm duyệt',
          ),
          const SizedBox(height: 12),
          if (detail.moderationHistory.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.secondaryContainer.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Text(
                'Chưa có hoạt động kiểm duyệt.',
                style: TextStyle(
                  fontSize: 13.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
            )
          else
            for (var i = 0; i < detail.moderationHistory.length; i++)
              _ModerationStepTile(
                step: detail.moderationHistory[i],
                isLast: i == detail.moderationHistory.length - 1,
              ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.title,
    this.trailingCount,
  });

  final IconData icon;
  final String title;
  final int? trailingCount;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: colors.secondaryContainer,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 18, color: colors.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
          ),
        ),
        if (trailingCount != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$trailingCount',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 17, color: colors.onSurfaceVariant),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _EvidenceTile extends StatelessWidget {
  const _EvidenceTile({
    required this.evidence,
    required this.fallbackName,
    this.onTap,
  });

  final MyReportEvidence evidence;
  final String fallbackName;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final url = evidence.fileUrl;
    return Material(
      color: colors.secondaryContainer.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 48,
                  height: 48,
                  color: colors.surface,
                  child: evidence.isImage && url != null
                      ? Image.network(
                          url,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.insert_drive_file_outlined,
                            color: colors.onSurfaceVariant,
                          ),
                        )
                      : Icon(
                          Icons.insert_drive_file_outlined,
                          color: colors.onSurfaceVariant,
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      evidence.fileName ?? fallbackName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      url != null
                          ? '${evidence.evidenceType} · ${evidence.isImage ? 'Nhấn để xem' : 'Đã đính kèm'}'
                          : 'Tệp không khả dụng',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                Icon(
                  Icons.zoom_in_rounded,
                  size: 19,
                  color: colors.onSurfaceVariant,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModerationStepTile extends StatelessWidget {
  const _ModerationStepTile({required this.step, required this.isLast});

  final MyReportModerationStep step;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 20,
            child: Column(
              children: [
                const SizedBox(height: 4),
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: AppTheme.blue,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: colors.secondaryContainer,
                      width: 2,
                    ),
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(width: 1.5, color: colors.outlineVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    step.actionLabel,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    formatReportDateTime(step.createdAt),
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (step.reason != null && step.reason!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colors.secondaryContainer.withValues(
                          alpha: 0.55,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        step.reason!,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.onSurface,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditReportSheet extends StatefulWidget {
  const _EditReportSheet({
    required this.detail,
    required this.categories,
    required this.regions,
    required this.onSave,
  });

  final MyReportDetail detail;
  final List<MyReportCategory> categories;
  final List<MyReportRegion> regions;
  final Future<MyReportDetail> Function(
    String description,
    int? categoryId,
    String? regionCode,
  )
  onSave;

  @override
  State<_EditReportSheet> createState() => _EditReportSheetState();
}

class _EditReportSheetState extends State<_EditReportSheet> {
  late final TextEditingController _descriptionController;
  int? _categoryId;
  String? _regionCode;
  bool _saving = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _descriptionController = TextEditingController(
      text: widget.detail.description ?? '',
    );
    _categoryId = widget.detail.categoryId;
    _regionCode = widget.detail.regionCode;
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _descriptionController.text.trim();
    if (text.isEmpty) {
      setState(() => _validationError = 'Vui lòng nhập mô tả.');
      return;
    }
    if (text.length > 2000) {
      setState(() => _validationError = 'Mô tả hành vi tối đa 2.000 ký tự.');
      return;
    }
    setState(() {
      _validationError = null;
      _saving = true;
    });
    try {
      final updated = await widget.onSave(text, _categoryId, _regionCode);
      if (mounted) Navigator.of(context).pop(updated);
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _validationError = error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _validationError = 'Không thể cập nhật báo cáo.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Chỉnh sửa báo cáo',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                'Bạn có thể sửa thông tin trước khi kiểm duyệt viên bắt đầu xử lý. Đối tượng bị báo cáo được giữ nguyên.',
                style: TextStyle(
                  fontSize: 13,
                  color: colors.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _descriptionController,
                enabled: !_saving,
                maxLines: 4,
                maxLength: 2000,
                decoration: InputDecoration(
                  labelText: 'Mô tả hành vi *',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              if (widget.categories.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  initialValue:
                      widget.categories.any((c) => c.id == _categoryId)
                      ? _categoryId
                      : null,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Danh mục thủ đoạn',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Giữ danh mục hiện tại'),
                    ),
                    for (final category in widget.categories)
                      DropdownMenuItem<int?>(
                        value: category.id,
                        child: Text(
                          category.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (val) => setState(() => _categoryId = val),
                ),
              ],
              if (widget.regions.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: widget.regions.any((r) => r.code == _regionCode)
                      ? _regionCode
                      : null,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Tỉnh/thành xảy ra sự việc',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Chưa cung cấp'),
                    ),
                    for (final region in widget.regions)
                      DropdownMenuItem<String?>(
                        value: region.code,
                        child: Text(
                          region.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (val) => setState(() => _regionCode = val),
                ),
              ],
              if (_validationError != null) ...[
                const SizedBox(height: 12),
                Text(
                  _validationError!,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.error,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Hủy'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving ? null : _submit,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(_saving ? 'Đang lưu...' : 'Lưu thay đổi'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
