import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/model/editing/editor_elements.dart';
import 'package:xphoto/model/editing/editor_document.dart';
import 'package:xphoto/pages/editor/cubit.dart';
import 'package:xphoto/pages/editor/state.dart';
import 'package:xphoto/service/image_edit_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ui.Image image;

  setUp(() async {
    image = await _solidImage(100, 80);
  });

  tearDown(() => image.dispose());

  Future<EditorCubit> createCubit({
    _FakeEditService? service,
    ClipboardService? clipboard,
    EditorSavePathPicker? savePathPicker,
    EditorSourceVersionLoader? sourceVersionLoader,
  }) async {
    final cubit = EditorCubit(
      sourcePath: '/tmp/source.png',
      loadImage: (_) async => image.clone(),
      editService: service ?? _FakeEditService(),
      clipboard: clipboard,
      savePathPicker: savePathPicker ?? (_) async => null,
      sourceVersionLoader:
          sourceVersionLoader ??
          (_) async => const EditorSourceVersion(size: 10, modifiedMicros: 20),
    );
    await cubit.stream.firstWhere((state) => !state.isLoading);
    return cubit;
  }

  test('copy uses the computed pixels and leaves the editor open', () async {
    final clipboard = _RecordingClipboard();
    final cubit = await createCubit(clipboard: clipboard);
    addTearDown(cubit.close);
    cubit.selectCrop(const Rect.fromLTWH(5, 6, 20, 30));
    cubit.addMark(
      const EditorMark(EditorMarkKind.cover, Offset(1, 1), Offset(10, 10)),
    );
    cubit.selectCrop(const Rect.fromLTWH(5, 6, 20, 30));
    expect(await cubit.copyResult(), isTrue);
    final codec = await ui.instantiateImageCodec(clipboard.bytes!);
    addTearDown(codec.dispose);
    final image = (await codec.getNextFrame()).image;
    addTearDown(image.dispose);
    expect((image.width, image.height), (20, 30));
    expect(cubit.state.cropSelection, isNotNull);
    expect(cubit.state.savedPath, isNull);
  });

  test('moving a mark and deleting it are undoable', () async {
    final cubit = await createCubit();
    addTearDown(cubit.close);
    const mark = EditorMark(
      EditorMarkKind.rectangle,
      Offset(8, 12),
      Offset(25, 40),
    );
    cubit.addMark(mark);
    cubit.selectAnnotation((text: false, index: 0));
    cubit.moveAnnotation(const Offset(2, 3));
    expect(cubit.state.document!.marks.single.start, const Offset(10, 15));
    cubit.deleteAnnotation();
    expect(cubit.state.document!.marks, isEmpty);
    cubit.undo();
    expect(cubit.state.document!.marks.single.start, const Offset(10, 15));
  });

  test('six edit capabilities produce one non-destructive document', () async {
    final cubit = await createCubit();
    addTearDown(cubit.close);

    cubit.crop(const Rect.fromLTWH(5, 5, 80, 60));
    cubit.rotateClockwise();
    cubit.rotateCounterClockwise();
    cubit.addText('批注', const Offset(10, 10));
    cubit.addCircle(const Rect.fromLTWH(10, 10, 20, 20));
    cubit.addMosaicStroke(const [Offset(15, 15), Offset(20, 20)]);
    cubit.setWatermark('XPhoto');

    expect(cubit.state.document!.geometry.canvasSize, const Size(80, 60));
    expect(cubit.state.document!.textAnnotations.single.text, '批注');
    expect(cubit.state.document!.circles, hasLength(1));
    expect(cubit.state.document!.mosaicStrokes, hasLength(1));
    expect(cubit.state.document!.watermark!.text, 'XPhoto');
    expect(cubit.state.undoHistory, hasLength(7));
  });

  test('undo and redo cover crop, rotation and annotations', () async {
    final cubit = await createCubit();
    addTearDown(cubit.close);
    final initial = cubit.state.document!;

    cubit.crop(const Rect.fromLTWH(0, 0, 70, 50));
    final cropped = cubit.state.document!;
    cubit.rotateClockwise();
    final rotated = cubit.state.document!;
    cubit.addText('note', const Offset(5, 5));

    cubit.undo();
    expect(cubit.state.document, rotated);
    cubit.undo();
    expect(cubit.state.document, cropped);
    cubit.undo();
    expect(cubit.state.document, initial);
    expect(cubit.state.isDirty, isFalse);

    cubit.redo();
    cubit.redo();
    cubit.redo();
    expect(cubit.state.document!.textAnnotations.single.text, 'note');
    expect(cubit.state.isDirty, isTrue);
  });

  test('save delegates a PNG result without changing source path', () async {
    final service = _FakeEditService(savedPath: '/tmp/source-edited.png');
    final cubit = await createCubit(service: service);
    addTearDown(cubit.close);

    cubit.addCircle(const Rect.fromLTWH(1, 1, 10, 10));
    await cubit.save();

    expect(service.saveCalls, 1);
    expect(service.pixelatedCreateCalls, 1);
    expect(cubit.state.sourcePath, '/tmp/source.png');
    expect(cubit.state.savedPath, '/tmp/source-edited.png');
    expect(cubit.state.isSaving, isFalse);
  });

  test('tool selection is mutually exclusive', () async {
    final cubit = await createCubit();
    addTearDown(cubit.close);

    cubit.selectTool(EditorTool.text);
    expect(cubit.state.activeTool, EditorTool.text);
    cubit.selectTool(EditorTool.mosaic);
    expect(cubit.state.activeTool, EditorTool.mosaic);
  });

  test('dirty state stays accurate after the 50-step history limit', () async {
    final cubit = await createCubit();
    addTearDown(cubit.close);

    for (var index = 0; index < 60; index++) {
      cubit.addText('$index', Offset(index.toDouble(), 1));
    }
    expect(cubit.state.undoHistory, hasLength(50));
    for (var index = 0; index < 50; index++) {
      cubit.undo();
    }

    expect(cubit.state.undoHistory, isEmpty);
    expect(cubit.state.isDirty, isTrue);
  });

  test('changed source version blocks save before rendering', () async {
    var versionRead = 0;
    final service = _FakeEditService();
    final cubit = await createCubit(
      service: service,
      sourceVersionLoader: (_) async {
        versionRead++;
        return EditorSourceVersion(
          size: versionRead <= 2 ? 10 : 11,
          modifiedMicros: 20,
        );
      },
    );
    addTearDown(cubit.close);

    await cubit.save();

    expect(service.saveCalls, 0);
    expect(cubit.state.savedPath, isNull);
    expect(cubit.state.errorMessage, contains('原图已在编辑期间发生变化'));
  });

  test(
    'write failure opens save panel and retries at the selected path',
    () async {
      final service = _FakeEditService(failAutomaticWrite: true);
      final pickedPaths = <String>[];
      final cubit = await createCubit(
        service: service,
        savePathPicker: (suggestedPath) async {
          pickedPaths.add(suggestedPath);
          return '/tmp/chosen.png';
        },
      );
      addTearDown(cubit.close);

      await cubit.save();

      expect(pickedPaths.single, '/tmp/source-edited.png');
      expect(service.outputPaths, [null, '/tmp/chosen.png']);
      expect(cubit.state.savedPath, '/tmp/chosen.png');
    },
  );

  test('cancelling fallback save panel keeps the edit session', () async {
    final service = _FakeEditService(failAutomaticWrite: true);
    final cubit = await createCubit(
      service: service,
      savePathPicker: (_) async => null,
    );
    addTearDown(cubit.close);
    cubit.rotateClockwise();

    await cubit.save();

    expect(cubit.state.savedPath, isNull);
    expect(cubit.state.isSaving, isFalse);
    expect(cubit.state.isDirty, isTrue);
    expect(cubit.state.errorMessage, isNull);
  });
}

class _RecordingClipboard extends ClipboardService {
  Uint8List? bytes;

  @override
  Future<void> copyImageBytes(Uint8List bytes) async => this.bytes = bytes;
}

class _FakeEditService extends ImageEditService {
  _FakeEditService({
    this.savedPath = '/tmp/output.png',
    this.failAutomaticWrite = false,
  });

  final String savedPath;
  final bool failAutomaticWrite;
  int saveCalls = 0;
  int pixelatedCreateCalls = 0;
  final outputPaths = <String?>[];

  @override
  Future<ui.Image> createPixelatedImage(ui.Image sourceImage) async {
    pixelatedCreateCalls++;
    return sourceImage.clone();
  }

  @override
  Future<String> savePng({
    required String sourcePath,
    required ui.Image sourceImage,
    required ui.Image pixelatedImage,
    required EditorDocument document,
    String? outputPath,
  }) async {
    saveCalls++;
    outputPaths.add(outputPath);
    if (failAutomaticWrite && outputPath == null) {
      throw const ImageEditWriteException('permission denied');
    }
    return outputPath ?? savedPath;
  }
}

Future<ui.Image> _solidImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = Colors.blue,
  );
  final picture = recorder.endRecording();
  try {
    return picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}
