import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/cache/image_cache_service.dart';

void main() {
  test('rejects a non-positive capacity', () {
    expect(() => SimpleMemoryCache(maxEntries: 0), throwsArgumentError);
    expect(() => SimpleMemoryCache(maxBytes: 0), throwsArgumentError);
  });

  test('preload keeps caller ownership and get returns a clone', () async {
    final cache = SimpleMemoryCache(maxEntries: 2);
    final first = await _createImage();
    final replacement = await _createImage();

    await cache.preload('same-path', first);
    await cache.preload('same-path', replacement);
    final cached = cache.get('same-path')!;

    expect(first.debugDisposed, isFalse);
    expect(replacement.debugDisposed, isFalse);
    expect(cached, isNot(same(replacement)));
    expect(cache.size, 1);
    cache.clear();
    expect(cached.debugDisposed, isFalse);
    cached.dispose();
    first.dispose();
    replacement.dispose();
  });

  test('separate get calls return independently disposable images', () async {
    final cache = SimpleMemoryCache(maxEntries: 1);
    final image = await _createImage();

    await cache.preload('same-path', image);
    final first = cache.get('same-path')!;
    final second = cache.get('same-path')!;
    first.dispose();

    expect(image.debugDisposed, isFalse);
    expect(first.debugDisposed, isTrue);
    expect(second.debugDisposed, isFalse);
    cache.clear();
    expect(second.debugDisposed, isFalse);
    second.dispose();
    image.dispose();
  });

  test(
    'eviction does not invalidate an image already returned to a caller',
    () async {
      final cache = SimpleMemoryCache(maxEntries: 2);
      final first = await _createImage();
      final second = await _createImage();
      final third = await _createImage();

      await cache.preload('first', first);
      final firstHandle = cache.get('first')!;
      await cache.preload('second', second);
      await cache.preload('third', third);

      expect(cache.get('first'), isNull);
      expect(firstHandle.debugDisposed, isFalse);
      expect(first.debugDisposed, isFalse);
      expect(second.debugDisposed, isFalse);
      expect(third.debugDisposed, isFalse);
      firstHandle.dispose();
      cache.clear();
      first.dispose();
      second.dispose();
      third.dispose();
    },
  );

  test('byte capacity evicts entries and keeps accounting exact', () async {
    final cache = SimpleMemoryCache(maxEntries: 5, maxBytes: 32);
    final first = await _createImage(width: 2, height: 2);
    final second = await _createImage(width: 2, height: 2);
    final third = await _createImage(width: 2, height: 2);

    await cache.preload('first', first);
    await cache.preload('second', second);
    expect(cache.currentBytes, 32);
    await cache.preload('third', third);

    expect(first.debugDisposed, isFalse);
    expect(cache.currentBytes, 32);
    expect(cache.size, 2);
    cache.clear();
    expect(cache.currentBytes, 0);
    first.dispose();
    second.dispose();
    third.dispose();
  });

  test(
    'a sole oversized image stays alive as a soft-limit exception',
    () async {
      final cache = SimpleMemoryCache(maxEntries: 5, maxBytes: 8);
      final image = await _createImage(width: 2, height: 2);

      await cache.preload('oversized', image);
      final handle = cache.get('oversized')!;

      expect(handle, isNot(same(image)));
      expect(image.debugDisposed, isFalse);
      expect(cache.currentBytes, 16);
      cache.clear();
      expect(handle.debugDisposed, isFalse);
      handle.dispose();
      image.dispose();
    },
  );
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
