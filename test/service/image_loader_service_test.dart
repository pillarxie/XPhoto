import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  test('concurrent full image loads share one decode', () async {
    final decoder = _ControlledDecoder();
    final cache = SimpleMemoryCache(maxEntries: 2);
    final loader = ImageLoaderService(decoder: decoder, cache: cache);

    final first = loader.load('image.png');
    final second = loader.load('image.png');
    await _waitUntil(() => decoder.decodeCalls == 1);
    expect(decoder.decodeCalls, 1);

    decoder.completeDecode();
    final images = await Future.wait([first, second]);

    expect(images[0], isNot(same(images[1])));
    expect(cache.size, 1);
    final cached = await loader.load('image.png');
    expect(cached, isNot(same(images[0])));
    expect(decoder.decodeCalls, 1);
    images[0].dispose();
    expect(images[1].debugDisposed, isFalse);
    images[1].dispose();
    cached.dispose();
    cache.clear();
  });

  test('preload joins an in-flight full image load', () async {
    final decoder = _ControlledDecoder();
    final cache = SimpleMemoryCache(maxEntries: 2);
    final loader = ImageLoaderService(decoder: decoder, cache: cache);

    final load = loader.load('image.png');
    final preload = loader.preload('image.png');
    await _waitUntil(() => decoder.decodeCalls == 1 && decoder.sizeCalls == 1);
    expect(decoder.decodeCalls, 1);

    decoder.completeSize(const ui.Size(1, 1));
    decoder.completeDecode();
    final image = await load;
    await preload;

    expect(cache.size, 1);
    expect(image.debugDisposed, isFalse);
    image.dispose();
    cache.clear();
  });

  test(
    'dispose clears cache without invalidating a caller-owned image',
    () async {
      final decoder = _ControlledDecoder();
      final cache = SimpleMemoryCache(maxEntries: 2);
      final loader = ImageLoaderService(decoder: decoder, cache: cache);
      final loading = loader.load('image.png');
      await _waitUntil(() => decoder.decodeCalls == 1);
      await decoder.completeDecode();
      final image = await loading;

      loader.dispose();

      expect(image.debugDisposed, isFalse);
      expect(cache.currentBytes, 0);
      await expectLater(loader.load('other.png'), throwsStateError);
      image.dispose();
    },
  );

  test('concurrent size requests share one decoder call', () async {
    final decoder = _ControlledDecoder();
    final cache = SimpleMemoryCache(maxEntries: 1);
    final loader = ImageLoaderService(decoder: decoder, cache: cache);

    final first = loader.getImageSize('image.png');
    final second = loader.getImageSize('image.png');
    await _waitUntil(() => decoder.sizeCalls == 1);
    expect(decoder.sizeCalls, 1);

    decoder.completeSize(const ui.Size(100, 50));

    expect(await first, const ui.Size(100, 50));
    expect(await second, const ui.Size(100, 50));
  });

  test('concurrent thumbnail loads share one decode and own clones', () async {
    final decoder = _ControlledDecoder();
    final cache = SimpleMemoryCache(maxEntries: 1);
    final loader = ImageLoaderService(decoder: decoder, cache: cache);

    final first = loader.loadThumbnail(
      'image.png',
      maxWidth: 100,
      maxHeight: 80,
    );
    final second = loader.loadThumbnail(
      'image.png',
      maxWidth: 100,
      maxHeight: 80,
    );
    await _waitUntil(() => decoder.thumbnailCalls == 1);
    expect(decoder.thumbnailCalls, 1);

    decoder.completeThumbnail();
    final images = await Future.wait([first, second]);

    expect(images[0], isNot(same(images[1])));
    expect(images[0].width, 1);
    expect(images[1].height, 1);
    images[0].dispose();
    images[1].dispose();
  });

  test('a modified file at the same path bypasses the old cache key', () async {
    final directory = Directory.systemTemp.createTempSync('xphoto-versioned-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File(p.join(directory.path, 'image.png'))
      ..writeAsBytesSync([1]);
    final firstModified = DateTime(2026, 1, 1);
    file.setLastModifiedSync(firstModified);
    final decoder = _ImmediateDecoder();
    final cache = SimpleMemoryCache(maxEntries: 5);
    final loader = ImageLoaderService(decoder: decoder, cache: cache);
    addTearDown(loader.dispose);

    final first = await loader.load(file.path);
    final normalizedAlias = p.join(directory.path, 'nested', '..', 'image.png');
    final fromAlias = await loader.load(normalizedAlias);
    expect(fromAlias, isNot(same(first)));
    expect(decoder.decodeCalls, 1);

    file.writeAsBytesSync([1, 2]);
    file.setLastModifiedSync(firstModified.add(const Duration(seconds: 1)));
    final second = await loader.load(file.path);

    expect(second, isNot(same(first)));
    expect(decoder.decodeCalls, 2);
    expect(cache.size, 2);
    first.dispose();
    fromAlias.dispose();
    second.dispose();
  });

  test('background preload skips a sole image over the byte budget', () async {
    final directory = Directory.systemTemp.createTempSync('xphoto-preload-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File(p.join(directory.path, 'oversized.png'))
      ..writeAsBytesSync([1]);
    final decoder = _ImmediateDecoder(imageSize: const ui.Size(100, 100));
    final cache = SimpleMemoryCache(maxEntries: 5, maxBytes: 8);
    final loader = ImageLoaderService(decoder: decoder, cache: cache);
    addTearDown(loader.dispose);

    await loader.preload(file.path);

    expect(decoder.sizeCalls, 1);
    expect(decoder.decodeCalls, 0);
    expect(cache.size, 0);
    expect(cache.currentBytes, 0);
  });

  test(
    'foreground load keeps a sole image over the soft byte budget',
    () async {
      final directory = Directory.systemTemp.createTempSync('xphoto-display-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File(p.join(directory.path, 'oversized.png'))
        ..writeAsBytesSync([1]);
      final decoder = _ImmediateDecoder(imageWidth: 2, imageHeight: 2);
      final cache = SimpleMemoryCache(maxEntries: 5, maxBytes: 8);
      final loader = ImageLoaderService(decoder: decoder, cache: cache);
      addTearDown(loader.dispose);

      final image = await loader.load(file.path);

      expect(image.debugDisposed, isFalse);
      expect(cache.size, 1);
      expect(cache.currentBytes, 16);
      image.dispose();
    },
  );

  test('cache eviction does not invalidate a loaded caller image', () async {
    final directory = Directory.systemTemp.createTempSync('xphoto-eviction-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final firstFile = File(p.join(directory.path, 'first.png'))
      ..writeAsBytesSync([1]);
    final secondFile = File(p.join(directory.path, 'second.png'))
      ..writeAsBytesSync([2]);
    final decoder = _ImmediateDecoder();
    final cache = SimpleMemoryCache(maxEntries: 1);
    final loader = ImageLoaderService(decoder: decoder, cache: cache);
    addTearDown(loader.dispose);

    final first = await loader.load(firstFile.path);
    final second = await loader.load(secondFile.path);

    expect(cache.size, 1);
    expect(first.debugDisposed, isFalse);
    expect(second.debugDisposed, isFalse);
    first.dispose();
    expect(second.debugDisposed, isFalse);
    second.dispose();
  });
}

class _ControlledDecoder implements ImageDecoderService {
  final Completer<ui.Image> _decodeCompleter = Completer();
  final Completer<ui.Size> _sizeCompleter = Completer();
  final Completer<ui.Image> _thumbnailCompleter = Completer();
  int decodeCalls = 0;
  int sizeCalls = 0;
  int thumbnailCalls = 0;

  @override
  Future<ui.Image> decode(String path) {
    decodeCalls++;
    return _decodeCompleter.future;
  }

  @override
  Future<ui.Size> decodeSize(String path) {
    sizeCalls++;
    return _sizeCompleter.future;
  }

  @override
  Future<ui.Image> decodeThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  }) {
    thumbnailCalls++;
    return _thumbnailCompleter.future;
  }

  Future<void> completeDecode() async {
    _decodeCompleter.complete(await _createImage());
  }

  void completeSize(ui.Size size) => _sizeCompleter.complete(size);

  Future<void> completeThumbnail() async {
    _thumbnailCompleter.complete(await _createImage());
  }
}

class _ImmediateDecoder implements ImageDecoderService {
  _ImmediateDecoder({
    this.imageSize = const ui.Size(1, 1),
    this.imageWidth = 1,
    this.imageHeight = 1,
  });

  final ui.Size imageSize;
  final int imageWidth;
  final int imageHeight;
  int decodeCalls = 0;
  int sizeCalls = 0;

  @override
  Future<ui.Image> decode(String path) async {
    decodeCalls++;
    return _createImage(width: imageWidth, height: imageHeight);
  }

  @override
  Future<ui.Size> decodeSize(String path) async {
    sizeCalls++;
    return imageSize;
  }

  @override
  Future<ui.Image> decodeThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  }) => _createImage();
}

Future<void> _waitUntil(bool Function() condition) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('Timed out waiting for condition');
}

Future<ui.Image> _createImage({int width = 1, int height = 1}) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}
