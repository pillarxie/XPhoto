import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import '../../model/entities/image_item.dart';
import '../../model/enums/view_mode.dart' as domain;
import '../../model/enums/sort_order.dart';
import '../../model/value_objects/image_transform.dart';
import '../../core/clipboard/clipboard_service.dart';
import '../../core/platform/trash_service.dart';
import '../../core/platform/file_open_channel.dart';
import '../../core/utils/file_utils.dart';
import '../../service/directory_scanner_service.dart';
import '../../service/image_loader_service.dart';
import 'state.dart';

/// Viewer 页面 Cubit
class ViewerCubit extends Cubit<ViewerState> {
  final DirectoryScannerService _scanner;
  final ImageLoaderService _loader;
  final ClipboardService _clipboard;
  final TrashService _trash;

  // 画布尺寸用于缩放焦点、边界约束和工具栏有效比例。
  Size? _canvasSize;
  int _requestGeneration = 0;
  int _scanGeneration = 0;
  int _scanSequence = 0;
  final Set<int> _activeScans = {};
  int? _visibleThumbnailFirst;
  int? _visibleThumbnailLast;
  final Set<String> _loadingThumbnails = {};
  final Map<String, int> _trashScanGuards = {};
  bool _usesMergedDirectories = false;
  List<String> _directoryPaths = const [];
  final Future<void> Function(String directory, String image)?
  _rememberPosition;
  bool _editingSessionActive = false;
  String? _pendingExternalPath;
  OpenSelection? pendingExternalSelection;

  ViewerCubit({
    required String initialPath,
    required DirectoryScannerService scanner,
    required ImageLoaderService loader,
    required ClipboardService clipboard,
    TrashService? trash,
    Future<void> Function(String directory, String image)? rememberPosition,
  }) : _scanner = scanner,
       _loader = loader,
       _clipboard = clipboard,
       _trash = trash ?? TrashService(),
       _rememberPosition = rememberPosition,
       super(const ViewerState()) {
    _init(initialPath);
  }

  // ── 公开的初始化 ──

  void init(String filePath) {
    _init(filePath);
  }

  /// 编辑期间只记录外部打开请求，避免源图在用户不知情时被切换。
  void handleExternalOpen(String filePath) {
    if (_editingSessionActive) {
      _pendingExternalPath = filePath;
      pendingExternalSelection = null;
      return;
    }
    _init(filePath);
  }

  Future<void> openSelection(
    OpenSelection selection, {
    bool external = false,
  }) async {
    if (external && _editingSessionActive) {
      _pendingExternalPath = selection.anchorPath ?? selection.paths.first;
      pendingExternalSelection = selection;
      return;
    }
    switch (selection.kind) {
      case OpenSelectionKind.directories:
        await openDirectories(selection.paths);
      case OpenSelectionKind.images:
        if (selection.paths.length == 1) {
          await _init(selection.paths.single);
          return;
        }
        final generation = ++_scanGeneration;
        _requestGeneration++;
        _usesMergedDirectories = true;
        emit(
          state.copyWith(
            isLoading: true,
            clearError: true,
            openingPath: selection.anchorPath,
          ),
        );
        final images = <ImageItem>[];
        var unreadable = 0;
        for (final path in selection.paths) {
          try {
            images.add(await _imageItemFromPath(path));
          } catch (_) {
            unreadable++;
          }
          if (!_isCurrentScan(generation)) return;
        }
        if (images.isEmpty) {
          _emitOpenFailure('无法打开所选图片');
          return;
        }
        _directoryPaths = const [];
        _applyOpenedImages(
          images,
          preferredPath: selection.anchorPath,
          errorMessage: unreadable == 0 ? null : '有 $unreadable 张图片无法打开',
        );
        showFeedback('已打开 ${images.length} 张所选图片');
    }
  }

  void beginEditingSession() {
    _editingSessionActive = true;
    pendingExternalSelection = null;
  }

  /// 结束编辑并交还等待中的外部路径，由页面明确询问用户是否打开。
  String? finishEditingSession() {
    _editingSessionActive = false;
    final pending = _pendingExternalPath;
    _pendingExternalPath = null;
    return pending;
  }

  @visibleForTesting
  bool get isEditingSessionActive => _editingSessionActive;

  @visibleForTesting
  String? get pendingExternalPath => _pendingExternalPath;

  /// 编辑成功后清理旧缓存并将新生成的图片作为当前图片打开。
  Future<void> openEditedImage(String filePath) async {
    _loader.clear();
    await _init(filePath);
  }

