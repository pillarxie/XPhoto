import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/theme/xphoto_theme.dart';
import '../../../model/entities/image_item.dart';

class ImageComparison extends StatefulWidget {
  const ImageComparison({
    required this.first,
    required this.second,
    required this.loadImage,
    super.key,
  });

  final ImageItem first;
  final ImageItem second;
  final Future<ui.Image> Function(String) loadImage;

  @override
  State<ImageComparison> createState() => _ImageComparisonState();
}

class _ImageComparisonState extends State<ImageComparison> {
  final _left = TransformationController();
  final _right = TransformationController();
  var _linked = true;
  var _updating = false;
  var _leftIsActive = true;

  @override
  void initState() {
    super.initState();
    _left.addListener(_leftChanged);
    _right.addListener(_rightChanged);
  }

  void _leftChanged() => _sync(leftToRight: true);
  void _rightChanged() => _sync(leftToRight: false);

  void _sync({required bool leftToRight}) {
    if (_updating) return;
    _leftIsActive = leftToRight;
    if (!_linked) return;
    _updating = true;
    final source = leftToRight ? _left : _right;
    final target = leftToRight ? _right : _left;
    target.value = Matrix4.copy(source.value);
    _updating = false;
  }

  void _reset() {
    _updating = true;
    _left.value = Matrix4.identity();
    _right.value = Matrix4.identity();
    _updating = false;
  }

  @override
  void dispose() {
    _left.dispose();
    _right.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      backgroundColor: XPhotoTheme.chrome,
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: size.width - 48,
        height: size.height - 48,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  const Expanded(child: Text('双图对比')),
                  FilterChip(
                    label: const Text('同步缩放与平移'),
                    selected: _linked,
                    onSelected: (value) {
                      setState(() => _linked = value);
                      if (value) _sync(leftToRight: _leftIsActive);
                    },
                  ),
                  const SizedBox(width: 8),
                  TextButton(onPressed: _reset, child: const Text('适应窗口')),
                  IconButton(
                    tooltip: '关闭对比',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: _ComparisonPane(
                      image: widget.first,
                      loadImage: widget.loadImage,
                      transform: _left,
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: _ComparisonPane(
                      image: widget.second,
                      loadImage: widget.loadImage,
                      transform: _right,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ComparisonPane extends StatefulWidget {
  const _ComparisonPane({
    required this.image,
    required this.loadImage,
    required this.transform,
  });

  final ImageItem image;
  final Future<ui.Image> Function(String) loadImage;
  final TransformationController transform;

  @override
  State<_ComparisonPane> createState() => _ComparisonPaneState();
}

class _ComparisonPaneState extends State<_ComparisonPane> {
  ui.Image? _image;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final image = await widget.loadImage(widget.image.path);
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() => _image = image);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return Column(
      children: [
        Expanded(
          child: ColoredBox(
            color: XPhotoTheme.canvas,
            child: image == null
                ? Center(
                    child: _failed
                        ? const Text('无法读取图片')
                        : const CircularProgressIndicator(),
                  )
                : InteractiveViewer(
                    transformationController: widget.transform,
                    minScale: 1,
                    maxScale: 12,
                    child: Center(
                      child: RawImage(image: image, fit: BoxFit.contain),
                    ),
                  ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            widget.image.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
