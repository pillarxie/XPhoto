# XPhoto — macOS 图片查看软件设计文档

> **版本**: 1.0 (V1 设计)
> **平台**: macOS (优先)
> **技术栈**: Flutter 3.x + flutter_bloc (Cubit)
> **设计目标**: V1 轻量预览，架构预留扩展至标准看图

---

## 1. 项目概述

XPhoto 是一款 macOS 平台的照片查看软件，V1 定位为轻量级图片预览工具，支持快速打开、浏览、缩放和旋转图片。架构上预留扩展能力，后续迭代逐步演进为标准看图软件（缩略图网格、幻灯片、EXIF、编辑等）。

### 1.1 核心功能 (V1)

| 功能模块 | 描述 |
|---------|------|
| 图片打开 | 双击文件打开，自动加载同目录其他图片供翻页 |
| 图片浏览 | ← → 方向键翻页，自适应窗口 |
| 缩放 | 双指捏合、Ctrl+滚轮、Ctrl+± |
| 旋转 | 90° 顺时针/逆时针旋转 |
| 拖拽平移 | 放大后拖拽查看局部细节 |
| 全屏 | 简单全屏模式切换 |
| 复制 | 复制图片到剪贴板 |
| 侧边栏 | 底部胶片条缩略图 |
| 深色主题 | 固定深色 UI |

### 1.2 支持的图片格式 (V1)

| 格式 | 类型 |
|------|------|
| JPEG | 常见位图 |
| PNG | 常见位图 |
| GIF | 常见位图 (静态/动图) |
| BMP | 常见位图 |
| WebP | 常见位图 |
| HEIC/HEIF | Apple 原生格式 |

---

## 2. 系统架构

### 2.1 分层架构

```
┌──────────────────────────────────────────────┐
│               Pages (UI + State)              │
│    view.dart / cubit.dart / state.dart        │
│         widgets/ (页面内组件)                  │
├──────────────────────────────────────────────┤
│                   Service                     │
│    Services / Repositories / Use Cases        │
├──────────────────────────────────────────────┤
│                    Model                      │
│      Entities / Value Objects / Enums         │
├──────────────────────────────────────────────┤
│                    Core                       │
│   Theme / Utils / Decoder / Cache / Clipboard │
└──────────────────────────────────────────────┘
```

### 2.2 架构原则

- **单向数据流**: UI → Cubit → State → UI, 不允许反向绕过
- **依赖倒置**: 业务层依赖抽象接口，基础设施层提供实现
- **预留扩展点**: 缓存层、编解码器、缩略图策略均通过接口抽象

---

## 3. 目录结构

```
lib/
├── main.dart                       # 入口，初始化依赖
├── app.dart                        # MaterialApp + 路由配置
│
├── core/                           # 核心基础设施（合并 infrastructure）
│   ├── constants/
│   │   └── app_constants.dart      # 应用常量（默认尺寸、快捷键、颜色等）
│   ├── theme/
│   │   └── dark_theme.dart         # 深色主题定义
│   ├── utils/
│   │   ├── file_utils.dart         # 文件工具（排序、过滤）
│   │   └── key_binding.dart        # 快捷键绑定
│   ├── image_decoder/
│   │   ├── image_decoder_service.dart    # 解码器接口
│   │   └── flutter_image_decoder.dart    # Flutter 原生实现
│   ├── cache/
│   │   ├── image_cache_service.dart      # 缓存接口（预留）
│   │   └── simple_memory_cache.dart      # V1 简单内存缓存
│   └── clipboard/
│       └── clipboard_service.dart        # 剪贴板服务
│
├── model/                          # 领域模型（纯 Dart，无依赖）
│   ├── entities/
│   │   └── image_item.dart         # 图片实体
│   ├── enums/
│   │   ├── view_mode.dart          # 视图模式枚举
│   │   └── sort_order.dart         # 排序方式枚举
│   └── value_objects/
│       └── image_transform.dart    # 图片变换值对象（缩放、旋转）
│
├── service/                        # 服务层（业务编排）
│   ├── image_loader_service.dart   # 图片加载编排
│   └── directory_scanner_service.dart # 目录扫描服务
│
├── pages/                          # 页面（每个页面 = cubit + state + view + widgets）
│   ├── viewer/
│   │   ├── cubit.dart              # ViewerCubit
│   │   ├── state.dart              # ViewerState
│   │   ├── view.dart               # ViewerPage（页面入口）
│   │   └── widgets/
│   │       ├── image_canvas.dart       # 图片画布（缩放+拖拽+旋转）
│   │       ├── filmstrip_bar.dart      # 底部胶片条
│   │       ├── filmstrip_thumbnail.dart # 单个缩略图
│   │       └── controls_overlay.dart   # 悬浮控制层
│   │
│   └── app/                        # 全局应用壳（Cubit + 路由壳）
│       ├── cubit.dart              # AppCubit
│       ├── state.dart              # AppState
│       └── shell.dart              # AppShell（MaterialApp 包裹层）
│
└── di/
    └── injection.dart              # 依赖注入配置
```

