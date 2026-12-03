import CoreGraphics
import Foundation
import ImageIO
import Vision

enum FacePhotoAngle: String, CaseIterable, Sendable {
  case front = "Front", side = "Side", up = "Looking up"
}

struct FaceAlignment: Equatable, Sendable {
  var x = 0.0
  var y = 0.0
  var zoom = 1.0
  var sideFacesRight = true
}

/// Projects selected views onto the existing 3D rig's skin UVs. The result
/// is just a material atlas, so the eyes, jaw, hair and animation stay rigged.
enum CustomFaceFitting {
  static func makeTexture(model: AthleteModel, photos: [FacePhotoAngle: Data],
                          adjustment: FaceAlignment) throws -> Data {
    guard let frontData = photos[.front] else { throw FitError.needsFront }
    let front = try Portrait(frontData, angle: .front)
    let side = try photos[.side].map {
      try Portrait($0, angle: .side, sideFacesRight: adjustment.sideFacesRight)
    }
    let up = try photos[.up].map { try Portrait($0, angle: .up) }
    guard let map = raster(name: model.meshName + "FaceMap", ext: "png", premultiply: true),
          var skin = raster(name: model.meshName + "Skin", ext: "jpg", premultiply: false),
          skin.width == map.width, skin.height == map.height else { throw FitError.missingRig }

    for index in stride(from: 0, to: map.rgba.count, by: 4) {
      let opacity = Double(map.rgba[index + 3]) / 255
      guard opacity >= 0.025 else { continue }
      // Core Graphics decodes the atlas into premultiplied RGBA.
      let x = Double(map.rgba[index]) / (255 * opacity) * 3.0 - 1.5
      let y = Double(map.rgba[index + 1]) / (255 * opacity) * 3.4 - 1.2
      let z = Double(map.rgba[index + 2]) / (255 * opacity) * 2.4 - 1.2
      guard var pigment = front.sample(x: x, y: y, z: z, adjustment: adjustment) else { continue }
      if let side, let sample = side.sample(x: x, y: y, z: z, adjustment: .init()) {
        let cheek = -x * (side.yaw < 0 ? -1.0 : 1.0)
        pigment = mix(pigment, sample, by: 0.55 * smooth(0.28, 0.92, cheek))
      }
      if let up, let sample = up.sample(x: x, y: y, z: z, adjustment: .init()) {
        pigment = mix(pigment, sample, by: 0.48 * smooth(0.64, 1.45, y))
      }
      let base = SIMD3(Double(skin.rgba[index]), Double(skin.rgba[index + 1]), Double(skin.rgba[index + 2]))
      let color = mix(base, pigment, by: opacity * 0.93)
      for channel in 0..<3 { skin.rgba[index + channel] = UInt8(max(0, min(255, color[channel].rounded()))) }
    }
    return try skin.png()
  }

