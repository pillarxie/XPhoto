import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/theme/xphoto_theme.dart';
import '../../../model/editing/editor_document.dart';
import '../../../model/editing/editor_elements.dart';
import '../../../service/image_edit_service.dart';
import '../cubit.dart';
import '../state.dart';

class EditorCanvas extends StatefulWidget {
  const EditorCanvas({required this.onRequestText, super.key});

  final ValueChanged<Offset> onRequestText;

  @override
  State<EditorCanvas> createState() => _EditorCanvasState();
}

class _EditorCanvasState extends State<EditorCanvas> {
  final _viewport = TransformationController();
  Offset? _start;
  Offset? _current;
  Rect? _initialSelection;
  Alignment? _resizeCorner;
  EditorTool? _draftTool;
  final List<Offset> _mosaicPoints = [];
  bool _panMode = false;
  bool _showOriginal = false;

  @override
  void dispose() {
    _viewport.dispose();
    super.dispose();
  }

  void _setZoom(
    double zoom,
    Size viewport, {
    double minimum = 1,
    double maximum = 16,
  }) {
    final value = zoom.clamp(minimum, maximum);
    final center = viewport.center(Offset.zero);
    _viewport.value = Matrix4.identity()
      ..setEntry(0, 0, value)
      ..setEntry(1, 1, value)
      ..setEntry(2, 2, value)
      ..setTranslationRaw(center.dx * (1 - value), center.dy * (1 - value), 0);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<EditorCubit>().state;
    final document = state.document;
    final source = state.sourceImage;
    final pixelated = state.pixelatedImage;
    if (document == null || source == null || pixelated == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    return ColoredBox(
      key: const ValueKey('editor-canvas-region'),
      color: XPhotoTheme.canvas,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          final imageSize = document.geometry.canvasSize;
          final fit = math.min(
            size.width / imageSize.width,
            size.height / imageSize.height,
          );
          if (fit <= 0) return const SizedBox.shrink();
          final original = 1 / fit;
          final minimum = math.min(1.0, original);
          final maximum = math.max(16.0, original);
          void zoomTo(double scale) =>
              _setZoom(scale, size, minimum: minimum, maximum: maximum);

          return ListenableBuilder(
            listenable: _viewport,
            builder: (context, _) {
              final zoom = _viewport.value.getMaxScaleOnAxis();
              final canvasScale = fit * zoom;
              final controls = <Widget>[
                IconButton(
                  tooltip: _panMode ? '返回编辑工具' : '平移画布',
                  isSelected: _panMode,
                  icon: const Icon(Icons.pan_tool_outlined, size: 16),
                  selectedIcon: const Icon(
                    Icons.pan_tool,
                    size: 16,
                    color: XPhotoTheme.accent,
                  ),
                  onPressed: () => setState(() => _panMode = !_panMode),
                ),
                IconButton(
                  tooltip: '缩小画布',
                  icon: const Icon(Icons.remove, size: 16),
                  onPressed: zoom > minimum ? () => zoomTo(zoom / 1.4) : null,
                ),
                PopupMenuButton<double>(
                  tooltip: '画布缩放比例',
                  initialValue: zoom,
                  onSelected: zoomTo,
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 1.0, child: Text('适应窗口')),
                    PopupMenuItem(
                      value: original,
                      child: const Text('100% 原始大小'),
                    ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Text('${(canvasScale * 100).round()}%'),
                  ),
                ),
                IconButton(
                  tooltip: '放大画布',
                  icon: const Icon(Icons.add, size: 16),
                  onPressed: zoom < maximum ? () => zoomTo(zoom * 1.4) : null,
                ),
              ];
              return Stack(
                children: [
                  Positioned.fill(
                    child: InteractiveViewer(
                      transformationController: _viewport,
                      panEnabled: _panMode,
                      scaleEnabled: _panMode,
                      minScale: minimum,
                      maxScale: maximum,
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.contain,
                          child: SizedBox.fromSize(
                            size: imageSize,
                            child: IgnorePointer(
                              ignoring:
                                  _panMode || _showOriginal || state.isSaving,
                              child: GestureDetector(
                                key: const ValueKey('editor-gesture-surface'),
                                behavior: HitTestBehavior.opaque,
                                dragStartBehavior: DragStartBehavior.down,
                                onTapUp: switch (state.activeTool) {
                                  EditorTool.text =>
                                    (details) => widget.onRequestText(
                                      details.localPosition,
                                    ),
                                  EditorTool.mosaic =>
                                    (details) => context
                                        .read<EditorCubit>()
                                        .addMosaicStroke([
                                          details.localPosition,
                                        ], radius: state.mosaicRadius),
                                  EditorTool.select =>
                                    (details) => context
                                        .read<EditorCubit>()
                                        .selectAnnotation(
                                          _hitAnnotation(
                                            document,
                                            details.localPosition,
                                            canvasScale,
                                          ),
                                        ),
                                  _ => null,
                                },
                                onPanStart: (details) => _startGesture(
                                  state,
                                  details.localPosition,
                                  canvasScale,
                                ),
                                onPanUpdate: (details) => _updateGesture(
                                  details.localPosition,
                                  state.mosaicRadius,
                                ),
                                onPanEnd: (_) =>
                                    _finishGesture(state, imageSize),
                                onPanCancel: _clearDraft,
                                child: CustomPaint(
                                  painter: _EditorPainter(
                                    sourceImage: source,
                                    pixelatedImage: pixelated,
                                    document: _previewDocument(state, document),
                                    previewMark: _shapePreview(),
                                    selection: state.annotationSelection,
                                    cropSelection: _draftTool == EditorTool.crop
                                        ? _cropRect(
                                            imageSize,
                                            ratio: state.cropRatio,
                                          ).intersect(Offset.zero & imageSize)
                                        : state.cropSelection,
                                    canvasScale: canvasScale,
                                    circle:
                                        _draftTool == EditorTool.circle &&
                                            _current != null
                                        ? Rect.fromPoints(_start!, _current!)
                                        : null,
                                    previewStroke:
                                        _draftTool == EditorTool.mosaic
                                        ? EditorMosaicStroke(
                                            points: List.of(_mosaicPoints),
                                            radius: state.mosaicRadius,
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_showOriginal)
                    Positioned.fill(
                      child: ColoredBox(
                        color: XPhotoTheme.canvas,
                        child: RawImage(image: source, fit: BoxFit.contain),
                      ),
                    ),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: _CanvasControls(
                      children: [
                        Listener(
                          onPointerDown: (_) =>
                              setState(() => _showOriginal = true),
                          onPointerUp: (_) =>
                              setState(() => _showOriginal = false),
                          onPointerCancel: (_) =>
                              setState(() => _showOriginal = false),
                          child: TextButton(
                            onPressed: () {},
                            onLongPress: () {},
                            child: Text(_showOriginal ? '原图' : '按住看原图'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    right: 8,
                    top: 8,
                    child: _CanvasControls(children: controls),
                  ),
                  if (!_showOriginal && state.activeTool == EditorTool.crop)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: _CanvasControls(
                        children: [
                          PopupMenuButton<double>(
                            tooltip: '裁剪比例',
                            initialValue: state.cropRatio,
                            onSelected: context
                                .read<EditorCubit>()
                                .setCropRatio,
                            itemBuilder: (_) => [
                              for (final entry in _ratios.entries)
                                PopupMenuItem(
                                  value: entry.key,
                                  child: Text(entry.value),
                                ),
                            ],
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Text(_ratios[state.cropRatio] ?? '自由'),
                            ),
                          ),
                          if (state.cropSelection != null ||
                              _draftTool == EditorTool.crop)
                            Text(
                              '${_cropRect(imageSize, fallback: state.cropSelection, ratio: state.cropRatio).width.round()} × '
                              '${_cropRect(imageSize, fallback: state.cropSelection, ratio: state.cropRatio).height.round()} px',
                            ),
                          TextButton(
                            onPressed:
                                state.isSaving || state.cropSelection == null
                                ? null
                                : context.read<EditorCubit>().cancelCrop,
                            child: const Text('清除'),
                          ),
                          FilledButton(
                            onPressed:
                                state.isSaving || state.cropSelection == null
                                ? null
                                : context.read<EditorCubit>().applyCrop,
                            child: const Text('应用裁剪'),
                          ),
                        ],
                      ),
                    ),
                  if (!_showOriginal &&
                      state.activeTool == EditorTool.select &&
                      state.annotationSelection != null)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: _CanvasControls(
                        children: [
                          TextButton(
                            onPressed: context
                                .read<EditorCubit>()
                                .deleteAnnotation,
                            child: const Text('删除所选标注'),
                          ),
                        ],
                      ),
                    ),
                  if (!_showOriginal && state.activeTool == EditorTool.mosaic)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: _CanvasControls(
                        children: [
                          Text('笔刷 ${(state.mosaicRadius * 2).round()} px'),
                          SizedBox(
                            width: 106,
                            child: Slider(
                              label: '${(state.mosaicRadius * 2).round()} px',
                              min: 4,
                              max: 120,
                              value: state.mosaicRadius,
                              onChanged: state.isSaving
                                  ? null
                                  : context.read<EditorCubit>().setMosaicRadius,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  static final _ratios = {
    0.0: '自由',
    1.0: '1:1',
    4 / 3: '4:3',
    3 / 2: '3:2',
    16 / 9: '16:9',
    9 / 16: '9:16',
  };

  EditorSelection? _hitAnnotation(
    EditorDocument document,
    Offset point,
    double scale,
  ) {
    final tolerance = 10 / scale;
    for (var index = document.marks.length - 1; index >= 0; index--) {
      if (document.marks[index].hitTest(point, tolerance)) {
        return (text: false, index: index);
      }
    }
    for (var index = document.textAnnotations.length - 1; index >= 0; index--) {
      if (ImageEditService.textBounds(
        document.textAnnotations[index],
      ).inflate(tolerance).contains(point)) {
        return (text: true, index: index);
      }
    }
    return null;
  }

  EditorDocument _previewDocument(EditorState state, EditorDocument document) {
    final selection = state.annotationSelection;
    if (_draftTool != EditorTool.select ||
        _start == null ||
        _current == null ||
        selection == null) {
      return document;
    }
    return EditorCubit.moveSelectedAnnotation(
      document,
      selection,
      _current! - _start!,
    );
  }

  EditorMark? _shapePreview() {
    if (_start == null || _current == null) return null;
    final kind = switch (_draftTool) {
      EditorTool.arrow => EditorMarkKind.arrow,
      EditorTool.rectangle => EditorMarkKind.rectangle,
      EditorTool.cover => EditorMarkKind.cover,
      _ => null,
    };
    return kind == null ? null : EditorMark(kind, _start!, _current!);
  }

  static const _corners = [
    Alignment.topLeft,
    Alignment.topRight,
    Alignment.bottomLeft,
    Alignment.bottomRight,
  ];

  void _startGesture(EditorState state, Offset point, double scale) {
    if (state.activeTool == EditorTool.text) return;
    if (state.activeTool == EditorTool.select && state.document != null) {
      context.read<EditorCubit>().selectAnnotation(
        _hitAnnotation(state.document!, point, scale),
      );
    }
    setState(() {
      _draftTool = state.activeTool;
      _start = _current = point;
      _resizeCorner = null;
      _initialSelection = null;
      final selection = state.cropSelection;
      if (_draftTool == EditorTool.crop && selection != null) {
        for (final corner in _corners) {
          if ((corner.withinRect(selection) - point).distance <= 12 / scale) {
            _resizeCorner = corner;
            break;
          }
        }
        if (_resizeCorner != null || selection.contains(point)) {
          _initialSelection = selection;
        }
      }
      _mosaicPoints
        ..clear()
        ..add(point);
    });
  }

  void _updateGesture(Offset point, double radius) {
    if (_draftTool == null) return;
    setState(() {
      _current = point;
      if (_draftTool == EditorTool.mosaic) {
        final previous = _mosaicPoints.last;
        final distance = (point - previous).distance;
        final steps = (distance / (radius / 2)).ceil().clamp(1, 1000);
        for (var step = 1; step <= steps; step++) {
          _mosaicPoints.add(Offset.lerp(previous, point, step / steps)!);
        }
      }
    });
  }

  Rect _cropRect(Size size, {Rect? fallback, double ratio = 0}) {
    final start = _start;
    final current = _current;
    if (_draftTool != EditorTool.crop || start == null || current == null) {
      return fallback ?? Rect.zero;
    }
    final selection = _initialSelection;
    final corner = _resizeCorner;
    if (selection == null) {
      return _aspectRect(start, current, size, ratio);
    }
    if (corner != null) {
      final opposite = Alignment(-corner.x, -corner.y);
      return _aspectRect(opposite.withinRect(selection), current, size, ratio);
    }
    final delta = current - start;
    return selection.translate(
      delta.dx.clamp(-selection.left, size.width - selection.right),
      delta.dy.clamp(-selection.top, size.height - selection.bottom),
    );
  }

  Rect _aspectRect(Offset anchor, Offset pointer, Size size, double ratio) {
    final bounds = Offset.zero & size;
    if (ratio <= 0) return Rect.fromPoints(anchor, pointer).intersect(bounds);
    final dirX = pointer.dx >= anchor.dx ? 1 : -1;
    final dirY = pointer.dy >= anchor.dy ? 1 : -1;
    final maxW = dirX > 0 ? size.width - anchor.dx : anchor.dx;
    final maxH = dirY > 0 ? size.height - anchor.dy : anchor.dy;
    final delta = pointer - anchor;
    final width = math
        .min(
          math.max(delta.dx.abs(), delta.dy.abs() * ratio),
          math.min(maxW, maxH * ratio),
        )
        .clamp(0.0, double.infinity);
    return Rect.fromPoints(
      anchor,
      anchor + Offset(dirX * width, dirY * width / ratio),
    );
  }

  void _finishGesture(EditorState state, Size imageSize) {
    final start = _start;
    final current = _current;
    final cubit = context.read<EditorCubit>();
    if (start != null && current != null) {
      switch (_draftTool) {
        case EditorTool.crop:
          cubit.selectCrop(_cropRect(imageSize, ratio: state.cropRatio));
        case EditorTool.circle:
          cubit.addCircle(Rect.fromPoints(start, current));
        case EditorTool.mosaic:
          cubit.addMosaicStroke(_mosaicPoints, radius: state.mosaicRadius);
        case EditorTool.select:
          cubit.moveAnnotation(current - start);
        case EditorTool.arrow || EditorTool.rectangle || EditorTool.cover:
          if (_shapePreview() case final mark?) cubit.addMark(mark);
        case EditorTool.text || null:
          break;
      }
    }
    _clearDraft();
  }

  void _clearDraft() {
    if (!mounted) return;
    setState(() {
      _draftTool = null;
      _start = _current = null;
      _mosaicPoints.clear();
    });
  }
}

class _CanvasControls extends StatelessWidget {
  const _CanvasControls({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: XPhotoTheme.elevated,
    shape: RoundedRectangleBorder(
      side: const BorderSide(color: XPhotoTheme.border),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

class _EditorPainter extends CustomPainter {
  const _EditorPainter({
    required this.sourceImage,
    required this.pixelatedImage,
    required this.document,
    required this.cropSelection,
    required this.canvasScale,
    required this.circle,
    required this.previewStroke,
    required this.previewMark,
    required this.selection,
  });

  final ui.Image sourceImage;
  final ui.Image pixelatedImage;
  final EditorDocument document;
  final Rect? cropSelection;
  final double canvasScale;
  final Rect? circle;
  final EditorMosaicStroke? previewStroke;
  final EditorMark? previewMark;
  final EditorSelection? selection;

  @override
  void paint(Canvas canvas, Size size) {
    ImageEditService.paintDocument(
      canvas: canvas,
      sourceImage: sourceImage,
      pixelatedImage: pixelatedImage,
      document: document,
      previewStroke: previewStroke,
      previewMark: previewMark,
    );
    if (selection case final target?) {
      final bounds = target.text
          ? ImageEditService.textBounds(document.textAnnotations[target.index])
          : document.marks[target.index].bounds;
      canvas.drawRect(
        bounds.inflate(4 / canvasScale),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / canvasScale
          ..color = XPhotoTheme.accent,
      );
    }
    if (cropSelection case final rect?) {
      final shade = Path()
        ..addRect(Offset.zero & size)
        ..addRect(rect)
        ..fillType = PathFillType.evenOdd;
      canvas.drawPath(shade, Paint()..color = Colors.black45);
      canvas.drawRect(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / canvasScale
          ..color = Colors.white,
      );
      for (final grip in [
        rect.topLeft,
        rect.topRight,
        rect.bottomLeft,
        rect.bottomRight,
      ]) {
        canvas.drawCircle(grip, 4 / canvasScale, Paint()..color = Colors.white);
      }
    }
    if (circle case final rect?) {
      canvas.drawOval(
        rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = Colors.redAccent,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EditorPainter oldDelegate) =>
      oldDelegate.document != document ||
      oldDelegate.sourceImage != sourceImage ||
      oldDelegate.pixelatedImage != pixelatedImage ||
      oldDelegate.cropSelection != cropSelection ||
      oldDelegate.canvasScale != canvasScale ||
      oldDelegate.circle != circle ||
      oldDelegate.previewStroke != previewStroke ||
      oldDelegate.previewMark != previewMark ||
      oldDelegate.selection != selection;
}
