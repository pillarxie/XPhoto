import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../model/editing/editor_document.dart';
import '../../model/editing/editor_elements.dart';
import '../../core/platform/file_open_channel.dart';
import '../../core/clipboard/clipboard_service.dart';
import '../../service/image_edit_service.dart';
import '../viewer/cubit.dart' show safeErrorText;
import 'state.dart';

typedef EditorImageLoader = Future<ui.Image> Function(String path);
typedef EditorSavePathPicker = Future<String?> Function(String suggestedPath);
typedef EditorSourceVersionLoader =
    Future<EditorSourceVersion> Function(String path);

class EditorCubit extends Cubit<EditorState> {
  EditorCubit({
    required String sourcePath,
    required EditorImageLoader loadImage,
    ImageEditService editService = const ImageEditService(),
    ClipboardService? clipboard,
    EditorSavePathPicker savePathPicker = FileOpenChannel.choosePngSavePath,
    EditorSourceVersionLoader sourceVersionLoader = _readSourceVersion,
  }) : _loadImage = loadImage,
       _editService = editService,
       _clipboard = clipboard ?? ClipboardService(),
       _savePathPicker = savePathPicker,
       _sourceVersionLoader = sourceVersionLoader,
       super(EditorState(sourcePath: sourcePath)) {
    unawaited(_load());
  }

  final EditorImageLoader _loadImage;
  final ImageEditService _editService;
  final ClipboardService _clipboard;
  final EditorSavePathPicker _savePathPicker;
  final EditorSourceVersionLoader _sourceVersionLoader;

  Future<void> _load() async {
    ui.Image? source;
    try {
      final sourceVersion = await _tryReadSourceVersion();
      source = await _loadImage(state.sourcePath);
      final pixelated = await _editService.createPixelatedImage(source);
      final versionAfterDecode = await _tryReadSourceVersion();
      if (sourceVersion != null &&
          versionAfterDecode != null &&
          sourceVersion != versionAfterDecode) {
        source.dispose();
        pixelated.dispose();
        source = null;
        throw StateError('原图在加载时发生变化，请重新进入编辑模式');
      }
      if (isClosed) {
        source.dispose();
        pixelated.dispose();
        return;
      }
      final initialDocument = EditorDocument.empty(
        Size(source.width.toDouble(), source.height.toDouble()),
      );
      emit(
        state.copyWith(
          sourceImage: source,
          pixelatedImage: pixelated,
          document: initialDocument,
          initialDocument: initialDocument,
          sourceVersion: sourceVersion,
          isLoading: false,
          clearError: true,
        ),
      );
      source = null; // 图片所有权已移交给 EditorState。
    } catch (error) {
      source?.dispose();
      if (!isClosed) {
        emit(
          state.copyWith(
            isLoading: false,
            errorMessage: '无法进入编辑模式：${safeErrorText(error)}',
          ),
        );
      }
    }
  }

  void selectTool(EditorTool tool) {
    if (state.isSaving || state.activeTool == tool) return;
    emit(
      state.copyWith(
        activeTool: tool,
        clearCropSelection: true,
        clearAnnotationSelection: true,
      ),
    );
  }

  void rotateClockwise() {
    final document = state.document;
    if (document != null) _commit(document.rotateClockwise());
  }

  void rotateCounterClockwise() {
    final document = state.document;
    if (document != null) _commit(document.rotateCounterClockwise());
  }

  void setCropRatio(double ratio) {
    if (state.isSaving) return;
    var selection = state.cropSelection;
    if (selection != null && ratio > 0) {
      final width = selection.width.clamp(0.0, selection.height * ratio);
      final height = width / ratio;
      selection = width < 2 || height < 2
          ? null
          : Rect.fromCenter(
              center: selection.center,
              width: width,
              height: height,
            );
    }
    emit(
      state.copyWith(
        cropRatio: ratio,
        cropSelection: selection,
        clearCropSelection: selection == null,
      ),
    );
  }

  void addMark(EditorMark mark) {
    final document = state.document;
    if (document == null ||
        (mark.end - mark.start).distance < 3 ||
        (mark.kind != EditorMarkKind.arrow &&
            (mark.bounds.width < 2 || mark.bounds.height < 2))) {
      return;
    }
    _commit(
      document.copyWith(marks: List.unmodifiable([...document.marks, mark])),
    );
  }

  void selectAnnotation(EditorSelection? selection) {
    if (state.isSaving) return;
    emit(
      state.copyWith(
        annotationSelection: selection,
        clearAnnotationSelection: selection == null,
      ),
    );
  }

  void moveAnnotation(Offset delta) {
    final selection = state.annotationSelection;
    final document = state.document;
    if (selection == null ||
        document == null ||
        delta == Offset.zero ||
        state.isSaving) {
      return;
    }
    _commit(moveSelectedAnnotation(document, selection, delta));
    selectAnnotation(selection);
  }

