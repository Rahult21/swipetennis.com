import Foundation

/// The saved player contains only a body-specific displacement field in bind
/// space. No camera points, AR mesh, depth samples or calibration are encoded.
struct FittedHead: Codable, Equatable, Sendable {
  private static let columns = 33, rows = 37
  private static let pitch: Float = 0.075
  private static let size = columns * rows
  private static let unit: Float = 0.000125
  private let offsets: [Int8]
  let views: Int

  // Engine +X is the athlete's right, +Y is up and the player faces -Z.
  // The fitting coordinates are viewer right, down and toward the camera.
  private static func eyes(_ female: Bool) -> SIMD3<Float> {
    female ? [0,1.67032,-0.13449] : [0,1.66940,-0.14104]
  }
  private static func spacing(_ female: Bool) -> Float { female ? 0.06635 : 0.06270 }

  private static func grid(_ x: Float, _ down: Float) -> SIMD2<Float> {
    SIMD2(x,down)/pitch + [16,11]
  }

  private static func index(_ column: Int, _ row: Int) -> Int {
    row*columns+column
  }

  /// Cubic B-splines keep derivatives continuous across cell boundaries.
  /// Every piece of a moving feature receives the same local translation.
  func apply(to fitted: SIMD3<Float>, rest: SIMD3<Float>, female: Bool) -> SIMD3<Float> {
    guard offsets.count == Self.size*3 else { return fitted }
    let p = (Self.eyes(female)-rest)/Self.spacing(female)
    let g = Self.grid(p.x,p.y)
    guard g.x >= 1, g.x < Float(Self.columns-2), g.y >= 1, g.y < Float(Self.rows-2),
          p.z > -1.1 else { return fitted }
    func spline(_ t: Float) -> SIMD4<Float> {
      let a = 1-t
      return SIMD4(a*a*a,4-6*t*t+3*t*t*t,4-6*a*a+3*a*a*a,t*t*t)/6
    }
    let x = Int(g.x), y = Int(g.y)
    let wx = spline(g.x-Float(x)), wy = spline(g.y-Float(y))
    var shift = SIMD3<Float>.zero
    for j in 0...3 {
      for i in 0...3 {
        let n = Self.index(x+i-1,y+j-1)*3
        let delta = SIMD3(Float(offsets[n]),Float(offsets[n+1]),Float(offsets[n+2]))
        shift += delta*(wx[i]*wy[j])
      }
    }
    let front = FacePigment.smooth(p.z,-1.1,-0.13)
    let side = 1-FacePigment.smooth(abs(p.x),0.89,1.12)
    let vertical = FacePigment.smooth(p.y,-0.74,-0.45)*(1-FacePigment.smooth(p.y,1.61,1.79))
    return fitted - shift*(Self.unit*front*side*vertical)
  }

  /// Face-space fusion exists only for the duration of one scan. The grid is
  /// uniformly sampled, independent of the density of ARKit's triangles.
  final class Capture {
    private var samples = [SIMD2<Float>](repeating:.zero,count:size)
    private(set) var views = 0

    func clear() {
      samples.withUnsafeMutableBytes { bytes in
        if let base = bytes.baseAddress { memset_s(base,bytes.count,0,bytes.count) }
      }
      views = 0
    }
    deinit { clear() }

    @discardableResult
    func include(yaw: Float, depth: (Float,Float) -> Float?) -> Bool {
      guard views < 3, yaw.isFinite, abs(yaw) <= 0.65 else { return false }
      var taken = 0
      var pose = [SIMD2<Float>](repeating:.zero,count:size)
      defer {
        pose.withUnsafeMutableBytes { bytes in
          if let base = bytes.baseAddress { memset_s(base,bytes.count,0,bytes.count) }
        }
      }
      for row in 0..<rows {
        let down = Float(row-11)*pitch
        for column in 0..<columns {
          let x = Float(column-16)*pitch
          guard let z = depth(x,down), (-0.65...1.02).contains(z) else { continue }
          let n = index(column,row)
          let previous = samples[n]
          if previous.y > 0 && abs(previous.x-z) > 0.16 { continue }
          let near = FacePigment.smooth(x*(yaw < 0 ? -1 : 1),-0.25,0.8)
          let weight: Float = views == 0 ? 1 : 0.16+1.4*near
          pose[n] = SIMD2(z,weight)
          taken += 1
        }
      }
      guard taken >= 340 else { return false }
      for i in samples.indices where pose[i].y > 0 {
        let old = samples[i], new = pose[i], total = old.y+new.y
        samples[i] = SIMD2(old.x+(new.x-old.x)*(new.y/total),total)
      }
      views += 1
      return true
    }

    private func surface(_ x: Float, _ down: Float) -> Float? {
      let g = grid(x,down)
      guard g.x >= 0, g.y >= 0, g.x < Float(columns-1), g.y < Float(rows-1) else { return nil }
      let u = Int(g.x), v = Int(g.y)
      var sum: Float = 0, total: Float = 0
      for row in v...v+1 {
        for column in u...u+1 {
          let sample = samples[index(column,row)]
          guard sample.y > 0 else { continue }
          let k = (1-abs(g.x-Float(column)))*(1-abs(g.y-Float(row)))
          sum += k*sample.x
          total += k
        }
      }
      return total > 0.48 ? sum/total : nil
    }

