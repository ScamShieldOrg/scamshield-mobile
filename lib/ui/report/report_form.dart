import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/auth_state.dart';
import '../../app/main_tab_controller.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/api_exception.dart';
import '../../data/services/report_location_service.dart';
import '../../data/services/report_service.dart';
import '../auth/session_expired_dialog.dart';
import '../my_reports/my_report_detail_screen.dart';
import '../shared/scamshield_navigation.dart';
import '../call_analysis/call_ai_analysis_card.dart';
import '../call_analysis/call_analysis_channel.dart';
import '../call_analysis/call_analysis_models.dart';
import '../call_analysis/call_audio_recording_card.dart';
import '../home/scam_check_validation.dart';
import 'evidence_image_editor.dart';
import 'evidence_image_redaction.dart';
import 'report_evidence_tile.dart';
import 'report_target_validation.dart';
import 'report_notice.dart';

typedef ReportCallEvidence = ({
  AnalyzedCallItem recording,
  CallAnalysisGateway gateway,
  Future<Uri> Function()? resolveAudioUri,
});

enum _ReportTarget {
  phone(
    'Số điện thoại / Hotline',
    'Nhập số điện thoại kẻ lừa đảo...',
    Icons.phone_outlined,
    TextInputType.phone,
  ),
  website(
    'Website / Link giả',
    'Nhập URL website giả mạo...',
    Icons.language,
    TextInputType.url,
  ),
  bank(
    'Tài khoản ngân hàng (STK)',
    'Nhập số tài khoản ngân hàng...',
    Icons.account_balance_outlined,
    TextInputType.number,
  );

  const _ReportTarget(this.label, this.hint, this.icon, this.keyboard);

  final String label;
  final String hint;
  final IconData icon;
  final TextInputType keyboard;
}

class ReportForm extends StatefulWidget {
  const ReportForm({
    super.key,
    required this.accessToken,
    this.initialTarget,
    this.initialValue,
    this.initialDescription,
    this.initialPhoneNumber,
    this.loadCallEvidence,
    this.onShowPrivacyNotice,
    this.pinSubmit = false,
    this.onBusyChanged,
    this.embeddedInShell = false,
  });

  final String accessToken;
  final ReportTargetType? initialTarget;
  final String? initialValue;
  final String? initialDescription;
  final String? initialPhoneNumber;
  final Future<ReportCallEvidence> Function(String accessToken)?
  loadCallEvidence;
  final VoidCallback? onShowPrivacyNotice;
  final bool pinSubmit;
  final ValueChanged<bool>? onBusyChanged;
  final bool embeddedInShell;

  @override
  ReportFormState createState() => ReportFormState();
}

