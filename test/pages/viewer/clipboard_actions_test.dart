import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/model/entities/image_item.dart';
import 'package:xphoto/pages/viewer/cubit.dart';
import 'package:xphoto/pages/viewer/state.dart';
import 'package:xphoto/service/directory_scanner_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  group('ViewerCubit clipboard actions', () {
    late _RecordingClipboardService clipboard;
    late _TestViewerCubit cubit;

    setUp(() {
      clipboard = _RecordingClipboardService();
      cubit = _TestViewerCubit(clipboard);
    });

    tearDown(() => cubit.close());

    test('copies the current image through ClipboardService', () async {
      const imagePath = 'fixtures/current.png';
      cubit.seed(_stateWithImage(imagePath));

      await cubit.copyToClipboard();

      expect(clipboard.imagePaths, [imagePath]);
      expect(clipboard.texts, isEmpty);
    });

    test('copies the current image absolute path as text', () async {
      const imagePath = 'fixtures/current.png';
      cubit.seed(_stateWithImage(imagePath));

      await cubit.copyPathToClipboard();

      expect(clipboard.texts, [p.absolute(imagePath)]);
      expect(clipboard.imagePaths, isEmpty);
    });

    test('clipboard actions safely do nothing without an image', () async {
      cubit.seed(const ViewerState(isLoading: false));

      await cubit.copyToClipboard();
      await cubit.copyPathToClipboard();

      expect(clipboard.imagePaths, isEmpty);
      expect(clipboard.texts, isEmpty);
    });

    test('clipboard failures become viewer errors', () async {
      final failingCubit = _TestViewerCubit(_FailingClipboardService());
      addTearDown(failingCubit.close);
      failingCubit.seed(_stateWithImage('fixtures/current.png'));

      await failingCubit.copyToClipboard();
      expect(failingCubit.state.errorMessage, contains('复制图片失败'));

      failingCubit.clearError();
      await failingCubit.copyPathToClipboard();
      expect(failingCubit.state.errorMessage, contains('复制路径失败'));
    });
  });
}

ViewerState _stateWithImage(String path) {
  return ViewerState(
    imageList: [
      ImageItem(
        path: path,
        fileName: p.basename(path),
        extension: p.extension(path).replaceFirst('.', ''),
        fileSize: 1,
        modifiedAt: DateTime(2026),
      ),
    ],
    currentIndex: 0,
    isLoading: false,
  );
}

class _RecordingClipboardService extends ClipboardService {
  final imagePaths = <String>[];
  final texts = <String>[];

  @override
  Future<void> copyImage(String imagePath) async {
    imagePaths.add(imagePath);
  }

  @override
  Future<void> copyText(String text) async {
    texts.add(text);
  }
}

class _FailingClipboardService extends ClipboardService {
  @override
  Future<void> copyImage(String imagePath) => Future.error('image copy error');

  @override
  Future<void> copyText(String text) => Future.error('text copy error');
}

class _TestViewerCubit extends ViewerCubit {
  _TestViewerCubit(ClipboardService clipboard)
    : super(
        initialPath: '',
        scanner: DirectoryScannerService(),
        loader: ImageLoaderService(
          decoder: _UnusedImageDecoder(),
          cache: _UnusedImageCache(),
        ),
        clipboard: clipboard,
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
