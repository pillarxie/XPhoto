import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/model/entities/image_item.dart';
import 'package:xphoto/pages/viewer/cubit.dart';
import 'package:xphoto/pages/viewer/state.dart';
import 'package:xphoto/pages/viewer/view.dart';
import 'package:xphoto/service/directory_scanner_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'viewer edit action opens and cancels an independent editor page',
    (tester) async {
      final windowCalls = <MethodCall>[];
      _mockWindowManager(windowCalls);
      addTearDown(_clearWindowManagerMock);
      const openChannel = MethodChannel('xphoto/file_open');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(openChannel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(openChannel, null));
      final image = await _image();
      final cubit = _EditorEntryViewerCubit(image)
        ..seed(
          ViewerState(
            imageList: [
              ImageItem(
                path: '/tmp/photo.png',
                fileName: 'photo.png',
                extension: 'png',
                fileSize: 0,
                modifiedAt: DateTime(2026),
              ),
            ],
            currentIndex: 0,
            isLoading: false,
          ),
        );
      addTearDown(() async {
        await cubit.close();
        image.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<ViewerCubit>.value(
            value: cubit,
            child: const ViewerPage(),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byTooltip('编辑图片'));
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('editor-gesture-surface')),
      );

      expect(find.byKey(const ValueKey('editor-toolbar')), findsOneWidget);
      expect(find.byKey(const ValueKey('viewer-canvas-region')), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      expect(
        windowCalls,
        contains(
          isA<MethodCall>().having(
            (call) => call.arguments,
            'arguments',
            <String, Object?>{'isPreventClose': true},
          ),
        ),
      );

      cubit.handleExternalOpen('/tmp/waiting.png');

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('打开等待中的图片？'), findsOneWidget);
      expect(find.textContaining('waiting.png'), findsOneWidget);
      await tester.tap(find.text('暂不打开'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('viewer-canvas-region')),
        findsOneWidget,
      );
      expect(cubit.state.currentImage!.path, '/tmp/photo.png');
      expect(cubit.pendingExternalPath, isNull);
      expect(cubit.isEditingSessionActive, isFalse);
      expect(
        windowCalls,
        contains(
          isA<MethodCall>().having(
            (call) => call.arguments,
            'arguments',
            <String, Object?>{'isPreventClose': false},
          ),
        ),
      );
    },
  );

  testWidgets(
    'dirty cancel and window close use the same discard confirmation',
    (tester) async {
      final windowCalls = <MethodCall>[];
      _mockWindowManager(windowCalls);
      addTearDown(_clearWindowManagerMock);
      const openChannel = MethodChannel('xphoto/file_open');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(openChannel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(openChannel, null));
      final image = await _image();
      final cubit = _EditorEntryViewerCubit(image)
        ..seed(
          ViewerState(
            imageList: [
              ImageItem(
                path: '/tmp/photo.png',
                fileName: 'photo.png',
                extension: 'png',
                fileSize: 0,
                modifiedAt: DateTime(2026),
              ),
            ],
            currentIndex: 0,
            isLoading: false,
          ),
        );
      addTearDown(() async {
        await cubit.close();
        image.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: BlocProvider<ViewerCubit>.value(
            value: cubit,
            child: const ViewerPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('编辑图片'));
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('editor-gesture-surface')),
      );
      await tester.tap(find.byTooltip('右转 90°'));
      await tester.pump();

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('放弃编辑？'), findsOneWidget);
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('editor-toolbar')), findsOneWidget);

      final exit = tester.binding.handleRequestAppExit();
      await tester.pumpAndSettle();
      expect(find.text('导出并退出'), findsOneWidget);
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      expect(await exit, ui.AppExitResponse.cancel);

      final dynamic viewerState = tester.state(find.byType(ViewerPage));
      viewerState.onWindowClose();
      await tester.pumpAndSettle();

      expect(find.text('放弃编辑？'), findsOneWidget);
      expect(windowCalls.map((call) => call.method), isNot(contains('close')));
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('editor-toolbar')), findsOneWidget);

      viewerState.onWindowClose();
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃'));
      await tester.pumpAndSettle();
      expect(windowCalls.map((call) => call.method), contains('close'));
    },
  );
}

Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 100 && finder.evaluate().isEmpty; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(
    finder,
    findsOneWidget,
    reason: tester
        .widgetList<Text>(find.byType(Text))
        .map((widget) => widget.data)
        .whereType<String>()
        .join(' | '),
  );
}

void _mockWindowManager(List<MethodCall> calls) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('window_manager'), (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'isFullScreen') return false;
        return null;
      });
}

void _clearWindowManagerMock() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
}

class _EditorEntryViewerCubit extends ViewerCubit {
  _EditorEntryViewerCubit(this.image)
    : super(
        initialPath: '',
        scanner: DirectoryScannerService(),
        loader: ImageLoaderService(decoder: _UnusedDecoder(), cache: _Cache()),
        clipboard: ClipboardService(),
      );

  final ui.Image image;

  void seed(ViewerState state) => emit(state);

  @override
  Future<ui.Image> loadMainImage(String path) async => image.clone();
}

class _UnusedDecoder implements ImageDecoderService {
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

class _Cache implements ImageCacheService {
  @override
  void clear() {}

  @override
  ui.Image? get(String key) => null;

  @override
  Future<void> preload(String key, ui.Image image) async {}

  @override
  int get size => 0;
}

Future<ui.Image> _image() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return picture.toImage(120, 80);
  } finally {
    picture.dispose();
  }
}
