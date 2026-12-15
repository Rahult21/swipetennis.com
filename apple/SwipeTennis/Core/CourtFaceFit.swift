import simd

/// Local bind-space adjustments for the shared men's skin in build 268.
/// All landmarks and displacements below are millimetres. The face points toward -Z.
struct CourtFaceFit {
  private enum Lip { case full, heart, round, horizontal, thin }

  private let lip: Lip
  private let seam, halfWidth, tipHeight: Float
  private let spread, wing, bridge, lift, projection: Float

  // The corner and centre heights come from the skin surface, not the
  // animation controls, which sit behind the mouth. Wing and bridge are
  // fractional width changes. Lift and projection move the tip independently.
  static func profile(for athlete: AthleteModel) -> Self? {
    switch athlete {
    case .man:
      return Self(lip:.full, seam:1589.8, halfWidth:33, tipHeight:1625, spread:-0.09,
                  wing:-0.12, bridge:0.17, lift:-2.2, projection:3.4)
    case .nico:
      return Self(lip:.horizontal, seam:1589.7, halfWidth:34, tipHeight:1625, spread:-0.03,
                  wing:0.14, bridge:-0.13, lift:2.8, projection:-2.5)
    case .ellis:
      return Self(lip:.full, seam:1591.1, halfWidth:34, tipHeight:1625, spread:0.03,
                  wing:0.24, bridge:0.16, lift:1.2, projection:-4.2)
    case .finn:
      return Self(lip:.heart, seam:1591.7, halfWidth:30, tipHeight:1622, spread:-0.10,
                  wing:-0.17, bridge:-0.16, lift:3.9, projection:1.2)
    case .midnightBlue:
      return Self(lip:.round, seam:1591.4, halfWidth:31, tipHeight:1625, spread:-0.08,
                  wing:0.09, bridge:-0.22, lift:-3.1, projection:4.6)
    case .remy:
      return Self(lip:.thin, seam:1590.8, halfWidth:33, tipHeight:1626, spread:0.01,
                  wing:-0.06, bridge:0.23, lift:3.3, projection:-3.6)
    case .ilan:
      return Self(lip:.heart, seam:1589.6, halfWidth:33, tipHeight:1625, spread:-0.04,
                  wing:-0.19, bridge:-0.07, lift:-3.8, projection:5.0)
    case .luca:
      return Self(lip:.horizontal, seam:1590.5, halfWidth:32, tipHeight:1624, spread:0.05,
                  wing:0.08, bridge:0.22, lift:-2.1, projection:1.7)
    case .emil:
      return Self(lip:.thin, seam:1590.1, halfWidth:29, tipHeight:1625, spread:-0.05,
                  wing:-0.21, bridge:-0.20, lift:0.9, projection:3.0)
    case .tomas:
      return Self(lip:.round, seam:1589.8, halfWidth:30, tipHeight:1622, spread:-0.02,
                  wing:0.21, bridge:0.06, lift:3.5, projection:-1.4)
    case .anton:
      return Self(lip:.full, seam:1590, halfWidth:30, tipHeight:1626, spread:-0.04,
                  wing:0.02, bridge:-0.15, lift:-1.7, projection:-2.8)
    default: return nil // Raul and the women's rigs use different facial geometry.
    }
  }

  private func ramp(_ x: Float, _ start: Float, _ end: Float) -> Float {
    let t = min(1,max(0,(x-start)/(end-start)))
    return t*t*(3-2*t)
  }

