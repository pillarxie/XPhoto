import 'package:flutter/services.dart';

/// 剪贴板服务
class ClipboardService {
  static const _channel = MethodChannel('xphoto/clipboard');

  /// 将图片文件复制到系统剪贴板
  ///
  /// [imagePath] 图片文件的绝对路径。
  Future<void> copyImage(String imagePath) async {
    await _channel.invokeMethod('copyImage', {'path': imagePath});
  }

  /// 将内存中的图片数据复制到剪贴板
  Future<void> copyImageBytes(Uint8List bytes) async {
    await _channel.invokeMethod('copyImageBytes', {'bytes': bytes});
  }

  /// 将纯文本复制到系统剪贴板
  Future<void> copyText(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
  }
}
