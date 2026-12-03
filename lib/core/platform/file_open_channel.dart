import 'package:flutter/services.dart';

/// macOS 原生菜单发给 Flutter 的查看器命令。
///
/// 命令只描述用户意图，实际状态和业务动作由查看器页面处理。
enum ViewerCommand {
  open,
  closeWindow,
  revealInFinder,
  moveToTrash,
  previousImage,
  nextImage,
  zoomIn,
  zoomOut,
  zoomOriginal,
  zoomFit,
  toggleFilmstrip,
  toggleFullScreen,
  rotateCounterClockwise,
  rotateClockwise,
  copyImage,
  copyPath,
  showKeyboardShortcuts;

  static ViewerCommand? fromPlatformValue(Object? value) {
    if (value is! String) return null;
    for (final command in values) {
      if (command.name == value) return command;
    }
    return null;
  }
}

enum OpenSelectionKind {
  images,
  directories;

  static OpenSelectionKind? fromPlatformValue(Object? value) {
    if (value is! String) return null;
    for (final kind in values) {
      if (kind.name == value) return kind;
    }
    return null;
  }
}

class OpenSelection {
  OpenSelection({
    required this.kind,
    required Iterable<String> paths,
    this.anchorPath,
  }) : paths = List.unmodifiable(paths);

  final OpenSelectionKind kind;
  final List<String> paths;
  final String? anchorPath;

  static OpenSelection? fromPlatformValue(Object? value) {
    if (value is! Map) return null;
    final kind = OpenSelectionKind.fromPlatformValue(value['kind']);
    final rawPaths = value['paths'];
    if (kind == null || rawPaths is! List || rawPaths.isEmpty) return null;

    final paths = <String>[];
    for (final path in rawPaths) {
      if (path is! String || path.isEmpty) return null;
      paths.add(path);
    }
    final rawAnchorPath = value['anchorPath'];
    if (rawAnchorPath != null &&
        (rawAnchorPath is! String || rawAnchorPath.isEmpty)) {
      return null;
    }
    if (kind == OpenSelectionKind.images &&
        (rawAnchorPath == null || !paths.contains(rawAnchorPath))) {
      return null;
    }
    if (kind == OpenSelectionKind.directories && rawAnchorPath != null) {
      return null;
    }
    return OpenSelection(
      kind: kind,
      paths: paths,
      anchorPath: rawAnchorPath as String?,
    );
  }
}

/// macOS 平台文件打开通道
///
/// 采用混合模式：
/// - 冷启动：Dart 主动拉取 pendingFile（解决 openFiles 先于 Dart 就绪的竞态）
/// - 暖启动：Swift 推送新文件路径（Dart 已就绪后，通过 MethodCallHandler 接收）
typedef RecentDirectory = ({String directory, String image});

class FileOpenChannel {
  static const _channel = MethodChannel('xphoto/file_open');
  static void Function(ViewerCommand command)? _commandListener;
  static void Function(bool isHovering)? _dragHoverListener;
  static void Function(String path)? _directoryAuthorizedListener;
  static void Function(String path)? _directoryAuthorizationCancelledListener;
  static final List<ViewerCommand> _pendingCommands = [];
  static bool? _pendingDragHover;

  /// 拉取待打开的文件路径。返回 null 表示没有待处理文件。
  static Future<String?> getPendingFile() async {
    try {
      final result = await _channel.invokeMethod<String>('getPendingFile');
      return result;
    } catch (_) {
      return null;
    }
  }

  /// 让 Native 为不携带 Powerbox grant 的命令行路径取得/复用目录权限。
  /// 非 macOS 平台没有该通道时保留原有直接打开行为。
  static Future<String?> authorizePath(String path) async {
    try {
      return await _channel.invokeMethod<String>('authorizePath', {
        'path': path,
      });
    } on MissingPluginException {
      return path;
    } on PlatformException catch (error) {
      throw FileOpenException(error.message ?? '无法授权图片所在文件夹');
    }
  }