  func fitted(_ point: CourtPoint3D) -> CourtPoint3D {
    guard point.y > 1.57, point.y < 1.68, abs(point.x) < 0.052, point.z < -0.12 else { return point }
    let p = point*1000
    let x = abs(p.x)
    var delta = CourtPoint3D.zero
    let y = p.y-seam
    if y > -16 && y < 21 {
      let side = x/halfWidth
      let body = ramp(side,1.46,0.87)*ramp(y,-16,-3)*ramp(y,21,9)
      // Relax the high outer ridges on the shared mouth. Carry both
      // sides of the closure together so a resting smile stays sealed.
      let center = ramp(side,0.74,0)
      let outer = ramp(side,0.28,0.72)*ramp(side,1.13,0.76)
      let closure = 2.4*center - 1.65*outer
      let crest = ramp(abs(side-0.27),0.25,0)
      let upper = ramp(y,0.3,7.5)
      let arch: Float
      let roll: Float
      switch lip {
      case .full:
        arch = 2.8*center + 2.5*crest - 1.4*outer
        roll = 0.9
      case .heart:
        arch = 1.1*center + 4.5*crest - 2.6*outer
        roll = 0.2
      case .round:
        arch = 4.2*center + 0.9*crest - 2.2*outer
        roll = 1.1
      case .horizontal:
        arch = 1.4*center + 0.6*crest - 1.5*outer
        roll = -0.7
      case .thin:
        arch = -0.7 + 1.1*crest - 1.8*outer
        roll = -1.4
      }
      let edge = 1.9*outer - roll*center
      delta = CourtPoint3D(p.x*spread,closure+upper*arch,upper*edge)*body
    }
    let h = p.y-tipHeight
    if h > -18 && h < 51 && x < 36 {
      // Blend the alae into the cheeks and taper the bridge between the
      // eyes. Moving the underside with the tip keeps the nostrils attached.
      let base = ramp(h,-18,-8)*ramp(h,20,2)
      let ridge = ramp(h,0,18)*ramp(h,51,26)*ramp(x,20,7)
      let tip = ramp(x,21,3)*ramp(h,-18,-6)*ramp(h,25,3)
      let width = wing*base*ramp(x,36,15) + bridge*ridge
      delta.x += p.x*width
      delta.y += lift*tip
      delta.z -= projection*tip + 0.5*projection*ridge
    }
    return point + delta*(0.001*ramp(-p.z,120,153))
  }
}

/// Soft tissue below the cheekbone, in the women's shared bind pose.
/// Widths are transverse mesh sections in millimetres, measured in front
/// of the ears at y = 1575 (chin), 1605 (cheek) and 1715 (forehead).
struct WomensCheekFit {
  let chin, cheek, forehead: Float

  init?(_ athlete: AthleteModel) {
    switch athlete {
    case .sylvie:     (chin,cheek,forehead) = (104.9,131.0,152.2)
    case .woman:      (chin,cheek,forehead) = (98.4,126.9,152.0)
    case .iconPlayer: (chin,cheek,forehead) = (98.0,124.4,152.2)
    case .etta:       (chin,cheek,forehead) = (95.0,126.3,152.1)
    case .faye:       (chin,cheek,forehead) = (99.0,128.2,152.4)
    default: return nil
    }
  }

  func fitted(_ point: CourtPoint3D) -> CourtPoint3D {
    guard point.y > 1.558, point.y < 1.635, point.z < -0.061,
          abs(point.x) > 0.024 else { return point }
    let p = point*1000
    let x = abs(p.x)
    func smooth(_ x: Float, _ a: Float, _ b: Float) -> Float {
      let t = min(1,max(0,(x-a)/(b-a)))
      return t*t*(3-2*t)
    }
    // Keep the player's own taper. Close part of the width gap between
    // chin and forehead, then fade out before the zygomatic ridge.
    let target = chin+0.75*(forehead-chin)
    let gain = max(0,(target-cheek)*0.5)
    let volume = smooth(p.y,1558,1602)*smooth(p.y,1635,1601)
    let soft = smooth(x,25,49)*smooth(-p.z,61,98)*smooth(x,88,73)
    let lateral = gain*smooth(x,32,cheek*0.45)
    // Round the surface toward the viewer gradually above the corners
    // of the mouth, where the expression rig already pulls the skin.
    let smile = smooth(p.y,1583,1614)
    let forward = (3.6+gain*0.76)*smooth(x,76,52)*(0.45+0.55*smile)
    return point+CourtPoint3D(p.x < 0 ? -lateral : lateral,0,-forward)*(0.001*volume*soft)
  }
}

/// Local corrections in the neutral head, before the expression rig moves.
/// Keep the upper ridge and the hollow below it independently adjustable.
struct CheekContour {
  private let inset, lift, recess, fill: Float
  let softness: Float

  private init(_ inset: Float, _ lift: Float, _ recess: Float, _ fill: Float, _ softness: Float) {
    self.inset = inset
    self.lift = lift
    self.recess = recess
    self.fill = fill
    self.softness = softness
  }