  /// 原生父目录授权完成后补扫当前单图目录。
  /// 路径不再是当前图片时忽略，防止旧授权回调覆盖更新的打开请求。
  Future<void> rescanOpenedFileDirectory(String filePath) async {
    final currentImage = state.currentImage;
    if (currentImage == null || !_samePath(currentImage.path, filePath)) return;
    final scanGeneration = ++_scanGeneration;
    await _scanOpenedFileDirectory(filePath, scanGeneration, currentImage);
  }

  void showDirectoryAuthorizationCancelled(String filePath) {
    final currentPath = state.currentImage?.path;
    if (currentPath == null || !_samePath(currentPath, filePath)) return;
    showFeedback('未授权图片所在文件夹，仅显示当前图片');
  }

  /// 扫描所选图片的共同父目录，并定位原生结果中第一张有效图片。
  Future<void> openImagesFromSameDirectory(
    List<String> selectedPaths, {
    required String anchorPath,
  }) async {
    final normalizedPaths = _uniqueNormalizedPaths(selectedPaths);
    if (normalizedPaths.isEmpty) return;

    final selectionGeneration = ++_scanGeneration;
    _requestGeneration++;
    _usesMergedDirectories = false;
    emit(state.copyWith(isLoading: true, clearError: true));

    final anchorIndex = normalizedPaths.indexWhere(
      (path) => _samePath(path, anchorPath),
    );
    if (anchorIndex < 0) {
      _emitOpenFailure('所选图片已不存在');
      return;
    }
    final orderedPaths = <String>[
      normalizedPaths[anchorIndex],
      ...normalizedPaths.where(
        (path) => !_samePath(path, normalizedPaths[anchorIndex]),
      ),
    ];

    final parentPath = p.dirname(orderedPaths.first);
    final parentKey = _pathKey(parentPath);
    if (orderedPaths.any((path) => _pathKey(p.dirname(path)) != parentKey)) {
      _emitOpenFailure('请选择同一文件夹中的图片');
      return;
    }

    final scanId = _beginScan();
    try {
      final images = List<ImageItem>.of(
        await _scanner.scan(orderedPaths.first, sort: state.sortOrder),
      );
      if (!_isCurrentScan(selectionGeneration)) return;
      _filterTrashProtectedResults(images, scanId);

      final preferredPath = _firstSelectedPathInImages(orderedPaths, images);
      if (preferredPath == null) {
        await _emitSelectedImagesUnavailableFailure(
          orderedPaths,
          selectionGeneration,
        );
        return;
      }
      _directoryPaths = [parentPath];
      _applyOpenedImages(images, preferredPath: preferredPath);
    } catch (_) {
      if (!_isCurrentScan(selectionGeneration)) return;
      _emitOpenFailure('无法读取所选文件夹，请检查文件夹权限');
    } finally {
      _finishScan(scanId);
    }
  }

  /// 合并多个文件夹第一层的图片，并进行一次全局排序。
  Future<void> refreshDirectory() async {
    if (state.isLoading) return;
    if (_directoryPaths.isEmpty) {
      showFeedback('请先打开文件夹或选择「浏览所在文件夹」');
      return;
    }
    await openDirectories(
      _directoryPaths,
      preferredPath: state.currentImage?.path,
      refreshing: true,
    );
  }

  Future<void> openDirectories(
    List<String> directoryPaths, {
    String? preferredPath,
    bool refreshing = false,
  }) async {
    final normalizedPaths = _uniqueNormalizedPaths(directoryPaths);
    if (normalizedPaths.isEmpty) return;

    final selectionGeneration = ++_scanGeneration;
    _requestGeneration++;
    _usesMergedDirectories = normalizedPaths.length > 1;
    emit(
      state.copyWith(
        isLoading: true,
        clearError: true,
        openingPath: normalizedPaths.first,
      ),
    );

    final images = <ImageItem>[];
    final scanId = _beginScan();
    var failedCount = 0;
    try {
      for (final path in normalizedPaths) {
        emit(state.copyWith(openingPath: path));
        try {
          final type = await FileSystemEntity.type(path, followLinks: true);
          if (!_isCurrentScan(selectionGeneration)) return;
          if (type != FileSystemEntityType.directory) {
            failedCount++;
            continue;
          }
          images.addAll(await _scanner.scan(path, sort: state.sortOrder));
          if (!_isCurrentScan(selectionGeneration)) return;
        } catch (_) {
          if (!_isCurrentScan(selectionGeneration)) return;
          failedCount++;
        }
      }

      _filterTrashProtectedResults(images, scanId);
    } finally {
      _finishScan(scanId);
    }
    if (images.isEmpty) {
      if (refreshing && failedCount == 0) {
        emit(
          state.copyWith(
            imageList: [],
            currentIndex: -1,
            isLoading: false,
            errorMessage: '文件夹里已没有可浏览的图片',
            clearImageSize: true,
            clearThumbnails: true,
          ),
        );
        return;
      }
      _emitOpenFailure(
        failedCount == normalizedPaths.length
            ? '无法打开所选文件夹：没有访问权限'
            : failedCount > 0
            ? '有 $failedCount 个文件夹无法打开，无法确认其中是否包含图片；其余文件夹中没有支持的图片'
            : '所选文件夹中没有支持的图片',
      );
      return;
    }

    _directoryPaths = normalizedPaths;
    _applyOpenedImages(
      images,
      preferredPath: preferredPath,
      refreshing: refreshing,
      errorMessage: failedCount == 0 ? null : '有 $failedCount 个文件夹无法打开，已加载其余图片',
    );
  }

