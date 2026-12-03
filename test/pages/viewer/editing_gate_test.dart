import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/pages/viewer/cubit.dart';
import 'package:xphoto/service/directory_scanner_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  test(
    'external open is gated during editing and returned explicitly on exit',
    () {
      final cubit = ViewerCubit(
        initialPath: '',
        scanner: DirectoryScannerService(),
        loader: ImageLoaderService(decoder: _Decoder(), cache: _Cache()),
        clipboard: ClipboardService(),
      );
      addTearDown(cubit.close);

      cubit.beginEditingSession();
      cubit.handleExternalOpen('/tmp/first.png');
      cubit.handleExternalOpen('/tmp/latest.png');

      expect(cubit.isEditingSessionActive, isTrue);
      expect(cubit.pendingExternalPath, '/tmp/latest.png');
      expect(cubit.state.hasImages, isFalse);
      expect(cubit.finishEditingSession(), '/tmp/latest.png');
      expect(cubit.isEditingSessionActive, isFalse);
      expect(cubit.pendingExternalPath, isNull);
    },
  );
}

class _Decoder implements ImageDecoderService {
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
