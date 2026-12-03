import Cocoa
import Darwin
import FlutterMacOS
import ImageIO
import UniformTypeIdentifiers

private let xPhotoIOQueue = DispatchQueue(
    label: "com.xphoto.xphoto.file-io",
    qos: .userInitiated
)
private let xPhotoSecurityBookmarkKey = "xphoto.lastSecurityScopedBookmark"
private let xPhotoSecurityDirectoryBookmarksKey =
    "xphoto.securityScopedDirectoryBookmarks"
private let xPhotoSupportedImageTypes = [
    "public.jpeg",
    "public.png",
    "com.compuserve.gif",
    "com.microsoft.bmp",
    "org.webmproject.webp",
    "public.heic",
    "public.heif",
].compactMap(UTType.init)

struct XPhotoBookmarkResolution {
    let url: URL
    let isStale: Bool

    var needsRefresh: Bool { isStale }
}

enum XPhotoDirectoryBookmarkStore {
    static func bookmark(
        for directoryURL: URL,
        in bookmarks: [String: Data]
    ) -> Data? {
        if let bookmark = bookmarks[directoryURL.standardizedFileURL.path] {
            return bookmark
        }
        return bookmarks.first {
            XPhotoFileSupport.isSameDirectory(
                URL(fileURLWithPath: $0.key), directoryURL
            )
        }?.value
    }

    static func adding(
        _ bookmark: Data,
        for directoryURL: URL,
        to bookmarks: [String: Data]
    ) -> [String: Data] {
        var updated = bookmarks
        updated[directoryURL.standardizedFileURL.path] = bookmark
        return updated
    }
}

enum XPhotoGrantedFileRetention: Equatable {
    case retainedFile
    case coveredByDirectory
}

struct XPhotoOpenRequestGeneration {
    private(set) var current = 0

    mutating func begin() -> Int {
        current += 1
        return current
    }

    func isCurrent(_ generation: Int) -> Bool {
        generation == current
    }
}

enum XPhotoBookmark {
    static func makeData(
        for url: URL,
        options: URL.BookmarkCreationOptions = .withSecurityScope
    ) throws -> Data {
        try url.bookmarkData(
            options: options,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    static func resolve(
        _ data: Data,
        options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
    ) throws -> XPhotoBookmarkResolution {
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: options,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        return XPhotoBookmarkResolution(url: url, isStale: isStale)
    }
}

struct XPhotoSecurityScopeState {
    private(set) var activeURLs: [URL] = []
    private(set) var explicitlyStartedURLs: [URL] = []
    private(set) var activeDirectoryURLs: [URL] = []

    var activeURL: URL? { activeURLs.first }
    var activeDirectoryURL: URL? { activeDirectoryURLs.first }

    /// 保留由 NSOpenPanel、Finder 或拖放直接授权的 URL 批次。
    ///
    /// Powerbox 动态授权已对当前进程隐式 start，这里不再调用
    /// `startAccessingSecurityScopedResource()`；替换批次或退出时仍需逐个 stop。
    mutating func retainGrantedBatch(
        _ urls: [URL],
        directoryURLs: [URL] = [],
        stopAccessing: (URL) -> Void
    ) -> Bool {
        let requestedURLs = Self.uniqueURLs(urls)
        guard !requestedURLs.isEmpty else { return false }

        let previousURLs = activeURLs
        activeURLs = requestedURLs
        explicitlyStartedURLs = []
        activeDirectoryURLs = Self.uniqueURLs(directoryURLs)
        for url in previousURLs {
            stopAccessing(url)
        }
        return true
    }

    func coversDirectory(_ directoryURL: URL) -> Bool {
        return activeDirectoryURLs.contains {
            XPhotoFileSupport.isSameDirectory($0, directoryURL)
        }
    }

    /// 同目录已有更宽的目录 scope 时，仅释放新到达的窄文件 scope，
    /// 不替换活动目录 scope，也不允许文件 bookmark 覆盖目录 bookmark。
    mutating func retainGrantedFile(
        _ fileURL: URL,
        stopAccessing: (URL) -> Void
    ) -> XPhotoGrantedFileRetention {
        let parentURL = fileURL
            .deletingLastPathComponent()
            .standardizedFileURL
        if coversDirectory(parentURL) {
            stopAccessing(fileURL)
            return .coveredByDirectory
        }
        _ = retainGrantedBatch(
            [fileURL],
            stopAccessing: stopAccessing
        )
        return .retainedFile
    }

    /// 选择图片时若已有同父目录 scope，释放新到达的窄文件 grants，
    /// 继续保留原目录 scope。
    func releaseGrantedFilesIfCovered(
        _ fileURLs: [URL],
        by directoryURL: URL,
        stopAccessing: (URL) -> Void
    ) -> Bool {
        guard coversDirectory(directoryURL) else { return false }
        Self.releaseGrantedBatch(fileURLs, stopAccessing: stopAccessing)
        return true
    }

    /// 激活从 security-scoped bookmark 恢复的 URL。
    ///
    /// 只有这条路径显式 start，并由替换或 [release] 保证一次 stop。
    mutating func activateRestoredURL(
        _ url: URL,
        directoryURL: URL? = nil,
        startAccessing: (URL) -> Bool,
        stopAccessing: (URL) -> Void
    ) -> Bool {
        let path = url.standardizedFileURL.path
        if explicitlyStartedURLs.contains(where: {
            $0.standardizedFileURL.path == path
        }) {
            if let directoryURL {
                activeDirectoryURLs = [directoryURL.standardizedFileURL]
            }
            return true
        }
        guard startAccessing(url) else { return false }

        let previousURLs = activeURLs
        activeURLs = [url]
        explicitlyStartedURLs = [url]
        activeDirectoryURLs = directoryURL.map { [$0.standardizedFileURL] } ?? []
        for previousURL in previousURLs {
            stopAccessing(previousURL)
        }
        return true
    }

    mutating func release(stopAccessing: (URL) -> Void) {
        let urls = activeURLs
        activeURLs = []
        explicitlyStartedURLs = []
        activeDirectoryURLs = []
        for url in urls {
            stopAccessing(url)
        }
    }

    /// 释放已由系统隐式授权、但未被应用接管的 URL 批次。
    static func releaseGrantedBatch(
        _ urls: [URL],
        stopAccessing: (URL) -> Void
    ) {
        for url in uniqueURLs(urls) {
            stopAccessing(url)
        }
    }

    private static func uniqueURLs(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        var paths = Set<String>()
        for url in urls where paths.insert(url.standardizedFileURL.path).inserted {
            result.append(url)
        }
        return result
    }
}

struct XPhotoThumbnailRequest: Equatable {
    let path: String
    let maxWidth: Int
    let maxHeight: Int
}

struct XPhotoPngSaveSuggestion: Equatable {
    let url: URL

    var directoryURL: URL {
        url.deletingLastPathComponent()
    }

    var fileName: String {
        url.lastPathComponent
    }

    init?(path: String) {
        guard !path.isEmpty, path.hasPrefix("/") else { return nil }
        let suggestedURL = URL(fileURLWithPath: path).standardizedFileURL
        guard !suggestedURL.hasDirectoryPath,
              !suggestedURL.lastPathComponent.isEmpty else {
            return nil
        }
        if suggestedURL.pathExtension.lowercased() == "png" {
            url = suggestedURL
        } else {
            url = suggestedURL
                .deletingPathExtension()
                .appendingPathExtension("png")
        }
    }
}

struct XPhotoAtomicCommitRequest: Equatable {
    let temporaryURL: URL
    let targetURL: URL

    init?(temporaryPath: String, targetPath: String) {
        guard temporaryPath.hasPrefix("/"),
              targetPath.hasPrefix("/"),
              !temporaryPath.isEmpty,
              !targetPath.isEmpty else {
            return nil
        }
        let temporaryURL = URL(
            fileURLWithPath: temporaryPath
        ).standardizedFileURL
        let targetURL = URL(fileURLWithPath: targetPath).standardizedFileURL
        guard temporaryURL.path != targetURL.path,
              !temporaryURL.hasDirectoryPath,
              !targetURL.hasDirectoryPath else {
            return nil
        }
        self.temporaryURL = temporaryURL
        self.targetURL = targetURL
    }
}

enum XPhotoAtomicCommitError: Error, Equatable {
    case conflict
    case system(Int32)

    var message: String {
        switch self {
        case .conflict:
            return "保存目标已存在"
        case let .system(code):
            let reason = NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(code)
            ).localizedDescription
            return "无法提交临时文件：\(reason)"
        }
    }
}

enum XPhotoAtomicFileCommit {
    static func commit(_ request: XPhotoAtomicCommitRequest) throws {
        let status = request.temporaryURL.path.withCString { temporaryPath in
            request.targetURL.path.withCString { targetPath in
                renameatx_np(
                    AT_FDCWD,
                    temporaryPath,
                    AT_FDCWD,
                    targetPath,
                    UInt32(RENAME_EXCL)
                )
            }
        }
        guard status == 0 else {
            let code = errno
            if code == EEXIST {
                throw XPhotoAtomicCommitError.conflict
            }
            throw XPhotoAtomicCommitError.system(code)
        }
    }
}

struct XPhotoUnscopedImageOpenRequest: Equatable {
    let fileURL: URL
    let directoryURL: URL