  // ── 内部初始化 ──

  Future<void> _init(String filePath) async {
    final scanGeneration = ++_scanGeneration;
    _requestGeneration++;
    _usesMergedDirectories = false;
    // 空路径 → 直接完成，不显示 loading
    if (filePath.isEmpty) {
      emit(state.copyWith(isLoading: false));
      return;
    }

    emit(
      state.copyWith(isLoading: true, clearError: true, openingPath: filePath),
    );

    try {
      final entityType = await FileSystemEntity.type(
        filePath,
        followLinks: true,
      );
      if (!_isCurrentScan(scanGeneration)) return;
      if (entityType == FileSystemEntityType.notFound) {
        throw FileSystemException('文件不存在', filePath);
      }

      if (entityType == FileSystemEntityType.directory) {
        await _openDirectory(filePath, scanGeneration);
        return;
      }

      await _openFileThenScan(filePath, scanGeneration);
    } catch (e) {
      if (!_isCurrentScan(scanGeneration)) return;
      final isDirectory =
          await FileSystemEntity.type(filePath, followLinks: true) ==
          FileSystemEntityType.directory;
      if (!_isCurrentScan(scanGeneration)) return;
      emit(
        state.copyWith(
          isLoading: false,
          errorMessage: _describeOpenError(
            isDirectory ? '无法打开文件夹' : '无法打开图片',
            filePath,
            e,
          ),
        ),
      );
    }
  }

  Future<void> _openDirectory(String path, int scanGeneration) async {
    final scanId = _beginScan();
    late final List<ImageItem> images;
    try {
      images = List<ImageItem>.of(
        await _scanner.scan(path, sort: state.sortOrder),
      );
      if (!_isCurrentScan(scanGeneration)) return;
      _filterTrashProtectedResults(images, scanId);
    } finally {
      _finishScan(scanId);
    }
    _applySortDirection(images, state.sortOrder, state.sortAscending);
    if (images.isEmpty) {
      emit(state.copyWith(isLoading: false, errorMessage: '文件夹中没有支持的图片'));
      return;
    }

    _directoryPaths = [path];
    emit(
      state.copyWith(
        imageList: images,
        currentIndex: 0,
        isLoading: false,
        transform: ImageTransform.identity,
        viewMode: domain.ViewMode.fitWindow,
        clearImageSize: true,
        clearThumbnails: true,
      ),
    );
    _refreshCurrentResources(++_requestGeneration);
  }

  Future<void> _openFileThenScan(String path, int scanGeneration) async {
    final openedImage = await _imageItemFromPath(path);
    if (!_isCurrentScan(scanGeneration)) return;

    _directoryPaths = const [];
    emit(
      state.copyWith(
        imageList: [openedImage],
        currentIndex: 0,
        isLoading: false,
        transform: ImageTransform.identity,
        viewMode: domain.ViewMode.fitWindow,
        clearImageSize: true,
        clearThumbnails: true,
      ),
    );
    _refreshCurrentResources(++_requestGeneration);

    // 明确打开的文件先显示；同目录扫描只负责随后补齐浏览列表。
    await _scanOpenedFileDirectory(path, scanGeneration, openedImage);
  }

