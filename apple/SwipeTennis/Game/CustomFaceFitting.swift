import ARKit
import CoreGraphics
import CoreImage
import CoreML
import ImageIO
import Vision

/// Accumulate only the selected model's skin. Camera buffers are borrowed for
/// one delegate callback and never encoded, saved, or held between poses.
final class CustomFaceFitting {
  enum FitError: Error { case missingRig, badCapture }
  // An eye-relative field of local color differences, independent of any
  // player or UV layout. No input photo survives the fitting pass.
  private var paint = [SIMD4<Float>](repeating:.zero,count:256*256)
  private var rig: UniversalRig?
  private var measuredViews = 0
  private var brightness: Float = 0
  private var portraitCount = 0
  private var detailCount = 0

  deinit { Self.clear(&paint) }

  private static func clear<Element>(_ array: inout [Element]) where Element: BitwiseCopyable {
    array.withUnsafeMutableBytes { buffer in
      if let address = buffer.baseAddress { memset_s(address,buffer.count,0,buffer.count) }
    }
  }

  func add(_ frame: ARFrame, face: ARFaceAnchor, yaw: Float, frontalImage: CGImage?) throws {
    let front = frontalImage != nil
    let left = face.leftEyeTransform.columns.3
    let right = face.rightEyeTransform.columns.3
    let center = (left+right)*0.5
    let spacing = simd_distance(left,right)
    guard (0.035...0.095).contains(spacing) else { throw FitError.badCapture }
    let eyes = SIMD3(center.x,center.y,center.z)
    var vertices = face.geometry.vertices.map { ($0-eyes)/spacing }
    defer { Self.clear(&vertices) }
    let measurement = UniversalRig.scan(vertices,female:false)
    guard var candidate = front ? measurement : rig else { throw FitError.badCapture }
    if let frontalImage {
      // Reuse the upright viewfinder frame. Missing 2D features should never
      // discard a valid depth scan or override its measured nose projection.
      if let details = try? Self.frontalDetails(frontalImage,female:false) {
        candidate.includeFrontalDetails(details)
      }
    } else if let measurement {
      candidate.includeSide(measurement,previousViews:measuredViews)
    }
    var surface = DepthGrid(vertices:vertices, indices:face.geometry.triangleIndices)
    defer { Self.clear(&surface.values) }
    let camera = frame.camera
    let transform = camera.transform.inverse * face.transform
    let buffer = frame.capturedImage
    guard CVPixelBufferGetPlaneCount(buffer) == 2,
          [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            .contains(CVPixelBufferGetPixelFormatType(buffer)),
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

    try blend(rig:candidate,front:front,yaw:yaw,edge:surface.edgeFade,color:cameraColor)
    rig = candidate
    if measurement != nil { measuredViews += 1 }
  }

  private func blend(rig: UniversalRig, front: Bool, yaw: Float,
                     edge: (Float, Float) -> Float,
                     color cameraColor: (Float, Float) -> SIMD3<Float>?) throws {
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
      guard count >= 12 else { return nil }
      let mean = sum/count
      let brightness = simd_dot(mean,SIMD3(0.30,0.59,0.11))
      guard brightness > 24, brightness < 248 else { return nil }
      return mean
    }

    let direction: Float = yaw > 0 ? 1 : -1
    guard let near = cheek(direction), let far = front ? cheek(-direction) : near else {
      throw FitError.badCapture
    }
    let light = simd_dot((near+far)*0.5,SIMD3<Float>(0.30,0.59,0.11))
    if front { brightness += (light-brightness)/Float(portraitCount+1) }
    var samples = 0
    for index in paint.indices {
      let x = 1.5-Float(index%256)/255*3
      let down = Float(index/256)/255*3.4-1.2
      let side = x*direction
      let coverage = FacePigment.coverage(x:x,down:down)
      let viewWeight: Float = front ? 1 : 0.78*FacePigment.smooth(side,0.45,0.78)
      guard coverage > 0, viewWeight > 0 else { continue }
      let outer = FacePigment.smooth(abs(x),0.5,1.0)
      let sourceX = x*(1+outer*rig.cheek/62)
      let sourceY = -down*(1+rig.chin/100)
      guard let color = cameraColor(sourceX,sourceY) else { continue }
      let weight = coverage*viewWeight*edge(sourceX,sourceY)
      guard weight > 0 else { continue }
      let reference = far+(near-far)*FacePigment.smooth(side,-0.5,0.5)
      let contrast = (color-reference)/(reference+32)
      // Preserve detail without baking in the source's colored lighting.
      let luminance = simd_dot(contrast,SIMD3<Float>(0.30,0.59,0.11))
      let detail = contrast*0.55 + SIMD3<Float>(repeating:luminance*0.30)
      let sample = SIMD4(detail*weight,weight)
      if front {
        paint[index] += (sample-paint[index])/Float(portraitCount+1)
      } else {
        paint[index] = paint[index]*(1-weight)+sample
      }
      samples += 1
    }
    guard samples > 100 else { throw FitError.badCapture }
  }