  private static func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, by amount: Double) -> SIMD3<Double> {
    a + (b - a) * amount
  }

  private static func smooth(_ lo: Double, _ hi: Double, _ value: Double) -> Double {
    let t = max(0, min(1, (value - lo) / (hi - lo)))
    return t * t * (3 - 2 * t)
  }

  static func image(from data: Data, limit: Int) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: limit,
    ] as CFDictionary)
  }

  private static func raster(name: String, ext: String, premultiply: Bool) -> Pixels? {
    guard let url = Bundle.main.url(forResource: name, withExtension: ext),
          let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    return Pixels(image, premultiply: premultiply)
  }

  private struct Portrait {
    let pixels: Pixels
    let midpoint: SIMD2<Double>
    let axis: SIMD2<Double>
    let scale: Double
    let yaw: Double
    let pitch: Double

    init(_ data: Data, angle: FacePhotoAngle, sideFacesRight: Bool = true) throws {
      guard let image = CustomFaceFitting.image(from: data, limit: 1_200),
            let pixels = Pixels(image, premultiply: false) else { throw FitError.unreadable(angle) }

      let request = VNDetectFaceLandmarksRequest()
      #if targetEnvironment(simulator)
      request.usesCPUOnly = true
      #endif
      try? VNImageRequestHandler(cgImage: image).perform([request])
      let faces = (request.results ?? []).filter { $0.confidence >= 0.35 }
      guard faces.count <= 1 else { throw FitError.multipleFaces(angle) }
      self.pixels = pixels
      let width = Double(pixels.width), height = Double(pixels.height)
      guard let face = faces.first,
            let left = face.landmarks?.leftEye, let right = face.landmarks?.rightEye,
            left.pointCount > 0, right.pointCount > 0 else {
        // A centered illustration still fits without automatic landmarks.
        // Optional views supply limited color on the cheek or under the chin.
        midpoint = [width * 0.5, height * 0.42]
        axis = [1, 0]
        yaw = angle == .side ? (sideFacesRight ? 0.55 : -0.55) : 0
        pitch = angle == .up ? 0.32 : 0
        scale = min(width * 0.33, height * 0.28) / cos(yaw)
        return
      }

      func center(_ region: VNFaceLandmarkRegion2D) -> SIMD2<Double> {
        let bounds = face.boundingBox
        let sum = region.normalizedPoints.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        let count = CGFloat(region.pointCount)
        return [Double(bounds.minX + bounds.width * sum.x / count) * width,
                Double(1 - (bounds.minY + bounds.height * sum.y / count)) * height]
      }
      let a = center(left), b = center(right)
      let delta = a.x < b.x ? b - a : a - b
      let length = hypot(delta.x, delta.y)
      guard length >= 12 else { throw FitError.tooSmall(angle) }
      midpoint = (a + b) / 2
      axis = delta / length
      if angle == .side {
        let measured = abs(face.yaw?.doubleValue ?? 0)
        yaw = (sideFacesRight ? 1.0 : -1.0) * (measured < 0.12 ? 0.48 : min(0.85, measured))
      } else {
        yaw = 0
      }
      pitch = angle == .up ? min(0.55, max(0.22, abs(face.pitch?.doubleValue ?? 0.32))) : 0
      scale = length / cos(yaw)
    }

    func sample(x: Double, y: Double, z: Double, adjustment: FaceAlignment) -> SIMD3<Double>? {
      let horizontal = x * cos(yaw) + z * sin(yaw)
      let vertical = y * cos(pitch) - z * sin(pitch)
      let perpendicular = SIMD2(-axis.y, axis.x)
      let px = midpoint + scale * (axis * (horizontal * adjustment.zoom + adjustment.x)
                                    + perpendicular * (vertical * adjustment.zoom + adjustment.y))
      return pixels.sample(x: px.x, y: px.y)
    }
  }

  private struct Pixels {
    let width: Int
    let height: Int
    var rgba: [UInt8]

    init?(_ image: CGImage, premultiply: Bool) {
      width = image.width
      height = image.height
      var bytes = [UInt8](repeating: 255, count: width * height * 4)
      let space = CGColorSpace(name: CGColorSpace.sRGB)!
      let alpha = premultiply ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
      let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                      space: space, bitmapInfo: alpha.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return true
      }
      guard drawn else { return nil }
      rgba = bytes
    }

    func sample(x: Double, y: Double) -> SIMD3<Double>? {
      guard x >= 0, x < Double(width - 1), y >= 0, y < Double(height - 1) else { return nil }
      let left = Int(x), top = Int(y), dx = x - Double(left), dy = y - Double(top)
      func color(_ x: Int, _ y: Int) -> SIMD3<Double> {
        let i = 4 * (y * width + x)
        return [Double(rgba[i]), Double(rgba[i + 1]), Double(rgba[i + 2])]
      }
      let a = CustomFaceFitting.mix(color(left, top), color(left + 1, top), by: dx)
      let b = CustomFaceFitting.mix(color(left, top + 1), color(left + 1, top + 1), by: dx)
      return CustomFaceFitting.mix(a, b, by: dy)
    }

    func png() throws -> Data {
      guard let provider = CGDataProvider(data: Data(rgba) as CFData),
            let space = CGColorSpace(name: CGColorSpace.sRGB),
            let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: width * 4, space: space,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
        throw FitError.missingRig
      }
      let data = NSMutableData()
      guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { throw FitError.missingRig }
      CGImageDestinationAddImage(dest, image, nil)
      guard CGImageDestinationFinalize(dest) else { throw FitError.missingRig }
      return data as Data
    }
  }

  enum FitError: LocalizedError {
    case needsFront, missingRig
    case unreadable(FacePhotoAngle), multipleFaces(FacePhotoAngle), tooSmall(FacePhotoAngle)

    var errorDescription: String? {
      switch self {
      case .needsFront: "Choose a front portrait first."
      case .missingRig: "The selected avatar’s face could not be fitted."
      case .unreadable(let angle): "The \(angle.rawValue.lowercased()) photo could not be opened."
      case .multipleFaces(let angle): "Choose a \(angle.rawValue.lowercased()) photo with only one face."
      case .tooSmall(let angle): "Choose a closer \(angle.rawValue.lowercased()) photo of your face."
      }
    }
  }
}
