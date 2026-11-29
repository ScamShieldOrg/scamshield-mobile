import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../report/report_notice.dart';
import '../report/report_evidence_tile.dart';
import '../report/report_privacy_dialog.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/api_exception.dart';
import '../../data/models/my_report_models.dart';
import '../../data/repositories/my_reports_repository.dart';
import '../report/evidence_image_editor.dart';

class EditMyReportScreen extends StatefulWidget {
  const EditMyReportScreen({
    super.key,
    required this.detail,
    required this.accessToken,
    required this.repository,
    required this.categories,
    required this.regions,
  });

  final MyReportDetail detail;
  final String accessToken;
  final MyReportsRepository repository;
  final List<MyReportCategory> categories;
  final List<MyReportRegion> regions;

  @override
  State<EditMyReportScreen> createState() => _EditMyReportScreenState();
}

class _EditableEvidence {
  _EditableEvidence({
    this.remote,
    this.fileName,
    this.originalBytes,
    this.editedBytes,
    this.masks = const [],
    this.isImage = false,
  });

  final MyReportEvidence? remote;
  final String? fileName;
  final Uint8List? originalBytes;
  final Uint8List? editedBytes;
  final List<Rect> masks;
  final bool isImage;

  bool get isLocal => editedBytes != null;
  bool get isRedacted => masks.isNotEmpty;
  String get displayName =>
      fileName ?? remote?.fileName ?? 'Minh chứng đính kèm';
}

class _EditMyReportScreenState extends State<EditMyReportScreen> {
  static const _maxEvidences = 5;
  static const _maxFileBytes = 5 * 1024 * 1024;

  late final TextEditingController _descriptionController;
  late final List<_EditableEvidence> _evidences;
  int? _categoryId;
  String? _regionCode;
  bool _evidenceChanged = false;
  bool _saving = false;
  bool _confirmingExit = false;
  int? _loadingIndex;
  String? _errorMessage;

  bool get _hasUnsavedChanges =>
      _descriptionController.text != (widget.detail.description ?? '') ||
      _categoryId != widget.detail.categoryId ||
      _regionCode != widget.detail.regionCode ||
      _evidenceChanged;

