import AVFoundation
import Flutter
import PDFKit
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // 文件夹选择（security-scoped）：Dart 拷贝完成后调用 releaseFolder 释放
  private var folderResult: FlutterResult?
  private var folderURL: URL?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.pluginRegistry.registrar(forPlugin: "FileManagerCore")!.messenger()

    // 视频封面抽帧：AVAssetImageGenerator 取 0.5 秒帧，PNG 字节回传 Dart
    let thumbChannel = FlutterMethodChannel(name: "flutter_filemanager/thumbs", binaryMessenger: messenger)
    thumbChannel.setMethodCallHandler { call, result in
      if call.method == "videoThumb",
         let args = call.arguments as? [String: Any],
         let path = args["path"] as? String {
        DispatchQueue.global().async {
          let asset = AVURLAsset(url: URL(fileURLWithPath: path))
          let generator = AVAssetImageGenerator(asset: asset)
          generator.appliesPreferredTrackTransform = true
          generator.maximumSize = CGSize(width: 640, height: 640)
          do {
            let cgImage = try generator.copyCGImage(
              at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil)
            let data = UIImage(cgImage: cgImage).pngData()
            DispatchQueue.main.async { result(data) }
          } catch {
            DispatchQueue.main.async { result(nil) }
          }
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    // PDF 页面渲染：PDFKit 渲染单页为 PNG 字节回传 Dart
    let pdfChannel = FlutterMethodChannel(name: "flutter_filemanager/pdf", binaryMessenger: messenger)
    pdfChannel.setMethodCallHandler { call, result in
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "pageCount":
        DispatchQueue.global().async {
          let count = PDFDocument(url: URL(fileURLWithPath: path))?.pageCount ?? 0
          DispatchQueue.main.async { result(count > 0 ? count : nil) }
        }
      case "renderPage":
        let pageIndex = (args["page"] as? Int) ?? 0
        let width = (args["width"] as? Int) ?? 1200
        DispatchQueue.global().async {
          guard let doc = PDFDocument(url: URL(fileURLWithPath: path)),
                let page = doc.page(at: pageIndex) else {
            DispatchQueue.main.async { result(nil) }
            return
          }
          let bounds = page.bounds(for: .mediaBox)
          let ratio = bounds.width > 0 ? bounds.height / bounds.width : 1.414
          let size = CGSize(width: CGFloat(width), height: CGFloat(width) * ratio)
          let image = page.thumbnail(of: size, for: .mediaBox)
          let data = image.pngData()
          DispatchQueue.main.async { result(data) }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // 图片解码：UIImage 解码 HEIC / HEIF / TIFF 等系统支持格式，PNG 字节回传 Dart
    let imageChannel = FlutterMethodChannel(name: "flutter_filemanager/images", binaryMessenger: messenger)
    imageChannel.setMethodCallHandler { call, result in
      if call.method == "decodeImage",
         let args = call.arguments as? [String: Any],
         let path = args["path"] as? String {
        let maxWidth = (args["maxWidth"] as? Int) ?? 0
        DispatchQueue.global().async {
          guard let image = UIImage(contentsOfFile: path) else {
            DispatchQueue.main.async { result(nil) }
            return
          }
          var output = image
          if maxWidth > 0 && image.size.width > CGFloat(maxWidth) {
            let scale = CGFloat(maxWidth) / image.size.width
            let newSize = CGSize(width: CGFloat(maxWidth), height: image.size.height * scale)
            UIGraphicsBeginImageContextWithOptions(newSize, false, 1.0)
            image.draw(in: CGRect(origin: .zero, size: newSize))
            output = UIGraphicsGetImageFromCurrentImageContext() ?? image
            UIGraphicsEndImageContext()
          }
          let data = output.pngData()
          DispatchQueue.main.async { result(data) }
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    // 文件夹选择：UIDocumentPickerViewController（file_selector 未实现 iOS 目录选择）
    let filesChannel = FlutterMethodChannel(name: "flutter_filemanager/files", binaryMessenger: messenger)
    filesChannel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "pickFolder":
        guard let self else {
          result(nil)
          return
        }
        self.folderResult = result
        let picker = UIDocumentPickerViewController(
          forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        self.presentViewController(picker)
      case "releaseFolder":
        if let url = self?.folderURL {
          url.stopAccessingSecurityScopedResource()
          self?.folderURL = nil
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // iOS 沙盒内无法直接打开目录
    let folderChannel = FlutterMethodChannel(name: "media_downloader/background", binaryMessenger: messenger)
    folderChannel.setMethodCallHandler { call, result in
      result(FlutterMethodNotImplemented)
    }
  }

  private func presentViewController(_ picker: UIDocumentPickerViewController) {
    let scene = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive } ?? UIApplication.shared
      .connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var vc = scene?.keyWindow?.rootViewController
    while let presented = vc?.presentedViewController {
      vc = presented
    }
    vc?.present(picker, animated: true)
  }
}

extension AppDelegate: UIDocumentPickerDelegate {
  func documentPicker(_ controller: UIDocumentPickerViewController,
                      didPickDocumentsAt urls: [URL]) {
    guard let url = urls.first else {
      folderResult?(nil)
      folderResult = nil
      return
    }
    url.startAccessingSecurityScopedResource()
    folderURL = url
    folderResult?(url.path)
    folderResult = nil
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    folderResult?(nil)
    folderResult = nil
  }
}
