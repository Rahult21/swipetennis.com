import ARKit
import AVFoundation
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
  private let capture = FittedHead.Capture()
  private var brightness: Float = 0
  private var facialHair = SIMD2<Float>.zero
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
    var surface = DepthGrid(vertices:vertices, indices:face.geometry.triangleIndices)
    defer { Self.clear(&surface.values) }
    var measurement = UniversalRig.scan(vertices,female:false)
    measurement?.head?.relief = UniversalRig.Relief(depth:surface.depth)
    guard var candidate = front ? measurement : rig else { throw FitError.badCapture }
    var portrait: PortraitFit?
    if let frontalImage {
      // Reuse the upright viewfinder frame. Missing 2D features should never
      // discard a valid depth scan or override its measured nose projection.
      if let details = try? Self.frontalDetails(frontalImage,female:false) {
        candidate.includeFrontalDetails(details.rig)
        portrait = details
      }
    } else if let measurement {
      candidate.includeSide(measurement,previousViews:measuredViews)
    }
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

    if front {
      // The portrait path already measures facial hair. For a live scan,
      // sample the tracked skin on both sides, away from the lips and neck.
      func light(_ x: Float, _ down: Float) -> Float? {
        var levels = [Float]()
        for i in -3...3 {
          for j in -3...3 {
            if let color = cameraColor(x+Float(i)*0.03,-down+Float(j)*0.03) {
              levels.append(simd_dot(color,SIMD3<Float>(0.30,0.59,0.11)))
            }
          }
        }
        guard levels.count > 24 else { return nil }
        return levels.sorted()[levels.count/2]
      }
      let shadow = [Float(-1),1].compactMap { side -> Float? in
        guard let cheek = light(side*0.56,0.39), cheek > 36,
              let jaw = light(side*0.49,1.31+candidate.chin/62) else { return nil }
        return 1-jaw/cheek
      }
      if shadow.count == 2, let bilateral = shadow.min() {
        candidate.head?.beard = min(1,max(0,(bilateral-0.20)*2.8))
      }
    }
    if let frontalImage, let portrait, let registration = portrait.registration,
       var rgba = try? Self.pixels(frontalImage) {
      defer { Self.clear(&rgba) }
      // The live viewfinder is mirrored. Use its upright landmarks only on
      // the front pass. Depth and both side passes stay in AR face space.
      try blend(rig:candidate,front:true,yaw:yaw,registration:registration,mirrored:true,edge:{ _,_ in 1 }) { x,y in
        let p = portrait.origin-portrait.right*x-portrait.down*y
        return Self.sample(rgba,at:p,width:frontalImage.width,height:frontalImage.height)
      }
      candidate.head?.registeredPortrait = true
    } else {
      try blend(rig:candidate,front:front,yaw:yaw,edge:surface.edgeFade,color:cameraColor)
    }
    if measurement != nil {
      // Fuse the anchor in face space. A synchronized TrueDepth sample can
      // recover surface detail between AR vertices, subject to a depth gate.
      func collect(_ sensor: ((Float,Float,Float) -> Float?)?) {
        capture.include(yaw:yaw) { x,down in
          guard let z = surface.depth(x:x,y:-down) else { return nil }
          guard let sensor, let measured = sensor(x,-down,z) else { return z }
          return measured
        }
      }
      if let depth = frame.capturedDepthData,
         abs(frame.capturedDepthDataTimestamp-frame.timestamp) < 0.045 {
        let map = depth.converting(toDepthDataType:kCVPixelFormatType_DepthFloat32).depthDataMap
        if CVPixelBufferLockBaseAddress(map,.readOnly) == kCVReturnSuccess {
          defer { CVPixelBufferUnlockBaseAddress(map,.readOnly) }
          let width = CVPixelBufferGetWidth(map), height = CVPixelBufferGetHeight(map)
          let stride = CVPixelBufferGetBytesPerRow(map)/MemoryLayout<Float>.stride
          let pixels = CVPixelBufferGetBaseAddress(map)?.assumingMemoryBound(to:Float.self)
          let sx = Float(width)/Float(CVPixelBufferGetWidth(buffer))
          let sy = Float(height)/Float(CVPixelBufferGetHeight(buffer))
          let cosine = transform.columns.2.z
          collect { x,y,z in
            guard let pixels, cosine > 0.7, abs(sx/sy-1) < 0.02 else { return nil }
            let local = transform * SIMD4(eyes+SIMD3(x,y,z)*spacing,1)
            guard local.z < -0.10 else { return nil }
            let uv = intrinsics * SIMD3(local.x,-local.y,-local.z)
            let col = Int(uv.x*sx/uv.z), row = Int(uv.y*sy/uv.z)
            guard col > 0, col+1 < width, row > 0, row+1 < height else { return nil }
            var sum: Float = 0, count: Float = 0
            for j in -1...1 {
              for i in -1...1 {
                let residual = -local.z-pixels[(row+j)*stride+col+i]
                if abs(residual) < 0.012 { sum += residual; count += 1 }
              }
            }
            guard count >= 5 else { return nil }
            return z+0.70*sum/(count*cosine*spacing)
          }
        } else { collect(nil) }
      } else { collect(nil) }
      measuredViews += 1
    }
    rig = candidate
  }

  private func blend(rig: UniversalRig, front: Bool, yaw: Float,
                     registration: FacePigment.Registration? = nil, mirrored: Bool = false,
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
    if front {
      let lit = max(simd_dot(near,SIMD3<Float>(0.30,0.59,0.11)),simd_dot(far,SIMD3<Float>(0.30,0.59,0.11)))
      let estimate = light+min(24,lit-light)
      let compensation: Float = registration == nil ? 0 : 24*FacePigment.smooth(estimate,116,165)
      brightness += (estimate+compensation-brightness)/Float(portraitCount+1)
      if let registration {
        // Sample the upper lip and the jaw separately. Uniform shadows
        // under the cheekbones are weak evidence of facial hair.
        func level(_ x: Float, _ y: Float) -> Float? {
          var samples = [Float]()
          for i in -2...2 {
            for j in -2...2 {
              guard let color = cameraColor(x+Float(i)*0.03,-y+Float(j)*0.025) else { continue }
              samples.append(simd_dot(color,SIMD3<Float>(0.30,0.59,0.11)))
            }
          }
          guard samples.count > 12 else { return nil }
          return samples.sorted()[samples.count/2]
        }
        let mouth = registration.mouth
        let density = [Float(-1),1].compactMap { sign -> SIMD2<Float>? in
          guard let high = level(sign*0.53,mouth-0.10),
                let low = level(sign*0.53,mouth+0.28),
                let lip = level(sign*0.18,mouth-0.18), high > 35 else { return nil }
          return SIMD2(FacePigment.smooth(1-low/high,0.08,0.42),
                       FacePigment.smooth(1-lip/high,0.22,0.59))
        }
        if density.count == 2 {
          let evidence = simd_min(density[0],density[1])
          let jaw = min(1,0.40*(rig.head?.beard ?? 0)+0.75*evidence.x)
          facialHair += (SIMD2(jaw,0.85*evidence.y)-facialHair)/Float(portraitCount+1)
        }
      }
    }
    var samples = 0
    for index in paint.indices {
      let x = 1.5-Float(index%256)/255*3
      let down = Float(index/256)/255*3.4-1.2
      let side = x*direction
      let coverage = registration == nil ? FacePigment.coverage(x:x,down:down)
        : FacePigment.Registration.coverage(x:x,down:down)
      let viewWeight: Float = front ? 1 : 0.78*FacePigment.smooth(side,0.45,0.78)
      guard coverage > 0, viewWeight > 0 else { continue }
      let outer = FacePigment.smooth(abs(x),0.5,1.0)
      let mapped = registration?.source(x:x,down:down,mirrored:mirrored)
      let sourceX = mapped?.x ?? x*(1+outer*rig.cheek/62)
      let sourceY = -(mapped?.y ?? down*(1+rig.chin/100))
      guard let color = cameraColor(sourceX,sourceY) else { continue }
      let weight = coverage*viewWeight*edge(sourceX,sourceY)
      guard weight > 0 else { continue }
      let reference = far+(near-far)*FacePigment.smooth(side,-0.5,0.5)
      let contrast = (color-reference)/(reference+32)
      // Preserve detail without baking in the source's colored lighting.
      let luminance = simd_dot(contrast,SIMD3<Float>(0.30,0.59,0.11))
      // The beard layer carries low-frequency jaw shading. Avoid doubling
      // shadows at the edge of the portrait when baking it.
      let attenuation = 1-0.80*(rig.head?.beard ?? 0)*FacePigment.smooth(down,0.52,0.98)
      let detail: SIMD3<Float>
      if registration != nil {
        // Keep the local pigment of the brows, nasal folds and facial hair.
        // Reduce the synthetic beard on the same pixels in the bake pass.
        let brow = (1-FacePigment.smooth(abs(down+0.22),0.065,0.17))
          * FacePigment.smooth(abs(x),0.12,0.29)
        let gain = 0.54+0.42*brow
        let chroma = contrast-SIMD3<Float>(repeating:luminance)
        detail = SIMD3<Float>(repeating:min(0.14,luminance*gain))+0.28*chroma
      } else {
        detail = (contrast*0.55 + SIMD3<Float>(repeating:luminance*0.30))*attenuation
      }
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
    let registered = rig.head?.registeredPortrait == true
    let shadeJaw = registered && !model.isWoman && facialHair != .zero
    for i in stride(from:0,to:map.bytes.count,by:4) {
      if i%65536 == 0 { try Task.checkCancellation() }
      let alpha = Int(map.bytes[i+3])
      if shadeJaw {
        let u = Float(i/4%skin.width)/Float(skin.width)
        let v = 1-Float(i/4/skin.width)/Float(skin.height)
        let amount = FacePigment.beardCoverage(u:u,v:v,jawDensity:facialHair.x,upperDensity:facialHair.y)
        if amount > 0 {
          let grain = Float(((i/4 &* 1103515245) >> 16)&255)/255
          for channel in 0..<3 {
            let original = Float(skin.bytes[i+channel])
            skin.bytes[i+channel] = UInt8(original*(1-amount*(0.29+0.43*grain)))
          }
        }
      }
      guard alpha > 6 else { continue }
      let x = min(255,(Int(map.bytes[i])*255+alpha/2)/alpha)
      let y = min(255,(Int(map.bytes[i+1])*255+alpha/2)/alpha)
      // The same eye-relative portrait can be previewed on either mesh.
      // The neutral woman's mouth sits 1.09 eye spans down, the man's 1.26.
      let row = registered && model.isWoman ? FacePigment.maleRow(forFemaleRow:y) : y
      let sample = paint[row*256+x]*(Float(alpha)/255)
      let side = abs(1.5-Float(x)/255*3)
      let h = Float(y)/255*3.4-1.2
      let jaw = FacePigment.smooth(h,1.26-1.06*side*side,1.53-0.82*side*side)
      let upper = (1-FacePigment.smooth(abs(h-1.056),0.01,0.14))*(1-FacePigment.smooth(side,0.21,0.52))
      let fade = (1-FacePigment.smooth(side,0.94,1.21))*(1-FacePigment.smooth(h,1.72,1.94))
      let beard = max(jaw,upper*0.55)*fade*(rig.head?.beard ?? 0)*sqrt(Float(alpha)/255)
        * (registered ? 0 : 1)
      guard sample.w > 0 || beard > 0 else { continue }
      let grain = Float(((i/4 &* 1103515245) >> 16)&255)/255
      for channel in 0..<3 {
        let base = Float(skin.bytes[i+channel])
        // Suppress the stock cheek markings under the user's own skin
        // detail. The moving eyes, lips and eyelids keep their materials.
        let strength: Float = registered ? 0.42 : 0.88
        let value = (base + (neutral[channel]-base)*sample.w*strength)*(1-beard*(0.17+0.36*grain))
        skin.bytes[i+channel] = UInt8(clamping:Int((value*(1+min(0.40,max(registered ? -0.85 : -0.65,sample[channel])))).rounded()))
      }
    }
    var fitted = rig
    fitted.female = model.isWoman
    fitted.reconstruction = capture.fit(rig:fitted,rgba:map.bytes)
    return CustomFaceAsset(id:UUID(),model:model,texture:try skin.png(),rig:fitted)
  }

  func finish() throws -> PlayerDraft {
    defer {
      capture.clear()
      Self.clear(&paint)
    }
    guard let rig else { throw FitError.badCapture }
    let left = AthleteModel.selected.leftHanded
    return try PlayerDraft(man:bake(.creatorBase(woman:false,leftHanded:left),rig:rig),
                           woman:bake(.creatorBase(woman:true,leftHanded:left),rig:rig),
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
    var mouthY: Float
    var registration: FacePigment.Registration?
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
    guard let rig = UniversalRig.portrait(female:female,cheek:cheek,jaw:cheek*0.88,chin:chin,
      brow:0.235,tilt:0,noseWidth:0.54,noseLength:distance*0.55,mouth:0.86,lip:0.115,
      mouthHeight:distance,eyeSize:0.14,temple:cheek,chinWidth:cheek*0.54)
      else { throw PhotoError.angle }
    let offset = simd_dot(lips,right)
    let registration = FacePigment.Registration(brow:0.235,nose:[offset*0.65,distance*0.68],
      mouth:[offset,distance],chin:chin,noseWidth:0.54,mouthWidth:0.86,cheek:cheek)
    return PortraitFit(origin:origin,right:right,rig:rig,basic:true,mouthY:distance,registration:registration)
  }

  private static func frontalDetails(_ image: CGImage, female: Bool) throws -> PortraitFit? {
    let request = VNDetectFaceLandmarksRequest()
    try VNImageRequestHandler(cgImage:image).perform([request])
    guard let faces = request.results, faces.count == 1, let face = faces.first,
          abs(face.yaw?.floatValue ?? 0) < 0.30 else { return nil }
    do { return try detailedFit(image,face:face,female:female) }
    catch { return try basicFit(image,face:face,female:female) }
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
    let eyelid = relative(marks.leftEye).map(\.y)
    let opening = (eyelid.max() ?? 0.14)-(eyelid.min() ?? 0)
    let temple = width(outline.filter { $0.y < 0.42 })/2
    let base = width(outline.filter { $0.y > chin*0.84 })/2
    guard var rig = UniversalRig.portrait(female:female,cheek:cheek,jaw:jawWidth,chin:chin,
      brow:-brow.y,tilt:-outer.y,noseWidth:width(nose),noseLength:bridge-0.12,
      mouth:width(lips),lip:lipCenter.y-upper,mouthHeight:lipCenter.y,eyeSize:opening,
      temple:temple > 0.6 ? temple : cheek,chinWidth:base > 0.24 ? base : cheek*0.54)
      else { throw PhotoError.angle }
    let inner = brows.filter { abs($0.x) < 0.44 }
    let outerBrow = brows.filter { (0.52...0.80).contains(abs($0.x)) }
    if let start = try? center(inner), let peak = try? center(outerBrow) {
      rig.head?.browArch = 3*tanh((start.y-peak.y)*14)
    }
    let seam = (try? center(relative(marks.innerLips))) ?? lipCenter
    let noseCenter = try center(nose)
    let registration = FacePigment.Registration(brow:-brow.y,nose:[noseCenter.x,bridge],
      mouth:seam,chin:chin,noseWidth:width(nose),mouthWidth:width(lips),cheek:cheek)
    return PortraitFit(origin:origin,right:right,rig:rig,mouthY:lipCenter.y,registration:registration)
  }

  private static func pixels(_ image: CGImage) throws -> [UInt8] {
    let w = image.width, h = image.height
    var bytes = [UInt8](repeating:0,count:w*h*4)
    try bytes.withUnsafeMutableBytes { buffer in
      guard let context = CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,
        bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
        bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { throw PhotoError.invalid }
      context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
    }
    return bytes
  }

  private static func sample(_ bytes: [UInt8], at p: SIMD2<Float>, width: Int, height: Int) -> SIMD3<Float>? {
    guard p.x >= 0, p.y >= 0, p.x < Float(width), p.y < Float(height) else { return nil }
    let i = (Int(p.y)*width+Int(p.x))*4
    return SIMD3(Float(bytes[i]),Float(bytes[i+1]),Float(bytes[i+2]))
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
    let origin = geometry.origin, right = geometry.right, down = geometry.down
    var rig = geometry.rig
    try Task.checkCancellation()
    var bytes = try Self.pixels(image)
    defer { Self.clear(&bytes) }
    // Sample both sides in eye coordinates to reduce directional lighting bias.
    func light(_ x: Float, _ y: Float, _ radius: Float) -> Float? {
      var values = [Float]()
      for row in -4...4 {
        for col in -4...4 {
          let p = origin+right*(x+Float(col)*radius/4)+down*(y+Float(row)*radius/4)
          guard p.x >= 0, p.y >= 0, p.x < Float(w), p.y < Float(h) else { continue }
          let i = (Int(p.y)*w+Int(p.x))*4
          values.append(simd_dot(SIMD3(Float(bytes[i]),Float(bytes[i+1]),Float(bytes[i+2])),SIMD3(0.3,0.59,0.11)))
        }
      }
      guard values.count > 40 else { return nil }
      return values.sorted()[values.count/2]
    }
    let sides: [Float] = [-1,1]
    let shadow = sides.compactMap { side -> Float? in
      guard let skin = light(side*0.56,0.39,0.13), skin > 36,
            let jaw = light(side*0.52,geometry.mouthY+0.26,0.13) else { return nil }
      return 1-jaw/skin
    }
    if let bilateral = shadow.min(), shadow.count == 2 {
      rig.head?.beard = min(1,max(0,(bilateral-0.13)*2.8))
    }
    let hairSamples = [-1.10,-1.28,-1.46].compactMap { light(0,Float($0),0.15) }
    if let hair = hairSamples.min(), let forehead = light(0,-0.55,0.12),
       hair < forehead*0.86 {
      rig.head?.hairLight = hair
      rig.crown = -37+31*max(0,1-hair/forehead)
      if let left = light(-0.61,-0.94,0.16), let right = light(0.61,-0.94,0.16) {
        rig.sweep = 19*tanh((right-left)/50)
      }
    }
    if geometry.basic {
      // Bound the fallback by bilateral evidence. The nostril shadows
      // locate the alar base and the dark lip seam ends at each corner.
      func extent(_ y: Float, from: Int, through: Int) -> Float? {
        let widths = sides.compactMap { side -> Float? in
          var edge: Float?
          for i in from...through {
            let x = side*Float(i)/40
            guard let above = light(x,y-0.11,0.04),
                  let below = light(x,y+0.11,0.04) else { continue }
            let strip = (-2...2).compactMap { light(x,y+Float($0)*0.025,0.02) }
            if let low = strip.min(), low < (above+below)*0.39 { edge = abs(x) }
          }
          return edge
        }
        guard widths.count == 2, abs(widths[0]-widths[1]) < 0.13 else { return nil }
        return widths[0]+widths[1]
      }
      if let width = extent(geometry.mouthY*0.60,from:4,through:13) {
        rig.noseWidth = 3*tanh((width-0.42)*7)
      }
      if let width = extent(geometry.mouthY,from:13,through:24) {
        rig.lipWidth = 6*tanh((width-0.86)*4)
      }
      var best: Float = .infinity
      for step in 3...9 {
        let height = Float(step)*0.04
        if let l = light(-0.5,-height,0.05), let r = light(0.5,-height,0.05), l+r < best {
          best = l+r
          rig.brow = 3*tanh((height-0.235)*10)
        }
      }
    }
    var combined = self.rig ?? rig
    if portraitCount > 0 { combined.includeSide(rig,previousViews:portraitCount) }
    if !geometry.basic {
      combined.includeFrontalDetails(rig)
      detailCount += 1
    }
    if geometry.registration != nil { combined.head?.registeredPortrait = true }
    self.rig = combined
    // blend already reverses the -Z facing court atlas into viewer space.
    try blend(rig:rig,front:true,yaw:0,registration:geometry.registration,edge:{ _,_ in 1 }) { x,y in
      // Avatar Y points up. Raster rows increase down the image.
      let p = origin+right*x-down*y
      return Self.sample(bytes,at:p,width:w,height:h)
    }
    try Task.checkCancellation()
    portraitCount += 1
  }
}