  // Bake both UV layouts only after fitting. Keep one when the user saves.
  private func bake(_ model: AthleteModel, rig: UniversalRig) throws -> CustomFaceAsset {
    let map = try Raster(model.meshName+"FaceMap.png",mask:true)
    var skin = try Raster(model.meshName+"Skin.jpg",mask:false)
    defer { Self.clear(&skin.bytes) }
    guard map.width == skin.width, map.height == skin.height else { throw FitError.missingRig }
    var total = SIMD3<Float>.zero
    var count: Float = 0
    for i in stride(from:0,to:map.bytes.count,by:16) where map.bytes[i+3] > 240 {
      // Estimate unmarked skin from the cheeks only. Hairline, brows and
      // lip pigments would otherwise darken the whole face unevenly.
      let x = abs(Int(map.bytes[i])-128), y = Int(map.bytes[i+1])
      guard (37...57).contains(x), (115...138).contains(y) else { continue }
      total += SIMD3(Float(skin.bytes[i]),Float(skin.bytes[i+1]),Float(skin.bytes[i+2]))
      count += 1
    }
    guard count > 0 else { throw FitError.missingRig }
    let neutral = total/count
    for i in stride(from:0,to:map.bytes.count,by:4) {
      if i%65536 == 0 { try Task.checkCancellation() }
      let alpha = Int(map.bytes[i+3])
      guard alpha > 6 else { continue }
      let x = min(255,(Int(map.bytes[i])*255+alpha/2)/alpha)
      let y = min(255,(Int(map.bytes[i+1])*255+alpha/2)/alpha)
      let sample = paint[y*256+x]*(Float(alpha)/255)
      guard sample.w > 0 else { continue }
      for channel in 0..<3 {
        let base = Float(skin.bytes[i+channel])
        // Suppress the stock cheek markings under the user's own skin
        // detail. The moving eyes, lips and eyelids keep their materials.
        let value = base + (neutral[channel]-base)*sample.w*0.68
        skin.bytes[i+channel] = UInt8(clamping:Int((value*(1+min(0.40,max(-0.65,sample[channel])))).rounded()))
      }
    }
    var fitted = rig
    fitted.female = model.isWoman
    return CustomFaceAsset(id:UUID(),model:model,texture:try skin.png(),rig:fitted)
  }

