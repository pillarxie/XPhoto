# XPhoto macOS UI

2026-10-23。视觉方案使用内置 imagegen 生成；实现采用 Flutter 控件和系统字体。

设计参考：`xphoto-macos-ui-concept.png`。概念图中的样例照片、窗口阴影和格式文字仅作视觉参考，应用格式范围以现有解码能力为准。

## 视觉

保留以图片为中心的布局，使用石墨灰标题栏、深色画布、细分隔线和小面积蓝色选中态。文件名与序号分层显示；工具按编辑、缩放、旋转分组。空状态以简洁图片叠片和统一打开入口为主，编辑器使用底部工具架与随工具变化的操作说明。标题区域支持原生窗口拖动。

窗口默认尺寸为 1200 × 800 逻辑像素，不随图片尺寸自动变化；保留手动调整、800 × 600 最小尺寸和系统全屏。

## 动效说明

| 位置 | 行为 | 时长 |
| --- | --- | --- |
| 空状态 | 内容淡入并轻微上移，叠片与指针演示打开动作，单次播放 | 550 / 900 ms |
| 拖入 | 图片图标变为添加图标，边框与背景轻微高亮，文案切换为松开即可打开 | 160–180 ms |
| 标题栏工具 | 悬停时轻微底色变化 | 150 ms |
| 胶片条 | 选中边框淡变，缩略图轻微放大并居中 | 180 / 250 ms |
| 图片切换 | 保留已有短淡入效果 | 130 ms |
| 编辑工具 | 选中背景与图标轻微缩放 | 160 ms |
| 编辑说明 | 淡入并轻微上移；小画布展示裁剪、画圈、涂抹或文字动作，单次播放 | 180 / 1000 ms |

系统开启“减少动态效果”时，入口、胶片条、查看器图片淡变与编辑工具说明直接显示最终状态。动效不循环，不拦截实际操作；裁剪等演示只绘制说明，不修改编辑文档。工具选中状态及说明变化提供 VoiceOver 语义。

## 验证

运行现有回归测试，新增 300/400 宽度编辑器、工具说明切换及减少动态效果、撤销/重做/保存回调检查。macOS 调试与发布模式均执行构建；实际空状态和查看器窗口进行视觉检查。

当前安装的 Flutter SDK 会自动升级项目依赖和 macOS 构建配置；这些自动迁移不属于 UI 改动，验证后恢复原有源码配置。构建成功仅代表本机 SDK 下的产物；没有验证旧版 macOS 系统和正式分发签名。

## imagegen 最终提示词

```text
Use case: ui-mockup
Asset type: XPhoto macOS desktop app UI redesign reference, three screens in a single professional design board
Primary request: Redesign the entire existing minimal macOS image viewer XPhoto with extreme restraint and native Mac sensibility. Show three high fidelity realistic app windows: a large main photo viewer at top; below it smaller empty welcome and image editing windows side by side. This is a practical implementation reference.
Style/medium: precise flat desktop UI screenshot mockup, macOS native proportions, SF system typography, thin outline symbols, rounded outer window corners and real red yellow green traffic lights. No marketing decoration.
Composition/framing: 3:2 wide board, large main window filling upper 60 percent, two smaller windows below. Viewer: compact graphite top titlebar with traffic lights, two-line filename and small image count left, quietly grouped zoom, rotate, edit, more controls right; near-black generous image canvas displaying an understated landscape photograph; bottom 80px filmstrip with thumbnails and a single thin muted blue selection outline. Empty window: identical titlebar, simple image outline glyph, centered Chinese text "拖入图片或文件夹", compact neutral open button "打开图片或文件夹…" and small shortcut keycap "⌘O", subtle supported formats footer, lots of breathing room. Editor: titlebar cancel, filename, undo redo and one small blue save button, landscape canvas and bottom tool strip with crop, rotate, text, circle, mosaic, watermark thin outline icons and small labels.
Color palette: canvas #161719, chrome #232426, elevated controls #2D2E31, separators #393A3D, main text #ECECEE, secondary #9B9CA2, muted accent #7199C9.
Constraints: function-led photo application, image is the hero, native compact controls, no sidebar because this app browses one folder through filmstrip, no invented albums/search/cloud features.
Avoid: bright gradients, neon, colored glows, large pill buttons, decorative cards, huge headings, web dashboard aesthetics, extra branding or slogans, watermarks.
```