  Future<void> _scanOpenedFileDirectory(
    String path,
    int scanGeneration,
    ImageItem openedImage,
  ) async {
    final scanId = _beginScan();
    try {
      final images = List<ImageItem>.of(
        await _scanner.scan(path, sort: state.sortOrder),
      );
      if (!_isCurrentScan(scanGeneration)) return;
      _filterTrashProtectedResults(images, scanId);
      final folderReadable = images.any((image) => _samePath(image.path, path));
      images.removeWhere((image) => _samePath(image.path, path));
      if (!_isTrashProtected(path, scanId)) images.add(openedImage);
      _applySortDirection(images, state.sortOrder, state.sortAscending);
      if (images.isEmpty) return;

      final currentPath = state.currentImage?.path;
      final preservedIndex = currentPath == null
          ? -1
          : images.indexWhere((image) => _samePath(image.path, currentPath));
      final openedIndex = images.indexWhere(
        (image) => _samePath(image.path, path),
      );
      final index = preservedIndex >= 0
          ? preservedIndex
          : openedIndex >= 0
          ? openedIndex
          : 0;

      if (folderReadable) _directoryPaths = [p.dirname(path)];
      emit(
        state.copyWith(
          imageList: images,
          currentIndex: index,
          clearThumbnails: true,
        ),
      );
      _refreshCurrentResources(++_requestGeneration);
    } catch (_) {
      // macOS sandbox 可能只授权所选文件，不授权枚举父目录；单图已可正常查看。
    } finally {
      _finishScan(scanId);
    }
  }

  bool _isCurrentRequest(int generation) =>
      !isClosed && generation == _requestGeneration;

  bool _isCurrentScan(int generation) =>
      !isClosed && generation == _scanGeneration;

  int _beginScan() {
    final scanId = ++_scanSequence;
    _activeScans.add(scanId);
    return scanId;
  }

  void _finishScan(int scanId) {
    _activeScans.remove(scanId);
    _trashScanGuards.removeWhere(
      (_, protectedThrough) =>
          !_activeScans.any((activeId) => activeId <= protectedThrough),
    );
  }

  void _filterTrashProtectedResults(List<ImageItem> images, int scanId) {
    images.removeWhere((image) {
      return _isTrashProtected(image.path, scanId);
    });
  }

  bool _isTrashProtected(String path, int scanId) {
    final protectedThrough = _trashScanGuards[_pathKey(path)];
    return protectedThrough != null && scanId <= protectedThrough;
  }

  bool _samePath(String firstPath, String secondPath) =>
      _pathKey(firstPath) == _pathKey(secondPath);

  String _pathKey(String path) => p.normalize(p.absolute(path));

  Future<ImageItem> _imageItemFromPath(String filePath) async {
    final stat = await File(filePath).stat();
    if (stat.type == FileSystemEntityType.notFound) {
      throw FileSystemException('文件不存在', filePath);
    }
    return ImageItem(
      path: filePath,
      fileName: p.basename(filePath),
      extension: p.extension(filePath).replaceFirst('.', ''),
      fileSize: stat.size,
      modifiedAt: stat.modified,
    );
  }

  Future<void> _emitSelectedImagesUnavailableFailure(
    Iterable<String> selectedPaths,
    int selectionGeneration,
  ) async {
    var failedToCheckSelection = false;
    for (final path in selectedPaths) {
      if (!FileUtils.isSupportedImage(path)) continue;
      try {
        final type = await FileSystemEntity.type(path, followLinks: true);
        if (!_isCurrentScan(selectionGeneration)) return;
        if (type == FileSystemEntityType.file) {
          _emitOpenFailure('无法读取所选文件夹，请检查文件夹权限');
          return;
        }
      } catch (_) {
        if (!_isCurrentScan(selectionGeneration)) return;
        failedToCheckSelection = true;
      }
    }
    _emitOpenFailure(
      failedToCheckSelection ? '无法读取所选文件夹，请检查文件夹权限' : '所选图片已不存在',
    );
  }

  List<String> _uniqueNormalizedPaths(Iterable<String> paths) {
    final result = <String>[];
    final seen = <String>{};
    for (final path in paths) {
      if (path.isEmpty) continue;
      final normalized = _pathKey(path);
      if (seen.add(normalized)) result.add(normalized);
    }
    return result;
  }

  String? _firstSelectedPathInImages(
    Iterable<String> selectedPaths,
    Iterable<ImageItem> images,
  ) {
    final imagePaths = images.map((image) => _pathKey(image.path)).toSet();
    for (final path in selectedPaths) {
      if (imagePaths.contains(_pathKey(path))) return path;
    }
    return null;
  }

