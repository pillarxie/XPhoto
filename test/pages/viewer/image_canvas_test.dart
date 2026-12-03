import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/model/entities/image_item.dart';
import 'package:xphoto/model/enums/view_mode.dart' as domain;
import 'package:xphoto/model/value_objects/image_transform.dart';
import 'package:xphoto/pages/viewer/cubit.dart';
import 'package:xphoto/pages/viewer/state.dart';
import 'package:xphoto/pages/viewer/widgets/image_canvas.dart';
import 'package:xphoto/service/directory_scanner_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  testWidgets('renders directly from Cubit state without InteractiveViewer', (
    tester,
  ) async {
    await _pumpCanvas(tester);

    expect(find.byType(InteractiveViewer), findsNothing);
    expect(find.byType(Transform), findsWidgets);
  });

  testWidgets('original size renders at one logical pixel per image pixel', (
    tester,
  ) async {
    await _pumpCanvas(
      tester,
      imageSize: const ui.Size(1200, 900),
      viewMode: domain.ViewMode.originalSize,
    );

    expect(tester.getSize(find.byType(RawImage)), const ui.Size(1200, 900));
  });

  testWidgets('fit-window does not upscale an image smaller than the canvas', (
    tester,
  ) async {
    await _pumpCanvas(tester, imageSize: const ui.Size(32, 24));

    expect(tester.getSize(find.byType(RawImage)), const ui.Size(32, 24));
  });

  testWidgets('fit-window uses rotated bounds for a quarter-turn image', (
    tester,
  ) async {
    await _pumpCanvas(
      tester,
      imageSize: const ui.Size(1200, 400),
      transform: const ImageTransform(
        scale: 1,
        rotation: 90,
        offset: ui.Offset.zero,
      ),
    );

    expect(tester.getSize(find.byType(RawImage)), const ui.Size(600, 200));
  });

  testWidgets('disposes the display-owned image clone when unmounted', (
    tester,
  ) async {
    await _pumpCanvas(tester);
    final displayed = tester.widget<RawImage>(find.byType(RawImage)).image!;
    expect(displayed.debugDisposed, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(displayed.debugDisposed, isTrue);
  });

  testWidgets('reloads a same-path image when its resource version changes', (
    tester,
  ) async {
    final harness = await _pumpCanvas(tester);
    final firstDisplayed = tester
        .widget<RawImage>(find.byType(RawImage))
        .image!;
    final current = harness.cubit.state.currentImage!;
    final updated = ImageItem(
      path: current.path,
      fileName: current.fileName,
      extension: current.extension,
      fileSize: current.fileSize + 1,
      modifiedAt: current.modifiedAt.add(const Duration(seconds: 1)),
    );

    harness.cubit.seed(harness.cubit.state.copyWith(isLoading: true));
    await tester.pump();
    harness.cubit.seed(
      harness.cubit.state.copyWith(
        imageList: [updated],
        currentIndex: 0,
        isLoading: false,
      ),
    );
    await tester.pumpAndSettle();

    final secondDisplayed = tester
        .widget<RawImage>(find.byType(RawImage))
        .image!;
    expect(harness.cubit.loadCalls, 2);
    expect(firstDisplayed.debugDisposed, isTrue);
    expect(secondDisplayed, isNot(same(firstDisplayed)));
    expect(secondDisplayed.debugDisposed, isFalse);
  });

  testWidgets('secondary click shows the image menu beside the click', (
    tester,
  ) async {
    final harness = await _pumpCanvas(tester);
    final clickPosition =
        harness.canvasRect.topLeft + const ui.Offset(220, 160);

    await tester.tapAt(
      clickPosition,
      buttons: kSecondaryMouseButton,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(find.text('复制'), findsOneWidget);
    expect(find.text('复制路径'), findsOneWidget);
    expect(find.text('⌘C'), findsOneWidget);
    expect(find.text('⌥⌘C'), findsOneWidget);

    final copyLabelRect = tester.getRect(find.text('复制'));
    final copyShortcutRect = tester.getRect(find.text('⌘C'));
    final pathLabelRect = tester.getRect(find.text('复制路径'));
    final pathShortcutRect = tester.getRect(find.text('⌥⌘C'));
    expect(copyLabelRect.center.dx, lessThan(copyShortcutRect.center.dx));
    expect(pathLabelRect.center.dx, lessThan(pathShortcutRect.center.dx));
    expect(copyLabelRect.left, greaterThanOrEqualTo(clickPosition.dx));
    expect(copyLabelRect.top, lessThan(clickPosition.dy + 80));

    final shortcutText = tester.widget<Text>(find.text('⌘C'));
    expect(shortcutText.style?.color, Colors.white38);
  });

  testWidgets('secondary click does not show the menu without an image', (
    tester,
  ) async {
    final harness = await _pumpCanvas(tester, hasImage: false);

    await tester.tapAt(
      harness.canvasRect.center,
      buttons: kSecondaryMouseButton,
      kind: ui.PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(find.text('复制'), findsNothing);
    expect(find.text('复制路径'), findsNothing);
  });

  testWidgets('context-menu copy invokes the clipboard image action', (
    tester,
  ) async {
    final clipboard = _RecordingClipboardService();
    final harness = await _pumpCanvas(tester, clipboard: clipboard);

    await _showContextMenu(tester, harness.canvasRect.center);
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();

    expect(clipboard.imagePaths, [harness.imagePath]);
    expect(clipboard.texts, isEmpty);
  });

  testWidgets('context-menu copy-path invokes the clipboard text action', (
    tester,
  ) async {
    final clipboard = _RecordingClipboardService();
    final harness = await _pumpCanvas(tester, clipboard: clipboard);

    await _showContextMenu(tester, harness.canvasRect.center);
    await tester.tap(find.text('复制路径'));
    await tester.pumpAndSettle();

    expect(clipboard.texts, [File(harness.imagePath).absolute.path]);
    expect(clipboard.imagePaths, isEmpty);
  });

  testWidgets('hovering the right edge reveals navigation and advances', (
    tester,
  ) async {
    final harness = await _pumpCanvas(tester, imageCount: 2);
    final mouse = TestPointer(41, ui.PointerDeviceKind.mouse);

    await tester.sendEventToBinding(
      mouse.hover(
        ui.Offset(harness.canvasRect.right - 2, harness.canvasRect.center.dy),
      ),
    );
    await tester.pump();

    final nextButton = find.byKey(const ValueKey('next-edge-button'));
    expect(nextButton, findsOneWidget);
    await tester.tap(nextButton);
    await tester.pump();
    expect(harness.cubit.state.currentIndex, 1);
  });

  testWidgets('keeps the mouse-wheel hover point fixed while zooming', (
    tester,
  ) async {
    final harness = await _pumpCanvas(
      tester,
      transform: const ImageTransform(
        scale: 2.0,
        rotation: 0,
        offset: ui.Offset(-360, -250),
      ),
    );
    const hoverFocal = ui.Offset(120, 180);
    final mouse = TestPointer(1, ui.PointerDeviceKind.mouse);

    await tester.sendEventToBinding(
      mouse.hover(harness.canvasRect.topLeft + hoverFocal),
    );
    final scenePointBefore = _scenePoint(
      harness.cubit.state.transform,
      hoverFocal,
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendEventToBinding(mouse.scroll(const ui.Offset(0, -20)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    _expectScenePointFixed(
      transform: harness.cubit.state.transform,
      focalPoint: hoverFocal,
      expected: scenePointBefore,
    );
    expect(harness.cubit.state.transform.scale, greaterThan(2.0));
  });

  testWidgets('does not zoom for an unmodified mouse wheel', (tester) async {
    final harness = await _pumpCanvas(
      tester,
      transform: const ImageTransform(
        scale: 2.0,
        rotation: 0,
        offset: ui.Offset(-360, -250),
      ),
    );
    const focal = ui.Offset(120, 180);
    final mouse = TestPointer(1, ui.PointerDeviceKind.mouse);

    await tester.sendEventToBinding(
      mouse.hover(harness.canvasRect.topLeft + focal),
    );
    await tester.sendEventToBinding(mouse.scroll(const ui.Offset(0, -20)));
    await tester.pump();

    expect(
      harness.cubit.state.transform,
      const ImageTransform(
        scale: 2.0,
        rotation: 0,
        offset: ui.Offset(-360, -250),
      ),
    );
  });

  testWidgets(
    'keeps the rendered scene point under the mouse-wheel focal position',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        transform: const ImageTransform(
          scale: 2.0,
          rotation: 0,
          offset: ui.Offset(-360, -250),
        ),
      );
      const focalPoint = ui.Offset(120, 180);
      final mouse = TestPointer(1, ui.PointerDeviceKind.mouse);
      final scenePoint = _scenePoint(harness.cubit.state.transform, focalPoint);
      final expectedGlobalPoint = harness.canvasRect.topLeft + focalPoint;

      _expectRenderedScenePointAt(
        tester,
        scenePoint: scenePoint,
        expectedGlobalPoint: expectedGlobalPoint,
      );

      await tester.sendEventToBinding(
        mouse.hover(harness.canvasRect.topLeft + focalPoint),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendEventToBinding(mouse.scroll(const ui.Offset(0, -20)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      _expectRenderedScenePointAt(
        tester,
        scenePoint: scenePoint,
        expectedGlobalPoint: expectedGlobalPoint,
      );
    },
  );

  testWidgets('keeps the pointer-scale hover point fixed while zooming', (
    tester,
  ) async {
    final harness = await _pumpCanvas(
      tester,
      transform: const ImageTransform(
        scale: 2.0,
        rotation: 0,
        offset: ui.Offset(-360, -250),
      ),
    );
    const hoverFocal = ui.Offset(120, 180);
    final mouse = TestPointer(1, ui.PointerDeviceKind.mouse);

    await tester.sendEventToBinding(
      mouse.hover(harness.canvasRect.topLeft + hoverFocal),
    );
    final scenePointBefore = _scenePoint(
      harness.cubit.state.transform,
      hoverFocal,
    );

    await tester.sendEventToBinding(mouse.scale(1.1));
    await tester.pump();

    _expectScenePointFixed(
      transform: harness.cubit.state.transform,
      focalPoint: hoverFocal,
      expected: scenePointBefore,
    );
  });

  testWidgets('trackpad pinch zooms without Control in fallback mode', (
    tester,
  ) async {
    final harness = await _pumpCanvas(
      tester,
      transform: const ImageTransform(
        scale: 2.0,
        rotation: 0,
        offset: ui.Offset(-360, -250),
      ),
    );
    const focal = ui.Offset(120, 180);
    final trackpad = TestPointer(21, ui.PointerDeviceKind.trackpad);
    final globalFocal = harness.canvasRect.topLeft + focal;
    final scenePointBefore = _scenePoint(harness.cubit.state.transform, focal);

    await tester.sendEventToBinding(trackpad.panZoomStart(globalFocal));
    await tester.sendEventToBinding(
      trackpad.panZoomUpdate(globalFocal, scale: 1.2),
    );
    await tester.sendEventToBinding(trackpad.panZoomEnd());
    await tester.pump();

    expect(harness.cubit.state.transform.scale, closeTo(2.4, 0.001));
    _expectScenePointFixed(
      transform: harness.cubit.state.transform,
      focalPoint: focal,
      expected: scenePointBefore,
    );
  });

  testWidgets('unmodified trackpad pan does not zoom in fallback mode', (
    tester,
  ) async {
    final harness = await _pumpCanvas(
      tester,
      transform: const ImageTransform(
        scale: 2.0,
        rotation: 0,
        offset: ui.Offset(-360, -250),
      ),
    );
    final before = harness.cubit.state.transform;
    final trackpad = TestPointer(22, ui.PointerDeviceKind.trackpad);
    final globalFocal = harness.canvasRect.center;

    await tester.sendEventToBinding(trackpad.panZoomStart(globalFocal));
    await tester.sendEventToBinding(
      trackpad.panZoomUpdate(globalFocal, pan: const ui.Offset(0, -20)),
    );
    await tester.sendEventToBinding(trackpad.panZoomEnd());
    await tester.pump();

    expect(harness.cubit.state.transform, before);
  });

  testWidgets(
    'uses the current PanZoom position instead of a stale hover position',
    (tester) async {
      final harness = await _pumpCanvas(
        tester,
        transform: const ImageTransform(
          scale: 2.0,
          rotation: 0,
          offset: ui.Offset(-360, -250),
        ),
      );
      const panZoomFocal = ui.Offset(120, 180);
      const staleHoverFocal = ui.Offset(650, 180);
      final mouse = TestPointer(3, ui.PointerDeviceKind.mouse);
      final trackpad = TestPointer(2, ui.PointerDeviceKind.trackpad);
      final panZoomGlobalPosition = harness.canvasRect.topLeft + panZoomFocal;

      // 先留下右侧 hover 坐标；随后手势从左侧开始。旧实现会错误地
      // 以这个缓存的右侧坐标缩放，导致补偿量明显不足。
      await tester.sendEventToBinding(
        mouse.hover(harness.canvasRect.topLeft + staleHoverFocal),
      );
      final scenePoint = _scenePoint(
        harness.cubit.state.transform,
        panZoomFocal,
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendEventToBinding(
        trackpad.panZoomStart(panZoomGlobalPosition),
      );
      await tester.sendEventToBinding(
        trackpad.panZoomUpdate(
          panZoomGlobalPosition,
          pan: const ui.Offset(0, -20),
        ),
      );
      await tester.sendEventToBinding(trackpad.panZoomEnd());
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();

      _expectRenderedScenePointAt(
        tester,
        scenePoint: scenePoint,
        expectedGlobalPoint: panZoomGlobalPosition,
      );
      expect(harness.cubit.state.transform.scale, greaterThan(2.0));
    },
  );

  testWidgets(
    'uses an atomic native cursor zoom message in the offset canvas',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? session;
      messenger.setMockDecodedMessageHandler<Object?>(
        _nativePointerZoomChannel,
        (message) async {
          final payload = Map<Object?, Object?>.from(message! as Map);
          expect(payload['type'], anyOf('activate', 'deactivate'));
          expect(payload['session'], isA<String>());
          expect(payload['session'], isNotEmpty);
          session ??= payload['session']! as String;
          expect(payload['session'], session);
          return true;
        },
      );

      try {
        const nativeLocalFocal = ui.Offset(120, 180);
        final harness = await _pumpCanvas(
          tester,
          padding: const EdgeInsets.only(left: 24, top: 56),
          transform: const ImageTransform(
            scale: 2.0,
            rotation: 0,
            offset: ui.Offset(-360, -250),
          ),
        );
        await tester.pump();

        final nativeGlobal = harness.canvasRect.topLeft + nativeLocalFocal;
        final scenePoint = _scenePoint(
          harness.cubit.state.transform,
          nativeLocalFocal,
        );

        await messenger.handlePlatformMessage(
          _nativePointerZoomChannel.name,
          _nativePointerZoomChannel.codec.encodeMessage(<String, Object?>{
            'type': 'zoom',
            'session': session,
            'x': nativeGlobal.dx,
            'y': nativeGlobal.dy,
            'factor': 1.1,
          }),
          null,
        );
        await tester.pump();

        _expectRenderedScenePointAt(
          tester,
          scenePoint: scenePoint,
          expectedGlobalPoint: nativeGlobal,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockDecodedMessageHandler<Object?>(
          _nativePointerZoomChannel,
          null,
        );
      }
    },
  );

  testWidgets(
    'keeps fallback then retries when the native handler becomes ready',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var handlerReady = false;
      var activationAttempts = 0;
      String? session;
      messenger.setMockDecodedMessageHandler<Object?>(
        _nativePointerZoomChannel,
        (message) async {
          final payload = Map<Object?, Object?>.from(message! as Map);
          final type = payload['type'];
          final messageSession = payload['session'];
          expect(messageSession, isA<String>());
          if (type == 'activate') {
            activationAttempts++;
            session ??= messageSession! as String;
            expect(messageSession, session);
            return handlerReady ? true : null;
          }
          expect(type, 'deactivate');
          expect(messageSession, session);
          return true;
        },
      );

      try {
        final harness = await _pumpCanvas(
          tester,
          transform: const ImageTransform(
            scale: 2.0,
            rotation: 0,
            offset: ui.Offset(-360, -250),
          ),
        );
        expect(activationAttempts, 1);

        final mouse = TestPointer(23, ui.PointerDeviceKind.mouse);
        await tester.sendEventToBinding(mouse.hover(harness.canvasRect.center));
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendEventToBinding(mouse.scroll(const ui.Offset(0, -20)));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(harness.cubit.state.transform.scale, greaterThan(2.0));

        handlerReady = true;
        await tester.pump(const Duration(milliseconds: 101));
        expect(activationAttempts, 2);

        final scaleAfterActivation = harness.cubit.state.transform.scale;
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendEventToBinding(mouse.scroll(const ui.Offset(0, -20)));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(harness.cubit.state.transform.scale, scaleAfterActivation);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockDecodedMessageHandler<Object?>(
          _nativePointerZoomChannel,
          null,
        );
      }
    },
  );

  testWidgets('native activation retries stop after a finite attempt budget', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var activationAttempts = 0;
    messenger.setMockDecodedMessageHandler<Object?>(_nativePointerZoomChannel, (
      message,
    ) async {
      final payload = Map<Object?, Object?>.from(message! as Map);
      expect(payload['session'], isA<String>());
      if (payload['type'] == 'activate') {
        activationAttempts++;
        return false;
      }
      expect(payload['type'], 'deactivate');
      return true;
    });

    try {
      await _pumpCanvas(tester);
      expect(activationAttempts, 1);

      for (var retry = 0; retry < 6; retry++) {
        await tester.pump(const Duration(milliseconds: 101));
      }
      expect(activationAttempts, 4);

      await tester.pump(const Duration(seconds: 1));
      expect(activationAttempts, 4);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockDecodedMessageHandler<Object?>(
        _nativePointerZoomChannel,
        null,
      );
    }
  });

  testWidgets('an old session cannot deactivate a newer canvas session', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final releaseOldDeactivation = Completer<void>();
    final activatedSessions = <String>[];
    String? currentNativeSession;
    String? firstSession;
    messenger.setMockDecodedMessageHandler<Object?>(_nativePointerZoomChannel, (
      message,
    ) async {
      final payload = Map<Object?, Object?>.from(message! as Map);
      final session = payload['session'];
      expect(session, isA<String>());
      expect(session, isNotEmpty);
      switch (payload['type']) {
        case 'activate':
          currentNativeSession = session! as String;
          activatedSessions.add(currentNativeSession!);
          firstSession ??= currentNativeSession;
          return true;
        case 'deactivate':
          if (session == firstSession) await releaseOldDeactivation.future;
          if (currentNativeSession == session) currentNativeSession = null;
          return true;
        default:
          fail('Unexpected native zoom message: $payload');
      }
    });

    try {
      await _pumpCanvas(tester);
      expect(activatedSessions, hasLength(1));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await _pumpCanvas(tester);
      expect(activatedSessions, hasLength(2));
      expect(activatedSessions[1], isNot(activatedSessions[0]));
      expect(currentNativeSession, activatedSessions[1]);

      releaseOldDeactivation.complete();
      await tester.pump();
      expect(currentNativeSession, activatedSessions[1]);
    } finally {
      if (!releaseOldDeactivation.isCompleted) {
        releaseOldDeactivation.complete();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockDecodedMessageHandler<Object?>(
        _nativePointerZoomChannel,
        null,
      );
    }
  });

  testWidgets('rejects a delayed zoom from an old canvas session', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final activatedSessions = <String>[];
    messenger.setMockDecodedMessageHandler<Object?>(_nativePointerZoomChannel, (
      message,
    ) async {
      final payload = Map<Object?, Object?>.from(message! as Map);
      final session = payload['session'];
      expect(session, isA<String>());
      expect(session, isNotEmpty);
      switch (payload['type']) {
        case 'activate':
          activatedSessions.add(session! as String);
          return true;
        case 'deactivate':
          return true;
        default:
          fail('Unexpected native zoom message: $payload');
      }
    });

    try {
      await _pumpCanvas(tester);
      expect(activatedSessions, hasLength(1));
      final firstSession = activatedSessions.single;

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      final harness = await _pumpCanvas(
        tester,
        transform: const ImageTransform(
          scale: 2.0,
          rotation: 0,
          offset: ui.Offset(-360, -250),
        ),
      );
      expect(activatedSessions, hasLength(2));
      final secondSession = activatedSessions.last;
      expect(secondSession, isNot(firstSession));

      final nativeGlobal = harness.canvasRect.center;
      final transformBeforeZoom = harness.cubit.state.transform;
      await messenger.handlePlatformMessage(
        _nativePointerZoomChannel.name,
        _nativePointerZoomChannel.codec.encodeMessage(<String, Object?>{
          'type': 'zoom',
          'session': firstSession,
          'x': nativeGlobal.dx,
          'y': nativeGlobal.dy,
          'factor': 1.1,
        }),
        null,
      );
      await tester.pump();
      expect(harness.cubit.state.transform, transformBeforeZoom);

      await messenger.handlePlatformMessage(
        _nativePointerZoomChannel.name,
        _nativePointerZoomChannel.codec.encodeMessage(<String, Object?>{
          'type': 'zoom',
          'session': secondSession,
          'x': nativeGlobal.dx,
          'y': nativeGlobal.dy,
          'factor': 1.1,
        }),
        null,
      );
      await tester.pump();
      expect(
        harness.cubit.state.transform.scale,
        greaterThan(transformBeforeZoom.scale),
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockDecodedMessageHandler<Object?>(
        _nativePointerZoomChannel,
        null,
      );
    }
  });

  testWidgets('moves the picture by the primary-button drag delta', (
    tester,
  ) async {
    final harness = await _pumpCanvas(
      tester,
      transform: const ImageTransform(
        scale: 2.0,
        rotation: 0,
        offset: ui.Offset(100, -50),
      ),
    );
    final pointer = TestPointer(3, ui.PointerDeviceKind.mouse);
    final start = harness.canvasRect.topLeft + const ui.Offset(200, 220);
    final end = start + const ui.Offset(25, -15);

    await tester.sendEventToBinding(pointer.down(start));
    await tester.sendEventToBinding(pointer.move(end));
    await tester.sendEventToBinding(pointer.up());
    await tester.pump();

    expect(harness.cubit.state.transform.offset, const ui.Offset(125, -65));
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
  });

  testWidgets('double-click toggles 100 and 200 percent around the click', (
    tester,
  ) async {
    final harness = await _pumpCanvas(tester);
    const focalPoint = ui.Offset(300, 250);
    final globalPoint = harness.canvasRect.topLeft + focalPoint;
    final scenePointAtOne = _scenePoint(
      harness.cubit.state.transform,
      focalPoint,
    );

    await _doubleTapAt(tester, globalPoint);

    expect(harness.cubit.state.transform.scale, 2);
    _expectScenePointFixed(
      transform: harness.cubit.state.transform,
      focalPoint: focalPoint,
      expected: scenePointAtOne,
    );

    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
    final scenePointAtTwo = _scenePoint(
      harness.cubit.state.transform,
      focalPoint,
    );
    await _doubleTapAt(tester, globalPoint);

    expect(harness.cubit.state.transform.scale, 1);
    _expectScenePointFixed(
      transform: harness.cubit.state.transform,
      focalPoint: focalPoint,
      expected: scenePointAtTwo,
    );
    expect(harness.cubit.state.transform.offset, ui.Offset.zero);
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
  });

  testWidgets('keeps a sub-48-pixel image fully visible after extreme drag', (
    tester,
  ) async {
    final harness = await _pumpCanvas(tester, imageSize: const ui.Size(16, 16));
    final pointer = TestPointer(4, ui.PointerDeviceKind.mouse);
    final start = harness.canvasRect.center;

    await tester.sendEventToBinding(pointer.down(start));
    await tester.sendEventToBinding(
      pointer.move(start + const ui.Offset(10000, 10000)),
    );
    await tester.sendEventToBinding(pointer.up());
    await tester.pump();

    final visible = _visibleUnrotatedImageBounds(
      transform: harness.cubit.state.transform,
      viewportSize: harness.canvasRect.size,
      imageSize: const ui.Size(16, 16),
    );
    expect(visible.width, closeTo(16, 0.001));
    expect(visible.height, closeTo(16, 0.001));
    await tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));
  });
}

Future<_CanvasHarness> _pumpCanvas(
  WidgetTester tester, {
  ImageTransform transform = ImageTransform.identity,
  EdgeInsets padding = EdgeInsets.zero,
  ui.Size? imageSize,
  domain.ViewMode viewMode = domain.ViewMode.fitWindow,
  bool hasImage = true,
  int imageCount = 1,
  ClipboardService? clipboard,
}) async {
  final imageFile = File(
    'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_16.png',
  );
  expect(imageFile.existsSync(), isTrue);

  final item = ImageItem(
    path: imageFile.path,
    fileName: 'test.png',
    extension: 'png',
    fileSize: imageFile.lengthSync(),
    modifiedAt: imageFile.lastModifiedSync(),
  );
  final decodedImage = await _createUiImage();
  final cubit = _TestViewerCubit(image: decodedImage, clipboard: clipboard)
    ..seed(
      ViewerState(
        imageList: hasImage
            ? List.generate(
                imageCount,
                (index) => index == 0
                    ? item
                    : ImageItem(
                        path: '${imageFile.path}-$index',
                        fileName: 'test-$index.png',
                        extension: 'png',
                        fileSize: item.fileSize,
                        modifiedAt: item.modifiedAt,
                      ),
              )
            : const [],
        currentIndex: hasImage ? 0 : -1,
        isLoading: false,
        transform: transform,
        imageSize: imageSize,
        viewMode: viewMode,
      ),
    );
  addTearDown(() async {
    await cubit.close();
    decodedImage.dispose();
  });

  await tester.pumpWidget(
    MaterialApp(
      home: BlocProvider<ViewerCubit>.value(
        value: cubit,
        child: Scaffold(
          body: Padding(padding: padding, child: const ImageCanvas()),
        ),
      ),
    ),
  );
  if (hasImage) {
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 1));
      if (find.byType(RawImage).evaluate().isNotEmpty) break;
    }
    expect(find.byType(RawImage), findsWidgets);
  } else {
    await tester.pump();
  }

  return _CanvasHarness(
    cubit,
    tester.getRect(find.byType(ImageCanvas)),
    imageFile.path,
  );
}

