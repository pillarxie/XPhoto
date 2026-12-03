import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../core/platform/file_open_channel.dart';
import '../model/editing/editor_document.dart';
import '../model/editing/editor_elements.dart';

enum ImageExportFormat { png, jpeg }

class ImageExportOptions {
  const ImageExportOptions({
    this.format = ImageExportFormat.png,
    this.longEdge,
    this.quality = 85,
  });

  final ImageExportFormat format;
  final int? longEdge;
  final int quality;

  bool get isJpeg => format == ImageExportFormat.jpeg;
  String get extension => isJpeg ? 'jpg' : 'png';
}

typedef AtomicFileCommitter =
    Future<void> Function(String temporaryPath, String targetPath);

class ImageEditService {
  const ImageEditService({
    AtomicFileCommitter atomicCommitter =
        FileOpenChannel.atomicCommitTemporaryFile,
  }) : _atomicCommitter = atomicCommitter;

  final AtomicFileCommitter _atomicCommitter;

  Future<String> savePng({
    required String sourcePath,
    required ui.Image sourceImage,
    required ui.Image pixelatedImage,
    required EditorDocument document,
    String? outputPath,
  }) async {
    ui.Image? output;
    try {
      output = await render(
        sourceImage: sourceImage,
        pixelatedImage: pixelatedImage,
        document: document,
      );
      final data = await output.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('无法编码 PNG');
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final targetPath = outputPath == null
          ? nextOutputPath(sourcePath)
          : _validateChosenOutputPath(sourcePath, outputPath);
      return _writeAtomicallyWithoutOverwrite(
        initialOutputPath: targetPath,
        bytes: bytes,
        nextOnConflict: outputPath == null
            ? () => nextOutputPath(sourcePath)
            : null,
      );
    } finally {
      output?.dispose();
    }
  }

  Future<String> export({
    required String sourcePath,
    required ui.Image sourceImage,
    required String directory,
    required ImageExportOptions options,
    ui.Image? pixelatedImage,
    EditorDocument? document,
  }) async {
    final sourceSize = Size(
      sourceImage.width.toDouble(),
      sourceImage.height.toDouble(),
    );
    final output = await render(
      sourceImage: sourceImage,
      pixelatedImage: pixelatedImage ?? sourceImage,
      document: document ?? EditorDocument.empty(sourceSize),
      options: options,
    );
    Uint8List bytes;
    try {
      final data = await output.toByteData(
        format: options.isJpeg
            ? ui.ImageByteFormat.rawStraightRgba
            : ui.ImageByteFormat.png,
      );
      if (data == null) throw StateError('无法编码图片');
      bytes = options.isJpeg
          ? await compute(_encodeJpeg, (
              width: output.width,
              height: output.height,
              data: data,
              quality: options.quality,
            ))
          : data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      output.dispose();
    }
    String next() => _nextOutputPath(
      sourcePath,
      directory,
      document == null ? 'exported' : 'edited',
      options.extension,
    );
    return _writeAtomicallyWithoutOverwrite(
      initialOutputPath: next(),
      bytes: bytes,
      nextOnConflict: next,
    );
  }