    init?(path: String) {
        guard !path.isEmpty else { return nil }
        let fileURL = URL(fileURLWithPath: path).standardizedFileURL
        guard XPhotoFileSupport.isSupportedImage(fileURL) else { return nil }
        self.fileURL = fileURL
        directoryURL = fileURL
            .deletingLastPathComponent()
            .standardizedFileURL
    }
}

enum XPhotoUnscopedOpenRequest: Equatable {
    case image(XPhotoUnscopedImageOpenRequest)
    case directory(URL)

    init?(path: String, fileManager: FileManager = .default) {
        guard !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var isDirectory = ObjCBool(false)
        let exists = fileManager.fileExists(
            atPath: url.path,
            isDirectory: &isDirectory
        )

        if exists && isDirectory.boolValue {
            self = .directory(url)
            return
        }
        if let image = XPhotoUnscopedImageOpenRequest(path: path) {
            self = .image(image)
            return
        }
        guard !exists else { return nil }

        // 沙盒外的目录在获得 Powerbox 授权前可能无法 stat；先按目录请求，
        // 最终仍由只允许选择文件夹的精确授权面板校验。
        self = .directory(url)
    }
}

enum XPhotoChannelArguments {
    static func path(from arguments: Any?) -> String? {
        guard let arguments = arguments as? [String: Any],
              let path = arguments["path"] as? String,
              !path.isEmpty else {
            return nil
        }
        return path
    }

    static func imageBytes(from arguments: Any?) -> Data? {
        guard let arguments = arguments as? [String: Any],
              let bytes = arguments["bytes"] as? FlutterStandardTypedData else {
            return nil
        }
        return bytes.data
    }

    static func pngSaveSuggestion(
        from arguments: Any?
    ) -> XPhotoPngSaveSuggestion? {
        guard let arguments = arguments as? [String: Any],
              let path = arguments["suggestedPath"] as? String else {
            return nil
        }
        return XPhotoPngSaveSuggestion(path: path)
    }

    static func atomicCommitRequest(
        from arguments: Any?
    ) -> XPhotoAtomicCommitRequest? {
        guard let arguments = arguments as? [String: Any],
              let temporaryPath = arguments["tempPath"] as? String,
              let targetPath = arguments["targetPath"] as? String else {
            return nil
        }
        return XPhotoAtomicCommitRequest(
            temporaryPath: temporaryPath,
            targetPath: targetPath
        )
    }

    static func thumbnailRequest(
        from arguments: Any?,
        defaultSize: Int = 256
    ) -> XPhotoThumbnailRequest? {
        guard let arguments = arguments as? [String: Any],
              let path = path(from: arguments) else {
            return nil
        }
        guard arguments["maxWidth"] == nil || arguments["maxWidth"] is Int,
              arguments["maxHeight"] == nil || arguments["maxHeight"] is Int else {
            return nil
        }
        let maxWidth = arguments["maxWidth"] as? Int ?? defaultSize
        let maxHeight = arguments["maxHeight"] as? Int ?? defaultSize
        guard maxWidth > 0, maxHeight > 0 else { return nil }
        return XPhotoThumbnailRequest(
            path: path,
            maxWidth: maxWidth,
            maxHeight: maxHeight
        )
    }
}

/// 原生菜单只发送命令标识，具体业务状态和动作仍由 Flutter 维护。
enum XPhotoViewerCommand: String, CaseIterable {
    case open
    case closeWindow
    case revealInFinder
    case moveToTrash
    case previousImage
    case nextImage
    case zoomIn
    case zoomOut
    case zoomOriginal
    case zoomFit
    case toggleFilmstrip
    case toggleFullScreen
    case rotateCounterClockwise
    case rotateClockwise
    case copyImage
    case copyPath
    case showKeyboardShortcuts

    init?(menuTag: Int) {
        switch menuTag {
        case 100: self = .open
        case 101: self = .closeWindow
        case 102: self = .revealInFinder
        case 103: self = .moveToTrash
        case 104: self = .previousImage
        case 105: self = .nextImage
        case 106: self = .zoomIn
        case 107: self = .zoomOut
        case 108: self = .zoomOriginal
        case 109: self = .zoomFit
        case 110: self = .toggleFilmstrip
        case 111: self = .toggleFullScreen
        case 112: self = .rotateCounterClockwise
        case 113: self = .rotateClockwise
        case 114: self = .copyImage
        case 115: self = .copyPath
        case 116: self = .showKeyboardShortcuts
        default: return nil
        }
    }
}

enum XPhotoFinderReveal {
    static func existingFileURL(
        for path: String,
        fileExists: (String) -> Bool = FileManager.default.fileExists
    ) -> URL? {
        guard !path.isEmpty, fileExists(path) else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL
    }
}

enum XPhotoOpenSelectionKind: String {
    case images
    case directories
}

struct XPhotoOpenSelection: Equatable {
    let kind: XPhotoOpenSelectionKind
    let urls: [URL]
    let anchorPath: String?

    var channelValue: [String: Any] {
        var value: [String: Any] = [
            "kind": kind.rawValue,
            "paths": urls.map(\.path),
        ]
        if let anchorPath {
            value["anchorPath"] = anchorPath
        }
        return value
    }
}

enum XPhotoImageDirectoryAuthorizationOutcome: Equatable {
    case cancelled
    case wrongDirectory(message: String)
    case authorized(directoryURL: URL, selection: XPhotoOpenSelection)
}

struct XPhotoImageDirectoryAuthorization: Equatable {
    let selection: XPhotoOpenSelection
    let commonParentURL: URL

    init?(selection: XPhotoOpenSelection) {
        guard selection.kind == .images,
              selection.anchorPath != nil,
              let firstURL = selection.urls.first else {
            return nil
        }
        self.selection = selection
        commonParentURL = firstURL
            .deletingLastPathComponent()
            .standardizedFileURL
    }

    var folderName: String {
        let name = commonParentURL.lastPathComponent
        return name.isEmpty ? commonParentURL.path : name
    }

    var initialDirectoryURL: URL {
        commonParentURL
    }

    var instructionMessage: String {
        "XPhoto 需要访问“\(folderName)”文件夹，才能显示同目录的全部图片。"
    }

    var wrongDirectoryMessage: String {
        "请选择“\(folderName)”文件夹以加载同目录图片"
    }

