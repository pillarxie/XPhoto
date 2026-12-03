import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/model/enums/view_mode.dart' as domain;
import 'package:xphoto/model/value_objects/image_transform.dart';
import 'package:xphoto/pages/viewer/cubit.dart';
import 'package:xphoto/pages/viewer/state.dart';
import 'package:xphoto/service/directory_scanner_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  group('ImageTransform.scaleAround', () {
    test('keeps the image content beneath the focal point stationary', () {
      const focalPoint = ui.Offset(320, 180);
      const transform = ImageTransform(
        scale: 2.0,
        rotation: 0,
        offset: ui.Offset(84, -36),
      );

      final imagePointBefore =
          (focalPoint - transform.offset) / transform.scale;
      final scaled = transform.scaleAround(focalPoint, 3.5);
      final focalPointAfter = imagePointBefore * scaled.scale + scaled.offset;

      expect(focalPointAfter.dx, closeTo(focalPoint.dx, 0.001));
      expect(focalPointAfter.dy, closeTo(focalPoint.dy, 0.001));
    });

    test(
      'returns itself when the target scale is unchanged after clamping',
      () {
        const transform = ImageTransform(
          scale: ImageTransform.maxScale,
          rotation: 0,
          offset: ui.Offset(24, -12),
        );

        expect(
          identical(
            transform,
            transform.scaleAround(const ui.Offset(320, 180), 100),
          ),
          isTrue,
        );
      },
    );

    test('clamps direct and focal-point scaling to twenty percent', () {
      const transform = ImageTransform.identity;

      expect(transform.withScale(0.01).scale, ImageTransform.minScale);

      final scaled = transform.scaleAround(const ui.Offset(200, 150), 0.01);
      expect(scaled.scale, ImageTransform.minScale);
      _expectScenePointFixed(
        transform: scaled,
        focalPoint: const ui.Offset(200, 150),
        expected: const ui.Offset(200, 150),
      );
    });
  });

  group('ImageTransform.constrainOffset', () {
    const viewportSize = ui.Size(800, 600);
    const largeImageSize = ui.Size(1600, 800);

    test('clamps a large scaled image on all four sides', () {
      const expectedBounds = _OffsetBounds(
        minX: -1552,
        maxX: 752,
        minY: -952,
        maxY: 352,
      );

      expect(
        _constrainLarge(const ui.Offset(-10000, 0)),
        ui.Offset(expectedBounds.minX, 0),
      );
      expect(
        _constrainLarge(const ui.Offset(10000, 0)),
        ui.Offset(expectedBounds.maxX, 0),
      );
      expect(
        _constrainLarge(const ui.Offset(0, -10000)),
        ui.Offset(0, expectedBounds.minY),
      );
      expect(
        _constrainLarge(const ui.Offset(0, 10000)),
        ui.Offset(0, expectedBounds.maxY),
      );
      expect(
        _constrainLarge(const ui.Offset(125, -240)),
        const ui.Offset(125, -240),
      );
    });

    test('keeps an image smaller than 48 pixels fully visible per axis', () {
      const imageSize = ui.Size(30, 20);

      expect(
        ImageTransform.constrainOffset(
          candidateOffset: const ui.Offset(-10000, -10000),
          viewportSize: viewportSize,
          imageSize: imageSize,
          rotation: 0,
          scale: 1,
        ),
        const ui.Offset(-385, -290),
      );
      expect(
        ImageTransform.constrainOffset(
          candidateOffset: const ui.Offset(10000, 10000),
          viewportSize: viewportSize,
          imageSize: imageSize,
          rotation: 0,
          scale: 1,
        ),
        const ui.Offset(385, 290),
      );
    });

    test('uses the rotated bounds for a ninety-degree image', () {
      expect(
        ImageTransform.constrainOffset(
          candidateOffset: const ui.Offset(-10000, -10000),
          viewportSize: viewportSize,
          imageSize: largeImageSize,
          rotation: 90,
          scale: 1,
        ),
        const ui.Offset(-502, -552),
      );
      expect(
        ImageTransform.constrainOffset(
          candidateOffset: const ui.Offset(10000, 10000),
          viewportSize: viewportSize,
          imageSize: largeImageSize,
          rotation: 90,
          scale: 1,
        ),
        const ui.Offset(502, 552),
      );
    });

    test('fit layout factor handles both quarter-turn directions', () {
      for (final rotation in [90, 270]) {
        expect(
          ImageTransform.fitLayoutFactor(
            imageSize: const ui.Size(1200, 400),
            viewportSize: viewportSize,
            rotation: rotation,
          ),
          0.5,
        );
      }
      expect(
        ImageTransform.fitLayoutFactor(
          imageSize: const ui.Size(30, 20),
          viewportSize: viewportSize,
          rotation: 90,
        ),
        1,
      );
    });
  });

  group('ViewerCubit transform controls', () {
    late _TestViewerCubit cubit;

    setUp(() {
      cubit = _createCubit();
    });

    tearDown(() => cubit.close());

    test('original-size resets zoom and pan while preserving orientation', () {
      cubit.seed(
        const ViewerState(
          transform: ImageTransform(
            scale: 2.5,
            rotation: 0,
            offset: ui.Offset(240, -96),
          ),
          isLoading: false,
        ),
      );
      cubit.rotateClockwise();

      cubit.zoomOriginal();

      expect(cubit.state.transform.scale, 1.0);
      expect(cubit.state.transform.offset, ui.Offset.zero);
      expect(cubit.state.transform.rotation, 90);
      cubit.zoomToPreset(.5);
      expect(cubit.state.transform.rotation, 90);
      cubit.zoomFit();
      expect(cubit.state.transform.rotation, 90);
      expect(cubit.state.viewMode, domain.ViewMode.fitWindow);
    });

    test('effective scale includes the fit-window layout factor', () {
      const state = ViewerState(
        imageSize: ui.Size(1600, 1200),
        canvasSize: ui.Size(800, 600),
        transform: ImageTransform.identity,
        viewMode: domain.ViewMode.fitWindow,
        isLoading: false,
      );

      expect(state.effectiveScale, .5);
    });

    test('preset zoom switches to the original-size rendering baseline', () {
      cubit.seed(
        const ViewerState(
          imageSize: ui.Size(1600, 1200),
          canvasSize: ui.Size(800, 600),
          viewMode: domain.ViewMode.fitWindow,
          isLoading: false,
        ),
      );

      cubit.zoomToPreset(2);

      expect(cubit.state.viewMode, domain.ViewMode.originalSize);
      expect(cubit.state.transform.scale, 2);
      expect(cubit.state.effectiveScale, 2);
    });

    test('fit-to-window resets a previous gesture offset', () {
      cubit.seed(
        const ViewerState(
          transform: ImageTransform(
            scale: 2.5,
            rotation: 0,
            offset: ui.Offset(240, -96),
          ),
          isLoading: false,
        ),
      );

      cubit.zoomFit();

      expect(cubit.state.transform.scale, 1.0);
      expect(cubit.state.transform.offset, ui.Offset.zero);
      expect(cubit.state.viewMode, domain.ViewMode.fitWindow);
    });

    test('zoom in uses the reported canvas center as its focal point', () {
      cubit.updateCanvasSize(const ui.Size(800, 600));
      cubit.seed(
        const ViewerState(
          transform: ImageTransform(
            scale: 2.0,
            rotation: 0,
            offset: ui.Offset(100, -50),
          ),
          isLoading: false,
        ),
      );

      cubit.zoomIn();

      expect(cubit.state.transform.scale, closeTo(2.2, 0.001));
      expect(cubit.state.transform.offset.dx, closeTo(70, 0.001));
      expect(cubit.state.transform.offset.dy, closeTo(-85, 0.001));
    });

    test('zoom out uses the reported canvas center as its focal point', () {
      cubit.updateCanvasSize(const ui.Size(800, 600));
      cubit.seed(
        const ViewerState(
          transform: ImageTransform(
            scale: 2.0,
            rotation: 0,
            offset: ui.Offset(100, -50),
          ),
          isLoading: false,
        ),
      );

      cubit.zoomOut();

      expect(cubit.state.transform.scale, closeTo(2.0 / 1.1, 0.001));
      expect(cubit.state.transform.offset.dx, closeTo(127.2727, 0.001));
      expect(cubit.state.transform.offset.dy, closeTo(-18.1818, 0.001));
    });

    test('zooms around an explicit gesture focal point', () {
      cubit.seed(
        const ViewerState(
          transform: ImageTransform(
            scale: 2.0,
            rotation: 0,
            offset: ui.Offset(100, -50),
          ),
          isLoading: false,
        ),
      );

      cubit.zoomAt(focalPoint: const ui.Offset(120, 180), factor: 1.1);

      expect(cubit.state.transform.scale, closeTo(2.2, 0.001));
      expect(cubit.state.transform.offset.dx, closeTo(98, 0.001));
      expect(cubit.state.transform.offset.dy, closeTo(-73, 0.001));
    });

    test('does not zoom before a canvas size is reported', () {
      cubit.seed(
        const ViewerState(
          transform: ImageTransform(
            scale: 2.0,
            rotation: 0,
            offset: ui.Offset(100, -50),
          ),
          isLoading: false,
        ),
      );

      cubit.zoomIn();

      expect(cubit.state.transform.scale, 2.0);
      expect(cubit.state.transform.offset, const ui.Offset(100, -50));
    });

    test('pans by the supplied canvas delta', () {
      cubit.seed(
        const ViewerState(
          transform: ImageTransform(
            scale: 2.0,
            rotation: 0,
            offset: ui.Offset(100, -50),
          ),
          isLoading: false,
        ),
      );

      cubit.panBy(const ui.Offset(25, -15));

      expect(cubit.state.transform.offset, const ui.Offset(125, -65));
    });

    test('clamps Cubit zoom to twenty percent', () {
      cubit.updateCanvasSize(const ui.Size(800, 600));
      cubit.seed(
        const ViewerState(transform: ImageTransform.identity, isLoading: false),
      );

      cubit.zoomAt(focalPoint: const ui.Offset(200, 150), factor: 0.001);

      expect(cubit.state.transform.scale, ImageTransform.minScale);
      _expectScenePointFixed(
        transform: cubit.state.transform,
        focalPoint: const ui.Offset(200, 150),
        expected: const ui.Offset(200, 150),
      );
    });

    test('clamps extreme Cubit pans and preserves an in-range pan', () {
      cubit.updateCanvasSize(const ui.Size(800, 600));

      for (final testCase in <(ui.Offset, ui.Offset)>[
        (const ui.Offset(-10000, 0), const ui.Offset(-1552, 0)),
        (const ui.Offset(10000, 0), const ui.Offset(752, 0)),
        (const ui.Offset(0, -10000), const ui.Offset(0, -952)),
        (const ui.Offset(0, 10000), const ui.Offset(0, 352)),
        (const ui.Offset(125, -240), const ui.Offset(125, -240)),
      ]) {
        cubit.seed(
          const ViewerState(
            transform: ImageTransform(
              scale: 2,
              rotation: 0,
              offset: ui.Offset.zero,
            ),
            imageSize: ui.Size(1600, 800),
            isLoading: false,
          ),
        );

        cubit.panBy(testCase.$1);

        expect(cubit.state.transform.offset, testCase.$2);
        _expectMinimumVisible(
          transform: cubit.state.transform,
          viewportSize: const ui.Size(800, 600),
          imageSize: const ui.Size(1600, 800),
        );
      }
    });
  });
}

