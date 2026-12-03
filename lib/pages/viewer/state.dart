import 'dart:typed_data';
import 'dart:ui';
import 'package:equatable/equatable.dart';
import '../../model/entities/image_item.dart';
import '../../model/enums/view_mode.dart' as domain;
import '../../model/enums/sort_order.dart';
import '../../model/value_objects/image_transform.dart';

/// Viewer 页面状态
class ViewerState extends Equatable {
  final List<ImageItem> imageList;
  final int currentIndex;
  final ImageTransform transform;
  final domain.ViewMode viewMode;
  final bool isFullScreen;
  final SortOrder sortOrder;
  final bool sortAscending;
  final bool isLoading;
  final String? openingPath;
  final String? errorMessage;
  final bool filmstripVisible;
  final Map<int, Uint8List?> thumbnails;
  final Size? imageSize;
  final Size? canvasSize;
  final String? feedbackMessage;

  const ViewerState({
    this.imageList = const [],
    this.currentIndex = -1,
    this.transform = ImageTransform.identity,
    this.viewMode = domain.ViewMode.fitWindow,
    this.isFullScreen = false,
    this.sortOrder = SortOrder.name,
    this.sortAscending = true,
    this.isLoading = true,
    this.openingPath,
    this.errorMessage,
    this.filmstripVisible = true,
    this.thumbnails = const {},
    this.imageSize,
    this.canvasSize,
    this.feedbackMessage,
  });

  ImageItem? get currentImage =>
      currentIndex >= 0 && currentIndex < imageList.length
      ? imageList[currentIndex]
      : null;

  bool get hasImages => imageList.isNotEmpty;
  bool get canGoNext => currentIndex < imageList.length - 1;
  bool get canGoPrevious => currentIndex > 0;
  int get totalCount => imageList.length;

  double get effectiveScale {
    final sourceSize = imageSize;
    final viewportSize = canvasSize;
    final layoutFactor =
        viewMode == domain.ViewMode.fitWindow &&
            sourceSize != null &&
            viewportSize != null
        ? ImageTransform.fitLayoutFactor(
            imageSize: sourceSize,
            viewportSize: viewportSize,
            rotation: transform.rotation,
          )
        : 1.0;
    return layoutFactor * transform.scale;
  }

  ViewerState copyWith({
    List<ImageItem>? imageList,
    int? currentIndex,
    ImageTransform? transform,
    domain.ViewMode? viewMode,
    bool? isFullScreen,
    SortOrder? sortOrder,
    bool? sortAscending,
    bool? isLoading,
    String? openingPath,
    String? errorMessage,
    bool? filmstripVisible,
    Map<int, Uint8List?>? thumbnails,
    Size? imageSize,
    Size? canvasSize,
    String? feedbackMessage,
    bool clearError = false,
    bool clearThumbnails = false,
    bool clearImageSize = false,
    bool clearFeedback = false,
  }) {
    return ViewerState(
      imageList: imageList ?? this.imageList,
      currentIndex: currentIndex ?? this.currentIndex,
      transform: transform ?? this.transform,
      viewMode: viewMode ?? this.viewMode,
      isFullScreen: isFullScreen ?? this.isFullScreen,
      sortOrder: sortOrder ?? this.sortOrder,
      sortAscending: sortAscending ?? this.sortAscending,
      isLoading: isLoading ?? this.isLoading,
      openingPath: isLoading == false ? null : openingPath ?? this.openingPath,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      filmstripVisible: filmstripVisible ?? this.filmstripVisible,
      thumbnails: clearThumbnails ? {} : (thumbnails ?? this.thumbnails),
      imageSize: clearImageSize ? null : (imageSize ?? this.imageSize),
      canvasSize: canvasSize ?? this.canvasSize,
      feedbackMessage: clearFeedback
          ? null
          : (feedbackMessage ?? this.feedbackMessage),
    );
  }

  @override
  List<Object?> get props => [
    imageList,
    currentIndex,
    transform,
    viewMode,
    isFullScreen,
    sortOrder,
    sortAscending,
    isLoading,
    openingPath,
    errorMessage,
    filmstripVisible,
    thumbnails,
    imageSize,
    canvasSize,
    feedbackMessage,
  ];
}
