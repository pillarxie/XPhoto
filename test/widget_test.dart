import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/core/theme/xphoto_theme.dart';
import 'package:xphoto/pages/app/shell.dart';
import 'package:xphoto/pages/viewer/cubit.dart';
import 'package:xphoto/pages/viewer/view.dart';
import 'package:xphoto/service/directory_scanner_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  testWidgets('AppShell renders the real empty viewer', (tester) async {
    final cubit = ViewerCubit(
      initialPath: '',
      scanner: DirectoryScannerService(),
      loader: ImageLoaderService(
        decoder: _UnusedDecoder(),
        cache: _EmptyCache(),
      ),
      clipboard: ClipboardService(),
    );
    addTearDown(cubit.close);

    await tester.pumpWidget(
      BlocProvider<ViewerCubit>.value(value: cubit, child: const AppShell()),
    );
    await tester.pump();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, 'XPhoto');
    expect(app.debugShowCheckedModeBanner, isFalse);
    expect(find.text('拖入图片或文件夹'), findsOneWidget);
    expect(find.text('也可以按 ⌘O 打开'), findsOneWidget);
    expect(find.text('打开图片或文件夹…'), findsOneWidget);
    expect(find.text('选择图片…'), findsNothing);
    expect(find.text('选择文件夹…'), findsNothing);
  });

  testWidgets('empty viewer exposes one unified open action', (tester) async {
    var tapCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: EmptyViewerState(
          message: null,
          onOpen: () => tapCount++,
          nativeDragHovering: false,
        ),
      ),
    );

    await tester.tap(find.text('打开图片或文件夹…'));
    expect(tapCount, 1);
  });

  testWidgets('cancelling the unified open flow keeps viewer state', (
    tester,
  ) async {
    const channel = MethodChannel('xphoto/file_open');
    var openCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'registerListener':
              return <String>[];
            case 'getPendingFile':
              return null;
            case 'openEmptySelectionPanel':
              openCount++;
              return null;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    final cubit = ViewerCubit(
      initialPath: '',
      scanner: DirectoryScannerService(),
      loader: ImageLoaderService(
        decoder: _UnusedDecoder(),
        cache: _EmptyCache(),
      ),
      clipboard: ClipboardService(),
    );
    addTearDown(cubit.close);
    final before = cubit.state;

    await tester.pumpWidget(
      BlocProvider<ViewerCubit>.value(value: cubit, child: const AppShell()),
    );
    await tester.pump();
    await tester.tap(find.text('打开图片或文件夹…'));
    await tester.pump();

    expect(openCount, 1);
    expect(cubit.state, before);
  });

  testWidgets('native drag hover highlights the empty viewer', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: EmptyViewerState(
          message: null,
          onOpen: _noop,
          nativeDragHovering: true,
        ),
      ),
    );
    expect(find.text('松开即可打开'), findsOneWidget);
  });

  testWidgets('empty viewer fits a narrow macOS window and opens selection', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(300, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var opened = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: XPhotoTheme.theme,
        home: EmptyViewerState(
          message: null,
          onOpen: () => opened++,
          nativeDragHovering: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('拖入图片或文件夹'), findsOneWidget);
    expect(find.byType(OutlinedButton).hitTestable(), findsOneWidget);
    final buttonRect = tester.getRect(find.byType(OutlinedButton));
    expect(buttonRect.left, greaterThanOrEqualTo(0));
    expect(buttonRect.right, lessThanOrEqualTo(300));

    await tester.tap(find.byType(OutlinedButton));
    expect(opened, 1);
  });

  testWidgets('reduced motion shows entrance and native drop guidance fully', (
    tester,
  ) async {
    final hovering = ValueNotifier(false);
    addTearDown(hovering.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: XPhotoTheme.theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: ValueListenableBuilder<bool>(
          valueListenable: hovering,
          builder: (context, value, child) => EmptyViewerState(
            message: null,
            onOpen: _noop,
            nativeDragHovering: value,
          ),
        ),
      ),
    );
    await tester.pump();

    final target = find.byKey(const ValueKey('empty-drop-target'));
    final entranceOpacity = find.ancestor(
      of: target,
      matching: find.byType(Opacity),
    );
    expect(tester.widget<Opacity>(entranceOpacity).opacity, 1);
    expect(find.byType(OutlinedButton).hitTestable(), findsOneWidget);
    final restingRect = tester.getRect(target);
    await tester.pumpAndSettle();
    expect(tester.getRect(target), restingRect);

    hovering.value = true;
    await tester.pump();
    await tester.pump();
    expect(find.text('松开即可打开'), findsOneWidget);
    expect(find.text('拖入图片或文件夹'), findsNothing);
    expect(find.byIcon(Icons.add_photo_alternate_outlined), findsOneWidget);
    expect(tester.widget<Opacity>(entranceOpacity).opacity, 1);
    final hoveringRect = tester.getRect(target);
    await tester.pumpAndSettle();
    expect(tester.getRect(target), hoveringRect);
    expect(tester.takeException(), isNull);
  });
}

void _noop() {}

class _UnusedDecoder implements ImageDecoderService {
  @override
  Future<ui.Image> decode(String path) => throw UnimplementedError();

  @override
  Future<ui.Size> decodeSize(String path) => throw UnimplementedError();

  @override
  Future<ui.Image> decodeThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  }) => throw UnimplementedError();
}

class _EmptyCache implements ImageCacheService {
  @override
  void clear() {}

  @override
  ui.Image? get(String path) => null;

  @override
  Future<void> preload(String path, ui.Image image) async {}

  @override
  int get size => 0;
}
