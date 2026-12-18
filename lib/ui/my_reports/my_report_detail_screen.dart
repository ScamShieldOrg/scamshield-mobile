import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/api_exception.dart';
import '../../data/models/my_report_models.dart';
import '../../data/repositories/my_reports_repository.dart';
import 'edit_my_report_screen.dart';
import '../auth/session_expired_dialog.dart';
import 'my_report_evidence_viewer.dart';
import 'my_report_audio_evidence.dart';
import 'my_report_card.dart';
import 'my_report_evidence_file.dart';
import 'my_reports_formatting.dart';
import 'withdraw_report_dialog.dart';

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

  String get _currentAccessToken {
    final active = context.read<AuthState?>()?.session?.accessToken;
    if (active != null && active.isNotEmpty) return active;
    return widget.accessToken;
  }

  @override
  void initState() {
    super.initState();
    _repository = context.read<MyReportsRepository?>() ?? MyReportsRepository();
    _load();
  }

  Future<void> _load() async {
    final token = _currentAccessToken;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait<Object>([
        _repository.fetchReportDetail(accessToken: token, id: widget.reportId),
        _repository
            .fetchCategories(accessToken: token)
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
      if (error.statusCode == 401) await _handleSessionExpired(token);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Không thể tải báo cáo.';
      });
    }
  }

  Future<void> _handleSessionExpired(
    String expiredToken, {
    bool leaveOnCancel = true,
  }) async {
    final route = ModalRoute.of(context);
    final loggedIn = await showSessionExpiredDialog(
      context,
      expiredToken: expiredToken,
      leaveOnCancel: leaveOnCancel,
    );
    if (mounted && loggedIn && leaveOnCancel && route?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  void _showSnack(String message, {bool success = false}) {
    final verified = success
        ? AppTheme.verifiedColors(Theme.of(context).brightness)
        : null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          backgroundColor: verified?.background,
          content: verified == null
              ? Text(message)
              : Row(
                  children: [
                    Icon(
                      Icons.check_circle_outline,
                      color: verified.foreground,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        message,
                        style: TextStyle(color: verified.foreground),
                      ),
                    ),
                  ],
                ),
        ),
      );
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
    final confirmed = await showWithdrawReportDialog(
      context,
      reportCode: formatReportLabel(detail.rawId, code: detail.id),
      targetDisplay: formatReportTargetDisplay(
        detail.targetValue,
        detail.targetType,
      ),
    );

    if (confirmed != true || !mounted) return;
    final token = _currentAccessToken;
    setState(() => _busy = true);
    try {
      await _repository.withdrawReport(accessToken: token, id: widget.reportId);
      if (!mounted) return;
      _hasMutated = true;
      _showSnack('Đã thu hồi báo cáo.');
      await _load();
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        await _handleSessionExpired(token, leaveOnCancel: false);
        return;
      }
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
    final updated = await Navigator.of(context).push<MyReportDetail>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => EditMyReportScreen(
          detail: detail,
          accessToken: _currentAccessToken,
          repository: _repository,
          categories: _categories,
          regions: _regions,
        ),
      ),
    );
    if (!mounted || updated == null) return;
    setState(() {
      _detail = updated;
      _hasMutated = true;
    });
    _showSnack('Đã cập nhật báo cáo.', success: true);
  }

  bool _openingEvidence = false;

  Future<Uint8List> _loadEvidenceImage(
    MyReportEvidence evidence,
    bool published,
  ) async {
    final token = _currentAccessToken;
    try {
      final file = await _repository.loadEvidence(
        accessToken: token,
        reportId: widget.reportId,
        evidence: evidence,
        published: published,
      );
      return file.bytes;
    } on ApiException catch (error) {
      if (mounted && error.statusCode == 401) {
        await _handleSessionExpired(token, leaveOnCancel: false);
      }
      rethrow;
    }
  }

  Future<void> _previewEvidence(MyReportEvidence evidence, String name) async {
    if (_openingEvidence) return;
    _openingEvidence = true;
    final token = _currentAccessToken;
    try {
      if (evidence.isImage) {
        await showMyReportEvidenceViewer(
          context,
          name: name,
          hasOriginal: evidence.readUrl != null,
          hasPublished: evidence.publishedReadUrl != null,
          loadImage: (published) => _loadEvidenceImage(evidence, published),
        );
        return;
      }
      final file = await _repository.loadEvidence(
        accessToken: token,
        reportId: widget.reportId,
        evidence: evidence,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      await openMyReportEvidenceFile(file.readUrl);
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        await _handleSessionExpired(token, leaveOnCancel: false);
        return;
      }
      _showSnack(error.message);
    } finally {
      _openingEvidence = false;
    }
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
            icon: Icons.history_rounded,
            label: 'Cập nhật lần cuối',
            value: formatReportDateTime(detail.updatedAt),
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
            trailingCount:
                detail.evidences.length + (detail.showAudioEvidence ? 1 : 0),
          ),
          const SizedBox(height: 12),
          if (detail.showAudioEvidence) ...[
            MyReportAudioEvidence(
              key: ValueKey(widget.reportId),
              reportId: widget.reportId,
              accessToken: widget.accessToken,
              embedded: true,
            ),
            if (detail.evidences.isNotEmpty) const SizedBox(height: 8),
          ],
          if (detail.evidences.isEmpty && !detail.showAudioEvidence)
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
                onTap: () => _previewEvidence(
                  detail.evidences[i],
                  detail.evidences[i].fileName ?? 'Minh chứng ${i + 1}',
                ),
                loadImage: (published) =>
                    _loadEvidenceImage(detail.evidences[i], published),
              ),
              if (i < detail.evidences.length - 1) const SizedBox(height: 8),
            ],
          if (detail.status == MyReportStatus.approved &&
              detail.evidences.any(
                (item) => item.isImage && item.publishedReadUrl != null,
              )) ...[
            const SizedBox(height: 12),
            const PublishedEvidenceNotice(),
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
    required this.onTap,
    required this.loadImage,
  });

  final MyReportEvidence evidence;
  final String fallbackName;
  final VoidCallback onTap;
  final Future<Uint8List> Function(bool published) loadImage;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final published = evidence.publishedReadUrl != null;
    final thumbnailUrl = evidence.publishedReadUrl ?? evidence.readUrl;
    final canOpen = evidence.readUrl != null || (evidence.isImage && published);

    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: canOpen ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 48,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: evidence.isImage && thumbnailUrl != null
                      ? MyReportEvidenceThumbnail(
                          key: ValueKey(thumbnailUrl),
                          url: thumbnailUrl,
                          retry: () => loadImage(published),
                        )
                      : const Icon(Icons.insert_drive_file_outlined),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  evidence.fileName ?? fallbackName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (published) ...[
                const SizedBox(width: 6),
                const Flexible(child: PublishedEvidenceTag()),
              ],
              if (canOpen) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
              ],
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
