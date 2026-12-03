import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/core/platform/file_open_channel.dart';
import 'package:xphoto/model/entities/image_item.dart';
import 'package:xphoto/model/enums/sort_order.dart';
import 'package:xphoto/pages/viewer/cubit.dart';
import 'package:xphoto/service/directory_scanner_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  late Directory temporaryDirectory;
  late _FixedSizeDecoder decoder;

  setUp(() {
    temporaryDirectory = Directory.systemTemp.createTempSync(
      'xphoto-viewer-init-',
    );
    decoder = _FixedSizeDecoder();
  });

  tearDown(() {
    temporaryDirectory.deleteSync(recursive: true);
  });

  test(
    'a batch opens every selected image without requiring directory access',
    () async {
      final first = _writeImage(temporaryDirectory, 'shot-10.png');
      final second = _writeImage(temporaryDirectory, 'shot-2.png');
      _writeImage(temporaryDirectory, 'not-selected.jpg');
      final cubit = _createCubit('', decoder);
      addTearDown(cubit.close);

      await cubit.openSelection(
        OpenSelection(
          kind: OpenSelectionKind.images,
          paths: [first.path, second.path],
          anchorPath: first.path,
        ),
      );
      expect(cubit.state.imageList.map((image) => image.fileName), [
        'shot-2.png',
        'shot-10.png',
      ]);
      expect(cubit.state.currentImage?.path, first.path);
    },
  );

  test(
    'directory resume and refresh keep the selected path when possible',
    () async {
      _writeImage(temporaryDirectory, 'b.png');
      final selected = _writeImage(temporaryDirectory, 'c.png');
      final remembered = <String>[];
      final cubit = ViewerCubit(
        initialPath: '',
        scanner: DirectoryScannerService(),
        loader: ImageLoaderService(decoder: decoder, cache: _EmptyImageCache()),
        clipboard: ClipboardService(),
        rememberPosition: (directory, image) async => remembered.add(image),
      );
      addTearDown(cubit.close);

      await cubit.openDirectories([
        temporaryDirectory.path,
      ], preferredPath: selected.path);
      expect(cubit.state.currentImage?.path, selected.path);
      expect(remembered.last, selected.path);
      cubit.rotateClockwise();
      _writeImage(temporaryDirectory, 'a.png');
      await cubit.refreshDirectory();
      expect(cubit.state.currentIndex, 2);
      expect(cubit.state.currentImage?.path, selected.path);
      expect(cubit.state.transform.rotation, 90);

      selected.deleteSync();
      await cubit.refreshDirectory();
      expect(cubit.state.currentImage?.fileName, 'b.png');
      expect(cubit.state.transform.rotation, 0);
      expect(remembered.last, cubit.state.currentImage?.path);
    },
  );

  test('opening a directory selects the first image in name order', () async {
    _writeImage(temporaryDirectory, 'z-last.png');
    final expected = _writeImage(temporaryDirectory, 'a-first.jpg');
    _writeImage(temporaryDirectory, 'm-middle.webp');

    final cubit = _createCubit(temporaryDirectory.path, decoder);
    addTearDown(cubit.close);

    await _waitUntil(() => !cubit.state.isLoading);

    expect(cubit.state.imageList.map((item) => item.fileName), [
      'a-first.jpg',
      'm-middle.webp',
      'z-last.png',
    ]);
    expect(cubit.state.currentIndex, 0);
    expect(cubit.state.currentImage?.path, expected.path);
    await _waitUntil(() => cubit.state.imageSize != null);
    expect(cubit.state.imageSize, const ui.Size(1, 1));
  });

  test(
    'an empty directory keeps the current image and stops loading',
    () async {
      final populated = Directory(p.join(temporaryDirectory.path, 'populated'))
        ..createSync();
      final current = _writeImage(populated, 'current.png');
      final empty = Directory(p.join(temporaryDirectory.path, 'empty'))
        ..createSync();
      final cubit = _createCubit(current.path, decoder);
      addTearDown(cubit.close);
      await _waitUntil(() => !cubit.state.isLoading);

      cubit.init(empty.path);
      await _waitUntil(() => !cubit.state.isLoading);

      expect(cubit.state.currentImage?.path, current.path);
      expect(cubit.state.imageList, hasLength(1));
      expect(cubit.state.errorMessage, '文件夹中没有支持的图片');
    },
  );

  test(
    'selected images load their whole directory and preserve the first anchor',
    () async {
      final selectedB = _writeImage(temporaryDirectory, 'b-selected.png');
      final selectedA = _writeImage(temporaryDirectory, 'a-selected.jpg');
      _writeImage(temporaryDirectory, 'not-selected.webp');
      final cubit = _createCubit('', decoder);
      addTearDown(cubit.close);

      await cubit.openImagesFromSameDirectory([
        p.join(p.dirname(selectedA.path), '.', p.basename(selectedA.path)),
        selectedB.path,
        selectedA.path,
      ], anchorPath: selectedB.path);

      expect(cubit.state.imageList.map((item) => item.fileName), [
        'a-selected.jpg',
        'b-selected.png',
        'not-selected.webp',
      ]);
      expect(cubit.state.currentImage?.path, selectedB.path);
      expect(cubit.state.isLoading, isFalse);
    },
  );

  test(
    'a missing first anchor falls back to the next selected image',
    () async {
      final existing = _writeImage(temporaryDirectory, 'existing.png');
      _writeImage(temporaryDirectory, 'sibling.jpg');
      final missing = p.join(temporaryDirectory.path, 'missing.png');
      final cubit = _createCubit('', decoder);
      addTearDown(cubit.close);

      await cubit.openImagesFromSameDirectory([
        missing,
        existing.path,
      ], anchorPath: missing);

      expect(cubit.state.currentImage?.path, existing.path);
      expect(cubit.state.imageList, hasLength(2));
    },
  );

  test('an empty unified selection does not change viewer state', () async {
    final current = _writeImage(temporaryDirectory, 'current.png');
    final cubit = _createCubit(current.path, decoder);
    addTearDown(cubit.close);
    await _waitUntil(() => !cubit.state.isLoading);
    final before = cubit.state;

    await cubit.openImagesFromSameDirectory(const [], anchorPath: '');
    await cubit.openDirectories(const []);

    expect(cubit.state, before);
  });

  test('images from different directories are rejected defensively', () async {
    final firstDirectory = Directory(p.join(temporaryDirectory.path, 'first'))
      ..createSync();
    final secondDirectory = Directory(p.join(temporaryDirectory.path, 'second'))
      ..createSync();
    final first = _writeImage(firstDirectory, 'first.png');
    final second = _writeImage(secondDirectory, 'second.png');
    final cubit = _createCubit('', decoder);
    addTearDown(cubit.close);

    await cubit.openImagesFromSameDirectory([
      first.path,
      second.path,
    ], anchorPath: first.path);

    expect(cubit.state.imageList, isEmpty);
    expect(cubit.state.errorMessage, '请选择同一文件夹中的图片');
  });

  test(
    'a denied authorized directory scan does not open selected-only',
    () async {
      final selectedB = _writeImage(temporaryDirectory, 'b-selected.png');
      final selectedA = _writeImage(temporaryDirectory, 'a-selected.jpg');
      _writeImage(temporaryDirectory, 'not-selected.webp');
      final cubit = _createCubitWithScanner(
        scanner: _FailingScanner({temporaryDirectory.path}),
        decoder: decoder,
      );
      addTearDown(cubit.close);

      await cubit.openImagesFromSameDirectory([
        selectedB.path,
        selectedA.path,
      ], anchorPath: selectedB.path);

      expect(cubit.state.imageList, isEmpty);
      expect(cubit.state.currentImage, isNull);
      expect(cubit.state.errorMessage, '无法读取所选文件夹，请检查文件夹权限');
    },
  );

  test(
    'an empty scan with existing selections reports directory access failure',
    () async {
      final selectedB = _writeImage(temporaryDirectory, 'b-selected.png');
      final selectedA = _writeImage(temporaryDirectory, 'a-selected.jpg');
      final cubit = _createCubitWithScanner(
        scanner: _EmptyScanner(),
        decoder: decoder,
      );
      addTearDown(cubit.close);

      await cubit.openImagesFromSameDirectory([
        selectedB.path,
        selectedA.path,
      ], anchorPath: selectedB.path);

      expect(cubit.state.imageList, isEmpty);
      expect(cubit.state.currentImage, isNull);
      expect(cubit.state.errorMessage, '无法读取所选文件夹，请检查文件夹权限');
    },
  );

  test(
    'an empty scan reports missing only when every selection is gone',
    () async {
      final cubit = _createCubitWithScanner(
        scanner: _EmptyScanner(),
        decoder: decoder,
      );
      addTearDown(cubit.close);

      final missing = p.join(temporaryDirectory.path, 'missing.png');
      await cubit.openImagesFromSameDirectory([
        missing,
        p.join(temporaryDirectory.path, 'also-missing.jpg'),
      ], anchorPath: missing);

      expect(cubit.state.imageList, isEmpty);
      expect(cubit.state.errorMessage, '所选图片已不存在');
    },
  );

  test('multiple directories merge, deduplicate, and sort globally', () async {
    final firstDirectory = Directory(p.join(temporaryDirectory.path, 'first'))
      ..createSync();
    final secondDirectory = Directory(p.join(temporaryDirectory.path, 'second'))
      ..createSync();
    _writeImage(firstDirectory, 'z-last.png');
    _writeImage(secondDirectory, 'a-first.jpg');
    _writeImage(firstDirectory, 'm-middle.webp');
    final cubit = _createCubit('', decoder);
    addTearDown(cubit.close);

    await cubit.openDirectories([
      firstDirectory.path,
      secondDirectory.path,
      p.join(firstDirectory.path, '.'),
    ]);

    expect(cubit.state.imageList.map((item) => item.fileName), [
      'a-first.jpg',
      'm-middle.webp',
      'z-last.png',
    ]);
    expect(cubit.state.currentImage?.fileName, 'a-first.jpg');
    await cubit.setSortOrder(SortOrder.name, ascending: false);
    expect(cubit.state.imageList.map((item) => item.fileName), [
      'z-last.png',
      'm-middle.webp',
      'a-first.jpg',
    ]);
    expect(cubit.state.currentImage?.fileName, 'a-first.jpg');
  });

  test(
    'duplicate scan results from multiple directories appear once',
    () async {
      final firstDirectory = Directory(p.join(temporaryDirectory.path, 'first'))
        ..createSync();
      final secondDirectory = Directory(
        p.join(temporaryDirectory.path, 'second'),
      )..createSync();
      final shared = _item(p.join(temporaryDirectory.path, 'shared.png'));
      final scanner = _MappedScanner({
        firstDirectory.path: [shared],
        secondDirectory.path: [
          shared,
          _item(p.join(secondDirectory.path, 'z.png')),
        ],
      });
      final cubit = _createCubitWithScanner(scanner: scanner, decoder: decoder);
      addTearDown(cubit.close);

      await cubit.openDirectories([firstDirectory.path, secondDirectory.path]);

      expect(cubit.state.imageList.map((item) => item.fileName), [
        'shared.png',
        'z.png',
      ]);
    },
  );

  test('accessible empty directories expose the agreed empty error', () async {
    final firstDirectory = Directory(p.join(temporaryDirectory.path, 'first'))
      ..createSync();
    final secondDirectory = Directory(p.join(temporaryDirectory.path, 'second'))
      ..createSync();
    final cubit = _createCubit('', decoder);
    addTearDown(cubit.close);

    await cubit.openDirectories([firstDirectory.path, secondDirectory.path]);

    expect(cubit.state.imageList, isEmpty);
    expect(cubit.state.errorMessage, '所选文件夹中没有支持的图片');
  });

  test(
    'a failed directory reports partial failure and loads the rest',
    () async {
      final available = Directory(p.join(temporaryDirectory.path, 'available'))
        ..createSync();
      final denied = Directory(p.join(temporaryDirectory.path, 'denied'))
        ..createSync();
      _writeImage(available, 'available.png');
      final cubit = _createCubitWithScanner(
        scanner: _FailingScanner({denied.path}),
        decoder: decoder,
      );
      addTearDown(cubit.close);

      await cubit.openDirectories([available.path, denied.path]);

      expect(cubit.state.imageList.single.fileName, 'available.png');
      expect(cubit.state.errorMessage, '有 1 个文件夹无法打开，已加载其余图片');
    },
  );

  test(
    'an empty successful directory does not hide another scan failure',
    () async {
      final empty = Directory(p.join(temporaryDirectory.path, 'empty'))
        ..createSync();
      final denied = Directory(p.join(temporaryDirectory.path, 'denied'))
        ..createSync();
      final cubit = _createCubitWithScanner(
        scanner: _FailingScanner({denied.path}),
        decoder: decoder,
      );
      addTearDown(cubit.close);

      await cubit.openDirectories([empty.path, denied.path]);

      expect(cubit.state.imageList, isEmpty);
      expect(
        cubit.state.errorMessage,
        '有 1 个文件夹无法打开，无法确认其中是否包含图片；其余文件夹中没有支持的图片',
      );
    },
  );

  test('all failed directories expose the agreed permission error', () async {
    final denied = Directory(p.join(temporaryDirectory.path, 'denied'))
      ..createSync();
    final cubit = _createCubitWithScanner(
      scanner: _FailingScanner({denied.path}),
      decoder: decoder,
    );
    addTearDown(cubit.close);

    await cubit.openDirectories([denied.path]);

    expect(cubit.state.imageList, isEmpty);
    expect(cubit.state.errorMessage, '无法打开所选文件夹：没有访问权限');
  });

  test('a new image selection supersedes an older directory scan', () async {
    final pendingDirectory = Directory(
      p.join(temporaryDirectory.path, 'pending'),
    )..createSync();
    final selected = _writeImage(temporaryDirectory, 'selected.png');
    final scanner = _ControlledScanner();
    final cubit = ViewerCubit(
      initialPath: '',
      scanner: scanner,
      loader: ImageLoaderService(decoder: decoder, cache: _EmptyImageCache()),
      clipboard: ClipboardService(),
    );
    addTearDown(cubit.close);

    cubit.init(pendingDirectory.path);
    await _waitUntil(() => scanner.hasRequest(pendingDirectory.path));
    final opening = cubit.openImagesFromSameDirectory([
      selected.path,
    ], anchorPath: selected.path);
    await _waitUntil(() => scanner.hasRequest(selected.path));
    scanner.complete(selected.path, [_item(selected.path)]);
    await opening;
    scanner.complete(pendingDirectory.path, [
      _item(p.join(pendingDirectory.path, 'stale.png')),
    ]);
    await Future<void>.delayed(Duration.zero);

    expect(cubit.state.imageList.map((item) => item.fileName), [
      'selected.png',
    ]);
  });
}

