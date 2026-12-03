import 'dart:io';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;

import '../core/image_decoder/image_decoder_service.dart';
import '../core/cache/image_cache_service.dart';

/// 图片加载编排服务
class ImageLoaderService {
  final ImageDecoderService _decoder;
  final ImageCacheService _cache;
  final Map<String, _SharedImageRequest> _imageRequests = {};
  final Map<String, Future<ui.Size>> _sizeRequests = {};
  final Map<String, _SharedImageRequest> _thumbnailRequests = {};
  bool _disposed = false;

  ImageLoaderService({
    required ImageDecoderService decoder,
    required ImageCacheService cache,
  }) : _decoder = decoder,
       _cache = cache;

  /// 加载完整图片
  Future<ui.Image> load(String path) async {
    _ensureOpen();
    final resource = await _resourceVersion(path);
    _ensureOpen();
    final key = resource.keyFor('main:original');
    final cached = _cache.get(key);
    if (cached != null) return cached;

    final request = _imageRequests.putIfAbsent(
      key,
      () => _SharedImageRequest(_loadAndCache(resource.path, key)),
    );
    request.borrowers++;
    try {
      final image = await request.future;
      return image.clone();
    } finally {
      request.borrowers--;
      if (request.borrowers == 0) {
        if (identical(_imageRequests[key], request)) {
          _imageRequests.remove(key);
        }
        request.future.then((image) => image.dispose(), onError: (_) {});
      }
    }
  }

  Future<ui.Image> _loadAndCache(String path, String key) async {
    final image = await _decoder.decode(path);
    if (_disposed) {
      image.dispose();
      throw StateError('ImageLoaderService is disposed.');
    }
    try {
      await _cache.preload(key, image);
      return image;
    } catch (_) {
      image.dispose();
      rethrow;
    }
  }

  /// 加载截图（降采样）
  Future<ui.Image> loadThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  }) async {
    _ensureOpen();
    final resource = await _resourceVersion(path);
    _ensureOpen();
    final key = resource.keyFor('thumbnail:${maxWidth}x$maxHeight');
    final request = _thumbnailRequests.putIfAbsent(
      key,
      () => _SharedImageRequest(
        _decoder.decodeThumbnail(
          resource.path,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
        ),
      ),
    );
    request.borrowers++;
    try {
      final image = await request.future;
      return image.clone();
    } finally {
      request.borrowers--;
      if (request.borrowers == 0) {
        if (identical(_thumbnailRequests[key], request)) {
          _thumbnailRequests.remove(key);
        }
        request.future.then((image) => image.dispose(), onError: (_) {});
      }
    }
  }

  /// 获取图片尺寸（不解码完整像素）
  Future<ui.Size> getImageSize(String path) async {
    _ensureOpen();
    final resource = await _resourceVersion(path);
    _ensureOpen();
    final key = resource.keyFor('metadata:intrinsic-size');
    final request = _sizeRequests.putIfAbsent(
      key,
      () => _decoder.decodeSize(resource.path),
    );
    return request.whenComplete(() {
      if (identical(_sizeRequests[key], request)) {
        _sizeRequests.remove(key);
      }
    });
  }

  /// 预加载（翻页时预加载前后各1张）
  Future<void> preload(String path) async {
    final size = await getImageSize(path);
    final estimatedBytes = size.width.ceil() * size.height.ceil() * 4;
    final cache = _cache;
    final byteBudgetedCache = cache is ByteBudgetedImageCache
        ? cache as ByteBudgetedImageCache
        : null;
    if (byteBudgetedCache != null &&
        !byteBudgetedCache.canStoreBytes(
          estimatedBytes,
          allowOversized: false,
        )) {
      return;
    }
    final image = await load(path);
    image.dispose();
  }

  void clear() {
    _ensureOpen();
    _cache.clear();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cache.clear();
    _imageRequests.clear();
    _sizeRequests.clear();
    _thumbnailRequests.clear();
  }

  void _ensureOpen() {
    if (_disposed) throw StateError('ImageLoaderService is disposed.');
  }

  Future<_ResourceVersion> _resourceVersion(String path) async {
    final normalizedPath = p.normalize(p.absolute(path));
    final stat = await File(normalizedPath).stat();
    return _ResourceVersion(
      normalizedPath,
      stat.modified.microsecondsSinceEpoch,
      stat.size,
    );
  }
}

class _SharedImageRequest {
  _SharedImageRequest(this.future);

  final Future<ui.Image> future;
  int borrowers = 0;
}

class _ResourceVersion {
  const _ResourceVersion(this.path, this.modifiedMicros, this.fileSize);

  final String path;
  final int modifiedMicros;
  final int fileSize;

  String keyFor(String purpose) =>
      '$path\u0000$modifiedMicros\u0000$fileSize\u0000$purpose';
}