---

## 4. 路由设计

V1 仅一个主页面，路由预留扩展。

```
/ → ViewerPage（主查看页）
```

| 路由 | 页面 | 说明 |
|-----|------|------|
| `/` | ViewerPage | 图片查看主页面，内含底部胶片条 |
| `/about` (预留) | — | 关于页 |
| `/settings` (预留) | — | 设置页 |

### 4.1 应用启动模式

应用通过 macOS 的"打开方式"或文件关联启动。入口 `main.dart` 接收命令行参数获取要打开的文件路径。

```dart
// main.dart 伪代码
void main(List<String> args) {
  // args[0] 为待打开图片的绝对路径
  WidgetsFlutterBinding.ensureInitialized();
  setupDI(args);
  runApp(XPhotoApp(initialFilePath: args.isNotEmpty ? args[0] : null));
}
```

---

## 5. 领域模型

### 5.1 ImageItem（图片实体）

```dart
class ImageItem {
  final String path;            // 绝对路径
  final String fileName;        // 文件名
  final String extension;       // 扩展名（小写）
  final int fileSize;           // 文件大小 (bytes)
  final DateTime modifiedAt;    // 修改时间

  bool get isSupported =>
    const {'jpg', 'jpeg', 'png', 'gif', 'bmp', 'webp', 'heic', 'heif'}
    .contains(extension);

  // 工厂：从文件路径创建
  factory ImageItem.fromPath(String path);

  // 工厂：从 FileStat 创建
  factory ImageItem.fromFileStat(String path, io.FileStat stat);
}
```

### 5.2 ImageTransform（变换值对象）

```dart
class ImageTransform {
  final double scale;           // 缩放比例 (1.0 = 原始)
  final int rotation;           // 旋转角度 ({0, 90, 180, 270})
  final Offset offset;          // 平移偏移

  static const identity = ImageTransform(scale: 1, rotation: 0, offset: Offset.zero);

  // 不可变，返回新实例
  ImageTransform copyWith({double? scale, int? rotation, Offset? offset});

  // 适应窗口的缩放计算
  double fitScale(Size imageSize, Size viewportSize);
}
```

### 5.3 枚举

```dart
enum ViewMode {
  fitWindow,    // 适应窗口
  originalSize, // 原始大小
  fullScreen,   // 全屏
}

enum SortOrder {
  name,         // 按名称
  date,         // 按修改日期
  size,         // 按文件大小
}
```

---

## 6. 状态管理 (Cubit)

每个页面自包含：`cubit.dart` + `state.dart` + `view.dart` + `widgets/`。

### 6.1 ViewerCubit（页面级）

**位置**: `pages/viewer/`

**职责**: 管理当前查看图片的全部状态——变换、浏览位置、加载状态、胶片条。

```dart
// pages/viewer/state.dart

class ViewerState {
  final List<ImageItem> imageList;       // 当前目录所有支持的图片
  final int currentIndex;                // 当前图片索引
  final ImageTransform transform;        // 当前变换状态
  final ViewMode viewMode;               // 视图模式
  final bool isLoading;                  // 是否加载中
  final String? errorMessage;            // 错误信息
  final SortOrder sortOrder;             // 排序方式
  final bool filmstripVisible;           // 胶片条是否可见
  final Map<int, Uint8List?> thumbnails; // 缩略图缓存 (index → bytes)
  final double filmstripScrollOffset;    // 胶片条滚动位置

  ImageItem? get currentImage =>
    currentIndex >= 0 && currentIndex < imageList.length
      ? imageList[currentIndex]
      : null;
}

// pages/viewer/cubit.dart

class ViewerCubit extends Cubit<ViewerState> {
  ViewerCubit({
    required String initialPath,
    required DirectoryScannerService scanner,
    required ImageLoaderService loader,
  });

  // 图片浏览
  void goNext();
  void goPrevious();
  void goTo(int index);

  // 缩放
  void zoomIn();
  void zoomOut();
  void zoomTo(double scale);
  void zoomFit();
  void zoomOriginal();

  // 旋转
  void rotateClockwise();
  void rotateCounterClockwise();

  // 平移
  void panTo(Offset offset);

  // 视图模式
  void toggleFullScreen();
  void setViewMode(ViewMode mode);

  // 胶片条
  void toggleFilmstrip();

  // 排序
  void setSortOrder(SortOrder order);

  // 复制
  Future<void> copyToClipboard();

  // 变换重置
  void resetTransform();

  // 内部
  void _preloadAdjacent();
  Future<void> _loadThumbnail(int index);
}
```

