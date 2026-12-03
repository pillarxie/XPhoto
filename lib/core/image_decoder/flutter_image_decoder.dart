import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'image_decoder_service.dart';

/// Flutter 原生图片解码器实现
///
/// 常见位图用 dart:ui 解码，HEIC/HEIF 走 platform channel 调用 macOS ImageIO。
class FlutterImageDecoder implements ImageDecoderService {
  FlutterImageDecoder();

  @override
  Future<ui.Size> decodeSize(String path) async {
    final ext = _ext(path);
    if (_isHeic(ext)) {
      return _decodeSizeViaPlatform(path);
    }

    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    ui.ImageDescriptor? descriptor;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      return ui.Size(descriptor.width.toDouble(), descriptor.height.toDouble());
    } finally {
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  @override
  Future<ui.Image> decode(String path) async {
    final ext = _ext(path);
    if (_isHeic(ext)) {
      return _decodeViaPlatform(path);
    }

    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    final codec = await ui.instantiateImageCodecFromBuffer(buffer);
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }

  @override
  Future<ui.Image> decodeThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  }) async {
    _validateThumbnailBounds(maxWidth, maxHeight);
    final ext = _ext(path);
    if (_isHeic(ext)) {
      return _decodeThumbnailViaPlatform(path, maxWidth, maxHeight);
    }

    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) => _thumbnailTargetSize(
        width,
        height,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
      ),
    );
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }

  // ── HEIC helpers ──

  static const _heicExtensions = {'heic', 'heif'};

  bool _isHeic(String ext) => _heicExtensions.contains(ext.toLowerCase());
  String _ext(String path) => path.split('.').last;

  Future<ui.Size> _decodeSizeViaPlatform(String path) async {
    final result = await _platformChannel.invokeMethod('decodeSize', {
      'path': path,
    });
    return ui.Size(
      (result['width'] as num).toDouble(),
      (result['height'] as num).toDouble(),
    );
  }

  Future<ui.Image> _decodeViaPlatform(String path) async {
    final bytes = await _platformChannel.invokeMethod('decode', {'path': path});
    final codec = await ui.instantiateImageCodec(bytes as Uint8List);
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }

  Future<ui.Image> _decodeThumbnailViaPlatform(
    String path,
    int maxWidth,
    int maxHeight,
  ) async {
    final sourceSize = await _decodeSizeViaPlatform(path);
    final targetSize = _thumbnailDimensions(
      sourceSize.width.toInt(),
      sourceSize.height.toInt(),
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    final bytes = await _platformChannel.invokeMethod('decodeThumbnail', {
      'path': path,
      'maxWidth': targetSize.$1,
      'maxHeight': targetSize.$2,
    });
    final codec = await ui.instantiateImageCodec(
      bytes as Uint8List,
      targetWidth: targetSize.$1,
      targetHeight: targetSize.$2,
      allowUpscaling: false,
    );
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
    }
  }

  static void _validateThumbnailBounds(int maxWidth, int maxHeight) {
    if (maxWidth <= 0 || maxHeight <= 0) {
      throw ArgumentError('Thumbnail bounds must be positive.');
    }
  }

  static ui.TargetImageSize _thumbnailTargetSize(
    int width,
    int height, {
    required int maxWidth,
    required int maxHeight,
  }) {
    final dimensions = _thumbnailDimensions(
      width,
      height,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    return ui.TargetImageSize(width: dimensions.$1, height: dimensions.$2);
  }

  static (int, int) _thumbnailDimensions(
    int width,
    int height, {
    required int maxWidth,
    required int maxHeight,
  }) {
    final scale = <double>[
      1.0,
      maxWidth / width,
      maxHeight / height,
    ].reduce((current, next) => current < next ? current : next);
    return (
      (width * scale).round().clamp(1, maxWidth),
      (height * scale).round().clamp(1, maxHeight),
    );
  }

  static const _platformChannel = MethodChannel('xphoto/image_io');
}
