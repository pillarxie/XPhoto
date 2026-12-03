import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../core/constants/app_constants.dart';
import '../../core/platform/file_open_channel.dart';
import '../common/export_options_dialog.dart';
import '../../core/theme/xphoto_theme.dart';
import 'cubit.dart';
import 'state.dart';
import 'widgets/editor_canvas.dart';

class EditorPage extends StatelessWidget {
  const EditorPage({required this.onCancel, required this.onSaved, super.key});

  final VoidCallback onCancel;
  final ValueChanged<String> onSaved;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<EditorCubit, EditorState>(
      listenWhen: (previous, current) =>
          previous.savedPath != current.savedPath ||
          previous.errorMessage != current.errorMessage,
      listener: (context, state) {
        if (state.savedPath case final path?) {
          onSaved(path);
          return;
        }
        if (state.errorMessage case final message?) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(message)));
        }
      },
      builder: (context, state) {
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): context
                .read<EditorCubit>()
                .undo,
            const SingleActivator(
              LogicalKeyboardKey.keyZ,
              meta: true,
              shift: true,
            ): context
                .read<EditorCubit>()
                .redo,
            const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
                unawaited(context.read<EditorCubit>().save()),
            const SingleActivator(
              LogicalKeyboardKey.keyS,
              meta: true,
              shift: true,
            ): () => unawaited(
              context.read<EditorCubit>().save(chooseLocation: true),
            ),
            const SingleActivator(LogicalKeyboardKey.keyC, meta: true): () =>
                unawaited(_copyResult(context)),
            const SingleActivator(LogicalKeyboardKey.delete): context
                .read<EditorCubit>()
                .deleteAnnotation,
            const SingleActivator(LogicalKeyboardKey.backspace): context
                .read<EditorCubit>()
                .deleteAnnotation,
            const SingleActivator(LogicalKeyboardKey.enter): context
                .read<EditorCubit>()
                .applyCrop,
            const SingleActivator(LogicalKeyboardKey.escape): () {
              final cubit = context.read<EditorCubit>();
              if (cubit.state.cropSelection != null) {
                cubit.cancelCrop();
              } else {
                _requestCancel(context);
              }
            },
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: XPhotoTheme.canvas,
              body: Column(
                children: [
                  _EditorTopBar(
                    state: state,
                    onCancel: () => _requestCancel(context),
                    onCopy: () => unawaited(_copyResult(context)),
                    onExportOptions: () =>
                        unawaited(_exportWithSettings(context)),
                  ),
                  if (p.extension(state.sourcePath).toLowerCase() == '.gif')
                    const _FormatNotice(message: 'GIF 动画将保存为静态 PNG 图片'),
                  Expanded(
                    child: state.isLoading
                        ? const Center(
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : state.document == null
                        ? Center(
                            child: Text(
                              state.errorMessage ?? '无法加载图片',
                              style: const TextStyle(
                                color: XPhotoTheme.secondary,
                              ),
                            ),
                          )
                        : EditorCanvas(
                            onRequestText: (position) =>
                                unawaited(_requestText(context, position)),
                          ),
                  ),
                  if (!state.isLoading && state.document != null)
                    _EditorToolBar(
                      state: state,
                      onWatermark: () => unawaited(_requestWatermark(context)),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _exportWithSettings(BuildContext context) async {
    final options = await chooseExportOptions(context);
    if (options == null || !context.mounted) return;
    try {
      final directory = await FileOpenChannel.chooseExportDirectory();
      if (directory != null && context.mounted) {
        await context.read<EditorCubit>().save(
          exportOptions: options,
          exportDirectory: directory,
        );
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('无法选择导出位置：$error')));
      }
    }
  }

  Future<void> _copyResult(BuildContext context) async {
    final copied = await context.read<EditorCubit>().copyResult();
    if (copied && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已复制编辑结果')));
    }
  }

  void _requestCancel(BuildContext context) {
    final state = context.read<EditorCubit>().state;
    if (state.isSaving) return;
    onCancel();
  }

  Future<void> _requestText(BuildContext context, Offset position) async {
    final value = await _textDialog(context, title: '添加文字批注');
    if (value != null && context.mounted) {
      context.read<EditorCubit>().addText(value, position);
    }
  }

  Future<void> _requestWatermark(BuildContext context) async {
    final value = await _textDialog(context, title: '添加文字水印');
    if (value != null && context.mounted) {
      context.read<EditorCubit>().setWatermark(value);
    }
  }

  Future<String?> _textDialog(
    BuildContext context, {
    required String title,
  }) async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLines: 3,
            decoration: const InputDecoration(hintText: '输入文字'),
            onSubmitted: (value) {
              if (value.trim().isNotEmpty) Navigator.pop(dialogContext, value);
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final value = controller.text.trim();
                if (value.isNotEmpty) Navigator.pop(dialogContext, value);
              },
              child: const Text('添加'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }
}

class _EditorTopBar extends StatelessWidget {
  const _EditorTopBar({
    required this.state,
    required this.onCancel,
    required this.onCopy,
    required this.onExportOptions,
  });

  final EditorState state;
  final VoidCallback onCancel;
  final VoidCallback onCopy;
  final VoidCallback onExportOptions;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        _buildToolbar(context, constraints.maxWidth < 340),
  );

  Widget _buildToolbar(BuildContext context, bool narrow) {
    final cubit = context.read<EditorCubit>();
    return Container(
      key: const ValueKey('editor-toolbar'),
      height: AppConstants.toolbarHeight,
      padding: EdgeInsets.only(left: narrow ? 16 : 76, right: narrow ? 4 : 12),
      decoration: const BoxDecoration(
        color: XPhotoTheme.chrome,
        border: Border(
          bottom: BorderSide(color: XPhotoTheme.border, width: .5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: DragToMoveArea(
              child: SizedBox(
                height: double.infinity,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.basename(state.sourcePath),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: XPhotoTheme.text,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      state.isDirty ? '编辑 · 未保存' : '编辑照片',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: XPhotoTheme.secondary,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(width: narrow ? 2 : 8),
          _HistoryButton(
            tooltip: '撤销 (⌘Z)',
            icon: Icons.undo_rounded,
            onPressed: state.canUndo ? cubit.undo : null,
          ),
          _HistoryButton(
            tooltip: '重做 (⇧⌘Z)',
            icon: Icons.redo_rounded,
            onPressed: state.canRedo ? cubit.redo : null,
          ),
          if (!narrow)
            _HistoryButton(
              tooltip: '复制编辑结果 (⌘C)',
              icon: Icons.content_copy_rounded,
              onPressed:
                  state.isSaving || state.isCopying || state.document == null
                  ? null
                  : onCopy,
            ),
          SizedBox(width: narrow ? 2 : 8),
          TextButton(
            onPressed: state.isSaving ? null : onCancel,
            style: TextButton.styleFrom(
              foregroundColor: XPhotoTheme.secondary,
              minimumSize: const Size(44, 28),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(fontSize: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),
            ),
            child: const Text('取消'),
          ),
          SizedBox(width: narrow ? 2 : 6),
          FilledButton(
            key: const ValueKey('editor-save'),
            onPressed: state.isSaving || state.document == null
                ? null
                : () => unawaited(cubit.save()),
            style: FilledButton.styleFrom(
              backgroundColor: XPhotoTheme.accent,
              foregroundColor: XPhotoTheme.canvas,
              minimumSize: Size(narrow ? 66 : 82, 28),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),
            ),
            child: state.isSaving
                ? const SizedBox.square(
                    dimension: 13,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  )
                : const Text('导出 PNG'),
          ),
          _HistoryButton(
            tooltip: '导出到… (⇧⌘S)',
            icon: Icons.drive_file_move_outline,
            onPressed: state.isSaving || state.document == null
                ? null
                : () => unawaited(cubit.save(chooseLocation: true)),
          ),
          if (!narrow)
            _HistoryButton(
              tooltip: '导出设置…',
              icon: Icons.tune,
              onPressed: state.isSaving || state.document == null
                  ? null
                  : onExportOptions,
            ),
        ],
      ),
    );
  }
}

class _HistoryButton extends StatelessWidget {
  const _HistoryButton({
    required this.tooltip,
    required this.icon,
    this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    icon: Icon(icon, size: 16),
    style: IconButton.styleFrom(
      foregroundColor: XPhotoTheme.secondary,
      disabledForegroundColor: XPhotoTheme.muted,
      minimumSize: const Size(28, 28),
      maximumSize: const Size(28, 28),
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
    ),
  );
}

class _EditorToolBar extends StatelessWidget {
  const _EditorToolBar({required this.state, required this.onWatermark});

  final EditorState state;
  final VoidCallback onWatermark;

  String get _hint => switch (state.activeTool) {
    EditorTool.crop => '拖动建立选区，调整后按回车裁剪',
    EditorTool.text => '点击图片，添加文字批注',
    EditorTool.circle => '在图片上拖动，圈出重点',
    EditorTool.mosaic => '在图片上涂抹，隐藏细节',
    EditorTool.select => '点击选中标注，拖动移动，Delete 删除',
    EditorTool.arrow => '从起点拖向需要指出的位置',
    EditorTool.rectangle => '拖动画出矩形框',
    EditorTool.cover => '拖动添加实色遮挡',
  };

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<EditorCubit>();
    return Container(
      key: const ValueKey('editor-toolbox'),
      decoration: const BoxDecoration(
        color: XPhotoTheme.chrome,
        border: Border(top: BorderSide(color: XPhotoTheme.border, width: .5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 72,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: MediaQuery.sizeOf(context).width,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _ToolButton(
                      icon: Icons.crop_rounded,
                      label: '裁剪',
                      selected: state.activeTool == EditorTool.crop,
                      onTap: () => cubit.selectTool(EditorTool.crop),
                    ),
                    _ToolButton(
                      icon: Icons.rotate_left_rounded,
                      label: '左转',
                      tooltip: '左转 90°',
                      onTap: cubit.rotateCounterClockwise,
                    ),
                    _ToolButton(
                      icon: Icons.rotate_right_rounded,
                      label: '右转',
                      tooltip: '右转 90°',
                      onTap: cubit.rotateClockwise,
                    ),
                    const _ToolDivider(),
                    _ToolButton(
                      icon: Icons.text_fields_rounded,
                      label: '批注',
                      selected: state.activeTool == EditorTool.text,
                      onTap: () => cubit.selectTool(EditorTool.text),
                    ),
                    _ToolButton(
                      icon: Icons.circle_outlined,
                      label: '画圈',
                      selected: state.activeTool == EditorTool.circle,
                      onTap: () => cubit.selectTool(EditorTool.circle),
                    ),
                    _ToolButton(
                      icon: Icons.grid_on_rounded,
                      label: '马赛克',
                      selected: state.activeTool == EditorTool.mosaic,
                      onTap: () => cubit.selectTool(EditorTool.mosaic),
                    ),
                    const _ToolDivider(),
                    for (final (tool, icon, label) in [
                      (EditorTool.select, Icons.near_me_outlined, '选择'),
                      (EditorTool.arrow, Icons.north_east_rounded, '箭头'),
                      (EditorTool.rectangle, Icons.rectangle_outlined, '矩形'),
                      (EditorTool.cover, Icons.visibility_off_outlined, '实色遮挡'),
                    ])
                      _ToolButton(
                        icon: icon,
                        label: label,
                        selected: state.activeTool == tool,
                        onTap: () => cubit.selectTool(tool),
                      ),
                    const _ToolDivider(),
                    _ToolButton(
                      icon: Icons.branding_watermark_outlined,
                      label: '水印',
                      onTap: onWatermark,
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, .16),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: Row(
                key: ValueKey(state.activeTool),
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ToolGestureDemo(
                    key: ValueKey('gesture-${state.activeTool.name}'),
                    tool: state.activeTool,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _hint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: XPhotoTheme.secondary,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolGestureDemo extends StatelessWidget {
  const _ToolGestureDemo({required this.tool, super.key});

  final EditorTool tool;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: '工具操作演示',
      image: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: reducedMotion ? 1 : 0, end: 1),
        duration: reducedMotion
            ? Duration.zero
            : const Duration(milliseconds: 1000),
        curve: Curves.easeInOutCubic,
        builder: (context, progress, child) => CustomPaint(
          size: const Size(44, 24),
          painter: _ToolGesturePainter(tool: tool, progress: progress),
        ),
      ),
    );
  }
}

class _ToolGesturePainter extends CustomPainter {
  const _ToolGesturePainter({required this.tool, required this.progress});

  final EditorTool tool;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(.5),
      const Radius.circular(4),
    );
    canvas.drawRRect(frame, Paint()..color = XPhotoTheme.canvas);
    canvas.drawRRect(
      frame,
      Paint()
        ..color = XPhotoTheme.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = .7,
    );
    const start = Offset(9, 6);
    final pointer = Offset.lerp(start, const Offset(32, 17), progress)!;
    final selection = Rect.fromPoints(start, pointer);
    final ink = Paint()
      ..color = XPhotoTheme.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    switch (tool) {
      case EditorTool.crop ||
          EditorTool.rectangle ||
          EditorTool.cover ||
          EditorTool.select:
        canvas.drawRect(selection, ink);
      case EditorTool.arrow:
        canvas.drawLine(start, pointer, ink);
      case EditorTool.circle:
        canvas.drawOval(selection, ink);
      case EditorTool.mosaic:
        final paint = Paint()..color = XPhotoTheme.accent.withValues(alpha: .6);
        for (var i = 0; i < 6; i++) {
          if (i / 6 > progress) break;
          final point = Offset.lerp(start, const Offset(31, 16), i / 5)!;
          canvas.drawRect(
            Rect.fromCenter(center: point, width: 4, height: 6),
            paint,
          );
        }
      case EditorTool.text:
        final text = TextPainter(
          text: TextSpan(
            text: 'T',
            style: TextStyle(
              color: XPhotoTheme.accent.withValues(alpha: progress),
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        text.paint(canvas, const Offset(14, 3));
        text.dispose();
    }
    final cursor = Path()
      ..moveTo(pointer.dx, pointer.dy)
      ..lineTo(pointer.dx + 1, pointer.dy + 7)
      ..lineTo(pointer.dx + 3, pointer.dy + 5)
      ..lineTo(pointer.dx + 6, pointer.dy + 5)
      ..close();
    canvas.drawPath(cursor, Paint()..color = XPhotoTheme.text);
  }

  @override
  bool shouldRepaint(covariant _ToolGesturePainter oldDelegate) =>
      tool != oldDelegate.tool || progress != oldDelegate.progress;
}

class _ToolDivider extends StatelessWidget {
  const _ToolDivider();

  @override
  Widget build(BuildContext context) => Container(
    width: .5,
    height: 24,
    margin: const EdgeInsets.symmetric(horizontal: 8),
    color: XPhotoTheme.border,
  );
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final String? tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    return Tooltip(
      message: tooltip ?? label,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: selected ? XPhotoTheme.elevated : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: selected
                  ? XPhotoTheme.accent.withValues(alpha: .28)
                  : Colors.transparent,
              width: .5,
            ),
          ),
          child: Semantics(
            selected: selected,
            child: TextButton(
              onPressed: onTap,
              style: TextButton.styleFrom(
                foregroundColor: selected
                    ? XPhotoTheme.text
                    : XPhotoTheme.secondary,
                overlayColor: XPhotoTheme.accent.withValues(alpha: .12),
                minimumSize: const Size(44, 50),
                maximumSize: const Size(44, 50),
                padding: EdgeInsets.zero,
                animationDuration: duration,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedScale(
                    scale: selected ? 1.08 : 1,
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    child: Icon(icon, size: 19),
                  ),
                  const SizedBox(height: 5),
                  Text(label, style: const TextStyle(fontSize: 10)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FormatNotice extends StatelessWidget {
  const _FormatNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: XPhotoTheme.elevated,
    padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 12),
    child: Text(
      message,
      textAlign: TextAlign.center,
      style: const TextStyle(color: XPhotoTheme.secondary, fontSize: 11),
    ),
  );
}