  static func profile(for player: AthleteModel) -> Self? {
    // Per side in millimetres: narrow the ridge, add lower width,
    // ease the forward peak and fill the hollow. Sylvie retains her width.
    switch player {
    case .sara:   Self(2.0, 2.6, 4.7, 2.0, 0.55)
    case .bea:    Self(1.3, 2.8, 2.5, 1.9, 0.30)
    case .zuri:   Self(1.0, 2.3, 2.2, 1.6, 0.27)
    case .sylvie: Self(0, 0, 4.2, 0, 0.32)
    default: nil
    }
  }

  private func ramp(_ x: Float, _ start: Float, _ end: Float) -> Float {
    let t = max(0,min(1,(x-start)/(end-start)))
    return t*t*(3-2*t)
  }

  func fitted(_ point: CourtPoint3D) -> CourtPoint3D {
    guard point.y > 1.563, point.y < 1.664, point.z < -0.058 else { return point }
    let p = point*1000, x = abs(p.x)
    // Exclude the eyes, ears, nose and lip corners. The ridge fades
    // sooner near the nose so the lower eyelid retains its original fit.
    let mask = ramp(-p.z,58,77)*ramp(x,25,44)*ramp(x,90,74)
    let ridge = ramp(p.y,1604,1641)*ramp(p.y,1664,1641)
    let lower = ramp(p.y,1563,1603)*ramp(p.y,1640,1603)
    let dx = (lift*lower-inset*ridge)*ramp(x,32,59)
    let dz = (recess*ridge-fill*lower)*ramp(x,76,54)
    return point + CourtPoint3D(p.x < 0 ? -dx : dx,0,dz)*(0.001*mask)
  }

  // Diffuse the narrow highlight under the eye without flattening the
  // silhouette. Keep the original lighting outside the moving cheek.
  func normal(_ normal: CourtPoint3D, at p: CourtPoint3D) -> CourtPoint3D {
    let x = abs(p.x)
    let mix = softness*ramp(x,0.023,0.043)*ramp(x,0.075,0.058)
      * ramp(p.y,1.586,1.627)*ramp(p.y,1.661,1.640)*ramp(-p.z,0.075,0.114)
    guard mix > 0 else { return normal }
    let round = simd_normalize(CourtPoint3D(13*p.x,11*(p.y-1.638),-1))
    return simd_normalize(normal*(1-mix)+round*mix)
  }
}

/// Coordinates in the unposed mesh, in metres. The first component is
/// positive for arms, negative for legs. Its magnitude is 1 at the joint
/// and increases towards the wrist or ankle. Zero excludes the face.
struct CourtLimbMap {
  private let elbow, upper, lower, across: CourtPoint3D
  private let knee: CourtPoint3D
  private let wristScale: Float

  init(shoulder: CourtPoint3D, elbow: CourtPoint3D, wrist: CourtPoint3D, knee: CourtPoint3D) {
    self.elbow = elbow
    self.knee = knee
    upper = simd_normalize(elbow-shoulder)
    lower = simd_normalize(wrist-elbow)
    wristScale = 0.27/max(0.18,simd_length(wrist-elbow))
    let axis = simd_cross(upper,lower)
    across = simd_normalize(simd_length_squared(axis) > 0.08 ? axis : simd_cross(lower,[0,0,1]))
  }

  func coordinates(_ point: CourtPoint3D) -> SIMD2<Float> {
    let offset: Float = point.x < 0 ? -0.21 : 0.21
    if point.y < 0.92 && abs(point.x) < 0.29 {
      let d = point-knee
      return [-1+d.y,offset+d.x+0.35*d.z]
    }
    guard point.y < 1.52, abs(point.x) > 0.145 else { return .zero }
    let d = point-elbow
    let a = simd_dot(d,upper), b = simd_dot(d,lower)*wristScale
    let t = min(1,max(0,0.5+4*(a+b)))
    return [1+a+(b-a)*t,offset+simd_dot(d,across)]
  }
}

extension AthleteModel {
  // Strand contrast is a grooming choice, independent of the selected skin tint.
  var limbHair: Float {
    switch self {
    case .emil, .finn: 0.49
    case .anton, .remy, .ilan: 0.68
    case .luca, .tomas, .raul, .ellis: 0.95
    case .midnightBlue, .nico, .man: 0.82
    default: 0
    }
  }
}
