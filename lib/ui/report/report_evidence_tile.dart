import 'package:flutter/material.dart';

import '../../data/services/report_service.dart';

class ReportEvidenceTile extends StatelessWidget {
  const ReportEvidenceTile({
    super.key,
    required this.file,
    required this.redacted,
    required this.onEdit,
    required this.onRemove,
  });

  final ReportEvidence file;
  final bool redacted;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isPdf = file.name.toLowerCase().endsWith('.pdf');
    final fileType = file.name.split('.').last.toUpperCase();
    return Card.outlined(
      margin: const EdgeInsets.only(top: 8),
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: isPdf
            ? null
            : () => openReportEvidencePreview(
                context,
                name: file.name,
                image: MemoryImage(file.bytes),
              ),
        child: _buildContent(theme, colors, isPdf, fileType),
      ),
    );
  }

  Widget _buildContent(
    ThemeData theme,
    ColorScheme colors,
    bool isPdf,
    String fileType,
  ) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox.square(
                dimension: 44,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: ColoredBox(
                    color: colors.secondaryContainer,
                    child: isPdf
                        ? Icon(
                            Icons.picture_as_pdf_outlined,
                            color: colors.primary,
                          )
                        : Image.memory(
                            file.bytes,
                            cacheWidth: 132,
                            fit: BoxFit.cover,
                            excludeFromSemantics: true,
                            errorBuilder: (_, _, _) => Icon(
                              Icons.image_outlined,
                              color: colors.primary,
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      redacted ? '$fileType · Đã che thông tin' : fileType,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Xóa tệp ${file.name}',
                onPressed: onRemove,
                style: IconButton.styleFrom(minimumSize: const Size.square(48)),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
            ],
          ),
          if (!isPdf) ...[
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              onPressed: onEdit,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              icon: const Icon(Icons.visibility_off_outlined, size: 18),
              label: Text(redacted ? 'Chỉnh vùng che' : 'Che thông tin'),
            ),
          ],
        ],
      ),
    );
  }
}

void openReportEvidencePreview(
  BuildContext context, {
  required String name,
  required ImageProvider image,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(name, overflow: TextOverflow.ellipsis)),
        body: SafeArea(
          child: InteractiveViewer(
            maxScale: 4,
            child: Center(
              child: Image(
                image: ResizeImage(
                  image,
                  width: 2048,
                  height: 2048,
                  policy: ResizeImagePolicy.fit,
                ),
                fit: BoxFit.contain,
                semanticLabel: name,
                errorBuilder: (_, _, _) =>
                    const Text('Không mở được ảnh minh chứng.'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void showReportEvidencePreviewDialog(
  BuildContext context, {
  required String name,
  required ImageProvider image,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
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
                    name,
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
              child: Image(
                image: ResizeImage(
                  image,
                  width: 2048,
                  height: 2048,
                  policy: ResizeImagePolicy.fit,
                ),
                semanticLabel: name,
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
