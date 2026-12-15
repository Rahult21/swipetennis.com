import Foundation

/// Shared bind-space controls. Only derived distances are saved, never a point cloud.
/// The two reference meshes have different facial landmarks and the same motion solver.
struct UniversalRig: Codable, Equatable, Sendable {
  var female: Bool
  var cheek, jaw, chin, brow, tilt: Float
  var noseWidth, noseLength, noseDepth: Float
  var lipWidth, upperLip, bow: Float
  var shoulders, waist, hips, crown, sweep: Float

  // Optional so existing saved players keep their original geometry.
  var head: Head?
  var reconstruction: FittedHead?
  var illustrated: Bool?

  struct Head: Codable, Equatable, Sendable {
    var temple: Float = 0
    var chinWidth: Float = 0
    var mouthHeight: Float = 0
    var eyeSize: Float = 0
    var hairLight: Float?
    var beard: Float = 0
    var browArch: Float?
    var registeredPortrait: Bool?
    var relief: Relief?
  }

  /// Five smooth profile controls in millimetres, independent of the body
  /// chosen after capture. No camera image, vertices or depth grid are saved.
  struct Relief: Codable, Equatable, Sendable {
    var bridge, cheek, hollow, mouth, chin: Float?

    init(depth: (Float, Float) -> Float?) {
      // Median of a small patch on each side. A hole in the tracked
      // surface is missing evidence, not a point at zero depth.
      func patch(_ x: Float, _ down: Float) -> Float? {
        var samples = [Float]()
        for i in -2...2 {
          for j in -2...2 {
            if let z = depth(x+Float(i)*0.027,-down+Float(j)*0.027),
               (-0.25...0.95).contains(z) { samples.append(z) }
          }
        }
        guard samples.count >= 13 else { return nil }
        samples.sort()
        return samples[samples.count/2]*62
      }
      func paired(_ x: Float, _ down: Float) -> Float? {
        guard let a = patch(-x,down), let b = patch(x,down),
              abs(a-b) <= 10 else { return nil }
        return (a+b)/2
      }
      bridge = patch(0,0.25)
      cheek = paired(0.63,0.46)
      hollow = paired(0.67,0.91)
      mouth = paired(0.16,1.04)
      chin = patch(0,1.46)
    }

    mutating func include(_ side: Self, previousViews: Int) {
      func mean(_ current: Float?, _ sample: Float?) -> Float? {
        guard let current else { return sample }
        guard let sample, abs(sample-current) <= 6 else { return current }
        return current+(sample-current)/Float(previousViews+1)
      }
      bridge = mean(bridge,side.bridge)
      cheek = mean(cheek,side.cheek)
      hollow = mean(hollow,side.hollow)
      mouth = mean(mouth,side.mouth)
      chin = mean(chin,side.chin)
    }
  }

  // Perspective portraits use a different reference than 3D eye anchors.
  // Ease toward anatomical limits rather than clipping distinct faces to
  // the same jaw and chin. Inputs are normalized to pupil separation.
  static func portrait(female: Bool, cheek: Float, jaw: Float, chin: Float,
                       brow: Float, tilt: Float, noseWidth: Float, noseLength: Float,
                       mouth: Float, lip: Float, mouthHeight: Float,
                       eyeSize: Float, temple: Float, chinWidth: Float) -> Self? {
    guard var rig = fit(female:female,cheek:cheek,jaw:jaw,chin:chin,brow:brow,
      tilt:tilt,noseWidth:noseWidth,noseLength:noseLength,depth:nil,mouth:mouth,lip:lip),
      [mouthHeight,eyeSize,temple,chinWidth].allSatisfy(\.isFinite) else { return nil }
    func ease(_ v: Float,_ span: Float) -> Float { span*tanh(v*62/span) }
    rig.cheek = ease(cheek-1.12,9)
    rig.jaw = ease(jaw-1.01,10)
    rig.chin = ease(chin-1.78,12)
    rig.brow = ease(brow-0.235,5)
    rig.noseWidth = ease((noseWidth-0.54)*0.6,5)
    rig.noseLength = ease(noseLength-0.60,6)
    rig.lipWidth = ease((mouth-0.86)*0.48,7)
    rig.upperLip = ease(lip-0.115,2)
    rig.head = Head(temple:ease(temple-1.10,6),chinWidth:ease(chinWidth-0.61,7),
                    mouthHeight:ease(mouthHeight-1.13,6),eyeSize:ease(eyeSize-0.14,2))
    return rig
  }

