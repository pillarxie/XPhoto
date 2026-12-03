import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:xphoto/core/platform/file_open_channel.dart';
import 'package:xphoto/model/editing/editor_document.dart';
import 'package:xphoto/model/editing/editor_elements.dart';
import 'package:xphoto/service/image_edit_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const service = ImageEditService(atomicCommitter: _testAtomicCommit);

  test(
    'nextOutputPath increments edited suffix and never picks an existing file',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'xphoto-edit-name-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = p.join(directory.path, 'photo.jpg');
      File(source).writeAsBytesSync([1, 2, 3]);
      File(p.join(directory.path, 'photo-edited.png')).writeAsBytesSync([4]);
      File(p.join(directory.path, 'photo-edited-2.png')).writeAsBytesSync([5]);

      expect(
        service.nextOutputPath(source),
        p.join(directory.path, 'photo-edited-3.png'),
      );
    },
  );

  test(
    'kernel conflict auto-increments without overwriting the racer',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'xphoto-edit-race-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final sourcePath = p.join(directory.path, 'photo.jpg');
      File(sourcePath).writeAsBytesSync([1]);
      var commitCount = 0;
      final racingService = ImageEditService(
        atomicCommitter: (temporaryPath, targetPath) async {
          commitCount++;
          if (commitCount == 1) {
            File(targetPath).writeAsBytesSync([9, 9, 9]);
            throw AtomicFileCommitConflictException(targetPath);
          }
          await _testAtomicCommit(temporaryPath, targetPath);
        },
      );
      final source = await _image();
      addTearDown(source.dispose);
      final pixelated = await racingService.createPixelatedImage(source);
      addTearDown(pixelated.dispose);

      final outputPath = await racingService.savePng(
        sourcePath: sourcePath,
        sourceImage: source,
        pixelatedImage: pixelated,
        document: EditorDocument.empty(const Size(20, 12)),
      );

      expect(outputPath, p.join(directory.path, 'photo-edited-2.png'));
      expect(
        File(p.join(directory.path, 'photo-edited.png')).readAsBytesSync(),
        [9, 9, 9],
      );
      expect(
        directory.listSync().where((entry) => entry.path.endsWith('.tmp')),
        isEmpty,
      );
    },
  );

  test(
    'kernel conflict on a chosen path reports existing and cleans temp',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'xphoto-edit-chosen-race-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final sourcePath = p.join(directory.path, 'photo.jpg');
      final chosenPath = p.join(directory.path, 'chosen.png');
      File(sourcePath).writeAsBytesSync([1]);
      final racingService = ImageEditService(
        atomicCommitter: (temporaryPath, targetPath) async {
          File(targetPath).writeAsBytesSync([8, 8]);
          throw AtomicFileCommitConflictException(targetPath);
        },
      );
      final source = await _image();
      addTearDown(source.dispose);
      final pixelated = await racingService.createPixelatedImage(source);
      addTearDown(pixelated.dispose);

      await expectLater(
        racingService.savePng(
          sourcePath: sourcePath,
          sourceImage: source,
          pixelatedImage: pixelated,
          document: EditorDocument.empty(const Size(20, 12)),
          outputPath: chosenPath,
        ),
        throwsA(
          isA<ImageEditWriteException>().having(
            (error) => error.message,
            'message',
            contains('已存在'),
          ),
        ),
      );

      expect(File(chosenPath).readAsBytesSync(), [8, 8]);
      expect(
        directory.listSync().where((entry) => entry.path.endsWith('.tmp')),
        isEmpty,
      );
    },
  );

  test(
    'savePng preserves source and existing outputs, and writes valid PNG',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'xphoto-edit-save-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final sourcePath = p.join(directory.path, 'photo.jpg');
      final existingPath = p.join(directory.path, 'photo-edited.png');
      const sourceBytes = [7, 8, 9];
      const existingBytes = [10, 11];
      File(sourcePath).writeAsBytesSync(sourceBytes);
      File(existingPath).writeAsBytesSync(existingBytes);
      final sourceImage = await _image();
      addTearDown(sourceImage.dispose);
      final pixelatedImage = await service.createPixelatedImage(sourceImage);
      addTearDown(pixelatedImage.dispose);
      final document = EditorDocument.empty(
        const Size(20, 12),
      ).rotateClockwise().crop(const Rect.fromLTWH(1, 2, 8, 15));

      final outputPath = await service.savePng(
        sourcePath: sourcePath,
        sourceImage: sourceImage,
        pixelatedImage: pixelatedImage,
        document: document,
      );

      expect(outputPath, p.join(directory.path, 'photo-edited-2.png'));
      expect(File(sourcePath).readAsBytesSync(), sourceBytes);
      expect(File(existingPath).readAsBytesSync(), existingBytes);
      final bytes = File(outputPath).readAsBytesSync();
      expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);

      final codec = await ui.instantiateImageCodec(bytes);
      addTearDown(codec.dispose);
      final frame = await codec.getNextFrame();
      addTearDown(frame.image.dispose);
      expect(frame.image.width, 8);
      expect(frame.image.height, 15);
      expect(
        directory.listSync().where((entry) => entry.path.endsWith('.tmp')),
        isEmpty,
      );
    },
  );

  test('JPEG export limits dimensions and reserves a new filename', () async {
    final directory = await Directory.systemTemp.createTemp(
      'xphoto-jpeg-export-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final original = File(p.join(directory.path, 'photo.png'))
      ..writeAsBytesSync([7]);
    final existing = File(p.join(directory.path, 'photo-exported.jpg'))
      ..writeAsBytesSync([8]);
    final image = await _coloredImage();
    addTearDown(image.dispose);
    final output = await service.export(
      sourcePath: original.path,
      sourceImage: image,
      directory: directory.path,
      options: const ImageExportOptions(
        format: ImageExportFormat.jpeg,
        longEdge: 20,
        quality: 72,
      ),
    );
    final raster = img.decodeJpg(File(output).readAsBytesSync())!;
    expect((raster.width, raster.height), (20, 15));
    expect(p.basename(output), 'photo-exported-2.jpg');
    expect(original.readAsBytesSync(), [7]);
    expect(existing.readAsBytesSync(), [8]);
  });

  test(
    'an opaque cover composites above arrows and redacts exact pixels',
    () async {
      final source = await _coloredImage();
      addTearDown(source.dispose);
      final document = EditorDocument.empty(const Size(40, 30)).copyWith(
        marks: const [
          EditorMark(
            EditorMarkKind.cover,
            Offset(6.1, 5.1),
            Offset(19.1, 21.1),
          ),
          EditorMark(EditorMarkKind.arrow, Offset(8, 10), Offset(17, 19)),
        ],
      );
      final output = await service.render(
        sourceImage: source,
        pixelatedImage: source,
        document: document,
      );
      addTearDown(output.dispose);
      expect(await _pixel(output, 6, 5), (0, 0, 0, 255));
      expect(await _pixel(output, 17, 19), (0, 0, 0, 255));
      expect(await _pixel(output, 2, 2), await _pixel(source, 2, 2));
    },
  );

  test('pixel output keeps colored rotation and crop geometry exact', () async {
    final source = await _coloredImage();
    addTearDown(source.dispose);
    final pixelated = await service.createPixelatedImage(source);
    addTearDown(pixelated.dispose);
    final document = EditorDocument.empty(
      const Size(40, 30),
    ).rotateClockwise().crop(const Rect.fromLTWH(0, 0, 30, 20));

    final output = await service.render(
      sourceImage: source,
      pixelatedImage: pixelated,
      document: document,
    );
    addTearDown(output.dispose);

    expect(output.width, 30);
    expect(output.height, 20);
    expect(await _pixel(output, 15, 10), (244, 67, 54, 255));
  });

  test('mosaic changes only the painted region at pixel level', () async {
    final source = await _checkerImage();
    addTearDown(source.dispose);
    final pixelated = await service.createPixelatedImage(source);
    addTearDown(pixelated.dispose);
    final document = EditorDocument(
      geometry: EditorGeometry.identity(const Size(64, 64)),
      mosaicStrokes: const [
        EditorMosaicStroke(points: [Offset(32, 32)], radius: 15),
      ],
    );

    final output = await service.render(
      sourceImage: source,
      pixelatedImage: pixelated,
      document: document,
    );
    addTearDown(output.dispose);

    expect(await _pixel(output, 2, 2), isNot(await _pixel(output, 3, 2)));
    expect(await _pixel(output, 32, 32), await _pixel(output, 33, 32));
    expect(await _pixel(output, 32, 32), isNot(await _pixel(source, 33, 32)));
  });

  test(
    'specified output cannot overwrite source and failed writes leave no temp',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'xphoto-edit-fail-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final sourcePath = p.join(directory.path, 'source.png');
      File(sourcePath).writeAsBytesSync([1, 2, 3]);
      final source = await _image();
      addTearDown(source.dispose);
      final pixelated = await service.createPixelatedImage(source);
      addTearDown(pixelated.dispose);
      final document = EditorDocument.empty(const Size(20, 12));

      await expectLater(
        service.savePng(
          sourcePath: sourcePath,
          sourceImage: source,
          pixelatedImage: pixelated,
          document: document,
          outputPath: sourcePath,
        ),
        throwsA(isA<ImageEditWriteException>()),
      );
      await expectLater(
        service.savePng(
          sourcePath: sourcePath,
          sourceImage: source,
          pixelatedImage: pixelated,
          document: document,
          outputPath: p.join(directory.path, 'missing', 'chosen.png'),
        ),
        throwsA(isA<ImageEditWriteException>()),
      );

      expect(File(sourcePath).readAsBytesSync(), [1, 2, 3]);
      expect(
        directory.listSync().where((entry) => entry.path.endsWith('.tmp')),
        isEmpty,
      );
    },
  );
}