  void _applyOpenedImages(
    Iterable<ImageItem> sourceImages, {
    String? preferredPath,
    String? errorMessage,
    bool refreshing = false,
  }) {
    final images = <ImageItem>[];
    final seenPaths = <String>{};
    for (final image in sourceImages) {
      if (seenPaths.add(_pathKey(image.path))) images.add(image);
    }
    _sortImages(images, state.sortOrder);
    _applySortDirection(images, state.sortOrder, state.sortAscending);
    final preferredIndex = preferredPath == null
        ? -1
        : images.indexWhere((image) => _samePath(image.path, preferredPath));

    final keepTransform =
        refreshing &&
        preferredIndex >= 0 &&
        state.currentImage?.path == preferredPath;
    final fallbackIndex = refreshing
        ? state.currentIndex.clamp(0, images.length - 1)
        : 0;
    emit(
      state.copyWith(
        imageList: images,
        currentIndex: preferredIndex >= 0 ? preferredIndex : fallbackIndex,
        isLoading: false,
        errorMessage: errorMessage,
        clearError: errorMessage == null,
        transform: keepTransform ? state.transform : ImageTransform.identity,
        viewMode: keepTransform ? state.viewMode : domain.ViewMode.fitWindow,
        clearImageSize: true,
        clearThumbnails: true,
      ),
    );
    _refreshCurrentResources(++_requestGeneration);
  }

  void _emitOpenFailure(String message) {
    emit(state.copyWith(isLoading: false, errorMessage: message));
  }

  // ── 浏览 ──

  void goNext() {
    if (!state.canGoNext) return;
    _goTo(state.currentIndex + 1);
  }

  void goPrevious() {
    if (!state.canGoPrevious) return;
    _goTo(state.currentIndex - 1);
  }

  void goFirst() {
    if (state.totalCount > 0) _goTo(0);
  }

  void goLast() {
    if (state.totalCount > 0) _goTo(state.totalCount - 1);
  }

  void goTo(int index) {
    if (index >= 0 && index < state.totalCount) _goTo(index);
  }

  void _goTo(int index) {
    if (index == state.currentIndex) return;
    final generation = ++_requestGeneration;
    emit(
      state.copyWith(
        currentIndex: index,
        transform: ImageTransform.identity,
        clearImageSize: true,
      ),
    );
    _refreshCurrentResources(generation);
  }

  // ── 缩放 ──

  void zoomIn() => _zoomBy(1.1);
  void zoomOut() => _zoomBy(1.0 / 1.1);

  void _zoomBy(double factor) {
    final newScale = (state.transform.scale * factor).clamp(
      ImageTransform.minScale,
      ImageTransform.maxScale,
    );
    zoomTo(newScale.toDouble());
  }

  void zoomTo(double scale) {
    final focalPoint = _zoomFocalPoint;
    if (focalPoint == null) return;

    _applyTransform(state.transform.scaleAround(focalPoint, scale));
  }

  /// 围绕画布局部坐标 [focalPoint] 缩放，用于滚轮和触控板手势。
  void zoomAt({required Offset focalPoint, required double factor}) {
    if (!factor.isFinite || factor <= 0) return;

    _applyTransform(
      state.transform.scaleAround(focalPoint, state.transform.scale * factor),
    );
  }

  /// Toggles double-click zoom around the point where the click occurred.
  void toggleDoubleTapZoomAt(Offset focalPoint) {
    final targetScale = (state.transform.scale - 1.0).abs() < 0.001 ? 2.0 : 1.0;
    _applyTransform(state.transform.scaleAround(focalPoint, targetScale));
  }

  /// 更新图片画布尺寸，供缩放焦点和有效比例展示使用。
  void updateCanvasSize(Size size) {
    if (_canvasSize == size) return;
    _canvasSize = size;
    emit(state.copyWith(canvasSize: size));
  }

  /// Re-applies the boundary after an asynchronous layout change.
  void reconstrainTransform() => _applyTransform(state.transform);

  Offset? get _zoomFocalPoint {
    final canvasSize = _canvasSize;
    if (canvasSize == null || canvasSize.isEmpty) return null;
    return canvasSize.center(Offset.zero);
  }

  void zoomFit() {
    _applyTransform(
      state.transform.copyWith(scale: 1, offset: Offset.zero),
      viewMode: domain.ViewMode.fitWindow,
    );
  }

  void zoomOriginal() {
    _applyTransform(
      state.transform.copyWith(scale: 1, offset: Offset.zero),
      viewMode: domain.ViewMode.originalSize,
    );
  }

  void zoomToPreset(double scale) {
    _applyTransform(
      state.transform.copyWith(offset: Offset.zero).withScale(scale),
      viewMode: domain.ViewMode.originalSize,
    );
  }

  // ── 旋转 ──

  void rotateClockwise() {
    _applyTransform(state.transform.withRotationDelta(90));
  }

  void rotateCounterClockwise() {
    _applyTransform(state.transform.withRotationDelta(-90));
  }

  // ── 平移 ──

