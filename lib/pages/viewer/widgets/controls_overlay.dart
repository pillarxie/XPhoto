import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:window_manager/window_manager.dart';

import '../cubit.dart';
import '../state.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/theme/xphoto_theme.dart';
import '../../../model/enums/sort_order.dart';
import '../../../model/enums/view_mode.dart' as domain;

/// 顶部控制栏。普通窗口常驻，全屏显隐由页面统一管理。
class ControlsOverlay extends StatelessWidget {
  const ControlsOverlay({
    required this.onToggleFullScreen,
    required this.onDelete,
    required this.onEdit,
    required this.onFolderActions,
    required this.onJump,
    required this.onInfo,
    required this.showGrid,
    required this.onToggleGrid,
    super.key,
  });

  final VoidCallback onToggleFullScreen;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final VoidCallback onFolderActions;
  final VoidCallback onJump;
  final VoidCallback onInfo;
  final bool showGrid;
  final VoidCallback onToggleGrid;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ViewerCubit, ViewerState>(
      buildWhen: (prev, curr) =>
          prev.currentIndex != curr.currentIndex ||
          prev.currentImage?.path != curr.currentImage?.path ||
          prev.totalCount != curr.totalCount ||
          prev.viewMode != curr.viewMode ||
          prev.isFullScreen != curr.isFullScreen ||
          prev.sortOrder != curr.sortOrder ||
          prev.sortAscending != curr.sortAscending ||
          prev.filmstripVisible != curr.filmstripVisible ||
          prev.transform != curr.transform ||
          prev.imageSize != curr.imageSize ||
          prev.canvasSize != curr.canvasSize,
      builder: (context, state) {
        if (!state.hasImages) return const SizedBox.shrink();

        return Container(
          key: const ValueKey('viewer-toolbar'),
          height: AppConstants.toolbarHeight,
          decoration: const BoxDecoration(
            color: XPhotoTheme.chrome,
            border: Border(
              bottom: BorderSide(color: XPhotoTheme.border, width: 0.5),
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const DragToMoveArea(child: SizedBox.expand()),
              _buildBar(context, state),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBar(BuildContext context, ViewerState state) {
    final cubit = context.read<ViewerCubit>();
    final image = state.currentImage;
    final scalePercent = (state.effectiveScale * 100).round();
    final atBaseScale = (state.transform.scale - 1).abs() < .001;
    final scaleLabel = switch (state.viewMode) {
      domain.ViewMode.fitWindow when atBaseScale => '适应窗口 · $scalePercent%',
      domain.ViewMode.originalSize when atBaseScale => '原始大小 · $scalePercent%',
      _ => '$scalePercent%',
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 640;

        return Padding(
          padding: const EdgeInsets.only(
            left: 76, // 避开 macOS 红绿黄系统按钮
            right: 10,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 文件信息
              if (compact)
                const Expanded(child: DragToMoveArea(child: SizedBox.expand()))
              else ...[
                Expanded(
                  child: DragToMoveArea(
                    child: SizedBox(
                      height: double.infinity,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            image?.fileName ?? '',
                            maxLines: 1,
                            style: const TextStyle(
                              color: XPhotoTheme.text,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              height: 1.35,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${state.currentIndex + 1} / ${state.totalCount}',
                            style: const TextStyle(
                              color: XPhotoTheme.muted,
                              fontSize: 10,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],

              PopupMenuButton<double>(
                key: const ValueKey('zoom-preset-menu'),
                tooltip: '选择缩放比例',
                color: XPhotoTheme.elevated,
                elevation: 8,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: const BorderSide(color: XPhotoTheme.border, width: .5),
                ),
                onSelected: (scale) {
                  if (scale == 0) {
                    cubit.zoomFit();
                  } else {
                    cubit.zoomToPreset(scale);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 0, child: Text('适应窗口')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: .25, child: Text('25%')),
                  PopupMenuItem(value: .5, child: Text('50%')),
                  PopupMenuItem(value: 1, child: Text('100%')),
                  PopupMenuItem(value: 2, child: Text('200%')),
                ],
                child: _ToolbarTarget(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          compact ? '$scalePercent%' : scaleLabel,
                          key: const ValueKey('effective-scale-label'),
                          style: const TextStyle(
                            color: XPhotoTheme.secondary,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(width: 5),
                        const Icon(
                          Icons.keyboard_arrow_down,
                          size: 12,
                          color: XPhotoTheme.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              const SizedBox(width: 6),

              // 工具按钮
              _ToolBar(
                cubit: cubit,
                state: state,
                compact: compact,
                onToggleFullScreen: onToggleFullScreen,
                onDelete: onDelete,
                onEdit: onEdit,
                onFolderActions: onFolderActions,
                onJump: onJump,
                onInfo: onInfo,
                showGrid: showGrid,
                onToggleGrid: onToggleGrid,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ToolBar extends StatelessWidget {
  final ViewerCubit cubit;
  final ViewerState state;
  final bool compact;
  final VoidCallback onToggleFullScreen;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final VoidCallback onFolderActions;
  final VoidCallback onJump;
  final VoidCallback onInfo;
  final bool showGrid;
  final VoidCallback onToggleGrid;

  const _ToolBar({
    required this.cubit,
    required this.state,
    required this.compact,
    required this.onToggleFullScreen,
    required this.onDelete,
    required this.onEdit,
    required this.onFolderActions,
    required this.onJump,
    required this.onInfo,
    required this.showGrid,
    required this.onToggleGrid,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact) ...[
          _IconButton(
            icon: Icons.edit_outlined,
            tooltip: '编辑图片',
            onTap: onEdit,
          ),
          const _ToolbarDivider(),
        ],
        _IconButton(
          icon: Icons.fit_screen_outlined,
          tooltip: '适应窗口 (⌘9)',
          onTap: cubit.zoomFit,
        ),
        _IconButton(
          icon: Icons.zoom_out,
          tooltip: '缩小 (⌘-)',
          onTap: cubit.zoomOut,
        ),
        _IconButton(
          icon: Icons.zoom_in,
          tooltip: '放大 (⌘+)',
          onTap: cubit.zoomIn,
        ),
        if (!compact) ...[
          const _ToolbarDivider(),
          _IconButton(
            icon: Icons.rotate_left,
            tooltip: '逆时针旋转 (⇧⌘R)',
            onTap: cubit.rotateCounterClockwise,
          ),
          _IconButton(
            icon: Icons.rotate_right,
            tooltip: '顺时针旋转 (⌘R)',
            onTap: cubit.rotateClockwise,
          ),
          const _ToolbarDivider(),
        ],
        // 更多菜单
        PopupMenuButton<String>(
          key: const ValueKey('viewer-more-menu'),
          constraints: const BoxConstraints.tightFor(width: 248),
          menuPadding: const EdgeInsets.all(6),
          position: PopupMenuPosition.under,
          offset: const Offset(0, 7),
          surfaceTintColor: Colors.transparent,
          clipBehavior: Clip.antiAlias,
          popUpAnimationStyle: MediaQuery.disableAnimationsOf(context)
              ? AnimationStyle.noAnimation
              : const AnimationStyle(
                  duration: Duration(milliseconds: 150),
                  reverseDuration: Duration(milliseconds: 100),
                  curve: Curves.easeOutCubic,
                ),
          padding: EdgeInsets.zero,
          tooltip: '更多操作',
          color: XPhotoTheme.elevated,
          elevation: 8,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: const BorderSide(color: XPhotoTheme.border, width: .5),
          ),
          onSelected: (value) {
            switch (value) {
              case 'edit':
                onEdit();
              case 'folder':
                onFolderActions();
              case 'jump':
                onJump();
              case 'info':
                onInfo();
              case 'grid':
                onToggleGrid();
              case 'fullscreen':
                onToggleFullScreen();
              case 'copy':
                cubit.copyToClipboard();
              case 'originalsize':
                cubit.zoomOriginal();
              case 'rotateCounterClockwise':
                cubit.rotateCounterClockwise();
              case 'rotateClockwise':
                cubit.rotateClockwise();
              case 'sortName':
                unawaited(cubit.setSortOrder(SortOrder.name));
              case 'sortDate':
                unawaited(cubit.setSortOrder(SortOrder.date));
              case 'sortSize':
                unawaited(cubit.setSortOrder(SortOrder.size));
              case 'sortDirection':
                unawaited(
                  cubit.setSortOrder(
                    state.sortOrder,
                    ascending: !state.sortAscending,
                  ),
                );
              case 'filmstrip':
                cubit.toggleFilmstrip();
              case 'delete':
                onDelete();
            }
          },
          itemBuilder: (_) => [
            if (compact) ...[
              _moreItem('edit', '编辑图片', Icons.edit_outlined),
              _moreItem(
                'rotateCounterClockwise',
                '逆时针旋转',
                Icons.rotate_left,
                shortcut: '⇧⌘R',
              ),
              _moreItem(
                'rotateClockwise',
                '顺时针旋转',
                Icons.rotate_right,
                shortcut: '⌘R',
              ),
              const PopupMenuDivider(
                height: 9,
                thickness: .5,
                indent: 4,
                endIndent: 4,
                color: XPhotoTheme.border,
              ),
            ],
            _moreItem(
              'originalsize',
              '原始大小',
              Icons.aspect_ratio,
              shortcut: '⌘0',
            ),
            _moreItem(
              'copy',
              '复制图片',
              Icons.content_copy_outlined,
              shortcut: '⌘C',
            ),
            const PopupMenuDivider(
              height: 9,
              thickness: .5,
              indent: 4,
              endIndent: 4,
              color: XPhotoTheme.border,
            ),
            PopupMenuItem<String>(
              enabled: false,
              height: 24,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '排序方式',
                      style: TextStyle(
                        color: XPhotoTheme.secondary,
                        fontSize: 10,
                      ),
                    ),
                  ),
                  Text(
                    state.sortAscending ? '升序' : '降序',
                    style: const TextStyle(
                      color: XPhotoTheme.secondary,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
            _moreItem(
              'sortName',
              '按名称排序',
              Icons.sort_by_alpha,
              checked: state.sortOrder == SortOrder.name,
            ),
            _moreItem(
              'sortDate',
              '按修改时间排序',
              Icons.schedule_outlined,
              checked: state.sortOrder == SortOrder.date,
            ),
            _moreItem(
              'sortSize',
              '按文件大小排序',
              Icons.data_usage_outlined,
              checked: state.sortOrder == SortOrder.size,
            ),
            _moreItem(
              'sortDirection',
              state.sortAscending ? '改为降序排列' : '改为升序排列',
              Icons.swap_vert,
            ),
            const PopupMenuDivider(
              height: 9,
              thickness: .5,
              indent: 4,
              endIndent: 4,
              color: XPhotoTheme.border,
            ),
            _moreItem('folder', '文件夹…', Icons.folder_open_outlined),
            _moreItem('info', '图片信息', Icons.info_outline),
            if (state.totalCount > 1) ...[
              _moreItem('jump', '跳转到图片…', Icons.search_rounded),
              _moreItem(
                'grid',
                showGrid ? '返回单图查看' : '缩略图网格',
                Icons.grid_view_rounded,
                checked: showGrid,
              ),
              _moreItem(
                'filmstrip',
                '显示缩略图',
                Icons.view_carousel_outlined,
                shortcut: 'Space',
                checked: state.filmstripVisible,
              ),
            ],
            _moreItem(
              'fullscreen',
              state.isFullScreen ? '退出全屏' : '全屏',
              state.isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
              shortcut: 'F',
            ),
            const PopupMenuDivider(
              height: 9,
              thickness: .5,
              indent: 4,
              endIndent: 4,
              color: XPhotoTheme.border,
            ),
            _moreItem(
              'delete',
              '移入废纸篓',
              Icons.delete_outline,
              destructive: true,
            ),
          ],
          child: const _ToolbarTarget(
            child: SizedBox(
              width: 30,
              child: Icon(
                Icons.more_horiz,
                color: XPhotoTheme.secondary,
                size: 18,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Keep the icon, title, shortcut and selection in consistent columns.
PopupMenuItem<String> _moreItem(
  String value,
  String label,
  IconData icon, {
  String? shortcut,
  bool? checked,
  bool destructive = false,
}) => PopupMenuItem<String>(
  key: ValueKey('more-$value'),
  value: value,
  height: 30,
  padding: const EdgeInsets.symmetric(horizontal: 10),
  child: Semantics(
    checked: checked,
    child: Row(
      children: [
        Icon(
          icon,
          size: 16,
          color: destructive ? XPhotoTheme.danger : XPhotoTheme.secondary,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w400,
              color: destructive ? XPhotoTheme.danger : XPhotoTheme.text,
            ),
          ),
        ),
        if (shortcut != null) ...[
          const SizedBox(width: 12),
          Text(
            shortcut,
            style: const TextStyle(color: XPhotoTheme.secondary, fontSize: 11),
          ),
        ],
        const SizedBox(width: 10),
        SizedBox(
          width: 14,
          child: checked == true
              ? const Icon(
                  Icons.check_rounded,
                  size: 14,
                  color: XPhotoTheme.accent,
                )
              : null,
        ),
      ],
    ),
  ),
);

class _IconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _IconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        child: _ToolbarTarget(
          onTap: onTap,
          child: SizedBox(
            width: 30,
            child: Icon(icon, color: XPhotoTheme.secondary, size: 18),
          ),
        ),
      ),
    );
  }
}

class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(horizontal: 6),
    child: SizedBox(
      width: .5,
      height: 16,
      child: ColoredBox(color: XPhotoTheme.border),
    ),
  );
}

class _ToolbarTarget extends StatefulWidget {
  const _ToolbarTarget({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_ToolbarTarget> createState() => _ToolbarTargetState();
}

class _ToolbarTargetState extends State<_ToolbarTarget> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: _hovered ? XPhotoTheme.elevated : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          canRequestFocus: widget.onTap != null,
          borderRadius: BorderRadius.circular(6),
          hoverColor: Colors.transparent,
          highlightColor: XPhotoTheme.border,
          child: SizedBox(height: 30, child: Center(child: widget.child)),
        ),
      ),
    ),
  );
}