Future<void> _testAtomicCommit(String temporaryPath, String targetPath) async {
  if (File(targetPath).existsSync()) {
    throw AtomicFileCommitConflictException(targetPath);
  }
  await File(temporaryPath).rename(targetPath);
}

Future<ui.Image> _image() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawColor(Colors.green, BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return picture.toImage(20, 12);
  } finally {
    picture.dispose();
  }
}

Future<ui.Image> _coloredImage() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawRect(const Rect.fromLTWH(0, 0, 20, 30), Paint()..color = Colors.red)
    ..drawRect(
      const Rect.fromLTWH(20, 0, 20, 30),
      Paint()..color = Colors.blue,
    );
  final picture = recorder.endRecording();
  try {
    return picture.toImage(40, 30);
  } finally {
    picture.dispose();
  }
}

Future<ui.Image> _checkerImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  for (var y = 0; y < 64; y++) {
    for (var x = 0; x < 64; x++) {
      canvas.drawRect(
        Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1),
        Paint()..color = (x + y).isEven ? Colors.black : Colors.white,
      );
    }
  }
  final picture = recorder.endRecording();
  try {
    return picture.toImage(64, 64);
  } finally {
    picture.dispose();
  }
}

Future<(int, int, int, int)> _pixel(ui.Image image, int x, int y) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) throw StateError('raw RGBA unavailable');
  final offset = (y * image.width + x) * 4;
  return (
    data.getUint8(offset),
    data.getUint8(offset + 1),
    data.getUint8(offset + 2),
    data.getUint8(offset + 3),
  );
}