  // Each input is a distance in units of eye separation, in an upright face.
  // A photo measures width and height only. Never infer nose depth from color.
  static func fit(female: Bool, cheek: Float, jaw: Float, chin: Float, brow: Float,
                  tilt: Float, noseWidth: Float, noseLength: Float, depth: Float?,
                  mouth: Float, lip: Float) -> Self? {
    guard [cheek,jaw,chin,brow,tilt,noseWidth,noseLength,depth ?? 0,mouth,lip].allSatisfy(\.isFinite),
          (0.66...1.7).contains(cheek), (0.42...1.6).contains(jaw),
          (1.05...2.45).contains(chin), (0.16...1.02).contains(noseLength) else { return nil }
    func mm(_ delta: Float, _ limit: Float) -> Float {
      max(-limit,min(limit,(delta*62).rounded()))
    }
    return Self(female:female,cheek:mm(cheek-1.08,6),jaw:mm(jaw-0.85,7),
                chin:mm(chin-1.65,7),brow:mm(brow-0.31,3),tilt:mm(tilt,2),
                noseWidth:mm((noseWidth-0.56)*0.5,4),noseLength:mm(noseLength-0.57,4),
                noseDepth:mm((depth ?? 0.56)-0.56,5),lipWidth:mm((mouth-0.82)*0.5,4),
                upperLip:mm(lip-0.115,2),bow:0,shoulders:0,waist:0,hips:0,crown:-12,sweep:0)
  }

