import 'dart:isolate';

import '../../core/utils/file_utils.dart';
import '../../model/entities/image_item.dart';
import '../../model/enums/sort_order.dart';

/// 目录扫描服务
class DirectoryScannerService {
  DirectoryScannerService();

  /// 扫描指定文件所在目录，或扫描指定目录本身。
  Future<List<ImageItem>> scan(
    String filePath, {
    SortOrder sort = SortOrder.name,
  }) async {
    return Isolate.run(
      () => FileUtils.scanDirectory(filePath, sort: sort),
      debugName: 'xphoto-directory-scan',
    );
  }
}
