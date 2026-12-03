import Cocoa
import FlutterMacOS

enum XPhotoFileSupport {
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif",
    ]

    /// 路径仅用于匹配；调用方仍持有原始 URL 来保存和管理 security scope。
    static func isSameDirectory(_ first: URL, _ second: URL) -> Bool {
        let firstURL = first.standardizedFileURL.resolvingSymlinksInPath()
        let secondURL = second.standardizedFileURL.resolvingSymlinksInPath()
        if firstURL.path == secondURL.path { return true }
        guard let firstID = try? firstURL.resourceValues(
            forKeys: [.fileResourceIdentifierKey]
        ).fileResourceIdentifier as? NSObject,
              let secondID = try? secondURL.resourceValues(
                forKeys: [.fileResourceIdentifierKey]
              ).fileResourceIdentifier as? NSObject else {
            return false
        }
        return firstID.isEqual(secondID)
    }

    static func isSupportedImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    static func isSupportedImageSelection(
        _ url: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(
            atPath: url.path,
            isDirectory: &isDirectory
        ) else {
            return false
        }
        return !isDirectory.boolValue && isSupportedImage(url)
    }

    static func isDirectorySelection(
        _ url: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(
            atPath: url.path,
            isDirectory: &isDirectory
        ) && isDirectory.boolValue
    }

    static func isSupportedSelection(
        _ url: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(
            atPath: url.path,
            isDirectory: &isDirectory
        ) else {
            return false
        }
        return isDirectory.boolValue || isSupportedImage(url)
    }
}

/// 拖放回调可能在落下后继续触发 conclude；只对实际状态变化发通知。
struct XPhotoDragHoverState {
    private(set) var isHovering = false

    mutating func change(to nextValue: Bool) -> Bool? {
        guard isHovering != nextValue else { return nil }
        isHovering = nextValue
        return nextValue
    }
}

enum XPhotoPointerEventPhase {
    case none
    case changed
    case other

    init(_ phase: NSEvent.Phase) {
        if phase.isEmpty {
            self = .none
        } else if phase == .changed {
            self = .changed
        } else {
            self = .other
        }
    }
}

enum XPhotoPointerZoomFactor {
    static func scroll(
        deltaY: Double,
        phase: XPhotoPointerEventPhase,
        hasMomentum: Bool,
        controlPressed: Bool,
        hasPreciseDeltas: Bool
    ) -> Double? {
        guard controlPressed,
              !hasMomentum,
              deltaY.isFinite,
              deltaY != 0 else {
            return nil
        }

        switch phase {
        case .changed:
            return exp(-deltaY / 200)
        case .none:
            let pixelsPerLine = hasPreciseDeltas ? 1.0 : 40.0
            let flutterDeltaY = -deltaY * pixelsPerLine
            return exp(-flutterDeltaY / 200)
        case .other:
            return nil
        }
    }

    static func magnify(
        magnification: Double,
        phase: XPhotoPointerEventPhase
    ) -> Double? {
        guard phase == .changed, magnification.isFinite else { return nil }
        let factor = pow(2, magnification)
        return factor.isFinite && factor > 0 ? factor : nil
    }
}

struct XPhotoPointerZoomSession {
    private(set) var activeToken: String?

    var isActive: Bool { activeToken != nil }

    mutating func activate(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        activeToken = token
        return true
    }

    mutating func deactivate(_ token: String) -> Bool {
        guard !token.isEmpty, activeToken == token else { return false }
        activeToken = nil
        return true
    }

    func zoomPayload(x: Double, y: Double, factor: Double) -> [String: Any]? {
        guard let session = activeToken,
              factor.isFinite,
              factor > 0,
              abs(factor - 1) > 0.000001 else {
            return nil
        }

        return [
            "type": "zoom",
            "session": session,
            "x": x,
            "y": y,
            "factor": factor,
        ]
    }
}

/// 将同一条 macOS 原生事件中的可见光标坐标和缩放增量一起交给 Dart。
/// Flutter 的 trackpad pan-zoom pointer 位置在部分 macOS 环境中可能不等于
/// 屏幕箭头位置，因此不能在 Dart 收到事件后再异步查询光标。
final class XPhotoFlutterViewController: FlutterViewController {
    private var pointerZoomChannel: FlutterBasicMessageChannel?
    private var pointerZoomSession = XPhotoPointerZoomSession()