class ReportFormState extends State<ReportForm>
    with AutomaticKeepAliveClientMixin<ReportForm> {
  late final ReportService _service;
  final _identifier = TextEditingController();
  final _identifierFocus = FocusNode();
  bool _identifierTouched = false;
  Timer? _identifierDebounce;
  bool _attemptedSubmit = false;
  final _description = TextEditingController();
  final _files =
      <
        ({ReportEvidence original, ReportEvidence evidence, List<Rect> masks})
      >[];
  List<ReportOption> _regions = [];
  List<ReportOption> _categories = const [];
  bool _loadingRegions = false;
  bool _didAutoLocateRegion = false;
  bool _locatingRegion = false;
  bool _regionSelectedManually = false;
  int _regionSelectionVersion = 0;
  String? _regionsError;
  bool _loadingCategories = false;
  String? _categoriesError;
  int _categoryRequest = 0;
  String? _region;
  String? _category;
  bool _busy = false;
  _ReportTarget? _target;
  bool _confirmed = false;
  bool _loadingCallEvidence = false;
  bool _keepAudio = true;
  bool _submitted = false;
  String? _callEvidenceError;
  ReportCallEvidence? _callEvidence;

  @override
  bool get wantKeepAlive => true;

  static final _recordingUuid = RegExp(
    r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  bool get hasDraft =>
      _identifier.text.isNotEmpty ||
      _description.text.isNotEmpty ||
      _files.isNotEmpty ||
      _target != null ||
      _regionSelectedManually ||
      _category != null ||
      _confirmed;

  @override
  void initState() {
    super.initState();
    _service = ReportService(
      resolveToken: context.read<AuthState?>()?.resolveAccessToken,
    );
    final initialTarget = widget.initialTarget;
    final prefillPhone = widget.initialPhoneNumber?.trim() ?? '';
    if (initialTarget != null) {
      _target = _ReportTarget.values.byName(initialTarget.name);
      final value = widget.initialValue ?? '';
      _identifier.text = initialTarget == ReportTargetType.phone
          ? formatReportPhoneInput(value)
          : value;
    } else if (prefillPhone.isNotEmpty) {
      _target = _ReportTarget.phone;
      _identifier.text = formatReportPhoneInput(prefillPhone);
    }
    _description.text = widget.initialDescription ?? '';
    _identifierFocus.addListener(() {
      if (!_identifierFocus.hasFocus && _target != _ReportTarget.phone) {
        setState(() => _identifierTouched = true);
      }
    });
    _loadRegions();
    _loadCategories();
    _loadCallEvidence();
  }

  Future<void> _loadCallEvidence() async {
    final load = widget.loadCallEvidence;
    if (load == null || _loadingCallEvidence || _busy) return;
    setState(() {
      _loadingCallEvidence = true;
      _callEvidenceError = null;
    });
    try {
      final result = await load(widget.accessToken);
      if (!mounted || _submitted) return;
      setState(() => _callEvidence = result);
    } on ApiException catch (error) {
      if (mounted) setState(() => _callEvidenceError = error.message);
    } on Exception {
      if (mounted) {
        setState(
          () => _callEvidenceError = 'Không thể tải minh chứng cuộc gọi.',
        );
      }
    } finally {
      if (mounted) setState(() => _loadingCallEvidence = false);
    }
  }

  @override
  void didUpdateWidget(covariant ReportForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accessToken != widget.accessToken) _loadCategories();
  }

  bool _showingSessionExpired = false;

  Future<void> _handleSessionExpired(String token) async {
    if (!mounted || _showingSessionExpired) return;
    _showingSessionExpired = true;
    try {
      final route = ModalRoute.of(context);
      final loggedIn = await showSessionExpiredDialog(
        context,
        expiredToken: token,
      );
      if (mounted && !loggedIn && route?.isCurrent == true) {
        if (widget.embeddedInShell) {
          context.read<MainTabController?>()?.selectTab(ScamShieldTab.check);
        } else {
          Navigator.of(context).pop();
        }
      }
    } finally {
      _showingSessionExpired = false;
    }
  }

  Future<void> refreshCategories() => _loadCategories();

  Future<void> _loadCategories() async {
    final token = widget.accessToken;
    final request = ++_categoryRequest;
    setState(() {
      _category = null;
      _categories = const [];
      _categoriesError = null;
      _loadingCategories = true;
    });

    try {
      final categories = await _service.categories(token);
      if (!mounted || request != _categoryRequest) return;
      setState(() {
        _categories = categories;
        _loadingCategories = false;
        if (categories.isEmpty) {
          _categoriesError = 'Chưa có danh mục thủ đoạn.';
        }
      });
    } on ApiException catch (error) {
      if (!mounted || request != _categoryRequest) return;
      setState(() {
        _loadingCategories = false;
        _categoriesError = error.message;
      });
      if (error.statusCode == 401) await _handleSessionExpired(token);
    } on Exception {
      if (!mounted || request != _categoryRequest) return;
      setState(() {
        _loadingCategories = false;
        _categoriesError = 'Không tải được danh mục thủ đoạn.';
      });
    }
  }

  Future<void> _loadRegions() async {
    if (_loadingRegions) return;
    setState(() => _loadingRegions = true);
    try {
      final regions = await _service.regions();
      if (mounted) {
        setState(() {
          _regions = regions;
          _regionsError = regions.isEmpty
              ? 'Máy chủ chưa trả về danh sách tỉnh/thành.'
              : null;
        });
      }
    } on Exception {
      if (mounted) {
        setState(() {
          _regionsError = 'Không tải được danh sách tỉnh/thành.';
        });
      }
    } finally {
      if (mounted) setState(() => _loadingRegions = false);
    }
    if (mounted && !_didAutoLocateRegion && _regions.isNotEmpty) {
      _didAutoLocateRegion = true;
      unawaited(_fillRegionFromLocation());
    }
  }

  Future<void> _fillRegionFromLocation() async {
    if (_region != null || _locatingRegion || _busy) return;
    final version = _regionSelectionVersion;
    setState(() => _locatingRegion = true);
    try {
      final province = await locateReportProvince();
      if (!mounted ||
          version != _regionSelectionVersion ||
          _busy ||
          province == null) {
        return;
      }
      final key = _provinceKey(province);
      final region = _regions
          .where((option) => _provinceKey(option.name) == key)
          .firstOrNull;
      if (region != null) setState(() => _region = region.code);
    } on Exception {
      // Keep manual selection available if location cannot be resolved.
    } finally {
      if (mounted) setState(() => _locatingRegion = false);
    }
  }

  @override
  void dispose() {
    _identifierDebounce?.cancel();
    _identifier.dispose();
    _identifierFocus.dispose();
    _description.dispose();
    super.dispose();
  }

  void _message(String message, {bool success = false}) {
    final displayMessage = message.replaceAllMapped(
      RegExp(r'#?\bRPT-0*([0-9]+)\b', caseSensitive: false),
      (match) => match[1]!,
    );
    final theme = Theme.of(context);
    final verified = AppTheme.verifiedColors(theme.brightness);
    final background = success
        ? verified.background
        : theme.colorScheme.errorContainer;
    final foreground = success
        ? verified.foreground
        : theme.colorScheme.onErrorContainer;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          backgroundColor: background,
          content: Row(
            children: [
              Icon(
                success ? Icons.check_circle_outline : Icons.error_outline,
                color: foreground,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  displayMessage,
                  style: TextStyle(color: foreground),
                ),
              ),
            ],
          ),
        ),
      );
  }

  final _targetStepKey = GlobalKey();
  bool _showTargetError = false;

  void _guideToTarget() {
    setState(() => _showTargetError = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final stepContext = _targetStepKey.currentContext;
      if (stepContext == null || _target != null) return;
      Scrollable.ensureVisible(
        stepContext,
        duration: const Duration(milliseconds: 350),
        alignment: 0.08,
        curve: Curves.easeOut,
      );
    });
  }

  Widget _requireTarget(Widget input) {
    if (_target != null) return input;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _guideToTarget,
      child: ExcludeFocus(child: AbsorbPointer(child: input)),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    final token = widget.accessToken;
    setState(() => _busy = true);
    widget.onBusyChanged?.call(true);
    try {
      await action();
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.statusCode == 401) {
        await _handleSessionExpired(token);
      } else {
        _message(error.message);
      }
    } on FormatException catch (error) {
      if (mounted) _message(error.message);
    } on PlatformException catch (error) {
      if (mounted) _message(error.message ?? 'Không thể đọc tệp minh chứng.');
    } on Exception {
      if (mounted) {
        _message(
          'Không thể hoàn thành yêu cầu. Vui lòng kiểm tra kết nối hoặc thử lại.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusyChanged?.call(_submitted);
      }
    }
  }

  Future<void> _selectRegion() async {
    var query = '';
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final matches = _regions
              .where(
                (option) =>
                    ' ${_regionSearchKey(option.name)}'.contains(' $query'),
              )
              .toList();
          final colors = Theme.of(context).colorScheme;
          return Dialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 16,
            ),
            constraints: const BoxConstraints(maxWidth: 390, maxHeight: 400),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.location_on_outlined,
                        color: colors.primary,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Chọn tỉnh/thành',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton.filledTonal(
                        tooltip: 'Đóng',
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    decoration: InputDecoration(
                      hintText: 'Tìm tỉnh/thành',
                      prefixIcon: const Icon(Icons.search),
                      filled: true,
                      fillColor: colors.secondaryContainer,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (value) => setDialogState(
                      () => query = _regionSearchKey(value.trim()),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: matches.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 18),
                            child: Text(
                              'Không tìm thấy tỉnh/thành.',
                              textAlign: TextAlign.center,
                            ),
                          )
                        : ListView.builder(
                            primary: false,
                            shrinkWrap: true,
                            itemCount: matches.length,
                            itemBuilder: (context, index) {
                              final option = matches[index];
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                selectedTileColor: colors.secondaryContainer,
                                title: Text(option.name),
                                selected: option.code == _region,
                                trailing: option.code == _region
                                    ? const Icon(Icons.check_circle_outline)
                                    : null,
                                onTap: () =>
                                    Navigator.pop(dialogContext, option.code),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted && selected != null) {
      setState(() {
        _region = selected;
        _regionSelectedManually = true;
        _regionSelectionVersion++;
      });
    }
  }

  Future<void> _pickEvidence() => _run(() async {
    final file = await const MethodChannel(
      'scamshield/report_evidence',
    ).invokeMapMethod<String, Object>('pick');
    if (!mounted || file == null) return;
    final name = file['name'] as String;
    final bytes = file['bytes'] as Uint8List;
    if (bytes.isEmpty ||
        bytes.length > maxReportEvidenceBytes ||
        !RegExp(r'\.(png|jpe?g|pdf)$', caseSensitive: false).hasMatch(name)) {
      _message('Chọn tệp PNG, JPG hoặc PDF không quá 5 MB.');
      return;
    }
    final evidence = (name: name, bytes: bytes);
    setState(
      () =>
          _files.add((original: evidence, evidence: evidence, masks: const [])),
    );
  });

  Future<void> _editEvidence(int index) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final file = _files[index];
    final edit = await Navigator.of(context).push<EvidenceImageEdit>(
      MaterialPageRoute(
        builder: (_) => EvidenceImageEditor(
          name: file.original.name,
          bytes: file.original.bytes,
          initialMasks: file.masks,
        ),
      ),
    );
    if (!mounted || edit == null) return;
    final name = edit.masks.isEmpty
        ? file.original.name
        : file.original.name.replaceFirst(RegExp(r'\.[^.]+$'), '.png');
    setState(
      () => _files[index] = (
        original: file.original,
        evidence: (name: name, bytes: edit.bytes),
        masks: edit.masks,
      ),
    );
  }

  Future<void> _submit() async {
    if (_busy || _submitted) return;
    final audio = _callEvidence;
    final audioId =
        _keepAudio &&
            audio?.resolveAudioUri != null &&
            _recordingUuid.hasMatch(audio!.recording.serverRecordingId)
        ? audio.recording.serverRecordingId
        : null;
    if (_files.isEmpty && audioId == null) {
      _message('Hãy đính kèm ít nhất một ảnh hoặc bản ghi âm.');
      return;
    }
    final token = widget.accessToken;
    final target = _target;
    final region = _region;
    final category = _category;
    final identifier = _identifier.text.trim();
    final description = _description.text.trim();
    if (!_validateIdentifierBeforeSubmit()) return;
    if (target == null ||
        region == null ||
        category == null ||
        identifier.isEmpty ||
        description.isEmpty ||
        !_confirmed) {
      _message('Vui lòng điền đủ thông tin và xác nhận báo cáo.');
      return;
    }
    await _run(() async {
      final report = await _service.submit(
        token,
        {
          'threatType': switch (target) {
            _ReportTarget.phone => 'PHONE',
            _ReportTarget.website => 'URL',
            _ReportTarget.bank => 'BANK_ACCOUNT',
          },
          'targetIdentifier': target == _ReportTarget.phone
              ? normalizeScamCheckPhone(identifier)
              : identifier,
          'regionCode': region,
          'category': category,
          'description': description,
          'isConfirmed': true,
          'audioRecordingId': ?audioId,
        },
        [for (final file in _files) file.evidence],
        originalImages: {
          for (final (index, file) in _files.indexed)
            if (file.masks.isNotEmpty) index: file.original,
        },
      );
      if (!mounted) return;
      _identifier.clear();
      _description.clear();
      setState(() {
        _submitted = !widget.embeddedInShell;
        _files.clear();
        _callEvidence = null;
        _callEvidenceError = null;
        _identifierTouched = false;
        _identifierDebounce = null;
        _attemptedSubmit = false;
        _target = null;
        _confirmed = false;
        _region = null;
        _regionSelectedManually = false;
        _category = null;
      });
      _message(
        'Đã gửi báo cáo ${report.code}. Vui lòng theo dõi kết quả kiểm duyệt.',
        success: true,
      );
      final detailRoute = MaterialPageRoute<void>(
        builder: (_) =>
            MyReportDetailScreen(reportId: report.id, accessToken: token),
      );
      final navigator = Navigator.of(context);
      if (widget.embeddedInShell) {
        navigator.push(detailRoute);
      } else {
        navigator.pushReplacement(detailRoute);
      }
    });
  }

  void submit() => _submitPressed();

  Widget buildSubmitButton() => FilledButton.icon(
    onPressed: _busy || _submitted ? null : _submitPressed,
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
    icon: const Icon(Icons.send_outlined),
    label: Text(_busy ? 'Đang gửi báo cáo…' : 'Gửi báo cáo'),
  );

  String? get _identifierWarning => reportTargetTypeWarning(
    _target == null ? null : ReportTargetType.values.byName(_target!.name),
    _identifier.text,
  );

  bool _validateIdentifierBeforeSubmit() {
    _identifierDebounce?.cancel();
    setState(() => _attemptedSubmit = true);
    return _identifierError == null;
  }

  String? get _identifierError {
    if (_target == _ReportTarget.phone &&
        (_identifierDebounce?.isActive ?? false)) {
      return null;
    }
    if (_target == null) return null;
    if (_attemptedSubmit && _identifier.text.trim().isEmpty) {
      return 'Vui lòng nhập số điện thoại, URL hoặc tài khoản cần báo cáo.';
    }
    return _identifierTouched ||
            _attemptedSubmit ||
            (_target == _ReportTarget.phone && _identifierDebounce != null)
        ? _identifierWarning
        : null;
  }

  void _submitPressed() {
    if (_target == null) {
      _guideToTarget();
      return;
    }
    _submit();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    final fieldFill = colors.brightness == Brightness.dark
        ? colors.surfaceContainerHigh
        : const Color(0xFFF5F7FD);
    final panelFill = colors.brightness == Brightness.dark
        ? colors.secondaryContainer
        : const Color(0xFFE9F2FF);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: AppTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: panelFill,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 15,
                    backgroundColor: Color(0xFF174E8A),
                    foregroundColor: Colors.white,
                    child: Icon(Icons.assignment_outlined, size: 17),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Biểu Mẫu Tiếp Nhận Báo Cáo',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KeyedSubtree(
                  key: _targetStepKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _StepTitle(1, 'Loại đối tượng báo cáo *'),
                      if (_target == null && _showTargetError)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            'Vui lòng chọn loại đối tượng báo cáo.',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.error),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                RadioGroup<_ReportTarget>(
                  groupValue: _target,
                  onChanged: (value) => setState(() {
                    _target = value;
                    _showTargetError = false;
                  }),
                  child: Column(
                    children: [
                      for (final target in _ReportTarget.values)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: RadioListTile<_ReportTarget>(
                            value: target,
                            enabled: !_busy,
                            title: Text(target.label, style: _labelStyle),
                            controlAffinity: ListTileControlAffinity.leading,
                            secondary: Icon(
                              target.icon,
                              size: 16,
                              color: colors.primary,
                            ),
                            subtitle: Text(
                              switch (target) {
                                _ReportTarget.phone => 'Cuộc gọi, SMS đe dọa',
                                _ReportTarget.website =>
                                  'Trang mạo danh, phishing',
                                _ReportTarget.bank => 'STK thụ hưởng nhận tiền',
                              },
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            visualDensity: VisualDensity.compact,
                            contentPadding: const EdgeInsetsDirectional.only(
                              end: 14,
                            ),
                            activeColor: AppTheme.blue,
                            tileColor: target == _target
                                ? panelFill
                                : fieldFill,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                              side: BorderSide(
                                color: target == _target
                                    ? AppTheme.blue
                                    : AppTheme.border,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 24),
                const _StepTitle(2, 'Thông tin & Bằng chứng'),
                const SizedBox(height: 12),
                const _RequiredLabel('Đối tượng bị báo cáo'),
                _requireTarget(
                  TextFormField(
                    controller: _identifier,
                    enabled: _target != null,
                    inputFormatters: _target == _ReportTarget.phone
                        ? [reportPhoneInputFormatter]
                        : null,
                    focusNode: _identifierFocus,
                    onChanged: (_) {
                      _identifierDebounce?.cancel();
                      if (_target == _ReportTarget.phone) {
                        setState(() {
                          _identifierDebounce = Timer(
                            const Duration(seconds: 1),
                            () {
                              if (mounted) setState(() {});
                            },
                          );
                        });
                        return;
                      }
                      if (_identifierTouched || _attemptedSubmit) {
                        setState(() {});
                      }
                    },
                    readOnly: _busy,
                    keyboardType: _target?.keyboard,
                    textAlignVertical: TextAlignVertical.center,
                    decoration: _decoration(
                      context,
                      hintMaxLines: 1,
                      hint: _target?.hint ?? 'Nhập đối tượng bị báo cáo',
                      icon: _target?.icon ?? Icons.shield_outlined,
                    ).copyWith(errorText: _identifierError, errorMaxLines: 4),
                  ),
                ),
                const SizedBox(height: 12),
                const _RequiredLabel('Tỉnh/thành của bạn'),
                if (_loadingRegions) const LinearProgressIndicator(),
                _requireTarget(
                  TextFormField(
                    key: ValueKey(('region', _region)),
                    initialValue: _regions
                        .where((option) => option.code == _region)
                        .firstOrNull
                        ?.name,
                    enabled: !_busy && _regions.isNotEmpty,
                    readOnly: true,
                    onTap: _selectRegion,
                    decoration:
                        _decoration(
                          context,
                          hint: _locatingRegion
                              ? 'Đang xác định tỉnh/thành…'
                              : 'Chọn tỉnh/thành',
                          hintMaxLines: 1,
                          icon: Icons.location_on_outlined,
                        ).copyWith(
                          errorText: _regionsError,
                          errorMaxLines: 2,
                          suffixIcon: const Icon(Icons.arrow_drop_down),
                        ),
                  ),
                ),
                const SizedBox(height: 12),
                if (_regionsError != null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: _loadingRegions || _busy ? null : _loadRegions,
                      child: const Text('Thử lại tải tỉnh/thành'),
                    ),
                  ),
                const _RequiredLabel('Danh mục thủ đoạn'),
                _requireTarget(
                  DropdownButtonFormField<String>(
                    key: ValueKey(('category', _category)),
                    initialValue: _category,
                    isExpanded: true,
                    style: Theme.of(context).textTheme.bodyLarge,
                    items: [
                      for (final option in _categories)
                        DropdownMenuItem(
                          value: option.code,
                          child: Text(
                            option.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: _busy || _categories.isEmpty
                        ? null
                        : (value) => setState(() => _category = value),
                    decoration: _decoration(
                      context,
                      icon: Icons.category_outlined,
                    ).copyWith(errorText: _categoriesError, errorMaxLines: 2),
                    hint: Text(
                      _loadingCategories
                          ? 'Đang tải danh mục…'
                          : 'Chọn thủ đoạn',
                      style: _hintStyle(context),
                    ),
                  ),
                ),
                if (_categoriesError != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _loadCategories,
                      child: const Text('Thử lại'),
                    ),
                  ),
                const SizedBox(height: 12),
                const _RequiredLabel('Mô tả ngắn gọn hành vi'),
                _requireTarget(
                  TextFormField(
                    controller: _description,
                    readOnly: _busy,
                    minLines: 3,
                    maxLines: 5,
                    maxLength: 2000,
                    buildCounter:
                        (
                          _, {
                          required currentLength,
                          required isFocused,
                          maxLength,
                        }) => Text(
                          '$currentLength/$maxLength ký tự',
                          style: _labelStyle,
                        ),
                    decoration: _decoration(
                      context,
                      hint:
                          'Mô tả chi tiết kịch bản, lời nói hoặc bằng chứng lừa đảo...',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const _RequiredLabel('Minh chứng'),
                const SizedBox(height: 6),
                ReportNotice(
                  icon: Icons.info_outline,
                  color: colors.onSurfaceVariant,
                  content: const TextSpan(
                    text: 'PNG, JPG hoặc PDF · Tối đa 5 tệp, 5 MB mỗi tệp',
                  ),
                ),
                const SizedBox(height: 8),
                ReportNotice.privacy(
                  color: colors.primary,
                  background: panelFill,
                  onLearnMore: widget.onShowPrivacyNotice,
                ),
                const SizedBox(height: 8),
                _requireTarget(
                  OutlinedButton.icon(
                    onPressed: _busy || _files.length >= 5
                        ? null
                        : _pickEvidence,
                    icon: const Icon(Icons.attach_file),
                    label: Text('Chọn tệp minh chứng'),
                  ),
                ),
                for (var index = 0; index < _files.length; index++)
                  ReportEvidenceTile(
                    file: _files[index].evidence,
                    redacted: _files[index].masks.isNotEmpty,
                    onEdit: _busy ? null : () => _editEvidence(index),
                    onRemove: _busy
                        ? null
                        : () => setState(() => _files.removeAt(index)),
                  ),
                if (_loadingCallEvidence)
                  const ListTile(
                    leading: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    title: Text(
                      'Đang kiểm tra bản ghi đồng bộ. Bạn vẫn có thể gửi báo cáo kèm ảnh.',
                    ),
                  ),
                if (_callEvidenceError case final error?)
                  ListTile(
                    title: Text(error),
                    trailing: TextButton(
                      onPressed: _busy ? null : _loadCallEvidence,
                      child: const Text('Thử lại'),
                    ),
                  ),
                if (_callEvidence case final callEvidence?) ...[
                  const SizedBox(height: 8),
                  if (callEvidence.resolveAudioUri != null &&
                      _recordingUuid.hasMatch(
                        callEvidence.recording.serverRecordingId,
                      ))
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Đính kèm bản ghi âm'),
                      subtitle: Text(
                        _keepAudio
                            ? 'Bản ghi sẽ được gửi cùng báo cáo.'
                            : 'Bản ghi đã được bỏ khỏi báo cáo.',
                      ),
                      value: _keepAudio,
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => _keepAudio = value),
                    )
                  else
                    TextButton(
                      onPressed: _busy ? null : _loadCallEvidence,
                      child: const Text('Bản ghi chưa sẵn sàng. Kiểm tra lại'),
                    ),
                  if (_keepAudio) ...[
                    const SizedBox(height: 6),
                    CallAudioRecordingCard(
                      key: ValueKey(callEvidence.recording.id),
                      record: callEvidence.recording,
                      gateway: callEvidence.gateway,
                      resolveAudioUri: callEvidence.resolveAudioUri,
                      canPlay: callEvidence.resolveAudioUri != null,
                    ),
                  ],
                ],
                if (_callEvidence case final callEvidence?
                    when _keepAudio &&
                        (callEvidence.recording.summary.trim().isNotEmpty ||
                            callEvidence.recording.scamType.trim().isNotEmpty ||
                            callEvidence.recording.riskScore.isFinite)) ...[
                  const SizedBox(height: 12),
                  CallAiAnalysisCard(record: callEvidence.recording),
                ],
                const SizedBox(height: 12),
                const Divider(),
                const _StepTitle(3, 'Xác nhận & Gửi'),
                const SizedBox(height: 12),
                ReportNotice(
                  icon: Icons.verified_user_outlined,
                  color: colors.primary,
                  background: panelFill,
                  content: TextSpan(
                    text:
                        'Báo cáo sẽ được kiểm duyệt độc lập trước khi cảnh báo cộng đồng.',
                  ),
                ),
                const SizedBox(height: 10),
                ReportNotice(
                  icon: Icons.workspace_premium_outlined,
                  color: Color(0xFF995B00),
                  content: TextSpan(
                    children: [
                      TextSpan(text: 'Báo cáo được xác thực giúp bạn nhận '),
                      TextSpan(text: '50 điểm uy tín', style: _labelStyle),
                      TextSpan(text: ' và nâng thứ hạng.'),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _requireTarget(
                  CheckboxListTile(
                    controlAffinity: ListTileControlAffinity.leading,
                    tileColor: fieldFill,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    title: Text(
                      'Tôi xác nhận thông tin cung cấp là trung thực.',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    value: _confirmed,
                    onChanged: _busy
                        ? null
                        : (value) =>
                              setState(() => _confirmed = value ?? false),
                  ),
                ),
                const SizedBox(height: 12),
                if (!widget.pinSubmit) buildSubmitButton(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _regionSearchKey(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[àáạảãâầấậẩẫăằắặẳẵ]'), 'a')
    .replaceAll(RegExp(r'[èéẹẻẽêềếệểễ]'), 'e')
    .replaceAll(RegExp(r'[ìíịỉĩ]'), 'i')
    .replaceAll(RegExp(r'[òóọỏõôồốộổỗơờớợởỡ]'), 'o')
    .replaceAll(RegExp(r'[ùúụủũưừứựửữ]'), 'u')
    .replaceAll(RegExp(r'[ỳýỵỷỹ]'), 'y')
    .replaceAll('đ', 'd')
    .replaceAll(RegExp(r'[\u0300-\u036f]'), '')
    .replaceAll(RegExp(r'\s+'), ' ');

String _provinceKey(String value) => _regionSearchKey(value)
    .replaceAll(RegExp(r'[^a-z]+'), ' ')
    .trim()
    .replaceFirst(RegExp(r'^(tinh|thanh pho|tp|city of) '), '')
    .replaceFirst(RegExp(r' (province|city)$'), '');

const _labelStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w700);

TextStyle _hintStyle(BuildContext context) {
  final theme = Theme.of(context);
  return (theme.textTheme.bodyLarge ?? const TextStyle()).copyWith(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    color: theme.colorScheme.onSurfaceVariant,
  );
}

InputDecoration _decoration(
  BuildContext context, {
  String? hint,
  IconData? icon,
  int hintMaxLines = 2,
}) {
  return InputDecoration(
    hintText: hint,
    hintStyle: _hintStyle(context),
    hintMaxLines: hintMaxLines,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    prefixIcon: icon == null ? null : Icon(icon),
    filled: true,
    fillColor: Theme.of(context).brightness == Brightness.dark
        ? Theme.of(context).colorScheme.surfaceContainerHigh
        : const Color(0xFFF5F7FD),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: _fieldBorder,
    disabledBorder: _fieldBorder,
  );
}

final _fieldBorder = OutlineInputBorder(
  borderRadius: BorderRadius.circular(12),
  borderSide: const BorderSide(color: AppTheme.border),
);

class _RequiredLabel extends StatelessWidget {
  const _RequiredLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(
        TextSpan(
          text: label,
          style: _labelStyle,
          children: const [
            TextSpan(
              text: ' *',
              style: TextStyle(color: Color(0xFFBA1A1A)),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepTitle extends StatelessWidget {
  const _StepTitle(this.step, this.title);

  final int step;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        CircleAvatar(
          radius: 10,
          backgroundColor: const Color(0xFF174E8A),
          child: Text(
            '$step',
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: _labelStyle)),
      ],
    );
  }
}
