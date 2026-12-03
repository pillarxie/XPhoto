import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../cubit.dart';
import '../state.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/platform/file_open_channel.dart';
import '../../../model/entities/image_item.dart';
import '../../../model/enums/view_mode.dart' as domain;
import '../../../model/value_objects/image_transform.dart';

/// 图片画布 — 缩放、拖拽与旋转。
///
/// 画布直接渲染 [ViewerState.transform]，所有输入都在未变换的画布
/// 坐标系中处理。macOS 缩放使用同一原生事件内的可见光标和缩放增量，
/// 避免 Flutter 独立 pan-zoom pointer 的坐标与可见箭头不一致。
class ImageCanvas extends StatefulWidget {
  const ImageCanvas({this.onDelete, super.key});

  final VoidCallback? onDelete;

  @override
  State<ImageCanvas> createState() => _ImageCanvasState();
}

class _ImageCanvasState extends State<ImageCanvas> {
  static const _nativeZoomActivationRetryDelay = Duration(milliseconds: 100);
  static const _maxNativeZoomActivationAttempts = 4;
  static int _nativeZoomSessionSequence = 0;
  static String? _currentNativeZoomSession;

  static const _nativePointerZoomChannel = BasicMessageChannel<Object?>(
    'xphoto/native_pointer_zoom',
    StandardMessageCodec(),
  );

  final _canvasKey = GlobalKey();
  final Map<int, double> _panZoomTotals = {};
  Offset? _doubleTapPosition;
  Size? _lastCanvasSize;
  bool _nativeZoomBridgeActive = false;
  late final String _nativeZoomSession =
      'image-canvas-${++_nativeZoomSessionSequence}';
  Timer? _nativeZoomActivationRetryTimer;
  int _nativeZoomActivationAttempts = 0;
  bool _nativeZoomActivationInFlight = false;
  bool _firstFrameCompleted = false;
  bool _nativeZoomDisposed = false;
  ViewerCubit? _imageLoaderOwner;
  String? _loadedImageVersion;
  ui.Image? _displayImage;
  String? _displayImageVersion;
  final Set<ui.Image> _retiringImages = {};
  final Set<Timer> _retirementTimers = {};
  Timer? _loadingIndicatorTimer;
  bool _showLoadingIndicator = false;
  Object? _imageLoadError;
  int _imageRequestGeneration = 0;
  int _hoveredEdge = 0;

