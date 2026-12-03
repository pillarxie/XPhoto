import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../../core/constants/app_constants.dart';
import '../../core/platform/file_open_channel.dart';
import '../../core/theme/xphoto_theme.dart';
import '../../core/utils/key_binding.dart';
import '../../model/entities/image_item.dart';
import '../common/export_options_dialog.dart';
import '../editor/cubit.dart' as editor;
import '../editor/view.dart';
import 'cubit.dart';
import 'state.dart';
import 'widgets/controls_overlay.dart';
import 'widgets/filmstrip_bar.dart';
import 'widgets/image_canvas.dart';
import 'widgets/image_grid.dart';
import 'widgets/image_comparison.dart';
import 'widgets/batch_export_dialog.dart';

/// 主查看页面。
class ViewerPage extends StatefulWidget {
  const ViewerPage({super.key});

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> with WindowListener {
  bool _deleteDialogOpen = false;
  bool _nativeDragHovering = false;
  bool _enteringEditor = false;
  editor.EditorCubit? _editorCubit;
  ViewerCubit? _viewerCubit;
  Future<void> _windowGuardUpdate = Future.value();
  late final AppLifecycleListener _lifecycle;
  bool _leavingEditor = false;
  bool _exportForExit = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        if (_enteringEditor) return AppExitResponse.cancel;
        if (_editorCubit == null) return AppExitResponse.exit;
        final canLeave = await _confirmEditorExit('导出并退出');
        return canLeave ? AppExitResponse.exit : AppExitResponse.cancel;
      },
    );
    FileOpenChannel.registerCommandListener(_handleViewerCommand);
    FileOpenChannel.registerDragHoverListener(_handleDragHoverChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncFullScreen());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _viewerCubit ??= context.read<ViewerCubit>();
  }

  @override
  void dispose() {
    unawaited(_editorCubit?.close());
    _viewerCubit?.finishEditingSession();
    unawaited(_setEditorWindowGuard(false));
    _lifecycle.dispose();
    FileOpenChannel.clearDragHoverListener();
    FileOpenChannel.clearCommandListener();
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editorCubit = _editorCubit;
    if (editorCubit != null) {
      return BlocProvider<editor.EditorCubit>.value(
        value: editorCubit,
        child: EditorPage(
          onCancel: () => unawaited(_requestLeaveEditor()),
          onSaved: (path) {
            if (!_exportForExit) unawaited(_finishEditing(path));
          },
        ),
      );
    }
    return BlocListener<ViewerCubit, ViewerState>(
      listenWhen: (previous, current) =>
          current.feedbackMessage != null &&
          previous.feedbackMessage != current.feedbackMessage,
      listener: (context, state) {
        final message = state.feedbackMessage;
        if (message == null) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(message, textAlign: TextAlign.center),
              width: 220,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(milliseconds: 1400),
            ),
          );
        context.read<ViewerCubit>().clearFeedback();
      },
      child: CallbackShortcuts(
        bindings: _buildBindings(),
        child: Focus(
          autofocus: true,
          child: _ViewerBody(
            onToggleFullScreen: () => unawaited(_toggleFullScreen()),
            onDelete: () => unawaited(_confirmMoveToTrash()),
            onOpen: () => unawaited(_openFromPanel()),
            onEdit: () => unawaited(_enterEditor()),
            nativeDragHovering: _nativeDragHovering,
          ),
        ),
      ),
    );
  }

  void _handleDragHoverChanged(bool isHovering) {
    if (!mounted || _nativeDragHovering == isHovering) return;
    setState(() => _nativeDragHovering = isHovering);
  }

  void _handleViewerCommand(ViewerCommand command) {
    if (!mounted) return;
    if (_editorCubit != null) {
      if (command == ViewerCommand.closeWindow) {
        unawaited(_requestLeaveEditor(closeWindow: true));
      }
      return;
    }
    final cubit = context.read<ViewerCubit>();
    switch (command) {
      case ViewerCommand.open:
        unawaited(_openFromPanel());
      case ViewerCommand.closeWindow:
        unawaited(windowManager.close());
      case ViewerCommand.revealInFinder:
        unawaited(_revealCurrentInFinder());
      case ViewerCommand.moveToTrash:
        unawaited(_confirmMoveToTrash());
      case ViewerCommand.previousImage:
        cubit.goPrevious();
      case ViewerCommand.nextImage:
        cubit.goNext();
      case ViewerCommand.zoomIn:
        cubit.zoomIn();
      case ViewerCommand.zoomOut:
        cubit.zoomOut();
      case ViewerCommand.zoomOriginal:
        cubit.zoomOriginal();
      case ViewerCommand.zoomFit:
        cubit.zoomFit();
      case ViewerCommand.toggleFilmstrip:
        cubit.toggleFilmstrip();
      case ViewerCommand.toggleFullScreen:
        unawaited(_toggleFullScreen());
      case ViewerCommand.rotateCounterClockwise:
        cubit.rotateCounterClockwise();
      case ViewerCommand.rotateClockwise:
        cubit.rotateClockwise();
      case ViewerCommand.copyImage:
        unawaited(cubit.copyToClipboard());
      case ViewerCommand.copyPath:
        unawaited(cubit.copyPathToClipboard());
      case ViewerCommand.showKeyboardShortcuts:
        unawaited(_showKeyboardShortcuts());
    }
  }

  Map<ShortcutActivator, VoidCallback> _buildBindings() {
    final cubit = context.read<ViewerCubit>();
    final bindings = <ShortcutActivator, VoidCallback>{};

    void bind(Set<ShortcutActivator> keys, VoidCallback action) {
      for (final key in keys) {
        bindings[key] = action;
      }
    }

    bind(KeyBinding.nextImage, cubit.goNext);
    bind(KeyBinding.previousImage, cubit.goPrevious);
    bind(KeyBinding.firstImage, cubit.goFirst);
    bind(KeyBinding.lastImage, cubit.goLast);
    bind(KeyBinding.zoomIn, cubit.zoomIn);
    bind(KeyBinding.zoomOut, cubit.zoomOut);
    bind(KeyBinding.zoomOriginal, cubit.zoomOriginal);
    bind(KeyBinding.zoomFit, cubit.zoomFit);
    bind(KeyBinding.rotateClockwise, cubit.rotateClockwise);
    bind(KeyBinding.rotateCounterClockwise, cubit.rotateCounterClockwise);
    bind(KeyBinding.toggleFilmstrip, cubit.toggleFilmstrip);
    bind(KeyBinding.toggleFullScreen, () => unawaited(_toggleFullScreen()));
    bind(KeyBinding.copyToClipboard, () => unawaited(cubit.copyToClipboard()));
    bind(
      KeyBinding.copyPathToClipboard,
      () => unawaited(cubit.copyPathToClipboard()),
    );
    bind(KeyBinding.deleteFile, () => unawaited(_confirmMoveToTrash()));
    bind(KeyBinding.openFile, () => unawaited(_openFromPanel()));
    bind(KeyBinding.escape, () => unawaited(_handleEscape()));
    bind(KeyBinding.closeWindow, () => unawaited(windowManager.close()));
    return bindings;
  }

  Future<void> _enterEditor() async {
    if (_editorCubit != null || _enteringEditor) return;
    final viewerCubit = context.read<ViewerCubit>();
    final image = viewerCubit.state.currentImage;
    if (image == null || viewerCubit.state.errorMessage != null) return;
    _enteringEditor = true;
    viewerCubit.beginEditingSession();
    await _setEditorWindowGuard(true);
    if (!mounted) {
      viewerCubit.finishEditingSession();
      return;
    }
    setState(() {
      _enteringEditor = false;
      _editorCubit = editor.EditorCubit(
        sourcePath: image.path,
        loadImage: viewerCubit.loadMainImage,
      );
    });
  }

  Future<bool> _confirmEditorExit(String exportAction) async {
    final cubit = _editorCubit;
    if (cubit == null) return true;
    if (cubit.state.isSaving || _leavingEditor) return false;
    if (!cubit.state.isDirty) return true;
    _leavingEditor = true;
    try {
      final choice = await showDialog<_EditorExitChoice>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('放弃编辑？'),
          content: const Text('此图片还有未导出的编辑。你可以导出副本，或放弃本次编辑。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, _EditorExitChoice.discard),
              child: const Text('放弃'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, _EditorExitChoice.export),
              child: Text(exportAction),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return false;
      if (choice == _EditorExitChoice.discard) return true;
      _exportForExit = true;
      await cubit.save(chooseLocation: true);
      return cubit.state.savedPath != null;
    } finally {
      _exportForExit = false;
      _leavingEditor = false;
    }
  }

  Future<void> _requestLeaveEditor({bool closeWindow = false}) async {
    final cubit = _editorCubit;
    if (cubit == null) return;
    final viewerCubit = context.read<ViewerCubit>();
    if (!await _confirmEditorExit(closeWindow ? '导出并关闭' : '导出并返回') ||
        !mounted) {
      return;
    }
    if (cubit.state.savedPath case final path?) {
      if (!closeWindow) {
        await _finishEditing(path);
        return;
      }
    }

    setState(() => _editorCubit = null);
    await cubit.close();
    final pendingPath = viewerCubit.finishEditingSession();
    await _setEditorWindowGuard(false);
    if (!mounted) return;
    if (closeWindow) {
      if (pendingPath != null && viewerCubit.pendingExternalSelection != null) {
        await _resolveDeferredSelection(false);
      }
      await windowManager.close();
      return;
    }
    await _offerPendingExternalPath(pendingPath);
  }

  Future<void> _finishEditing(String path) async {
    final editorCubit = _editorCubit;
    if (editorCubit == null) return;
    setState(() => _editorCubit = null);
    await editorCubit.close();
    if (!mounted) return;
    final viewerCubit = context.read<ViewerCubit>();
    final pendingPath = viewerCubit.finishEditingSession();
    await _setEditorWindowGuard(false);
    if (!mounted) return;
    await viewerCubit.openEditedImage(path);
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('已导出 ${p.basename(path)}\n${p.dirname(path)}'),
            width: 520,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 7),
            action: SnackBarAction(
              label: '在 Finder 中显示',
              onPressed: () async {
                try {
                  await FileOpenChannel.revealInFinder(path);
                } catch (error) {
                  if (mounted) {
                    viewerCubit.showError(
                      '无法在 Finder 中显示：${safeErrorText(error)}',
                    );
                  }
                }
              },
            ),
          ),
        );
    }
    await _offerPendingExternalPath(pendingPath);
  }

  Future<void> _setEditorWindowGuard(bool enabled) async {
    _windowGuardUpdate = _windowGuardUpdate.then((_) async {
      try {
        await windowManager.setPreventClose(enabled);
      } on Exception {
        // The viewer can also run without the desktop window plugin.
      }
      try {
        await FileOpenChannel.setEditing(enabled);
      } on Exception {
        // The native file-open channel is available on macOS.
      }
    });
    await _windowGuardUpdate;
  }

  Future<void> _offerPendingExternalPath(String? path) async {
    if (path == null || !mounted) return;
    final shouldOpen = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('打开等待中的图片？'),
        content: Text('编辑期间收到打开“${p.basename(path)}”的请求。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('暂不打开'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('打开'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (shouldOpen == true) {
      final cubit = context.read<ViewerCubit>();
      final selection = cubit.pendingExternalSelection;
      if (selection == null) {
        cubit.init(path);
      } else {
        final granted = await _resolveDeferredSelection(true);
        if (granted != null && mounted) await cubit.openSelection(granted);
      }
    } else {
      if (context.read<ViewerCubit>().pendingExternalSelection != null) {
        await _resolveDeferredSelection(false);
      }
      if (!mounted) return;
      context.read<ViewerCubit>().showFeedback('已保留当前图片，未打开等待中的文件');
    }
  }

  Future<OpenSelection?> _resolveDeferredSelection(bool open) async {
    try {
      return await FileOpenChannel.resolveDeferredSelection(open);
    } catch (error) {
      if (mounted) {
        context.read<ViewerCubit>().showError(
          '无法处理等待中的文件：${safeErrorText(error)}',
        );
      }
      return null;
    }
  }

  @override
  void onWindowClose() {
    if (_editorCubit != null) {
      unawaited(_requestLeaveEditor(closeWindow: true));
    }
  }

  Future<void> _syncFullScreen() async {
    try {
      final value = await windowManager.isFullScreen();
      if (mounted) context.read<ViewerCubit>().setFullScreen(value);
    } catch (_) {
      // Widget tests and unsupported platforms do not provide window_manager.
    }
  }

  Future<void> _toggleFullScreen() async {
    final cubit = context.read<ViewerCubit>();
    try {
      final next = !await windowManager.isFullScreen();
      await windowManager.setFullScreen(next);
      if (mounted) cubit.setFullScreen(next);
    } catch (error) {
      if (mounted) cubit.showError('无法切换全屏：${safeErrorText(error)}');
    }
  }

  Future<void> _handleEscape() async {
    final cubit = context.read<ViewerCubit>();
    try {
      if (await windowManager.isFullScreen()) {
        await windowManager.setFullScreen(false);
        if (mounted) cubit.setFullScreen(false);
      }
    } catch (error) {
      if (mounted) cubit.showError('无法退出全屏：${safeErrorText(error)}');
    }
  }

  Future<void> _openFromPanel() async {
    final cubit = context.read<ViewerCubit>();
    try {
      final selection = await FileOpenChannel.openEmptySelectionPanel();
      if (selection != null && mounted) await cubit.openSelection(selection);
    } catch (error) {
      if (mounted) cubit.showError('无法打开：${safeErrorText(error)}');
    }
  }

  Future<void> _revealCurrentInFinder() async {
    final cubit = context.read<ViewerCubit>();
    final image = cubit.state.currentImage;
    if (image == null) return;
    try {
      await FileOpenChannel.revealInFinder(image.path);
    } catch (error) {
      if (mounted) cubit.showError('无法在 Finder 中显示：${safeErrorText(error)}');
    }
  }

  Future<void> _showKeyboardShortcuts() {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('键盘快捷键'),
        content: const Text(
          '打开  ⌘O\n关闭窗口  ⌘W\n上一张 / 下一张  ← / →\n'
          '第一张 / 最后一张  Home / End\n显示或隐藏胶片条  Space\n'
          '移入废纸篓  ⌘⌫\n放大 / 缩小  ⌘+ / ⌘-\n'
          '适应窗口  ⌘9\n原始大小  ⌘0\n旋转  ⌘R / ⇧⌘R\n'
          '复制图片  ⌘C\n复制路径  ⌥⌘C\n全屏  ⌃⌘F',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  @override
  void onWindowEnterFullScreen() =>
      context.read<ViewerCubit>().setFullScreen(true);

  @override
  void onWindowLeaveFullScreen() =>
      context.read<ViewerCubit>().setFullScreen(false);

  Future<void> _confirmMoveToTrash() async {
    final cubit = context.read<ViewerCubit>();
    final image = cubit.state.currentImage;
    if (image == null || _deleteDialogOpen) return;
    _deleteDialogOpen = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移入废纸篓？'),
        content: Text('确定要将“${image.fileName}”移入废纸篓吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('移入废纸篓'),
          ),
        ],
      ),
    );
    _deleteDialogOpen = false;
    if (confirmed == true && mounted) {
      await cubit.moveImageToTrash(image.path);
    }
  }
}

