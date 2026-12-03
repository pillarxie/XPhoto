import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/theme/xphoto_theme.dart';
import '../../../model/entities/image_item.dart';
import '../cubit.dart';
import '../state.dart';
import 'filmstrip_bar.dart' show ThumbnailImage;

class ImageGrid extends StatefulWidget {
  const ImageGrid({
    required this.state,
    required this.onOpen,
    required this.onCompare,
    required this.onBatchExport,
    super.key,
  });

  final ViewerState state;
  final ValueChanged<int> onOpen;
  final ValueChanged<List<ImageItem>> onCompare;
  final ValueChanged<List<ImageItem>> onBatchExport;

  @override
  State<ImageGrid> createState() => _ImageGridState();
}

class _ImageGridState extends State<ImageGrid> {
  static const _spacing = 8.0;
  static const _rowHeight = 130.0;
  final _scroll = ScrollController();
  var _columns = 1;
  final _selectedPaths = <String>{};
  String? _rangeAnchor;

  void _toggleSelection(ImageItem item) {
    setState(() {
      if (!_selectedPaths.add(item.path)) _selectedPaths.remove(item.path);
      _rangeAnchor = item.path;
    });
  }

  void _activate(int index) {
    final keys = HardwareKeyboard.instance;
    final images = widget.state.imageList;
    final image = images[index];
    if (keys.isShiftPressed && _rangeAnchor != null) {
      final anchor = images.indexWhere((item) => item.path == _rangeAnchor);
      if (anchor >= 0) {
        setState(
          () => _selectedPaths.addAll(
            images
                .getRange(math.min(anchor, index), math.max(anchor, index) + 1)
                .map((item) => item.path),
          ),
        );
        return;
      }
    }
    if (keys.isMetaPressed) {
      _toggleSelection(image);
    } else {
      widget.onOpen(index);
    }
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_loadVisible);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final row = math.max(0, widget.state.currentIndex) ~/ _columns;
      _scroll.jumpTo(
        (row * (_rowHeight + _spacing)).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        ),
      );
      _loadVisible();
    });
  }

  @override
  void didUpdateWidget(covariant ImageGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.imageList != widget.state.imageList) {
      final present = widget.state.imageList.map((item) => item.path).toSet();
      _selectedPaths.retainAll(present);
      if (!present.contains(_rangeAnchor)) _rangeAnchor = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadVisible());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _loadVisible() {
    if (!mounted || !_scroll.hasClients) return;
    final position = _scroll.position;
    final extent = _rowHeight + _spacing;
    final start = math.max(0, (position.pixels / extent).floor() - 1);
    final end =
        ((position.pixels + position.viewportDimension) / extent).ceil() + 1;
    context.read<ViewerCubit>().loadThumbnailsInRange(
      start * _columns,
      end * _columns - 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = math.max(1, (constraints.maxWidth / 148).floor());
        if (columns != _columns) {
          _columns = columns;
          WidgetsBinding.instance.addPostFrameCallback((_) => _loadVisible());
        }
        final state = widget.state;
        final selectedByPath = {
          for (final image in state.imageList)
            if (_selectedPaths.contains(image.path)) image.path: image,
        };
        final selectedImages = [
          for (final path in _selectedPaths)
            if (selectedByPath[path] case final image?) image,
        ];
        return Column(
          children: [
            Material(
              color: XPhotoTheme.chrome,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        selectedImages.isEmpty
                            ? '⌘ 点击或勾选缩略图以多选'
                            : '已选 ${selectedImages.length} 张',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (selectedImages.isNotEmpty)
                      TextButton(
                        onPressed: () => setState(() {
                          _selectedPaths.clear();
                          _rangeAnchor = null;
                        }),
                        child: const Text('清除选择'),
                      ),
                    const SizedBox(width: 4),
                    TextButton(
                      onPressed: selectedImages.length == 2
                          ? () => widget.onCompare(selectedImages)
                          : null,
                      child: const Text('双图对比'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: selectedImages.isEmpty
                          ? null
                          : () => widget.onBatchExport(selectedImages),
                      child: const Text('批量导出…'),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: GridView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(12),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisExtent: _rowHeight,
                  mainAxisSpacing: _spacing,
                  crossAxisSpacing: _spacing,
                ),
                itemCount: state.totalCount,
                itemBuilder: (context, index) {
                  final image = state.imageList[index];
                  final thumbnail = state.thumbnails[index];
                  final selected = _selectedPaths.contains(image.path);
                  final isCurrent = state.currentIndex == index;
                  return Semantics(
                    selected: selected,
                    label: '${index + 1}，${image.fileName}',
                    child: Material(
                      color: XPhotoTheme.chrome,
                      shape: RoundedRectangleBorder(
                        side: BorderSide(
                          color: selected || isCurrent
                              ? XPhotoTheme.accent
                              : XPhotoTheme.border,
                        ),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: InkWell(
                              onTap: () => _activate(index),
                              child: Padding(
                                padding: const EdgeInsets.all(7),
                                child: Column(
                                  children: [
                                    Expanded(
                                      child: thumbnail == null
                                          ? const Center(
                                              child: Icon(Icons.image_outlined),
                                            )
                                          : ThumbnailImage(
                                              bytes: thumbnail,
                                              width: double.infinity,
                                              height: double.infinity,
                                              fit: BoxFit.contain,
                                            ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      image.fileName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 0,
                            right: 0,
                            child: Tooltip(
                              message: '选择 ${image.fileName}',
                              child: Material(
                                color: XPhotoTheme.chrome,
                                borderRadius: BorderRadius.circular(4),
                                child: Checkbox(
                                  value: selected,
                                  onChanged: (_) => _toggleSelection(image),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
