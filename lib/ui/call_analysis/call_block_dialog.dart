import 'package:flutter/material.dart';

const kConfirmBlockNumberDialogKey = Key('confirm_block_number_button');

Future<bool> showBlockNumberConfirmationDialog(
  BuildContext context, {
  required String formattedPhoneNumber,
  bool isReblock = false,
  Key confirmButtonKey = kConfirmBlockNumberDialogKey,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        isReblock ? 'Chặn lại số này?' : 'Chặn số này?',
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      content: Text(
        'Bạn sẽ không thể gọi đi hoặc nhận cuộc gọi từ $formattedPhoneNumber sau khi chặn.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Hủy'),
        ),
        FilledButton(
          key: confirmButtonKey,
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Chặn số'),
        ),
      ],
    ),
  );
  return confirmed == true;
}
