import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/core/constants/app_constants.dart';
import 'package:xphoto/core/theme/xphoto_theme.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/core/platform/trash_service.dart';
import 'package:xphoto/model/entities/image_item.dart';
import 'package:xphoto/pages/viewer/cubit.dart';
import 'package:xphoto/pages/viewer/state.dart';
import 'package:xphoto/pages/viewer/view.dart';
import 'package:xphoto/pages/viewer/widgets/image_grid.dart';
import 'package:xphoto/pages/viewer/widgets/image_comparison.dart';
import 'package:xphoto/service/directory_scanner_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  const viewportSize = Size(816, 600);
  final images = List.generate(
    12,
    (index) => ImageItem(
      path: '/does-not-exist/image-$index.png',
      fileName: 'image-$index.png',
      extension: 'png',
      fileSize: 0,
      modifiedAt: DateTime(2026),
    ),
  );

  Future<_TestViewerCubit> pumpViewer(
    WidgetTester tester, {
    int currentIndex = 0,
    Size surfaceSize = viewportSize,
    List<ImageItem>? imageList,
    TrashService? trash,
  }) async {
    await tester.binding.setSurfaceSize(surfaceSize);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final cubit = _TestViewerCubit(trash: trash)
      ..seed(
        ViewerState(
          imageList: imageList ?? images,
          currentIndex: currentIndex,
          isLoading: false,
        ),
      );
    addTearDown(cubit.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: XPhotoTheme.theme,
        home: BlocProvider<ViewerCubit>.value(
          value: cubit,
          child: const ViewerPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    return cubit;
  }

  testWidgets('toolbar is 52 high and canvas starts below it', (tester) async {
    await pumpViewer(tester);

    final toolbar = find.byKey(const ValueKey('viewer-toolbar'));
    final canvasRegion = find.byKey(const ValueKey('viewer-canvas-region'));

    expect(tester.getSize(toolbar).height, AppConstants.toolbarHeight);
    expect(AppConstants.toolbarHeight, 52);
    expect(
      tester.getTopLeft(canvasRegion).dy,
      tester.getBottomLeft(toolbar).dy,
    );
    expect(
      tester.getBottomLeft(canvasRegion).dy,
      tester.getTopLeft(find.byKey(const ValueKey('filmstrip-bar'))).dy,
    );
  });

  testWidgets('a single image does not show the filmstrip', (tester) async {
    await pumpViewer(tester, imageList: [images.first]);

    expect(find.byKey(const ValueKey('filmstrip-bar')), findsNothing);
    expect(find.byKey(const ValueKey('viewer-canvas-region')), findsOneWidget);
  });

  testWidgets('toolbar uses compact controls at the minimum window width', (
    tester,
  ) async {
    await pumpViewer(tester, surfaceSize: const Size(300, 600));

    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.rotate_left), findsNothing);
    expect(find.byIcon(Icons.rotate_right), findsNothing);
    expect(find.byIcon(Icons.more_horiz), findsOneWidget);
  });

  testWidgets('toolbar remains visible and interactive in a normal window', (
    tester,
  ) async {
    await pumpViewer(tester);
    final toolbar = find.byKey(const ValueKey('viewer-toolbar'));

    expect(toolbar, findsOneWidget);
    await tester.pump(AppConstants.controlsAutoHideDelay);

    expect(toolbar, findsOneWidget);
    expect(
      find.descendant(of: toolbar, matching: find.byType(IgnorePointer)),
      findsNothing,
    );
  });

  testWidgets(
    'fullscreen controls hide together and canvas hover reveals them',
    (tester) async {
      final cubit = await pumpViewer(tester);
      cubit.setFullScreen(true);
      await tester.pump();

      final toolbar = find.byKey(const ValueKey('viewer-toolbar'));
      final toolbarGate = find
          .ancestor(of: toolbar, matching: find.byType(IgnorePointer))
          .first;
      expect(tester.widget<IgnorePointer>(toolbarGate).ignoring, isFalse);

      await tester.pump(AppConstants.controlsAutoHideDelay);
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.widget<IgnorePointer>(toolbarGate).ignoring, isTrue);

      final region = find.byKey(const ValueKey('fullscreen-reveal-region'));
      final mouse = TestPointer(77, ui.PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(tester.getCenter(region)));
      await tester.pump();

      expect(tester.widget<IgnorePointer>(toolbarGate).ignoring, isFalse);

      await tester.pump(const Duration(seconds: 2));
      await tester.sendEventToBinding(mouse.hover(tester.getCenter(region)));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.widget<IgnorePointer>(toolbarGate).ignoring, isTrue);
    },
  );

  testWidgets(
    'toolbar refreshes the filename when an equal-length list changes',
    (tester) async {
      final cubit = await pumpViewer(tester);
      expect(find.textContaining('image-0.png'), findsOneWidget);

      final replacement = List<ImageItem>.of(images);
      replacement[0] = ImageItem(
        path: '/does-not-exist/replacement.png',
        fileName: 'replacement.png',
        extension: 'png',
        fileSize: 0,
        modifiedAt: DateTime(2026),
      );
      cubit.seed(cubit.state.copyWith(imageList: replacement));
      await tester.pump();

      expect(find.textContaining('replacement.png'), findsOneWidget);
      expect(find.textContaining('image-0.png'), findsNothing);
    },
  );

  testWidgets('filmstrip rebuilds when equal-length list content changes', (
    tester,
  ) async {
    final cubit = await pumpViewer(tester);
    expect(
      find.byKey(ValueKey('filmstrip-item-${images.first.path}')),
      findsOneWidget,
    );

    final replacement = List<ImageItem>.of(images);
    replacement[0] = ImageItem(
      path: '/does-not-exist/replacement.png',
      fileName: 'replacement.png',
      extension: 'png',
      fileSize: 0,
      modifiedAt: DateTime(2026),
    );
    cubit.seed(cubit.state.copyWith(imageList: replacement));
    await tester.pump();

    expect(
      find.byKey(
        const ValueKey('filmstrip-item-/does-not-exist/replacement.png'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('filmstrip-item-${images.first.path}')),
      findsNothing,
    );
  });

  testWidgets('filmstrip evicts replaced and disposed MemoryImage providers', (
    tester,
  ) async {
    PaintingBinding.instance.imageCache.clear();
    addTearDown(PaintingBinding.instance.imageCache.clear);
    final cubit = await pumpViewer(tester);
    final firstBytes = File(
      'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_16.png',
    ).readAsBytesSync();
    final secondBytes = File(
      'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_32.png',
    ).readAsBytesSync();

    cubit.seed(cubit.state.copyWith(thumbnails: {0: firstBytes}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final firstProvider = tester.widget<Image>(find.byType(Image)).image;
    expect(firstProvider, isA<MemoryImage>());
    expect(
      PaintingBinding.instance.imageCache.containsKey(firstProvider),
      isTrue,
    );

    cubit.seed(cubit.state.copyWith(thumbnails: {0: secondBytes}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final secondProvider = tester.widget<Image>(find.byType(Image)).image;
    expect(secondProvider, isNot(same(firstProvider)));
    expect(
      PaintingBinding.instance.imageCache.containsKey(firstProvider),
      isFalse,
    );
    expect(
      PaintingBinding.instance.imageCache.containsKey(secondProvider),
      isTrue,
    );

    cubit.seed(cubit.state.copyWith(clearThumbnails: true));
    await tester.pump();
    expect(
      PaintingBinding.instance.imageCache.containsKey(secondProvider),
      isFalse,
    );
  });

  testWidgets('more menu aligns checked rows and keeps toggles functional', (
    tester,
  ) async {
    final cubit = await pumpViewer(tester);
    await tester.tap(find.byKey(const ValueKey('viewer-more-menu')));
    await _pumpAnimations(tester);

    expect(find.text('⌘C'), findsOneWidget);
    expect(find.text('复制图片'), findsOneWidget);
    expect(
      tester.getTopRight(find.text('⌘C')).dx,
      tester.getTopRight(find.text('Space')).dx,
    );
    expect(
      tester.getTopLeft(find.text('按名称排序')).dx,
      tester.getTopLeft(find.text('按修改时间排序')).dx,
    );
    expect(
      tester.getTopLeft(find.text('原始大小')).dx,
      tester.getTopLeft(find.text('按名称排序')).dx,
    );
    expect(find.text('升序'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('more-filmstrip')));
    await _pumpAnimations(tester);
    expect(cubit.state.filmstripVisible, isFalse);
    expect(find.byKey(const ValueKey('filmstrip-bar')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('viewer-more-menu')));
    await _pumpAnimations(tester);
    await tester.tap(find.byKey(const ValueKey('more-filmstrip')));
    await _pumpAnimations(tester);
    expect(cubit.state.filmstripVisible, isTrue);
    expect(find.byKey(const ValueKey('filmstrip-bar')), findsOneWidget);
  });

  testWidgets('command-click selects two image paths and opens contrast view', (
    tester,
  ) async {
    await pumpViewer(tester);
    await tester.tap(find.byKey(const ValueKey('viewer-more-menu')));
    await _pumpAnimations(tester);
    await tester.tap(find.byKey(const ValueKey('more-grid')));
    await _pumpAnimations(tester);
    final grid = find.byType(ImageGrid);
    expect(grid, findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    for (final name in ['image-0.png', 'image-1.png']) {
      await tester.tap(find.descendant(of: grid, matching: find.text(name)));
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(find.text('已选 2 张'), findsOneWidget);
    await tester.tap(find.text('双图对比'));
    await _pumpAnimations(tester);
    expect(find.text('同步缩放与平移'), findsOneWidget);
    expect(find.byType(ImageComparison), findsOneWidget);
  });

  testWidgets('comparison controllers sync until unlinking', (tester) async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(40, 30);
    picture.dispose();
    addTearDown(image.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ImageComparison(
          first: images[0],
          second: images[1],
          loadImage: (_) async => image.clone(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final panes = tester
        .widgetList<InteractiveViewer>(find.byType(InteractiveViewer))
        .toList();
    final left = panes[0].transformationController!;
    final right = panes[1].transformationController!;
    left.value = Matrix4.diagonal3Values(2, 2, 2)
      ..setTranslationRaw(-30, -20, 0);
    expect(right.value.getMaxScaleOnAxis(), 2);
    expect(right.value.getTranslation().x, -30);

    await tester.tap(find.text('同步缩放与平移'));
    await tester.pumpAndSettle();
    left.value = Matrix4.diagonal3Values(3, 3, 3)
      ..setTranslationRaw(-50, -40, 0);
    expect(right.value.getMaxScaleOnAxis(), 2);
    expect(right.value.getTranslation().x, -30);
  });

  testWidgets('compact more menu stays on screen and dismisses with Escape', (
    tester,
  ) async {
    await pumpViewer(tester, surfaceSize: const Size(300, 600));
    await tester.tap(find.byKey(const ValueKey('viewer-more-menu')));
    await _pumpAnimations(tester);
    expect(tester.takeException(), isNull);
    final lastItem = find.byKey(const ValueKey('more-delete'));
    final rect = tester.getRect(lastItem);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(300));
    expect(rect.bottom, lessThanOrEqualTo(600));
    expect(lastItem.hitTestable(), findsOneWidget);
    expect(find.text('编辑图片'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpAnimations(tester);
    expect(lastItem, findsNothing);
  });

  testWidgets('delete menu asks for confirmation before moving the file', (
    tester,
  ) async {
    await pumpViewer(tester);

    await tester.tap(find.byIcon(Icons.more_horiz));
    await _pumpAnimations(tester);
    await tester.tap(find.text('移入废纸篓'));
    await _pumpAnimations(tester);

    expect(find.text('移入废纸篓？'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await _pumpAnimations(tester);
  });

  testWidgets('delete confirmation remains bound to its original image', (
    tester,
  ) async {
    final trash = _RecordingTrashService();
    final cubit = await pumpViewer(tester, trash: trash);
    final originalPath = cubit.state.currentImage!.path;

    await tester.tap(find.byIcon(Icons.more_horiz));
    await _pumpAnimations(tester);
    await tester.tap(find.text('移入废纸篓'));
    await _pumpAnimations(tester);
    expect(find.text('确定要将“image-0.png”移入废纸篓吗？'), findsOneWidget);

    cubit.goNext();
    await tester.pump();
    expect(cubit.state.currentImage?.path, images[1].path);
    await tester.tap(find.widgetWithText(FilledButton, '移入废纸篓'));
    await _pumpAnimations(tester);

    expect(trash.paths, [originalPath]);
    expect(
      cubit.state.imageList.any((image) => image.path == originalPath),
      isFalse,
    );
    expect(cubit.state.currentImage?.path, images[1].path);
  });

  testWidgets('fullscreen menu calls the system window and syncs state', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          calls.add(call);
          if (call.method == 'isFullScreen') return false;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            null,
          ),
    );
    final cubit = await pumpViewer(tester);

    await tester.tap(find.byIcon(Icons.more_horiz));
    await _pumpAnimations(tester);
    await tester.tap(find.text('全屏'));
    await _pumpAnimations(tester);

    expect(
      calls,
      contains(
        isA<MethodCall>()
            .having((call) => call.method, 'method', 'setFullScreen')
            .having((call) => call.arguments, 'arguments', <String, Object?>{
              'isFullScreen': true,
            }),
      ),
    );
    expect(cubit.state.isFullScreen, isTrue);
  });

  testWidgets('Escape exits fullscreen without closing the window', (
    tester,
  ) async {
    var isFullScreen = true;
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          calls.add(call);
          switch (call.method) {
            case 'isFullScreen':
              return isFullScreen;
            case 'setFullScreen':
              isFullScreen = false;
              return null;
            default:
              return null;
          }
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            null,
          ),
    );
    final cubit = await pumpViewer(tester);
    cubit.setFullScreen(true);
    await tester.pump();
    calls.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpAnimations(tester);

    expect(calls.map((call) => call.method), contains('setFullScreen'));
    expect(calls.map((call) => call.method), isNot(contains('close')));
    expect(cubit.state.isFullScreen, isFalse);
  });

  testWidgets('Escape leaves a normal window open', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          calls.add(call);
          if (call.method == 'isFullScreen') return false;
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            null,
          ),
    );
    await pumpViewer(tester);
    calls.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpAnimations(tester);

    expect(calls.map((call) => call.method), isNot(contains('close')));
    expect(calls.map((call) => call.method), isNot(contains('setFullScreen')));
  });

  testWidgets('first thumbnail starts centered and has selected scale', (
    tester,
  ) async {
    await pumpViewer(tester);

    _expectCentered(tester, 0, viewportSize.width);
    _expectScale(tester, 0, AppConstants.filmstripSelectedScale);
    _expectScale(tester, 1, 1.0);
    expect(AppConstants.filmstripSelectedScale, 1.1);
    expect(
      tester.getCenter(_thumbnail(0)).dx,
      lessThan(tester.getCenter(_thumbnail(1)).dx),
    );
  });

  testWidgets('middle and last selections stay centered in index order', (
    tester,
  ) async {
    final cubit = await pumpViewer(tester);

    cubit.seed(cubit.state.copyWith(currentIndex: 6));
    await _pumpAnimations(tester);

    _expectCentered(tester, 6, viewportSize.width);
    _expectInHorizontalOrder(tester, [5, 6, 7]);
    _expectScale(tester, 5, 1.0);
    _expectScale(tester, 6, 1.1);
    _expectScale(tester, 7, 1.0);

    cubit.seed(cubit.state.copyWith(currentIndex: images.length - 1));
    await _pumpAnimations(tester);

    _expectCentered(tester, images.length - 1, viewportSize.width);
    _expectInHorizontalOrder(tester, [9, 10, 11]);
    _expectScale(tester, 10, 1.0);
    _expectScale(tester, 11, 1.1);
  });
}

Future<void> _pumpAnimations(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump(const Duration(milliseconds: 350));
}

Finder _thumbnail(int index) =>
    find.byKey(ValueKey('filmstrip-thumbnail-scale-$index'));

void _expectCentered(WidgetTester tester, int index, double viewportWidth) {
  expect(
    tester.getCenter(_thumbnail(index)).dx,
    closeTo(viewportWidth / 2, 0.01),
  );
}

void _expectScale(WidgetTester tester, int index, double expectedScale) {
  final scale = tester.widget<AnimatedScale>(_thumbnail(index));
  expect(scale.scale, expectedScale);
}

void _expectInHorizontalOrder(WidgetTester tester, List<int> indices) {
  final centers = indices
      .map((index) => tester.getCenter(_thumbnail(index)).dx)
      .toList();

  for (var index = 1; index < centers.length; index++) {
    expect(centers[index - 1], lessThan(centers[index]));
  }
}

class _TestViewerCubit extends ViewerCubit {
  _TestViewerCubit({super.trash})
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

class _RecordingTrashService extends TrashService {
  final paths = <String>[];

  @override
  Future<bool> moveToTrash(String path) async {
    paths.add(path);
    return true;
  }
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