  Future<ui.Image> render({
    required ui.Image sourceImage,
    required ui.Image pixelatedImage,
    required EditorDocument document,
    ImageExportOptions options = const ImageExportOptions(),
  }) async {
    final size = document.geometry.canvasSize;
    final factor = math.min(
      1.0,
      (options.longEdge ?? size.longestSide) / size.longestSide,
    );
    final width = (size.width * factor).round().clamp(1, 65535);
    final height = (size.height * factor).round().clamp(1, 65535);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (options.isJpeg) canvas.drawColor(Colors.white, BlendMode.src);
    if (options.longEdge != null) {
      canvas.scale(width / size.width, height / size.height);
    }
    paintDocument(
      canvas: canvas,
      sourceImage: sourceImage,
      pixelatedImage: pixelatedImage,
      document: document,
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }

  Future<ui.Image> createPixelatedImage(ui.Image sourceImage) async {
    final block = (sourceImage.width / 160).clamp(8, 32).round();
    final width = (sourceImage.width / block).ceil().clamp(1, 4096);
    final height = (sourceImage.height / block).ceil().clamp(1, 4096);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      sourceImage,
      Rect.fromLTWH(
        0,
        0,
        sourceImage.width.toDouble(),
        sourceImage.height.toDouble(),
      ),
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..filterQuality = FilterQuality.none,
    );
    final picture = recorder.endRecording();
    try {
      return picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }

  String nextOutputPath(String sourcePath) =>
      _nextOutputPath(sourcePath, p.dirname(sourcePath), 'edited', 'png');

  String _nextOutputPath(
    String sourcePath,
    String directory,
    String suffix,
    String extension,
  ) {
    final stem = p.basenameWithoutExtension(sourcePath);
    final source = p.normalize(p.absolute(sourcePath));
    var index = 1;
    while (true) {
      final numbered = index == 1 ? suffix : '$suffix-$index';
      final candidate = p.join(directory, '$stem-$numbered.$extension');
      if (p.normalize(p.absolute(candidate)) != source &&
          FileSystemEntity.typeSync(candidate, followLinks: false) ==
              FileSystemEntityType.notFound) {
        return candidate;
      }
      index++;
    }
  }

  String _validateChosenOutputPath(String sourcePath, String outputPath) {
    final normalizedSource = p.normalize(p.absolute(sourcePath));
    final normalizedOutput = p.normalize(p.absolute(outputPath));
    if (normalizedSource == normalizedOutput) {
      throw const ImageEditWriteException('不能覆盖原图');
    }
    if (p.extension(normalizedOutput).toLowerCase() != '.png') {
      throw const ImageEditWriteException('编辑结果必须保存为 PNG');
    }
    return normalizedOutput;
  }

  Future<String> _writeAtomicallyWithoutOverwrite({
    required String initialOutputPath,
    required Uint8List bytes,
    String Function()? nextOnConflict,
  }) async {
    var outputPath = initialOutputPath;
    while (true) {
      File? temporary;
      try {
        temporary = await _createTemporaryFile(outputPath);
        final handle = await temporary.open(mode: FileMode.writeOnly);
        try {
          await handle.writeFrom(bytes);
          await handle.flush();
        } finally {
          await handle.close();
        }
        await _atomicCommitter(temporary.path, outputPath);
        return outputPath;
      } on AtomicFileCommitConflictException {
        if (nextOnConflict == null) {
          throw const ImageEditWriteException('所选文件已存在，请选择其他文件名');
        }
        outputPath = nextOnConflict();
        continue;
      } on ImageEditWriteException {
        rethrow;
      } on FileOpenException catch (error) {
        throw ImageEditWriteException(error.message, path: outputPath);
      } on FileSystemException catch (error) {
        throw ImageEditWriteException(
          '无法写入编辑结果',
          path: outputPath,
          osError: error.osError,
        );
      } finally {
        try {
          if (temporary != null && await temporary.exists()) {
            await temporary.delete();
          }
        } catch (_) {
          // 临时文件清理失败不覆盖真正的保存异常。
        }
      }
    }
  }

  Future<File> _createTemporaryFile(String outputPath) async {
    final directory = p.dirname(outputPath);
    final fileName = p.basename(outputPath);
    for (var attempt = 0; attempt < 100; attempt++) {
      final suffix = '$pid-${DateTime.now().microsecondsSinceEpoch}-$attempt';
      final file = File(p.join(directory, '.$fileName.xphoto-$suffix.tmp'));
      try {
        await file.create(exclusive: true);
        return file;
      } on PathExistsException {
        continue;
      }
    }
    throw ImageEditWriteException('无法创建临时文件', path: outputPath);
  }

  static void paintDocument({
    required Canvas canvas,
    required ui.Image sourceImage,
    required ui.Image pixelatedImage,
    required EditorDocument document,
    EditorMosaicStroke? previewStroke,
    EditorMark? previewMark,
  }) {
    final geometry = document.geometry;
    final bounds = Offset.zero & geometry.canvasSize;
    canvas.save();
    canvas.clipRect(bounds);
    _drawSource(canvas, sourceImage, geometry);

    if (document.mosaicStrokes.isNotEmpty || previewStroke != null) {
      final mask = Path();
      for (final stroke in [...document.mosaicStrokes, ?previewStroke]) {
        if (stroke.points.isEmpty) continue;
        for (final point in stroke.points) {
          mask.addOval(Rect.fromCircle(center: point, radius: stroke.radius));
        }
      }
      canvas.save();
      canvas.clipPath(mask);
      _drawSource(canvas, pixelatedImage, geometry, pixelated: true);
      canvas.restore();
    }

    for (final circle in document.circles) {
      canvas.drawOval(
        circle.rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = circle.strokeWidth
          ..strokeCap = StrokeCap.round
          ..color = Color(circle.colorValue),
      );
    }
    for (final annotation in document.textAnnotations) {
      _drawText(canvas, annotation);
    }
    if (document.watermark case final watermark?) {
      _drawText(canvas, watermark);
    }
    for (final mark in [...document.marks, ?previewMark]) {
      if (mark.kind != EditorMarkKind.cover) _drawMark(canvas, mark);
    }
    // Opaque covers are composited last so covered pixels cannot bleed through other marks.
    for (final mark in [...document.marks, ?previewMark]) {
      if (mark.kind == EditorMarkKind.cover) _drawMark(canvas, mark);
    }
    canvas.restore();
  }

  static void _drawMark(Canvas canvas, EditorMark mark) {
    final paint = Paint()
      ..color = Colors.redAccent
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    switch (mark.kind) {
      case EditorMarkKind.cover:
        final bounds = mark.bounds;
        canvas.drawRect(
          Rect.fromLTRB(
            bounds.left.floorToDouble(),
            bounds.top.floorToDouble(),
            bounds.right.ceilToDouble(),
            bounds.bottom.ceilToDouble(),
          ),
          paint
            ..color = Colors.black
            ..isAntiAlias = false,
        );
      case EditorMarkKind.rectangle:
        canvas.drawRect(mark.bounds, paint..style = PaintingStyle.stroke);
      case EditorMarkKind.arrow:
        final direction = mark.end - mark.start;
        final angle = direction.direction;
        final head = math.min(20.0, direction.distance * .45);
        canvas.drawLine(mark.start, mark.end, paint);
        canvas.drawLine(
          mark.end,
          mark.end - Offset.fromDirection(angle + .5, head),
          paint,
        );
        canvas.drawLine(
          mark.end,
          mark.end - Offset.fromDirection(angle - .5, head),
          paint,
        );
    }
  }

  static void _drawSource(
    Canvas canvas,
    ui.Image image,
    EditorGeometry geometry, {
    bool pixelated = false,
  }) {
    canvas.save();
    canvas.transform(
      Float64List.fromList([
        geometry.a,
        geometry.b,
        0,
        0,
        geometry.c,
        geometry.d,
        0,
        0,
        0,
        0,
        1,
        0,
        geometry.tx,
        geometry.ty,
        0,
        1,
      ]),
    );
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(
        0,
        0,
        geometry.sourceSize.width,
        geometry.sourceSize.height,
      ),
      Paint()
        ..filterQuality = pixelated ? FilterQuality.none : FilterQuality.high,
    );
    canvas.restore();
  }