  @override
  void initState() {
    super.initState();
    if (_usesNativeCursorAnchor) {
      _currentNativeZoomSession = _nativeZoomSession;
      _nativePointerZoomChannel.setMessageHandler(_handleNativePointerZoom);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _firstFrameCompleted = true;
        _scheduleNativeZoomActivationRetry();
      });
      unawaited(_activateNativeZoomBridge());
    }
  }

  @override
  void dispose() {
    _nativeZoomDisposed = true;
    _nativeZoomActivationRetryTimer?.cancel();
    _nativeZoomActivationRetryTimer = null;
    if (_usesNativeCursorAnchor) {
      if (_currentNativeZoomSession == _nativeZoomSession) {
        _currentNativeZoomSession = null;
        _nativePointerZoomChannel.setMessageHandler(null);
      }
      unawaited(
        _nativePointerZoomChannel.send(<String, Object?>{
          'type': 'deactivate',
          'session': _nativeZoomSession,
        }),
      );
    }
    _clearImageRequest();
    _panZoomTotals.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final navigation = context.select<ViewerCubit, (bool, bool)>(
      (cubit) => (cubit.state.canGoPrevious, cubit.state.canGoNext),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final canvasSize = constraints.biggest;
        final cubit = context.read<ViewerCubit>();
        _updateCanvasSize(cubit, canvasSize);

        return MouseRegion(
          key: const ValueKey('canvas-navigation-region'),
          onHover: (event) =>
              _updateHoveredEdge(event.localPosition.dx, canvasSize.width),
          onExit: (_) => _setHoveredEdge(0),
          child: Stack(
            children: [
              Positioned.fill(
                child: SizedBox.expand(
                  key: _canvasKey,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    supportedDevices: const {
                      PointerDeviceKind.mouse,
                      PointerDeviceKind.touch,
                      PointerDeviceKind.stylus,
                      PointerDeviceKind.invertedStylus,
                    },
                    onDoubleTapDown: (details) {
                      _doubleTapPosition = details.localPosition;
                    },
                    onDoubleTap: _handleDoubleTap,
                    onDoubleTapCancel: () => _doubleTapPosition = null,
                    onSecondaryTapDown: (details) {
                      unawaited(_showContextMenu(details.globalPosition));
                    },
                    onPanUpdate: (details) {
                      context.read<ViewerCubit>().panBy(details.delta);
                    },
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerSignal: _handlePointerSignal,
                      onPointerPanZoomStart: _handlePointerPanZoomStart,
                      onPointerPanZoomUpdate: _handlePointerPanZoomUpdate,
                      onPointerPanZoomEnd: _handlePointerPanZoomEnd,
                      child: BlocBuilder<ViewerCubit, ViewerState>(
                        buildWhen: _buildWhen,
                        builder: (context, state) {
                          if (state.isLoading && !state.hasImages) {
                            return const Center(
                              child: CircularProgressIndicator(strokeWidth: 2),
                            );
                          }

                          final image = state.currentImage;
                          if (image == null || !state.hasImages) {
                            _clearImageRequest();
                            return const Center(
                              child: Text(
                                '没有图片',
                                style: TextStyle(color: Colors.white54),
                              ),
                            );
                          }

                          return _buildImage(state, image, canvasSize);
                        },
                      ),
                    ),
                  ),
                ),
              ),
              if (_hoveredEdge != 0)
                Positioned(
                  left: _hoveredEdge < 0 ? 12 : null,
                  right: _hoveredEdge > 0 ? 12 : null,
                  top: (canvasSize.height - 56) / 2,
                  child: _EdgeNavigationButton(
                    previous: _hoveredEdge < 0,
                    enabled: _hoveredEdge < 0 ? navigation.$1 : navigation.$2,
                    onPressed: _hoveredEdge < 0
                        ? cubit.goPrevious
                        : cubit.goNext,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  void _updateHoveredEdge(double x, double width) {
    final edge = x <= AppConstants.navigationEdgeRevealWidth
        ? -1
        : x >= width - AppConstants.navigationEdgeRevealWidth
        ? 1
        : 0;
    _setHoveredEdge(edge);
  }

  void _setHoveredEdge(int edge) {
    if (_hoveredEdge == edge || !mounted) return;
    setState(() => _hoveredEdge = edge);
  }

  void _updateCanvasSize(ViewerCubit cubit, Size size) {
    if (_lastCanvasSize == size) return;
    _lastCanvasSize = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lastCanvasSize != size) return;
      final currentCubit = context.read<ViewerCubit>();
      currentCubit.updateCanvasSize(size);
      currentCubit.reconstrainTransform();
    });
  }

  void _handleDoubleTap() {
    final position = _doubleTapPosition;
    _doubleTapPosition = null;
    if (position == null) return;
    context.read<ViewerCubit>().toggleDoubleTapZoomAt(position);
  }

  Future<void> _showContextMenu(Offset globalPosition) async {
    final cubit = context.read<ViewerCubit>();
    if (cubit.state.currentImage == null) return;

    final overlay = Overlay.of(context).context.findRenderObject();
    if (overlay is! RenderBox || !overlay.hasSize) return;
    final localPosition = overlay.globalToLocal(globalPosition);

    final selected = await showMenu<_ImageContextAction>(
      context: context,
      color: Theme.of(context).colorScheme.surface,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(localPosition.dx, localPosition.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem(
          value: _ImageContextAction.copy,
          child: _ContextMenuRow(label: '复制', shortcut: '⌘C'),
        ),
        PopupMenuItem(
          value: _ImageContextAction.copyPath,
          child: _ContextMenuRow(label: '复制路径', shortcut: '⌥⌘C'),
        ),
        PopupMenuDivider(),
        PopupMenuItem(
          value: _ImageContextAction.revealInFinder,
          child: _ContextMenuRow(label: '在 Finder 中显示', shortcut: ''),
        ),
        PopupMenuItem(
          value: _ImageContextAction.moveToTrash,
          child: _ContextMenuRow(label: '移入废纸篓', shortcut: '⌘⌫'),
        ),
      ],
    );

    switch (selected) {
      case _ImageContextAction.copy:
        await cubit.copyToClipboard();
      case _ImageContextAction.copyPath:
        await cubit.copyPathToClipboard();
      case _ImageContextAction.revealInFinder:
        await _revealInFinder();
      case _ImageContextAction.moveToTrash:
        widget.onDelete?.call();
      case null:
        return;
    }
  }

  Future<void> _revealInFinder() async {
    final cubit = context.read<ViewerCubit>();
    final path = cubit.state.currentImage?.path;
    if (path == null) return;
    try {
      await FileOpenChannel.revealInFinder(path);
    } catch (error) {
      if (mounted) {
        cubit.showError('无法在 Finder 中显示：${safeErrorText(error)}');
      }
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (_nativeZoomBridgeActive) return;

    switch (event) {
      case PointerScrollEvent(:final scrollDelta):
        if (!HardwareKeyboard.instance.isControlPressed ||
            scrollDelta.dy == 0) {
          return;
        }
        _zoomAt(
          focalPoint: event.localPosition,
          factor: math.exp(-scrollDelta.dy / 200),
        );
      case PointerScaleEvent(:final scale):
        _zoomAt(focalPoint: event.localPosition, factor: scale);
    }
  }

  void _handlePointerPanZoomStart(PointerPanZoomStartEvent event) {
    if (_nativeZoomBridgeActive) return;
    _panZoomTotals[event.pointer] = 1.0;
  }

  void _handlePointerPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (_nativeZoomBridgeActive) return;

    final panFactor = HardwareKeyboard.instance.isControlPressed
        ? math.exp(-event.pan.dy / 200)
        : 1.0;
    final total = event.scale * panFactor;
    final previous = _panZoomTotals[event.pointer] ?? 1.0;
    _panZoomTotals[event.pointer] = total;
    _zoomAt(focalPoint: event.localPosition, factor: total / previous);
  }

  void _handlePointerPanZoomEnd(PointerPanZoomEndEvent event) {
    _panZoomTotals.remove(event.pointer);
  }

  Future<void> _activateNativeZoomBridge() async {
    if (_nativeZoomDisposed ||
        _nativeZoomBridgeActive ||
        _nativeZoomActivationInFlight ||
        _currentNativeZoomSession != _nativeZoomSession ||
        _nativeZoomActivationAttempts >= _maxNativeZoomActivationAttempts) {
      return;
    }

    _nativeZoomActivationInFlight = true;
    _nativeZoomActivationAttempts++;
    Object? active;
    try {
      active = await _nativePointerZoomChannel.send(<String, Object?>{
        'type': 'activate',
        'session': _nativeZoomSession,
      });
    } catch (_) {
      active = false;
    } finally {
      _nativeZoomActivationInFlight = false;
    }

    if (_nativeZoomDisposed ||
        !mounted ||
        _currentNativeZoomSession != _nativeZoomSession) {
      return;
    }
    if (active == true) {
      _nativeZoomActivationRetryTimer?.cancel();
      _nativeZoomActivationRetryTimer = null;
      setState(() => _nativeZoomBridgeActive = true);
      return;
    }
    _scheduleNativeZoomActivationRetry();
  }

  void _scheduleNativeZoomActivationRetry() {
    if (!_firstFrameCompleted ||
        _nativeZoomDisposed ||
        _nativeZoomBridgeActive ||
        _nativeZoomActivationInFlight ||
        _nativeZoomActivationRetryTimer != null ||
        _currentNativeZoomSession != _nativeZoomSession ||
        _nativeZoomActivationAttempts >= _maxNativeZoomActivationAttempts) {
      return;
    }
    _nativeZoomActivationRetryTimer = Timer(
      _nativeZoomActivationRetryDelay,
      () {
        _nativeZoomActivationRetryTimer = null;
        unawaited(_activateNativeZoomBridge());
      },
    );
  }

  bool get _usesNativeCursorAnchor =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  Future<Object?> _handleNativePointerZoom(Object? message) async {
    if (!mounted ||
        !_nativeZoomBridgeActive ||
        _currentNativeZoomSession != _nativeZoomSession ||
        message is! Map ||
        message['type'] != 'zoom' ||
        message['session'] != _nativeZoomSession) {
      return false;
    }

    final x = message['x'];
    final y = message['y'];
    final factor = message['factor'];
    if (x is! num || y is! num || factor is! num) return false;

    final nativeGlobal = Offset(x.toDouble(), y.toDouble());
    final zoomFactor = factor.toDouble();
    if (!nativeGlobal.dx.isFinite ||
        !nativeGlobal.dy.isFinite ||
        !zoomFactor.isFinite ||
        zoomFactor <= 0 ||
        !_isPointerOverCanvas(nativeGlobal)) {
      return false;
    }

    final focalPoint = _canvasFocalFromGlobal(nativeGlobal);
    if (focalPoint == null) return false;

    _zoomAt(focalPoint: focalPoint, factor: zoomFactor);
    return true;
  }

  Offset? _canvasFocalFromGlobal(Offset? globalPosition) {
    final canvasContext = _canvasKey.currentContext;
    if (globalPosition == null || canvasContext == null) return null;

    final renderObject = canvasContext.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return null;
    return renderObject.globalToLocal(globalPosition);
  }

  bool _isPointerOverCanvas(Offset globalPosition) {
    final canvasContext = _canvasKey.currentContext;
    final renderObject = canvasContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return false;
    if (!renderObject.size.contains(
      renderObject.globalToLocal(globalPosition),
    )) {
      return false;
    }

    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      globalPosition,
      View.of(context).viewId,
    );
    return result.path.any((entry) => identical(entry.target, renderObject));
  }

  void _zoomAt({required Offset focalPoint, required double factor}) {
    context.read<ViewerCubit>().zoomAt(focalPoint: focalPoint, factor: factor);
  }

  bool _buildWhen(ViewerState previous, ViewerState current) {
    return previous.transform != current.transform ||
        previous.currentImage?.path != current.currentImage?.path ||
        previous.currentImage?.modifiedAt != current.currentImage?.modifiedAt ||
        previous.currentImage?.fileSize != current.currentImage?.fileSize ||
        previous.isLoading != current.isLoading ||
        previous.viewMode != current.viewMode ||
        previous.imageSize != current.imageSize;
  }

  Widget _buildImage(ViewerState state, ImageItem image, Size canvasSize) {
    final cubit = context.read<ViewerCubit>();
    final version =
        '${image.path}\u0000${image.modifiedAt.microsecondsSinceEpoch}\u0000${image.fileSize}';
    if (_imageLoaderOwner != cubit || _loadedImageVersion != version) {
      _startImageRequest(cubit, image.path, version);
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (_displayImage case final displayed?)
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : AppConstants.imageFadeDuration,
            switchInCurve: Curves.easeOut,
            child: KeyedSubtree(
              key: ValueKey(_displayImageVersion),
              child: _buildLoadedImage(state, displayed, canvasSize),
            ),
          ),
        if (_showLoadingIndicator)
          const Center(
            child: CircularProgressIndicator(
              key: ValueKey('delayed-image-loading-indicator'),
              strokeWidth: 2,
            ),
          ),
        if (_imageLoadError case final error?)
          _ImageDecodeError(
            message: safeErrorText(error),
            canGoNext: state.canGoNext,
            onRetry: _retryCurrentImage,
            onNext: cubit.goNext,
            onRevealInFinder: () => unawaited(_revealInFinder()),
          ),
      ],
    );
  }

  void _startImageRequest(ViewerCubit cubit, String path, String version) {
    final generation = ++_imageRequestGeneration;
    _imageLoaderOwner = cubit;
    _loadedImageVersion = version;
    _imageLoadError = null;
    _showLoadingIndicator = false;
    _loadingIndicatorTimer?.cancel();
    _loadingIndicatorTimer = Timer(AppConstants.imageLoadingIndicatorDelay, () {
      if (mounted && generation == _imageRequestGeneration) {
        setState(() => _showLoadingIndicator = true);
      }
    });
    final future = cubit.loadMainImage(path);
    unawaited(
      future.then<void>(
        (image) {
          if (!mounted || generation != _imageRequestGeneration) {
            image.dispose();
            return;
          }
          _loadingIndicatorTimer?.cancel();
          final previous = _displayImage;
          setState(() {
            _displayImage = image;
            _displayImageVersion = version;
            _showLoadingIndicator = false;
            _imageLoadError = null;
          });
          if (previous != null && !identical(previous, image)) {
            _retireImage(previous);
          }
        },
        onError: (Object error, StackTrace _) {
          if (!mounted || generation != _imageRequestGeneration) return;
          _loadingIndicatorTimer?.cancel();
          setState(() {
            _showLoadingIndicator = false;
            _imageLoadError = error;
          });
        },
      ),
    );
  }

  void _retryCurrentImage() {
    setState(() {
      _loadedImageVersion = null;
      _imageLoadError = null;
    });
  }

  void _retireImage(ui.Image image) {
    _retiringImages.add(image);
    late final Timer timer;
    timer = Timer(AppConstants.imageFadeDuration, () {
      _retirementTimers.remove(timer);
      if (_retiringImages.remove(image)) image.dispose();
    });
    _retirementTimers.add(timer);
  }

  void _clearImageRequest() {
    _imageRequestGeneration++;
    _loadingIndicatorTimer?.cancel();
    _loadingIndicatorTimer = null;
    _displayImage?.dispose();
    _displayImage = null;
    _displayImageVersion = null;
    for (final image in _retiringImages) {
      image.dispose();
    }
    _retiringImages.clear();
    for (final timer in _retirementTimers) {
      timer.cancel();
    }
    _retirementTimers.clear();
    _imageLoaderOwner = null;
    _loadedImageVersion = null;
    _showLoadingIndicator = false;
    _imageLoadError = null;
  }

  Widget _buildLoadedImage(ViewerState state, ui.Image image, Size canvasSize) {
    final transform = state.transform;
    final imageSize =
        state.imageSize ??
        Size(image.width.toDouble(), image.height.toDouble());
    final layoutFactor = state.viewMode == domain.ViewMode.fitWindow
        ? ImageTransform.fitLayoutFactor(
            imageSize: imageSize,
            viewportSize: canvasSize,
            rotation: transform.rotation,
          )
        : 1.0;
    final layoutSize = imageSize * layoutFactor;
    final renderedImage = OverflowBox(
      alignment: Alignment.center,
      minWidth: layoutSize.width,
      maxWidth: layoutSize.width,
      minHeight: layoutSize.height,
      maxHeight: layoutSize.height,
      child: SizedBox(
        width: layoutSize.width,
        height: layoutSize.height,
        child: RawImage(
          image: image,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.high,
        ),
      ),
    );

    return ClipRect(
      child: Transform(
        alignment: Alignment.topLeft,
        transformHitTests: false,
        transform: Matrix4.diagonal3Values(
          transform.scale,
          transform.scale,
          1.0,
        )..setTranslationRaw(transform.offset.dx, transform.offset.dy, 0.0),
        child: SizedBox.expand(
          key: const ValueKey('image-transform-scene'),
          child: Transform.rotate(
            angle: transform.rotation * math.pi / 180,
            child: renderedImage,
          ),
        ),
      ),
    );
  }
}