ui.Offset _constrainLarge(ui.Offset candidateOffset) {
  return ImageTransform.constrainOffset(
    candidateOffset: candidateOffset,
    viewportSize: const ui.Size(800, 600),
    imageSize: const ui.Size(1600, 800),
    rotation: 0,
    scale: 2,
  );
}

void _expectScenePointFixed({
  required ImageTransform transform,
  required ui.Offset focalPoint,
  required ui.Offset expected,
}) {
  final actual = (focalPoint - transform.offset) / transform.scale;
  expect(actual.dx, closeTo(expected.dx, 0.001));
  expect(actual.dy, closeTo(expected.dy, 0.001));
}

void _expectMinimumVisible({
  required ImageTransform transform,
  required ui.Size viewportSize,
  required ui.Size imageSize,
}) {
  final layoutFactor = (viewportSize.width / imageSize.width).clamp(0, 1);
  final displayedSize = ui.Size(
    imageSize.width * layoutFactor,
    imageSize.height * layoutFactor,
  );
  final unscaled = ui.Rect.fromCenter(
    center: viewportSize.center(ui.Offset.zero),
    width: displayedSize.width,
    height: displayedSize.height,
  );
  final projected = ui.Rect.fromLTRB(
    unscaled.left * transform.scale + transform.offset.dx,
    unscaled.top * transform.scale + transform.offset.dy,
    unscaled.right * transform.scale + transform.offset.dx,
    unscaled.bottom * transform.scale + transform.offset.dy,
  );
  final visible = projected.intersect(ui.Offset.zero & viewportSize);

  expect(
    visible.width,
    greaterThanOrEqualTo(
      imageSize.width < ImageTransform.minimumVisibleExtent
          ? imageSize.width
          : ImageTransform.minimumVisibleExtent,
    ),
  );
  expect(
    visible.height,
    greaterThanOrEqualTo(
      imageSize.height < ImageTransform.minimumVisibleExtent
          ? imageSize.height
          : ImageTransform.minimumVisibleExtent,
    ),
  );
}

class _OffsetBounds {
  const _OffsetBounds({
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
  });

  final double minX;
  final double maxX;
  final double minY;
  final double maxY;
}

_TestViewerCubit _createCubit() {
  return _TestViewerCubit();
}

class _TestViewerCubit extends ViewerCubit {
  _TestViewerCubit()
    : super(
        initialPath: '',
        scanner: DirectoryScannerService(),
        loader: ImageLoaderService(
          decoder: _UnusedImageDecoder(),
          cache: _UnusedImageCache(),
        ),
        clipboard: ClipboardService(),
      );

  void seed(ViewerState state) => emit(state);
}

class _UnusedImageDecoder implements ImageDecoderService {
  @override
  Future<ui.Image> decode(String path) => throw UnimplementedError();

  @override
  Future<ui.Size> decodeSize(String path) => throw UnimplementedError();

  @override
  Future<ui.Image> decodeThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  }) => throw UnimplementedError();
}

class _UnusedImageCache implements ImageCacheService {
  @override
  ui.Image? get(String path) => null;

  @override
  Future<void> preload(String path, ui.Image image) async {}

  @override
  void clear() {}

  @override
  int get size => 0;
}