  void panTo(Offset offset) {
    _applyTransform(state.transform.copyWith(offset: offset));
  }

  void panBy(Offset delta) {
    if (delta == Offset.zero) return;
    panTo(state.transform.offset + delta);
  }

  // ── 视图模式 ──

  void setFullScreen(bool value) {
    if (state.isFullScreen == value) return;
    emit(state.copyWith(isFullScreen: value));
  }

  // ── 胶片条 ──

  void toggleFilmstrip() {
    final visible = !state.filmstripVisible;
    if (!visible) {
      _visibleThumbnailFirst = null;
      _visibleThumbnailLast = null;
    }
    emit(state.copyWith(filmstripVisible: visible, clearThumbnails: !visible));
  }

  // ── 排序 ──

  Future<void> setSortOrder(SortOrder order, {bool? ascending}) async {
    final nextAscending = ascending ?? state.sortAscending;
    if (state.isLoading ||
        (state.sortOrder == order && state.sortAscending == nextAscending)) {
      return;
    }
    final initialPath = state.currentImage?.path;
    final scanGeneration = ++_scanGeneration;
    emit(
      state.copyWith(
        sortOrder: order,
        sortAscending: nextAscending,
        clearThumbnails: true,
        clearError: true,
      ),
    );

    if (_usesMergedDirectories) {
      final images = List<ImageItem>.of(state.imageList);
      _sortImages(images, order);
      _applySortDirection(images, order, nextAscending);
      final index = images.indexWhere(
        (image) => initialPath != null && _samePath(image.path, initialPath),
      );
      emit(
        state.copyWith(
          imageList: images,
          currentIndex: index < 0 ? state.currentIndex : index,
        ),
      );
      _refreshCurrentResources(++_requestGeneration);
      return;
    }

    if (initialPath != null) {
      final scanId = _beginScan();
      try {
        final images = await _scanner.scan(initialPath, sort: order);
        if (!_isCurrentScan(scanGeneration)) return;
        _filterTrashProtectedResults(images, scanId);
        _applySortDirection(images, order, nextAscending);
        final currentPath = state.currentImage?.path;
        final index = images.indexWhere(
          (image) => currentPath != null && _samePath(image.path, currentPath),
        );
        if (images.isEmpty || index < 0) {
          emit(
            state.copyWith(isLoading: false, errorMessage: '排序后找不到当前图片，已保留原列表'),
          );
          return;
        }
        emit(state.copyWith(imageList: images, currentIndex: index));
        _refreshCurrentResources(++_requestGeneration);
      } catch (error) {
        if (!_isCurrentScan(scanGeneration)) return;
        emit(state.copyWith(errorMessage: '无法重新排序：${safeErrorText(error)}'));
      } finally {
        _finishScan(scanId);
      }
    }
  }

  Future<bool> moveCurrentImageToTrash() async {
    final path = state.currentImage?.path;
    if (path == null) return false;
    return moveImageToTrash(path);
  }

  Future<bool> moveImageToTrash(String path) async {
    final targetIndex = state.imageList.indexWhere(
      (item) => _samePath(item.path, path),
    );
    if (targetIndex < 0) return false;
    final image = state.imageList[targetIndex];
    final generationAtStart = _requestGeneration;
    final deletedPathKey = _pathKey(path);

    final moved = await _trash.moveToTrash(path);
    if (isClosed) return moved;
    if (!moved) {
      if (state.imageList.any(
        (item) => _pathKey(item.path) == deletedPathKey,
      )) {
        emit(state.copyWith(errorMessage: '无法将“${image.fileName}”移入废纸篓'));
      }
      return false;
    }

    if (_activeScans.isNotEmpty) {
      _trashScanGuards[deletedPathKey] = _activeScans.reduce(
        (first, second) => first > second ? first : second,
      );
    }
    final deletedIndex = state.imageList.indexWhere(
      (item) => _pathKey(item.path) == deletedPathKey,
    );
    if (deletedIndex < 0) return true;

    final currentPathKey = state.currentImage == null
        ? null
        : _pathKey(state.currentImage!.path);
    final updated = List<ImageItem>.of(state.imageList)..removeAt(deletedIndex);
    if (updated.isEmpty) {
      emit(
        state.copyWith(
          imageList: const [],
          currentIndex: -1,
          isLoading: false,
          clearError: true,
          clearImageSize: true,
          clearThumbnails: true,
          transform: ImageTransform.identity,
          feedbackMessage: '已移入废纸篓',
        ),
      );
      return true;
    }

    final deletedCurrentImage = currentPathKey == deletedPathKey;
    final preservedIndex = currentPathKey == null
        ? -1
        : updated.indexWhere((item) => _pathKey(item.path) == currentPathKey);
    final nextIndex = deletedCurrentImage || preservedIndex < 0
        ? deletedIndex.clamp(0, updated.length - 1)
        : preservedIndex;
    emit(
      state.copyWith(
        imageList: updated,
        currentIndex: nextIndex,
        transform: deletedCurrentImage ? ImageTransform.identity : null,
        viewMode: deletedCurrentImage ? domain.ViewMode.fitWindow : null,
        clearError: true,
        clearImageSize: deletedCurrentImage,
        clearThumbnails: true,
        feedbackMessage: '已移入废纸篓',
      ),
    );
    final generation = generationAtStart == _requestGeneration
        ? ++_requestGeneration
        : _requestGeneration;
    _refreshCurrentResources(generation);
    return true;
  }