ViewerCubit _createCubit(String initialPath, _FixedSizeDecoder decoder) {
  return ViewerCubit(
    initialPath: initialPath,
    scanner: DirectoryScannerService(),
    loader: ImageLoaderService(decoder: decoder, cache: _EmptyImageCache()),
    clipboard: ClipboardService(),
  );
}

ViewerCubit _createCubitWithScanner({
  required DirectoryScannerService scanner,
  required _FixedSizeDecoder decoder,
}) {
  return ViewerCubit(
    initialPath: '',
    scanner: scanner,
    loader: ImageLoaderService(decoder: decoder, cache: _EmptyImageCache()),
    clipboard: ClipboardService(),
  );
}

File _writeImage(Directory directory, String name) {
  return File(p.join(directory.path, name))..writeAsBytesSync(const [1]);
}

ImageItem _item(String path) {
  return ImageItem(
    path: path,
    fileName: p.basename(path),
    extension: p.extension(path).replaceFirst('.', ''),
    fileSize: 1,
    modifiedAt: DateTime(2026),
  );
}

Future<void> _waitUntil(bool Function() condition) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('Timed out waiting for ViewerCubit state');
}

class _FixedSizeDecoder implements ImageDecoderService {
  @override
  Future<ui.Size> decodeSize(String path) async => const ui.Size(1, 1);

