import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/theme/xphoto_theme.dart';
import 'package:xphoto/model/editing/editor_document.dart';
import 'package:xphoto/pages/editor/cubit.dart';
import 'package:xphoto/pages/editor/state.dart';
import 'package:xphoto/pages/editor/view.dart';
import 'package:xphoto/service/image_edit_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('editor page exposes all tools and independent toolbar', (
    tester,
  ) async {
    final image = await _image();
    final cubit = EditorCubit(
      sourcePath: '/tmp/photo.png',
      loadImage: (_) async => image.clone(),
      editService: _FakeEditService(),
    );
    addTearDown(() async {
      await cubit.close();
      image.dispose();
    });
    await cubit.stream.firstWhere((state) => !state.isLoading);

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(
          value: cubit,
          child: EditorPage(onCancel: () {}, onSaved: (_) {}),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('editor-toolbar')), findsOneWidget);
    expect(find.byKey(const ValueKey('editor-toolbox')), findsOneWidget);
    for (final label in ['裁剪', '批注', '画圈', '马赛克', '水印']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byTooltip('左转 90°'), findsOneWidget);
    expect(find.byTooltip('右转 90°'), findsOneWidget);

    await tester.tap(find.text('批注'));
    await tester.pump();
    expect(cubit.state.activeTool, EditorTool.text);
  });

  testWidgets('crop is adjustable and only commits after confirmation', (
    tester,
  ) async {
    final cubit = await _pumpEditor(tester);
    final surface = find.byKey(const ValueKey('editor-gesture-surface'));
    final original = cubit.state.document!.geometry.canvasSize;
    final bounds = tester.getRect(surface);
    await tester.dragFrom(
      bounds.topLeft + Offset(bounds.width / 4, bounds.height / 4),
      Offset(bounds.width / 3, bounds.height / 3),
    );
    await tester.pump();
    expect(cubit.state.cropSelection, isNotNull);
    expect(cubit.state.document!.geometry.canvasSize, original);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(cubit.state.cropSelection, isNull);
    cubit.selectCrop(
      Rect.fromLTWH(1, 1, original.width / 2, original.height / 2),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(cubit.state.cropSelection, isNull);
    expect(
      cubit.state.document!.geometry.canvasSize.width,
      closeTo(original.width / 2, 1),
    );
    expect(cubit.state.canUndo, isTrue);
  });

  testWidgets('editor delegates cancellation to its page owner', (
    tester,
  ) async {
    var cancelled = false;
    final image = await _image();
    final cubit = EditorCubit(
      sourcePath: '/tmp/photo.png',
      loadImage: (_) async => image.clone(),
      editService: _FakeEditService(),
    );
    addTearDown(() async {
      await cubit.close();
      image.dispose();
    });
    await cubit.stream.firstWhere((state) => !state.isLoading);
    cubit.rotateClockwise();

    await tester.pumpWidget(
      MaterialApp(
        home: BlocProvider.value(
          value: cubit,
          child: EditorPage(onCancel: () => cancelled = true, onSaved: (_) {}),
        ),
      ),
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(cancelled, isTrue);
    expect(cubit.state.sourcePath, '/tmp/photo.png');
  });

  for (final width in [300.0, 400.0]) {
    testWidgets('editor keeps essential actions usable at width $width', (
      tester,
    ) async {
      await _pumpEditor(tester, size: Size(width, 600));

      expect(tester.takeException(), isNull);
      final save = find.byKey(const ValueKey('editor-save'));
      expect(save.hitTestable(), findsOneWidget);
      expect(find.text('取消').hitTestable(), findsOneWidget);
      expect(
        tester
            .getRect(find.byKey(const ValueKey('editor-canvas-region')))
            .height,
        greaterThan(0),
      );

      final toolRail = find.descendant(
        of: find.byKey(const ValueKey('editor-toolbox')),
        matching: find.byType(SingleChildScrollView),
      );
      await tester.drag(toolRail, const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text('水印').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final reducedMotion in [false, true]) {
    testWidgets(
      'tool changes update guidance with reduced motion $reducedMotion',
      (tester) async {
        final cubit = await _pumpEditor(tester, reducedMotion: reducedMotion);

        expect(find.text('拖动建立选区，调整后按回车裁剪'), findsOneWidget);
        await tester.tap(find.text('批注'));
        await tester.pump();
        expect(cubit.state.activeTool, EditorTool.text);
        expect(find.text('点击图片，添加文字批注'), findsOneWidget);

        if (reducedMotion) {
          await tester.pump();
          expect(find.text('拖动建立选区，调整后按回车裁剪'), findsNothing);
        } else {
          // The outgoing instruction remains visible while the new one fades in.
          await tester.pump(const Duration(milliseconds: 80));
          expect(find.text('拖动建立选区，调整后按回车裁剪'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 200));
          expect(find.text('拖动建立选区，调整后按回车裁剪'), findsNothing);
        }
        await tester.tap(find.text('画圈'));
        await tester.pumpAndSettle();
        expect(cubit.state.activeTool, EditorTool.circle);
        expect(find.text('在图片上拖动，圈出重点'), findsOneWidget);
        expect(find.text('点击图片，添加文字批注'), findsNothing);
      },
    );
  }

  testWidgets('history and save controls keep edits and owner callback wired', (
    tester,
  ) async {
    final saveResult = Completer<String>();
    final service = _FakeEditService(saveResult: saveResult.future);
    final savedPaths = <String>[];
    final cubit = await _pumpEditor(
      tester,
      service: service,
      onSaved: savedPaths.add,
    );
    final original = cubit.state.document;

    await tester.tap(find.byTooltip('右转 90°'));
    await tester.pumpAndSettle();
    expect(cubit.state.document!.geometry.canvasSize, const Size(80, 120));
    expect(find.text('编辑 · 未保存'), findsOneWidget);

    await tester.tap(find.byTooltip('撤销 (⌘Z)'));
    await tester.pumpAndSettle();
    expect(cubit.state.document, original);
    expect(find.text('编辑照片'), findsOneWidget);

    await tester.tap(find.byTooltip('重做 (⇧⌘Z)'));
    await tester.pumpAndSettle();
    expect(cubit.state.document!.geometry.canvasSize, const Size(80, 120));

    await tester.tap(find.byKey(const ValueKey('editor-save')));
    await tester.pump();
    expect(cubit.state.isSaving, isTrue);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('editor-save')))
          .onPressed,
      isNull,
    );
    expect(savedPaths, isEmpty);

    saveResult.complete('/tmp/photo-edited.png');
    await tester.pumpAndSettle();
    expect(savedPaths, ['/tmp/photo-edited.png']);
    expect(service.savedDocument, cubit.state.document);
  });
}

class _FakeEditService extends ImageEditService {
  _FakeEditService({this.saveResult});

  final Future<String>? saveResult;
  EditorDocument? savedDocument;

  @override
  Future<ui.Image> createPixelatedImage(ui.Image sourceImage) async =>
      sourceImage.clone();

  @override
  Future<String> savePng({
    required String sourcePath,
    required ui.Image sourceImage,
    required ui.Image pixelatedImage,
    required EditorDocument document,
    String? outputPath,
  }) async {
    savedDocument = document;
    return saveResult ?? Future.value('/tmp/photo-edited.png');
  }
}

Future<EditorCubit> _pumpEditor(
  WidgetTester tester, {
  Size size = const Size(816, 600),
  bool reducedMotion = false,
  _FakeEditService? service,
  ValueChanged<String>? onSaved,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final image = await _image();
  final cubit = EditorCubit(
    sourcePath: '/tmp/photo.png',
    loadImage: (_) async => image.clone(),
    editService: service ?? _FakeEditService(),
    sourceVersionLoader: (_) async =>
        const EditorSourceVersion(size: 10, modifiedMicros: 20),
  );
  addTearDown(() async {
    await cubit.close();
    image.dispose();
  });
  await cubit.stream.firstWhere((state) => !state.isLoading);
  await tester.pumpWidget(
    MaterialApp(
      theme: XPhotoTheme.theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reducedMotion),
        child: child!,
      ),
      home: BlocProvider.value(
        value: cubit,
        child: EditorPage(onCancel: () {}, onSaved: onSaved ?? (_) {}),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return cubit;
}

Future<ui.Image> _image() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return picture.toImage(120, 80);
  } finally {
    picture.dispose();
  }
}