> V1 将 Filmstrip 状态合并到 ViewerCubit 中，因为胶片条与查看器强耦合。后续若胶片条逻辑增长或需要在其他页面复用，再拆分为独立 Cubit。

### 6.2 AppCubit（全局壳）

**位置**: `pages/app/`

**职责**: 全局应用级状态——路由壳、窗口管理、外部文件打开。

```dart
// pages/app/state.dart

class AppState {
  final bool isFirstLaunch;
  final String? initialFilePath;    // 启动时打开的文件
  final WindowRect? windowRect;     // 窗口位置/大小（预留持久化）
}

// pages/app/cubit.dart

class AppCubit extends Cubit<AppState> {
  void onFileOpened(String path);   // 外部打开新文件
}
```

### 6.3 Cubit 协作关系

```
AppCubit (全局)
  │
  └──→ ViewerCubit (viewer 页面)
         ├── imageList + currentIndex + transform
         ├── filmstripVisible + thumbnails
         └── viewMode
```

---

## 7. UI 组件设计

### 7.1 页面布局

```
┌──────────────────────────────────────┐
│            [ControlsOverlay]         │  ← 顶部工具栏（半透明悬浮）
│                                      │
│                                      │
│          [ImageCanvas]               │  ← 图片展示区域
│    (InteractiveViewer 实现)          │
│                                      │
│                                      │
├──────────────────────────────────────┤
│         [FilmstripBar]               │  ← 底部胶片条 (高度 ~80px)
│  ┌───┐ ┌───┐ ┌───┐ ┌───┐ ┌───┐    │
│  │ 1 │ │ 2 │ │[3]│ │ 4 │ │ 5 │ ... │     [ ] 选中高亮
│  └───┘ └───┘ └───┘ └───┘ └───┘    │
└──────────────────────────────────────┘
         ← 可按 空格/Tab 切换显隐
```

### 7.2 ImageCanvas（核心组件）

基于 `InteractiveViewer` 实现缩放、旋转、拖拽。

```dart
class ImageCanvas extends StatelessWidget {
  // 绑定 ViewerCubit + ViewerState
  // 使用 TransformationController 与 ImageTransform 双向同步
  // 监听键盘事件：← → 翻页，+ - 缩放
  // 监听滚轮事件：Ctrl+滚轮 缩放
  // 双指捏合：InteractiveViewer 原生支持
}
```

**技术要点**:
- `InteractiveViewer` 自带捏合缩放和拖拽平移
- 旋转通过 `Transform.rotate` 包裹实现
- 图片解码先获取图片尺寸，用于初始 fitScale 计算
- 大图使用 `ResizeImage` 按需降采样，控制内存

### 7.3 FilmstripBar（底部胶片条）

```dart
class FilmstripBar extends StatelessWidget {
  // 横向滚动列表
  // ListView.builder horizontal
  // 当前选中缩略图高亮（边框或亮度差异）
  // 点击缩略图 → ViewerCubit.goTo(index)
  // 自动滚动到当前选中项可见区域
}
```

### 7.4 ControlsOverlay（悬浮控制层）

```dart
class ControlsOverlay extends StatelessWidget {
  // 顶部半透明栏：
  //   - 文件名 + 当前索引/总数
  //   - 缩放比例指示 (百分比)
  //   - 按钮：适应窗口 | 原始大小 | 放大 | 缩小
  //   - 旋转按钮：顺时针 | 逆时针
  //   - 更多菜单（…）：全屏 | 复制 | 排序
  // 鼠标悬停时显示，3秒无操作自动隐藏
}
```

---

## 8. 键盘快捷键

按主流图片查看软件（macOS 预览 / qView / XnView）惯例：