  static TextPainter _layoutText(EditorTextElement element) => TextPainter(
    text: TextSpan(
      text: element.text,
      style: TextStyle(
        color: Color(element.colorValue).withValues(alpha: element.opacity),
        fontSize: element.fontSize,
        fontWeight: FontWeight.w600,
        shadows: const [
          Shadow(color: Colors.black54, blurRadius: 2, offset: Offset(0, 1)),
        ],
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  static Rect textBounds(EditorTextElement element) {
    final painter = _layoutText(element);
    final size = painter.size;
    painter.dispose();
    final bounds = switch (element.quarterTurns % 4) {
      1 => Rect.fromLTWH(-size.height, 0, size.height, size.width),
      2 => Rect.fromLTWH(-size.width, -size.height, size.width, size.height),
      3 => Rect.fromLTWH(0, -size.width, size.height, size.width),
      _ => Offset.zero & size,
    };
    return bounds.shift(element.position);
  }

  static void _drawText(Canvas canvas, EditorTextElement element) {
    final painter = _layoutText(element);
    canvas.save();
    canvas.translate(element.position.dx, element.position.dy);
    canvas.rotate(element.quarterTurns * 3.141592653589793 / 2);
    painter.paint(canvas, Offset.zero);
    painter.dispose();
    canvas.restore();
  }
}

Uint8List _encodeJpeg(
  ({int width, int height, ByteData data, int quality}) input,
) {
  final raster = img.Image.fromBytes(
    width: input.width,
    height: input.height,
    bytes: input.data.buffer,
    bytesOffset: input.data.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  );
  return img.encodeJpg(raster, quality: input.quality.clamp(1, 100));
}

class ImageEditWriteException implements Exception {
  const ImageEditWriteException(this.message, {this.path, this.osError});

  final String message;
  final String? path;
  final OSError? osError;

  @override
  String toString() => message;
}