Future<void> _showContextMenu(
  WidgetTester tester,
  ui.Offset globalPosition,
) async {
  await tester.tapAt(
    globalPosition,
    buttons: kSecondaryMouseButton,
    kind: ui.PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}

Future<void> _doubleTapAt(WidgetTester tester, ui.Offset globalPosition) async {
  await tester.tapAt(globalPosition);
  await tester.pump(kDoubleTapMinTime);
  await tester.tapAt(globalPosition);
  await tester.pump();
}

const _nativePointerZoomChannel = BasicMessageChannel<Object?>(
  'xphoto/native_pointer_zoom',
  StandardMessageCodec(),
);

ui.Offset _scenePoint(ImageTransform transform, ui.Offset focalPoint) {
  return (focalPoint - transform.offset) / transform.scale;
}

void _expectScenePointFixed({
  required ImageTransform transform,
  required ui.Offset focalPoint,
  required ui.Offset expected,
}) {
  final actual = _scenePoint(transform, focalPoint);
  expect(actual.dx, closeTo(expected.dx, 0.001));
  expect(actual.dy, closeTo(expected.dy, 0.001));
}

void _expectRenderedScenePointAt(
  WidgetTester tester, {
  required ui.Offset scenePoint,
  required ui.Offset expectedGlobalPoint,
}) {
  final sceneBox = tester.renderObject<RenderBox>(
    find.byKey(const ValueKey('image-transform-scene')),
  );
  final actualGlobalPoint = sceneBox.localToGlobal(scenePoint);

  expect(actualGlobalPoint.dx, closeTo(expectedGlobalPoint.dx, 0.001));
  expect(actualGlobalPoint.dy, closeTo(expectedGlobalPoint.dy, 0.001));
}

ui.Rect _visibleUnrotatedImageBounds({
  required ImageTransform transform,
  required ui.Size viewportSize,
  required ui.Size imageSize,
}) {
  final layoutFactor = [
    1.0,
    viewportSize.width / imageSize.width,
    viewportSize.height / imageSize.height,
  ].reduce((a, b) => a < b ? a : b);
  final displayedSize = imageSize * layoutFactor;
  final imageRect = ui.Rect.fromCenter(
    center: viewportSize.center(ui.Offset.zero),
    width: displayedSize.width,
    height: displayedSize.height,
  );
  final projected = ui.Rect.fromLTRB(
    imageRect.left * transform.scale + transform.offset.dx,
    imageRect.top * transform.scale + transform.offset.dy,
    imageRect.right * transform.scale + transform.offset.dx,
    imageRect.bottom * transform.scale + transform.offset.dy,
  );
  return projected.intersect(ui.Offset.zero & viewportSize);
}

class _CanvasHarness {
  const _CanvasHarness(this.cubit, this.canvasRect, this.imagePath);

  final _TestViewerCubit cubit;
  final Rect canvasRect;
  final String imagePath;
}

class _TestViewerCubit extends ViewerCubit {
  _TestViewerCubit({required ui.Image image, ClipboardService? clipboard})
    : _image = image,
      super(
        initialPath: '',
        scanner: DirectoryScannerService(),
        loader: ImageLoaderService(
          decoder: _FixedImageDecoder(image),
          cache: _OwningImageCache(),
        ),
        clipboard: clipboard ?? ClipboardService(),
      );

  final ui.Image _image;
  int loadCalls = 0;

  void seed(ViewerState state) => emit(state);

  @override
  Future<ui.Image> loadMainImage(String path) async {
    loadCalls++;
    return _image.clone();
  }
}

class _RecordingClipboardService extends ClipboardService {
  final imagePaths = <String>[];
  final texts = <String>[];

  @override
  Future<void> copyImage(String imagePath) async {
    imagePaths.add(imagePath);
  }

  @override
  Future<void> copyText(String text) async {
    texts.add(text);
  }
}

class _FixedImageDecoder implements ImageDecoderService {
  _FixedImageDecoder(this.image);

  final ui.Image image;

  @override
  Future<ui.Image> decode(String path) async => image;

  @override
  Future<ui.Size> decodeSize(String path) => throw UnimplementedError();

  @override
  Future<ui.Image> decodeThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  }) => throw UnimplementedError();
}

class _OwningImageCache implements ImageCacheService {
  ui.Image? _image;

  @override
  ui.Image? get(String path) => _image;

  @override
  Future<void> preload(String path, ui.Image image) async => _image = image;

  @override
  void clear() {
    _image?.dispose();
    _image = null;
  }

  @override
  int get size => _image == null ? 0 : 1;
}

Future<ui.Image> _createUiImage() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(16, 16);
  } finally {
    picture.dispose();
  }
}
