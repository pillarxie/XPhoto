import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xphoto/core/cache/image_cache_service.dart';
import 'package:xphoto/core/clipboard/clipboard_service.dart';
import 'package:xphoto/core/image_decoder/image_decoder_service.dart';
import 'package:xphoto/core/platform/trash_service.dart';
import 'package:xphoto/model/entities/image_item.dart';
import 'package:xphoto/model/enums/sort_order.dart';
import 'package:xphoto/pages/viewer/cubit.dart';
import 'package:xphoto/pages/viewer/state.dart';
import 'package:xphoto/service/directory_scanner_service.dart';
import 'package:xphoto/service/image_loader_service.dart';

void main() {
  test(
    'opening a file displays it before its directory scan completes',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'xphoto-immediate-file-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final selected = File(p.join(root.path, 'selected.png'))
        ..writeAsBytesSync(const [1]);
      final scanner = _ControlledScanner();
      final cubit = _createCubit(scanner: scanner);
      addTearDown(cubit.close);

      cubit.init(selected.path);
      await _waitUntil(() => scanner.hasRequest(selected.path));

      expect(cubit.state.isLoading, isFalse);
      expect(cubit.state.currentImage?.path, selected.path);
      scanner.complete(selected.path, [_item(selected.path)]);
    },
  );

  test(
    'background scan cannot restore its opened file after trashing',
    () async {
      final root = Directory.systemTemp.createTempSync('xphoto-open-trash-');
      addTearDown(() => root.deleteSync(recursive: true));
      final selected = File(p.join(root.path, 'selected.png'))
        ..writeAsBytesSync(const [1]);
      final sibling = File(p.join(root.path, 'sibling.png'))
        ..writeAsBytesSync(const [1]);
      final scanner = _ControlledScanner();
      final cubit = _createCubit(scanner: scanner);
      addTearDown(cubit.close);

      cubit.init(selected.path);
      await _waitUntil(() => scanner.hasRequest(selected.path));
      expect(await cubit.moveImageToTrash(selected.path), isTrue);

      scanner.complete(selected.path, [
        _item(selected.path),
        _item(sibling.path),
      ]);
      await _waitUntil(() => cubit.state.imageList.length == 1);

      expect(cubit.state.imageList.single.path, sibling.path);
      expect(cubit.state.currentImage?.path, sibling.path);
    },
  );

  test(
    'directory authorization rescan adds siblings and preserves the opened file',
    () async {
      final root = Directory.systemTemp.createTempSync(
        'xphoto-authorized-rescan-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final selected = File(p.join(root.path, 'b-selected.png'))
        ..writeAsBytesSync(const [1]);
      final sibling = File(p.join(root.path, 'a-sibling.png'))
        ..writeAsBytesSync(const [1]);
      final scanner = _ControlledScanner();
      final cubit = _createCubit(scanner: scanner);
      addTearDown(cubit.close);

      cubit.init(selected.path);
      await _waitUntil(() => scanner.requestCount(selected.path) == 1);
      scanner.complete(selected.path, const []);
      await _waitUntil(() => cubit.state.currentImage?.path == selected.path);

      final rescan = cubit.rescanOpenedFileDirectory(selected.path);
      await _waitUntil(() => scanner.requestCount(selected.path) == 2);
      scanner.complete(selected.path, [
        _item(sibling.path),
        _item(selected.path),
      ]);
      await rescan;

      expect(cubit.state.imageList.map((image) => image.path), [
        sibling.path,
        selected.path,
      ]);
      expect(cubit.state.currentImage?.path, selected.path);
    },
  );

  test(
    'directory authorization cancellation only annotates its current file',
    () {
      final cubit = _createCubit();
      addTearDown(cubit.close);
      cubit.seedForTest(
        ViewerState(
          imageList: [_item('/current.png')],
          currentIndex: 0,
          isLoading: false,
        ),
      );

      cubit.showDirectoryAuthorizationCancelled('/stale.png');
      expect(cubit.state.feedbackMessage, isNull);

      cubit.showDirectoryAuthorizationCancelled('/current.png');
      expect(cubit.state.feedbackMessage, '未授权图片所在文件夹，仅显示当前图片');
    },
  );

  test(
    'a stale directory authorization rescan cannot replace a newer file',
    () async {
      final root = Directory.systemTemp.createTempSync('xphoto-stale-auth-');
      addTearDown(() => root.deleteSync(recursive: true));
      final selected = File(p.join(root.path, 'selected.png'))
        ..writeAsBytesSync(const [1]);
      final latest = File(p.join(root.path, 'latest.png'))
        ..writeAsBytesSync(const [1]);
      final scanner = _ControlledScanner();
      final cubit = _createCubit(scanner: scanner);
      addTearDown(cubit.close);

      cubit.init(selected.path);
      await _waitUntil(() => scanner.requestCount(selected.path) == 1);
      scanner.complete(selected.path, const []);
      await _waitUntil(() => cubit.state.currentImage?.path == selected.path);

      final staleRescan = cubit.rescanOpenedFileDirectory(selected.path);
      await _waitUntil(() => scanner.requestCount(selected.path) == 2);
      cubit.init(latest.path);
      await _waitUntil(() => scanner.requestCount(latest.path) == 1);
      scanner.complete(latest.path, [_item(latest.path)]);
      await _waitUntil(() => cubit.state.currentImage?.path == latest.path);
      scanner.complete(selected.path, [_item(selected.path)]);
      await staleRescan;

      expect(cubit.state.currentImage?.path, latest.path);
      expect(cubit.state.imageList.map((image) => image.path), [latest.path]);
    },
  );

  test('a stale init result cannot overwrite the latest directory', () async {
    final root = Directory.systemTemp.createTempSync('xphoto-generation-');
    addTearDown(() => root.deleteSync(recursive: true));
    final firstDirectory = Directory(p.join(root.path, 'first'))..createSync();
    final secondDirectory = Directory(p.join(root.path, 'second'))
      ..createSync();
    final scanner = _ControlledScanner();
    final cubit = _createCubit(scanner: scanner);
    addTearDown(cubit.close);

    cubit.init(firstDirectory.path);
    await _waitUntil(() => scanner.hasRequest(firstDirectory.path));
    cubit.init(secondDirectory.path);
    await _waitUntil(() => scanner.hasRequest(secondDirectory.path));

    scanner.complete(secondDirectory.path, [
      _item(p.join(secondDirectory.path, 'second.png')),
    ]);
    await _waitUntil(() => !cubit.state.isLoading);
    scanner.complete(firstDirectory.path, [
      _item(p.join(firstDirectory.path, 'first.png')),
    ]);
    await Future<void>.delayed(Duration.zero);

    expect(cubit.state.currentImage?.fileName, 'second.png');
  });

  test(
    'sorting keeps the current image and reloads in descending order',
    () async {
      final scanner = _FixedScanner();
      final cubit = _createCubit(scanner: scanner);
      addTearDown(cubit.close);
      final images = [_item('/a.png'), _item('/b.png'), _item('/c.png')];
      scanner.images = images;
      cubit.seedForTest(
        ViewerState(imageList: images, currentIndex: 1, isLoading: false),
      );

      await cubit.setSortOrder(SortOrder.name, ascending: false);

      expect(cubit.state.imageList.map((image) => image.fileName), [
        'c.png',
        'b.png',
        'a.png',
      ]);
      expect(cubit.state.currentImage?.fileName, 'b.png');
      expect(cubit.state.sortAscending, isFalse);
    },
  );

  test('navigation does not cancel an in-flight sort scan', () async {
    final scanner = _ControlledScanner();
    final cubit = _createCubit(scanner: scanner);
    addTearDown(cubit.close);
    final images = [_item('/a.png'), _item('/b.png'), _item('/c.png')];
    cubit.seedForTest(
      ViewerState(imageList: images, currentIndex: 0, isLoading: false),
    );

    final sorting = cubit.setSortOrder(SortOrder.date);
    await _waitUntil(() => scanner.hasRequest('/a.png'));
    cubit.goNext();
    scanner.complete('/a.png', images);
    await sorting;

    expect(cubit.state.sortOrder, SortOrder.date);
    expect(cubit.state.imageList.map((image) => image.fileName), [
      'c.png',
      'b.png',
      'a.png',
    ]);
    expect(cubit.state.currentImage?.fileName, 'b.png');
  });

  test(
    'moving the current image to trash selects its next neighbour',
    () async {
      final trash = _FakeTrashService(result: true);
      final cubit = _createCubit(trash: trash);
      addTearDown(cubit.close);
      final images = [_item('/a.png'), _item('/b.png'), _item('/c.png')];
      cubit.seedForTest(
        ViewerState(imageList: images, currentIndex: 1, isLoading: false),
      );

      expect(await cubit.moveCurrentImageToTrash(), isTrue);

      expect(trash.paths, ['/b.png']);
      expect(cubit.state.imageList.map((image) => image.fileName), [
        'a.png',
        'c.png',
      ]);
      expect(cubit.state.currentImage?.fileName, 'c.png');
    },
  );

  test(
    'trash failure preserves the list and exposes a readable error',
    () async {
      final trash = _FakeTrashService(result: false);
      final cubit = _createCubit(trash: trash);
      addTearDown(cubit.close);
      final images = [_item('/a.png'), _item('/b.png')];
      cubit.seedForTest(
        ViewerState(imageList: images, currentIndex: 0, isLoading: false),
      );

      expect(await cubit.moveCurrentImageToTrash(), isFalse);

      expect(cubit.state.imageList, images);
      expect(cubit.state.errorMessage, contains('a.png'));
    },
  );

  test(
    'successful trash side effect removes its path after generation changes',
    () async {
      final trash = _ControlledTrashService();
      final cubit = _createCubit(trash: trash);
      addTearDown(cubit.close);
      final images = [_item('/a.png'), _item('/b.png'), _item('/c.png')];
      cubit.seedForTest(
        ViewerState(imageList: images, currentIndex: 0, isLoading: false),
      );

      final deleting = cubit.moveCurrentImageToTrash();
      cubit.goTo(2);
      trash.complete(true);

      expect(await deleting, isTrue);
      expect(cubit.state.imageList.map((image) => image.fileName), [
        'b.png',
        'c.png',
      ]);
      expect(cubit.state.currentImage?.fileName, 'c.png');
    },
  );

  test('an old scan cannot resurrect a successfully trashed image', () async {
    final scanner = _ControlledScanner();
    final cubit = _createCubit(scanner: scanner);
    addTearDown(cubit.close);
    final images = [_item('/a.png'), _item('/b.png')];
    cubit.seedForTest(
      ViewerState(imageList: images, currentIndex: 0, isLoading: false),
    );

    final sorting = cubit.setSortOrder(SortOrder.date);
    await _waitUntil(() => scanner.hasRequest('/a.png'));
    expect(await cubit.moveCurrentImageToTrash(), isTrue);
    scanner.complete('/a.png', images);
    await sorting;

    expect(cubit.state.imageList.map((image) => image.fileName), ['b.png']);
  });

  test('a later scan can show a file restored from the trash', () async {
    final scanner = _FixedScanner();
    final cubit = _createCubit(scanner: scanner);
    addTearDown(cubit.close);
    final images = [_item('/a.png'), _item('/b.png')];
    scanner.images = images;
    cubit.seedForTest(
      ViewerState(imageList: images, currentIndex: 0, isLoading: false),
    );

    expect(await cubit.moveCurrentImageToTrash(), isTrue);
    await cubit.setSortOrder(SortOrder.date);

    expect(cubit.state.imageList.map((image) => image.fileName), [
      'b.png',
      'a.png',
    ]);
  });

  test('thumbnail state retains only the latest requested window', () async {
    final cubit = _createCubit();
    addTearDown(cubit.close);
    final images = List.generate(30, (index) => _item('/$index.png'));
    cubit.seedForTest(
      ViewerState(imageList: images, currentIndex: 0, isLoading: false),
    );

    cubit.loadThumbnailsInRange(0, 4);
    await _waitUntil(() => cubit.state.thumbnails.length == 5);
    cubit.loadThumbnailsInRange(20, 24);
    await _waitUntil(() => cubit.state.thumbnails.length == 5);

    expect(cubit.state.thumbnails.keys, unorderedEquals([20, 21, 22, 23, 24]));
  });

  test('error truncation is rune-safe and bounded', () {
    final message = safeErrorText(List.filled(120, '😀').join());

    expect(message.runes.length, 101);
    expect(message, endsWith('…'));
  });
}

