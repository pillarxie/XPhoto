import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 键盘快捷键绑定
///
/// 通过 CallbackShortcuts 注入键盘事件。
class KeyBinding {
  KeyBinding._();

  // ── 翻页 ──
  static final nextImage = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.arrowRight),
    const SingleActivator(LogicalKeyboardKey.arrowDown),
    const SingleActivator(LogicalKeyboardKey.pageDown),
    const SingleActivator(LogicalKeyboardKey.bracketRight),
  };

  static final previousImage = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.arrowLeft),
    const SingleActivator(LogicalKeyboardKey.arrowUp),
    const SingleActivator(LogicalKeyboardKey.pageUp),
    const SingleActivator(LogicalKeyboardKey.bracketLeft),
  };

  static final firstImage = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.home),
  };

  static final lastImage = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.end),
  };

  // ── 缩放 ──
  static final zoomIn = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.equal, meta: true),
    const SingleActivator(LogicalKeyboardKey.numpadAdd, meta: true),
    const SingleActivator(LogicalKeyboardKey.equal, control: true),
    const SingleActivator(LogicalKeyboardKey.numpadAdd, control: true),
  };

  static final zoomOut = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.minus, meta: true),
    const SingleActivator(LogicalKeyboardKey.minus, control: true),
  };

  static final zoomOriginal = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.digit0, meta: true),
    const SingleActivator(LogicalKeyboardKey.digit0, control: true),
  };

  static final zoomFit = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.digit9, meta: true),
    const SingleActivator(LogicalKeyboardKey.digit9, control: true),
  };

  // ── 旋转 ──
  static final rotateClockwise = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.keyR, meta: true),
    const SingleActivator(LogicalKeyboardKey.keyR, control: true),
  };

  static final rotateCounterClockwise = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.keyR, meta: true, shift: true),
    const SingleActivator(LogicalKeyboardKey.keyR, control: true, shift: true),
  };

  // ── 视图 ──
  static final toggleFilmstrip = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.space),
  };

  static final toggleFullScreen = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.keyF),
    const SingleActivator(LogicalKeyboardKey.keyF, control: true, meta: true),
  };

  // ── 操作 ──
  static final copyToClipboard = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.keyC, meta: true),
  };

  static final copyPathToClipboard = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.keyC, alt: true, meta: true),
  };

  static final deleteFile = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.backspace, meta: true),
    const SingleActivator(LogicalKeyboardKey.delete),
    const SingleActivator(LogicalKeyboardKey.backspace),
  };

  // ── 窗口 ──
  static final openFile = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.keyO, meta: true),
  };

  static final escape = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.escape),
  };

  static final closeWindow = <ShortcutActivator>{
    const SingleActivator(LogicalKeyboardKey.keyW, control: true),
    const SingleActivator(LogicalKeyboardKey.keyW, meta: true),
  };
}
