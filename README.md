# XPhoto

XPhoto 是一款 macOS 本地图片查看器。打开一张图即可开始浏览，也可以打开文件夹，用缩略图和双图对比挑选图片。需要改图时，可以直接裁剪、标注、遮挡，再复制或导出结果。

## 主要功能

- **浏览图片。** 从 Finder、拖放或 `⌘O` 打开图片和文件夹。支持胶片条、缩略图网格、按名称或序号跳转、文件信息、自然排序和全屏。可在鼠标位置缩放，切换缩放比例时保留旋转方向。
- **挑图与对比。** 在网格中用 `⌘` 点击多选，或用 `Shift` 选择连续范围。选中两张可并排查看，缩放与平移可以同步，也可以分别操作。
- **裁剪与标注。** 支持自由或固定比例裁剪、旋转、文字、箭头、矩形、画圈、水印、马赛克和实色遮挡。可撤销和重做，按住查看原图，或直接复制编辑结果后继续编辑。
- **单图与批量导出。** 支持快捷 PNG 导出，也可指定位置。导出设置支持 PNG、JPEG、长边上限和 JPEG 质量。网格多选可批量输出，逐项查看结果，同名文件自动编号。
- **继续上次浏览。** 从「最近文件夹」恢复上次看的图片。文件夹内容变化后可手动刷新。

## 快速上手

1. 将图片或文件夹拖到窗口，或按 `⌘O` 打开。同一批可选择同目录的多张图片，或多个文件夹。目录浏览只读取第一层。
2. 从 Finder 打开单张图片后，可在「更多 → 文件夹… → 浏览所在文件夹」授权并浏览同目录图片。
3. 点击「编辑图片」。裁剪时先调整选区，再按回车应用。标注完成后按 `⌘C` 复制结果，或按 `⌘S` 导出 PNG。

读取格式包括 JPEG、PNG、GIF、BMP、WebP、HEIC 和 HEIF。导出会生成新文件并保留原图。GIF 导出为静态图片，导出结果不包含原图的动画或 EXIF 数据。

发布构建启用 macOS App Sandbox。文件访问范围由用户选择和授权，目录授权可保存在本机供下次使用。查看、编辑和导出都在本机完成。

## 常用快捷键

| 快捷键 | 操作 |
| --- | --- |
| `⌘O` | 打开图片或文件夹 |
| `←` / `→` | 上一张 / 下一张 |
| `Home` / `End` | 第一张 / 最后一张 |
| `⌘+` / `⌘-` | 放大 / 缩小 |
| `⌘0` / `⌘9` | 原始大小 / 适应窗口 |
| `⌘R` / `⇧⌘R` | 顺时针 / 逆时针旋转 |
| `Space` | 显示或隐藏胶片条 |
| `F` / `⌃⌘F` | 切换全屏 |
| `⌘C` | 查看器中复制图片，编辑器中复制合成结果 |
| `⌥⌘C` | 在查看器中复制图片路径 |
| `⌘Z` / `⇧⌘Z` | 撤销 / 重做编辑 |
| `⌘S` / `⇧⌘S` | 快速导出 PNG / 选择 PNG 文件名和位置 |
| `Return` / `Esc` | 应用 / 取消裁剪选区 |

## 从源码构建

XPhoto 使用 Flutter、Dart 和 Swift。构建需要 macOS、Xcode、CocoaPods，以及支持 Dart 3.10.1 或更高 3.x 版本的 Flutter SDK。已验证的 Release 构建使用 Flutter 3.47.7，产物包含 Apple Silicon 和 Intel 架构，最低系统版本为 macOS 12.0。

在仓库根目录运行：

```bash
flutter pub get
flutter run -d macos
```

如 Flutter 尝试用 Swift Package Manager 集成 macOS 插件并报错，可运行 `flutter config --no-enable-swift-package-manager`，让本机 Flutter SDK 改用 CocoaPods，然后重新构建。此命令会修改该 Flutter SDK 的配置。

```bash
flutter analyze
flutter test
flutter build macos --release
```

构建完成后，应用位于 `build/macos/Build/Products/Release/XPhoto.app`。此步骤生成的本机构建采用临时签名，供本机运行。公开分发需要另外准备签名和公证。

## 参与贡献

欢迎通过 Issue 分享使用场景、功能建议或缺陷。反馈缺陷时，请附上 macOS 版本、XPhoto 版本和复现步骤。涉及图片时，可以用可公开分享的样例。

| 目录 | 用途 |
| --- | --- |
| `lib/pages/viewer/` | 查看器、缩略图网格和双图对比 |
| `lib/pages/editor/` | 编辑器、工具和画布 |
| `lib/core/`、`lib/service/` | 解码、缓存、平台通道和导出 |
| `macos/Runner/` | 原生窗口、文件授权和拖放 |
| `test/`、`macos/RunnerTests/` | Flutter 与 macOS 测试 |

## 许可证

XPhoto 使用 [MIT 许可证](LICENSE)。