enum _EditorExitChoice { discard, export }

enum _FolderAction { browse, recent, refresh }

class _ViewerBody extends StatefulWidget {
  const _ViewerBody({
    required this.onToggleFullScreen,
    required this.onDelete,
    required this.onOpen,
    required this.onEdit,
    required this.nativeDragHovering,
  });

  final VoidCallback onToggleFullScreen;
  final VoidCallback onDelete;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final bool nativeDragHovering;

  @override
  State<_ViewerBody> createState() => _ViewerBodyState();
}

class _ViewerBodyState extends State<_ViewerBody> {
  Timer? _hideTimer;
  bool _controlsVisible = true;
  bool _showGrid = false;
  bool _authorizingDirectory = false;

  Future<void> _compare(List<ImageItem> images) async {
    final cubit = context.read<ViewerCubit>();
    await showDialog<void>(
      context: context,
      builder: (_) => ImageComparison(
        first: images[0],
        second: images[1],
        loadImage: cubit.loadMainImage,
      ),
    );
  }

  Future<void> _batchExport(List<ImageItem> images) async {
    final cubit = context.read<ViewerCubit>();
    final options = await chooseExportOptions(context, count: images.length);
    if (options == null || !mounted) return;
    try {
      final directory = await FileOpenChannel.chooseExportDirectory();
      if (directory == null || !mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => BatchExportDialog(
          images: images,
          directory: directory,
          options: options,
          loadImage: cubit.loadMainImage,
        ),
      );
    } catch (error) {
      if (mounted) cubit.showError('无法选择导出位置：${safeErrorText(error)}');
    }
  }

