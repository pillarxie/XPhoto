/// 应用常量
class AppConstants {
  AppConstants._();

  // 缩放
  static const double zoomStepFactor = 1.1;
  static const double minScale = 0.2;
  static const double maxScale = 10.0;

  // 缩略图
  static const int thumbnailSize = 128;
  static const double filmstripHeight = 80.0;
  static const double filmstripThumbnailWidth = 64.0;
  static const double filmstripItemSpacing = 4.0;
  static const double filmstripItemExtent =
      filmstripThumbnailWidth + filmstripItemSpacing;
  static const double filmstripMinHorizontalPadding = 8.0;
  static const double filmstripVerticalPadding = 6.0;
  static const double filmstripSelectedScale = 1.1;
  static const Duration filmstripScrollDuration = Duration(milliseconds: 250);
  static const Duration filmstripScaleDuration = Duration(milliseconds: 180);

  // 窗口
  static const double windowMinWidth = 800.0;
  static const double windowMinHeight = 600.0;
  static const double windowDefaultWidth = 1200.0;
  static const double windowDefaultHeight = 800.0;

  // 缓存
  static const int memoryCacheEntries = 5;

  // 自动隐藏
  static const Duration controlsAutoHideDelay = Duration(seconds: 3);
  static const double navigationEdgeRevealWidth = 72.0;
  static const Duration imageLoadingIndicatorDelay = Duration(
    milliseconds: 200,
  );
  static const Duration imageFadeDuration = Duration(milliseconds: 130);

  // 图标大小
  static const double toolbarHeight = 52.0;
  static const double toolbarIconSize = 20.0;
  static const double toolbarButtonPadding = 8.0;

  // 支持的格式
  static const supportedExtensions = {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'bmp',
    'webp',
    'heic',
    'heif',
  };
}