  /// 显示 macOS 文件选择器，返回用户选中的图片或目录。
  static Future<String?> openPanel() async {
    try {
      return await _channel.invokeMethod<String>('openPanel');
    } on PlatformException catch (error) {
      throw FileOpenException(error.message ?? '无法打开文件选择器');
    }
  }

  static Future<OpenSelection?> getPendingSelection() async {
    try {
      final value = await _channel.invokeMethod<Object?>('getPendingSelection');
      return OpenSelection.fromPlatformValue(value);
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> setEditing(bool editing) async {
    await _channel.invokeMethod<void>('setEditing', editing);
  }

  static Future<OpenSelection?> resolveDeferredSelection(bool open) async {
    final value = await _channel.invokeMethod<Object?>(
      'resolveDeferredSelection',
      open,
    );
    return OpenSelection.fromPlatformValue(value);
  }

  static Future<List<RecentDirectory>> recentDirectories() async {
    try {
      final items =
          await _channel.invokeListMethod<Object?>('recentDirectories') ?? [];
      return [
        for (final item in items)
          if (item is Map &&
              item['directory'] is String &&
              item['image'] is String)
            (
              directory: item['directory'] as String,
              image: item['image'] as String,
            ),
      ];
    } on MissingPluginException {
      return [];
    }
  }

  static Future<void> rememberDirectoryPosition(
    String directory,
    String image,
  ) async {
    await _channel.invokeMethod<void>('rememberDirectoryPosition', {
      'directory': directory,
      'image': image,
    });
  }

  static Future<String?> authorizeRecentDirectory(String path) async =>
      _channel.invokeMethod<String>('authorizeRecentDirectory', {'path': path});

  static Future<String?> chooseExportDirectory() async {
    try {
      return await _channel.invokeMethod<String>('chooseExportDirectory');
    } on PlatformException catch (error) {
      throw FileOpenException(error.message ?? '无法选择导出目录');
    }
  }

  static Future<bool> authorizeDirectory(String path) async {
    return await _channel.invokeMethod<bool>('authorizeDirectory', {
          'path': path,
        }) ??
        false;
  }

  /// 显示图片/文件夹统一多选面板。
  static Future<OpenSelection?> openEmptySelectionPanel() async {
    try {
      final value = await _channel.invokeMethod<Object?>(
        'openEmptySelectionPanel',
      );
      if (value == null) return null;
      final selection = OpenSelection.fromPlatformValue(value);
      if (selection == null) {
        throw const FileOpenException('文件选择器返回了无效结果');
      }
      return selection;
    } on PlatformException catch (error) {
      throw FileOpenException(error.message ?? '无法打开文件选择器');
    }
  }

  /// 显示 macOS 原生 PNG 另存面板，返回用户确认的目标路径。
  ///
  /// [suggestedPath] 同时提供面板的默认目录和文件名；用户取消时返回 null。
  static Future<String?> choosePngSavePath(String suggestedPath) async {
    try {
      return await _channel.invokeMethod<String>('choosePngSavePath', {
        'suggestedPath': suggestedPath,
      });
    } on PlatformException catch (error) {
      throw FileOpenException(error.message ?? '无法选择 PNG 保存位置');
    }
  }

  /// 将 [tempPath] 以原子 no-replace 语义提交到 [targetPath]。
  ///
  /// 目标已存在时抛出 [AtomicFileCommitConflictException]；成功后临时文件不再存在。
  static Future<void> atomicCommitTemporaryFile(
    String tempPath,
    String targetPath,
  ) async {
    try {
      await _channel.invokeMethod<void>('atomicCommitTemporaryFile', {
        'tempPath': tempPath,
        'targetPath': targetPath,
      });
    } on PlatformException catch (error) {
      if (error.code == 'TARGET_EXISTS') {
        throw AtomicFileCommitConflictException(targetPath);
      }
      throw FileOpenException(error.message ?? '无法提交临时文件');
    }
  }

  /// 在 Finder 中选中 [path] 对应的文件。
  static Future<void> revealInFinder(String path) async {
    try {
      await _channel.invokeMethod<void>('revealInFinder', {'path': path});
    } on PlatformException catch (error) {
      throw FileOpenException(error.message ?? '无法在 Finder 中显示文件');
    }
  }

  /// 注册原生菜单命令监听。注册前到达的命令会按顺序补发。
  static void registerCommandListener(
    void Function(ViewerCommand command) onCommand,
  ) {
    _commandListener = onCommand;
    if (_pendingCommands.isEmpty) return;
    final pending = List<ViewerCommand>.of(_pendingCommands);
    _pendingCommands.clear();
    for (final command in pending) {
      onCommand(command);
    }
  }

  static void clearCommandListener() {
    _commandListener = null;
  }

  /// 注册 Finder 外部文件拖放悬停监听。
  ///
  /// 支持的文件或文件夹进入窗口时为 `true`，离开或完成落下时为 `false`。
  static void registerDragHoverListener(
    void Function(bool isHovering) onChanged,
  ) {
    _dragHoverListener = onChanged;
    final pending = _pendingDragHover;
    _pendingDragHover = null;
    if (pending != null) onChanged(pending);
  }

  static void clearDragHoverListener() {
    _dragHoverListener = null;
  }

  static void _dispatchCommand(Object? value) {
    final command = ViewerCommand.fromPlatformValue(value);
    if (command == null) return;
    final listener = _commandListener;
    if (listener == null) {
      _pendingCommands.add(command);
    } else {
      listener(command);
    }
  }

  static void _dispatchDragHover(Object? value) {
    if (value is! bool) return;
    final listener = _dragHoverListener;
    if (listener == null) {
      _pendingDragHover = value;
    } else {
      listener(value);
    }
  }

  /// 通知 Native 侧 Dart 已就绪，并监听后续文件打开事件。
  ///
  /// 已缓存的冷启动文件必须通过 [getPendingFile] 拉取；
  /// 调用后，Native 端只会在后续新文件打开时推送路径到 Dart，
  /// 避免在本次 MethodChannel 调用尚未完成时反向推送事件。
  /// Dart 通过 [onFileOpened] 回调接收。
  static Future<void> registerListener(
    void Function(String path) onFileOpened, {
    void Function(OpenSelection selection)? onSelectionOpened,
    void Function(String message)? onSelectionOpenError,
    void Function(String path)? onDirectoryAuthorized,
    void Function(String path)? onDirectoryAuthorizationCancelled,
  }) async {
    _directoryAuthorizedListener = onDirectoryAuthorized;
    _directoryAuthorizationCancelledListener =
        onDirectoryAuthorizationCancelled;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'selectionOpened':
          final selection = OpenSelection.fromPlatformValue(call.arguments);
          if (selection != null) onSelectionOpened?.call(selection);
        case 'selectionOpenError':
          if (call.arguments case final String message) {
            onSelectionOpenError?.call(message);
          }
        case 'fileOpened':
          final path = call.arguments as String?;
          if (path != null && path.isNotEmpty) onFileOpened(path);
        case 'directoryAuthorized':
          final path = call.arguments as String?;
          if (path != null && path.isNotEmpty) {
            _directoryAuthorizedListener?.call(path);
          }
        case 'directoryAuthorizationCancelled':
          final path = call.arguments as String?;
          if (path != null && path.isNotEmpty) {
            _directoryAuthorizationCancelledListener?.call(path);
          }
        case 'viewerCommand':
          _dispatchCommand(call.arguments);
        case 'dragHoverChanged':
          _dispatchDragHover(call.arguments);
      }
    });

    try {
      final pending = await _channel.invokeListMethod<String>(
        'registerListener',
      );
      if (pending != null) {
        for (final command in pending) {
          _dispatchCommand(command);
        }
      }
    } catch (_) {
      // 非 macOS 平台忽略
    }
  }
}

class FileOpenException implements Exception {
  const FileOpenException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AtomicFileCommitConflictException implements Exception {
  const AtomicFileCommitConflictException(this.targetPath);

  final String targetPath;

  @override
  String toString() => '保存目标已存在：$targetPath';
}
