import ARKit
import CoreGraphics
import ImageIO

/// Accumulate only the selected model's skin. Camera buffers are borrowed for
/// one delegate callback and never encoded, saved, or held between poses.
final class CustomFaceFitting {
  enum FitError: Error { case missingRig, badCapture }
  private let model: AthleteModel
  private let map: Raster
  private var skin: Raster
  private var shape: PlayerFaceShape?

  init(model: AthleteModel) throws {
    self.model = model
    map = try Raster(model.meshName+"FaceMap.png", mask:true)
    skin = try Raster(model.meshName+"Skin.jpg", mask:false)
    guard map.width == skin.width, map.height == skin.height else { throw FitError.missingRig }
  }

  deinit {
    Self.clear(&skin.bytes)
  }

  private static func clear<Element>(_ array: inout [Element]) where Element: BitwiseCopyable {
    array.withUnsafeMutableBytes { buffer in
      if let address = buffer.baseAddress { memset_s(address,buffer.count,0,buffer.count) }
    }
  }

  func add(_ frame: ARFrame, face: ARFaceAnchor, yaw: Float, front: Bool) throws {
    let left = face.leftEyeTransform.columns.3
    let right = face.rightEyeTransform.columns.3
    let center = (left+right)*0.5
    let spacing = simd_distance(left,right)
    guard (0.035...0.095).contains(spacing) else { throw FitError.badCapture }
    let eyes = SIMD3(center.x,center.y,center.z)
    var vertices = face.geometry.vertices.map { ($0-eyes)/spacing }
    defer { Self.clear(&vertices) }
    if front { shape = PlayerFaceShape(vertices:vertices) }
    guard let shape else { throw FitError.badCapture }
    var surface = DepthGrid(vertices:vertices, indices:face.geometry.triangleIndices)
    defer { Self.clear(&surface.values) }
    let camera = frame.camera
    let transform = camera.transform.inverse * face.transform
    let buffer = frame.capturedImage
    guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
          CVPixelBufferLockBaseAddress(buffer,.readOnly) == kCVReturnSuccess else { throw FitError.badCapture }
    defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
    guard let pixels = CameraPixels(buffer) else { throw FitError.badCapture }
    let intrinsics = camera.intrinsics
    func cameraColor(_ x: Float, _ y: Float) -> SIMD3<Float>? {
      guard let z = surface.depth(x:x,y:y) else { return nil }
      let position = eyes + SIMD3(x,y,z)*spacing
      let local = transform * SIMD4(position,1)
      guard local.z < -0.05 else { return nil }
      let uv = intrinsics * SIMD3(local.x,-local.y,-local.z)
      return pixels.color(x:uv.x/uv.z,y:uv.y/uv.z)
    }

    // Normalize each cheek separately. A side frame can have very different
    // exposure from the front and the kit already applies its own skin tint.
    func cheek(_ sign: Float) -> SIMD3<Float>? {
      var sum = SIMD3<Float>.zero
      var count: Float = 0
      for row in 0..<6 {
        for column in 0..<6 {
          if let sample = cameraColor(sign*(0.43+Float(column)*0.045),-0.33-Float(row)*0.043) {
            sum += sample
            count += 1
          }
        }
      }
      guard count >= 18 else { return nil }
      let mean = sum/count
      let brightness = simd_dot(mean,SIMD3(0.30,0.59,0.11))
      guard brightness > 24, brightness < 248 else { return nil }
      return mean
    }

    let direction: Float = yaw > 0 ? 1 : -1
    guard let near = cheek(direction), let far = front ? cheek(-direction) : near else {
      throw FitError.badCapture
    }
    var samples = 0
    for index in stride(from:0,to:map.bytes.count,by:4) {
      let alpha = Float(map.bytes[index+3])
      guard alpha > 6 else { continue }
      // The court head points toward -Z. ARKit faces +Z, with +Y up.
      let x = 1.5-Float(map.bytes[index])/alpha*3
      let down = Float(map.bytes[index+1])/alpha*3.4-1.2
      let side = x*direction
      let coverage = FacePigment.coverage(x:x,down:down)
      let viewWeight = front ? 0.92 : 0.78*FacePigment.smooth(side,0.45,0.78)
      guard coverage > 0, viewWeight > 0 else { continue }
      let outer = FacePigment.smooth(abs(x),0.5,1.0)
      let sourceX = x*(1+outer*Float(shape.cheekWidth)/62)
      let sourceY = -down*(1+Float(shape.chinLength)/100)
      guard let color = cameraColor(sourceX,sourceY) else { continue }
      let weight = alpha/255*coverage*viewWeight*surface.edgeFade(x:sourceX,y:sourceY)
      guard weight > 0 else { continue }
      let reference = far+(near-far)*FacePigment.smooth(side,-0.5,0.5)
      // Transfer freckles, stubble and local color variation relative to
      // cheek skin. The resulting base color still responds to court lighting.
      let detail = (color-reference)/(reference+32)
      for channel in 0..<3 {
        let base = Float(skin.bytes[index+channel])
        let gain = 1+weight*min(0.36,max(-0.60,detail[channel]))
        skin.bytes[index+channel] = UInt8(clamping:Int((base*gain).rounded()))
      }
      samples += 1
    }
    guard samples > 100 else { throw FitError.badCapture }
  }

