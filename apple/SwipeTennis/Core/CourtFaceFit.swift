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

/// Keep Sara's original cheekbones, jaw and chin. Only align the
/// moving features and their skin with the eye, nose and mouth details.
enum SaraFaceFit {
  static func fitted(_ p: CourtPoint3D) -> CourtPoint3D {
    guard p.y > 1.55, p.y < 1.73, p.z < -0.035 else { return p }
    // Use the same continuous displacement for the face, lids, eye patches,
    // nostrils and mouth. Sara faces -Z. All distances are in bind metres.
    func falloff(_ value: Float, at center: Float, radius: Float) -> Float {
      let t = max(0,1-abs(value-center)/radius)
      return t*t*(3-2*t)
    }
    let x = abs(p.x)
    let front = falloff(p.z,at:-0.121,radius:0.086)
    let orbit = falloff(x,at:0.033,radius:0.029)
    let socket = orbit*falloff(p.y,at:1.671,radius:0.021)
    let brow = orbit*falloff(p.y,at:1.689,radius:0.022)
    let lid = orbit*falloff(p.y,at:1.678,radius:0.0055)
    let rim = orbit*falloff(p.y,at:1.663,radius:0.008)
    let bridge = falloff(x,at:0,radius:0.016)*falloff(p.y,at:1.658,radius:0.035)
    let wing = falloff(x,at:0.014,radius:0.009)*falloff(p.y,at:1.635,radius:0.012)
    let corner = falloff(x,at:0.022,radius:0.012)*falloff(p.y,at:1.606,radius:0.011)
    let lip = falloff(x,at:0,radius:0.023)*falloff(p.y,at:1.602,radius:0.006)
    let eyeDepth: Float = 0.0024*socket-0.0017*brow-0.00085*lid-0.00065*rim
    let midDepth: Float = -0.0015*bridge+0.00085*wing
    let lowerDepth: Float = 0.0016*corner-0.00085*lip
    return p+CourtPoint3D(0,0,(eyeDepth+midDepth+lowerDepth)*front)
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

/// Raúl faces +Z, and has a continuous face instead of separate lip meshes.
/// Keep the expression in the recorded pose's time domain, including on seeks.
struct RaulExpression {
  enum Control: String, CaseIterable {
    case upperLip, lowerLip, mouthL, mouthR, cheekL, cheekR, chin
  }

  let smile: SIMD2<Float>
  let jaw, round, focus: Float

  init(_ pose: AthletePose, portrait: Bool) {
    let effort = min(1,max(0,pose.reactionFist))
    focus = min(1,max(0,pose.focus))
    jaw = min(1,max(0,pose.jawOpen))
    round = min(1,max(0,pose.lipRound))
    let rest = 0.14*(1-0.58*focus)*(1-0.75*round)*(1-jaw)
    let corners = simd_max(pose.smile,SIMD2(rest,0.94*rest))
    let scale: Float = (portrait ? 0.78 : 1)*(1-0.62*effort)
    smile = simd_clamp(corners*scale,.zero,.one)
  }

  /// The shader reads the fractional smile on each side independently.
  /// The high bits carry jaw, lip rounding and brow tension without using
  /// the eye tracking / sweat channel, even when the mouth is wide open.
  func material(blink: Float, skinned: Bool, glance: Float, sweat: Float) -> SIMD4<Float> {
    func steps(_ value: Float) -> Float { (min(1,max(0,value))*64).rounded() }
    return [steps(blink)/64 + 2*steps(focus) + (skinned ? 256 : 0),
            steps(smile.x)/64 + 2*steps(round), steps(smile.y)/64 + 2*steps(jaw),
            glance + (min(1,max(0,sweat))*16).rounded()/32]
  }

  /// Translation relative to the posed head. The upper lip stays quiet
  /// through a vowel while the lower lip and chin travel together.
  func offset(_ control: Control) -> CourtPoint3D {
    let side: Float = control == .mouthL || control == .cheekL ? -1 : 1
    let lift = (side < 0 ? smile.x : smile.y)*(1-0.56*round)
    switch control {
    case .upperLip:
      return [0,0.0012*jaw+0.0005*(smile.x+smile.y),0.0032*round]
    case .lowerLip:
      return [0,-0.0066*jaw,0.0035*round-0.0013*jaw]
    case .chin:
      return [0,-0.0054*jaw,-0.0022*jaw]
    case .mouthL, .mouthR:
      return [side*(0.0032*lift-0.0045*round),0.0046*lift-0.0015*jaw,-0.0012*lift+0.0018*round]
    case .cheekL, .cheekR:
      return [side*0.0009*lift,0.0034*lift,0.0019*lift]
    }
  }

  /// Atlas pixels on Head_0. All falloffs end inside the head, leaving the
  /// eyes, nose, ears and shared boundary with the neck on the head joint.
  static func weights(at pixel: SIMD2<Float>) -> [(Control,Float)] {
    let x = abs(pixel.x-768), y = pixel.y
    guard x < 266, y > 360, y < 694 else { return [] }
    func ramp(_ v: Float, _ a: Float, _ b: Float) -> Float {
      let t = min(1,max(0,(v-a)/(b-a)))
      return t*t*(3-2*t)
    }
    func zone(_ cx: Float,_ cy: Float,_ w: Float,_ h: Float) -> Float {
      let r = simd_length(SIMD2((x-cx)/w,(y-cy)/h))
      return 1-ramp(r,0.16,1)
    }
    let left = pixel.x < 768
    let seam = 516-3*min(1,x*x/(109*109))
    let below = ramp(y-seam,-9,9)
    let corner = zone(95,514,93,63)
    let lips = (1-corner)*zone(0,516,112,44)
    let cheek = (1-corner)*zone(146,434,119,73)
    let chin = (1-lips)*(1-corner)*zone(0,580,138,110)*ramp(y,526,566)
    var result: [(Control,Float)] = []
    if lips > 0 {
      result.append((.upperLip,lips*(1-below)))
      result.append((.lowerLip,lips*below))
    }
    result.append((left ? .mouthL : .mouthR,corner))
    result.append((left ? .cheekL : .cheekR,cheek))
    result.append((.chin,chin))
    // Reserve the fourth slot for the head and retain a little support
    // from the original surface even at the centre of each control.
    let top = result.filter { $0.1 > 0.0001 }.sorted { $0.1 > $1.1 }.prefix(3)
    let scale = 0.94/max(1,top.reduce(0) { $0+$1.1 })
    return top.map { ($0.0,$0.1*scale) }
  }

  /// Soften the steep slope from the cheekbone to the hollow. Work
  /// radially so the correction continues around the sides of the face.
  static func fitCheek(_ p: CourtPoint3D) -> CourtPoint3D {
    let x = abs(p.x)
    guard x > 0.012, p.z > 0.024, p.y > 1.644, p.y < 1.705 else { return p }
    func ramp(_ v: Float, _ low: Float, _ high: Float) -> Float {
      let t = min(1,max(0,(v-low)/(high-low)))
      return t*t*(3-2*t)
    }
    let side = ramp(x,0.012,0.026)*ramp(p.z,0.024,0.060)
    let ridge = 1-ramp(abs(p.y-1.687),0,0.018)
    let hollow = 1-ramp(abs(p.y-1.666),0,0.022)
    let radial = simd_normalize(CourtPoint3D(p.x,0,p.z-0.039))
    return p+radial*((0.0026*hollow-0.0021*ridge)*side)
  }

  /// The upper lip peaks sit above the seam. Keep the individual nose
  /// bridge, rounding the tip and softening the transition to each wing.
  static func refine(_ p: CourtPoint3D) -> CourtPoint3D {
    guard p.z > 0.087, p.y > 1.625, p.y < 1.705, abs(p.x) < 0.046 else { return p }
    func bell(_ v: Float, _ radius: Float) -> Float {
      let t = max(0,1-abs(v)/radius)
      return t*t*(3-2*t)
    }
    let x = abs(p.x+0.0017)
    let lip = bell(p.y-1.644,0.009)*bell(x,0.034)
    let bow = bell(x-0.008,0.009)
    let tip = bell(p.y-1.668,0.016)*bell(x,0.018)
    let wing = bell(p.y-1.663,0.011)*bell(x-0.014,0.012)
    let projection = lip*(0.0011+0.0007*bow)+0.0008*tip-0.00035*wing
    let mask = min(1,(p.z-0.087)/0.016)
    return p + CourtPoint3D(-p.x*0.034*wing,0.0008*lip*bow+0.00045*tip,projection)*mask
  }
}

/// Local portrait adjustments in bind space. Values are millimetres, applied
/// once to the cached tour mesh. Personal faces keep their own measurements.
struct TourPortrait {
  let athlete: AthleteModel
  private let jaw, chin, cheek, arch, smile, width, lid: Float

  init?(_ athlete: AthleteModel) {
    self.athlete = athlete
    // Silhouette, chin projection, cheek support, brow arc, corner lift,
    // mouth span per side and upper lid coverage.
    switch athlete {
    case .sara: (jaw,chin,cheek,arch,smile,width,lid) = (0,0,0,1.5,0,0,0.95)
    case .bea:  (jaw,chin,cheek,arch,smile,width,lid) = (2.4,1.2,2.0,1.6,1.8,2.3,0.50)
    case .mara: (jaw,chin,cheek,arch,smile,width,lid) = (3.1,1.8,2.4,2.2,1.2,1.3,0.70)
    case .man:  (jaw,chin,cheek,arch,smile,width,lid) = (-2.2,2.4,1.4,1.4,2.0,0.6,0.48)
    case .nico: (jaw,chin,cheek,arch,smile,width,lid) = (-3.4,1.2,2.0,1.9,2.5,2.6,0.42)
    case .raul: (jaw,chin,cheek,arch,smile,width,lid) = (1.4,1.0,1.8,2.4,1.0,0.8,0.35)
    default: return nil
    }
  }

  func includes(_ name: String) -> Bool {
    if athlete == .raul { return name.split(separator:"_").first == "Head" }
    if athlete == .sara {
      return name.hasSuffix("Eye") || name.hasSuffix("Skin") ||
        name.contains("LidMargin") || name.contains("Brows_9")
    }
    return ["Skin","TankSkin","CrewSkin","Eyes","Lashes","Brows","Teeth"].contains(name)
  }

  func fitted(_ point: CourtPoint3D) -> CourtPoint3D {
    let reverse = athlete == .raul
    let depth = reverse ? point.z : -point.z
    guard point.y > 1.52, point.y < 1.79, depth > 0.035 else { return point }
    let x = abs(point.x)*1000, y = point.y*1000
    let side: Float = point.x < 0 ? -1 : 1
    func fade(_ d: Float, _ radius: Float) -> Float {
      let u = max(0,1-abs(d)/radius)
      return u*u*(3-2*u)
    }
    let eye: Float = reverse ? 1711 : athlete == .sara ? 1671 : 1669
    let mouth: Float = reverse ? 1649 : athlete.isWoman ? 1598 : 1590
    let mask = fade(max(0,0.095-depth),0.060)*fade(max(0,x-58),21)
    let brow = fade(y-eye-23,21)
    let orbit = fade(x-33,28)
    let upper = fade(y-eye-6,9)*orbit
    let tail = fade(x-46,18)*fade(y-eye,14)
    let lift = arch*brow*(0.72*fade(x-41,23)+0.55*fade(x-17,21))
    var dy = lift-lid*upper+0.78*tail
    var dz = 0.62*orbit*fade(y-eye+10,14)+0.55*lift
    var dx: Float = 0
    if athlete != .sara {
      let angle = fade(x-53,37)*fade(y-mouth+12,41)
      let pad = fade(x-46,34)*fade(y-eye+29,30)
      let corner = fade(x-29,25)*fade(y-mouth,22)
      let tip = fade(x,34)*fade(y-mouth+25,27)
      dx = jaw*angle + 0.52*cheek*pad + width*corner
      dy += smile*corner*(1+0.10*side)+0.5*pad
      dz += cheek*pad+chin*tip-0.9*corner
    }
    return point + CourtPoint3D(side*dx,dy,reverse ? dz : -dz)*(mask*0.001)
  }
}
