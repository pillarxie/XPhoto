import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/model/editing/editor_document.dart';
import 'package:xphoto/model/editing/editor_elements.dart';

void main() {
  test('clockwise and counter-clockwise rotation keep elements aligned', () {
    final original = EditorDocument(
      geometry: EditorGeometry.identity(const Size(100, 60)),
      textAnnotations: const [
        EditorTextElement(
          text: 'note',
          position: Offset(20, 10),
          fontSize: 12,
          colorValue: 0xFFFF0000,
        ),
      ],
      circles: const [
        EditorCircleElement(
          rect: Rect.fromLTWH(10, 5, 20, 15),
          colorValue: 0xFFFF0000,
          strokeWidth: 2,
        ),
      ],
    );

    final clockwise = original.rotateClockwise();
    expect(clockwise.geometry.canvasSize, const Size(60, 100));
    expect(clockwise.textAnnotations.single.position, const Offset(50, 20));
    expect(clockwise.textAnnotations.single.quarterTurns, 1);
    expect(clockwise.circles.single.rect, const Rect.fromLTRB(40, 10, 55, 30));

    expect(clockwise.rotateCounterClockwise(), original);
  });

  test('crop translates geometry and every annotation into the new canvas', () {
    final original = EditorDocument(
      geometry: EditorGeometry.identity(const Size(120, 80)),
      textAnnotations: const [
        EditorTextElement(
          text: 'note',
          position: Offset(40, 30),
          fontSize: 12,
          colorValue: 0xFFFFFFFF,
        ),
      ],
      mosaicStrokes: const [
        EditorMosaicStroke(points: [Offset(50, 40)], radius: 10),
      ],
    );

    final cropped = original.crop(const Rect.fromLTWH(20, 10, 60, 50));

    expect(cropped.geometry.canvasSize, const Size(60, 50));
    expect(cropped.geometry.transform(Offset.zero), const Offset(-20, -10));
    expect(cropped.textAnnotations.single.position, const Offset(20, 20));
    expect(cropped.mosaicStrokes.single.points.single, const Offset(30, 30));
  });

  test('zero-area crop is ignored', () {
    final document = EditorDocument.empty(const Size(100, 100));
    expect(document.crop(const Rect.fromLTWH(10, 10, 0, 50)), same(document));
  });
}
