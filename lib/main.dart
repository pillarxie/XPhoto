import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:window_manager/window_manager.dart';
import 'di/injection.dart';
import 'core/constants/app_constants.dart';
import 'core/platform/file_open_channel.dart';
import 'pages/viewer/cubit.dart' as v;
import 'pages/app/shell.dart';

/// 全局 DI 引用
Injection? _di;

Future<String?> authorizeInitialPathSafely(
  String path, {
  Future<String?> Function(String path)? authorize,
  void Function(String message)? onError,
}) async {
  try {
    return await (authorize ?? FileOpenChannel.authorizePath)(path);
  } catch (error) {
    final detail = switch (error) {
      FileOpenException(:final message) => message,
      _ => error.toString(),
    };
    onError?.call('无法打开：$detail');
    return null;
  }
}

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  await windowManager.ensureInitialized();

  final windowOpts = WindowOptions(
    size: const Size(
      AppConstants.windowDefaultWidth,
      AppConstants.windowDefaultHeight,
    ),
    minimumSize: const Size(
      AppConstants.windowMinWidth,
      AppConstants.windowMinHeight,
    ),
    center: true,
    backgroundColor: Colors.black,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.hidden,
  );

  await windowManager.waitUntilReadyToShow(windowOpts, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  // ── 依赖注入 ──
  final initialPath = args.isNotEmpty ? args[0] : null;
  _di = Injection.setup();

  // 先创建空的 cubit，确保监听回调时 cubit 已存在
  _di!.createViewerCubit('');

  // ── 注册文件打开监听（暖启动时 Swift 推送新文件路径） ──
  await FileOpenChannel.registerListener(
    (path) {
      _di!.viewerCubit?.handleExternalOpen(path);
    },
    onSelectionOpened: (selection) {
      _di!.viewerCubit?.openSelection(selection, external: true);
    },
    onSelectionOpenError: (message) => _di!.viewerCubit?.showError(message),
    onDirectoryAuthorized: (path) {
      _di!.viewerCubit?.rescanOpenedFileDirectory(path);
    },
    onDirectoryAuthorizationCancelled: (path) {
      _di!.viewerCubit?.showDirectoryAuthorizationCancelled(path);
    },
  );

  // ── 确定启动时打开的文件 ──
  // 优先级：命令行参数 > macOS Finder 打开（在监听注册完成后拉取 Swift 端缓存）
  String? filePath;
  if (initialPath != null) {
    filePath = await authorizeInitialPathSafely(
      initialPath,
      onError: (message) => _di!.viewerCubit?.showError(message),
    );
  } else {
    final pending = await FileOpenChannel.getPendingSelection();
    if (pending != null) _di!.viewerCubit!.openSelection(pending);
  }

  if (filePath != null) {
    _di!.viewerCubit!.init(filePath);
  }

  runApp(
    BlocProvider<v.ViewerCubit>.value(
      value: _di!.viewerCubit!,
      child: const AppShell(),
    ),
  );
}
