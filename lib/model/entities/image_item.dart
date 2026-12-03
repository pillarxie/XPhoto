import 'dart:io';
import 'package:path/path.dart' as p;

/// 图片文件实体
class ImageItem {
  final String path;
  final String fileName;
  final String extension;
  final int fileSize;
  final DateTime modifiedAt;

  const ImageItem({
    required this.path,
    required this.fileName,
    required this.extension,
    required this.fileSize,
    required this.modifiedAt,
  });

  /// 支持的图片格式（V1）
  static const _supportedExtensions = {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'bmp',
    'webp',
    'heic',
    'heif',
  };

  bool get isSupported =>
      _supportedExtensions.contains(extension.toLowerCase());

  /// 从文件路径创建
  factory ImageItem.fromPath(String filePath) {
    final stat = FileStat.statSync(filePath);
    return ImageItem(
      path: filePath,
      fileName: p.basename(filePath),
      extension: p.extension(filePath).replaceFirst('.', ''),
      fileSize: stat.size,
      modifiedAt: stat.modified,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is ImageItem && path == other.path;

  @override
  int get hashCode => path.hashCode;

  @override
  String toString() => 'ImageItem($fileName)';
}
