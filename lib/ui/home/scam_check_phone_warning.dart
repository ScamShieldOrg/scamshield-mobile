import 'package:flutter/material.dart';

import '../../data/models/resource_entry.dart';
import '../../data/repositories/resource_repository.dart';
import '../resources/warning_details.dart';

class ScamCheckPhoneWarning extends StatefulWidget {
  const ScamCheckPhoneWarning({super.key, required this.phone});

  final String phone;

  @override
  State<ScamCheckPhoneWarning> createState() => _ScamCheckPhoneWarningState();
}

class _ScamCheckPhoneWarningState extends State<ScamCheckPhoneWarning> {
  late Future<ResourceEntry?> _warning = _load();

  Future<ResourceEntry?> _load() =>
      const ResourceRepository().findPhoneWarning(widget.phone);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<ResourceEntry?>(
      future: _warning,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        if (!loading && snapshot.data != null) {
          return WarningDetails(entry: snapshot.data!, embedded: true);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(widget.phone, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Semantics(
              liveRegion: true,
              child: Text(
                loading
                    ? 'Đang tải thông tin cảnh báo…'
                    : snapshot.hasError
                    ? 'Chưa tải được chi tiết cảnh báo. Vui lòng thử lại.'
                    : 'Số này khớp danh sách cảnh báo, nhưng hiện chưa có chi tiết công khai.',
              ),
            ),
            if (loading) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(),
            ] else if (snapshot.hasError)
              TextButton.icon(
                onPressed: () => setState(() => _warning = _load()),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Thử lại'),
              ),
          ],
        );
      },
    );
  }
}
