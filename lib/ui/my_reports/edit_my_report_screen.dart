import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../auth/session_expired_dialog.dart';
import '../report/report_notice.dart';
import '../report/report_evidence_tile.dart';
import '../report/report_privacy_dialog.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/api_exception.dart';
import '../../data/models/my_report_models.dart';
import '../../data/repositories/my_reports_repository.dart';
import '../report/evidence_image_editor.dart';
import 'my_report_evidence_file.dart';
import 'my_report_audio_evidence.dart';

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
    this.usesOriginal = false,
  });

  final MyReportEvidence? remote;
  final String? fileName;
  final Uint8List? originalBytes;
  final Uint8List? editedBytes;
  final List<Rect> masks;
  final bool isImage;
  final bool usesOriginal;

  bool get restoresOriginal => usesOriginal && masks.isEmpty;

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
  late bool _keepAudio = widget.detail.showAudioEvidence;
  bool get _audioChanged => _keepAudio != widget.detail.showAudioEvidence;
  bool get _needsImage =>
      widget.detail.hasAudioEvidence &&
      !_keepAudio &&
      !_evidences.any((item) => item.isImage);
  int? _categoryId;
  String? _regionCode;
  bool get _evidenceChanged =>
      _evidences.length != widget.detail.evidences.length ||
      _evidences.asMap().entries.any(
        (entry) =>
            entry.value.isLocal ||
            !identical(entry.value.remote, widget.detail.evidences[entry.key]),
      );
  bool _saving = false;
  bool _confirmingExit = false;
  bool _showingSessionExpired = false;
  int? _loadingIndex;
  String? _errorMessage;

  String get _currentAccessToken {
    final active = context.read<AuthState?>()?.session?.accessToken;
    if (active != null && active.isNotEmpty) return active;
    return widget.accessToken;
  }

  Future<bool> _handleSessionExpired(String expiredToken) async {
    if (!mounted || _showingSessionExpired) return false;
    _showingSessionExpired = true;
    try {
      final loggedIn = await showSessionExpiredDialog(
        context,
        expiredToken: expiredToken,
      );
      if (mounted && loggedIn) {
        setState(() => _errorMessage = null);
      }
      return loggedIn;
    } finally {
      _showingSessionExpired = false;
    }
  }

  bool get _hasUnsavedChanges =>
      _audioChanged ||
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
      withData: false,
      withReadStream: true,
    );
    if (!mounted || _saving || result == null || result.files.isEmpty) return;

    final outcome = await readAcceptedEvidenceFiles(
      result.files,
      existingCount: _evidences.length,
    );
    if (!mounted || _saving) return;

    for (final accepted in outcome.accepted) {
      if (_evidences.length >= _maxEvidences) break;
      final isImage = !accepted.fileName.toLowerCase().endsWith('.pdf');
      _evidences.add(
        _EditableEvidence(
          fileName: accepted.fileName,
          originalBytes: accepted.bytes,
          editedBytes: accepted.bytes,
          isImage: isImage,
        ),
      );
    }

    setState(() {
      _errorMessage = outcome.rejectReason;
    });
  }

  Future<({Uint8List bytes, String readUrl})> _loadRemoteEvidence(
    MyReportEvidence evidence,
  ) => widget.repository.loadEvidence(
    accessToken: _currentAccessToken,
    reportId: widget.detail.rawId,
    evidence: evidence,
  );

  Future<void> _previewEvidence(_EditableEvidence item) async {
    if (_saving || _loadingIndex != null) return;
    final token = _currentAccessToken;
    setState(() => _loadingIndex = _evidences.indexOf(item));
    try {
      final localBytes = item.editedBytes;
      final remote = localBytes == null
          ? await _loadRemoteEvidence(item.remote!)
          : null;
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!item.isImage) {
        if (remote != null) {
          await openMyReportEvidenceFile(remote.readUrl);
        } else {
          await FilePicker.saveFile(
            fileName: item.displayName,
            bytes: localBytes,
          );
        }
        return;
      }
      showReportEvidencePreviewDialog(
        context,
        name: item.displayName,
        image: MemoryImage(localBytes ?? remote!.bytes),
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = error.message);
      if (error.statusCode == 401) await _handleSessionExpired(token);
    } on Exception {
      if (mounted) {
        setState(() => _errorMessage = 'Không thể mở tệp minh chứng.');
      }
    } finally {
      if (mounted) setState(() => _loadingIndex = null);
    }
  }

  Future<void> _redactEvidence(int index) async {
    if (_saving || _loadingIndex != null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final item = _evidences[index];
    if (!item.isImage) return;

    var originalBytes = item.originalBytes;
    if (originalBytes == null) {
      final token = _currentAccessToken;
      setState(() {
        _loadingIndex = index;
        _errorMessage = null;
      });
      try {
        originalBytes = (await _loadRemoteEvidence(item.remote!)).bytes;
      } on ApiException catch (error) {
        if (!mounted) return;
        setState(() {
          _loadingIndex = null;
          _errorMessage = error.message;
        });
        if (error.statusCode == 401) await _handleSessionExpired(token);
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
          startsWithOriginal: item.usesOriginal,
          loadOriginal:
              widget.detail.isEditable &&
                  item.remote?.canRestoreOriginal == true &&
                  item.remote?.fileUrl != null &&
                  item.remote?.id != null
              ? () async => (await widget.repository.loadEvidence(
                  accessToken: _currentAccessToken,
                  reportId: widget.detail.rawId,
                  evidence: item.remote!,
                  original: true,
                )).bytes
              : null,
        ),
      ),
    );
    if (!mounted || edit == null) return;
    if (!(edit.usesOriginal && edit.masks.isEmpty) &&
        edit.bytes.length > _maxFileBytes) {
      setState(() => _errorMessage = 'Ảnh sau khi che vượt quá 5 MB.');
      return;
    }

    // The draft name may still end in .png after removing its masks.
    final isJpeg =
        edit.bytes.length >= 2 &&
        edit.bytes[0] == 0xff &&
        edit.bytes[1] == 0xd8;
    final extension = isJpeg ? 'jpg' : 'png';
    final stem = item.displayName.replaceFirst(RegExp(r'\.[^.]+$'), '');
    final updatedName = '$stem.$extension';

    setState(() {
      _evidences[index] = _EditableEvidence(
        remote: item.remote,
        fileName: updatedName,
        originalBytes: edit.sourceBytes,
        editedBytes: edit.bytes,
        usesOriginal: edit.usesOriginal,
        masks: edit.masks,
        isImage: true,
      );
      _errorMessage = null;
    });
  }

  void _removeEvidence(int index) {
    if (_saving || _loadingIndex != null) return;
    setState(() {
      _evidences.removeAt(index);
      _errorMessage = null;
    });
  }

  Future<void> _submit() async {
    if (_saving || _loadingIndex != null || _needsImage) return;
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
      (item) =>
          !item.restoresOriginal &&
          (item.editedBytes?.length ?? 0) > _maxFileBytes,
    )) {
      setState(() => _errorMessage = 'Mỗi tệp minh chứng tối đa 5 MB.');
      return;
    }
    if (_evidences.length > _maxEvidences) {
      setState(() => _errorMessage = 'Tối đa $_maxEvidences bằng chứng.');
      return;
    }

    final token = _currentAccessToken;
    setState(() {
      _saving = true;
      _errorMessage = null;
    });

    try {
      List<MyReportEvidence>? replacementEvidences;
      if (_evidenceChanged) {
        replacementEvidences = [];
        for (final item in _evidences) {
          if (item.restoresOriginal) {
            replacementEvidences.add(
              MyReportEvidence.restoreOriginal(
                item.remote!.id!,
                item.remote!.fileUrl!,
              ),
            );
          } else if (item.isLocal) {
            final uploaded = await widget.repository.uploadEvidenceBytes(
              evidenceId: item.remote?.id,
              accessToken: token,
              fileName: item.displayName,
              bytes: item.editedBytes!,
            );
            replacementEvidences.add(uploaded);
          } else {
            final remote = item.remote;
            if (remote == null || (remote.fileUrl?.isEmpty ?? true)) {
              throw ApiException(
                '${item.displayName} không có liên kết lưu hợp lệ. '
                'Vui lòng chọn lại tệp này.',
              );
            }
            replacementEvidences.add(remote);
          }
        }
      }

      final updated = await widget.repository.updateReport(
        accessToken: token,
        id: widget.detail.rawId,
        description: description,
        categoryId: _categoryId == widget.detail.categoryId
            ? null
            : _categoryId,
        regionCode: _regionCode == widget.detail.regionCode
            ? null
            : _regionCode,
        evidences: replacementEvidences,
        detachAudioRecording: _audioChanged ? !_keepAudio : null,
      );
      if (mounted) Navigator.of(context).pop(updated);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorMessage = error.message;
      });
      if (error.statusCode == 401) await _handleSessionExpired(token);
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
                    onPressed: _saving || _needsImage ? null : _submit,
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
            _FramedPickerField(
              label: 'Danh mục thủ đoạn',
              valueText: _categoryLabel(_categoryId),
              enabled: !_saving,
              onTap: _pickCategory,
            ),
          ],
          if (widget.regions.isNotEmpty) ...[
            const SizedBox(height: 14),
            _FramedPickerField(
              label: 'Tỉnh/thành xảy ra sự việc',
              valueText: _regionLabel(_regionCode),
              enabled: !_saving,
              onTap: _pickRegion,
            ),
          ],
        ],
      ),
    );
  }

  String _categoryLabel(int? categoryId) {
    if (categoryId == null) return 'Chưa phân loại';
    for (final category in widget.categories) {
      if (category.id == categoryId) return category.name;
    }
    if (categoryId == widget.detail.categoryId) {
      return widget.detail.category;
    }
    return 'Chưa phân loại';
  }

  String _regionLabel(String? regionCode) {
    if (regionCode == null || regionCode.isEmpty) return 'Chưa cung cấp';
    for (final region in widget.regions) {
      if (region.code == regionCode) return region.name;
    }
    return regionCode;
  }

  Future<void> _pickCategory() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final options = <(int?, String)>[
      if (widget.detail.categoryId == null) (null, 'Chưa phân loại'),
      if (widget.detail.categoryId != null &&
          !widget.categories.any((c) => c.id == widget.detail.categoryId))
        (widget.detail.categoryId, '${widget.detail.category} (hiện tại)'),
      for (final category in widget.categories) (category.id, category.name),
    ];
    final picked = await _showFramedPickerSheet<int?>(
      title: 'Chọn danh mục thủ đoạn',
      options: options,
      selectedValue: _categoryId,
      initialValue: widget.detail.categoryId,
    );
    if (picked == null || !mounted) return;
    setState(() => _categoryId = picked.value);
  }

  Future<void> _pickRegion() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final options = <(String?, String)>[
      (null, 'Chưa cung cấp'),
      for (final region in widget.regions) (region.code, region.name),
    ];
    final picked = await _showFramedPickerSheet<String?>(
      title: 'Chọn tỉnh/thành xảy ra sự việc',
      options: options,
      selectedValue: _regionCode,
      initialValue: widget.detail.regionCode,
    );
    if (picked == null || !mounted) return;
    setState(() => _regionCode = picked.value);
  }

  Future<({T value})?> _showFramedPickerSheet<T>({
    required String title,
    required List<(T, String)> options,
    required T selectedValue,
    required T initialValue,
  }) {
    return showModalBottomSheet<({T value})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final colors = Theme.of(sheetContext).colorScheme;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.68,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                  child: Text(
                    title,
                    style: Theme.of(sheetContext).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    itemCount: options.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final (value, label) = options[index];
                      final isSelected = value == selectedValue;
                      final isInitial = value == initialValue;
                      final isDark =
                          Theme.of(sheetContext).brightness == Brightness.dark;
                      final blueAccent = isDark
                          ? AppTheme.shieldBlue
                          : AppTheme.blue;
                      final blueTint = isDark
                          ? const Color(0xFF0C2D48)
                          : const Color(0xFFF0F9FF);

                      if (isInitial) {
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () =>
                                Navigator.of(sheetContext).pop((value: value)),
                            child: InputDecorator(
                              decoration: InputDecoration(
                                labelText: 'Đã chọn',
                                labelStyle: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: blueAccent,
                                ),
                                floatingLabelBehavior:
                                    FloatingLabelBehavior.always,
                                filled: true,
                                fillColor: isSelected
                                    ? blueTint
                                    : colors.surface,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 13,
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: blueAccent,
                                    width: isSelected ? 1.8 : 1.3,
                                  ),
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(color: blueAccent),
                                ),
                              ),
                              child: Text(
                                label,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: isSelected
                                      ? blueAccent
                                      : colors.onSurface,
                                ),
                              ),
                            ),
                          ),
                        );
                      }

                      return Material(
                        color: isSelected ? blueTint : colors.surface,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () =>
                              Navigator.of(sheetContext).pop((value: value)),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isSelected
                                    ? blueAccent
                                    : colors.outlineVariant,
                                width: isSelected ? 1.8 : 1,
                              ),
                            ),
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isSelected
                                    ? blueAccent
                                    : colors.onSurface,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAudioAttachment(ColorScheme colors) {
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        title: const Text(
          'Đính kèm bản ghi âm',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'Nếu bỏ đính kèm, bản ghi âm sẽ bị gỡ vĩnh viễn khỏi báo cáo sau khi kiểm duyệt viên hoàn tất duyệt.',
            style: TextStyle(
              fontSize: 13,
              height: 1.45,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
        value: _keepAudio,
        onChanged: _saving
            ? null
            : (value) => setState(() => _keepAudio = value),
      ),
    );
  }

  Widget _buildEvidenceSection(ColorScheme colors, Color tipBg, Color tipFg) {
    final total = _evidences.length + (_keepAudio ? 1 : 0);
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
          LayoutBuilder(
            builder: (context, constraints) {
              final stacked =
                  constraints.maxWidth <
                  100 + 16 * MediaQuery.textScalerOf(context).scale(16);
              final heading = Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.shield_outlined,
                      size: 18,
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Minh chứng đính kèm',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$total tệp đã đính kèm',
                          semanticsLabel: '$total tệp minh chứng',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: colors.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
              final addButton = FilledButton.tonalIcon(
                onPressed: _saving || _evidences.length >= _maxEvidences
                    ? null
                    : _pickFiles,
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text(
                  'Thêm tệp',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: colors.secondaryContainer,
                  foregroundColor: colors.primary,
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              );
              if (stacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [heading, const SizedBox(height: 12), addButton],
                );
              }
              return Row(
                children: [
                  Expanded(child: heading),
                  const SizedBox(width: 12),
                  addButton,
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          if (widget.detail.hasAudioEvidence) ...[
            _buildAudioAttachment(colors),
            const SizedBox(height: 12),
            if (_keepAudio) ...[
              MyReportAudioEvidence(
                reportId: widget.detail.rawId,
                accessToken: _currentAccessToken,
                embedded: true,
              ),
              const SizedBox(height: 16),
            ],
          ],
          ReportNotice(
            icon: Icons.info_outline,
            color: colors.onSurfaceVariant,
            content: const TextSpan(
              text:
                  'Tối đa $_maxEvidences tệp PNG, JPG hoặc PDF, 5 MB mỗi tệp.',
            ),
          ),
          const SizedBox(height: 8),
          ReportNotice.privacy(
            color: tipFg,
            background: tipBg,
            onLearnMore: _saving
                ? null
                : () => showReportPrivacyNotice(context),
          ),
          const SizedBox(height: 12),
          if (_needsImage) ...[
            ReportNotice(
              icon: Icons.info_outline,
              color: colors.error,
              content: const TextSpan(
                text:
                    'Thêm ít nhất một ảnh JPG hoặc PNG để lưu báo cáo khi bỏ đính kèm bản ghi âm.',
              ),
            ),
            const SizedBox(height: 12),
          ],
          if (_evidences.isEmpty && !_needsImage && !_keepAudio)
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
    final remoteUrl = item.remote?.readUrl;
    final borderRadius = BorderRadius.circular(12);
    final isEdited = item.isRedacted || (item.remote != null && item.isLocal);
    final tagLabel = isEdited
        ? 'Đã chỉnh sửa'
        : !item.isLocal
        ? 'Hiện có'
        : null;

    return Material(
      color: colors.secondaryContainer.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: borderRadius,
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _previewEvidence(item),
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
                              cacheWidth: 138,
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
                        if (tagLabel != null) ...[
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: isEdited
                                      ? tipBg
                                      : colors.secondaryContainer,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  tagLabel,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: isEdited
                                        ? tipFg
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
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
                    isLoading ? 'Đang tải ảnh...' : 'Chỉnh sửa thêm',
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

class _FramedPickerField extends StatelessWidget {
  const _FramedPickerField({
    required this.label,
    required this.valueText,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final String valueText;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: enabled ? onTap : null,
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          enabled: enabled,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: colors.outlineVariant),
          ),
          suffixIcon: Icon(
            Icons.keyboard_arrow_down_rounded,
            color: colors.onSurfaceVariant,
          ),
        ),
        child: Text(
          valueText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: enabled ? colors.onSurface : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Validates picked evidence metadata before reading contents into memory.
Future<
  ({List<({String fileName, Uint8List bytes})> accepted, String? rejectReason})
>
readAcceptedEvidenceFiles(
  List<PlatformFile> files, {
  required int existingCount,
  int maxEvidences = 5,
  int maxFileBytes = 5 * 1024 * 1024,
}) async {
  final accepted = <({String fileName, Uint8List bytes})>[];
  String? rejectReason;
  var totalCount = existingCount;

  for (final file in files) {
    if (totalCount >= maxEvidences) {
      rejectReason = 'Tối đa $maxEvidences bằng chứng.';
      break;
    }
    if (file.size <= 0 || file.size > maxFileBytes) {
      rejectReason = 'Chọn tệp PNG, JPG hoặc PDF không quá 5 MB.';
      continue;
    }

    final bytes = await _readPlatformFileBytes(
      file,
      maxFileBytes: maxFileBytes,
    );
    if (bytes == null || bytes.isEmpty || bytes.length > maxFileBytes) {
      rejectReason = 'Chọn tệp PNG, JPG hoặc PDF không quá 5 MB.';
      continue;
    }

    accepted.add((fileName: file.name, bytes: bytes));
    totalCount++;
  }

  return (accepted: accepted, rejectReason: rejectReason);
}

Future<Uint8List?> _readPlatformFileBytes(
  PlatformFile file, {
  required int maxFileBytes,
}) async {
  final cached = file.bytes;
  if (cached != null) return cached;

  final stream = file.readStream;
  if (stream == null) return null;

  final builder = BytesBuilder(copy: false);
  var total = 0;
  await for (final chunk in stream) {
    total += chunk.length;
    if (total > maxFileBytes) return null;
    builder.add(chunk);
  }
  return builder.takeBytes();
}
