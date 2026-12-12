import Cocoa
import FlutterMacOS
import ImageIO
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow {
  private var folderGrants: [String: URL] = [:]

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let bookmarks = FlutterMethodChannel(
      name: "obscura/folder_bookmarks",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    bookmarks.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "window_unavailable", message: nil, details: nil))
        return
      }
      if call.method == "pick" {
        self.pickFolder(result: result)
        return
      }
      guard let value = call.arguments as? String else {
        result(FlutterError(code: "invalid_argument", message: nil, details: nil))
        return
      }
      self.handleBookmark(method: call.method, value: value, result: result)
    }

    let imageCodec = FlutterMethodChannel(
      name: "obscura/mac_image_codec",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    imageCodec.setMethodCallHandler { call, result in
      guard call.method == "png" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let bytes = args["bytes"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "invalid_image", message: nil, details: nil))
        return
      }
      let maxSide = args["maxSide"] as? Int
      DispatchQueue.global(qos: .userInitiated).async {
        let png = Self.encodeHEIFAsPNG(bytes.data, maxSide: maxSide)
        DispatchQueue.main.async {
          result(png.map { FlutterStandardTypedData(bytes: $0) })
        }
      }
    }

    super.awakeFromNib()
  }

  private func pickFolder(result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.beginSheetModal(for: self) { response in
      guard response == .OK, let url = panel.url else {
        result(nil)
        return
      }
      // The panel gives this URL access to the selected directory. Save
      // the bookmark from that URL while its grant is still active.
      defer { url.stopAccessingSecurityScopedResource() }
      do {
        let bookmark = try url.bookmarkData(
          options: [.withSecurityScope],
          includingResourceValuesForKeys: nil,
          relativeTo: nil
        )
        result(["path": url.path, "bookmark": bookmark.base64EncodedString()])
      } catch {
        result(FlutterError(code: "bookmark_unavailable", message: nil, details: nil))
      }
    }
  }

  private static func encodeHEIFAsPNG(_ data: Data, maxSide: Int?) -> Data? {
    guard data.count <= 64 * 1024 * 1024,
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let sourceType = CGImageSourceGetType(source),
          let type = UTType(sourceType as String),
          type.conforms(to: .heic) || type.conforms(to: .heif) else { return nil }
    let count = CGImageSourceGetCount(source)
    guard count > 0, maxSide != nil || count == 1 else { return nil }
    let index = CGImageSourceGetPrimaryImageIndex(source)
    guard index < count,
          let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
          let width = props[kCGImagePropertyPixelWidth] as? Int,
          let height = props[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0, width <= 16384, height <= 16384,
          width * height <= 64 * 1024 * 1024 else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), maxSide ?? 16384),
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    else { return nil }
    let output = NSMutableData()
    guard let writer = CGImageDestinationCreateWithData(
      output, UTType.png.identifier as CFString, 1, nil
    ) else { return nil }
    CGImageDestinationAddImage(writer, image, nil)
    return CGImageDestinationFinalize(writer) ? output as Data : nil
  }

  private func handleBookmark(method: String, value: String, result: FlutterResult) {
    do {
      switch method {
      case "create":
        let url = URL(fileURLWithPath: value, isDirectory: true)
        let data = try url.bookmarkData(
          options: [.withSecurityScope],
          includingResourceValuesForKeys: nil,
          relativeTo: nil
        )
        result(data.base64EncodedString())
      case "resolve", "start":
        guard let data = Data(base64Encoded: value) else {
          result(FlutterError(code: "invalid_bookmark", message: nil, details: nil))
          return
        }
        var stale = false
        let url = try URL(
          resolvingBookmarkData: data,
          options: [.withSecurityScope, .withoutUI],
          relativeTo: nil,
          bookmarkDataIsStale: &stale
        )
        if method == "resolve" {
          result(url.path)
          return
        }
        if url.startAccessingSecurityScopedResource() {
          let token = UUID().uuidString
          folderGrants[token] = url
          result(["path": url.path, "token": token])
        } else if FileManager.default.isReadableFile(atPath: url.path) {
          // A folder already inside the app container needs no extra grant.
          // File operations still use the resolved URL and sandbox permissions.
          result(["path": url.path])
        } else {
          result(FlutterError(code: "access_denied", message: nil, details: nil))
        }
      case "stop":
        folderGrants.removeValue(forKey: value)?.stopAccessingSecurityScopedResource()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      result(FlutterError(code: "bookmark_unavailable", message: nil, details: nil))
    }
  }

  deinit {
    for url in folderGrants.values {
      url.stopAccessingSecurityScopedResource()
    }
  }
}
