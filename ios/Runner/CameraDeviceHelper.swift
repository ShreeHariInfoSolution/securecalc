import AVFoundation
import Flutter
import ImageIO
import UIKit

/// Native iOS camera diagnostics and image orientation/mirroring helper.
/// Prevents vertical/horizontal stretching and orientation mismatches on
/// multi-sensor and Center Stage square-sensor front cameras (e.g. iPhone 17/17 Pro).
final class CameraDeviceHelper {
  static let shared = CameraDeviceHelper()
  static let channelName = "com.shis.securecalc/camera_info"

  private static let bufferGeometryNotification = Notification.Name(
    "com.shis.securecalc.cameraBufferGeometryChanged"
  )

  private var channels: [ObjectIdentifier: FlutterMethodChannel] = [:]
  private var latestGeometryByUniqueId: [String: [String: Any]] = [:]
  private let processingQueue = DispatchQueue(
    label: "com.shis.securecalc.camera.imageProcessing",
    qos: .userInitiated
  )

  private init() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(handleBufferGeometryChanged(_:)),
      name: CameraDeviceHelper.bufferGeometryNotification,
      object: nil
    )
  }

  @objc private func handleBufferGeometryChanged(_ notification: Notification) {
    guard let info = notification.userInfo,
          let uniqueId = info["uniqueId"] as? String,
          let width = info["width"] as? Int,
          let height = info["height"] as? Int else {
      return
    }
    let angle = (info["videoRotationAngle"] as? Double) ?? 0.0
    let payload: [String: Any] = [
      "uniqueId": uniqueId,
      "width": width,
      "height": height,
      "videoRotationAngle": angle
    ]
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.latestGeometryByUniqueId[uniqueId] = payload
      for channel in self.channels.values {
        channel.invokeMethod("onPreviewGeometry", arguments: payload)
      }
    }
  }

  func attach(messenger: FlutterBinaryMessenger) {
    let key = ObjectIdentifier(messenger as AnyObject)
    if channels[key] != nil { return }

    let channel = FlutterMethodChannel(
      name: CameraDeviceHelper.channelName,
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call: call, result: result)
    }
    channels[key] = channel
  }

  private func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getCameraDetails":
      let args = call.arguments as? [String: Any]
      let uniqueId = (args?["uniqueId"] as? String) ?? ""
      result(getCameraDetails(uniqueId: uniqueId))

    case "processCapturedPhoto":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing photo path", details: nil))
        return
      }
      let isFrontCamera = (args["isFrontCamera"] as? Bool) ?? false
      let aspectRatio = args["aspectRatio"] as? Double
      let maxSide = (args["maxSide"] as? Int) ?? 2048

      processingQueue.async {
        let output = self.processCapturedPhoto(
          path: path,
          isFrontCamera: isFrontCamera,
          aspectRatio: aspectRatio,
          maxSide: maxSide
        )
        DispatchQueue.main.async {
          result(output)
        }
      }

    case "processRecordedVideo":
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String, !path.isEmpty else {
        result(FlutterError(code: "INVALID_ARGS", message: "Missing video path", details: nil))
        return
      }
      let aspectRatio = args["aspectRatio"] as? Double
      processRecordedVideo(path: path, aspectRatio: aspectRatio) { output in
        DispatchQueue.main.async {
          result(output)
        }
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func getCameraDetails(uniqueId: String) -> [String: Any] {
    guard !uniqueId.isEmpty, let dev = AVCaptureDevice(uniqueID: uniqueId) else {
      return [
        "found": false,
        "machine": deviceMachineIdentifier()
      ]
    }

    let activeFormat = dev.activeFormat
    let dims = CMVideoFormatDescriptionGetDimensions(activeFormat.formatDescription)
    let activeWidth = Int(dims.width)
    let activeHeight = Int(dims.height)
    let fov = Double(activeFormat.videoFieldOfView)

    var hasSquareSensorFormats = false
    for fmt in dev.formats {
      let d = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription)
      if d.width == d.height && d.width >= 720 {
        hasSquareSensorFormats = true
        break
      }
    }

    var maxPhotoWidth = activeWidth
    var maxPhotoHeight = activeHeight
    if #available(iOS 16.0, *) {
      if let bestPhoto = activeFormat.supportedMaxPhotoDimensions.max(by: {
        Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
      }) {
        maxPhotoWidth = Int(bestPhoto.width)
        maxPhotoHeight = Int(bestPhoto.height)
      }
    }

    var isCenterStageEnabled = false
    var isCenterStageActive = false
    if #available(iOS 14.5, *) {
      isCenterStageEnabled = AVCaptureDevice.isCenterStageEnabled
      isCenterStageActive = dev.isCenterStageActive
    }

    var horizonRotationAngle: Double = 90.0
    if #available(iOS 17.0, *) {
      let coordinator = AVCaptureDevice.RotationCoordinator(device: dev, previewLayer: nil)
      horizonRotationAngle = Double(coordinator.videoRotationAngleForHorizonLevelCapture)
    }

    let positionStr: String
    switch dev.position {
    case .front:
      positionStr = "front"
    case .back:
      positionStr = "back"
    default:
      positionStr = "unspecified"
    }

    let switchOvers = dev.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue }
    let latestGeometry = latestGeometryByUniqueId[dev.uniqueID]

    var details: [String: Any] = [
      "found": true,
      "uniqueId": dev.uniqueID,
      "localizedName": dev.localizedName,
      "position": positionStr,
      "deviceType": dev.deviceType.rawValue,
      "activeWidth": activeWidth,
      "activeHeight": activeHeight,
      "isActiveFormatSquare": activeWidth == activeHeight && activeWidth > 0,
      "hasSquareSensorFormats": hasSquareSensorFormats,
      "isWideSelfieSensor": dev.position == .front && (hasSquareSensorFormats || fov >= 78.0),
      "videoFieldOfView": fov,
      "maxPhotoWidth": maxPhotoWidth,
      "maxPhotoHeight": maxPhotoHeight,
      "minZoomFactor": Double(dev.minAvailableVideoZoomFactor),
      "maxZoomFactor": Double(dev.maxAvailableVideoZoomFactor),
      "switchOverZoomFactors": switchOvers,
      "isCenterStageEnabled": isCenterStageEnabled,
      "isCenterStageActive": isCenterStageActive,
      "horizonRotationAngle": horizonRotationAngle,
      "hasFlash": dev.hasFlash,
      "hasTorch": dev.hasTorch,
      "machine": deviceMachineIdentifier()
    ]
    if let geom = latestGeometry {
      if let bw = geom["width"] as? Int { details["bufferWidth"] = bw }
      if let bh = geom["height"] as? Int { details["bufferHeight"] = bh }
      if let angle = geom["videoRotationAngle"] as? Double {
        details["appliedVideoRotationAngle"] = angle
      }
    }
    return details
  }

  private func processCapturedPhoto(
    path: String,
    isFrontCamera: Bool,
    aspectRatio: Double?,
    maxSide: Int
  ) -> [String: Any] {
    let url = URL(fileURLWithPath: path)
    var rawWidth = 0
    var rawHeight = 0
    var exifOrientation = 1

    if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
       let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
      rawWidth = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
      rawHeight = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
      exifOrientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
    }

    guard let image = UIImage(contentsOfFile: path) else {
      return [
        "path": path,
        "rawWidth": rawWidth,
        "rawHeight": rawHeight,
        "exifOrientation": exifOrientation,
        "processed": false
      ]
    }

    let uprightSize = image.size
    guard uprightSize.width > 0 && uprightSize.height > 0 else {
      return [
        "path": path,
        "rawWidth": rawWidth,
        "rawHeight": rawHeight,
        "exifOrientation": exifOrientation,
        "processed": false
      ]
    }

    // UIImage.draw applies EXIF orientation. Crop in upright coordinates without
    // rotating again based on the device tilt at session startup.
    var crop = uprightSize
    if let ratio = aspectRatio, ratio.isFinite, ratio > 0 {
      crop.width = min(uprightSize.width, uprightSize.height * ratio)
      crop.height = min(uprightSize.height, uprightSize.width / ratio)
    }
    let alreadyMirrored = [2, 4, 5, 7].contains(exifOrientation)
    let shouldMirror = isFrontCamera && !alreadyMirrored
    let maxDim = max(crop.width, crop.height)

    let clampedMaxSide = CGFloat(max(512, maxSide))
    let scale = maxDim > clampedMaxSide ? (clampedMaxSide / maxDim) : 1.0

    // Preserve exact pixel aspect ratio with zero stretching.
    let finalW = max(1.0, (crop.width * scale).rounded())
    let finalH = max(1.0, (crop.height * scale).rounded())
    let finalSize = CGSize(width: finalW, height: finalH)

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    if #available(iOS 12.0, *) {
      format.preferredRange = .standard
    }

    let renderer = UIGraphicsImageRenderer(size: finalSize, format: format)
    let rendered = renderer.image { ctx in
      let cg = ctx.cgContext
      cg.translateBy(x: finalW / 2.0, y: finalH / 2.0)
      if shouldMirror {
        cg.scaleBy(x: -1.0, y: 1.0)
      }
      let drawW = uprightSize.width * scale
      let drawH = uprightSize.height * scale
      image.draw(in: CGRect(x: -drawW / 2.0, y: -drawH / 2.0, width: drawW, height: drawH))
    }

    guard let jpegData = rendered.jpegData(compressionQuality: 0.94) else {
      return [
        "path": path,
        "rawWidth": rawWidth,
        "rawHeight": rawHeight,
        "exifOrientation": exifOrientation,
        "processed": false
      ]
    }

    let fileName = "\(isFrontCamera ? "selfie" : "photo")_\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
    let outUrl = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

    do {
      try jpegData.write(to: outUrl, options: .atomic)
      return [
        "path": outUrl.path,
        "rawWidth": rawWidth,
        "rawHeight": rawHeight,
        "exifOrientation": exifOrientation,
        "outWidth": Int(finalW),
        "outHeight": Int(finalH),
        "mirrored": isFrontCamera,
        "processed": true
      ]
    } catch {
      return [
        "path": path,
        "rawWidth": rawWidth,
        "rawHeight": rawHeight,
        "exifOrientation": exifOrientation,
        "processed": false
      ]
    }
  }

  private func processRecordedVideo(
    path: String,
    aspectRatio: Double?,
    completion: @escaping ([String: Any]) -> Void
  ) {
    guard let ratio = aspectRatio, ratio.isFinite, ratio > 0 else {
      completion(["path": path, "processed": false])
      return
    }

    let inputUrl = URL(fileURLWithPath: path)
    let asset = AVURLAsset(url: inputUrl)
    guard let videoTrack = asset.tracks(withMediaType: .video).first else {
      completion(["path": path, "processed": false])
      return
    }

    let naturalSize = videoTrack.naturalSize
    let preferredTransform = videoTrack.preferredTransform
    let transformedRect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
    let uprightW = abs(transformedRect.width)
    let uprightH = abs(transformedRect.height)
    guard uprightW > 1, uprightH > 1 else {
      completion(["path": path, "processed": false])
      return
    }

    let sourceRatio = Double(uprightW / uprightH)
    if abs(sourceRatio - ratio) <= 0.015 {
      completion([
        "path": path,
        "outWidth": Int(uprightW.rounded()),
        "outHeight": Int(uprightH.rounded()),
        "processed": false,
        "skippedCrop": true
      ])
      return
    }

    let rawCropW = min(uprightW, uprightH * CGFloat(ratio))
    let rawCropH = min(uprightH, uprightW / CGFloat(ratio))
    let evenW = max(2, Int((rawCropW / 2.0).rounded()) * 2)
    let evenH = max(2, Int((rawCropH / 2.0).rounded()) * 2)
    let cropX = (uprightW - CGFloat(evenW)) / 2.0
    let cropY = (uprightH - CGFloat(evenH)) / 2.0

    let normalizedTransform = preferredTransform.concatenating(
      CGAffineTransform(translationX: -transformedRect.minX, y: -transformedRect.minY)
    )
    let cropTransform = normalizedTransform.concatenating(
      CGAffineTransform(translationX: -cropX, y: -cropY)
    )

    let composition = AVMutableVideoComposition()
    composition.renderSize = CGSize(width: CGFloat(evenW), height: CGFloat(evenH))
    let fps = videoTrack.nominalFrameRate > 0 ? min(60, max(15, videoTrack.nominalFrameRate)) : 30
    composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps.rounded()))

    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = CMTimeRange(start: .zero, duration: asset.duration)
    let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
    layerInstruction.setTransform(cropTransform, at: .zero)
    instruction.layerInstructions = [layerInstruction]
    composition.instructions = [instruction]

    guard let exporter = AVAssetExportSession(
      asset: asset,
      presetName: AVAssetExportPresetHighestQuality
    ) else {
      completion(["path": path, "processed": false])
      return
    }

    let fileName = "video_\(Int(Date().timeIntervalSince1970 * 1000)).mp4"
    let outUrl = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
    try? FileManager.default.removeItem(at: outUrl)

    exporter.outputURL = outUrl
    exporter.outputFileType = .mp4
    exporter.videoComposition = composition
    exporter.shouldOptimizeForNetworkUse = true

    exporter.exportAsynchronously {
      if exporter.status == .completed {
        completion([
          "path": outUrl.path,
          "outWidth": evenW,
          "outHeight": evenH,
          "processed": true
        ])
      } else {
        try? FileManager.default.removeItem(at: outUrl)
        completion([
          "path": path,
          "processed": false
        ])
      }
    }
  }

  private func deviceMachineIdentifier() -> String {
    var systemInfo = utsname()
    uname(&systemInfo)
    let mirror = Mirror(reflecting: systemInfo.machine)
    let id = mirror.children.reduce("") { acc, elem in
      guard let v = elem.value as? Int8, v != 0 else { return acc }
      return acc + String(UnicodeScalar(UInt8(v)))
    }
    return id.isEmpty ? UIDevice.current.model : id
  }
}