| 快捷键 | 功能 |
|--------|------|
| `←` / `→` | 上一张 / 下一张 |
| `↑` / `↓` | 上一张 / 下一张（辅助） |
| `Ctrl + +/-` | 放大 / 缩小 |
| `Ctrl + 0` (数字零) | 原始大小 |
| `Ctrl + 9` | 适应窗口 |
| `Ctrl + R` | 顺时针旋转 90° |
| `Ctrl + Shift + R` | 逆时针旋转 90° |
| `Space` | 切换胶片条显隐 |
| `F` / `Ctrl + Cmd + F` | 全屏切换 |
| `Ctrl + C` | 复制图片到剪贴板 |
| `Delete` / `Backspace` | 移到废纸篓 |
| `Esc` | 退出全屏 / 关闭窗口 |
| `Ctrl + W` | 关闭窗口 |
| `Home` / `End` | 跳转第一张 / 最后一张 |
| `PageUp` / `PageDown` | 上一张 / 下一张（辅助） |
| `[` / `]` | 上一张 / 下一张（辅助） |

---

## 9. 服务层设计

### 9.1 DirectoryScannerService

```dart
class DirectoryScannerService {
  /// 扫描指定文件所在目录，返回所有支持的图片文件列表
  /// 自动过滤不支持的格式
  Future<List<ImageItem>> scanDirectory(String filePath, {SortOrder? sort});

  /// 监听目录变化（后续迭代：文件新增/删除时自动刷新列表）
  // Stream<DirectoryChange> watchDirectory(String path);
}
```

### 9.2 ImageDecoderService

```dart
abstract class ImageDecoderService {
  /// 解码图片尺寸（不加载完整像素数据）
  Future<Size> decodeSize(String path);

  /// 解码完整图片
  Future<ui.Image> decode(String path);

  /// 解码缩略图（指定最大宽高，内部降采样）
  Future<ui.Image> decodeThumbnail(String path, {int maxWidth = 256, int maxHeight = 256});
}

class FlutterImageDecoder implements ImageDecoderService {
  // V1 使用 Flutter 的 dart:ui + image 包实现
  // HEIC → 通过 platform channel 调用 macOS ImageIO
}
```

### 9.3 ImageCacheService（接口预留，V1 简单实现）

```dart
abstract class ImageCacheService {
  /// 预加载指定路径的图片到缓存
  Future<void> preload(String path);

  /// 获取缓存的图片（命中返回，未命中返回 null）
  Future<ui.Image?> get(String path);

  /// 清除所有缓存
  void clear();

  /// 缓存大小
  int get size;
}

class SimpleMemoryCache implements ImageCacheService {
  // V1: 内存 LRU 缓存，预加载前后各 1 张
  // 预留接口便于后续升级为磁盘+内存分级缓存
  static const int maxEntries = 5;

  final Map<String, _CacheEntry> _cache = {};
  final Queue<String> _accessOrder = Queue();

  Future<void> preload(String path) async { ... }
  Future<ui.Image?> get(String path) async { ... }
  void clear() { ... }
}
```

---

## 10. 关键数据流

### 10.1 应用启动流程

```
main() args[0]
  │
  ▼
setupDI(initialPath)
  │
  ▼
DirectoryScannerService.scan(initialPath)
  │
  ▼ 返回 List<ImageItem>
ViewerCubit 初始化
  │  ├── 找到 initialPath 在列表中的 index
  │  ├── 计算 fitScale
  │  └── emit ViewerState(imageList, currentIndex, fitTransform)
  │
  ▼
ImageCanvas 渲染首张图片
FilmstripBar 渲染缩略图列表
```

### 10.2 翻页流程

```
用户按 → 键
  │
  ▼
ViewerCubit.goNext()
  │ state.currentIndex + 1
  │ state.transform 重置为 fitScale
  ▼
emit ViewerState(index: +1, transform: fit)
  │
  ├──→ ImageCanvas 重建，显示新图片
  ├──→ FilmstripBar 更新选中高亮
  ├──→ _preloadAdjacent() 预加载前后各1张
  └──→ window.setFrame() 调整窗口大小适应新图片尺寸
```

### 10.3 缩放流程

```
用户 Ctrl + 滚轮（缩放因子 1.1x）
  │
  ▼
ViewerCubit.zoomTo(newScale)
  │ 受 minScale(0.1) / maxScale(10.0) 限制
  │
  ▼
emit ViewerState(transform: newTransform)
  │
  ▼
ImageCanvas.TransformationController.value = newTransform.toMatrix()
  │
  ▼
Canvas 重绘
```

---

## 11. macOS 平台集成

### 11.1 窗口管理

使用 `bitsdojo_window` 或 `window_manager` 包实现：

- 启动时设置窗口尺寸适配首张图片（考虑屏幕可用区域，不超出屏幕）
- 翻页时平滑调整窗口大小
- 窗口最小尺寸限制（如 300x200）
- 全屏模式使用 `window_manager` 的 `setFullScreen(true)`

