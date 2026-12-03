import 'dart:collection';
import 'dart:ui' as ui;

/// 图片缓存接口（V1 简单，后续扩展磁盘+内存分级缓存）
abstract class ImageCacheService {
  /// Stores a cache-owned clone. The caller retains ownership of [image].
  Future<void> preload(String key, ui.Image image);

  /// Returns a caller-owned clone that must be disposed by the caller.
  ui.Image? get(String key);

  void clear();
  int get size;
}

/// Optional byte-budget capability used by background image work.
abstract class ByteBudgetedImageCache {
  /// Whether an image with [estimatedBytes] may be retained by background
  /// work.
  bool canStoreBytes(int estimatedBytes, {bool allowOversized = true});
}

/// 简单 LRU 内存缓存
class SimpleMemoryCache implements ImageCacheService, ByteBudgetedImageCache {
  final int _maxEntries;
  final int _maxBytes;

  final Map<String, _CacheEntry> _cache = {};
  final Queue<String> _accessOrder = Queue();
  int _currentBytes = 0;

  SimpleMemoryCache({int maxEntries = 5, int maxBytes = 256 * 1024 * 1024})
    : _maxEntries = _validatePositive(maxEntries, 'maxEntries'),
      _maxBytes = _validatePositive(maxBytes, 'maxBytes');

  @override
  Future<void> preload(String key, ui.Image image) async {
    final ownedImage = image.clone();
    final previous = _cache[key];
    if (previous != null) {
      _accessOrder.remove(key);
      _currentBytes -= previous.bytes;
      previous.image.dispose();
    }
    _store(key, ownedImage);
    _accessOrder.addFirst(key);
    _evictIfNeeded();
  }

  @override
  ui.Image? get(String key) {
    final entry = _cache[key];
    if (entry == null) return null;
    _accessOrder.remove(key);
    _accessOrder.addFirst(key);
    return entry.image.clone();
  }

  @override
  void clear() {
    for (final entry in _cache.values) {
      entry.image.dispose();
    }
    _cache.clear();
    _accessOrder.clear();
    _currentBytes = 0;
  }

  @override
  int get size => _cache.length;

  int get currentBytes => _currentBytes;

  @override
  bool canStoreBytes(int estimatedBytes, {bool allowOversized = true}) =>
      allowOversized || estimatedBytes <= _maxBytes;

  void _store(String key, ui.Image image) {
    final bytes = image.width * image.height * 4;
    _cache[key] = _CacheEntry(image, bytes);
    _currentBytes += bytes;
  }

  static int _validatePositive(int value, String name) {
    if (value <= 0) {
      throw ArgumentError.value(value, name, 'Must be positive.');
    }
    return value;
  }

  void _evictIfNeeded() {
    // maxBytes 是软上限：唯一一张超大图仍须保留，供当前显示按需获取。
    while (_accessOrder.length > 1 &&
        (_accessOrder.length > _maxEntries || _currentBytes > _maxBytes)) {
      final stale = _accessOrder.removeLast();
      final entry = _cache.remove(stale);
      if (entry != null) {
        _currentBytes -= entry.bytes;
        entry.image.dispose();
      }
    }
  }
}

class _CacheEntry {
  const _CacheEntry(this.image, this.bytes);

  final ui.Image image;
  final int bytes;
}