  func finish() throws -> CustomFaceAsset {
    guard let shape else { throw FitError.badCapture }
    return CustomFaceAsset(id:UUID(),model:model,texture:try skin.png(),shape:shape)
  }

  /// Rasterize the visible front of the AR mesh in eye-relative coordinates.
  /// Gaps (eyes, mouth, beyond the jaw) keep the animated model's own material.
  private struct DepthGrid {
    static let size = 320
    var values = [Float](repeating:-.infinity,count:size*size)

    init(vertices: [SIMD3<Float>], indices: [Int16]) {
      var points = vertices.map { SIMD3($0.x*100+160,120-$0.y*100,$0.z) }
      defer { CustomFaceFitting.clear(&points) }
      for i in stride(from:0,to:indices.count,by:3) {
        let a = points[Int(indices[i])], b = points[Int(indices[i+1])], c = points[Int(indices[i+2])]
        let ab = b-a, ac = c-a
        let det = ab.x*ac.y-ab.y*ac.x
        guard abs(det) > 0.0001 else { continue }
        let left = max(0,Int(min(a.x,b.x,c.x))), right = min(Self.size-1,Int(max(a.x,b.x,c.x)))
        let top = max(0,Int(min(a.y,b.y,c.y))), bottom = min(Self.size-1,Int(max(a.y,b.y,c.y)))
        guard left <= right, top <= bottom else { continue }
        for row in top...bottom {
          for column in left...right {
            let dx = Float(column)-a.x, dy = Float(row)-a.y
            let u = (dx*ac.y-dy*ac.x)/det, v = (dy*ab.x-dx*ab.y)/det
            guard u >= 0, v >= 0, u+v <= 1 else { continue }
            let index = row*Self.size+column
            values[index] = max(values[index],a.z+ab.z*u+ac.z*v)
          }
        }
      }
    }

    func edgeFade(x: Float, y: Float) -> Float {
      for step in 1...4 {
        let radius = Float(step)*0.025
        if depth(x:x-radius,y:y) == nil || depth(x:x+radius,y:y) == nil ||
           depth(x:x,y:y-radius) == nil || depth(x:x,y:y+radius) == nil {
          return Float(step-1)/4
        }
      }
      return 1
    }

    func depth(x: Float, y: Float) -> Float? {
      let column = Int((x*100+160).rounded()), row = Int((120-y*100).rounded())
      guard (0..<Self.size).contains(column), (0..<Self.size).contains(row) else { return nil }
      let value = values[row*Self.size+column]
      return value.isFinite ? value : nil
    }
  }

  private struct CameraPixels {
    let luma, chroma: UnsafePointer<UInt8>
    let width, height, yStride, uvStride: Int

    init?(_ buffer: CVPixelBuffer) {
      guard let y = CVPixelBufferGetBaseAddressOfPlane(buffer,0),
            let uv = CVPixelBufferGetBaseAddressOfPlane(buffer,1) else { return nil }
      luma = UnsafePointer(y.assumingMemoryBound(to:UInt8.self))
      chroma = UnsafePointer(uv.assumingMemoryBound(to:UInt8.self))
      width = CVPixelBufferGetWidth(buffer)
      height = CVPixelBufferGetHeight(buffer)
      yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer,0)
      uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer,1)
    }

    func color(x: Float, y: Float) -> SIMD3<Float>? {
      guard x >= 0, y >= 0, x < Float(width-1), y < Float(height-1) else { return nil }
      let col = Int(x), row = Int(y)
      let index = row*yStride+col
      let dx = x-Float(col), dy = y-Float(row)
      let top = Float(luma[index])*(1-dx)+Float(luma[index+1])*dx
      let bottom = Float(luma[index+yStride])*(1-dx)+Float(luma[index+yStride+1])*dx
      let brightness = top*(1-dy)+bottom*dy
      let uv = row/2*uvStride+col/2*2
      let cb = Float(chroma[uv])-128, cr = Float(chroma[uv+1])-128
      return SIMD3(brightness+1.402*cr,brightness-0.344136*cb-0.714136*cr,brightness+1.772*cb)
    }
  }

  private struct Raster {
    let width, height: Int
    var bytes: [UInt8]

    init(_ name: String, mask: Bool) throws {
      guard let url = Bundle.main.url(forResource:name,withExtension:nil),
            let source = CGImageSourceCreateWithURL(url as CFURL,nil),
            let image = CGImageSourceCreateImageAtIndex(source,0,nil) else { throw FitError.missingRig }
      width = image.width
      height = image.height
      var data = [UInt8](repeating:0,count:image.width*image.height*4)
      let alpha = mask ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
      try data.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data:buffer.baseAddress,width:image.width,height:image.height,
          bitsPerComponent:8,bytesPerRow:image.width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
          bitmapInfo:alpha.rawValue) else { throw FitError.missingRig }
        context.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
      }
      bytes = data
    }

    func png() throws -> Data {
      let data = NSMutableData()
      guard let provider = CGDataProvider(data:Data(bytes) as CFData),
            let image = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,
              bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
              bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),
              provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent),
            let dest = CGImageDestinationCreateWithData(data,"public.png" as CFString,1,nil) else {
        throw FitError.missingRig
      }
      CGImageDestinationAddImage(dest,image,nil)
      guard CGImageDestinationFinalize(dest) else { throw FitError.missingRig }
      return data as Data
    }
  }
}
