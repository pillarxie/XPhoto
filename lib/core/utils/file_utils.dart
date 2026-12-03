import 'dart:io';
import 'package:path/path.dart' as p;
import '../../model/entities/image_item.dart';
import '../../model/enums/sort_order.dart';
import '../constants/app_constants.dart';

/// 文件工具
class FileUtils {
  FileUtils._();

  /// 检查是否为支持的图片格式
  static bool isSupportedImage(String path) {
    final ext = p.extension(path).replaceFirst('.', '').toLowerCase();
    return AppConstants.supportedExtensions.contains(ext);
  }

  /// 扫描图片所在目录或指定目录本身，返回第一层支持的图片文件。
  ///
  /// 这里故意使用同步 API 以减少 isolate 内的调度开销；生产调用必须经由
  /// `DirectoryScannerService` 放到工作 isolate，不能直接在 UI isolate 调用。
  static List<ImageItem> scanDirectory(
    String filePath, {
    SortOrder sort = SortOrder.name,
  }) {
    final type = FileSystemEntity.typeSync(filePath);
    final dir = type == FileSystemEntityType.directory
        ? Directory(filePath)
        : Directory(p.dirname(filePath));
    if (!dir.existsSync()) return [];

    final images = dir
        .listSync()
        .whereType<File>()
        .where((f) => isSupportedImage(f.path))
        .map((f) => ImageItem.fromPath(f.path))
        .toList();

    _sort(images, sort);
    return images;
  }

  static final _nameParts = RegExp(r'\d+|\D+');
  static final _leadingZeros = RegExp(r'^0+(?=\d)');

  /// Compares each numeric run without converting long names to integers.
  static int compareNames(String left, String right) {
    final a = _nameParts.allMatches(left.toLowerCase()).iterator;
    final b = _nameParts.allMatches(right.toLowerCase()).iterator;
    while (a.moveNext()) {
      if (!b.moveNext()) return 1;
      final first = a.current[0]!;
      final second = b.current[0]!;
      var order = first.compareTo(second);
      if (_isDigit(first) && _isDigit(second)) {
        final x = first.replaceFirst(_leadingZeros, '');
        final y = second.replaceFirst(_leadingZeros, '');
        order = x.length.compareTo(y.length);
        if (order == 0) order = x.compareTo(y);
      }
      if (order != 0) return order;
    }
    return b.moveNext() ? -1 : left.compareTo(right);
  }

  static bool _isDigit(String value) {
    final first = value.codeUnitAt(0);
    return first >= 48 && first <= 57;
  }

  /// 排序
  static void _sort(List<ImageItem> items, SortOrder order) {
    switch (order) {
      case SortOrder.name:
        items.sort((a, b) => compareNames(a.fileName, b.fileName));
      case SortOrder.date:
        items.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      case SortOrder.size:
        items.sort((a, b) => b.fileSize.compareTo(a.fileSize));
    }
  }
}