    func setupPointerZoomBridge() {
        let channel = FlutterBasicMessageChannel(
            name: "xphoto/native_pointer_zoom",
            binaryMessenger: engine.binaryMessenger,
            codec: FlutterStandardMessageCodec.sharedInstance()
        )
        pointerZoomChannel = channel

        channel.setMessageHandler { [weak self] message, reply in
            guard let payload = message as? [String: Any],
                  let type = payload["type"] as? String else {
                reply(false)
                return
            }

            switch type {
            case "activate":
                guard let token = payload["session"] as? String else {
                    reply(false)
                    return
                }
                reply(self?.pointerZoomSession.activate(token) ?? false)
            case "deactivate":
                guard let token = payload["session"] as? String else {
                    reply(false)
                    return
                }
                reply(self?.pointerZoomSession.deactivate(token) ?? false)
            default:
                reply(false)
            }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        sendPointerZoom(factor: scrollZoomFactor(for: event))
        super.scrollWheel(with: event)
    }

    override func magnify(with event: NSEvent) {
        // Flutter engine accumulates magnification and reports pow(2, total).
        // 因此单帧增量同样应为 pow(2, event.magnification)。
        let factor = XPhotoPointerZoomFactor.magnify(
            magnification: Double(event.magnification),
            phase: XPhotoPointerEventPhase(event.phase)
        )
        sendPointerZoom(factor: factor)
        super.magnify(with: event)
    }

    private func scrollZoomFactor(for event: NSEvent) -> Double? {
        // Flutter engine 不会把惯性滚动转成可缩放的手势，必须同步忽略，
        // 否则用户松开触控板后画面仍会继续缩放。
        XPhotoPointerZoomFactor.scroll(
            deltaY: Double(event.scrollingDeltaY),
            phase: XPhotoPointerEventPhase(event.phase),
            hasMomentum: !event.momentumPhase.isEmpty,
            controlPressed: event.modifierFlags.contains(.control),
            hasPreciseDeltas: event.hasPreciseScrollingDeltas
        )
    }

    private func sendPointerZoom(factor: Double?) {
        guard let factor,
              let cursor = currentCursorPosition(),
              let payload = pointerZoomSession.zoomPayload(
                  x: Double(cursor.x),
                  y: Double(cursor.y),
                  factor: factor
              ) else {
            return
        }

        pointerZoomChannel?.sendMessage(payload)
    }

    /// 返回 Flutter 根 view 的逻辑坐标，左上为原点。
    ///
    /// 刻意读取 NSEvent.mouseLocation，而不是手势 event.locationInWindow：
    /// 后者正是 Flutter pan-zoom stream 在本机上偏离可见箭头的位置。这里在
    /// 处理当前原生事件时同步取样，所以不会产生跨 Dart channel 的异步竞态。
    private func currentCursorPosition() -> NSPoint? {
        guard let window = view.window else { return nil }

        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        var rootPoint = view.convert(windowPoint, from: nil)
        if !view.isFlipped {
            rootPoint.y = view.bounds.height - rootPoint.y
        }
        return rootPoint
    }
}

class MainFlutterWindow: NSWindow, NSDraggingDestination {
    private var pendingDropURLs: [URL] = []
    private var dragHoverState = XPhotoDragHoverState()

    override func awakeFromNib() {
        let flutterViewController = XPhotoFlutterViewController()
        // Release AOT can build the first Dart frame as soon as the controller is
        // installed. Register this handler first so the initial activate message
        // cannot race channel setup.
        flutterViewController.setupPointerZoomBridge()
        let windowFrame = self.frame
        self.contentViewController = flutterViewController
        self.setFrame(windowFrame, display: true)
        self.minSize = NSSize(width: 800, height: 600)
        self.isReleasedWhenClosed = false
        self.registerForDraggedTypes([.fileURL])

        RegisterGeneratedPlugins(registry: flutterViewController)

        // ── 注册 XPhoto Platform Channels ──
        flutterViewController.setupMethodChannels()

        super.awakeFromNib()
    }

    // ── 允许全屏 ──
    override func toggleFullScreen(_ sender: Any?) {
        super.toggleFullScreen(sender)
    }

    // ── Finder 文件/文件夹拖放 ──
    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        pendingDropURLs = dropCandidates(from: sender)
        updateDragHover(!pendingDropURLs.isEmpty)
        return pendingDropURLs.isEmpty ? [] : .copy
    }

    func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !pendingDropURLs.isEmpty
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = pendingDropURLs
        pendingDropURLs = []
        updateDragHover(false)
        guard !urls.isEmpty,
              let appDelegate = NSApplication.shared.delegate as? AppDelegate else {
            return false
        }

        // 直接传递 pasteboard 给出的原始 URL，让 AppDelegate 持有其
        // security scope。目录内容由 Dart 异步扫描，不在拖放回调中枚举。
        return appDelegate.handleFileOpen(urls)
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        pendingDropURLs = []
        updateDragHover(false)
    }

    func concludeDragOperation(_ sender: NSDraggingInfo?) {
        pendingDropURLs = []
        updateDragHover(false)
    }

    private func updateDragHover(_ isHovering: Bool) {
        guard let changedValue = dragHoverState.change(to: isHovering) else {
            return
        }
        (NSApplication.shared.delegate as? AppDelegate)?
            .sendDragHoverChanged(changedValue)
    }

    private func dropCandidates(from draggingInfo: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
        ]
        guard let urls = draggingInfo.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: options
        ) as? [URL] else {
            return []
        }

        return urls.filter { XPhotoFileSupport.isSupportedSelection($0) }
    }
}