  static func scan(_ points: [SIMD3<Float>], female: Bool) -> Self? {
    // Reject invalid tracking instead of letting a single outlier dominate
    // a measurement. Anchor all distances to the captured eye separation.
    let front = points.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.z > -0.85 }
    func width(_ range: ClosedRange<Float>) -> Float {
      front.lazy.filter { range.contains(-$0.y) }.map { abs($0.x) }.max() ?? 0
    }
    let nose = front.filter { abs($0.x) < 0.16 && (0.18...0.82).contains(-$0.y) }
    guard let tip = nose.max(by:{ $0.z < $1.z }), (0.12...1.1).contains(tip.z),
          let chin = front.filter({ abs($0.x) < 0.34 }).map({ -$0.y }).max() else { return nil }
    let wings = front.filter { abs($0.x) < 0.4 && abs($0.y-tip.y) < 0.14 && $0.z > tip.z*0.62 }
    let noseWidth = (wings.map { abs($0.x) }.max() ?? 0.28)*2
    var result = fit(female:female,cheek:width(0.16...0.64),jaw:width(0.95...1.28),
               chin:chin,brow:0.31,tilt:0,noseWidth:noseWidth,noseLength:-tip.y,
               depth:tip.z,mouth:0.82,lip:0.115)
    result?.head = Head()
    // Avoid clipping broad faces to the same offsets. Measure each half
    // separately so a single noisy edge cannot set the entire silhouette.
    func halfWidth(_ range: ClosedRange<Float>) -> Float? {
      let row = front.filter { range.contains(-$0.y) }
      guard let left = row.map(\.x).min(), let right = row.map(\.x).max(),
            left < 0, right > 0, abs(left+right) < 0.20 else { return nil }
      return (right-left)/2
    }
    if let mid = halfWidth(0.26...0.56), let lower = halfWidth(1.03...1.21) {
      func ease(_ v: Float, _ span: Float) -> Float { span*tanh(v*62/span) }
      result?.cheek = ease(mid-1.08,10)
      result?.jaw = ease(lower-0.91,11)
      result?.chin = ease(chin-1.65,12)
      result?.noseLength = ease(-tip.y-0.57,7)
      if let temple = halfWidth(-0.48 ... -0.12) {
        result?.head?.temple = ease(temple-1.06,6)
      }
      if let base = halfWidth(chin*0.84...chin*0.93) {
        result?.head?.chinWidth = ease(base-0.62,8)
      }
    }
    return result
  }

  // The tracked mesh is in face space for every pose. Average its stable
  // dimensions across accepted views, keeping expression-sensitive details
  // from the frontal image. Discard side outliers feature by feature.
  mutating func includeSide(_ side: Self, previousViews: Int) {
    guard side.female == female, (1...2).contains(previousViews) else { return }
    func mean(_ front: Float, _ sample: Float) -> Float {
      guard abs(front-sample) <= 6 else { return front }
      return front+(sample-front)/Float(previousViews+1)
    }
    cheek = mean(cheek,side.cheek)
    jaw = mean(jaw,side.jaw)
    chin = mean(chin,side.chin)
    noseLength = mean(noseLength,side.noseLength)
    noseDepth = mean(noseDepth,side.noseDepth)
    if var current = head, let sample = side.head {
      current.temple = mean(current.temple,sample.temple)
      current.chinWidth = mean(current.chinWidth,sample.chinWidth)
      if let relief = sample.relief { current.relief?.include(relief,previousViews:previousViews) }
      head = current
    }
  }

  mutating func includeFrontalDetails(_ portrait: Self) {
    guard portrait.female == female else { return }
    brow = portrait.brow
    tilt = portrait.tilt
    lipWidth = portrait.lipWidth
    upperLip = portrait.upperLip
    noseWidth = (noseWidth+portrait.noseWidth)*0.5
    if let details = portrait.head {
      head?.eyeSize = details.eyeSize
      head?.mouthHeight = details.mouthHeight
      head?.browArch = details.browArch
      if var current = head, current.relief != nil {
        // Vision sees the outline beyond the tracked mask at the temples.
        current.temple = 0.4*current.temple + 0.6*details.temple
        current.chinWidth = 0.6*current.chinWidth + 0.4*details.chinWidth
        head = current
      }
    }
  }

  mutating func setBuild(_ amount: Float) {
    let scale = max(-1,min(1,amount))
    shoulders = 11*scale
    waist = 9*scale
    hips = 7*scale
  }

  func fitted(_ point: CourtPoint3D) -> CourtPoint3D {
    guard point.y > 0.58, abs(point.x) < 0.36 else { return point }
    let p = point*1000
    let x = abs(p.x), y = p.y
    let sign: Float = p.x < 0 ? -1 : 1
    func ramp(_ v: Float, _ a: Float, _ b: Float) -> Float {
      let t = min(1,max(0,(v-a)/(b-a)))
      return t*t*(3-2*t)
    }
    func bell(_ v: Float, _ center: Float, _ width: Float) -> Float {
      ramp(abs(v-center),width,0)
    }

    // Fit body and kit together. The hands, grip, shoes and elbow stay at
    // their bind coordinates so the common stroke solver owns contact.
    var d = CourtPoint3D.zero
    if y < 1550 {
      let lateral = ramp(x,0,148)*ramp(x,345,204)
      let shoulder = shoulders*bell(y,1430,120)
      let middle = waist*bell(y,1160,225)
      let seat = hips*bell(y,925,250)
      d.x = sign*lateral*(shoulder+middle+seat)
      d.z = p.z*0.004*(middle+seat)*ramp(x,226,130)
    }
    if y > 1510 && x < 155 {
      if let head {
        // Common neutral rest pose in eye-centred millimetres. Transport
        // all facial parts together, including eyelids and the jaw seam.
        let front = ramp(-p.z,32,125)
        let lateral = ramp(x,12,69)*ramp(x,120,80)
        let band = y-1669
        let scanned = head.relief != nil
        let mappedMan = head.registeredPortrait == true && !female
        let temple = head.temple*bell(band,27,84)
        let mid = (cheek-2)*bell(band,-31,46)
        let lower = (jaw-(scanned ? (female ? 0 : 6) : 3))*bell(band,-77,42)
        let chinBand = head.chinWidth*bell(band,-103,30)
        d.x += sign*lateral*(temple+mid+lower+chinBand)*ramp(-p.z,-26,106)
        let chinDrop = chin - (scanned ? (female ? 4 : 6) : 0)
        d.y -= chinDrop*ramp(band,-52,-114)*ramp(band,scanned ? -170 : -156,-118)*front
        let eye = bell(x,32,34)*bell(band,0,21)
        d.y += front*(eye*(tilt*ramp(x,25,47)+head.eyeSize*band/9)
          + brow*bell(band,18,15)*bell(x,33,34))
        if let arch = head.browArch {
          d.y += front*arch*bell(x,43,20)*bell(band,20,17)
        }
        let h = y - (female ? 1631 : 1625)
        let tip = bell(h,0,28)*bell(x,0,25)
        let wing = mappedMan ? max(-5,noseWidth-1.8) : noseWidth
        d.x += front*(p.x/16)*wing*bell(x,12,23)*bell(h,-1,22)
        if let profile = head.relief {
          // The neutral meshes project much farther than the AR face.
          // Compare against their actual eye-centred rest landmarks. Blend
          // broad regions through the full mouth, including the teeth.
          func offset(_ depth: Float?, _ base: Float, _ limit: Float) -> Float {
            guard let depth else { return 0 }
            return min(limit,max(-limit,(depth-base)*0.78))
          }
          let cheekDepth = offset(profile.cheek,female ? 20 : 17,7)
          let hollow = offset(profile.hollow,female ? 15 : 16,8)
          let side = cheekDepth+(hollow-cheekDepth)*ramp(band,-29,-65)
          let mouth = offset(profile.mouth,female ? 37 : 34,9)
          let jaw = offset(profile.chin,female ? 25 : 28,10)
          let lowerFace = mouth+(jaw-mouth)*ramp(band,-78,-108)
          let nasal = noseDepth-(female ? 7 : 5)
          let bridge = offset(profile.bridge,female ? 36 : 30,7)
          let ridge = nasal+(bridge-nasal)*ramp(h,0,24)
          let center = ridge*bell(x,0,30)*ramp(band,8,-16)
          let midline = center+(lowerFace-center)*ramp(h,-4,-27)
          let cheekWeight = ramp(x,13,43)
          let depth = midline*(1-cheekWeight)+side*cheekWeight*ramp(band,-5,-29)
          d.z -= depth*ramp(-p.z,76,132)*ramp(x,75,48)*ramp(band,-146,-111)
          d.y -= front*(noseLength-(female ? 2 : 5))*tip
        } else {
          d.y -= front*noseLength*tip
          d.z -= front*noseDepth*(tip+0.36*bell(h,21,26)*bell(x,0,14))
        }
        let dy = y-(female ? 1598 : 1591)
        // Translate the lip pads as a unit. Taper outside them so a
        // high mouth and thin upper lip cannot fold over each other.
        let mouthBand = scanned ? ramp(abs(dy-1),29,7) : bell(dy,1,23)
        let lips = mouthBand*ramp(x,50,26)*front
        // The men's bind mesh spans roughly a full eye separation at
        // rest. Use that span, not the narrower mean of portrait mouths.
        let mouthWidth = mappedMan ? max(-9,lipWidth*0.8-6.5) : lipWidth-(scanned && !female ? 3 : 0)
        d.x += p.x/30*mouthWidth*lips
        // Remove the resting smile before fitting the lip pads.
        let desiredDrop = head.mouthHeight-(female ? 0 : 4)
        let minDrop = max(Float(-7),noseLength-(female ? 9 : 10))
        let mouthDown = scanned ? max(minDrop,desiredDrop) : head.mouthHeight
        d.y -= (mouthDown+0.9*bell(x,28,20))*lips
        let pad = bell(dy,7,scanned ? 11 : 8)*ramp(x,30,6)*front
        d.y += (upperLip-(mappedMan ? 0.7 : 0))*pad
        d.z -= upperLip*pad*0.65
        if mappedMan && !scanned {
          d.z += 4*front*bell(x,0,38)*bell(dy,0,30)
        }
        let top = ramp(y,1708,1826)*ramp(x,153,100)
        d.y += (mappedMan ? min(-26,crown) : crown)*top
        d.x += (mappedMan ? sweep*0.4 : sweep)*top
        let base = point + d*0.001
        let fit = reconstruction?.apply(to:base,rest:point,female:female) ?? base
        guard illustrated == true else { return fit }
        // Scale lids, lashes and the eye together about the bind pivot.
        // Apply the illustration pass after reconstructing the individual.
        let center: Float = female ? 33.17 : 31.35
        let orbit = bell(x,center,39)*bell(band,0,31)*ramp(x,0,13)*front
        var accent = CourtPoint3D(sign*(x-center)*0.22*orbit,band*0.53*orbit,0)
        accent.z += 6*tip*front
        accent.y += 2.4*bell(x,27,19)*ramp(abs(dy),32,16)*front
        // Keep the chin taper below the moving lip seam.
        accent.y += 4*ramp(dy,-13,-43)*ramp(band,-155,-125)*front
        accent.x -= sign*4*bell(x,55,38)*bell(band,-84,41)*front
        return fit + accent*0.001
      }
      // One displacement field across skin, eyelids, lashes, teeth, hair
      // and accessories. The two meshes have different lip and tip landmarks.
      let front = ramp(-p.z,40,145)
      let side = ramp(x,18,65)*ramp(x,120,82)
      let cheekBand = bell(y,1636,45)
      let jawBand = bell(y,1592,56)
      d.x += sign*side*front*(cheek*cheekBand + jaw*jawBand)
      // Soften the sharp corner below the temples and continue the cheek
      // surface to the corners of the mouth, including on the shirt split.
      let hollow = bell(x,44,34)*bell(y,1607,38)
      d.z += front*((female ? 7 : 3)*bell(x,59,32)*cheekBand - 4*hollow)
      d.x -= sign*front*(female ? 3.2 : 1.8)*side*cheekBand
      if female {
        d.y -= (y-1670)*0.17*bell(y,1670,25)*bell(x,33,33)*front
        d.z += 2.8*bell(x,14,40)*bell(y,1600,33)*front
      } else {
        d.x -= sign*front*4*side*bell(y,1570,32)
      }
      d.y -= chin*bell(y,1560,45)*bell(x,0,60)*front
      let orbit = bell(y,1669,21)
      d.y += front*(tilt*orbit*ramp(x,29,54)*ramp(x,78,53)
        + brow*bell(y,1690,18)*bell(x,35,36))
      let h = y - (female ? 1631 : 1625)
      let tip = ramp(h,-17,-7)*ramp(h,24,2)*ramp(x,24,3)
      d.x += (p.x/16)*noseWidth*ramp(x,36,15)*bell(h,-2,20)*front
      d.y -= noseLength*tip*front
      d.z -= noseDepth*(tip+0.42*bell(h,21,24)*bell(x,0,15))*front
      let dy = y - (female ? 1598 : 1592)
      let span: Float = female ? 26 : 30
      let mouth = ramp(x,span+17,span-3)*bell(dy,1,19)*front
      let pad = bell(dy,8,8)*ramp(x,span,6)*front
      d.x += p.x/span*lipWidth*mouth
      d.y += (upperLip+bow*bell(x,7,6))*pad
      d.z -= 0.62*upperLip*pad
      let corner = bell(x,span,span*0.72)*bell(dy,2,21)
      d.y += (female ? 1.5 : 2.8)*corner*front
      // Round the squared-off crown and bend the ponytail behind the neck.
      let top = ramp(y,1706,1828)*ramp(x,150,100)
      if female {
        d.x += sweep*2*ramp(p.z,55,111)*ramp(y,1780,1570)*ramp(y,1370,1490)*ramp(x,142,94)
        d.y -= 12*top*ramp(x,12,79)
      }
      d.x += sweep*top
      d.y += crown*top
    }
    return point + d*0.001
  }
}