  func finish() throws -> PlayerDraft {
    guard let rig else { throw FitError.badCapture }
    return try PlayerDraft(man:bake(.man,rig:rig),woman:bake(.woman,rig:rig),
                           tone:PlayerDraft.tone(brightness),basic:portraitCount > 0 && detailCount == 0)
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
    let limited: Bool

    init?(_ buffer: CVPixelBuffer) {
      guard let y = CVPixelBufferGetBaseAddressOfPlane(buffer,0),
            let uv = CVPixelBufferGetBaseAddressOfPlane(buffer,1) else { return nil }
      limited = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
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
      if limited {
        let y = (brightness-16)*1.164
        return SIMD3(y+1.596*cr,y-0.392*cb-0.813*cr,y+2.017*cb)
      }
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

extension CustomFaceFitting {
  enum PhotoError: LocalizedError {
    case invalid, multiple, tooSmall, angle, landmarks
    var errorDescription: String? {
      switch self {
      case .invalid: "Couldn’t read that image. Choose a different photo."
      case .multiple: "Choose a photo with only you in the frame."
      case .tooSmall: "Use a closer photo with your full face visible."
      case .angle: "Look straight at the camera with both eyes visible."
      case .landmarks: "Couldn’t find a clear face. Try a brighter, front-facing portrait."
      }
    }
  }

  private struct PortraitFit {
    var origin, right: SIMD2<Float>
    var rig: UniversalRig
    var basic = false
    var down: SIMD2<Float> { SIMD2(-right.y,right.x) }
  }

  // Some devices can return an accurate face box but unusable landmarks
  // (including overlapping eyes). Recheck the eyes and mouth independently.
  private static func basicFit(_ image: CGImage, face: VNFaceObservation, female: Bool) throws -> PortraitFit {
    let detector = CIDetector(ofType:CIDetectorTypeFace,context:CIContext(options:[.useSoftwareRenderer:true]),
                              options:[CIDetectorAccuracy:CIDetectorAccuracyHigh])
    let faces = detector?.features(in:CIImage(cgImage:image)) ?? []
    guard faces.count <= 1 else { throw PhotoError.multiple }
    guard let f = faces.first as? CIFaceFeature, f.hasLeftEyePosition, f.hasRightEyePosition,
          f.hasMouthPosition else { throw PhotoError.landmarks }
    func raster(_ p: CGPoint) -> SIMD2<Float> { SIMD2(Float(p.x),Float(image.height)-Float(p.y)) }
    let a = raster(f.leftEyePosition), b = raster(f.rightEyePosition)
    let origin = (a+b)*0.5, right = a.x < b.x ? b-a : a-b
    let spacing = simd_length(right)
    guard spacing >= 40 else { throw PhotoError.tooSmall }
    let width = Float(face.boundingBox.width)*Float(image.width)/spacing
    let lips = (raster(f.mouthPosition)-origin)/(spacing*spacing)
    let distance = simd_dot(lips,SIMD2(-right.y,right.x))
    guard (1.65...3.4).contains(width), abs(simd_dot(lips,right)) < 0.28,
          (0.62...1.50).contains(distance) else { throw PhotoError.angle }
    // This pass only locates three points. Keep unobserved features neutral.
    let cheek = width*0.43
    let jawLine = (Float(1-face.boundingBox.minY)*Float(image.height)-origin.y)/spacing
    let chin = (1.15...2.20).contains(jawLine) ? (jawLine+distance+0.58)/2 : distance+0.58
    guard let rig = UniversalRig.fit(female:female,cheek:cheek,jaw:cheek*0.79,chin:chin,
      brow:0.31,tilt:0,noseWidth:0.56,noseLength:0.57,depth:nil,mouth:0.82,lip:0.115)
    else { throw PhotoError.landmarks }
    return PortraitFit(origin:origin,right:right,rig:rig,basic:true)
  }

  private static func frontalDetails(_ image: CGImage, female: Bool) throws -> UniversalRig? {
    let request = VNDetectFaceLandmarksRequest()
    try VNImageRequestHandler(cgImage:image).perform([request])
    guard let faces = request.results, faces.count == 1, let face = faces.first,
          abs(face.yaw?.floatValue ?? 0) < 0.30 else { return nil }
    return try detailedFit(image,face:face,female:female).rig
  }

  private static func detailedFit(_ image: CGImage, face: VNFaceObservation, female: Bool) throws -> PortraitFit {
    guard let marks = face.landmarks else { throw PhotoError.landmarks }
    let w = image.width, h = image.height
    func pixels(_ region: VNFaceLandmarkRegion2D?) -> [SIMD2<Float>] {
      let box = face.boundingBox
      return (region?.normalizedPoints ?? []).map { p in
        SIMD2(Float((box.minX+p.x*box.width)*CGFloat(w)),Float((1-box.minY-p.y*box.height)*CGFloat(h)))
      }
    }
    func center(_ points: [SIMD2<Float>]) throws -> SIMD2<Float> {
      guard !points.isEmpty else { throw PhotoError.landmarks }
      return points.reduce(.zero,+)/Float(points.count)
    }
    let a = try center(pixels(marks.leftEye)), b = try center(pixels(marks.rightEye))
    let origin = (a+b)*0.5, right = a.x < b.x ? b-a : a-b
    let spacing = simd_length(right)
    guard (0.28...0.57).contains(spacing/(Float(face.boundingBox.width)*Float(w)))
    else { throw PhotoError.landmarks }
    guard spacing >= 40 else { throw PhotoError.tooSmall }
    let down = SIMD2(-right.y,right.x)
    func relative(_ region: VNFaceLandmarkRegion2D?) -> [SIMD2<Float>] {
      pixels(region).map { p in
        let v = (p-origin)/(spacing*spacing)
        return SIMD2(simd_dot(v,right),simd_dot(v,down))
      }
    }
    let outline = relative(marks.faceContour), lips = relative(marks.outerLips)
    let nose = relative(marks.nose), brows = relative(marks.leftEyebrow)+relative(marks.rightEyebrow)
    let eyes = relative(marks.leftEye)+relative(marks.rightEye)
    func width(_ group: [SIMD2<Float>]) -> Float {
      (group.map(\.x).max() ?? 0)-(group.map(\.x).min() ?? 0)
    }
    let lipCenter = try center(lips)
    guard let chin = outline.map(\.y).max(), let bridge = nose.map(\.y).max(),
          let upper = lips.map(\.y).min(), !brows.isEmpty, width(lips) > 0.30,
          let outer = eyes.max(by:{ abs($0.x) < abs($1.x) }) else { throw PhotoError.landmarks }
    let jaw = outline.filter { $0.y >= 0.84 && $0.y < 1.35 }
    let cheek = width(outline)/2
    let jawWidth = jaw.count >= 2 && width(jaw) > 0.8 ? width(jaw)/2 : 0.8*cheek
    let brow = try center(brows)
    guard let rig = UniversalRig.fit(female:female,cheek:cheek,jaw:jawWidth,chin:chin,
      brow:-brow.y,tilt:-outer.y,noseWidth:width(nose),noseLength:bridge-0.12,
      depth:nil,mouth:width(lips),lip:lipCenter.y-upper) else { throw PhotoError.angle }
    return PortraitFit(origin:origin,right:right,rig:rig)
  }

  // Both the camera and Photos picker supply encoded data. Apply EXIF rotation
  // before detection and sample the same upright image for the skin atlas.
  func addPortrait(_ data: Data) throws {
    let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
      kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1600]
    guard let source = CGImageSourceCreateWithData(data as CFData,nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
    else { throw PhotoError.invalid }
    let request = VNDetectFaceLandmarksRequest()
    #if targetEnvironment(simulator)
    if let cpu = try request.supportedComputeStageDevices[.main]?.first(where:{
      if case .cpu = $0 { return true }
      return false
    }) { request.setComputeDevice(cpu,for:.main) }
    #endif
    try VNImageRequestHandler(cgImage:image).perform([request])
    let faces = request.results ?? []
    guard faces.count <= 1 else { throw PhotoError.multiple }
    guard let face = faces.first else { throw PhotoError.landmarks }
    guard abs(face.yaw?.floatValue ?? 0) < 0.42 else { throw PhotoError.angle }
    let geometry: PortraitFit
    do { geometry = try Self.detailedFit(image,face:face,female:false) }
    catch { geometry = try Self.basicFit(image,face:face,female:false) }
    let w = image.width, h = image.height
    let origin = geometry.origin, right = geometry.right, down = geometry.down, rig = geometry.rig
    try Task.checkCancellation()
    var bytes = [UInt8](repeating:0,count:w*h*4)
    defer { Self.clear(&bytes) }
    try bytes.withUnsafeMutableBytes { buffer in
      guard let context = CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,
        bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
        bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { throw PhotoError.invalid }
      context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
    }
    var combined = self.rig ?? rig
    if portraitCount > 0 { combined.includeSide(rig,previousViews:portraitCount) }
    if !geometry.basic {
      combined.includeFrontalDetails(rig)
      detailCount += 1
    }
    self.rig = combined
    // blend already reverses the -Z facing court atlas into viewer space.
    try blend(rig:rig,front:true,yaw:0,edge:{ _,_ in 1 }) { x,y in
      // Avatar Y points up. Raster rows increase down the image.
      let p = origin+right*x-down*y
      guard p.x >= 0, p.y >= 0, p.x < Float(w), p.y < Float(h) else { return nil }
      let i = (Int(p.y)*w+Int(p.x))*4
      return SIMD3(Float(bytes[i]),Float(bytes[i+1]),Float(bytes[i+2]))
    }
    try Task.checkCancellation()
    portraitCount += 1
  }
}