    /// Recover the neutral head surface from the same model-space map used
    /// for skin pigment. Its blue channel is signed forward depth. Retain
    /// the frontmost layer at overlaps such as the inside of the mouth.
    func fit(rig: UniversalRig, rgba: [UInt8]) -> FittedHead? {
      guard views > 0, rgba.count.isMultiple(of:4), rig.reconstruction == nil else { return nil }
      var reference = [SIMD3<Float>](repeating:[0,0,-.infinity],count:size)
      for i in stride(from:0,to:rgba.count,by:4) where rgba[i+3] >= 48 {
        let a = Float(rgba[i+3])
        let x = 1.5-3*Float(rgba[i])/a
        let down = 3.4*Float(rgba[i+1])/a-1.2
        let z = 2.4*Float(rgba[i+2])/a-1.2
        let g = grid(x,down)
        let col = Int(g.x.rounded()), row = Int(g.y.rounded())
        guard (0..<columns).contains(col), (0..<rows).contains(row), z > -0.58 else { continue }
        let n = index(col,row)
        if z > reference[n].z { reference[n] = [x,down,z] }
      }
      return solve(rig:rig,reference:reference)
    }

    private func solve(rig: UniversalRig, reference: [SIMD3<Float>]) -> FittedHead? {
      let eye = eyes(rig.female), span = spacing(rig.female)
      // Compare to the already personalized mesh, never add the same nose,
      // jaw or mouth shift twice. Fit the silhouette on each side separately.
      let baseline = reference.map { p -> SIMD3<Float> in
        guard p.z.isFinite else { return p }
        return (eye-rig.fitted(eye-p*span))/span
      }
      var widths = [Float](repeating:0,count:rows*2)
      for row in 0..<rows {
        for side in 0...1 {
          let range = side == 0 ? 0...15 : 17...32
          var actual: Float = 0, model: Float = 0
          for col in range {
            let n = index(col,row)
            let point = baseline[n]
            if point.z >= -0.20 { model = max(model,abs(point.x)) }
            if samples[n].y > 0 && samples[n].x >= -0.20 {
              actual = max(actual,Float(abs(col-16))*pitch)
            }
          }
          if actual > 0.46 && model > 0.46 && abs(actual-model) < 0.32 {
            widths[row*2+side] = min(0.10,max(-0.10,(actual-model)*0.65))
          }
        }
      }
      var chin: Float = 0
      for row in 0..<rows where (14...18).contains(where:{ samples[index($0,row)].y > 0 }) {
        chin = Float(row-11)*pitch
      }
      let chinY: Float = rig.female ? 1.78 : 1.88
      let predicted = (eye-rig.fitted(eye-SIMD3<Float>(0,chinY,0.24)*span))/span
      let drop = (1.33...2.03).contains(chin) ? min(0.085,max(-0.085,chin-predicted.y)) : 0
      var field = [SIMD3<Float>](repeating:.zero,count:size)
      var covered = 0
      var regions = [Int](repeating:0,count:3)
      for row in 1..<(rows-1) {
        for col in 1..<(columns-1) {
          let n = index(col,row), p = baseline[n]
          guard p.z.isFinite else { continue }
          let x = abs(p.x), side = col < 16 ? 0 : 1
          let band = row*2+side
          let width = (widths[band-2]+2*widths[band]+widths[band+2])/4
          let lateral = width*FacePigment.smooth(x,0.42,0.98)*(side == 0 ? -1 : 1)
          let vertical = drop*FacePigment.smooth(p.y,1.14,1.72)
          guard let z = surface(p.x+lateral,p.y+vertical) else { continue }
          let mismatch = z-p.z
          guard abs(mismatch) < 0.46 else { continue }
          let socket = (1-FacePigment.smooth(abs(x-0.50),0.18,0.36))
            * (1-FacePigment.smooth(abs(p.y),0.10,0.26))
          let weight = 1-socket
          let shift = min(0.16,max(-0.16,mismatch*0.80))
          field[n] = SIMD3(lateral,vertical,shift)*(span*weight)
          covered += 1
          regions[col < 12 ? 0 : col > 20 ? 2 : 1] += 1
        }
      }
      guard covered >= 240, regions.allSatisfy({ $0 >= 50 }) else { return nil }

      // Regularize isolated errors and limit neighbour gradients so the
      // skinned triangles cannot fold at the lip, lid or silhouette.
      var smooth = field
      for row in 1..<(rows-1) {
        for col in 1..<(columns-1) {
          let n = index(col,row)
          let adjacent = field[n-1]+field[n+1]+field[n-columns]+field[n+columns]
          smooth[n] = (4*field[n]+adjacent)/8
        }
      }
      for step in [1,-1] {
        for n in stride(from:step > 0 ? 0 : size-1,through:step > 0 ? size-1 : 0,by:step) {
          for other in [n-step,n-step*columns] where smooth.indices.contains(other) {
            if abs(n-other) == 1 && n/columns != other/columns { continue }
            for axis in 0..<3 {
              let limit: Float = axis == 2 ? 0.0032 : 0.0013
              let base = smooth[other][axis]
              smooth[n][axis] = base+min(limit,max(-limit,smooth[n][axis]-base))
            }
          }
        }
      }
      var offsets = [Int8]()
      offsets.reserveCapacity(size*3)
      for vector in smooth {
        for axis in 0..<3 {
          offsets.append(Int8(clamping:Int((vector[axis]/unit).rounded())))
        }
      }
      return FittedHead(offsets:offsets,views:views)
    }
  }
}
