import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'call_blocking_view_model.dart';

const kConfirmBlockNumberDialogKey = Key('confirm_block_number_button');
const kConfirmUnblockNumberDialogKey = Key('blocked_history_confirm_unblock');
const kBlockDialogContactsWarningKey = Key('block_dialog_contacts_warning');
const kBlockDialogContactsScrollListKey = Key(
  'block_dialog_contacts_scroll_list',
);
const kBlockDialogTargetsScrollListKey = Key(
  'block_dialog_targets_scroll_list',
);
const kUnblockDialogTargetsScrollListKey = Key(
  'unblock_dialog_targets_scroll_list',
);

const _kDialogScrollableThreshold = 3;

String formatCallBlockActionMessage(
  CallBlockActionResult result, {
  bool isUnblock = false,
}) {
  final phone = result.formattedPhoneNumber;
  return switch (result.outcome) {
    CallBlockActionOutcome.unsupportedDevice =>
      'Thiết bị hiện tại chưa hỗ trợ dịch vụ chặn cuộc gọi của Android.',
    CallBlockActionOutcome.screeningRoleDenied =>
      'Cần cấp quyền chặn cuộc gọi (Call Screening) để bật chặn tự động.',
    CallBlockActionOutcome.blockedIncomingOnlyMissingRedirectionRole =>
      'Đã chặn cuộc gọi đến cho $phone. Cấp quyền chuyển hướng cuộc gọi để chặn cả chiều đi.',
    CallBlockActionOutcome.blockedIncomingAndOutgoing =>
      'Đã bật chặn cuộc gọi đến và đi cho $phone.',
    CallBlockActionOutcome.blockedIncomingOnly =>
      'Đã bật chặn tự động cho $phone.',
    CallBlockActionOutcome.blockedStatusUnverified =>
      'Đã thêm $phone vào danh sách chặn.',
    CallBlockActionOutcome.unblocked => 'Đã bỏ chặn $phone.',
    CallBlockActionOutcome.failed =>
      isUnblock
          ? 'Không thể bỏ chặn số này. Vui lòng thử lại.'
          : 'Không thể cập nhật trạng thái chặn cuộc gọi. Vui lòng thử lại.',
    CallBlockActionOutcome.busy => '',
  };
}

@immutable
class BlockNumberTarget {
  const BlockNumberTarget({
    required this.rawNumber,
    required this.formattedPhoneNumber,
    this.contactName,
  });

  final String rawNumber;
  final String formattedPhoneNumber;
  final String? contactName;

  String get trimmedContactName => contactName?.trim() ?? '';

  bool get isInContacts => trimmedContactName.isNotEmpty;
}

Future<bool> showUnblockNumberConfirmationDialog(
  BuildContext context, {
  required String formattedPhoneNumber,
  Key confirmButtonKey = kConfirmUnblockNumberDialogKey,
}) {
  return showUnblockNumbersConfirmationDialog(
    context,
    targets: [
      BlockNumberTarget(
        rawNumber: formattedPhoneNumber,
        formattedPhoneNumber: formattedPhoneNumber,
      ),
    ],
    confirmButtonKey: confirmButtonKey,
  );
}

Future<bool> showUnblockNumbersConfirmationDialog(
  BuildContext context, {
  required List<BlockNumberTarget> targets,
  Key confirmButtonKey = kConfirmUnblockNumberDialogKey,
}) async {
  if (targets.isEmpty) return false;

  final isSingle = targets.length == 1;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final titleText = isSingle
          ? 'Bỏ chặn số này?'
          : 'Bỏ chặn ${targets.length} số này?';
      final confirmLabel = isSingle
          ? 'Bỏ chặn'
          : 'Bỏ chặn ${targets.length} số';

      final Widget contentWidget = isSingle
          ? SingleChildScrollView(
              child: Text(
                'Cuộc gọi từ ${targets.single.formattedPhoneNumber} sẽ không còn bị tự động chặn. Lịch sử các lần đã chặn trước đó vẫn được giữ lại.',
              ),
            )
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Cuộc gọi từ ${targets.length} số đã chọn sẽ không còn bị tự động chặn. Lịch sử các lần đã chặn trước đó vẫn được giữ lại.',
                  ),
                  const SizedBox(height: 10),
                  _DialogTargetsBox(
                    targets: targets,
                    scrollViewKey: kUnblockDialogTargetsScrollListKey,
                  ),
                ],
              ),
            );

      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          titleText,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        content: contentWidget,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            key: confirmButtonKey,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

Future<bool> showBlockNumberConfirmationDialog(
  BuildContext context, {
  required String formattedPhoneNumber,
  String? contactName,
  bool isReblock = false,
  bool callRedirectionRoleAvailable = true,
  Key confirmButtonKey = kConfirmBlockNumberDialogKey,
}) {
  return showBlockNumbersConfirmationDialog(
    context,
    targets: [
      BlockNumberTarget(
        rawNumber: formattedPhoneNumber,
        formattedPhoneNumber: formattedPhoneNumber,
        contactName: contactName,
      ),
    ],
    isReblock: isReblock,
    callRedirectionRoleAvailable: callRedirectionRoleAvailable,
    confirmButtonKey: confirmButtonKey,
  );
}