  static EditorDocument moveSelectedAnnotation(
    EditorDocument document,
    EditorSelection selection,
    Offset delta,
  ) {
    if (selection.text) {
      final items = [...document.textAnnotations];
      items[selection.index] = items[selection.index].transformed(
        (point) => point + delta,
      );
      return document.copyWith(textAnnotations: List.unmodifiable(items));
    }
    final items = [...document.marks];
    items[selection.index] = items[selection.index].transformed(
      (point) => point + delta,
    );
    return document.copyWith(marks: List.unmodifiable(items));
  }

  void deleteAnnotation() {
    final selection = state.annotationSelection;
    final document = state.document;
    if (selection == null || document == null) return;
    if (selection.text) {
      final items = [...document.textAnnotations]..removeAt(selection.index);
      _commit(document.copyWith(textAnnotations: List.unmodifiable(items)));
    } else {
      final items = [...document.marks]..removeAt(selection.index);
      _commit(document.copyWith(marks: List.unmodifiable(items)));
    }
  }

  Future<bool> copyResult() async {
    final source = state.sourceImage;
    final pixelated = state.pixelatedImage;
    final document = state.document;
    if (source == null ||
        pixelated == null ||
        document == null ||
        state.isSaving ||
        state.isCopying) {
      return false;
    }
    final selection = state.cropSelection;
    final copy = selection == null ? document : document.crop(selection);
    final sourceCopy = source.clone();
    final pixelatedCopy = pixelated.clone();
    emit(state.copyWith(isCopying: true, clearError: true));
    ui.Image? output;
    try {
      output = await _editService.render(
        sourceImage: sourceCopy,
        pixelatedImage: pixelatedCopy,
        document: copy,
      );
      final data = await output.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('无法编码图片');
      await _clipboard.copyImageBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      return true;
    } catch (error) {
      if (!isClosed) {
        emit(state.copyWith(errorMessage: '无法复制编辑结果：${safeErrorText(error)}'));
      }
      return false;
    } finally {
      output?.dispose();
      sourceCopy.dispose();
      pixelatedCopy.dispose();
      if (!isClosed) emit(state.copyWith(isCopying: false));
    }
  }

  void selectCrop(Rect rect) {
    final size = state.document?.geometry.canvasSize;
    if (state.isSaving || size == null) return;
    final selection = rect.intersect(Offset.zero & size);
    if (selection.width < 2 || selection.height < 2) return;
    emit(state.copyWith(cropSelection: selection));
  }

  void cancelCrop() {
    if (!state.isSaving && state.cropSelection != null) {
      emit(state.copyWith(clearCropSelection: true));
    }
  }

  void applyCrop() {
    final selection = state.cropSelection;
    if (selection == null || state.isSaving) return;
    crop(selection);
    cancelCrop();
  }

  void setMosaicRadius(double radius) {
    if (!state.isSaving) {
      emit(state.copyWith(mosaicRadius: radius.clamp(4, 120)));
    }
  }

  void crop(Rect rect) {
    final document = state.document;
    if (document == null || rect.width < 2 || rect.height < 2) return;
    _commit(document.crop(rect));
  }

  void addText(
    String text,
    Offset position, {
    double fontSize = 28,
    Color color = Colors.redAccent,
  }) {
    final document = state.document;
    final trimmed = text.trim();
    if (document == null || trimmed.isEmpty) return;
    _commit(
      document.copyWith(
        textAnnotations: List.unmodifiable([
          ...document.textAnnotations,
          EditorTextElement(
            text: trimmed,
            position: position,
            fontSize: fontSize,
            colorValue: color.toARGB32(),
          ),
        ]),
      ),
    );
  }

  void addCircle(Rect rect, {Color color = Colors.redAccent}) {
    final document = state.document;
    if (document == null || rect.width < 4 || rect.height < 4) return;
    _commit(
      document.copyWith(
        circles: List.unmodifiable([
          ...document.circles,
          EditorCircleElement(
            rect: rect,
            colorValue: color.toARGB32(),
            strokeWidth: 5,
          ),
        ]),
      ),
    );
  }

  void addMosaicStroke(List<Offset> points, {double radius = 18}) {
    final document = state.document;
    if (document == null || points.isEmpty) return;
    _commit(
      document.copyWith(
        mosaicStrokes: List.unmodifiable([
          ...document.mosaicStrokes,
          EditorMosaicStroke(points: List.unmodifiable(points), radius: radius),
        ]),
      ),
    );
  }

  void setWatermark(String text, {double fontSize = 32, double opacity = .45}) {
    final document = state.document;
    final trimmed = text.trim();
    if (document == null || trimmed.isEmpty) return;
    final margin = document.geometry.canvasSize.shortestSide * .04;
    _commit(
      document.copyWith(
        watermark: EditorTextElement(
          text: trimmed,
          position: Offset(
            margin,
            document.geometry.canvasSize.height - fontSize - margin,
          ),
          fontSize: fontSize,
          colorValue: Colors.white.toARGB32(),
          opacity: opacity.clamp(0.1, 1),
        ),
      ),
    );
  }

