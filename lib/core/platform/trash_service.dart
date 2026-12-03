import 'package:flutter/services.dart';

/// macOS 废纸篓服务
class TrashService {
  static const _channel = MethodChannel('xphoto/trash');

  /// 将文件移动到废纸篓
  Future<bool> moveToTrash(String path) async {
    try {
      final result = await _channel.invokeMethod('moveToTrash', {'path': path});
      return result == true;
    } catch (e) {
      return false;
    }
  }
}