### 11.2 文件关联

修改 `macos/Runner/Info.plist`，注册支持的文件类型：

```xml
<key>CFBundleDocumentTypes</key>
<array>
  <dict>
    <key>CFBundleTypeName</key>
    <string>Image File</string>
    <key>LSHandlerRank</key>
    <string>Default</string>
    <key>LSItemContentTypes</key>
    <array>
      <string>public.jpeg</string>
      <string>public.png</string>
      <string>com.compuserve.gif</string>
      <string>com.microsoft.bmp</string>
      <string>org.webmproject.webp</string>
      <string>public.heic</string>
      <string>public.heif</string>
    </array>
  </dict>
</array>
```

### 11.3 Platform Channel

用于调用 macOS 原生 API：

| Channel | 用途 |
|---------|------|
| `xphoto/clipboard` | 复制图片到系统剪贴板 |
| `xphoto/image_io` | HEIC/HEIF 解码（调用 NSImage/ImageIO） |
| `xphoto/window` | 窗口尺寸控制 |
| `xphoto/trash` | 移动文件到废纸篓 |

---

## 12. 依赖包

### 12.1 V1 核心依赖

| 包名 | 版本 | 用途 |
|------|------|------|
| `flutter_bloc` | ^8.x | Cubit 状态管理 |
| `equatable` | ^2.x | 状态相等性比较 |
| `window_manager` | ^0.3.x | macOS 窗口控制 |
| `image` | ^4.x | 图片元数据/尺寸解析 |
| `path` | ^1.x | 路径操作 |
| `shared_preferences` | ^2.x | 偏好持久化 |
| `uuid` | ^4.x | 唯一标识生成 |

### 12.2 后续迭代预留

| 包名 | 用途 |
|------|------|
| `photo_manager` | 系统相册访问 |
| `exif` / `exifdart` | EXIF 元数据 |
| `cached_network_image` | 若需网络图片 |
| `screenshot` | 截图功能 |

---

## 13. 扩展预留点

V1 架构为以下后续功能预留扩展点：

| 扩展功能 | 预留方式 |
|---------|---------|
| 缩略图网格浏览 | 新 `GridPage` + `GridCubit`，复用 `ImageItem` + 缓存层 |
| 幻灯片播放 | `SlideshowCubit` 监听 Timer，复用 `ViewerCubit.goNext()` |
| EXIF 信息面板 | 新 `ExifService` + 侧面板 Widget |
| 磁盘缓存 | `ImageCacheService` 接口已有，实现 `DiskImageCache` 替换 |
| 系统分享 | `ClipboardService` 扩展为 `ShareService` |
| RAW 格式 | `ImageDecoderService` 接口下新增 `RawDecoder` |
| 多窗口 | `AppCubit` 扩展窗口实例管理 |
| 图片编辑 | 新 `EditorCubit`，操作层独立 |
| 标签/评分 | `ImageItem` 扩展 Metadata 字段 |

---

## 14. V1 → V2 路线图（概要）

```
V1 (当前)                V2 (标准看图)
│                        │
├─ 单图查看              ├─ 缩略图网格浏览
├─ 基本缩放/旋转         ├─ 幻灯片播放
├─ 翻页浏览              ├─ EXIF/元数据面板
├─ 底部胶片条            ├─ 基本编辑（裁剪、调色）
├─ 文件系统直接访问       ├─ 可以浏览系统相册
└─ 固定深色主题          └─ 色彩管理
```

---

## 15. 文件清单 (预估 V1 代码量)

| 目录/文件 | 预估行数 | 说明 |
|----------|---------|------|
| `main.dart` + `app.dart` | ~80 | 入口 + MaterialApp |
| `core/constants/` | ~40 | 应用常量 |
| `core/theme/` | ~50 | 深色主题 |
| `core/utils/` | ~80 | 文件工具 + 快捷键 |
| `core/image_decoder/` | ~200 | 解码器接口 + Flutter 实现 |
| `core/cache/` | ~120 | 缓存接口 + 内存 LRU |
| `core/clipboard/` | ~40 | 剪贴板服务 |
| `model/` | ~100 | 实体、枚举、值对象 |
| `service/` | ~150 | 目录扫描 + 图片加载编排 |
| `pages/viewer/` | ~700 | cubit + state + view + 4 widgets |
| `pages/app/` | ~100 | AppCubit + state + shell |
| `di/` | ~50 | 依赖注入 |
| **合计** | **~1700** | |

---

> **文档版本**: v0.1
> **创建日期**: 2026-07-20
> **待确认项**: 无（全部问题已澄清）
