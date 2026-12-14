import 'package:flutter/material.dart';
import '../../app/protection_sync_model.dart';
import '../call_analysis/call_analysis_models.dart';
import '../call_analysis/call_history_ttl_picker.dart';

const _labels = {
  'SETTINGS': 'Cài đặt bảo vệ',
  'BLOCK': 'Số điện thoại bị chặn',
  'WATCH': 'Đầu số SMS theo dõi',
  'CALL': 'Kết quả phân tích cuộc gọi',
  'MESSAGE': 'Kết quả SMS và Zalo theo hội thoại',
};

Future<void> showProtectionOptions(
  BuildContext context,
  ProtectionSyncModel model,
  String owner,
) async {
  final first = !model.options!.contains('ASKED');
  final selected = first
      ? <String>{}
      : model.options!.intersection(_labels.keys.toSet());
  final initialDays = model.historyDays;
  var days = initialDays;
  bool saving = false;
  bool error = false;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialog) => StatefulBuilder(
      builder: (context, refresh) {
        final syncHistory =
            selected.contains('CALL') || selected.contains('MESSAGE');
        Future<void> save(Set<String> groups, {bool defer = false}) async {
          final changed = !defer && days != initialDays;
          if (changed && days < model.historyDays) {
            final accepted = await showDialog<bool>(
              context: dialog,
              builder: (prompt) => AlertDialog(
                title: const Text('Rút ngắn thời hạn lưu?'),
                content: Text(
                  'Các kết quả phân tích cuộc gọi, SMS và Zalo cũ hơn $days ngày sẽ bị xóa trên thiết bị này.${syncHistory ? ' Thay đổi cũng áp dụng trên cloud và các thiết bị đồng bộ lịch sử. Dữ liệu gốc trên máy chủ vẫn được giữ.' : ''}',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(prompt, false),
                    child: const Text('Hủy'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(prompt, true),
                    child: const Text('Áp dụng'),
                  ),
                ],
              ),
            );
            if (accepted != true || !dialog.mounted) return;
          }
          refresh(() => saving = true);
          try {
            await model.save(owner, groups, days: changed ? days : null);
            if (dialog.mounted) Navigator.pop(dialog);
          } catch (_) {
            if (dialog.mounted) {
              refresh(() {
                saving = false;
                error = true;
              });
            }
          }
        }

        return PopScope(
          canPop: !first && !saving,
          child: AlertDialog(
            title: const Text('Đồng bộ dữ liệu'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Chọn dữ liệu muốn hợp nhất với tài khoản trên thiết bị này. Tắt đồng bộ vẫn giữ dữ liệu đã lưu.',
                ),
                for (final entry in _labels.entries)
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.value),
                    value: selected.contains(entry.key),
                    onChanged: saving
                        ? null
                        : (on) => refresh(() {
                            if (on) {
                              selected.add(entry.key);
                            } else {
                              selected.remove(entry.key);
                            }
                          }),
                  ),
                const Divider(height: 24),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Lưu lịch sử phân tích',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IgnorePointer(
                      ignoring: saving,
                      child: CallHistoryTtlPicker(
                        value: days,
                        minValue: kMinAnalyzedCallTtlDays,
                        maxValue: kMaxAnalyzedCallTtlDays,
                        onChanged: (value) => refresh(() => days = value),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Kết quả cuộc gọi, SMS và Zalo được lưu trong $days ngày ${syncHistory ? 'trên máy và trên cloud cho các nhóm đã bật' : 'trên thiết bị này'}.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (error)
                  const Text('Chưa lưu được lựa chọn. Vui lòng thử lại.'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () {
                        if (first) {
                          save({}, defer: true);
                        } else {
                          Navigator.pop(dialog);
                        }
                      },
                child: Text(first ? 'Để sau' : 'Hủy'),
              ),
              FilledButton(
                onPressed: saving ? null : () => save(selected),
                child: const Text('Lưu lựa chọn'),
              ),
            ],
          ),
        );
      },
    ),
  );
}
