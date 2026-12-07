import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

class PublishedEvidenceTag extends StatelessWidget {
  const PublishedEvidenceTag({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppTheme.verifiedColors(theme.brightness);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.background,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Text(
          'Đã công khai',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.foreground,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class PublishedEvidenceNotice extends StatelessWidget {
  const PublishedEvidenceNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = dark ? const Color(0xFFFCD34D) : const Color(0xFF854D0E);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF332610) : const Color(0xFFFFFBEB),
        border: Border.all(color: foreground.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline, color: foreground, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Để bảo vệ thông tin nhạy cảm, kiểm duyệt viên có thể che thêm một số chi tiết trước khi công khai minh chứng.',
                style: TextStyle(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MyReportEvidenceThumbnail extends StatefulWidget {
  const MyReportEvidenceThumbnail({
    super.key,
    required this.url,
    required this.retry,
  });

  final String url;
  final Future<Uint8List> Function() retry;

  @override
  State<MyReportEvidenceThumbnail> createState() =>
      _MyReportEvidenceThumbnailState();
}

class _MyReportEvidenceThumbnailState extends State<MyReportEvidenceThumbnail> {
  Future<Uint8List>? _retry;

  Widget _error() => IconButton(
    tooltip: 'Thử tải lại ảnh thu nhỏ',
    onPressed: () => setState(() => _retry = widget.retry()),
    icon: const Icon(Icons.broken_image_outlined),
  );

  @override
  Widget build(BuildContext context) {
    final retry = _retry;
    if (retry == null) {
      return Image.network(
        widget.url,
        cacheWidth: 144,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => _error(),
      );
    }
    return FutureBuilder<Uint8List>(
      future: retry,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        final bytes = snapshot.data;
        if (bytes == null) return _error();
        return Image.memory(
          bytes,
          cacheWidth: 144,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => _error(),
        );
      },
    );
  }
}

Future<void> showMyReportEvidenceViewer(
  BuildContext context, {
  required String name,
  required bool hasOriginal,
  required bool hasPublished,
  required Future<Uint8List> Function(bool published) loadImage,
}) => showDialog<void>(
  context: context,
  builder: (_) => _EvidenceViewer(
    name: name,
    hasOriginal: hasOriginal,
    hasPublished: hasPublished,
    loadImage: loadImage,
  ),
);

class _EvidenceViewer extends StatefulWidget {
  const _EvidenceViewer({
    required this.name,
    required this.hasOriginal,
    required this.hasPublished,
    required this.loadImage,
  });

  final String name;
  final bool hasOriginal;
  final bool hasPublished;
  final Future<Uint8List> Function(bool published) loadImage;

  @override
  State<_EvidenceViewer> createState() => _EvidenceViewerState();
}

class _EvidenceViewerState extends State<_EvidenceViewer> {
  late bool _published = widget.hasPublished;
  final _images = <bool, Future<Uint8List>>{};

  Future<Uint8List> _load(bool published) =>
      _images.putIfAbsent(published, () => widget.loadImage(published));

  Widget _error(bool published) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      const Icon(Icons.broken_image_outlined),
      const Text('Không tải được ảnh minh chứng.'),
      TextButton(
        onPressed: () => setState(() => _images.remove(published)),
        child: const Text('Thử lại'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final published = _published;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      clipBehavior: Clip.antiAlias,
      backgroundColor: colors.surface,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Đóng',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              if (widget.hasOriginal && widget.hasPublished)
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      selectedColor: colors.primaryContainer,
                      checkmarkColor: colors.onPrimaryContainer,
                      labelStyle: TextStyle(
                        color: !published
                            ? colors.onPrimaryContainer
                            : colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                      label: const Text('Ảnh gốc'),
                      selected: !published,
                      onSelected: (_) => setState(() => _published = false),
                    ),
                    ChoiceChip(
                      selectedColor: colors.primaryContainer,
                      checkmarkColor: colors.onPrimaryContainer,
                      labelStyle: TextStyle(
                        color: published
                            ? colors.onPrimaryContainer
                            : colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                      label: const Text('Ảnh công khai'),
                      selected: published,
                      onSelected: (_) => setState(() => _published = true),
                    ),
                  ],
                ),
              if (published) ...[
                const SizedBox(height: 8),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: PublishedEvidenceTag(),
                ),
              ],
              const SizedBox(height: 8),
              Material(
                color: colors.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: colors.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  height: MediaQuery.sizeOf(context).height * 0.45,
                  child: FutureBuilder<Uint8List>(
                    key: ValueKey(published),
                    future: _load(published),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final bytes = snapshot.data;
                      if (bytes == null) return _error(published);
                      return InteractiveViewer(
                        child: Center(
                          child: Image(
                            image: ResizeImage(
                              MemoryImage(bytes),
                              width: 2048,
                              height: 2048,
                              policy: ResizeImagePolicy.fit,
                            ),
                            fit: BoxFit.contain,
                            semanticLabel: widget.name,
                            errorBuilder: (_, _, _) => _error(published),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (published) ...[
                const SizedBox(height: 12),
                const PublishedEvidenceNotice(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