  Future<void> _requestExit() async {
    if (_saving || _confirmingExit) return;
    final navigator = Navigator.of(context);
    if (!_hasUnsavedChanges) {
      navigator.pop();
      return;
    }

    FocusScope.of(context).unfocus();
    _confirmingExit = true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 20,
          ),
          constraints: const BoxConstraints(minWidth: 280, maxWidth: 380),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
          contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          title: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.edit_outlined,
                  color: colors.onSecondaryContainer,
                  size: 21,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Bỏ thay đổi?',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          content: const Text('Nếu thoát, các chỉnh sửa chưa lưu sẽ bị mất.'),
          actions: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton(
                  autofocus: true,
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Tiếp tục chỉnh sửa'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: colors.error,
                    minimumSize: const Size(0, 48),
                  ),
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Bỏ thay đổi'),
                ),
              ],
            ),
          ],
        );
      },
    );
    _confirmingExit = false;
    if (mounted && discard == true) navigator.pop();
  }

  @override
  void initState() {
    super.initState();
    _descriptionController = TextEditingController(
      text: widget.detail.description ?? '',
    );
    _categoryId = widget.detail.categoryId;
    _regionCode = widget.detail.regionCode;
    _evidences = [
      for (var i = 0; i < widget.detail.evidences.length; i++)
        _EditableEvidence(
          remote: widget.detail.evidences[i],
          fileName:
              widget.detail.evidences[i].fileName ?? 'Minh chứng ${i + 1}',
          isImage: widget.detail.evidences[i].isImage,
        ),
    ];
  }

  @override
  void dispose() {
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    if (_saving || _loadingIndex != null) return;
    if (_evidences.length >= _maxEvidences) {
      setState(() => _errorMessage = 'Tối đa $_maxEvidences bằng chứng.');
      return;
    }

    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'pdf'],
      allowMultiple: true,
      withData: true,
    );
    if (!mounted || _saving || result == null || result.files.isEmpty) return;

    var added = false;
    String? rejectReason;
    for (final file in result.files) {
      if (_evidences.length >= _maxEvidences) {
        rejectReason = 'Tối đa $_maxEvidences bằng chứng.';
        break;
      }
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty || bytes.length > _maxFileBytes) {
        rejectReason = 'Chọn tệp PNG, JPG hoặc PDF không quá 5 MB.';
        continue;
      }
      final isImage = !file.name.toLowerCase().endsWith('.pdf');
      _evidences.add(
        _EditableEvidence(
          fileName: file.name,
          originalBytes: bytes,
          editedBytes: bytes,
          isImage: isImage,
        ),
      );
      added = true;
    }

    setState(() {
      if (added) _evidenceChanged = true;
      _errorMessage = rejectReason;
    });
  }

  Future<void> _redactEvidence(int index) async {
    if (_saving || _loadingIndex != null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final item = _evidences[index];
    if (!item.isImage) return;

    var originalBytes = item.originalBytes;
    if (originalBytes == null) {
      final url = item.remote?.fileUrl;
      if (url == null || url.isEmpty) {
        setState(
          () => _errorMessage =
              'Tệp minh chứng này không có đường dẫn để tải và chỉnh sửa.',
        );
        return;
      }
      setState(() {
        _loadingIndex = index;
        _errorMessage = null;
      });
      try {
        originalBytes = await widget.repository.downloadEvidenceBytes(url);
      } on ApiException catch (error) {
        if (!mounted) return;
        setState(() {
          _loadingIndex = null;
          _errorMessage = error.message;
        });
        return;
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _loadingIndex = null;
          _errorMessage = 'Không thể tải ảnh minh chứng để chỉnh sửa.';
        });
        return;
      }
      if (!mounted) return;
      setState(() => _loadingIndex = null);
    }

    final edit = await Navigator.of(context).push<EvidenceImageEdit>(
      MaterialPageRoute(
        builder: (_) => EvidenceImageEditor(
          name: item.displayName,
          bytes: originalBytes!,
          initialMasks: item.masks,
        ),
      ),
    );
    if (!mounted || edit == null) return;
    if (edit.bytes.length > _maxFileBytes) {
      setState(() => _errorMessage = 'Ảnh sau khi che vượt quá 5 MB.');
      return;
    }

    final updatedName = edit.masks.isEmpty
        ? item.displayName
        : item.displayName.contains('.')
        ? item.displayName.replaceFirst(RegExp(r'\.[^.]+$'), '.png')
        : '${item.displayName}.png';

    setState(() {
      _evidences[index] = _EditableEvidence(
        remote: item.remote,
        fileName: updatedName,
        originalBytes: originalBytes,
        editedBytes: edit.bytes,
        masks: edit.masks,
        isImage: true,
      );
      _evidenceChanged = true;
      _errorMessage = null;
    });
  }

  void _removeEvidence(int index) {
    if (_saving || _loadingIndex != null) return;
    setState(() {
      _evidences.removeAt(index);
      _evidenceChanged = true;
      _errorMessage = null;
    });
  }

  Future<void> _submit() async {
    final description = _descriptionController.text.trim();
    if (description.isEmpty) {
      setState(() => _errorMessage = 'Vui lòng nhập mô tả.');
      return;
    }
    if (description.length > 2000) {
      setState(() => _errorMessage = 'Mô tả hành vi tối đa 2.000 ký tự.');
      return;
    }
    if (_evidences.any(
      (item) => (item.editedBytes?.length ?? 0) > _maxFileBytes,
    )) {
      setState(() => _errorMessage = 'Mỗi tệp minh chứng tối đa 5 MB.');
      return;
    }
    if (_evidences.length > _maxEvidences) {
      setState(() => _errorMessage = 'Tối đa $_maxEvidences bằng chứng.');
      return;
    }

    setState(() {
      _saving = true;
      _errorMessage = null;
    });

    try {
      List<MyReportEvidence>? replacementEvidences;
      if (_evidenceChanged) {
        replacementEvidences = [];
        for (final item in _evidences) {
          if (item.isLocal) {
            final uploaded = await widget.repository.uploadEvidenceBytes(
              accessToken: widget.accessToken,
              fileName: item.displayName,
              bytes: item.editedBytes!,
            );
            replacementEvidences.add(uploaded);
          } else if (item.remote != null &&
              item.remote!.fileUrl != null &&
              item.remote!.fileUrl!.isNotEmpty) {
            replacementEvidences.add(item.remote!);
          }
        }
      }

      final updated = await widget.repository.updateReport(
        accessToken: widget.accessToken,
        id: widget.detail.rawId,
        description: description,
        categoryId: _categoryId,
        regionCode: _regionCode,
        evidences: replacementEvidences,
      );
      if (mounted) Navigator.of(context).pop(updated);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorMessage = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorMessage = 'Không thể cập nhật báo cáo.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tipBg = isDark ? const Color(0xFF0C2D48) : const Color(0xFFE0F2FE);
    final tipFg = isDark ? AppTheme.shieldBlue : const Color(0xFF0369A1);

    return PopScope<Object?>(
      canPop: !_saving && !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestExit();
      },
      child: _buildScaffold(colors, tipBg, tipFg),
    );
  }

  Widget _buildScaffold(ColorScheme colors, Color tipBg, Color tipFg) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Đóng',
          onPressed: _saving ? null : _requestExit,
          icon: const Icon(Icons.close),
        ),
        title: const Text(
          'Chỉnh sửa báo cáo',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(top: BorderSide(color: colors.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _saving ? null : _requestExit,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      side: BorderSide(color: colors.outlineVariant),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Hủy',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _saving ? null : _submit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _saving
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.onPrimary,
                            ),
                          )
                        : const Text(
                            'Lưu thay đổi',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: colors.outlineVariant),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Bạn có thể sửa thông tin trước khi kiểm duyệt viên bắt đầu xử lý. Đối tượng bị báo cáo được giữ nguyên.',
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _buildInfoSection(colors),
                  const SizedBox(height: 14),
                  _buildEvidenceSection(colors, tipBg, tipFg),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.errorContainer.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: colors.error.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 18,
                            color: colors.error,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: colors.error,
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
          ),
        ),
      ),
    );
  }

  Widget _buildInfoSection(ColorScheme colors) {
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
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.edit_note_rounded,
                  size: 19,
                  color: colors.primary,
                ),
              ),
              const SizedBox(width: 10),
              const Text(
                'Thông tin báo cáo',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _descriptionController,
            onChanged: (_) => setState(() {}),
            enabled: !_saving,
            maxLines: 4,
            maxLength: 2000,
            decoration: InputDecoration(
              labelText: 'Mô tả hành vi *',
              alignLabelWithHint: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          if (widget.categories.isNotEmpty) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              initialValue: widget.categories.any((c) => c.id == _categoryId)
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
                    child: Text(category.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (val) => setState(() => _categoryId = val),
            ),
          ],
          if (widget.regions.isNotEmpty) ...[
            const SizedBox(height: 14),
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
                    child: Text(region.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (val) => setState(() => _regionCode = val),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEvidenceSection(ColorScheme colors, Color tipBg, Color tipFg) {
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
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.shield_outlined,
                  size: 18,
                  color: colors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Minh chứng đính kèm',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${_evidences.length}/$_maxEvidences tệp',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: _saving ? null : _pickFiles,
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 17),
                label: const Text(
                  'Thêm tệp',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ReportNotice(
            icon: Icons.info_outline,
            color: colors.onSurfaceVariant,
            content: const TextSpan(
              text:
                  'PNG, JPG hoặc PDF · Tối đa $_maxEvidences tệp, 5 MB mỗi tệp',
            ),
          ),
          const SizedBox(height: 8),
          ReportNotice.privacy(
            color: tipFg,
            background: tipBg,
            onLearnMore: () => showReportPrivacyNotice(context),
          ),
          const SizedBox(height: 12),
          if (_evidences.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.secondaryContainer.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Text(
                'Chưa có tệp minh chứng nào. Bạn có thể giữ trống hoặc thêm ảnh/PDF mới.',
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
            )
          else
            for (var i = 0; i < _evidences.length; i++) ...[
              _buildEvidenceItemTile(
                context,
                _evidences[i],
                i,
                colors,
                tipBg,
                tipFg,
              ),
              if (i < _evidences.length - 1) const SizedBox(height: 8),
            ],
        ],
      ),
    );
  }

  Widget _buildEvidenceItemTile(
    BuildContext context,
    _EditableEvidence item,
    int index,
    ColorScheme colors,
    Color tipBg,
    Color tipFg,
  ) {
    final isLoading = _loadingIndex == index;
    final remoteUrl = item.remote?.fileUrl;
    final bytes = item.editedBytes;
    final ImageProvider? preview = !item.isImage
        ? null
        : bytes != null
        ? MemoryImage(bytes)
        : remoteUrl != null && remoteUrl.isNotEmpty
        ? NetworkImage(remoteUrl)
        : null;
    final borderRadius = BorderRadius.circular(12);

    return Material(
      color: colors.secondaryContainer.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: borderRadius,
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: preview == null
            ? null
            : () => showReportEvidencePreviewDialog(
                context,
                name: item.displayName,
                image: preview,
              ),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 46,
                      height: 46,
                      color: colors.surface,
                      child: !item.isImage
                          ? Icon(
                              Icons.picture_as_pdf_outlined,
                              color: colors.primary,
                            )
                          : item.editedBytes != null
                          ? Image.memory(
                              item.editedBytes!,
                              cacheWidth: 138,
                              fit: BoxFit.cover,
                            )
                          : remoteUrl != null
                          ? Image.network(
                              remoteUrl,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Icon(
                                Icons.image_outlined,
                                color: colors.onSurfaceVariant,
                              ),
                            )
                          : Icon(
                              Icons.image_outlined,
                              color: colors.onSurfaceVariant,
                            ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: item.isRedacted
                                    ? tipBg
                                    : colors.secondaryContainer,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                item.isRedacted
                                    ? 'Đã che thông tin'
                                    : item.isLocal
                                    ? 'Mới thêm'
                                    : 'Hiện có',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: item.isRedacted
                                      ? tipFg
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Xóa minh chứng',
                    onPressed: _saving ? null : () => _removeEvidence(index),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 20,
                      color: colors.error,
                    ),
                  ),
                ],
              ),
              if (item.isImage) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: (_saving || isLoading)
                      ? null
                      : () => _redactEvidence(index),
                  icon: isLoading
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.visibility_off_outlined, size: 16),
                  label: Text(
                    isLoading
                        ? 'Đang tải ảnh...'
                        : item.isRedacted
                        ? 'Sửa vùng đã che (${item.masks.length})'
                        : 'Che thông tin nhạy cảm',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(38),
                    side: BorderSide(color: colors.outlineVariant),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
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