  void showError(String message) {
    emit(state.copyWith(errorMessage: message));
  }

  void showFeedback(String message) {
    emit(state.copyWith(feedbackMessage: message));
  }

  void clearError() {
    if (state.errorMessage == null) return;
    emit(state.copyWith(clearError: true));
  }

  void clearFeedback() {
    if (state.feedbackMessage == null) return;
    emit(state.copyWith(clearFeedback: true));
  }

  // ── 复制 ──

  Future<void> copyToClipboard() async {
    final image = state.currentImage;
    if (image == null) return;
    try {
      await _clipboard.copyImage(image.path);
      if (!isClosed) emit(state.copyWith(feedbackMessage: '图片已复制'));
    } catch (error) {
      if (!isClosed) {
        emit(state.copyWith(errorMessage: '复制图片失败：${safeErrorText(error)}'));
      }
    }
  }

  Future<void> copyPathToClipboard() async {
    final image = state.currentImage;
    if (image == null) return;
    try {
      await _clipboard.copyText(File(image.path).absolute.path);
      if (!isClosed) emit(state.copyWith(feedbackMessage: '路径已复制'));
    } catch (error) {
      if (!isClosed) {
        emit(state.copyWith(errorMessage: '复制路径失败：${safeErrorText(error)}'));
      }
    }
  }

  Future<Image> loadMainImage(String path) => _loader.load(path);

  // ── 变换重置 ──

  void resetTransform() {
    _applyTransform(ImageTransform.identity);
  }

  void _applyTransform(ImageTransform candidate, {domain.ViewMode? viewMode}) {
    final effectiveViewMode = viewMode ?? state.viewMode;
    final transform = _constrainTransform(
      candidate,
      viewMode: effectiveViewMode,
    );
    if (transform == state.transform &&
        (viewMode == null || viewMode == state.viewMode)) {
      return;
    }
    emit(state.copyWith(transform: transform, viewMode: viewMode));
  }

  ImageTransform _constrainTransform(
    ImageTransform candidate, {
    Size? imageSize,
    domain.ViewMode? viewMode,
  }) {
    final canvasSize = _canvasSize;
    final effectiveImageSize = imageSize ?? state.imageSize;
    if (canvasSize == null ||
        effectiveImageSize == null ||
        canvasSize.isEmpty ||
        effectiveImageSize.isEmpty) {
      return candidate;
    }

    final offset = ImageTransform.constrainOffset(
      candidateOffset: candidate.offset,
      viewportSize: canvasSize,
      imageSize: effectiveImageSize,
      rotation: candidate.rotation,
      scale: candidate.scale,
      fitToViewport: (viewMode ?? state.viewMode) == domain.ViewMode.fitWindow,
    );
    return offset == candidate.offset
        ? candidate
        : candidate.copyWith(offset: offset);
  }

  // ── 预加载 ──

  void _refreshCurrentResources(int generation) {
    if (!_isCurrentRequest(generation)) return;
    _preloadAdjacent();
    _loadVisibleThumbnails();
    final path = state.currentImage?.path;
    if (path != null) {
      _loadImageSize(path, generation);
      final folder = p.dirname(path);
      if (_directoryPaths.any((directory) => _samePath(directory, folder))) {
        unawaited(
          _rememberPosition?.call(folder, path).catchError((Object _) {}),
        );
      }
    }
  }

  void _preloadAdjacent() {
    final list = state.imageList;
    final idx = state.currentIndex;
    if (list.isEmpty || idx < 0 || idx >= list.length) return;

    final toPreload = <int>[];
    if (idx > 0) toPreload.add(idx - 1);
    if (idx < list.length - 1) toPreload.add(idx + 1);

    for (final i in toPreload) {
      _loader.preload(list[i].path).catchError((_) {});
    }
  }

