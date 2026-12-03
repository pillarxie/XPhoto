import Cocoa
import FlutterMacOS
import XCTest
@testable import XPhoto

class RunnerTests: XCTestCase {
  private var temporaryDirectory: URL!

  override func setUpWithError() throws {
    temporaryDirectory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: temporaryDirectory,
      withIntermediateDirectories: true
    )
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: temporaryDirectory)
    temporaryDirectory = nil
  }

  func testSupportedImageExtensionsAreCaseInsensitive() throws {
    for fileName in ["a.jpg", "b.JPEG", "c.png", "d.GIF", "e.bmp",
                     "f.WEBP", "g.heic", "h.HEIF"] {
      let url = temporaryDirectory.appendingPathComponent(fileName)
      XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: Data()))
      XCTAssertTrue(XPhotoFileSupport.isSupportedSelection(url), fileName)
    }
  }

  func testDirectoriesAreSupportedWithoutEnumeratingTheirContents() {
    XCTAssertTrue(XPhotoFileSupport.isSupportedSelection(temporaryDirectory))
  }

  func testUnsupportedAndMissingFilesAreRejected() throws {
    let textFile = temporaryDirectory.appendingPathComponent("notes.txt")
    XCTAssertTrue(FileManager.default.createFile(atPath: textFile.path, contents: Data()))
    XCTAssertFalse(XPhotoFileSupport.isSupportedSelection(textFile))
    XCTAssertFalse(
      XPhotoFileSupport.isSupportedSelection(
        temporaryDirectory.appendingPathComponent("missing.png")
      )
    )
  }

  func testOpenSelectionAcceptsImagesFromOneDirectoryInOriginalOrder() throws {
    let first = temporaryDirectory.appendingPathComponent("b.png")
    let second = temporaryDirectory.appendingPathComponent("a.jpg")
    XCTAssertTrue(FileManager.default.createFile(atPath: first.path, contents: Data()))
    XCTAssertTrue(FileManager.default.createFile(atPath: second.path, contents: Data()))

    var stopped: [URL] = []
    let result = XPhotoOpenSelectionValidator.validateGranted(
      [first, second],
      stopRejectedAccess: { stopped.append($0) }
    )
    guard case let .success(selection) = result else {
      return XCTFail("Expected a valid image selection")
    }
    XCTAssertEqual(selection.kind, .images)
    XCTAssertEqual(selection.urls, [first, second])
    XCTAssertEqual(selection.channelValue["kind"] as? String, "images")
    XCTAssertEqual(
      selection.channelValue["paths"] as? [String],
      [first.path, second.path]
    )
    XCTAssertEqual(selection.anchorPath, first.path)
    XCTAssertEqual(selection.channelValue["anchorPath"] as? String, first.path)
    XCTAssertTrue(stopped.isEmpty)
  }

  func testOpenSelectionAcceptsMultipleDirectories() throws {
    let first = temporaryDirectory.appendingPathComponent("first", isDirectory: true)
    let second = temporaryDirectory.appendingPathComponent("second", isDirectory: true)
    try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)

    var stopped: [URL] = []
    let result = XPhotoOpenSelectionValidator.validateGranted(
      [first, second],
      stopRejectedAccess: { stopped.append($0) }
    )
    guard case let .success(selection) = result else {
      return XCTFail("Expected a valid directory selection")
    }
    XCTAssertEqual(selection.kind, .directories)
    XCTAssertEqual(selection.urls, [first, second])
    XCTAssertNil(selection.anchorPath)
    XCTAssertNil(selection.channelValue["anchorPath"])
    XCTAssertNil(XPhotoImageDirectoryAuthorization(selection: selection))
    XCTAssertTrue(stopped.isEmpty)
  }

  func testImageDirectoryAuthorizationSuccessReplacesOnlyTheActiveBatch() throws {
    let first = temporaryDirectory.appendingPathComponent("first.png")
    let second = temporaryDirectory.appendingPathComponent("second.jpg")
    XCTAssertTrue(FileManager.default.createFile(atPath: first.path, contents: Data()))
    XCTAssertTrue(FileManager.default.createFile(atPath: second.path, contents: Data()))
    guard case let .success(selection) =
      XPhotoOpenSelectionValidator.validate([first, second]),
      let authorization = XPhotoImageDirectoryAuthorization(selection: selection) else {
      return XCTFail("Expected an image-directory authorization")
    }

    let previous = temporaryDirectory
      .deletingLastPathComponent()
      .appendingPathComponent("previous", isDirectory: true)
    var state = XPhotoSecurityScopeState()
    var stopped: [URL] = []
    XCTAssertTrue(state.retainGrantedBatch(
      [previous],
      stopAccessing: { stopped.append($0) }
    ))

    let outcome = authorization.resolve(
      grantedDirectoryURL: temporaryDirectory,
      stopAccessing: { stopped.append($0) }
    )
    guard case let .authorized(directoryURL, authorizedSelection) = outcome else {
      return XCTFail("Expected the common parent to be authorized")
    }
    XCTAssertEqual(directoryURL, temporaryDirectory)
    XCTAssertEqual(authorizedSelection, selection)
    XCTAssertEqual(stopped, [first, second])
    XCTAssertEqual(state.activeURLs, [previous])

    XCTAssertTrue(state.retainGrantedBatch(
      [directoryURL],
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(state.activeURLs, [directoryURL])
    XCTAssertEqual(stopped, [first, second, previous])

    state.release { stopped.append($0) }
    XCTAssertEqual(stopped, [first, second, previous, directoryURL])
  }

  func testImageDirectoryAuthorizationStartsInsideTheRequestedDirectory() throws {
    let image = temporaryDirectory.appendingPathComponent("image.png")
    XCTAssertTrue(FileManager.default.createFile(atPath: image.path, contents: Data()))
    guard case let .success(selection) =
      XPhotoOpenSelectionValidator.validate([image]),
      let authorization = XPhotoImageDirectoryAuthorization(selection: selection) else {
      return XCTFail("Expected an image-directory authorization")
    }

    XCTAssertEqual(authorization.commonParentURL, temporaryDirectory)
    XCTAssertEqual(
      authorization.initialDirectoryURL,
      temporaryDirectory.standardizedFileURL
    )
  }

  func testImageDirectoryAuthorizationInitialDirectoryStaysAtRoot() {
    let image = URL(fileURLWithPath: "/image.png")
    let selection = XPhotoOpenSelection(
      kind: .images,
      urls: [image],
      anchorPath: image.path
    )
    guard let authorization = XPhotoImageDirectoryAuthorization(
      selection: selection
    ) else {
      return XCTFail("Expected an image-directory authorization")
    }

    XCTAssertEqual(authorization.commonParentURL.path, "/")
    XCTAssertEqual(authorization.initialDirectoryURL.path, "/")
  }

  func testImageDirectoryAuthorizationCancelKeepsThePreviousActiveBatch() throws {
    let image = temporaryDirectory.appendingPathComponent("image.png")
    XCTAssertTrue(FileManager.default.createFile(atPath: image.path, contents: Data()))
    guard case let .success(selection) =
      XPhotoOpenSelectionValidator.validate([image]),
      let authorization = XPhotoImageDirectoryAuthorization(selection: selection) else {
      return XCTFail("Expected an image-directory authorization")
    }

    let previous = temporaryDirectory
      .deletingLastPathComponent()
      .appendingPathComponent("previous", isDirectory: true)
    var state = XPhotoSecurityScopeState()
    var stopped: [URL] = []
    XCTAssertTrue(state.retainGrantedBatch(
      [previous],
      stopAccessing: { stopped.append($0) }
    ))

    XCTAssertEqual(
      authorization.resolve(
        grantedDirectoryURL: nil,
        stopAccessing: { stopped.append($0) }
      ),
      .cancelled
    )
    XCTAssertEqual(stopped, [image])
    XCTAssertEqual(state.activeURLs, [previous])
  }

  func testImageDirectoryAuthorizationWrongFolderReleasesAllPendingGrants() throws {
    let image = temporaryDirectory.appendingPathComponent("image.png")
    let wrongDirectory = temporaryDirectory.appendingPathComponent(
      "wrong",
      isDirectory: true
    )
    XCTAssertTrue(FileManager.default.createFile(atPath: image.path, contents: Data()))
    try FileManager.default.createDirectory(
      at: wrongDirectory,
      withIntermediateDirectories: true
    )
    guard case let .success(selection) =
      XPhotoOpenSelectionValidator.validate([image]),
      let authorization = XPhotoImageDirectoryAuthorization(selection: selection) else {
      return XCTFail("Expected an image-directory authorization")
    }
    var stopped: [URL] = []

    XCTAssertEqual(
      authorization.resolve(
        grantedDirectoryURL: wrongDirectory,
        stopAccessing: { stopped.append($0) }
      ),
      .wrongDirectory(message: "请选择“\(temporaryDirectory.lastPathComponent)”文件夹以加载同目录图片")
    )
    XCTAssertEqual(stopped, [wrongDirectory, image])
  }

  func testImageDirectoryAuthorizationAcceptsTheSameDirectoryThroughASymlink() throws {
    let directory = temporaryDirectory.appendingPathComponent("actual", isDirectory: true)
    let alias = temporaryDirectory.appendingPathComponent("alias", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
    let image = alias.appendingPathComponent("image.png")
    let selection = XPhotoOpenSelection(kind: .images, urls: [image], anchorPath: image.path)
    let authorization = try XCTUnwrap(XPhotoImageDirectoryAuthorization(selection: selection))
    var stopped: [URL] = []

    XCTAssertEqual(
      authorization.resolve(
        grantedDirectoryURL: directory,
        stopAccessing: { stopped.append($0) }
      ),
      .authorized(directoryURL: directory, selection: selection)
    )
    XCTAssertEqual(stopped, [image])
  }

  func testOpenSelectionRejectsMixedImagesAndDirectories() throws {
    let image = temporaryDirectory.appendingPathComponent("image.png")
    let directory = temporaryDirectory.appendingPathComponent("folder", isDirectory: true)
    XCTAssertTrue(FileManager.default.createFile(atPath: image.path, contents: Data()))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

    guard case .failure(.mixedKinds) =
      XPhotoOpenSelectionValidator.validate([image, directory]) else {
      return XCTFail("Expected a mixed-selection failure")
    }
    XCTAssertEqual(
      XPhotoOpenSelectionValidationError.mixedKinds.message,
      "图片和文件夹不能同时选择，请分开打开"
    )
  }

  func testOpenSelectionRejectsImagesFromDifferentDirectories() throws {
    let firstDirectory = temporaryDirectory.appendingPathComponent("first", isDirectory: true)
    let secondDirectory = temporaryDirectory.appendingPathComponent("second", isDirectory: true)
    try FileManager.default.createDirectory(at: firstDirectory, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: secondDirectory, withIntermediateDirectories: true)
    let first = firstDirectory.appendingPathComponent("first.png")
    let second = secondDirectory.appendingPathComponent("second.jpg")
    XCTAssertTrue(FileManager.default.createFile(atPath: first.path, contents: Data()))
    XCTAssertTrue(FileManager.default.createFile(atPath: second.path, contents: Data()))

    guard case .failure(.imagesFromDifferentDirectories) =
      XPhotoOpenSelectionValidator.validate([first, second]) else {
      return XCTFail("Expected a different-directory failure")
    }
  }

  func testOpenSelectionRejectsUnsupportedItems() throws {
    let unsupported = temporaryDirectory.appendingPathComponent("notes.txt")
    XCTAssertTrue(
      FileManager.default.createFile(atPath: unsupported.path, contents: Data())
    )

    guard case .failure(.invalidItem) =
      XPhotoOpenSelectionValidator.validate([unsupported]) else {
      return XCTFail("Expected an invalid-item failure")
    }
  }

  func testRejectedMixedSelectionReleasesEveryGrantedURL() throws {
    let image = temporaryDirectory.appendingPathComponent("image.png")
    let directory = temporaryDirectory.appendingPathComponent("folder", isDirectory: true)
    XCTAssertTrue(FileManager.default.createFile(atPath: image.path, contents: Data()))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var stopped: [URL] = []

    guard case .failure(.mixedKinds) =
      XPhotoOpenSelectionValidator.validateGranted(
        [image, directory],
        stopRejectedAccess: { stopped.append($0) }
      ) else {
      return XCTFail("Expected a mixed-selection failure")
    }
    XCTAssertEqual(stopped, [image, directory])
  }

  func testRejectedSelectionDoesNotReplaceThePreviousActiveBatch() throws {
    let active = temporaryDirectory.appendingPathComponent("active.png")
    let rejectedImage = temporaryDirectory.appendingPathComponent("image.png")
    let rejectedDirectory = temporaryDirectory.appendingPathComponent(
      "folder",
      isDirectory: true
    )
    XCTAssertTrue(
      FileManager.default.createFile(atPath: rejectedImage.path, contents: Data())
    )
    try FileManager.default.createDirectory(
      at: rejectedDirectory,
      withIntermediateDirectories: true
    )
    var state = XPhotoSecurityScopeState()
    var stopped: [URL] = []
    XCTAssertTrue(state.retainGrantedBatch(
      [active],
      stopAccessing: { stopped.append($0) }
    ))

    guard case .failure(.mixedKinds) =
      XPhotoOpenSelectionValidator.validateGranted(
        [rejectedImage, rejectedDirectory],
        stopRejectedAccess: { stopped.append($0) }
      ) else {
      return XCTFail("Expected a mixed-selection failure")
    }

    XCTAssertEqual(state.activeURLs, [active])
    XCTAssertEqual(stopped, [rejectedImage, rejectedDirectory])
  }

  func testRejectedDifferentDirectoryImagesReleaseEveryGrantedURL() throws {
    let firstDirectory = temporaryDirectory.appendingPathComponent("first", isDirectory: true)
    let secondDirectory = temporaryDirectory.appendingPathComponent("second", isDirectory: true)
    try FileManager.default.createDirectory(at: firstDirectory, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: secondDirectory, withIntermediateDirectories: true)
    let first = firstDirectory.appendingPathComponent("first.png")
    let second = secondDirectory.appendingPathComponent("second.jpg")
    XCTAssertTrue(FileManager.default.createFile(atPath: first.path, contents: Data()))
    XCTAssertTrue(FileManager.default.createFile(atPath: second.path, contents: Data()))
    var stopped: [URL] = []

    guard case .failure(.imagesFromDifferentDirectories) =
      XPhotoOpenSelectionValidator.validateGranted(
        [first, second],
        stopRejectedAccess: { stopped.append($0) }
      ) else {
      return XCTFail("Expected a different-directory failure")
    }
    XCTAssertEqual(stopped, [first, second])
  }

  func testRejectedInvalidSelectionReleasesEveryGrantedURL() throws {
    let unsupported = temporaryDirectory.appendingPathComponent("notes.txt")
    XCTAssertTrue(
      FileManager.default.createFile(atPath: unsupported.path, contents: Data())
    )
    var stopped: [URL] = []

    guard case .failure(.invalidItem) =
      XPhotoOpenSelectionValidator.validateGranted(
        [unsupported],
        stopRejectedAccess: { stopped.append($0) }
      ) else {
      return XCTFail("Expected an invalid-item failure")
    }
    XCTAssertEqual(stopped, [unsupported])
  }

  func testRejectedGrantedSelectionDeduplicatesStandardizedPathsBeforeRelease() throws {
    let nested = temporaryDirectory.appendingPathComponent("nested", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    let unsupported = temporaryDirectory.appendingPathComponent("notes.txt")
    let sameFile = URL(
      fileURLWithPath: nested.appendingPathComponent("../notes.txt").path
    )
    XCTAssertTrue(
      FileManager.default.createFile(atPath: unsupported.path, contents: Data())
    )
    XCTAssertEqual(
      unsupported.standardizedFileURL.path,
      sameFile.standardizedFileURL.path
    )
    var stopped: [URL] = []

    guard case .failure(.invalidItem) =
      XPhotoOpenSelectionValidator.validateGranted(
        [unsupported, sameFile, unsupported],
        stopRejectedAccess: { stopped.append($0) }
      ) else {
      return XCTFail("Expected an invalid-item failure")
    }
    XCTAssertEqual(stopped, [unsupported])
  }

  func testBookmarkDataCanBeResolvedForTemporaryFile() throws {
    let file = temporaryDirectory.appendingPathComponent("bookmark.png")
    XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data()))

    let data = try XPhotoBookmark.makeData(for: file, options: [])
    let resolution = try XPhotoBookmark.resolve(data, options: [])

    XCTAssertFalse(data.isEmpty)
    XCTAssertEqual(resolution.url.standardizedFileURL, file.standardizedFileURL)
    XCTAssertFalse(resolution.isStale)
    XCTAssertFalse(resolution.needsRefresh)
  }

  func testBookmarkRefreshDecisionTracksStaleState() {
    let current = XPhotoBookmarkResolution(url: temporaryDirectory, isStale: false)
    let stale = XPhotoBookmarkResolution(url: temporaryDirectory, isStale: true)

    XCTAssertFalse(current.needsRefresh)
    XCTAssertTrue(stale.needsRefresh)
  }

  func testGrantedBatchDoesNotStartAndStopsEachReplacedOrReleasedURL() {
    let first = temporaryDirectory.appendingPathComponent("first.png")
    let second = temporaryDirectory.appendingPathComponent("second.png")
    let third = temporaryDirectory.appendingPathComponent("third.png")
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.retainGrantedBatch(
      [first, second, first],
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(state.activeURL, first)
    XCTAssertEqual(state.activeURLs, [first, second])
    XCTAssertTrue(state.explicitlyStartedURLs.isEmpty)
    XCTAssertTrue(stopped.isEmpty)

    XCTAssertTrue(state.retainGrantedBatch(
      [second, third],
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(state.activeURL, second)
    XCTAssertEqual(state.activeURLs, [second, third])
    XCTAssertTrue(state.explicitlyStartedURLs.isEmpty)
    // second 与新批次重叠，新选择仍已获得新的隐式授权，
    // 因此旧批次的 first/second 都应各 stop 一次。
    XCTAssertEqual(stopped, [first, second])

    state.release { stopped.append($0) }
    XCTAssertNil(state.activeURL)
    XCTAssertTrue(state.activeURLs.isEmpty)
    XCTAssertEqual(stopped, [first, second, second, third])
  }

  func testGrantedFileDoesNotDowngradeCoveringDirectoryScope() {
    let directory = temporaryDirectory.standardizedFileURL
    let file = directory.appendingPathComponent("next.png")
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.retainGrantedBatch(
      [directory],
      directoryURLs: [directory],
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(
      state.retainGrantedFile(file, stopAccessing: { stopped.append($0) }),
      .coveredByDirectory
    )

    XCTAssertEqual(state.activeURLs, [directory])
    XCTAssertEqual(state.activeDirectoryURL, directory)
    XCTAssertTrue(state.coversDirectory(directory))
    XCTAssertEqual(stopped, [file])
  }

  func testGrantedFileFromAnotherDirectoryReplacesOldDirectoryScope() {
    let directory = temporaryDirectory.standardizedFileURL
    let otherDirectory = directory.appendingPathComponent("other", isDirectory: true)
    let file = otherDirectory.appendingPathComponent("next.png")
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.retainGrantedBatch(
      [directory],
      directoryURLs: [directory],
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(
      state.retainGrantedFile(file, stopAccessing: { stopped.append($0) }),
      .retainedFile
    )

    XCTAssertEqual(state.activeURLs, [file])
    XCTAssertNil(state.activeDirectoryURL)
    XCTAssertEqual(stopped, [directory])
  }

  func testGrantedFileKeepsAnyCoveringDirectoryFromAnActiveBatch() {
    let first = temporaryDirectory.appendingPathComponent("first", isDirectory: true)
    let second = temporaryDirectory.appendingPathComponent("second", isDirectory: true)
    let file = second.appendingPathComponent("next.png")
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.retainGrantedBatch(
      [first, second],
      directoryURLs: [first, second],
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(
      state.retainGrantedFile(file, stopAccessing: { stopped.append($0) }),
      .coveredByDirectory
    )

    XCTAssertEqual(state.activeURLs, [first, second])
    XCTAssertTrue(state.coversDirectory(second))
    XCTAssertEqual(stopped, [file])
  }

  func testSelectedImagesReuseCoveringDirectoryAndReleaseNarrowGrants() {
    let directory = temporaryDirectory.standardizedFileURL
    let first = directory.appendingPathComponent("first.png")
    let second = directory.appendingPathComponent("second.png")
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.retainGrantedBatch(
      [directory],
      directoryURLs: [directory],
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertTrue(state.releaseGrantedFilesIfCovered(
      [first, second],
      by: directory,
      stopAccessing: { stopped.append($0) }
    ))

    XCTAssertEqual(state.activeURLs, [directory])
    XCTAssertEqual(stopped, [first, second])
  }

  func testSelectedImagesReuseRestoredDirectoryScope() {
    let directory = temporaryDirectory.standardizedFileURL
    let image = directory.appendingPathComponent("selected.png")
    var started: [URL] = []
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.activateRestoredURL(
      directory,
      directoryURL: directory,
      startAccessing: {
        started.append($0)
        return true
      },
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertTrue(state.releaseGrantedFilesIfCovered(
      [image],
      by: directory,
      stopAccessing: { stopped.append($0) }
    ))

    XCTAssertEqual(started, [directory])
    XCTAssertEqual(state.activeURLs, [directory])
    XCTAssertEqual(state.explicitlyStartedURLs, [directory])
    XCTAssertEqual(stopped, [image])
  }

  func testNewOpenGenerationPreventsOldAuthorizationFromReplacingScope() {
    let oldDirectory = temporaryDirectory.appendingPathComponent("old", isDirectory: true)
    let newDirectory = temporaryDirectory.appendingPathComponent("new", isDirectory: true)
    var generations = XPhotoOpenRequestGeneration()
    let oldGeneration = generations.begin()
    let newGeneration = generations.begin()
    var stopped: [URL] = []
    var sentPaths: [String] = []
    var state = XPhotoSecurityScopeState()
    XCTAssertTrue(state.retainGrantedBatch(
      [newDirectory],
      directoryURLs: [newDirectory],
      stopAccessing: { stopped.append($0) }
    ))

    if generations.isCurrent(oldGeneration) {
      _ = state.retainGrantedBatch(
        [oldDirectory],
        directoryURLs: [oldDirectory],
        stopAccessing: { stopped.append($0) }
      )
      sentPaths.append(oldDirectory.path)
    }

    XCTAssertFalse(generations.isCurrent(oldGeneration))
    XCTAssertTrue(generations.isCurrent(newGeneration))
    XCTAssertEqual(state.activeURLs, [newDirectory])
    XCTAssertTrue(stopped.isEmpty)
    XCTAssertTrue(sentPaths.isEmpty)
  }

  func testUnscopedImageOpenRequestUsesItsParentDirectory() {
    let path = temporaryDirectory.appendingPathComponent("photo.HEIC").path
    let request = XPhotoUnscopedImageOpenRequest(path: path)

    XCTAssertEqual(request?.fileURL.path, path)
    XCTAssertEqual(request?.directoryURL, temporaryDirectory.standardizedFileURL)
    XCTAssertNil(XPhotoUnscopedImageOpenRequest(path: ""))
    XCTAssertNil(XPhotoUnscopedImageOpenRequest(path: "/tmp/notes.txt"))
  }

  func testUnscopedOpenRequestRecognizesAnExistingDirectory() {
    XCTAssertEqual(
      XPhotoUnscopedOpenRequest(path: temporaryDirectory.path),
      .directory(temporaryDirectory.standardizedFileURL)
    )
  }

  func testUnscopedOpenRequestTreatsAnUnscopedUnknownPathAsADirectory() {
    let directory = temporaryDirectory
      .appendingPathComponent("outside-sandbox", isDirectory: true)

    guard case let .directory(requestedDirectory) =
      XPhotoUnscopedOpenRequest(path: directory.path) else {
      return XCTFail("Expected an unscoped directory request")
    }
    XCTAssertEqual(requestedDirectory.path, directory.path)
  }

  func testUnscopedOpenRequestKeepsImagesAndRejectsKnownUnsupportedFiles() {
    let image = temporaryDirectory.appendingPathComponent("photo.PNG")
    let text = temporaryDirectory.appendingPathComponent("notes.txt")
    XCTAssertTrue(FileManager.default.createFile(atPath: text.path, contents: Data()))

    XCTAssertEqual(
      XPhotoUnscopedOpenRequest(path: image.path),
      .image(XPhotoUnscopedImageOpenRequest(path: image.path)!)
    )
    XCTAssertNil(XPhotoUnscopedOpenRequest(path: text.path))
  }

  func testDirectoryBookmarkStoreKeepsPreviouslyAuthorizedDirectories() {
    let first = temporaryDirectory.appendingPathComponent("first", isDirectory: true)
    let second = temporaryDirectory.appendingPathComponent("second", isDirectory: true)
    let firstBookmark = Data([0x01])
    let secondBookmark = Data([0x02])

    let withFirst = XPhotoDirectoryBookmarkStore.adding(
      firstBookmark,
      for: first,
      to: [:]
    )
    let withBoth = XPhotoDirectoryBookmarkStore.adding(
      secondBookmark,
      for: second,
      to: withFirst
    )

    XCTAssertEqual(
      XPhotoDirectoryBookmarkStore.bookmark(for: first, in: withBoth),
      firstBookmark
    )
    XCTAssertEqual(
      XPhotoDirectoryBookmarkStore.bookmark(for: second, in: withBoth),
      secondBookmark
    )
  }

  func testDirectoryBookmarkAndActiveScopeMatchSymbolicDirectoryPaths() throws {
    let directory = temporaryDirectory.appendingPathComponent("actual", isDirectory: true)
    let alias = temporaryDirectory.appendingPathComponent("alias", isDirectory: true)
    let other = temporaryDirectory.appendingPathComponent("other", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
    let bookmark = Data([0x01])
    let saved = XPhotoDirectoryBookmarkStore.adding(bookmark, for: alias, to: [:])

    XCTAssertEqual(XPhotoDirectoryBookmarkStore.bookmark(for: directory, in: saved), bookmark)
    XCTAssertNil(XPhotoDirectoryBookmarkStore.bookmark(for: other, in: saved))

    var state = XPhotoSecurityScopeState()
    _ = state.retainGrantedBatch([directory], directoryURLs: [directory], stopAccessing: { _ in })
    XCTAssertTrue(state.coversDirectory(alias))
    XCTAssertFalse(state.coversDirectory(other))
    var stopped: [URL] = []
    let image = alias.appendingPathComponent("image.png")
    XCTAssertEqual(
      state.retainGrantedFile(image, stopAccessing: { stopped.append($0) }),
      .coveredByDirectory
    )
    XCTAssertEqual(state.activeURLs, [directory])
    XCTAssertEqual(stopped, [image])
  }

  func testRestoredScopeStartsOnceAndStopsOnce() {
    let first = temporaryDirectory.appendingPathComponent("first.png")
    let second = temporaryDirectory.appendingPathComponent("second.png")
    var started: [URL] = []
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.activateRestoredURL(
      first,
      startAccessing: {
        started.append($0)
        return true
      },
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertTrue(state.activateRestoredURL(
      first,
      startAccessing: {
        started.append($0)
        return true
      },
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(started, [first])
    XCTAssertTrue(stopped.isEmpty)

    XCTAssertTrue(state.activateRestoredURL(
      second,
      startAccessing: {
        started.append($0)
        return true
      },
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(state.explicitlyStartedURLs, [second])
    XCTAssertEqual(started, [first, second])
    XCTAssertEqual(stopped, [first])

    state.release { stopped.append($0) }
    XCTAssertEqual(stopped, [first, second])
    XCTAssertTrue(state.explicitlyStartedURLs.isEmpty)
  }

  func testAlreadyRestoredScopeCanBeRecognizedAsCoveringDirectory() {
    let directory = temporaryDirectory.standardizedFileURL
    var started: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.activateRestoredURL(
      directory,
      startAccessing: {
        started.append($0)
        return true
      },
      stopAccessing: { _ in }
    ))
    XCTAssertTrue(state.activateRestoredURL(
      directory,
      directoryURL: directory,
      startAccessing: {
        started.append($0)
        return true
      },
      stopAccessing: { _ in }
    ))

    XCTAssertEqual(started, [directory])
    XCTAssertTrue(state.coversDirectory(directory))
  }

  func testGrantedBatchStopsRestoredScopeWhenReplacingIt() {
    let restored = temporaryDirectory.appendingPathComponent("restored.png")
    let first = temporaryDirectory.appendingPathComponent("first.png")
    let second = temporaryDirectory.appendingPathComponent("second.png")
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.activateRestoredURL(
      restored,
      startAccessing: { _ in true },
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertTrue(state.retainGrantedBatch(
      [first, second],
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(stopped, [restored])
    XCTAssertEqual(state.activeURLs, [first, second])
    XCTAssertTrue(state.explicitlyStartedURLs.isEmpty)

    state.release { stopped.append($0) }
    XCTAssertEqual(stopped, [restored, first, second])
  }

  func testRestoredScopeStopsEveryPreviouslyGrantedURL() {
    let first = temporaryDirectory.appendingPathComponent("first.png")
    let second = temporaryDirectory.appendingPathComponent("second.png")
    let restored = temporaryDirectory.appendingPathComponent("restored.png")
    var started: [URL] = []
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()

    XCTAssertTrue(state.retainGrantedBatch(
      [first, second],
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertTrue(state.activateRestoredURL(
      restored,
      startAccessing: {
        started.append($0)
        return true
      },
      stopAccessing: { stopped.append($0) }
    ))

    XCTAssertEqual(started, [restored])
    XCTAssertEqual(stopped, [first, second])
    XCTAssertEqual(state.activeURLs, [restored])
    XCTAssertEqual(state.explicitlyStartedURLs, [restored])

    state.release { stopped.append($0) }
    XCTAssertEqual(stopped, [first, second, restored])
  }

  func testFailedRestoredScopeActivationKeepsCurrentGrantedBatch() {
    let first = temporaryDirectory.appendingPathComponent("first.png")
    let second = temporaryDirectory.appendingPathComponent("second.png")
    var stopped: [URL] = []
    var state = XPhotoSecurityScopeState()
    XCTAssertTrue(state.retainGrantedBatch(
      [first],
      stopAccessing: { stopped.append($0) }
    ))

    var started: [URL] = []
    XCTAssertFalse(state.activateRestoredURL(
      second,
      startAccessing: {
        started.append($0)
        return false
      },
      stopAccessing: { stopped.append($0) }
    ))
    XCTAssertEqual(state.activeURL, first)
    XCTAssertEqual(state.activeURLs, [first])
    XCTAssertTrue(state.explicitlyStartedURLs.isEmpty)
    XCTAssertEqual(started, [second])
    XCTAssertTrue(stopped.isEmpty)
  }

  func testPathArgumentsRequireNonEmptyString() {
    XCTAssertEqual(
      XPhotoChannelArguments.path(from: ["path": "/tmp/photo.heic"]),
      "/tmp/photo.heic"
    )
    XCTAssertNil(XPhotoChannelArguments.path(from: nil))
    XCTAssertNil(XPhotoChannelArguments.path(from: [:]))
    XCTAssertNil(XPhotoChannelArguments.path(from: ["path": 1]))
    XCTAssertNil(XPhotoChannelArguments.path(from: ["path": ""]))
  }

  func testPngSaveSuggestionUsesTheRequestedDirectoryAndFileName() throws {
    let path = temporaryDirectory
      .appendingPathComponent("photo-edited.png")
      .path
    let suggestion = try XCTUnwrap(
      XPhotoChannelArguments.pngSaveSuggestion(from: [
        "suggestedPath": path,
      ])
    )

    XCTAssertEqual(suggestion.directoryURL, temporaryDirectory.standardizedFileURL)
    XCTAssertEqual(suggestion.fileName, "photo-edited.png")
    XCTAssertEqual(suggestion.url.path, path)
  }

  func testPngSaveSuggestionNormalizesANonPngExtension() throws {
    let suggestion = try XCTUnwrap(
      XPhotoChannelArguments.pngSaveSuggestion(from: [
        "suggestedPath": "/tmp/photo-edited.jpg",
      ])
    )

    XCTAssertEqual(suggestion.url.path, "/tmp/photo-edited.png")
    XCTAssertEqual(suggestion.fileName, "photo-edited.png")
  }

  func testPngSaveSuggestionRejectsMissingRelativeAndDirectoryPaths() {
    XCTAssertNil(XPhotoChannelArguments.pngSaveSuggestion(from: nil))
    XCTAssertNil(XPhotoChannelArguments.pngSaveSuggestion(from: [:]))
    XCTAssertNil(XPhotoChannelArguments.pngSaveSuggestion(from: [
      "suggestedPath": "photo-edited.png",
    ]))
    XCTAssertNil(XPhotoChannelArguments.pngSaveSuggestion(from: [
      "suggestedPath": "/tmp/",
    ]))
  }

  func testAtomicCommitMovesTemporaryFileWithoutReplacing() throws {
    let temporary = temporaryDirectory.appendingPathComponent("output.tmp")
    let target = temporaryDirectory.appendingPathComponent("output.png")
    let bytes = Data([0x01, 0x02, 0x03])
    try bytes.write(to: temporary)
    let request = try XCTUnwrap(XPhotoAtomicCommitRequest(
      temporaryPath: temporary.path,
      targetPath: target.path
    ))

    try XPhotoAtomicFileCommit.commit(request)

    XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.path))
    XCTAssertEqual(try Data(contentsOf: target), bytes)
  }

  func testAtomicCommitConflictPreservesTemporaryAndTargetFiles() throws {
    let temporary = temporaryDirectory.appendingPathComponent("output.tmp")
    let target = temporaryDirectory.appendingPathComponent("output.png")
    let temporaryBytes = Data([0x01, 0x02, 0x03])
    let targetBytes = Data([0x09, 0x08, 0x07])
    try temporaryBytes.write(to: temporary)
    try targetBytes.write(to: target)
    let request = try XCTUnwrap(XPhotoAtomicCommitRequest(
      temporaryPath: temporary.path,
      targetPath: target.path
    ))

    XCTAssertThrowsError(try XPhotoAtomicFileCommit.commit(request)) { error in
      XCTAssertEqual(error as? XPhotoAtomicCommitError, .conflict)
    }
    XCTAssertEqual(try Data(contentsOf: temporary), temporaryBytes)
    XCTAssertEqual(try Data(contentsOf: target), targetBytes)
  }

  func testAtomicCommitArgumentsRequireDistinctAbsoluteFilePaths() {
    XCTAssertNotNil(XPhotoChannelArguments.atomicCommitRequest(from: [
      "tempPath": "/tmp/output.tmp",
      "targetPath": "/tmp/output.png",
    ]))
    XCTAssertNil(XPhotoChannelArguments.atomicCommitRequest(from: nil))
    XCTAssertNil(XPhotoChannelArguments.atomicCommitRequest(from: [
      "tempPath": "output.tmp",
      "targetPath": "/tmp/output.png",
    ]))
    XCTAssertNil(XPhotoChannelArguments.atomicCommitRequest(from: [
      "tempPath": "/tmp/output.tmp",
      "targetPath": "/tmp/output.tmp",
    ]))
  }

  func testThumbnailArgumentsSupportDefaultsAndExplicitDimensions() {
    XCTAssertEqual(
      XPhotoChannelArguments.thumbnailRequest(from: ["path": "/tmp/photo.heic"]),
      XPhotoThumbnailRequest(path: "/tmp/photo.heic", maxWidth: 256, maxHeight: 256)
    )
    XCTAssertEqual(
      XPhotoChannelArguments.thumbnailRequest(from: [
        "path": "/tmp/photo.heic",
        "maxWidth": 320,
        "maxHeight": 180,
      ]),
      XPhotoThumbnailRequest(path: "/tmp/photo.heic", maxWidth: 320, maxHeight: 180)
    )
  }

  func testThumbnailArgumentsRejectInvalidValues() {
    XCTAssertNil(XPhotoChannelArguments.thumbnailRequest(from: ["path": ""]))
    XCTAssertNil(XPhotoChannelArguments.thumbnailRequest(from: [
      "path": "/tmp/photo.heic",
      "maxWidth": 0,
    ]))
    XCTAssertNil(XPhotoChannelArguments.thumbnailRequest(from: [
      "path": "/tmp/photo.heic",
      "maxHeight": -1,
    ]))
    XCTAssertNil(XPhotoChannelArguments.thumbnailRequest(from: [
      "path": "/tmp/photo.heic",
      "maxWidth": "320",
    ]))
  }

  func testImageBytesArgumentsRequireFlutterTypedData() {
    let data = Data([0x01, 0x02, 0x03])
    let typedData = FlutterStandardTypedData(bytes: data)

    XCTAssertEqual(
      XPhotoChannelArguments.imageBytes(from: ["bytes": typedData]),
      data
    )
    XCTAssertNil(XPhotoChannelArguments.imageBytes(from: ["bytes": data]))
    XCTAssertNil(XPhotoChannelArguments.imageBytes(from: [:]))
  }

  func testFinderRevealRequiresAnExistingPath() throws {
    let file = temporaryDirectory.appendingPathComponent("reveal.png")
    XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: Data()))

    XCTAssertEqual(
      XPhotoFinderReveal.existingFileURL(for: file.path),
      file.standardizedFileURL
    )
    XCTAssertNil(XPhotoFinderReveal.existingFileURL(for: ""))
    XCTAssertNil(
      XPhotoFinderReveal.existingFileURL(
        for: temporaryDirectory.appendingPathComponent("missing.png").path
      )
    )
  }

  func testViewerCommandRawValuesMatchDartProtocol() {
    XCTAssertEqual(
      XPhotoViewerCommand.allCases.map(\.rawValue),
      [
        "open", "closeWindow", "revealInFinder", "moveToTrash",
        "previousImage", "nextImage", "zoomIn", "zoomOut",
        "zoomOriginal", "zoomFit", "toggleFilmstrip", "toggleFullScreen",
        "rotateCounterClockwise", "rotateClockwise", "copyImage", "copyPath",
        "showKeyboardShortcuts",
      ]
    )
  }

  func testViewerCommandMenuTagsMatchXibProtocol() {
    for (offset, command) in XPhotoViewerCommand.allCases.enumerated() {
      XCTAssertEqual(XPhotoViewerCommand(menuTag: 100 + offset), command)
    }
    XCTAssertNil(XPhotoViewerCommand(menuTag: 99))
    XCTAssertNil(XPhotoViewerCommand(menuTag: 117))
  }

  func testMainMenuContainsViewerMenusAndUniqueShortcuts() {
    let delegate = AppDelegate()
    let menu = delegate.makeMainMenu(appName: "XPhoto")

    XCTAssertEqual(
      menu.items.compactMap(\.submenu?.title),
      ["XPhoto", "文件", "显示", "图片", "窗口", "帮助"]
    )

    let viewerItems = menu.items
      .compactMap(\.submenu)
      .flatMap(\.items)
      .filter { $0.representedObject is String }
    XCTAssertEqual(viewerItems.count, XPhotoViewerCommand.allCases.count)
    XCTAssertEqual(
      Set(viewerItems.compactMap { $0.representedObject as? String }),
      Set(XPhotoViewerCommand.allCases.map(\.rawValue))
    )

    let shortcuts = viewerItems.compactMap { item -> String? in
      guard !item.keyEquivalent.isEmpty else { return nil }
      return "\(item.keyEquivalentModifierMask.rawValue):\(item.keyEquivalent)"
    }
    XCTAssertEqual(shortcuts.count, Set(shortcuts).count)
  }

  func testDragHoverStateEmitsEnterAndOneMatchingLeave() {
    var state = XPhotoDragHoverState()

    XCTAssertFalse(state.isHovering)
    XCTAssertEqual(state.change(to: true), true)
    XCTAssertTrue(state.isHovering)
    XCTAssertNil(state.change(to: true))
    XCTAssertEqual(state.change(to: false), false)
    XCTAssertFalse(state.isHovering)
    XCTAssertNil(state.change(to: false))
  }

  func testPointerZoomSessionRejectsStaleDeactivation() {
    var session = XPhotoPointerZoomSession()

    XCTAssertFalse(session.isActive)
    XCTAssertFalse(session.activate(""))
    XCTAssertTrue(session.activate("old-session"))
    XCTAssertTrue(session.activate("new-session"))
    XCTAssertEqual(session.activeToken, "new-session")

    XCTAssertFalse(session.deactivate("old-session"))
    XCTAssertEqual(session.activeToken, "new-session")
    XCTAssertTrue(session.isActive)

    XCTAssertTrue(session.deactivate("new-session"))
    XCTAssertNil(session.activeToken)
    XCTAssertFalse(session.isActive)
  }

  func testPointerZoomPayloadCarriesActiveSessionSnapshot() throws {
    var session = XPhotoPointerZoomSession()

    XCTAssertNil(session.zoomPayload(x: 10, y: 20, factor: 1.1))
    XCTAssertTrue(session.activate("old-session"))
    XCTAssertTrue(session.activate("new-session"))

    let payload = try XCTUnwrap(
      session.zoomPayload(x: 10, y: 20, factor: 1.1)
    )
    XCTAssertEqual(payload["type"] as? String, "zoom")
    XCTAssertEqual(payload["session"] as? String, "new-session")
    XCTAssertEqual(payload["x"] as? Double, 10)
    XCTAssertEqual(payload["y"] as? Double, 20)
    XCTAssertEqual(payload["factor"] as? Double, 1.1)

    XCTAssertFalse(session.deactivate("old-session"))
    XCTAssertEqual(payload["session"] as? String, "new-session")
    XCTAssertEqual(
      session.zoomPayload(x: 10, y: 20, factor: 1.1)?["session"] as? String,
      "new-session"
    )
  }

  func testPointerZoomPayloadRejectsNoOpAndInvalidFactors() {
    var session = XPhotoPointerZoomSession()
    XCTAssertTrue(session.activate("session"))

    XCTAssertNil(session.zoomPayload(x: 10, y: 20, factor: 1))
    XCTAssertNil(session.zoomPayload(x: 10, y: 20, factor: 0))
    XCTAssertNil(session.zoomPayload(x: 10, y: 20, factor: .infinity))
  }

  func testContinuousScrollZoomRequiresControlAndIgnoresMomentum() {
    let factor = XPhotoPointerZoomFactor.scroll(
      deltaY: -20,
      phase: .changed,
      hasMomentum: false,
      controlPressed: true,
      hasPreciseDeltas: true
    )
    XCTAssertEqual(factor!, exp(0.1), accuracy: 0.000_001)

    XCTAssertNil(XPhotoPointerZoomFactor.scroll(
      deltaY: -20,
      phase: .changed,
      hasMomentum: false,
      controlPressed: false,
      hasPreciseDeltas: true
    ))
    XCTAssertNil(XPhotoPointerZoomFactor.scroll(
      deltaY: -20,
      phase: .changed,
      hasMomentum: true,
      controlPressed: true,
      hasPreciseDeltas: true
    ))
  }

  func testDiscreteScrollUsesFlutterLineAndPreciseDeltaConventions() {
    let lineFactor = XPhotoPointerZoomFactor.scroll(
      deltaY: 1,
      phase: .none,
      hasMomentum: false,
      controlPressed: true,
      hasPreciseDeltas: false
    )
    let preciseFactor = XPhotoPointerZoomFactor.scroll(
      deltaY: 1,
      phase: .none,
      hasMomentum: false,
      controlPressed: true,
      hasPreciseDeltas: true
    )

    XCTAssertEqual(lineFactor!, exp(0.2), accuracy: 0.000_001)
    XCTAssertEqual(preciseFactor!, exp(0.005), accuracy: 0.000_001)
    XCTAssertNil(XPhotoPointerZoomFactor.scroll(
      deltaY: 1,
      phase: .other,
      hasMomentum: false,
      controlPressed: true,
      hasPreciseDeltas: false
    ))
  }

  func testMagnifyZoomDoesNotRequireControl() {
    let factor = XPhotoPointerZoomFactor.magnify(
      magnification: 0.25,
      phase: .changed
    )

    XCTAssertEqual(factor!, pow(2, 0.25), accuracy: 0.000_001)
    XCTAssertNil(XPhotoPointerZoomFactor.magnify(
      magnification: 0.25,
      phase: .other
    ))
    XCTAssertNil(XPhotoPointerZoomFactor.magnify(
      magnification: .infinity,
      phase: .changed
    ))
  }
}
