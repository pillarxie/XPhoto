import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/constants/app_constants.dart';
import 'package:xphoto/core/utils/key_binding.dart';

void main() {
  test('copy shortcuts are exact macOS command combinations', () {
    expect(
      KeyBinding.copyToClipboard,
      equals(<ShortcutActivator>{
        const SingleActivator(LogicalKeyboardKey.keyC, meta: true),
      }),
    );
    expect(
      KeyBinding.copyPathToClipboard,
      equals(<ShortcutActivator>{
        const SingleActivator(LogicalKeyboardKey.keyC, alt: true, meta: true),
      }),
    );

    const controlC = SingleActivator(LogicalKeyboardKey.keyC, control: true);
    expect(KeyBinding.copyToClipboard, isNot(contains(controlC)));
    expect(KeyBinding.copyPathToClipboard, isNot(contains(controlC)));
  });

  test('Escape is handled separately from close-window shortcuts', () {
    expect(
      KeyBinding.escape,
      equals(<ShortcutActivator>{
        const SingleActivator(LogicalKeyboardKey.escape),
      }),
    );
    expect(
      KeyBinding.closeWindow,
      equals(<ShortcutActivator>{
        const SingleActivator(LogicalKeyboardKey.keyW, control: true),
        const SingleActivator(LogicalKeyboardKey.keyW, meta: true),
      }),
    );
  });

  test('open-file shortcut is Cmd+O', () {
    expect(
      KeyBinding.openFile,
      equals(<ShortcutActivator>{
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true),
      }),
    );
  });

  test('minimum window size is 800 by 600', () {
    expect(AppConstants.windowMinWidth, 800.0);
    expect(AppConstants.windowMinHeight, 600.0);
  });
}