  @override
  Future<ui.Image> decode(String path) => Future.error('not needed');

  @override
  Future<ui.Image> decodeThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  }) => Future.error('not needed');
}

class _EmptyImageCache implements ImageCacheService {
  @override
  void clear() {}

  @override
  ui.Image? get(String path) => null;

  @override
  Future<void> preload(String path, ui.Image image) async {}

  @override
  int get size => 0;
}

class _ControlledScanner extends DirectoryScannerService {
  final Map<String, Completer<List<ImageItem>>> _requests = {};

  @override
  Future<List<ImageItem>> scan(
    String filePath, {
    SortOrder sort = SortOrder.name,
  }) {
    return (_requests[filePath] ??= Completer<List<ImageItem>>()).future;
  }

  bool hasRequest(String path) => _requests.containsKey(path);

  void complete(String path, List<ImageItem> images) {
    _requests[path]!.complete(images);
  }
}

class _FailingScanner extends DirectoryScannerService {
  _FailingScanner(Iterable<String> failingPaths)
    : _failingPaths = failingPaths.map(p.normalize).toSet();

  final Set<String> _failingPaths;

  @override
  Future<List<ImageItem>> scan(
    String filePath, {
    SortOrder sort = SortOrder.name,
  }) {
    final directoryPath = FileSystemEntity.isDirectorySync(filePath)
        ? filePath
        : p.dirname(filePath);
    if (_failingPaths.contains(p.normalize(directoryPath))) {
      return Future.error(FileSystemException('没有访问权限', directoryPath));
    }
    return super.scan(filePath, sort: sort);
  }
}

class _EmptyScanner extends DirectoryScannerService {
  @override
  Future<List<ImageItem>> scan(
    String filePath, {
    SortOrder sort = SortOrder.name,
  }) async => const [];
}

class _MappedScanner extends DirectoryScannerService {
  _MappedScanner(this.results);

  final Map<String, List<ImageItem>> results;

  @override
  Future<List<ImageItem>> scan(
    String filePath, {
    SortOrder sort = SortOrder.name,
  }) async => List<ImageItem>.of(results[filePath] ?? const []);
}
