import 'dart:ui';

import 'package:equatable/equatable.dart';

import 'editor_elements.dart';

/// 从原图坐标到当前编辑画布坐标的二维仿射变换。
class EditorGeometry extends Equatable {
  const EditorGeometry({
    required this.sourceSize,
    required this.canvasSize,
    this.a = 1,
    this.b = 0,
    this.c = 0,
    this.d = 1,
    this.tx = 0,
    this.ty = 0,
  });

  factory EditorGeometry.identity(Size size) =>
      EditorGeometry(sourceSize: size, canvasSize: size);

  final Size sourceSize;
  final Size canvasSize;
  final double a;
  final double b;
  final double c;
  final double d;
  final double tx;
  final double ty;

  Offset transform(Offset point) => Offset(
    a * point.dx + c * point.dy + tx,
    b * point.dx + d * point.dy + ty,
  );

  EditorGeometry rotateClockwise() => _prepend(
    na: 0,
    nb: 1,
    nc: -1,
    nd: 0,
    ntx: canvasSize.height,
    nty: 0,
    nextSize: Size(canvasSize.height, canvasSize.width),
  );

  EditorGeometry rotateCounterClockwise() => _prepend(
    na: 0,
    nb: -1,
    nc: 1,
    nd: 0,
    ntx: 0,
    nty: canvasSize.width,
    nextSize: Size(canvasSize.height, canvasSize.width),
  );

  EditorGeometry crop(Rect rect) => _prepend(
    na: 1,
    nb: 0,
    nc: 0,
    nd: 1,
    ntx: -rect.left,
    nty: -rect.top,
    nextSize: rect.size,
  );

  EditorGeometry _prepend({
    required double na,
    required double nb,
    required double nc,
    required double nd,
    required double ntx,
    required double nty,
    required Size nextSize,
  }) {
    return EditorGeometry(
      sourceSize: sourceSize,
      canvasSize: nextSize,
      a: na * a + nc * b,
      b: nb * a + nd * b,
      c: na * c + nc * d,
      d: nb * c + nd * d,
      tx: na * tx + nc * ty + ntx,
      ty: nb * tx + nd * ty + nty,
    );
  }

  @override
  List<Object?> get props => [sourceSize, canvasSize, a, b, c, d, tx, ty];
}

class EditorDocument extends Equatable {
  const EditorDocument({
    required this.geometry,
    this.textAnnotations = const [],
    this.circles = const [],
    this.marks = const [],
    this.mosaicStrokes = const [],
    this.watermark,
  });

  factory EditorDocument.empty(Size sourceSize) =>
      EditorDocument(geometry: EditorGeometry.identity(sourceSize));

  final EditorGeometry geometry;
  final List<EditorTextElement> textAnnotations;
  final List<EditorCircleElement> circles;
  final List<EditorMark> marks;
  final List<EditorMosaicStroke> mosaicStrokes;
  final EditorTextElement? watermark;

  EditorDocument rotateClockwise() => _transformElements(
    (point) => Offset(geometry.canvasSize.height - point.dy, point.dx),
    geometry.rotateClockwise(),
    rotationDelta: 1,
  );

  EditorDocument rotateCounterClockwise() => _transformElements(
    (point) => Offset(point.dy, geometry.canvasSize.width - point.dx),
    geometry.rotateCounterClockwise(),
    rotationDelta: -1,
  );

  EditorDocument crop(Rect requestedRect) {
    final bounds = Offset.zero & geometry.canvasSize;
    final rect = requestedRect.intersect(bounds);
    if (rect.width < 1 || rect.height < 1) return this;
    return _transformElements(
      (point) => point - rect.topLeft,
      geometry.crop(rect),
    );
  }

  EditorDocument _transformElements(
    Offset Function(Offset point) transform,
    EditorGeometry nextGeometry, {
    int rotationDelta = 0,
  }) {
    return EditorDocument(
      geometry: nextGeometry,
      textAnnotations: List.unmodifiable(
        textAnnotations.map(
          (item) => item.transformed(transform, rotationDelta: rotationDelta),
        ),
      ),
      marks: List.unmodifiable(
        marks.map((mark) => mark.transformed(transform)),
      ),
      circles: List.unmodifiable(
        circles.map((item) => item.transformed(transform)),
      ),
      mosaicStrokes: List.unmodifiable(
        mosaicStrokes.map((item) => item.transformed(transform)),
      ),
      watermark: watermark?.transformed(
        transform,
        rotationDelta: rotationDelta,
      ),
    );
  }

  EditorDocument copyWith({
    EditorGeometry? geometry,
    List<EditorTextElement>? textAnnotations,
    List<EditorCircleElement>? circles,
    List<EditorMark>? marks,
    List<EditorMosaicStroke>? mosaicStrokes,
    EditorTextElement? watermark,
    bool clearWatermark = false,
  }) {
    return EditorDocument(
      geometry: geometry ?? this.geometry,
      textAnnotations: textAnnotations ?? this.textAnnotations,
      circles: circles ?? this.circles,
      marks: marks ?? this.marks,
      mosaicStrokes: mosaicStrokes ?? this.mosaicStrokes,
      watermark: clearWatermark ? null : (watermark ?? this.watermark),
    );
  }

  @override
  List<Object?> get props => [
    geometry,
    textAnnotations,
    circles,
    marks,
    mosaicStrokes,
    watermark,
  ];
}
