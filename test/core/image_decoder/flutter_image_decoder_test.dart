import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:xphoto/core/image_decoder/flutter_image_decoder.dart';

void main() {
  late Directory temporaryDirectory;
  late FlutterImageDecoder decoder;

  setUp(() {
    temporaryDirectory = Directory.systemTemp.createTempSync(
      'xphoto-image-decoder-',
    );
    decoder = FlutterImageDecoder();
  });

  tearDown(() {
    temporaryDirectory.deleteSync(recursive: true);
  });

  test('thumbnail respects both bounds and keeps its aspect ratio', () async {
    final path = _writePng(temporaryDirectory, width: 10, height: 100);

    final thumbnail = await decoder.decodeThumbnail(
      path,
      maxWidth: 50,
      maxHeight: 50,
    );
    addTearDown(thumbnail.dispose);

    expect(thumbnail.width, 5);
    expect(thumbnail.height, 50);
  });

  test('thumbnail never upscales a smaller source image', () async {
    final path = _writePng(temporaryDirectory, width: 10, height: 8);

    final thumbnail = await decoder.decodeThumbnail(
      path,
      maxWidth: 50,
      maxHeight: 50,
    );
    addTearDown(thumbnail.dispose);

    expect(thumbnail.width, 10);
    expect(thumbnail.height, 8);
  });

  test('thumbnail rejects non-positive bounds', () {
    expect(
      () => decoder.decodeThumbnail('unused', maxWidth: 0, maxHeight: 50),
      throwsArgumentError,
    );
  });
}

String _writePng(
  Directory directory, {
  required int width,
  required int height,
}) {
  final path = p.join(directory.path, '$width-$height.png');
  File(
    path,
  ).writeAsBytesSync(img.encodePng(img.Image(width: width, height: height)));
  return path;
}
