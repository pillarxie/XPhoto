import 'dart:ui' as ui;

import 'package:equatable/equatable.dart';

import '../../model/editing/editor_document.dart';
import '../../model/editing/editor_elements.dart';

enum EditorTool { crop, text, circle, mosaic, select, arrow, rectangle, cover }

class EditorState extends Equatable {
  const EditorState({
    required this.sourcePath,
    this.document,
    this.initialDocument,
    this.sourceVersion,
    this.sourceImage,
    this.pixelatedImage,
    this.activeTool = EditorTool.crop,
    this.cropSelection,
    this.cropRatio = 0,
    this.annotationSelection,
    this.isCopying = false,
    this.mosaicRadius = 18,
    this.undoHistory = const [],
    this.redoHistory = const [],
    this.isLoading = true,
    this.isSaving = false,
    this.errorMessage,
    this.savedPath,
  });

  final String sourcePath;
  final EditorDocument? document;
  final EditorDocument? initialDocument;
  final EditorSourceVersion? sourceVersion;
  final ui.Image? sourceImage;
  final ui.Image? pixelatedImage;
  final EditorTool activeTool;
  final ui.Rect? cropSelection;
  final double cropRatio;
  final EditorSelection? annotationSelection;
  final bool isCopying;
  final double mosaicRadius;
  final List<EditorDocument> undoHistory;
  final List<EditorDocument> redoHistory;
  final bool isLoading;
  final bool isSaving;
  final String? errorMessage;
  final String? savedPath;

  bool get canUndo => undoHistory.isNotEmpty && !isSaving;
  bool get canRedo => redoHistory.isNotEmpty && !isSaving;
  bool get isDirty =>
      cropSelection != null ||
      (document != null &&
          initialDocument != null &&
          document != initialDocument);

  EditorState copyWith({
    EditorDocument? document,
    EditorDocument? initialDocument,
    EditorSourceVersion? sourceVersion,
    ui.Image? sourceImage,
    ui.Image? pixelatedImage,
    EditorTool? activeTool,
    ui.Rect? cropSelection,
    double? cropRatio,
    EditorSelection? annotationSelection,
    bool clearAnnotationSelection = false,
    bool? isCopying,
    double? mosaicRadius,
    bool clearCropSelection = false,
    List<EditorDocument>? undoHistory,
    List<EditorDocument>? redoHistory,
    bool? isLoading,
    bool? isSaving,
    String? errorMessage,
    String? savedPath,
    bool clearError = false,
    bool clearSavedPath = false,
  }) {
    return EditorState(
      sourcePath: sourcePath,
      document: document ?? this.document,
      initialDocument: initialDocument ?? this.initialDocument,
      sourceVersion: sourceVersion ?? this.sourceVersion,
      sourceImage: sourceImage ?? this.sourceImage,
      pixelatedImage: pixelatedImage ?? this.pixelatedImage,
      activeTool: activeTool ?? this.activeTool,
      cropSelection: clearCropSelection
          ? null
          : cropSelection ?? this.cropSelection,
      cropRatio: cropRatio ?? this.cropRatio,
      annotationSelection: clearAnnotationSelection
          ? null
          : annotationSelection ?? this.annotationSelection,
      isCopying: isCopying ?? this.isCopying,
      mosaicRadius: mosaicRadius ?? this.mosaicRadius,
      undoHistory: undoHistory ?? this.undoHistory,
      redoHistory: redoHistory ?? this.redoHistory,
      isLoading: isLoading ?? this.isLoading,
      isSaving: isSaving ?? this.isSaving,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      savedPath: clearSavedPath ? null : (savedPath ?? this.savedPath),
    );
  }

  @override
  List<Object?> get props => [
    sourcePath,
    document,
    initialDocument,
    sourceVersion,
    sourceImage,
    pixelatedImage,
    activeTool,
    cropSelection,
    cropRatio,
    annotationSelection,
    isCopying,
    mosaicRadius,
    undoHistory,
    redoHistory,
    isLoading,
    isSaving,
    errorMessage,
    savedPath,
  ];
}

class EditorSourceVersion extends Equatable {
  const EditorSourceVersion({required this.size, required this.modifiedMicros});

  final int size;
  final int modifiedMicros;

  @override
  List<Object?> get props => [size, modifiedMicros];
}