Future<bool> showBlockNumbersConfirmationDialog(
  BuildContext context, {
  required List<BlockNumberTarget> targets,
  bool isReblock = false,
  bool callRedirectionRoleAvailable = true,
  Key confirmButtonKey = kConfirmBlockNumberDialogKey,
}) async {
  if (targets.isEmpty) return false;

  final isSingle = targets.length == 1;
  final contactTargets = targets
      .where((target) => target.isInContacts)
      .toList(growable: false);

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final isDark = theme.brightness == Brightness.dark;
      final warningBg = isDark
          ? const Color(0xFF3E2A14)
          : const Color(0xFFFFFBEB);
      final warningBorder = isDark
          ? const Color(0xFF6B481D)
          : AppTheme.accentAmber.withValues(alpha: 0.5);
      final warningFg = isDark
          ? const Color(0xFFFCD34D)
          : const Color(0xFF92400E);

      final titleText = isSingle
          ? (isReblock ? 'Chặn lại số này?' : 'Chặn số này?')
          : 'Chặn ${targets.length} số này?';
      final confirmLabel = isSingle ? 'Chặn số' : 'Chặn ${targets.length} số';

      Widget buildContactsWarning() {
        final singleContact = contactTargets.length == 1
            ? contactTargets.single
            : null;
        final heading = isSingle && singleContact != null
            ? 'Số này có trong danh bạ (${singleContact.trimmedContactName}), bạn có chắc chắn muốn chặn không?'
            : singleContact != null
            ? 'Số ${singleContact.formattedPhoneNumber} có trong danh bạ (${singleContact.trimmedContactName}), bạn có chắc chắn muốn chặn không?'
            : 'Có ${contactTargets.length} số có trong danh bạ, bạn có chắc chắn muốn chặn không?';

        final contactListRows = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final target in contactTargets)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '• ${target.trimmedContactName} (${target.formattedPhoneNumber})',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: warningFg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
          ],
        );

        return Container(
          key: kBlockDialogContactsWarningKey,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: warningBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: warningBorder),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.warning_amber_rounded,
                  size: 19,
                  color: warningFg,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      heading,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        height: 1.4,
                        color: warningFg,
                      ),
                    ),
                    if (contactTargets.length > 1) ...[
                      const SizedBox(height: 6),
                      if (contactTargets.length > _kDialogScrollableThreshold)
                        _ScrollableDialogList(
                          scrollViewKey: kBlockDialogContactsScrollListKey,
                          maxHeight: 84,
                          child: contactListRows,
                        )
                      else
                        contactListRows,
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      }

      final String descriptionText;
      if (isSingle) {
        final phone = targets.single.formattedPhoneNumber;
        descriptionText = callRedirectionRoleAvailable
            ? 'Cuộc gọi đến từ $phone sẽ bị tự động chặn. Chặn cuộc gọi đi cần quyền chuyển hướng cuộc gọi (Call Redirection); nếu từ chối quyền này, hệ thống vẫn chặn cuộc gọi đến.'
            : 'Cuộc gọi đến từ $phone sẽ bị tự động chặn.';
      } else {
        descriptionText = callRedirectionRoleAvailable
            ? 'Cuộc gọi đến từ ${targets.length} số đã chọn sẽ bị tự động chặn. Chặn cuộc gọi đi cần quyền chuyển hướng cuộc gọi (Call Redirection); nếu từ chối quyền này, hệ thống vẫn chặn cuộc gọi đến.'
            : 'Cuộc gọi đến từ ${targets.length} số đã chọn sẽ bị tự động chặn.';
      }

      Widget contentWidget;
      if (isSingle && contactTargets.isEmpty) {
        contentWidget = SingleChildScrollView(child: Text(descriptionText));
      } else {
        contentWidget = SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (contactTargets.isNotEmpty) ...[
                buildContactsWarning(),
                const SizedBox(height: 12),
              ],
              Text(descriptionText),
              if (!isSingle) ...[
                const SizedBox(height: 10),
                _DialogTargetsBox(
                  targets: targets,
                  scrollViewKey: kBlockDialogTargetsScrollListKey,
                ),
              ],
            ],
          ),
        );
      }

      return AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          titleText,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        content: contentWidget,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            key: confirmButtonKey,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

class _DialogTargetsBox extends StatelessWidget {
  const _DialogTargetsBox({required this.targets, required this.scrollViewKey});

  final List<BlockNumberTarget> targets;
  final Key scrollViewKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colors = theme.colorScheme;

    final targetRows = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < targets.length; i++) ...[
          if (i > 0) const SizedBox(height: 4),
          Text(
            targets[i].isInContacts
                ? '${targets[i].formattedPhoneNumber} · ${targets[i].trimmedContactName}'
                : targets[i].formattedPhoneNumber,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: targets[i].isInContacts
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: colors.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF121A2A) : const Color(0xFFF6F8FC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF2B3850) : AppTheme.border,
        ),
      ),
      child: targets.length > _kDialogScrollableThreshold
          ? _ScrollableDialogList(
              scrollViewKey: scrollViewKey,
              maxHeight: 88,
              child: targetRows,
            )
          : targetRows,
    );
  }
}

class _ScrollableDialogList extends StatefulWidget {
  const _ScrollableDialogList({
    required this.scrollViewKey,
    required this.maxHeight,
    required this.child,
  });

  final Key scrollViewKey;
  final double maxHeight;
  final Widget child;

  @override
  State<_ScrollableDialogList> createState() => _ScrollableDialogListState();
}

class _ScrollableDialogListState extends State<_ScrollableDialogList> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.maxHeight),
      child: Scrollbar(
        controller: _controller,
        thumbVisibility: true,
        child: SingleChildScrollView(
          key: widget.scrollViewKey,
          controller: _controller,
          primary: false,
          physics: const ClampingScrollPhysics(),
          padding: const EdgeInsets.only(right: 10),
          child: widget.child,
        ),
      ),
    );
  }
}