ImageItem _item(String path) => ImageItem(
  path: path,
  fileName: p.basename(path),
  extension: 'png',
  fileSize: 1,
  modifiedAt: DateTime(2026),
);

_TestViewerCubit _createCubit({
  DirectoryScannerService? scanner,
  TrashService? trash,
}) => _TestViewerCubit(
  scanner: scanner ?? _FixedScanner(),
  trash: trash ?? _FakeTrashService(result: true),
);

Future<void> _waitUntil(bool Function() condition) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('Timed out waiting for condition');
}

class _TestViewerCubit extends ViewerCubit {
  _TestViewerCubit({required super.scanner, required TrashService trash})
    : super(
        initialPath: '',
        loader: ImageLoaderService(
          decoder: _FixedDecoder(),
          cache: _EmptyCache(),
        ),
        clipboard: ClipboardService(),
        trash: trash,
      );

  void seedForTest(ViewerState state) => emit(state);
}

class _ControlledScanner extends DirectoryScannerService {
  final _requests = <String, List<Completer<List<ImageItem>>>>{};

  bool hasRequest(String path) => requestCount(path) > 0;

  int requestCount(String path) => _requests[path]?.length ?? 0;

  void complete(String path, List<ImageItem> images) {
    _requests[path]!
        .firstWhere((request) => !request.isCompleted)
        .complete(images);
  }