enum _ImageContextAction { copy, copyPath, revealInFinder, moveToTrash }

class _EdgeNavigationButton extends StatelessWidget {
  const _EdgeNavigationButton({
    required this.previous,
    required this.enabled,
    required this.onPressed,
  });

  final bool previous;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      key: ValueKey(previous ? 'previous-edge-button' : 'next-edge-button'),
      tooltip: previous ? '上一张' : '下一张',
      onPressed: enabled ? onPressed : null,
      style: IconButton.styleFrom(
        fixedSize: const Size(40, 56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        backgroundColor: Colors.black.withValues(alpha: .42),
        disabledBackgroundColor: Colors.black.withValues(alpha: .22),
        foregroundColor: Colors.white.withValues(alpha: .9),
        disabledForegroundColor: Colors.white.withValues(alpha: .25),
      ),
      icon: Icon(previous ? Icons.chevron_left : Icons.chevron_right, size: 28),
    );
  }
}

class _ImageDecodeError extends StatelessWidget {
  const _ImageDecodeError({
    required this.message,
    required this.canGoNext,
    required this.onRetry,
    required this.onNext,
    required this.onRevealInFinder,
  });

  final String message;
  final bool canGoNext;
  final VoidCallback onRetry;
  final VoidCallback onNext;
  final VoidCallback onRevealInFinder;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black.withValues(alpha: .68),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.broken_image_outlined, color: Colors.white38),
              const SizedBox(height: 12),
              Text(
                '无法解码图片：$message',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white60),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton(onPressed: onRetry, child: const Text('重试')),
                  if (canGoNext)
                    OutlinedButton(onPressed: onNext, child: const Text('下一张')),
                  OutlinedButton(
                    onPressed: onRevealInFinder,
                    child: const Text('在 Finder 中显示'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ContextMenuRow extends StatelessWidget {
  const _ContextMenuRow({required this.label, required this.shortcut});

  final String label;
  final String shortcut;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 200,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          Text(
            shortcut,
            style: const TextStyle(fontSize: 12, color: Colors.white38),
          ),
        ],
      ),
    );
  }
}
