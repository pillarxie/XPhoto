import 'dart:ui';

import 'package:equatable/equatable.dart';

class EditorTextElement extends Equatable {
  const EditorTextElement({
    required this.text,
    required this.position,
    required this.fontSize,
    required this.colorValue,
    this.opacity = 1,
    this.quarterTurns = 0,
  });

  final String text;
  final Offset position;
  final double fontSize;
  final int colorValue;
  final double opacity;
  final int quarterTurns;

  EditorTextElement transformed(
    Offset Function(Offset point) transform, {
    int rotationDelta = 0,
  }) {
    return EditorTextElement(
      text: text,
      position: transform(position),
      fontSize: fontSize,
      colorValue: colorValue,
      opacity: opacity,
      quarterTurns: (quarterTurns + rotationDelta) % 4,
    );
  }

  @override
  List<Object?> get props => [
    text,
    position,
    fontSize,
    colorValue,
    opacity,
    quarterTurns,
  ];
}

class EditorCircleElement extends Equatable {
  const EditorCircleElement({
    required this.rect,
    required this.colorValue,
    required this.strokeWidth,
  });

  final Rect rect;
  final int colorValue;
  final double strokeWidth;

  EditorCircleElement transformed(Offset Function(Offset point) transform) {
    final corners = [
      transform(rect.topLeft),
      transform(rect.topRight),
      transform(rect.bottomLeft),
      transform(rect.bottomRight),
    ];
    final xs = corners.map((point) => point.dx);
    final ys = corners.map((point) => point.dy);
    return EditorCircleElement(
      rect: Rect.fromLTRB(
        xs.reduce((a, b) => a < b ? a : b),
        ys.reduce((a, b) => a < b ? a : b),
        xs.reduce((a, b) => a > b ? a : b),
        ys.reduce((a, b) => a > b ? a : b),
      ),
      colorValue: colorValue,
      strokeWidth: strokeWidth,
    );
  }

  @override
  List<Object?> get props => [rect, colorValue, strokeWidth];
}

class EditorMosaicStroke extends Equatable {
  const EditorMosaicStroke({required this.points, required this.radius});

  final List<Offset> points;
  final double radius;

  EditorMosaicStroke transformed(Offset Function(Offset point) transform) {
    return EditorMosaicStroke(
      points: List.unmodifiable(points.map(transform)),
      radius: radius,
    );
  }

  @override
  List<Object?> get props => [points, radius];
}

enum EditorMarkKind { arrow, rectangle, cover }

class EditorMark extends Equatable {
  const EditorMark(this.kind, this.start, this.end);

  final EditorMarkKind kind;
  final Offset start;
  final Offset end;

  Rect get bounds => Rect.fromPoints(start, end);

  EditorMark transformed(Offset Function(Offset) transform) =>
      EditorMark(kind, transform(start), transform(end));

  bool hitTest(Offset point, double tolerance) {
    if (kind != EditorMarkKind.arrow) {
      return bounds.inflate(tolerance).contains(point);
    }
    final direction = end - start;
    if (direction.distanceSquared == 0) {
      return (point - start).distance <= tolerance;
    }
    final delta = point - start;
    final fraction =
        ((delta.dx * direction.dx + delta.dy * direction.dy) /
                direction.distanceSquared)
            .clamp(0.0, 1.0);
    return (point - start - direction * fraction).distance <= tolerance;
  }

  @override
  List<Object?> get props => [kind, start, end];
}

typedef EditorSelection = ({bool text, int index});
