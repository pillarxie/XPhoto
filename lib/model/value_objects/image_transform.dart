import 'dart:ui';
import 'dart:math' as math;

/// 图片变换值对象（不可变）
///
/// 管理缩放、旋转、平移，不与 UI 框架耦合。
class ImageTransform {
  final double scale;
  final int rotation; // 0, 90, 180, 270
  final Offset offset;

  static const minScale = 0.2;
  static const maxScale = 10.0;
  static const minimumVisibleExtent = 48.0;

  static const identity = ImageTransform(
    scale: 1.0,
    rotation: 0,
    offset: Offset.zero,
  );

  const ImageTransform({
    required this.scale,
    required this.rotation,
    required this.offset,
  });

  /// 适应窗口的缩放比例
  static double fitScale(Size imageSize, Size viewportSize) {
    if (imageSize.isEmpty || viewportSize.isEmpty) return 1.0;
    final wRatio = viewportSize.width / imageSize.width;
    final hRatio = viewportSize.height / imageSize.height;
    return (wRatio < hRatio ? wRatio : hRatio)
        .clamp(minScale, maxScale)
        .toDouble();
  }

  /// Returns the image layout factor used by fit-window rendering.
  ///
  /// The factor never upscales a small image. Quarter-turn rotations use the
  /// rotated bounding dimensions so the rendered result still fits.
  static double fitLayoutFactor({
    required Size imageSize,
    required Size viewportSize,
    required int rotation,
  }) {
    if (!_isUsableSize(imageSize) || !_isUsableSize(viewportSize)) return 1.0;
    final normalizedRotation = ((rotation % 360) + 360) % 360;
    final swapsAxes = normalizedRotation == 90 || normalizedRotation == 270;
    final boundingWidth = swapsAxes ? imageSize.height : imageSize.width;
    final boundingHeight = swapsAxes ? imageSize.width : imageSize.height;
    return math.min(
      1.0,
      math.min(
        viewportSize.width / boundingWidth,
        viewportSize.height / boundingHeight,
      ),
    );
  }

  /// Limits [candidateOffset] so the rotated image remains visible in both
  /// axes of [viewportSize].
  ///
  /// The rendered image is first laid out at its untransformed contain size,
  /// then rotated around the viewport centre, and finally transformed by
  /// `scale * point + offset`. The constraint therefore applies to the
  /// rotated image's scaled axis-aligned bounds.
  static Offset constrainOffset({
    required Offset candidateOffset,
    required Size viewportSize,
    required Size imageSize,
    required int rotation,
    required double scale,
    bool fitToViewport = true,
    double minimumVisible = minimumVisibleExtent,
  }) {
    if (!_isUsableSize(viewportSize) ||
        !_isUsableSize(imageSize) ||
        !scale.isFinite ||
        scale <= 0 ||
        !minimumVisible.isFinite ||
        minimumVisible < 0) {
      return candidateOffset;
    }

    // “适应窗口”只缩小大图，不强制放大小图；原始大小始终按 1:1 布局。
    final layoutFactor = fitToViewport
        ? fitLayoutFactor(
            imageSize: imageSize,
            viewportSize: viewportSize,
            rotation: rotation,
          )
        : 1.0;
    final displaySize = Size(
      imageSize.width * layoutFactor,
      imageSize.height * layoutFactor,
    );
    final imageRect = Rect.fromCenter(
      center: viewportSize.center(Offset.zero),
      width: displaySize.width,
      height: displaySize.height,
    );
    final rotatedBounds = _rotatedBounds(
      imageRect,
      viewportSize.center(Offset.zero),
      rotation * math.pi / 180,
    );
    final scaledBounds = Rect.fromLTRB(
      rotatedBounds.left * scale,
      rotatedBounds.top * scale,
      rotatedBounds.right * scale,
      rotatedBounds.bottom * scale,
    );

    final visibleX = math.min(minimumVisible, scaledBounds.width);
    final visibleY = math.min(minimumVisible, scaledBounds.height);
    final minX = visibleX - scaledBounds.right;
    final maxX = viewportSize.width - visibleX - scaledBounds.left;
    final minY = visibleY - scaledBounds.bottom;
    final maxY = viewportSize.height - visibleY - scaledBounds.top;

    return Offset(
      _clampAxis(candidateOffset.dx, minX, maxX),
      _clampAxis(candidateOffset.dy, minY, maxY),
    );
  }

  static bool _isUsableSize(Size size) =>
      size.width.isFinite &&
      size.height.isFinite &&
      size.width > 0 &&
      size.height > 0;

  static Rect _rotatedBounds(Rect rect, Offset centre, double angle) {
    if (angle == 0) return rect;

    final sin = math.sin(angle);
    final cos = math.cos(angle);
    Offset rotate(Offset point) {
      final delta = point - centre;
      return Offset(
        centre.dx + delta.dx * cos - delta.dy * sin,
        centre.dy + delta.dx * sin + delta.dy * cos,
      );
    }

    return Rect.fromPoints(
      rotate(rect.topLeft),
      rotate(rect.bottomRight),
    ).expandToInclude(
      Rect.fromPoints(rotate(rect.topRight), rotate(rect.bottomLeft)),
    );
  }

  static double _clampAxis(double value, double lower, double upper) {
    if (!value.isFinite || !lower.isFinite || !upper.isFinite) return value;
    if (lower > upper) return (lower + upper) / 2;
    return value.clamp(lower, upper).toDouble();
  }

  ImageTransform copyWith({double? scale, int? rotation, Offset? offset}) {
    return ImageTransform(
      scale: scale ?? this.scale,
      rotation: rotation ?? this.rotation,
      offset: offset ?? this.offset,
    );
  }

  /// 新的缩放值，钳制在有效范围
  ImageTransform withScale(double newScale) {
    return copyWith(scale: newScale.clamp(minScale, maxScale));
  }

  /// 围绕 [focalPoint] 缩放，并保持该点对应的图片内容不移动。
  ///
  /// 变换矩阵使用 `scale * point + offset` 的形式。缩放比例由 `scale`
  /// 变为 `newScale` 时，平移量必须同时更新为
  /// `r * offset + (1 - r) * focalPoint`，其中 `r = newScale / scale`。
  ImageTransform scaleAround(Offset focalPoint, double newScale) {
    final targetScale = newScale.clamp(minScale, maxScale).toDouble();
    if (targetScale == scale) return this;

    final ratio = targetScale / scale;

    return copyWith(
      scale: targetScale,
      offset: offset * ratio + focalPoint * (1 - ratio),
    );
  }

  /// 叠加旋转角度（规范化到 [0, 360)）
  ImageTransform withRotationDelta(int delta) {
    final newRotation = (rotation + delta) % 360;
    return copyWith(
      rotation: newRotation < 0 ? newRotation + 360 : newRotation,
      offset: Offset.zero, // 旋转后重置平移
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ImageTransform &&
          scale == other.scale &&
          rotation == other.rotation &&
          offset == other.offset;

  @override
  int get hashCode => Object.hash(scale, rotation, offset);

  @override
  String toString() =>
      'ImageTransform(scale: ${scale.toStringAsFixed(2)}, rotation: $rotation°, offset: $offset)';
}