    func resolve(
        grantedDirectoryURL: URL?,
        stopAccessing: (URL) -> Void
    ) -> XPhotoImageDirectoryAuthorizationOutcome {
        guard let grantedDirectoryURL else {
            XPhotoSecurityScopeState.releaseGrantedBatch(
                selection.urls,
                stopAccessing: stopAccessing
            )
            return .cancelled
        }

        guard XPhotoFileSupport.isSameDirectory(
            grantedDirectoryURL, commonParentURL
        ) else {
            XPhotoSecurityScopeState.releaseGrantedBatch(
                [grantedDirectoryURL] + selection.urls,
                stopAccessing: stopAccessing
            )
            return .wrongDirectory(message: wrongDirectoryMessage)
        }

        XPhotoSecurityScopeState.releaseGrantedBatch(
            selection.urls,
            stopAccessing: stopAccessing
        )
        return .authorized(
            directoryURL: grantedDirectoryURL,
            selection: selection
        )
    }
}

enum XPhotoOpenSelectionValidationError: Error, Equatable {
    case mixedKinds
    case invalidItem
    case imagesFromDifferentDirectories

    var code: String {
        switch self {
        case .mixedKinds: return "MIXED_SELECTION"
        case .invalidItem: return "INVALID_SELECTION"
        case .imagesFromDifferentDirectories: return "DIFFERENT_DIRECTORIES"
        }
    }

    var message: String {
        switch self {
        case .mixedKinds: return "图片和文件夹不能同时选择，请分开打开"
        case .invalidItem: return "所选项目包含无法打开的文件"
        case .imagesFromDifferentDirectories: return "请选择同一文件夹中的图片"
        }
    }
}

enum XPhotoOpenSelectionValidator {
    static func validateGranted(
        _ urls: [URL],
        fileManager: FileManager = .default,
        stopRejectedAccess: (URL) -> Void
    ) -> Result<XPhotoOpenSelection, XPhotoOpenSelectionValidationError> {
        let result = validate(urls, fileManager: fileManager)
        if case .failure = result {
            XPhotoSecurityScopeState.releaseGrantedBatch(
                urls,
                stopAccessing: stopRejectedAccess
            )
        }
        return result
    }

    static func validate(
        _ urls: [URL],
        fileManager: FileManager = .default
    ) -> Result<XPhotoOpenSelection, XPhotoOpenSelectionValidationError> {
        guard !urls.isEmpty else { return .failure(.invalidItem) }

        var imageURLs: [URL] = []
        var directoryURLs: [URL] = []
        for url in urls {
            if XPhotoFileSupport.isSupportedImageSelection(
                url,
                fileManager: fileManager
            ) {
                imageURLs.append(url)
            } else if XPhotoFileSupport.isDirectorySelection(
                url,
                fileManager: fileManager
            ) {
                directoryURLs.append(url)
            } else {
                return .failure(.invalidItem)
            }
        }

        if !imageURLs.isEmpty, !directoryURLs.isEmpty {
            return .failure(.mixedKinds)
        }
        if !imageURLs.isEmpty {
            let parentPaths = Set(imageURLs.map {
                $0.deletingLastPathComponent().standardizedFileURL.path
            })
            guard parentPaths.count == 1 else {
                return .failure(.imagesFromDifferentDirectories)
            }
            return .success(XPhotoOpenSelection(
                kind: .images,
                urls: imageURLs,
                anchorPath: imageURLs.first?.path
            ))
        }
        return .success(
            XPhotoOpenSelection(
                kind: .directories,
                urls: directoryURLs,
                anchorPath: nil
            )
        )
    }
}

@main
class AppDelegate: FlutterAppDelegate {
    private var fileOpenChannel: FlutterMethodChannel?
    private let recentDirectoriesKey = "xphoto.recentDirectories"
    private var recentDirectories: [[String: String]] {
        UserDefaults.standard.array(forKey: recentDirectoriesKey) as? [[String: String]] ?? []
    }
    private var pendingSelection: XPhotoOpenSelection?
    private var deferredSelection: XPhotoOpenSelection?
    private var isEditing = false
    private var pendingDirectoryAuthorizationCancelledPath: String?
    private var pendingViewerCommands: [XPhotoViewerCommand] = []
    private var isDartReady = false   // Dart 端已注册监听
    private var securityScope = XPhotoSecurityScopeState()
    private var saveSecurityScope = XPhotoSecurityScopeState()
    private var didRestoreSecurityBookmark = false
    private var openRequestGeneration = XPhotoOpenRequestGeneration()
    private weak var directoryAuthorizationPanel: NSOpenPanel?

    override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    override func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        showMainWindow()
        return true
    }

