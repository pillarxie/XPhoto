import 'dart:ui' as ui;

/// 图片解码器接口
abstract class ImageDecoderService {
  /// 解码图片尺寸（不加载完整像素数据，轻量）
  Future<ui.Size> decodeSize(String path);

  /// 解码完整图片
  Future<ui.Image> decode(String path);

  /// 解码缩略图（降采样）
  Future<ui.Image> decodeThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  });
}