  @override
  Future<List<ImageItem>> scan(
    String filePath, {
    SortOrder sort = SortOrder.name,
  }) {
    final request = Completer<List<ImageItem>>();
    (_requests[filePath] ??= []).add(request);
    return request.future;
  }
}

class _FixedScanner extends DirectoryScannerService {
  List<ImageItem> images = const [];

  @override
  Future<List<ImageItem>> scan(
    String filePath, {
    SortOrder sort = SortOrder.name,
  }) async => List<ImageItem>.of(images);
}

class _FakeTrashService extends TrashService {
  _FakeTrashService({required this.result});

  final bool result;
  final paths = <String>[];

  @override
  Future<bool> moveToTrash(String path) async {
    paths.add(path);
    return result;
  }
}

class _ControlledTrashService extends TrashService {
  final _result = Completer<bool>();

  void complete(bool value) => _result.complete(value);

  @override
  Future<bool> moveToTrash(String path) => _result.future;
}

class _FixedDecoder implements ImageDecoderService {
  @override
  Future<ui.Image> decode(String path) => Future.error('not needed');

  @override
  Future<ui.Size> decodeSize(String path) async => const ui.Size(1, 1);

  @override
  Future<ui.Image> decodeThumbnail(
    String path, {
    int maxWidth = 256,
    int maxHeight = 256,
  }) => _createImage();
}

Future<ui.Image> _createImage() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(1, 1);
  } finally {
    picture.dispose();
  }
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