    override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }

    override func applicationWillTerminate(_ notification: Notification) {
        discardDeferredSelection()
        releaseSecurityScopedResource()
        releaseSaveSecurityScopedResource()
        super.applicationWillTerminate(notification)
    }

    // ── 通过文件关联或 Finder 打开图片 ──
    override func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        handleFileOpen(URL(fileURLWithPath: filename))
        return true
    }

    override func application(_ application: NSApplication, openFiles filenames: [String]) {
        handleFileOpen(filenames.map { URL(fileURLWithPath: $0) })
        application.reply(toOpenOrPrint: .success)
    }

    // macOS 10.13+ 的 Launch Services / NSWorkspace 会通过 URL 回调传入文件。
    // 保留上面的旧式回调，兼容 Finder 的不同启动路径。
    override func application(_ application: NSApplication, open urls: [URL]) {
        handleFileOpen(urls.filter(\.isFileURL))
    }

    /// 旧式 String 入口只用于不提供 URL 的兼容调用。
    func handleFileOpen(_ path: String) {
        handleFileOpen(URL(fileURLWithPath: path))
    }

    func handleFileOpen(_ fileURL: URL) {
        handleFileOpen([fileURL])
    }

    // Finder 和拖放共享文件选择器的类型验证与授权规则。
    @discardableResult
    func handleFileOpen(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        beginOpenRequest()
        showMainWindow()
        let validation = XPhotoOpenSelectionValidator.validateGranted(
            urls,
            stopRejectedAccess: { $0.stopAccessingSecurityScopedResource() }
        )
        switch validation {
        case let .success(selection):
            discardDeferredSelection()
            if isEditing {
                // Keep the editor's source scope until the pending selection is accepted.
                deferredSelection = selection
            } else {
                retainOpenSelection(selection)
            }
            if isDartReady, let channel = fileOpenChannel {
                channel.invokeMethod("selectionOpened", arguments: selection.channelValue)
            } else {
                pendingSelection = selection
            }
            return true
        case let .failure(error):
            fileOpenChannel?.invokeMethod("selectionOpenError", arguments: error.message)
            return false
        }
    }

    private func discardDeferredSelection() {
        guard let selection = deferredSelection else { return }
        deferredSelection = nil
        XPhotoSecurityScopeState.releaseGrantedBatch(
            selection.urls,
            stopAccessing: { $0.stopAccessingSecurityScopedResource() }
        )
    }

    private func retainOpenSelection(_ opened: XPhotoOpenSelection) {
        switch opened.kind {
        case .directories:
            retainGrantedSecurityScopedResources(
                opened.urls,
                directoryURLs: opened.urls,
                persistDirectoryBookmarksFor: opened.urls
            )
        case .images:
            if let parent = opened.urls.first?.deletingLastPathComponent(),
               !reuseDirectorySecurityScope(parent, releasingGrantedFiles: opened.urls) {
                retainGrantedSecurityScopedResources(opened.urls, persistDirectoryBookmarksFor: [])
            }
        }
    }

    /// 任意新打开请求都会使旧目录授权回调失效，并关闭仍显示的授权面板。
    @discardableResult
    private func beginOpenRequest() -> Int {
        let generation = openRequestGeneration.begin()
        directoryAuthorizationPanel?.cancel(nil)
        directoryAuthorizationPanel = nil
        return generation
    }

    private func showMainWindow() {
        guard let window = mainFlutterWindow else { return }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    // MARK: - 主菜单

    /// 构建符合 macOS 习惯的菜单。带快捷键的业务项由 AppKit 先消费，
    /// 再经唯一的平台命令入口通知 Dart，避免和 CallbackShortcuts 重复执行。
    func makeMainMenu(appName: String) -> NSMenu {
        let mainMenu = NSMenu(title: "Main Menu")

        func appendMenu(_ menu: NSMenu, title: String) {
            let rootItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            rootItem.submenu = menu
            mainMenu.addItem(rootItem)
        }

        func commandItem(
            _ title: String,
            command: XPhotoViewerCommand,
            key: String = "",
            modifiers: NSEvent.ModifierFlags = []
        ) -> NSMenuItem {
            let item = NSMenuItem(
                title: title,
                action: #selector(performViewerMenuCommand(_:)),
                keyEquivalent: key
            )
            item.target = self
            item.representedObject = command.rawValue
            item.keyEquivalentModifierMask = modifiers
            return item
        }

        func standardItem(
            _ title: String,
            selector: Selector,
            key: String = "",
            modifiers: NSEvent.ModifierFlags = []
        ) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }

        let appMenu = NSMenu(title: appName)
        appMenu.addItem(standardItem("关于 \(appName)", selector: #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        appMenu.addItem(.separator())
        let servicesItem = NSMenuItem(title: "服务", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "服务")
        servicesItem.submenu = servicesMenu
        appMenu.addItem(servicesItem)
        NSApplication.shared.servicesMenu = servicesMenu
        appMenu.addItem(.separator())
        appMenu.addItem(standardItem(
            "隐藏 \(appName)",
            selector: #selector(NSApplication.hide(_:)),
            key: "h",
            modifiers: [.command]
        ))
        appMenu.addItem(standardItem(
            "隐藏其他",
            selector: #selector(NSApplication.hideOtherApplications(_:)),
            key: "h",
            modifiers: [.command, .option]
        ))
        appMenu.addItem(standardItem("全部显示", selector: #selector(NSApplication.unhideAllApplications(_:))))
        appMenu.addItem(.separator())
        appMenu.addItem(standardItem(
            "退出 \(appName)",
            selector: #selector(NSApplication.terminate(_:)),
            key: "q",
            modifiers: [.command]
        ))
        appendMenu(appMenu, title: appName)

        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(commandItem("打开…", command: .open, key: "o", modifiers: [.command]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(commandItem(
            "在 Finder 中显示",
            command: .revealInFinder,
            key: "r",
            modifiers: [.command, .option]
        ))
        fileMenu.addItem(commandItem(
            "移入废纸篓",
            command: .moveToTrash,
            key: "\u{8}",
            modifiers: [.command]
        ))
        fileMenu.addItem(.separator())
        fileMenu.addItem(commandItem(
            "关闭窗口",
            command: .closeWindow,
            key: "w",
            modifiers: [.command]
        ))
        appendMenu(fileMenu, title: "文件")

        let viewMenu = NSMenu(title: "显示")
        viewMenu.addItem(commandItem("上一张", command: .previousImage, key: "[", modifiers: [.command]))
        viewMenu.addItem(commandItem("下一张", command: .nextImage, key: "]", modifiers: [.command]))
        viewMenu.addItem(.separator())
        viewMenu.addItem(commandItem("放大", command: .zoomIn, key: "=", modifiers: [.command]))
        viewMenu.addItem(commandItem("缩小", command: .zoomOut, key: "-", modifiers: [.command]))
        viewMenu.addItem(commandItem("原始大小", command: .zoomOriginal, key: "0", modifiers: [.command]))
        viewMenu.addItem(commandItem("适应窗口", command: .zoomFit, key: "9", modifiers: [.command]))
        viewMenu.addItem(.separator())
        viewMenu.addItem(commandItem(
            "显示或隐藏缩略图",
            command: .toggleFilmstrip,
            key: "t",
            modifiers: [.command, .option]
        ))
        viewMenu.addItem(commandItem(
            "进入或退出全屏",
            command: .toggleFullScreen,
            key: "f",
            modifiers: [.command, .control]
        ))
        appendMenu(viewMenu, title: "显示")

        let imageMenu = NSMenu(title: "图片")
        imageMenu.addItem(commandItem(
            "向左旋转",
            command: .rotateCounterClockwise,
            key: "R",
            modifiers: [.command, .shift]
        ))
        imageMenu.addItem(commandItem(
            "向右旋转",
            command: .rotateClockwise,
            key: "r",
            modifiers: [.command]
        ))
        imageMenu.addItem(.separator())
        imageMenu.addItem(commandItem("复制图片", command: .copyImage, key: "c", modifiers: [.command]))
        imageMenu.addItem(commandItem(
            "复制绝对路径",
            command: .copyPath,
            key: "c",
            modifiers: [.command, .option]
        ))
        appendMenu(imageMenu, title: "图片")

        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(standardItem(
            "最小化",
            selector: #selector(NSWindow.performMiniaturize(_:)),
            key: "m",
            modifiers: [.command]
        ))
        windowMenu.addItem(standardItem("缩放", selector: #selector(NSWindow.performZoom(_:))))
        windowMenu.addItem(.separator())
        windowMenu.addItem(standardItem("前置全部窗口", selector: #selector(NSApplication.arrangeInFront(_:))))
        appendMenu(windowMenu, title: "窗口")
        NSApplication.shared.windowsMenu = windowMenu

        let helpMenu = NSMenu(title: "帮助")
        helpMenu.addItem(commandItem(
            "键盘快捷键",
            command: .showKeyboardShortcuts,
            key: "/",
            modifiers: [.command]
        ))
        appendMenu(helpMenu, title: "帮助")
        NSApplication.shared.helpMenu = helpMenu

        return mainMenu
    }

    @objc func performViewerMenuCommand(_ sender: NSMenuItem) {
        let command = (sender.representedObject as? String)
            .flatMap(XPhotoViewerCommand.init(rawValue:))
            ?? XPhotoViewerCommand(menuTag: sender.tag)
        guard let command else { return }
        sendViewerCommand(command)
    }

    func sendViewerCommand(_ command: XPhotoViewerCommand) {
        guard isDartReady, let channel = fileOpenChannel else {
            pendingViewerCommands.append(command)
            return
        }
        channel.invokeMethod("viewerCommand", arguments: command.rawValue)
    }

    /// 转发窗口接收到的真实 Finder 拖放悬停状态。
    /// 悬停是瞬时 UI 状态，Dart 尚未就绪时无需排队补发。
    func sendDragHoverChanged(_ isHovering: Bool) {
        guard isDartReady, let channel = fileOpenChannel else { return }
        channel.invokeMethod("dragHoverChanged", arguments: isHovering)
    }

    private func retainGrantedSecurityScopedResources(
        _ urls: [URL],
        directoryURLs: [URL] = [],
        persistDirectoryBookmarksFor bookmarkURLs: [URL]
    ) {
        guard securityScope.retainGrantedBatch(
            urls,
            directoryURLs: directoryURLs,
            stopAccessing: { $0.stopAccessingSecurityScopedResource() }
        ) else {
            return
        }
        for bookmarkURL in bookmarkURLs {
            saveDirectorySecurityScopedBookmark(for: bookmarkURL)
        }
    }

    /// Finder、拖放和 NSOpenPanel 直接授予的文件 scope 只保证单图可读。
    /// 优先复用父目录 scope/bookmark；仅在没有目录授权时暂存文件 scope。
    private func retainOpenedImageSecurityScope(_ fileURL: URL) -> Bool {
        let directoryURL = fileURL
            .deletingLastPathComponent()
            .standardizedFileURL

        if reuseDirectorySecurityScope(
            directoryURL,
            releasingGrantedFiles: [fileURL]
        ) {
            return true
        }

        _ = securityScope.retainGrantedFile(
            fileURL,
            stopAccessing: { $0.stopAccessingSecurityScopedResource() }
        )
        return false
    }

    private func reuseDirectorySecurityScope(
        _ directoryURL: URL,
        releasingGrantedFiles fileURLs: [URL]
    ) -> Bool {
        if securityScope.releaseGrantedFilesIfCovered(
            fileURLs,
            by: directoryURL,
            stopAccessing: { $0.stopAccessingSecurityScopedResource() }
        ) {
            return true
        }
        guard activateSavedDirectorySecurityScopedResource(directoryURL) else {
            return false
        }
        XPhotoSecurityScopeState.releaseGrantedBatch(
            fileURLs,
            stopAccessing: { $0.stopAccessingSecurityScopedResource() }
        )
        return true
    }

    private func activateRestoredSecurityScopedResource(
        _ url: URL,
        directoryURL: URL? = nil,
        refreshBookmark: Bool
    ) -> Bool {
        let activated = securityScope.activateRestoredURL(
            url,
            directoryURL: directoryURL,
            startAccessing: { $0.startAccessingSecurityScopedResource() },
            stopAccessing: { $0.stopAccessingSecurityScopedResource() }
        )
        if activated && refreshBookmark {
            if directoryURL != nil {
                saveDirectorySecurityScopedBookmark(for: url)
            } else {
                saveLegacySecurityScopedBookmark(for: url)
            }
        }
        return activated
    }

    private func releaseSecurityScopedResource() {
        securityScope.release {
            $0.stopAccessingSecurityScopedResource()
        }
    }

    private func releaseSaveSecurityScopedResource() {
        saveSecurityScope.release {
            $0.stopAccessingSecurityScopedResource()
        }
    }

    private func saveLegacySecurityScopedBookmark(for url: URL) {
        do {
            let bookmark = try XPhotoBookmark.makeData(for: url)
            UserDefaults.standard.set(bookmark, forKey: xPhotoSecurityBookmarkKey)
        } catch {
            NSLog("XPhoto could not save security-scoped bookmark: %@", error.localizedDescription)
        }
    }

    private func saveDirectorySecurityScopedBookmark(for directoryURL: URL) {
        do {
            let standardizedURL = directoryURL.standardizedFileURL
            // 保留 Powerbox/书签解析返回的原始 URL；标准化路径仅作为查找键。
            let bookmark = try XPhotoBookmark.makeData(for: directoryURL)
            let saved = UserDefaults.standard.dictionary(
                forKey: xPhotoSecurityDirectoryBookmarksKey
            ) as? [String: Data] ?? [:]
            UserDefaults.standard.set(
                XPhotoDirectoryBookmarkStore.adding(
                    bookmark,
                    for: standardizedURL,
                    to: saved
                ),
                forKey: xPhotoSecurityDirectoryBookmarksKey
            )
            // 保留旧键用于兼容已安装版本的单 bookmark 恢复逻辑。
            UserDefaults.standard.set(bookmark, forKey: xPhotoSecurityBookmarkKey)
        } catch {
            NSLog("XPhoto could not save security-scoped bookmark: %@", error.localizedDescription)
        }
    }

    private func activateSavedDirectorySecurityScopedResource(
        _ directoryURL: URL
    ) -> Bool {
        let standardizedURL = directoryURL.standardizedFileURL
        let saved = UserDefaults.standard.dictionary(
            forKey: xPhotoSecurityDirectoryBookmarksKey
        ) as? [String: Data] ?? [:]
        let bookmark = XPhotoDirectoryBookmarkStore.bookmark(
            for: standardizedURL,
            in: saved
        ) ?? UserDefaults.standard.data(forKey: xPhotoSecurityBookmarkKey)
        guard let bookmark else { return false }

        do {
            let resolution = try XPhotoBookmark.resolve(bookmark)
            guard XPhotoFileSupport.isSameDirectory(resolution.url, standardizedURL),
                  activateRestoredSecurityScopedResource(
                    resolution.url,
                    directoryURL: standardizedURL,
                    refreshBookmark: resolution.needsRefresh
                  ) else {
                return false
            }
            // 旧版只存最后一个 bookmark；成功匹配时迁移进按目录保存的集合。
            if XPhotoDirectoryBookmarkStore.bookmark(
                for: standardizedURL,
                in: saved
            ) == nil {
                saveDirectorySecurityScopedBookmark(for: resolution.url)
            }
            return true
        } catch {
            return false
        }
    }

    private func restoreSecurityScopedBookmarkIfNeeded() {
        guard !didRestoreSecurityBookmark else { return }
        didRestoreSecurityBookmark = true
        guard securityScope.activeURL == nil,
              let bookmark = UserDefaults.standard.data(
                forKey: xPhotoSecurityBookmarkKey
              ) else {
            return
        }

        do {
            let resolution = try XPhotoBookmark.resolve(bookmark)
            guard activateRestoredSecurityScopedResource(
                resolution.url,
                directoryURL: XPhotoFileSupport.isDirectorySelection(resolution.url)
                    ? resolution.url
                    : nil,
                refreshBookmark: resolution.needsRefresh
            ) else {
                NSLog("XPhoto could not start restored security-scoped access")
                return
            }
        } catch {
            UserDefaults.standard.removeObject(forKey: xPhotoSecurityBookmarkKey)
            NSLog("XPhoto could not restore security-scoped bookmark: %@", error.localizedDescription)
        }
    }

    func setupFileOpenChannel(_ controller: FlutterViewController) {
        restoreSecurityScopedBookmarkIfNeeded()
        let channel = FlutterMethodChannel(
            name: "xphoto/file_open",
            binaryMessenger: controller.engine.binaryMessenger
        )
        fileOpenChannel = channel

        // Dart 端请求时返回缓存的文件路径
        channel.setMethodCallHandler { call, result in
            if call.method == "getPendingSelection" {
                result(self.pendingSelection?.channelValue)
                self.pendingSelection = nil
            } else if call.method == "recentDirectories" {
                result(self.recentDirectories)
            } else if call.method == "rememberDirectoryPosition" {
                if let arguments = call.arguments as? [String: String],
                   let directory = arguments["directory"],
                   let image = arguments["image"],
                   directory.hasPrefix("/"),
                   URL(fileURLWithPath: image).deletingLastPathComponent().standardizedFileURL.path
                       == URL(fileURLWithPath: directory).standardizedFileURL.path {
                    var recent = self.recentDirectories.filter { $0["directory"] != directory }
                    recent.insert(["directory": directory, "image": image], at: 0)
                    UserDefaults.standard.set(Array(recent.prefix(12)), forKey: self.recentDirectoriesKey)
                }
                result(nil)
            } else if call.method == "authorizeRecentDirectory" {
                guard let path = XPhotoChannelArguments.path(from: call.arguments), path.hasPrefix("/") else {
                    result(nil)
                    return
                }
                let directory = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
                let generation = self.beginOpenRequest()
                if self.reuseDirectorySecurityScope(directory, releasingGrantedFiles: []) {
                    result(directory.path)
                } else {
                    self.showUnscopedDirectoryAuthorizationPanel(directory, generation: generation, result: result)
                }
            } else if call.method == "setEditing" {
                self.isEditing = call.arguments as? Bool ?? false
                result(nil)
            } else if call.method == "resolveDeferredSelection" {
                if call.arguments as? Bool == true, let selection = self.deferredSelection {
                    self.deferredSelection = nil
                    self.retainOpenSelection(selection)
                    result(selection.channelValue)
                } else {
                    self.discardDeferredSelection()
                    result(nil)
                }
            } else if call.method == "authorizeDirectory" {
                guard let path = XPhotoChannelArguments.path(from: call.arguments) else {
                    result(false)
                    return
                }
                let url = URL(fileURLWithPath: path)
                let parent = url.deletingLastPathComponent()
                let generation = self.beginOpenRequest()
                if self.reuseDirectorySecurityScope(parent, releasingGrantedFiles: []) {
                    result(true)
                    return
                }
                let selection = XPhotoOpenSelection(kind: .images, urls: [url], anchorPath: path)
                guard let authorization = XPhotoImageDirectoryAuthorization(selection: selection) else {
                    result(false)
                    return
                }
                self.showSingleImageDirectoryAuthorizationPanel(
                    authorization,
                    generation: generation,
                    onAuthorized: { _ in result(true) },
                    onCancelled: { _ in result(false) }
                )
            } else if call.method == "registerListener" {
                self.isDartReady = true
                // 缓存文件由 Dart 随后的 getPendingFile 主动拉取。
                // 不在当前 MethodChannel 调用内反向推送，避免冷启动时
                // Flutter engine 尚未完成这次调用而丢失 fileOpened 事件。
                result(self.pendingViewerCommands.map(\.rawValue))
                self.pendingViewerCommands.removeAll()
            } else if call.method == "openPanel" {
                self.showOpenPanel(result: result)
            } else if call.method == "openEmptySelectionPanel" {
                self.showEmptySelectionPanel(result: result)
            } else if call.method == "chooseExportDirectory" {
                let panel = NSOpenPanel()
                panel.title = "选取导出文件夹"
                panel.prompt = "导出到这里"
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = true
                panel.allowsMultipleSelection = false
                panel.begin { response in
                    guard response == .OK, let url = panel.url else {
                        result(nil)
                        return
                    }
                    _ = self.saveSecurityScope.retainGrantedBatch(
                        [url],
                        directoryURLs: [url],
                        stopAccessing: { $0.stopAccessingSecurityScopedResource() }
                    )
                    result(url.path)
                }
            } else if call.method == "choosePngSavePath" {
                self.showPngSavePanel(
                    arguments: call.arguments,
                    result: result
                )
            } else if call.method == "atomicCommitTemporaryFile" {
                self.atomicCommitTemporaryFile(
                    arguments: call.arguments,
                    result: result
                )
            } else if call.method == "authorizePath" {
                self.authorizeUnscopedPath(
                    arguments: call.arguments,
                    result: result
                )
            } else if call.method == "revealInFinder" {
                self.revealInFinder(arguments: call.arguments, result: result)
            } else {
                result(FlutterMethodNotImplemented)
            }
        }
    }

    /// 命令行字符串不携带 Powerbox 文件 grant；先复用目录 bookmark，
    /// 否则要求用户确认精确父目录，再把路径交给 Dart。
    private func authorizeUnscopedPath(
        arguments: Any?,
        result: @escaping FlutterResult
    ) {
        let generation = beginOpenRequest()
        guard let path = XPhotoChannelArguments.path(from: arguments) else {
            result(FlutterError(
                code: "INVALID_ARG",
                message: "缺少要打开的图片路径",
                details: nil
            ))
            return
        }

        guard let request = XPhotoUnscopedOpenRequest(path: path) else {
            result(FlutterError(
                code: "UNSUPPORTED_FILE",
                message: "请选择受支持的图片",
                details: path
            ))
            return
        }

        switch request {
        case let .directory(directoryURL):
            if reuseDirectorySecurityScope(
                directoryURL,
                releasingGrantedFiles: []
            ) {
                result(directoryURL.path)
                return
            }
            showUnscopedDirectoryAuthorizationPanel(
                directoryURL,
                generation: generation,
                result: result
            )
        case let .image(imageRequest):
            if reuseDirectorySecurityScope(
                imageRequest.directoryURL,
                releasingGrantedFiles: []
            ) {
                result(imageRequest.fileURL.path)
                return
            }

            let selection = XPhotoOpenSelection(
                kind: .images,
                urls: [imageRequest.fileURL],
                anchorPath: imageRequest.fileURL.path
            )
            guard let authorization = XPhotoImageDirectoryAuthorization(
                selection: selection
            ) else {
                result(nil)
                return
            }
            showSingleImageDirectoryAuthorizationPanel(
                authorization,
                generation: generation,
                onAuthorized: { authorizedPath in result(authorizedPath) },
                onCancelled: { _ in result(nil) }
            )
        }
    }

    private func showOpenPanel(result: @escaping FlutterResult) {
        let generation = beginOpenRequest()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        panel.allowedContentTypes = xPhotoSupportedImageTypes

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else {
                result(nil)
                return
            }
            guard let self,
                  self.openRequestGeneration.isCurrent(generation) else {
                XPhotoSecurityScopeState.releaseGrantedBatch(
                    [url],
                    stopAccessing: { $0.stopAccessingSecurityScopedResource() }
                )
                result(nil)
                return
            }
            guard XPhotoFileSupport.isSupportedSelection(url) else {
                XPhotoSecurityScopeState.releaseGrantedBatch(
                    [url],
                    stopAccessing: { $0.stopAccessingSecurityScopedResource() }
                )
                result(FlutterError(
                    code: "UNSUPPORTED_FILE",
                    message: "请选择受支持的图片或文件夹",
                    details: nil
                ))
                return
            }

            let isDirectory = XPhotoFileSupport.isDirectorySelection(url)
            let directoryAuthorized: Bool
            if isDirectory {
                self.retainGrantedSecurityScopedResources(
                    [url],
                    directoryURLs: [url],
                    persistDirectoryBookmarksFor: [url]
                )
                directoryAuthorized = true
            } else {
                directoryAuthorized = self.retainOpenedImageSecurityScope(url)
            }
            result(url.path)
            if !isDirectory, !directoryAuthorized {
                self.requestImageDirectoryAuthorization(
                    for: url,
                    generation: generation
                )
            }
        }
    }

    private func showPngSavePanel(
        arguments: Any?,
        result: @escaping FlutterResult
    ) {
        guard let suggestion = XPhotoChannelArguments.pngSaveSuggestion(
            from: arguments
        ) else {
            result(FlutterError(
                code: "INVALID_ARG",
                message: "缺少有效的 PNG 建议保存路径",
                details: nil
            ))
            return
        }

        let panel = NSSavePanel()
        panel.title = "另存为 PNG"
        panel.prompt = "保存"
        panel.allowedContentTypes = [.png]
        panel.isExtensionHidden = false
        panel.canSelectHiddenExtension = false
        panel.canCreateDirectories = true
        panel.directoryURL = suggestion.directoryURL
        panel.nameFieldStringValue = suggestion.fileName

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else {
                result(nil)
                return
            }
            guard url.pathExtension.lowercased() == "png" else {
                url.stopAccessingSecurityScopedResource()
                result(FlutterError(
                    code: "INVALID_DESTINATION",
                    message: "请选择 PNG 保存路径",
                    details: url.path
                ))
                return
            }
            guard let self else {
                url.stopAccessingSecurityScopedResource()
                result(nil)
                return
            }

            // NSSavePanel 的 Powerbox grant 针对目标文件。单独保留它，避免
            // 另存操作替换当前原图/目录的读取 scope；下次另存或退出时释放。
            _ = self.saveSecurityScope.retainGrantedBatch(
                [url],
                stopAccessing: { $0.stopAccessingSecurityScopedResource() }
            )
            result(url.standardizedFileURL.path)
        }
    }

    private func atomicCommitTemporaryFile(
        arguments: Any?,
        result: @escaping FlutterResult
    ) {
        guard let request = XPhotoChannelArguments.atomicCommitRequest(
            from: arguments
        ) else {
            result(FlutterError(
                code: "INVALID_ARG",
                message: "缺少有效的临时文件或目标文件路径",
                details: nil
            ))
            return
        }

        xPhotoIOQueue.async {
            do {
                try XPhotoAtomicFileCommit.commit(request)
                DispatchQueue.main.async { result(nil) }
            } catch let error as XPhotoAtomicCommitError {
                let code = error == .conflict
                    ? "TARGET_EXISTS"
                    : "COMMIT_FAILED"
                DispatchQueue.main.async {
                    result(FlutterError(
                        code: code,
                        message: error.message,
                        details: request.targetURL.path
                    ))
                }
            } catch {
                DispatchQueue.main.async {
                    result(FlutterError(
                        code: "COMMIT_FAILED",
                        message: "无法提交临时文件：\(error.localizedDescription)",
                        details: request.targetURL.path
                    ))
                }
            }
        }
    }

    private func showEmptySelectionPanel(result: @escaping FlutterResult) {
        let generation = beginOpenRequest()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true
        panel.allowedContentTypes = xPhotoSupportedImageTypes

        panel.begin { [weak self] response in
            guard response == .OK else {
                result(nil)
                return
            }
            let urls = panel.urls
            guard let self,
                  self.openRequestGeneration.isCurrent(generation) else {
                XPhotoSecurityScopeState.releaseGrantedBatch(
                    urls,
                    stopAccessing: { $0.stopAccessingSecurityScopedResource() }
                )
                result(nil)
                return
            }
            let selection = XPhotoOpenSelectionValidator.validateGranted(
                urls,
                stopRejectedAccess: { $0.stopAccessingSecurityScopedResource() }
            )
            switch selection {
            case let .failure(error):
                result(FlutterError(code: error.code, message: error.message, details: nil))
            case let .success(selection):
                self.discardDeferredSelection()
                self.retainOpenSelection(selection)
                result(selection.channelValue)
            }
        }
    }

    private func requestImageDirectoryAuthorization(
        for fileURL: URL,
        generation: Int
    ) {
        let selection = XPhotoOpenSelection(
            kind: .images,
            urls: [fileURL],
            anchorPath: fileURL.path
        )
        guard let authorization = XPhotoImageDirectoryAuthorization(
            selection: selection
        ) else {
            return
        }

        showSingleImageDirectoryAuthorizationPanel(
            authorization,
            generation: generation,
            onAuthorized: { [weak self] path in
                guard let self,
                      self.openRequestGeneration.isCurrent(generation),
                      self.isDartReady,
                      let channel = self.fileOpenChannel else {
                    return
                }
                channel.invokeMethod("directoryAuthorized", arguments: path)
            },
            onCancelled: { [weak self] path in
                guard let self,
                      self.openRequestGeneration.isCurrent(generation) else {
                    return
                }
                self.sendDirectoryAuthorizationCancelled(path: path)
            }
        )
    }

    /// 命令行目录没有隐式 grant。只接受目标目录本身，避免返回一个
    /// 尚未建立 security scope 的裸路径。
    private func showUnscopedDirectoryAuthorizationPanel(
        _ directoryURL: URL,
        generation: Int,
        result: @escaping FlutterResult
    ) {
        let panel = NSOpenPanel()
        directoryAuthorizationPanel = panel
        panel.title = "授权要打开的文件夹"
        panel.message = "请选择“\(directoryURL.lastPathComponent)”以允许 XPhoto 浏览其中的图片"
        panel.prompt = "授权并打开"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.resolvesAliases = true
        panel.allowedContentTypes = [.folder]
        panel.directoryURL = directoryURL

        panel.begin { [weak self] response in
            let grantedURL = response == .OK ? panel.url : nil
            guard let self else {
                grantedURL?.stopAccessingSecurityScopedResource()
                result(nil)
                return
            }
            guard self.openRequestGeneration.isCurrent(generation) else {
                grantedURL?.stopAccessingSecurityScopedResource()
                result(nil)
                return
            }
            self.directoryAuthorizationPanel = nil

            guard let grantedURL else {
                result(nil)
                return
            }
            guard XPhotoFileSupport.isSameDirectory(grantedURL, directoryURL) else {
                grantedURL.stopAccessingSecurityScopedResource()
                result(FlutterError(
                    code: "WRONG_DIRECTORY",
                    message: "请选择指定文件夹“\(directoryURL.lastPathComponent)”",
                    details: nil
                ))
                return
            }

            self.retainGrantedSecurityScopedResources(
                [grantedURL],
                directoryURLs: [grantedURL],
                persistDirectoryBookmarksFor: [grantedURL]
            )
            result(directoryURL.path)
        }
    }

    /// 单图父目录授权。普通入口取消时保留已有文件 scope；命令行入口
    /// 没有文件 grant，只有授权成功后才会把路径返回 Dart。
    private func showSingleImageDirectoryAuthorizationPanel(
        _ authorization: XPhotoImageDirectoryAuthorization,
        generation: Int,
        onAuthorized: @escaping (String) -> Void,
        onCancelled: @escaping (String) -> Void
    ) {
        let panel = NSOpenPanel()
        directoryAuthorizationPanel = panel
        panel.title = "授权图片所在文件夹"
        panel.message = authorization.instructionMessage
        panel.prompt = "授权并浏览"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.resolvesAliases = true
        panel.allowedContentTypes = [.folder]
        panel.directoryURL = authorization.initialDirectoryURL

        panel.begin { [weak self] response in
            guard let self else {
                if response == .OK, let url = panel.url {
                    url.stopAccessingSecurityScopedResource()
                }
                onCancelled(authorization.selection.anchorPath!)
                return
            }
            guard self.openRequestGeneration.isCurrent(generation) else {
                if response == .OK, let url = panel.url {
                    url.stopAccessingSecurityScopedResource()
                }
                // 普通文件入口的 closure 会忽略 stale generation；命令行
                // 入口借此完成仍在等待的 MethodChannel result(nil)。
                onCancelled(authorization.selection.anchorPath!)
                return
            }
            self.directoryAuthorizationPanel = nil

            guard response == .OK, let grantedURL = panel.url else {
                onCancelled(authorization.selection.anchorPath!)
                return
            }
            guard XPhotoFileSupport.isSameDirectory(
                grantedURL, authorization.commonParentURL
            ) else {
                grantedURL.stopAccessingSecurityScopedResource()
                onCancelled(authorization.selection.anchorPath!)
                return
            }

            self.retainGrantedSecurityScopedResources(
                [grantedURL],
                directoryURLs: [grantedURL],
                persistDirectoryBookmarksFor: [grantedURL]
            )
            onAuthorized(authorization.selection.anchorPath!)
        }
    }

    private func sendDirectoryAuthorizationCancelled(path: String) {
        guard isDartReady, let channel = fileOpenChannel else {
            pendingDirectoryAuthorizationCancelledPath = path
            return
        }
        channel.invokeMethod("directoryAuthorizationCancelled", arguments: path)
    }

    private func revealInFinder(arguments: Any?, result: @escaping FlutterResult) {
        guard let path = XPhotoChannelArguments.path(from: arguments) else {
            result(FlutterError(
                code: "INVALID_ARG",
                message: "缺少要在 Finder 中显示的文件路径",
                details: nil
            ))
            return
        }
        guard let url = XPhotoFinderReveal.existingFileURL(for: path) else {
            result(FlutterError(
                code: "FILE_NOT_FOUND",
                message: "找不到要在 Finder 中显示的文件",
                details: path
            ))
            return
        }

        NSWorkspace.shared.activateFileViewerSelecting([url])
        result(nil)
    }
}

// ── Platform Channel 注册 ──
extension FlutterViewController {
    func setupMethodChannels() {
        setupImageIOChannel()
        setupClipboardChannel()
        setupTrashChannel()
        setupFileOpenChannel()
    }

    // MARK: - 剪贴板
    func setupClipboardChannel() {
        let channel = FlutterMethodChannel(
            name: "xphoto/clipboard",
            binaryMessenger: engine.binaryMessenger
        )

        channel.setMethodCallHandler { call, result in
            switch call.method {
            case "copyImage":
                guard let path = XPhotoChannelArguments.path(from: call.arguments) else {
                    result(FlutterError(code: "INVALID_ARG", message: "path required", details: nil))
                    return
                }
                xPhotoIOQueue.async {
                    let pngData = autoreleasepool {
                        self.clipboardPNGData(path: path)
                    }
                    DispatchQueue.main.async {
                        guard let pngData else {
                            result(FlutterError(
                                code: "COPY_FAILED",
                                message: "无法读取或解码图片",
                                details: nil
                            ))
                            return
                        }
                        guard self.copyPNGDataToPasteboard(pngData) else {
                            result(FlutterError(
                                code: "COPY_FAILED",
                                message: "无法写入系统剪贴板",
                                details: nil
                            ))
                            return
                        }
                        result(true)
                    }
                }

            case "copyImageBytes":
                guard let sourceData = XPhotoChannelArguments.imageBytes(
                    from: call.arguments
                ) else {
                    result(FlutterError(code: "INVALID_ARG", message: "bytes required", details: nil))
                    return
                }
                xPhotoIOQueue.async {
                    let pngData = autoreleasepool {
                        self.clipboardPNGData(data: sourceData)
                    }
                    DispatchQueue.main.async {
                        guard let pngData else {
                            result(FlutterError(
                                code: "COPY_FAILED",
                                message: "无法解码图片数据",
                                details: nil
                            ))
                            return
                        }
                        guard self.copyPNGDataToPasteboard(pngData) else {
                            result(FlutterError(
                                code: "COPY_FAILED",
                                message: "无法写入系统剪贴板",
                                details: nil
                            ))
                            return
                        }
                        result(true)
                    }
                }

            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    private func clipboardPNGData(path: String) -> Data? {
        guard let source = CGImageSourceCreateWithURL(
            URL(fileURLWithPath: path) as CFURL,
            nil
        ) else {
            return nil
        }
        return normalizedPNGData(from: source)
    }

    private func clipboardPNGData(data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return normalizedPNGData(from: source)
    }

    private func copyPNGDataToPasteboard(_ data: Data) -> Bool {
        let item = NSPasteboardItem()
        guard item.setData(data, forType: .png) else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    // MARK: - 图片解码（HEIC/HEIF）
    func setupImageIOChannel() {
        let channel = FlutterMethodChannel(
            name: "xphoto/image_io",
            binaryMessenger: engine.binaryMessenger
        )

        channel.setMethodCallHandler { call, result in
            switch call.method {
            case "decodeSize":
                guard let path = XPhotoChannelArguments.path(from: call.arguments) else {
                    result(FlutterError(code: "INVALID_ARG", message: "path required", details: nil))
                    return
                }
                xPhotoIOQueue.async {
                    let sizeInfo = autoreleasepool {
                        self.decodeImageSize(path: path)
                    }
                    DispatchQueue.main.async {
                        if let sizeInfo {
                            result(sizeInfo)
                        } else {
                            result(FlutterError(
                                code: "DECODE_FAIL",
                                message: "无法读取图片尺寸",
                                details: nil
                            ))
                        }
                    }
                }

            case "decode":
                guard let path = XPhotoChannelArguments.path(from: call.arguments) else {
                    result(FlutterError(code: "INVALID_ARG", message: "path required", details: nil))
                    return
                }
                xPhotoIOQueue.async {
                    let data = autoreleasepool {
                        self.decodeImageToPNG(path: path)
                    }
                    DispatchQueue.main.async {
                        if let data {
                            result(FlutterStandardTypedData(bytes: data))
                        } else {
                            result(FlutterError(
                                code: "DECODE_FAIL",
                                message: "无法解码图片",
                                details: nil
                            ))
                        }
                    }
                }

            case "decodeThumbnail":
                guard let request = XPhotoChannelArguments.thumbnailRequest(
                    from: call.arguments
                ) else {
                    result(FlutterError(
                        code: "INVALID_ARG",
                        message: "path and positive maxWidth/maxHeight required",
                        details: nil
                    ))
                    return
                }
                xPhotoIOQueue.async {
                    let data = autoreleasepool {
                        self.decodeThumbnailToPNG(
                            path: request.path,
                            maxWidth: request.maxWidth,
                            maxHeight: request.maxHeight
                        )
                    }
                    DispatchQueue.main.async {
                        if let data {
                            result(FlutterStandardTypedData(bytes: data))
                        } else {
                            result(FlutterError(
                                code: "DECODE_FAIL",
                                message: "无法生成图片缩略图",
                                details: nil
                            ))
                        }
                    }
                }

            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    func decodeImageSize(path: String) -> [String: Any]? {
        guard let source = CGImageSourceCreateWithURL(
            URL(fileURLWithPath: path) as CFURL,
            nil
        ), let size = orientedPixelSize(of: source) else {
            return nil
        }
        return [
            "width": size.width,
            "height": size.height,
        ]
    }

    func decodeImageToPNG(path: String) -> Data? {
        guard let source = CGImageSourceCreateWithURL(
            URL(fileURLWithPath: path) as CFURL,
            nil
        ) else {
            return nil
        }
        return normalizedPNGData(from: source)
    }

    func decodeThumbnailToPNG(path: String, maxWidth: Int, maxHeight: Int) -> Data? {
        guard let source = CGImageSourceCreateWithURL(
            URL(fileURLWithPath: path) as CFURL,
            nil
        ), let size = orientedPixelSize(of: source) else {
            return nil
        }

        let scale = min(
            1,
            min(
                Double(maxWidth) / Double(size.width),
                Double(maxHeight) / Double(size.height)
            )
        )
        let maxPixelSize = max(
            1,
            Int((Double(max(size.width, size.height)) * scale).rounded(.down))
        )
        guard let image = createOrientedImage(
            from: source,
            maxPixelSize: maxPixelSize
        ) else {
            return nil
        }
        return pngData(from: image)
    }

    private func normalizedPNGData(from source: CGImageSource) -> Data? {
        guard let size = orientedPixelSize(of: source),
              let image = createOrientedImage(
                from: source,
                maxPixelSize: max(size.width, size.height)
              ) else {
            return nil
        }
        return pngData(from: image)
    }

    private func orientedPixelSize(of source: CGImageSource) -> (
        width: Int,
        height: Int
    )? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(
            source,
            0,
            nil
        ) as? [CFString: Any],
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
        width > 0,
        height > 0 else {
            return nil
        }

        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (5...8).contains(orientation)
            ? (width: height, height: width)
            : (width: width, height: height)
    }

    private func createOrientedImage(
        from source: CGImageSource,
        maxPixelSize: Int
    ) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            options as CFDictionary
        )
    }

    private func pngData(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    // MARK: - 废纸篓
    func setupTrashChannel() {
        let channel = FlutterMethodChannel(
            name: "xphoto/trash",
            binaryMessenger: engine.binaryMessenger
        )

        channel.setMethodCallHandler { call, result in
            switch call.method {
            case "moveToTrash":
                guard let path = XPhotoChannelArguments.path(from: call.arguments) else {
                    result(FlutterError(code: "INVALID_ARG", message: "path required", details: nil))
                    return
                }
                xPhotoIOQueue.async {
                    let success = autoreleasepool {
                        self.moveToTrash(path: path)
                    }
                    DispatchQueue.main.async {
                        result(success)
                    }
                }

            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    func moveToTrash(path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        var targetURL: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &targetURL)
            return true
        } catch {
            NSLog("XPhoto failed to move item to Trash: %@", error.localizedDescription)
            return false
        }
    }

    // MARK: - 文件打开通知
    func setupFileOpenChannel() {
        (NSApplication.shared.delegate as? AppDelegate)?.setupFileOpenChannel(self)
    }
}
