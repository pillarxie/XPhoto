import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xphoto/core/utils/file_utils.dart';
import 'package:xphoto/model/enums/sort_order.dart';
import 'package:xphoto/service/directory_scanner_service.dart';

void main() {
  late Directory temporaryDirectory;
  late DirectoryScannerService scanner;

  setUp(() {
    temporaryDirectory = Directory.systemTemp.createTempSync(
      'xphoto-directory-scanner-',
    );
    scanner = DirectoryScannerService();
  });

  tearDown(() {
    temporaryDirectory.deleteSync(recursive: true);
  });

  test(
    'a file path scans its parent and a directory path scans itself',
    () async {
      final first = _writeFile(temporaryDirectory, 'a.png', 1);
      _writeFile(temporaryDirectory, 'b.jpg', 2);

      final fromFile = await scanner.scan(first.path);
      final fromDirectory = await scanner.scan(temporaryDirectory.path);

      expect(fromFile.map((item) => item.fileName), ['a.png', 'b.jpg']);
      expect(fromDirectory.map((item) => item.fileName), ['a.png', 'b.jpg']);
    },
  );

  test('scans only the first level and filters unsupported files', () async {
    _writeFile(temporaryDirectory, 'visible.webp', 1);
    _writeFile(temporaryDirectory, 'notes.txt', 1);
    final nested = Directory(p.join(temporaryDirectory.path, 'nested'))
      ..createSync();
    _writeFile(nested, 'hidden.png', 1);

    final images = await scanner.scan(temporaryDirectory.path);

    expect(images.map((item) => item.fileName), ['visible.webp']);
    expect(FileUtils.isSupportedImage('UPPER.JPEG'), isTrue);
    expect(FileUtils.isSupportedImage('document.pdf'), isFalse);
  });

  test('sorts by name ascending, then date and size descending', () async {
    final alpha = _writeFile(temporaryDirectory, 'alpha.png', 3);
    final beta = _writeFile(temporaryDirectory, 'Beta.jpg', 9);
    final gamma = _writeFile(temporaryDirectory, 'gamma.gif', 6);

    alpha.setLastModifiedSync(DateTime(2026, 1, 1));
    beta.setLastModifiedSync(DateTime(2026, 1, 3));
    gamma.setLastModifiedSync(DateTime(2026, 1, 2));

    final byName = await scanner.scan(
      temporaryDirectory.path,
      sort: SortOrder.name,
    );
    final byDate = await scanner.scan(
      temporaryDirectory.path,
      sort: SortOrder.date,
    );
    final bySize = await scanner.scan(
      temporaryDirectory.path,
      sort: SortOrder.size,
    );

    expect(byName.map((item) => item.fileName), [
      'alpha.png',
      'Beta.jpg',
      'gamma.gif',
    ]);
    expect(byDate.map((item) => item.fileName), [
      'Beta.jpg',
      'gamma.gif',
      'alpha.png',
    ]);
    expect(bySize.map((item) => item.fileName), [
      'Beta.jpg',
      'gamma.gif',
      'alpha.png',
    ]);
  });

  test('sorts number runs by value, including very long runs', () {
    final names = [
      'IMG10.png',
      'IMG2.png',
      'IMG100000000000000000000.png',
      'IMG1.png',
    ];
    names.sort(FileUtils.compareNames);
    expect(names, [
      'IMG1.png',
      'IMG2.png',
      'IMG10.png',
      'IMG100000000000000000000.png',
    ]);
  });

  test('directory scanning yields to the event loop', () async {
    for (var index = 0; index < 200; index++) {
      _writeFile(temporaryDirectory, 'image-$index.png', 1);
    }

    var timerTicks = 0;
    final timer = Timer.periodic(Duration.zero, (_) => timerTicks++);
    addTearDown(timer.cancel);

    final images = await scanner.scan(temporaryDirectory.path);

    expect(images, hasLength(200));
    expect(timerTicks, greaterThan(0));
  });
}

File _writeFile(Directory directory, String name, int byteCount) {
  return File(p.join(directory.path, name))
    ..writeAsBytesSync(List<int>.filled(byteCount, 1));
}
