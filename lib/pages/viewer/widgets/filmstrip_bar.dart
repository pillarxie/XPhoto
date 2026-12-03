import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../model/entities/image_item.dart';
import '../cubit.dart';
import '../state.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/theme/xphoto_theme.dart';

/// 底部胶片条 — 同目录图片缩略图预览
///
/// 显示当前目录所有图片的缩略图，当前图片高亮选中。
/// 切换图片时自动滚动，使当前缩略图保持在可见区域。
class FilmstripBar extends StatefulWidget {
  const FilmstripBar({super.key});

  @override
  State<FilmstripBar> createState() => _FilmstripBarState();
}

class _FilmstripBarState extends State<FilmstripBar> {
  final ScrollController _scrollController = ScrollController();
  int _lastScrolledIndex = -1;
  double _viewportWidth = 0;
  double _edgePadding = 0;
  String? _focusedPath;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_requestVisibleThumbnails);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_requestVisibleThumbnails);
    _scrollController.dispose();
    super.dispose();
  }

  void _requestVisibleThumbnails() {
    if (!mounted || _viewportWidth <= 0) return;
    final offset = _scrollController.hasClients
        ? _scrollController.offset
        : 0.0;
    final first =
        ((offset - _edgePadding) / AppConstants.filmstripItemExtent).floor() -
        1;
    final last =
        ((offset + _viewportWidth - _edgePadding) /
                AppConstants.filmstripItemExtent)
            .ceil() +
        1;
    context.read<ViewerCubit>().loadThumbnailsInRange(first, last);
  }

  /// 滚动使指定 index 的缩略图居中可见
  void _scrollToIndex(int index, int totalCount) {
    if (!_scrollController.hasClients || totalCount == 0) return;
    if (index == _lastScrolledIndex) return;
    _lastScrolledIndex = index;

    final targetOffset = index * AppConstants.filmstripItemExtent;

    final clamped = targetOffset.clamp(
      _scrollController.position.minScrollExtent,
      _scrollController.position.maxScrollExtent,
    );

    if (MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(clamped);
    } else {
      _scrollController.animateTo(
        clamped,
        duration: AppConstants.filmstripScrollDuration,
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ViewerCubit, ViewerState>(
      buildWhen: (prev, curr) =>
          !_sameImageListContent(prev.imageList, curr.imageList) ||
          prev.currentIndex != curr.currentIndex ||
          prev.filmstripVisible != curr.filmstripVisible ||
          prev.thumbnails != curr.thumbnails,
      builder: (context, state) {
        if (!state.filmstripVisible || !state.hasImages) {
          return const SizedBox.shrink();
        }

        // 索引变化时自动滚动
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToIndex(state.currentIndex, state.totalCount);
        });

        return AnimatedContainer(
          key: const ValueKey('filmstrip-bar'),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          height: AppConstants.filmstripHeight,
          decoration: const BoxDecoration(
            color: XPhotoTheme.chrome,
            border: Border(
              top: BorderSide(color: XPhotoTheme.border, width: 0.5),
            ),
          ),
          child: _buildStrip(context, state),
        );
      },
    );
  }

  Widget _buildStrip(BuildContext context, ViewerState state) {
    final cubit = context.read<ViewerCubit>();
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppConstants.filmstripScaleDuration;

    return LayoutBuilder(
      builder: (context, constraints) {
        final edgePadding = math.max(
          AppConstants.filmstripMinHorizontalPadding,
          (constraints.maxWidth - AppConstants.filmstripItemExtent) / 2,
        );
        _viewportWidth = constraints.maxWidth;
        _edgePadding = edgePadding;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _requestVisibleThumbnails();
        });

        return ListView.builder(
          key: const ValueKey('filmstrip-list'),
          controller: _scrollController,
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          padding: EdgeInsets.symmetric(
            horizontal: edgePadding,
            vertical: AppConstants.filmstripVerticalPadding,
          ),
          itemExtent: AppConstants.filmstripItemExtent,
          itemCount: state.imageList.length,
          itemBuilder: (context, index) {
            final item = state.imageList[index];
            final isSelected = index == state.currentIndex;
            final thumbnail = state.thumbnails[index];

            return AnimatedScale(
              key: ValueKey('filmstrip-thumbnail-scale-$index'),
              scale: isSelected ? AppConstants.filmstripSelectedScale : 1.0,
              alignment: Alignment.center,
              duration: duration,
              curve: Curves.easeOut,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Tooltip(
                  message: '${item.fileName} · 点击查看',
                  waitDuration: const Duration(milliseconds: 600),
                  child: Semantics(
                    label: '${index + 1}，${item.fileName}',
                    selected: isSelected,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        key: ValueKey('filmstrip-thumbnail-$index'),
                        focusColor: XPhotoTheme.accent.withAlpha(100),
                        onFocusChange: (focused) {
                          if (focused) {
                            setState(() => _focusedPath = item.path);
                          } else if (_focusedPath == item.path) {
                            setState(() => _focusedPath = null);
                          }
                        },
                        onTap: () => cubit.goTo(index),
                        child: AnimatedContainer(
                          key: ValueKey('filmstrip-item-${item.path}'),
                          duration: duration,
                          curve: Curves.easeOut,
                          width: AppConstants.filmstripThumbnailWidth,
                          margin: EdgeInsets.symmetric(
                            horizontal: AppConstants.filmstripItemSpacing / 2,
                          ),
                          foregroundDecoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: _focusedPath == item.path
                                  ? XPhotoTheme.text
                                  : isSelected
                                  ? XPhotoTheme.accent
                                  : XPhotoTheme.border,
                              width: _focusedPath == item.path
                                  ? 2
                                  : (isSelected ? 1.5 : .5),
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3.5),
                            child: Container(
                              color: XPhotoTheme.canvas,
                              child: thumbnail != null
                                  ? ThumbnailImage(
                                      bytes: thumbnail,
                                      width:
                                          AppConstants.filmstripThumbnailWidth,
                                      height: double.infinity,
                                      fit: BoxFit.contain,
                                      gaplessPlayback: true,
                                      errorBuilder:
                                          (context, error, stackTrace) =>
                                              _placeholder(index),
                                    )
                                  : _placeholder(index),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _placeholder(int index) {
    return Container(
      width: AppConstants.filmstripThumbnailWidth,
      color: XPhotoTheme.canvas,
      child: Center(
        child: Text(
          '${index + 1}',
          style: const TextStyle(color: XPhotoTheme.muted, fontSize: 11),
        ),
      ),
    );
  }
}

class ThumbnailImage extends StatefulWidget {
  const ThumbnailImage({
    required this.bytes,
    required this.width,
    required this.height,
    required this.fit,
    this.gaplessPlayback = true,
    this.errorBuilder,
    super.key,
  });

  final Uint8List bytes;
  final double width;
  final double height;
  final BoxFit fit;
  final bool gaplessPlayback;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  State<ThumbnailImage> createState() => _ThumbnailImageState();
}

class _ThumbnailImageState extends State<ThumbnailImage> {
  late MemoryImage _provider;

  @override
  void initState() {
    super.initState();
    _provider = MemoryImage(widget.bytes);
  }

  @override
  void didUpdateWidget(covariant ThumbnailImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.bytes, widget.bytes)) return;
    final previous = _provider;
    _provider = MemoryImage(widget.bytes);
    unawaited(previous.evict());
  }

  @override
  void dispose() {
    unawaited(_provider.evict());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Image(
      image: _provider,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      gaplessPlayback: widget.gaplessPlayback,
      errorBuilder: widget.errorBuilder,
    );
  }
}

bool _sameImageListContent(List<ImageItem> first, List<ImageItem> second) {
  if (identical(first, second)) return true;
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    final left = first[index];
    final right = second[index];
    if (left.path != right.path ||
        left.fileName != right.fileName ||
        left.extension != right.extension ||
        left.fileSize != right.fileSize ||
        left.modifiedAt != right.modifiedAt) {
      return false;
    }
  }
  return true;
}