  void _commit(EditorDocument next) {
    final current = state.document;
    if (current == null || next == current || state.isSaving) return;
    final history = [...state.undoHistory, current];
    if (history.length > 50) history.removeAt(0);
    emit(
      state.copyWith(
        document: next,
        clearCropSelection: true,
        clearAnnotationSelection: true,
        undoHistory: List.unmodifiable(history),
        redoHistory: const [],
        clearError: true,
        clearSavedPath: true,
      ),
    );
  }

  void undo() {
    final current = state.document;
    if (!state.canUndo || current == null) return;
    final undo = List<EditorDocument>.of(state.undoHistory);
    final previous = undo.removeLast();
    emit(
      state.copyWith(
        document: previous,
        clearCropSelection: true,
        clearAnnotationSelection: true,
        undoHistory: List.unmodifiable(undo),
        redoHistory: List.unmodifiable([...state.redoHistory, current]),
        clearError: true,
      ),
    );
  }

  void redo() {
    final current = state.document;
    if (!state.canRedo || current == null) return;
    final redo = List<EditorDocument>.of(state.redoHistory);
    final next = redo.removeLast();
    emit(
      state.copyWith(
        document: next,
        clearCropSelection: true,
        clearAnnotationSelection: true,
        undoHistory: List.unmodifiable([...state.undoHistory, current]),
        redoHistory: List.unmodifiable(redo),
        clearError: true,
      ),
    );
  }

  Future<void> save({
    bool chooseLocation = false,
    ImageExportOptions? exportOptions,
    String? exportDirectory,
  }) async {
    if (state.isSaving) return;
    applyCrop();
    final source = state.sourceImage;
    final pixelated = state.pixelatedImage;
    final document = state.document;
    if (source == null ||
        pixelated == null ||
        document == null ||
        state.isSaving) {
      return;
    }
    emit(
      state.copyWith(isSaving: true, clearError: true, clearSavedPath: true),
    );
    try {
      if (!await _sourceIsUnchanged()) {
        if (!isClosed) {
          emit(
            state.copyWith(
              isSaving: false,
              errorMessage: '原图已在编辑期间发生变化，请退出后重新进入编辑模式',
            ),
          );
        }
        return;
      }
      if (exportOptions != null && exportDirectory != null) {
        final path = await _editService.export(
          sourcePath: state.sourcePath,
          sourceImage: source,
          pixelatedImage: pixelated,
          document: document,
          directory: exportDirectory,
          options: exportOptions,
        );
        if (!isClosed) emit(state.copyWith(isSaving: false, savedPath: path));
        return;
      }

      var path = chooseLocation
          ? null
          : await _saveToPath(
              sourcePath: state.sourcePath,
              sourceImage: source,
              pixelatedImage: pixelated,
              document: document,
            );
      path ??= await _retryWithSavePanel(
        sourceImage: source,
        pixelatedImage: pixelated,
        document: document,
      );
      if (path == null) {
        if (!isClosed) emit(state.copyWith(isSaving: false));
        return;
      }
      if (!isClosed) emit(state.copyWith(isSaving: false, savedPath: path));
    } catch (error) {
      if (!isClosed) {
        emit(
          state.copyWith(
            isSaving: false,
            errorMessage: '保存失败：${safeErrorText(error)}',
          ),
        );
      }
    }
  }

  Future<String?> _saveToPath({
    required String sourcePath,
    required ui.Image sourceImage,
    required ui.Image pixelatedImage,
    required EditorDocument document,
    String? outputPath,
  }) async {
    try {
      return await _editService.savePng(
        sourcePath: sourcePath,
        sourceImage: sourceImage,
        pixelatedImage: pixelatedImage,
        document: document,
        outputPath: outputPath,
      );
    } on ImageEditWriteException {
      if (outputPath != null) rethrow;
      return null;
    }
  }

  Future<String?> _retryWithSavePanel({
    required ui.Image sourceImage,
    required ui.Image pixelatedImage,
    required EditorDocument document,
  }) async {
    final suggestedPath = _editService.nextOutputPath(state.sourcePath);
    final chosenPath = await _savePathPicker(suggestedPath);
    if (chosenPath == null) return null;
    return _saveToPath(
      sourcePath: state.sourcePath,
      sourceImage: sourceImage,
      pixelatedImage: pixelatedImage,
      document: document,
      outputPath: chosenPath,
    );
  }

  Future<EditorSourceVersion?> _tryReadSourceVersion() async {
    try {
      return await _sourceVersionLoader(state.sourcePath);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _sourceIsUnchanged() async {
    final initial = state.sourceVersion;
    if (initial == null) return true;
    try {
      return await _sourceVersionLoader(state.sourcePath) == initial;
    } catch (_) {
      return false;
    }
  }

  void clearError() {
    if (state.errorMessage != null) emit(state.copyWith(clearError: true));
  }

  @override
  Future<void> close() {
    state.sourceImage?.dispose();
    state.pixelatedImage?.dispose();
    return super.close();
  }
}

Future<EditorSourceVersion> _readSourceVersion(String path) async {
  final stat = File(path).statSync();
  return EditorSourceVersion(
    size: stat.size,
    modifiedMicros: stat.modified.microsecondsSinceEpoch,
  );
}