  // ── 缩略图加载 ──

  void _loadVisibleThumbnails() {
    final idx = state.currentIndex;
    if (state.imageList.isEmpty || idx < 0 || idx >= state.imageList.length) {
      return;
    }

    final first = _visibleThumbnailFirst ?? idx;
    final last = _visibleThumbnailLast ?? idx;
    loadThumbnailsInRange(first, last);
  }

  void loadThumbnailsInRange(int first, int last) {
    if (state.imageList.isEmpty) return;
    final safeFirst = first.clamp(0, state.imageList.length - 1);
    final safeLast = last.clamp(safeFirst, state.imageList.length - 1);
    _visibleThumbnailFirst = safeFirst;
    _visibleThumbnailLast = safeLast;
    final retained = <int, Uint8List?>{
      for (final entry in state.thumbnails.entries)
        if (entry.key >= safeFirst && entry.key <= safeLast)
          entry.key: entry.value,
    };
    if (retained.length != state.thumbnails.length) {
      emit(state.copyWith(thumbnails: retained));
    }
    for (var index = safeFirst; index <= safeLast; index++) {
      unawaited(loadThumbnail(index));
    }
  }

  Future<void> loadThumbnail(int index) async {
    if (index < 0 || index >= state.imageList.length) return;
    if (state.thumbnails.containsKey(index)) return;

    final generation = _requestGeneration;
    final path = state.imageList[index].path;
    final requestKey = '$generation:$path';
    if (!_loadingThumbnails.add(requestKey)) return;
    try {
      final thumb = await _loader.loadThumbnail(path);
      ByteData? byteData;
      try {
        byteData = await thumb.toByteData(format: ImageByteFormat.png);
      } finally {
        thumb.dispose();
      }

      if (!_isCurrentRequest(generation) ||
          index >= state.imageList.length ||
          state.imageList[index].path != path ||
          !_isThumbnailNeeded(index)) {
        return;
      }

      final updated = Map<int, Uint8List?>.from(state.thumbnails);
      updated[index] = byteData?.buffer.asUint8List();
      emit(state.copyWith(thumbnails: updated));
    } catch (_) {
      // 缩略图加载失败不影响主流程
    } finally {
      _loadingThumbnails.remove(requestKey);
    }
  }

  bool _isThumbnailNeeded(int index) {
    final first = _visibleThumbnailFirst;
    final last = _visibleThumbnailLast;
    return first != null && last != null && index >= first && index <= last;
  }

  // ── 图片尺寸 ──

  Future<void> _loadImageSize(String path, int generation) async {
    try {
      final size = await _loader.getImageSize(path);
      if (!_isCurrentRequest(generation) || state.currentImage?.path != path) {
        return;
      }
      final transform = _constrainTransform(state.transform, imageSize: size);
      emit(state.copyWith(imageSize: size, transform: transform));
    } catch (error) {
      if (!_isCurrentRequest(generation)) return;
      emit(state.copyWith(errorMessage: '无法读取图片尺寸：${safeErrorText(error)}'));
    }
  }

  void _applySortDirection(
    List<ImageItem> images,
    SortOrder order,
    bool ascending,
  ) {
    final scannerResultIsAscending = order == SortOrder.name;
    if (ascending != scannerResultIsAscending) {
      images.setAll(0, images.reversed.toList());
    }
  }

  void _sortImages(List<ImageItem> images, SortOrder order) {
    switch (order) {
      case SortOrder.name:
        images.sort((a, b) => FileUtils.compareNames(a.fileName, b.fileName));
      case SortOrder.date:
        images.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
      case SortOrder.size:
        images.sort((a, b) => b.fileSize.compareTo(a.fileSize));
    }
  }

  String _describeOpenError(String prefix, String path, Object error) {
    if (error is FileSystemException) {
      final code = error.osError?.errorCode;
      if (code == 2) return '$prefix：文件不存在\n$path';
      if (code == 1 || code == 13) return '$prefix：没有访问权限\n$path';
    }
    return '$prefix：${safeErrorText(error)}';
  }

  @override
  Future<void> close() {
    _scanGeneration++;
    _requestGeneration++;
    _activeScans.clear();
    _trashScanGuards.clear();
    _loadingThumbnails.clear();
    _loader.dispose();
    return super.close();
  }
}

String safeErrorText(Object error, {int maxRunes = 100}) {
  final text = error.toString().trim();
  if (text.isEmpty) return '未知错误';
  final runes = text.runes;
  if (runes.length <= maxRunes) return text;
  return '${String.fromCharCodes(runes.take(maxRunes))}…';
}