  Future<void> _showFolderActions() async {
    final action = await showDialog<_FolderAction>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('文件夹'),
        children: [
          for (final (option, label, icon) in [
            (_FolderAction.browse, '浏览所在文件夹', Icons.folder_open_outlined),
            (_FolderAction.recent, '最近文件夹…', Icons.history),
            (_FolderAction.refresh, '刷新文件夹', Icons.refresh),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, option),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 17),
                  const SizedBox(width: 12),
                  Text(label),
                ],
              ),
            ),
        ],
      ),
    );
    if (!mounted) return;
    switch (action) {
      case _FolderAction.browse:
        await _browseDirectory();
      case _FolderAction.recent:
        await _browseRecent();
      case _FolderAction.refresh:
        await context.read<ViewerCubit>().refreshDirectory();
      case null:
        break;
    }
  }

  Future<void> _browseRecent() async {
    final cubit = context.read<ViewerCubit>();
    try {
      final recent = await FileOpenChannel.recentDirectories();
      if (!mounted) return;
      final entry = await showDialog<RecentDirectory>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('最近文件夹'),
          content: SizedBox(
            width: 420,
            child: recent.isEmpty
                ? const Text('打开文件夹后，这里会保留上次的浏览位置。')
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 340),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final item in recent)
                          ListTile(
                            leading: const Icon(Icons.folder_outlined),
                            title: Text(
                              p.basename(item.directory),
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              item.directory,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.pop(context, item),
                          ),
                      ],
                    ),
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
      if (entry == null || !mounted) return;
      final directory = await FileOpenChannel.authorizeRecentDirectory(
        entry.directory,
      );
      if (!mounted) return;
      if (directory == null) {
        cubit.showError('未恢复文件夹访问权限，请重新打开该文件夹');
        return;
      }
      await cubit.openDirectories([directory], preferredPath: entry.image);
    } catch (error) {
      if (mounted) {
        cubit.showError('无法恢复最近文件夹，请重新打开文件夹：${safeErrorText(error)}');
      }
    }
  }

  Future<void> _browseDirectory() async {
    if (_authorizingDirectory) return;
    final cubit = context.read<ViewerCubit>();
    final path = cubit.state.currentImage?.path;
    if (path == null) return;
    _authorizingDirectory = true;
    try {
      if (await FileOpenChannel.authorizeDirectory(path) && mounted) {
        await cubit.rescanOpenedFileDirectory(path);
      }
    } catch (error) {
      if (mounted) cubit.showError('无法浏览图片所在文件夹：${safeErrorText(error)}');
    } finally {
      _authorizingDirectory = false;
    }
  }

  Future<void> _jumpToImage() async {
    final cubit = context.read<ViewerCubit>();
    final images = cubit.state.imageList;
    final target = await showDialog<String>(
      context: context,
      builder: (context) {
        var query = '';
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final number = int.tryParse(query);
            final items = images
                .asMap()
                .entries
                .where(
                  (entry) =>
                      query.isEmpty ||
                      entry.key + 1 == number ||
                      entry.value.fileName.toLowerCase().contains(query),
                )
                .toList();
            return AlertDialog(
              title: const Text('跳转到图片'),
              content: SizedBox(
                width: 400,
                height: 320,
                child: Column(
                  children: [
                    TextField(
                      autofocus: true,
                      decoration: const InputDecoration(hintText: '输入文件名或序号'),
                      onChanged: (value) => setDialogState(
                        () => query = value.trim().toLowerCase(),
                      ),
                      onSubmitted: (_) {
                        if (number != null &&
                            number > 0 &&
                            number <= images.length) {
                          Navigator.pop(context, images[number - 1].path);
                        } else if (items.isNotEmpty) {
                          Navigator.pop(context, items.first.value.path);
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: items.isEmpty
                          ? const Center(child: Text('没有匹配的图片'))
                          : ListView.builder(
                              itemCount: items.length,
                              itemBuilder: (context, index) {
                                final item = items[index];
                                return ListTile(
                                  dense: true,
                                  leading: Text('${item.key + 1}'),
                                  title: Text(
                                    item.value.fileName,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    p.basename(p.dirname(item.value.path)),
                                  ),
                                  onTap: () =>
                                      Navigator.pop(context, item.value.path),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
              ],
            );
          },
        );
      },
    );
    if (target != null && mounted) {
      final index = cubit.state.imageList.indexWhere(
        (image) => image.path == target,
      );
      if (index >= 0) {
        setState(() => _showGrid = false);
        cubit.goTo(index);
      }
    }
  }

  Future<void> _showImageInfo() async {
    final state = context.read<ViewerCubit>().state;
    final image = state.currentImage;
    if (image == null) return;
    final dimensions = state.imageSize;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(image.fileName),
        content: SizedBox(
          width: 410,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(p.dirname(image.path)),
              const SizedBox(height: 12),
              Text('格式  ${image.extension.toUpperCase()}'),
              if (dimensions != null)
                Text(
                  '尺寸  ${dimensions.width.round()} × ${dimensions.height.round()} px',
                ),
              Text('大小  ${image.fileSize} 字节'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  bool? _lastFullScreen;
  Offset? _lastPointerPosition;

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  void _revealControls() {
    _hideTimer?.cancel();
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _hideTimer = Timer(AppConstants.controlsAutoHideDelay, () {
      if (mounted) setState(() => _controlsVisible = false);
    });
  }

  void _handlePointerEnter(PointerEnterEvent event) {
    _lastPointerPosition = event.position;
    _revealControls();
  }

  void _handlePointerHover(PointerHoverEvent event) {
    if (_lastPointerPosition == event.position) return;
    _lastPointerPosition = event.position;
    _revealControls();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<ViewerCubit, ViewerState>(
      builder: (context, state) {
        if (_lastFullScreen != state.isFullScreen) {
          _lastFullScreen = state.isFullScreen;
          _hideTimer?.cancel();
          _controlsVisible = true;
          if (state.isFullScreen) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && context.read<ViewerCubit>().state.isFullScreen) {
                _revealControls();
              }
            });
          }
        }

        if (state.isLoading && !state.hasImages) {
          return Scaffold(
            backgroundColor: XPhotoTheme.canvas,
            body: Center(child: _OpeningStatus(path: state.openingPath)),
          );
        }

        if (!state.hasImages || state.currentImage == null) {
          return Scaffold(
            backgroundColor: XPhotoTheme.canvas,
            body: EmptyViewerState(
              message: state.errorMessage,
              onOpen: widget.onOpen,
              onRecent: () => unawaited(_browseRecent()),
              nativeDragHovering: widget.nativeDragHovering,
            ),
          );
        }

        final showFilmstrip = state.filmstripVisible && state.totalCount > 1;
        final toolbar = ControlsOverlay(
          onToggleFullScreen: widget.onToggleFullScreen,
          onDelete: widget.onDelete,
          onEdit: widget.onEdit,
          onFolderActions: () => unawaited(_showFolderActions()),
          onJump: () => unawaited(_jumpToImage()),
          onInfo: () => unawaited(_showImageInfo()),
          showGrid: _showGrid,
          onToggleGrid: () => setState(() => _showGrid = !_showGrid),
        );
        final showGrid = _showGrid && state.totalCount > 1;
        final canvas = showGrid
            ? ImageGrid(
                state: state,
                onCompare: (images) => unawaited(_compare(images)),
                onBatchExport: (images) => unawaited(_batchExport(images)),
                onOpen: (index) {
                  context.read<ViewerCubit>().goTo(index);
                  setState(() => _showGrid = false);
                },
              )
            : ImageCanvas(onDelete: widget.onDelete);
        final content = state.isFullScreen
            ? MouseRegion(
                key: const ValueKey('fullscreen-reveal-region'),
                onEnter: _handlePointerEnter,
                onHover: _handlePointerHover,
                child: Stack(
                  children: [
                    Positioned.fill(child: canvas),
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      child: _AutoHideControl(
                        visible: _controlsVisible || showGrid,
                        child: toolbar,
                      ),
                    ),
                    if (showFilmstrip && !showGrid)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: _AutoHideControl(
                          visible: _controlsVisible,
                          child: const FilmstripBar(),
                        ),
                      ),
                  ],
                ),
              )
            : Column(
                children: [
                  toolbar,
                  Expanded(
                    child: SizedBox.expand(
                      key: const ValueKey('viewer-canvas-region'),
                      child: canvas,
                    ),
                  ),
                  if (showFilmstrip && !showGrid) const FilmstripBar(),
                ],
              );

        return Scaffold(
          backgroundColor: XPhotoTheme.canvas,
          body: Stack(
            children: [
              Positioned.fill(child: content),
              if (state.isLoading)
                Positioned(
                  top: AppConstants.toolbarHeight + 8,
                  right: 16,
                  child: _OpeningStatus(path: state.openingPath),
                ),
              if (state.errorMessage case final message?)
                Positioned(
                  left: 16,
                  right: 16,
                  top: state.isFullScreen ? 8 : AppConstants.toolbarHeight + 8,
                  child: Material(
                    color: XPhotoTheme.elevated,
                    borderRadius: BorderRadius.circular(6),
                    child: ListTile(
                      dense: true,
                      leading: const Icon(
                        Icons.error_outline,
                        color: XPhotoTheme.danger,
                      ),
                      title: Text(message),
                      trailing: IconButton(
                        tooltip: '关闭错误提示',
                        onPressed: context.read<ViewerCubit>().clearError,
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _OpeningStatus extends StatelessWidget {
  const _OpeningStatus({required this.path});

  final String? path;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: XPhotoTheme.elevated,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  path == null ? '正在打开…' : '正在读取 ${p.basename(path!)}…',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AutoHideControl extends StatelessWidget {
  const _AutoHideControl({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 220),
        opacity: visible ? 1 : 0,
        child: child,
      ),
    );
  }
}

class EmptyViewerState extends StatefulWidget {
  const EmptyViewerState({
    required this.message,
    required this.onOpen,
    required this.nativeDragHovering,
    this.onRecent,
    super.key,
  });

  final String? message;
  final VoidCallback onOpen;
  final VoidCallback? onRecent;
  final bool nativeDragHovering;

  @override
  State<EmptyViewerState> createState() => _EmptyViewerStateState();
}

class _EmptyViewerStateState extends State<EmptyViewerState> {
  bool _dragHovering = false;

  @override
  Widget build(BuildContext context) {
    final dragHovering = widget.nativeDragHovering || _dragHovering;
    return DragTarget<String>(
      onWillAcceptWithDetails: (_) {
        setState(() => _dragHovering = true);
        return true;
      },
      onLeave: (_) => setState(() => _dragHovering = false),
      onAcceptWithDetails: (details) {
        setState(() => _dragHovering = false);
        context.read<ViewerCubit>().init(details.data);
      },
      builder: (context, _, _) => ColoredBox(
        color: XPhotoTheme.canvas,
        child: Column(
          children: [
            DragToMoveArea(
              child: Container(
                height: AppConstants.toolbarHeight,
                padding: const EdgeInsets.only(left: 84, right: 16),
                decoration: const BoxDecoration(
                  color: XPhotoTheme.chrome,
                  border: Border(
                    bottom: BorderSide(color: XPhotoTheme.border, width: .5),
                  ),
                ),
                alignment: Alignment.centerLeft,
                child: const Text(
                  'XPhoto',
                  style: TextStyle(
                    color: XPhotoTheme.secondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Center(
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 550),
                        curve: Curves.easeOutCubic,
                        builder: (context, value, child) => Opacity(
                          opacity: value,
                          child: Transform.translate(
                            offset: Offset(0, 12 * (1 - value)),
                            child: child,
                          ),
                        ),
                        child: AnimatedContainer(
                          key: const ValueKey('empty-drop-target'),
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 180),
                          width: 380,
                          margin: const EdgeInsets.all(20),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 32,
                          ),
                          decoration: BoxDecoration(
                            color: dragHovering
                                ? XPhotoTheme.accent.withValues(alpha: .06)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: dragHovering
                                  ? XPhotoTheme.accent.withValues(alpha: .6)
                                  : Colors.transparent,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _OpenIllustration(hovering: dragHovering),
                              const SizedBox(height: 26),
                              AnimatedSwitcher(
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 160),
                                child: Text(
                                  dragHovering
                                      ? '松开即可打开'
                                      : (widget.message ?? '拖入图片或文件夹'),
                                  key: ValueKey((dragHovering, widget.message)),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: XPhotoTheme.text,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: .2,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              const Text(
                                '也可以按 ⌘O 打开',
                                style: TextStyle(
                                  color: XPhotoTheme.secondary,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 24),
                              OutlinedButton(
                                onPressed: widget.onOpen,
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.folder_open_outlined, size: 16),
                                    SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        '打开图片或文件夹…',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    SizedBox(width: 12),
                                    _ShortcutKey('⌘O'),
                                  ],
                                ),
                              ),
                              if (widget.onRecent != null)
                                TextButton(
                                  onPressed: widget.onRecent,
                                  child: const Text('最近文件夹…'),
                                ),
                              const SizedBox(height: 20),
                              const Text(
                                '拖入文件夹，浏览同目录图片',
                                style: TextStyle(
                                  color: XPhotoTheme.muted,
                                  fontSize: 11,
                                  letterSpacing: 1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 18),
              child: Text(
                'JPEG · PNG · GIF · WebP · HEIC · HEIF · BMP',
                textAlign: TextAlign.center,
                style: TextStyle(color: XPhotoTheme.muted, fontSize: 10),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShortcutKey extends StatelessWidget {
  const _ShortcutKey(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(
      border: Border.all(color: XPhotoTheme.border),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Text(
      label,
      style: const TextStyle(color: XPhotoTheme.secondary, fontSize: 10),
    ),
  );
}

/// One short entrance gesture illustrates dropping an image, then rests.
class _OpenIllustration extends StatelessWidget {
  const _OpenIllustration({required this.hovering});

  final bool hovering;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    key: ValueKey(hovering),
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 900),
    curve: Curves.easeOutCubic,
    builder: (context, value, _) => SizedBox(
      width: 120,
      height: 92,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.translate(
            offset: Offset(-10 - 8 * (1 - value), -5),
            child: Transform.rotate(
              angle: -.12,
              child: Container(
                width: 68,
                height: 54,
                decoration: BoxDecoration(
                  color: XPhotoTheme.chrome,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: XPhotoTheme.border),
                ),
              ),
            ),
          ),
          Transform.translate(
            offset: Offset(5, 3 + 12 * (1 - value)),
            child: Transform.rotate(
              angle: .05 * (1 - value),
              child: Container(
                width: 76,
                height: 58,
                decoration: BoxDecoration(
                  color: XPhotoTheme.canvas,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: hovering ? XPhotoTheme.accent : XPhotoTheme.muted,
                    width: 1.2,
                  ),
                ),
                child: Icon(
                  hovering
                      ? Icons.add_photo_alternate_outlined
                      : Icons.landscape_outlined,
                  color: hovering ? XPhotoTheme.accent : XPhotoTheme.secondary,
                  size: 34,
                ),
              ),
            ),
          ),
          Positioned(
            right: 10 - 10 * (1 - value),
            bottom: 3 - 8 * (1 - value),
            child: Icon(
              hovering ? Icons.add_circle_outline : Icons.near_me_outlined,
              size: 21,
              color: hovering ? XPhotoTheme.accent : XPhotoTheme.secondary,
            ),
          ),
        ],
      ),
    ),
  );
}
