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

/// A soft strip centred on the visible mandible, independent of atlas
/// seams. Evaluate on the fitted vertices of both shells before skinning.
enum JawBlend {
  private static func ramp(_ v: Float) -> Float {
    let t = min(1,max(0,v))
    return t*t*(3-2*t)
  }

  static func sara(_ p: CourtPoint3D) -> Float {
    let front = ramp((-p.z-0.038)/0.056)
    let height = 1.592-0.024*front
    let band = 1-ramp((abs(p.y-height)-0.009)/0.022)
    return band*(1-ramp((-p.z-0.091)/0.025))
  }

  static func raul(_ p: CourtPoint3D) -> SIMD2<Float> {
    let front = ramp((p.z-0.008)/0.059)
    let distance = p.y-(1.635-0.037*front)
    let band = 1-ramp((abs(distance)-0.014)/0.024)
    let weight = band*(1-ramp((p.z-0.081)/0.025))
    // Occlusion peaks underneath the jaw and releases gradually
    // down the throat. Each overlapping surface samples the same arc.
    let under = ramp((0.014-distance)/0.045)
    let nape = ramp((0.021-p.z)/0.055)
    let light = 0.59-0.10*front+0.12*nape+under*(0.41-0.23*front)
    return [light,-1-weight]
  }
}

/// Fit Sara's lower face in bind space, retaining the cheekbones and
/// the shared movement of the mouth, lids and nose.
enum SaraFaceFit {
  private static func falloff(_ value: Float, at center: Float, radius: Float) -> Float {
    let t = max(0,1-abs(value-center)/radius)
    return t*t*(3-2*t)
  }

  // The head and throat have different ring spacings. Measure distance
  // along a diagonal through their junction so the curved underside of
  // the jaw and the nearly vertical throat can share one smooth profile.
  private static func junction(_ p: CourtPoint3D) -> (offset: CourtPoint3D, normal: CourtPoint3D, weight: Float)? {
    guard p.y > 1.54, p.y < 1.62, p.z > -0.102 else { return nil }
    let radial = CourtPoint3D(p.x,0,p.z+0.040)
    let radius = simd_length(radial)
    guard radius > 0.035 else { return nil }
    let axis = radial/radius
    let front = -axis.z
    let t = min(1,max(0,(front+0.18)/1.18))
    let turn = t*t*(3-2*t)
    let height = 1.594-0.028*turn
    let width = 0.050-0.007*turn
    let d = p.y-height+radius-width
    let band = falloff(max(0,abs(d)-0.009),at:0,radius:0.020)
    let weight = band*falloff(max(0,1.562-p.y),at:0,radius:0.014)
      * falloff(max(0,-p.z-0.088),at:0,radius:0.014)
      * falloff(max(0,0.043-radius),at:0,radius:0.008)
    guard weight > 0 else { return nil }
    // A quadratic fillet joins the two tangents over 32 mm. Move
    // along the perpendicular so that d is unchanged for the normal.
    let u = min(1,max(0,(d+0.016)/0.032))
    let arc = u*(d+0.016-0.016*u)
    let lower = -0.04+0.23*turn
    let upper = 0.55+0.39*turn
    let target = width+lower*d+(upper-lower)*arc
    // Avoid a hard annular shadow from the rapid change of slope
    // over the last coarse ring. Roll the normal out over two rings.
    let slope = 0.08+0.64*(lower+(upper-lower)*min(1,max(0,(d+0.026)/0.052)))
    let angular = (-0.007+0.035*slope+0.23*d+0.16*arc)*6*t*(1-t)/1.18
    let tangent = CourtPoint3D(0,0,-1)-axis*front
    // Soften changes across the widely spaced neck columns.
    let normal = axis*(1-slope)-CourtPoint3D(0,slope,0)-tangent*(0.52*angular/radius)
    let correction = 0.0036*tanh((target-radius)/0.005)*(1-0.48*turn)
    let offset = (axis-CourtPoint3D(0,1,0))*(weight*correction)
    return (offset,simd_normalize(normal),weight)
  }

  // Ease the two overlapping rings into the same curve behind the ears.
  private static func nape(_ p: CourtPoint3D) -> CourtPoint3D {
    guard p.y > 1.531, p.y < 1.635, p.z > -0.046 else { return p }
    let band = falloff(p.y,at:1.583,radius:0.052)
    let back = falloff(max(0,0.008-p.z),at:0,radius:0.054)
    let side = falloff(abs(p.x),at:0,radius:0.078)
    return p + CourtPoint3D(p.x*0.072,0,0.0045)*(band*back*side)
  }

  // Round the short, flat underside into the sides of the jaw. Let
  // the front pad project less than the lips and keep the throat fixed.
  private static func chin(_ p: CourtPoint3D) -> CourtPoint3D {
    guard p.y < 1.604, p.y > 1.553, p.z < -0.075 else { return p }
    let x = abs(p.x)
    let front = falloff(max(0,p.z+0.121),at:0,radius:0.046)
    let centre = falloff(max(0,x-0.004),at:0,radius:0.049)
    let underside = falloff(p.y,at:1.565,radius:0.026)
    let pad = falloff(p.y,at:1.581,radius:0.017)
    let fold = falloff(p.y,at:1.594,radius:0.009)
    let jaw = falloff(x,at:0.041,radius:0.026)*falloff(p.y,at:1.589,radius:0.028)
    let side: Float = p.x < 0 ? -1 : 1
    // Broaden the bottom arc slightly so it meets the jaw without
    // ending in a point at the centre of the lowest ring.
    let round = falloff(x,at:0.018,radius:0.018)*underside
    let inset = side*(0.0022*jaw-0.00065*round)
    let drop = centre*(0.0032*underside+0.0009*pad)
    let retreat = 0.00165*pad*centre+0.00055*jaw-0.00105*fold*centre
    return p+CourtPoint3D(-inset,-drop,retreat)*front
  }

  // The portrait already has raised cheeks and a slight curve in the mesh.
  // Let a quiet greeting lift the corners independently of gameplay reactions.
  static func portraitCornerLift(smile: Float, quiet: Float) -> Float {
    0.00165*smile + 0.00038*quiet
  }

  // Keep the contact line and tips stationary. Two low peaks flank a
  // shallow central dip, then taper across the upper lip toward the smile.
  static func lipSurface(_ p: CourtPoint3D) -> CourtPoint3D {
    let x = abs(p.x)
    let lateral = min(1,x/0.0225)
    let taper = max(0,(lateral-0.34)/0.66)
    let body = 1-taper*taper*(3-2*taper)
    let h = p.y-1.6057
    let upper = h > 0
    let t = min(1,abs(h)/(upper ? 0.0056 : 0.0066))
    let peak = falloff(x,at:0.005,radius:0.0075)
    let centre = falloff(x,at:0,radius:0.0052)
    let roll = t*(1-t)*4
    // The scan already has a convex lip. Turn the outer rows back
    // into the face instead of projecting their edges beyond the skin.
    let lift: Float = upper ? 0.84+0.10*peak-0.075*centre : 0.75+0.27*lateral
    let rim = t*t*(3-2*t)
    let depth: Float = upper ? (0.00018+0.00020*peak)*roll-0.00072*rim
                             : 0.00022*roll-0.00225*rim
    return fitted(p)+CourtPoint3D(0,h*lift*body,-depth*body)
  }

  static func fitted(_ p: CourtPoint3D) -> CourtPoint3D {
    guard p.y > 1.531, p.y < 1.766 else { return p }
    let base = p.z > -0.046 ? nape(p) : chin(p)
    if let join = junction(p) { return base+(p-base)*join.weight+join.offset }
    if p.z > -0.046 { return base }
    // Apply the same displacement to skin, lids, eyes, nostrils and lips.
    // Sara faces -Z. Distances are in bind metres.
    let x = abs(p.x)
    let front = falloff(max(0,p.z+0.121),at:0,radius:0.075)
    let orbit = falloff(x,at:0.033,radius:0.029)
    let socket = orbit*falloff(p.y,at:1.671,radius:0.021)
    let brow = orbit*falloff(p.y,at:1.689,radius:0.022)
    let lid = orbit*falloff(p.y,at:1.678,radius:0.0055)
    let rim = orbit*falloff(p.y,at:1.663,radius:0.008)
    let bridge = falloff(x,at:0,radius:0.016)*falloff(p.y,at:1.658,radius:0.035)
    let wing = falloff(x,at:0.014,radius:0.009)*falloff(p.y,at:1.635,radius:0.012)
    let corner = falloff(x,at:0.022,radius:0.012)*falloff(p.y,at:1.606,radius:0.011)
    let lip = falloff(x,at:0,radius:0.023)*falloff(p.y,at:1.602,radius:0.006)
    let forehead = falloff(x,at:0,radius:0.078)*falloff(p.y,at:1.720,radius:0.046)
    let tip = falloff(x,at:0,radius:0.013)*falloff(p.y,at:1.636,radius:0.014)
    let bow = falloff(x,at:0.006,radius:0.005)*falloff(p.y,at:1.611,radius:0.006)
    let eyeDepth: Float = 0.0019*socket-0.0013*brow-0.00072*lid-0.00054*rim
    let midDepth: Float = -0.0011*bridge+0.00045*wing+0.0014*tip-0.0022*forehead
    let lowerDepth: Float = 0.0013*corner-0.00065*lip-0.00042*bow
    return base+CourtPoint3D(0,0,(eyeDepth+midDepth+lowerDepth)*front)
  }

  // The skin mesh also contains the arms and hands. Invert a reversed
  // normal only inside the mouth patch, never on a palm facing away.
  static func mouthNormal(at p: CourtPoint3D, normal: CourtPoint3D) -> CourtPoint3D {
    guard p.z < -0.114, abs(p.x) < 0.033, abs(p.y-1.608) < 0.021 else { return normal }
    let weight = 0.75*falloff(p.x,at:0,radius:0.033)*falloff(p.y,at:1.608,radius:0.021)
    let forward = simd_normalize(CourtPoint3D(17*p.x,-0.12,-1))
    let n = normal.z > 0 ? -normal : normal
    return simd_normalize(n+(forward-n)*weight)
  }

  static func normal(at p: CourtPoint3D, normal n: CourtPoint3D) -> CourtPoint3D {
    guard p.y > 1.506, p.y < 1.78 else { return n }
    // CourtSara's central vertex column has the opposite winding from
    // its neighbours on the nose and throat. Correct before interpolation.
    let reversed = abs(p.x) < 0.001 && p.z < -0.06 && n.z > 0
    var n = reversed ? -n : n
    let x = abs(p.x)
    // The lower neck rings are up to 13 mm apart. Give the last
    // exposed ring a smooth radial normal before it turns into the jaw.
    if p.y < 1.59, p.z > -0.094 {
      let band = falloff(p.y,at:1.561,radius:0.029)
      let front = falloff(max(0,-p.z-0.080),at:0,radius:0.014)
      let radial = CourtPoint3D(p.x,-0.004,p.z+0.034)
      if simd_dot(n,radial) > 0 {
        n = simd_normalize(n+(simd_normalize(radial)-n)*(band*front))
      }
    }
    if let join = junction(p) {
      let oriented = simd_dot(n,join.normal) < 0 ? -n : n
      return simd_normalize(oriented+(join.normal-oriented)*join.weight)
    }
    if p.z > -0.055, p.y < 1.635, x < 0.076 {
      // The dense skull meets a much coarser neck. Share a tangent field
      // across that overlap without averaging coincident vertices by index.
      let band = falloff(p.y,at:1.591,radius:0.044)
      let side = falloff(max(0,x-0.044),at:0,radius:0.032)
      let back = falloff(max(0,-p.z),at:0,radius:0.055)
      let blend = 0.92*band*side*back
      let slope = 0.08+0.86*falloff(p.y,at:1.610,radius:0.043)
      let radial = CourtPoint3D(p.x*1.12,-0.051*slope,max(0,p.z+0.044))
      let target = simd_normalize(radial)
      guard simd_dot(n,target) > 0 else { return n }
      return simd_normalize(n+(target-n)*blend)
    }
    if p.y < 1.604, p.y > 1.554, p.z < -0.091, x < 0.061 {
      // Blend the centre seam and the coarse under-chin rings into a
      // continuous, forward-facing highlight. Keep the lower lip separate.
      let band = falloff(p.y,at:1.58,radius:0.024)
      let front = falloff(max(0,p.z+0.12),at:0,radius:0.029)
      let width = falloff(max(0,x-0.021),at:0,radius:0.040)
      let weight = band*front*width*0.70
      let slope = max(-1.65,min(0.25,(p.y-1.580)*64))
        - 0.36*falloff(p.y,at:1.599,radius:0.007)
      let target = simd_normalize(CourtPoint3D(21*p.x,slope,-1))
      if simd_dot(n,target) > 0 { return simd_normalize(n+(target-n)*weight) }
    }
    guard p.z < -0.090, n.z < 0, p.y > 1.615, p.y < 1.699 else { return n }
    // Average across the split centre seam in head space. Fade the curved
    // bridge into the cheek plane without crossing the lower lid or nostril.
    let front = falloff(max(0,p.z+0.123),at:0,radius:0.033)
    let bridge = falloff(x,at:0,radius:0.022)*falloff(p.y,at:1.658,radius:0.041)
    let tip = falloff(x,at:0,radius:0.017)*falloff(p.y,at:1.638,radius:0.012)
    let cheek = falloff(max(0,abs(x-0.035)-0.012),at:0,radius:0.024)
      * falloff(p.y,at:1.645,radius:0.025)
    let rim = falloff(x,at:0.034,radius:0.026)*falloff(p.y,at:1.656,radius:0.010)
    let blend = front*min(0.86,0.78*bridge+0.62*tip+0.72*cheek+0.46*rim)
    guard blend > 0 else { return n }
    let slope = 10*p.x + 0.54*tanh(110*p.x)*(bridge+0.45*tip)
    let vertical = 0.18*n.y + 0.15*bridge + 27*(p.y-1.638)*tip + 6*(p.y-1.643)*cheek
    let target = simd_normalize(CourtPoint3D(slope,vertical,-1))
    return simd_normalize(n+(target-n)*blend)
  }

  // Soft limits keep the iris moving through a wide glance without
  // reaching the canthus. These offsets are in Sara's atlas coordinates.
  static func gaze(yaw: Float, pitch: Float) -> SIMD2<Float> {
    let horizontal = 0.0032*tanh(yaw*3.65)
    let vertical = -0.0015*tanh(pitch*3.5)
    return SIMD2<Float>(horizontal,vertical)*4.9
  }

  // The final contact weight is set after the idle blink is sampled.
  // Apply it to the whole eye, including the lash and lower rim, in replay too.
  static func closure(blink: Float, contact: Float, serve: Float) -> Float {
    let watch = min(1,max(0,contact,serve))
    return min(1,max(0,blink))*(1-watch*watch*(3-2*watch))
  }

  static func aperture(blink: Float, focus: Float, smile: Float, pitch: Float) -> Float {
    let rest = 0.98-0.09*focus-0.14*smile+0.19*pitch
    let t = min(1,max(0,blink))
    // Finish contact with zero velocity and retain a nonzero skinning scale.
    return max(0.002,min(1.025,rest)*(1-t*t*(3-2*t)))
  }
}

/// Sara's front sweep in head space. The front of the head faces -Z.
/// Everything is fitted once, before animation and mesh caching.
enum SaraHairFit {
  private static func ramp(_ value: Float, _ start: Float, _ end: Float) -> Float {
    let t = min(1,max(0,(value-start)/(end-start)))
    return t*t*(3-2*t)
  }

  static func lifted(_ p: CourtPoint3D, covered: Bool) -> CourtPoint3D {
    guard p.z < 0, p.y > 1.735, abs(p.x) < 0.093 else { return p }
    // Leave the first roots on the forehead. A visor and a headband
    // share a mesh cache entry, so clear the taller of the two.
    let base = covered ? ramp(p.y,1.773,1.800) : ramp(p.y,1.743,1.783)
    let side = 1-ramp(abs(p.x),0.032,0.093)
    let sweep = ramp(-p.z,0,0.071)
    let crest = 1-ramp(abs(p.x-0.016),0,0.072)
    let part = 1-ramp(abs(p.x+0.024),0,0.017)
    let volume = base*side*sweep*(covered ? 0.58 : 1)
    let rise = 0.009+0.012*crest-0.003*part
    let forward = (0.010+0.005*crest)*(1-ramp(p.y,1.774,1.805))
    return p + CourtPoint3D(0.005*crest,rise,-forward)*volume
  }

  struct Fibre {
    let point, normal: CourtPoint3D
    let uv: SIMD2<Float>
  }

  // Subdivide a set of fine, tapered curves across the raised sweep.
  // Both ends turn under the existing hair. A fixed sequence keeps the
  // same part and loose hairs in the lobby, on court and in replays.
  static let count = 224
  static let steps = 16
  static let columns = 40

  private static func guide(_ across: Float, _ t: Float, _ skew: Float) -> (CourtPoint3D,CourtPoint3D) {
    let arch = sin(Float.pi*t)
    // Curve small groups away from the part before gathering at the tie.
    // A shared envelope keeps the scalp layer under the individual fibres.
    let group = 2*Float.pi*(7*across+0.19*sin(12*across)+0.16*t)
    let ridge = 0.0017*sin(group)+0.0007*sin(1.98*group+1.2)
    let lateral = (0.122*across-0.061)*(1-0.24*t)+(skew+0.003*sin(8*across))*arch
    let edge = lateral*lateral/(0.061*0.061)
    let angle = 2.20*t
    let y = 1.744+0.053*sin(angle)-0.009*edge
    let z = -0.034-(0.081-0.019*edge)*cos(1.55*t)-0.012*arch+0.013*pow(1-t,8)
    let normal = simd_normalize(CourtPoint3D(12*lateral,sin(angle),-cos(angle)))
    let tuck = ramp(abs(across-0.5),0.32,0.50)
    let point = lifted([lateral,y,z],covered:false)+normal*((ridge-0.010*tuck)*arch)
    return (point,normal)
  }

  static let strands: (vertices: [Fibre], indices: [UInt32]) = {
    var vertices = [Fibre](), indices = [UInt32]()
    vertices.reserveCapacity((count*2+columns+1)*(steps+1))
    indices.reserveCapacity((count+columns)*steps*6)
    var state: UInt32 = 380
    func random() -> Float {
      state = state &* 1664525 &+ 1013904223
      return Float(state >> 8)/16777216
    }
    for i in 0..<count {
      let across = (Float(i)+random())/Float(count)
      let skew = 0.011+random()*0.004
      let height = 0.0002+0.0011*random() + (i%17 == 0 ? 0.0018 : 0)
      let width = 0.00014+0.00016*random()
      let start = 0.766+0.218*random()
      var last: UInt32 = 0
      for row in 0...steps {
        let t = Float(row)/Float(steps)
        let arch = sin(Float.pi*t)
        let (base,normal) = guide(across,t,skew)
        let point = base+normal*(height*arch)
        let angle = 2.20*t
        let cross = simd_normalize(simd_cross(normal,CourtPoint3D(0,cos(angle),sin(angle))))
        let halfWidth = width*(0.06+0.94*arch)
        let current = UInt32(vertices.count)
        for sign: Float in [-1,1] {
          let uv = SIMD2<Float>(start+sign*0.00018,0.25+0.47*t)
          vertices.append(Fibre(point:point+cross*(sign*halfWidth),normal:normal,uv:uv))
        }
        if row > 0 {
          indices += [last,current,last+1,last+1,current,current+1]
        }
        last = current
      }
    }
    // A continuous underlayer keeps daylight out between the fine
    // strands at grazing angles. Its edges turn into the temple locks.
    for col in 0...columns {
      let across = Float(col)/Float(columns)
      for row in 0...steps {
        let t = Float(row)/Float(steps)
        let (point,normal) = guide(across,t,0.013)
        let uv = SIMD2<Float>(0.766+0.218*across,0.25+0.47*t)
        let k = UInt32(vertices.count)
        vertices.append(Fibre(point:point,normal:normal,uv:uv))
        if col > 0 && row > 0 {
          let j = k-UInt32(steps+1)
          indices += [j-1,j,k-1,k-1,j,k]
        }
      }
    }
    return (vertices,indices)
  }()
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
    case upperLip, lowerLip, mouthL, mouthR, cheekL, cheekR, chin, browL, browR
  }

  let smile: SIMD2<Float>
  let jaw, round, focus, blink: Float
  let glance: SIMD2<Float>

  // Two signed offsets in eighths of an atlas pixel. Leave the fractional
  // channel for sweat and keep X strictly inside ±64 for signed decoding.
  var packedGlance: Float {
    (glance.x*8).rounded() + 128*(glance.y*8).rounded()
  }

  init(_ pose: AthletePose) {
    let effort = min(1,max(0,pose.reactionFist))
    focus = min(1,max(0,pose.focus))
    jaw = min(1,max(0,pose.jawOpen))
    round = min(1,max(0,pose.lipRound))
    // Follow the recorded target relative to the head. Ease into the
    // limits of the photographed eye instead of stopping abruptly.
    let delta = (pose.eyeTarget ?? pose.gaze) - pose.gaze
    glance = [7.5*tanh(6*delta.x),-5.25*tanh(6*delta.y)]
    let tracking = max(pose.contactWeight,pose.serviceArmWeight)
    blink = min(1,max(0,pose.blink))*(1-Self.ramp(tracking))

    // A quiet face has no forced smile. Keep each corner independently
    // expressive, easing the pull during speech, exertion and concentration.
    let speech = min(1,max(0,pose.portraitSpeech))
    let scale: Float = 0.84*(1-0.62*effort)*(1-0.42*speech)*(1-0.48*focus)
    smile = simd_clamp(pose.smile,.zero,.one)*scale
  }

  private static func ramp(_ v: Float) -> Float {
    let t = min(1,max(0,v))
    return t*t*(3-2*t)
  }

  /// Raúl faces +Z. Shorten the side of the skull behind the outer
  /// orbit. The ear shells, scalp and hair must share this depth map.
  static func profile(_ p: CourtPoint3D, hair: Bool = false) -> CourtPoint3D {
    guard p.y > 1.55, p.z < 0.085 else { return p }
    // Ease in over 18 mm behind the eye, then retain 78% of the
    // original depth. Keep the collar fixed and blend up the neck.
    let d = 0.085-p.z
    let distance: Float = d < 0.018 ? d*d/0.036 : d-0.009
    let head = ramp((p.y-1.55)/0.096)
    // Shorten the span across the rear cheek. Translate the ear and
    // sideburn together once past the cheek, fading into the crown.
    let crown = 0.027 + 0.063*ramp(-p.z/0.072)
    let cheek = ramp((0.074-p.z)/0.051)*ramp(1-(p.y-1.713)/crown)
    let shift = 0.22*distance + 0.008*cheek
    guard hair else { return p + CourtPoint3D(0,0,shift*head) }

    // Free locks follow the scalp all the way down instead of flaring
    // out with the neck. Tuck their tips without lifting the sideburns.
    let back = ramp((-p.z-0.018)/0.068)*ramp((p.y-1.55)/0.04)
    let trim = back*ramp((1.695-p.y)/0.102)
    let depth = shift*(head+(1-head)*back) + 0.011*trim
    return p + CourtPoint3D(-p.x*0.07*trim,0.018*trim,depth)
  }

  /// Bring the receding upper forehead forward from the brow ridge.
  /// Roll it back under the existing fringe and blend into both temples.
  static func forehead(_ p: CourtPoint3D) -> CourtPoint3D {
    guard p.y > 1.720, p.y < 1.821, p.z > 0.052 else { return p }
    let height = min(0.055,p.y-1.720)
    let rise = height*ramp(height/0.015)
    let crown = ramp((1.821-p.y)/0.045)
    let front = ramp((p.z-0.052)/0.041)*ramp((0.077-abs(p.x))/0.056)
    return p + CourtPoint3D(0,0,0.331*rise*crown*front)
  }

  /// Blend the top of the separate neck shell inside the mandible.
  /// Support the underside of the chin while keeping the collar fixed.
  static func neck(_ p: CourtPoint3D) -> CourtPoint3D {
    let q = profile(p)
    let upper = ramp((q.y-1.545)/0.083)
    let throat = ramp((q.z-0.028)/0.027)*ramp(1-abs(q.x)/0.048)
    let curve = ramp((q.y-1.566)/0.050)
    let join = ramp((q.y-1.588)/0.016)
    // Flare only the back of the upper neck into the base of the skull.
    let rise = min(1,max(0,(q.y-1.612)/0.041))
    let nape = rise*rise*ramp((0.032-q.z)/0.035)
    let forward = (0.010*curve+0.015*join)*throat-0.003*upper
    return q + CourtPoint3D(q.x*(0.191*nape-0.138*upper),0,forward-0.012*nape)
  }

  /// The head and neck are separate shells. Across their intersection,
  /// use a common normal field so lighting follows the same curved surface.
  static func jawNormal(at p: CourtPoint3D, normal: CourtPoint3D) -> CourtPoint3D {
    guard p.y > 1.56, p.y < 1.714, p.z < 0.100, p.z > -0.040 else { return normal }
    // Ease the sharp change in lighting from cheekbone to masseter.
    let lateral = ramp((abs(p.x)-0.038)/0.026)
    let plane = ramp((p.z-0.012)/0.032)*ramp((0.100-p.z)/0.035)
    let cheek = ramp((p.y-1.610)/0.034)*ramp((1.714-p.y)/0.035)
    let axis = CourtPoint3D(p.x,p.y-1.677,p.z-0.031)
    let strength = lateral*plane*cheek*0.72
    var surface = normal
    if strength > 0 {
      surface = simd_normalize(normal+(simd_normalize(axis)-normal)*strength)
    }
    let back = ramp((0.044-p.z)/0.024)
    let edge = 1.605 + 0.035*back - 0.015*ramp((0.012-p.z)/0.037)
    let distance = p.y-edge
    let blend = ramp((0.085-p.z)/0.023)*ramp((p.z+0.040)/0.022)
    let w = blend*ramp((0.031-abs(distance))/0.021)
    guard w > 0 else { return surface }
    let angle = ramp((p.z-0.012)/0.041)
    let under = ramp(1-abs(distance)/0.028)
    let side = p.x/0.054
    let target = CourtPoint3D(side,-under*(0.32+0.48*angle),(p.z-0.009)/0.074-0.13*angle)
    return simd_normalize(surface+(simd_normalize(target)-surface)*w)
  }

  /// One neutral sculpt in bind space, before any facial joint moves.
  /// Keep the same silhouette at the net and in both portrait views.
  static func face(_ source: CourtPoint3D) -> CourtPoint3D {
    let cheek = fitCheek(source)
    let upper = forehead(cheek)
    let base = cheek+(upper-cheek)*0.38
    let p = contour(jaw(profile(base+(mouthProfile(base)-base)*0.46)))
    let x = abs(p.x)
    let front = ramp((p.z-0.043)/0.052)
    let chin = ramp((1.634-p.y)/0.037)
    let corner = ramp((x-0.023)/0.044)*ramp((1.663-p.y)/0.043)*ramp((p.z-0.016)/0.032)
    let brow = ramp(1-abs(p.y-1.731)/0.020)*ramp((0.074-x)/0.023)
    let temple = ramp((x-0.050)/0.027)*ramp(1-abs(p.y-1.765)/0.050)
    let throat = ramp((1.647-p.y)/0.038)*ramp((p.z-0.042)/0.045)
    // Carry the plane under the eyes forward into the upper lip, fading
    // before the iris and ear. Both profiles use the same bind-space fit.
    let midface = ramp((p.y-1.605)/0.034)*ramp((1.710-p.y)/0.032)
    let support = midface*ramp((p.z-0.036)/0.064)
    // Restore depth below the eyes without stretching the sockets,
    // chin tip or ear attachments. Keep the transition broad enough
    // for the upper lip to follow the base of the nose during speech.
    let maxilla = ramp((p.y-1.597)/0.042)*ramp((1.711-p.y)/0.035)
    let side = ramp((x-0.006)/0.026)
    let centre = 0.29+0.34*ramp((1.655-p.y)/0.015)
    let projection = maxilla*ramp((p.z-0.027)/0.065)*(centre+(1-centre)*side)
    let depth = 0.003*chin+0.0015*brow-profileRelief(p)-0.0028*support-0.0053*projection
    // Blend the wide section under the earlobe into the hinge and neck.
    let hinge = ramp((x-0.036)/0.034)*ramp(1-abs(p.y-1.649)/0.045)
    let lateral = -p.x*(0.040*corner+0.032*temple+0.023*throat+0.055*hinge)
    let q = p + CourtPoint3D(lateral,0.0021*corner,-front*depth)
    // Keep the atlas iris centers fixed as the lids and cheek move around them.
    let socket = ramp(1-abs(x-0.035)/0.020)*ramp(1-abs(p.y-1.710)/0.011)
    let fitted = TourPortrait(.raul)?.fitted(q) ?? q
    return q+(fitted-q)*(1-socket)
  }

  // Positive Z points forward. Sculpt only the midline in metres and
  // leave the atlas, eye anchors and speech controls in their own space.
  private static func profileRelief(_ p: CourtPoint3D) -> Float {
    let x = abs(p.x), y = p.y
    guard x < 0.039, y > 1.592, y < 1.724 else { return 0 }
    func zone(_ centre: Float, _ height: Float, _ width: Float) -> Float {
      ramp(1-abs(y-centre)/height)*ramp(1-x/width)
    }
    // A shallow saddle below the brow leads into an inclined bridge.
    // Retain the wings and the undercut at the base of the nose.
    let root = -0.00225*zone(1.709,0.019,0.021)
    let ridge = 0.0016*zone(1.676,0.016,0.021)-0.0021*zone(1.690,0.014,0.016)
    let tip = -0.0012*zone(1.669,0.006,0.014)-0.0026*zone(1.658,0.012,0.019)
    // Recess the closed seam between the lip rolls, then round the
    // chin below the fold. The corners remain free to lift in a smile.
    let lips = -0.0013*zone(1.633,0.019,0.036)
    let seam = -0.0007*zone(1.637,0.005,0.028)
    let fold = -0.0025*zone(1.621,0.011,0.033)
    let chin = 0.0043*zone(1.609,0.012,0.039)
    return root+ridge+tip+lips+seam+fold+chin
  }

  /// Round the angle below the ear and soften the straight edge running
  /// back from the chin. Leave the mouth and the ear attachments fixed.
  static func jaw(_ q: CourtPoint3D) -> CourtPoint3D {
    guard q.y < 1.665 else { return q }
    // The back edge of the lower jaw used to project behind the ear.
    // Ease it inward where it meets the neck without touching the helix.
    let rear = ramp((0.031-q.z)/0.041)*ramp((1.665-q.y)/0.036)
    let taper = rear*ramp((abs(q.x)-0.012)/0.029)
    let low = ramp((1.65-q.y)/0.040)
    let hinge = ramp((0.061-q.z)/0.042)*ramp((q.z+0.012)/0.035)
    let chin = ramp((q.z-0.045)/0.066)*ramp((1.616-q.y)/0.019)
    let rim = ramp((abs(q.x)-0.031)/0.031)
    let corner = ramp(1-abs(q.z-0.049)/0.027)
    let tip = ramp((q.z-0.102)/0.020)*ramp((1.607-q.y)/0.014)
    let lift = 0.0022*corner*rim - 0.0032*hinge + 0.0017*chin + 0.0035*tip
    let lateral = -q.x*(0.042*rim*low+0.145*taper)
    return q + CourtPoint3D(lateral,lift*low,0.011*taper-0.0016*tip)
  }

  // Reshape all overlapping hair panels in the same space so their
  // shared edges stay coincident. Leave the nape and sideburns anchored.
  static func sweptHair(_ p: CourtPoint3D) -> CourtPoint3D {
    guard p.y > 1.73 else { return p }
    let x = p.x, z = p.z
    let crown = StrokeAnimation.ease(Double((p.y-1.73)/0.11))
    let front = StrokeAnimation.ease(Double((z-0.015)/0.08))
    let part = sin(39*x-9*z+0.4)
    let strand = sin(153*x+44*z) + 0.38*sin(332*x-28*z)
    let edge = max(0,1-abs(p.y-1.778)/0.037)*Float(front)
    let lift = Float(crown)*(0.004+0.005*part+0.0013*strand)
    return p + CourtPoint3D(-x*0.068*Float(crown),lift+edge*(0.0028*part+0.0012*strand),
                            0.002*Float(crown)*part)
  }

  /// Fit the scalp under the sweep and balance the profile around the
  /// closed mouth. Keep the painted seam and head joint fixed.
  static func contour(_ p: CourtPoint3D) -> CourtPoint3D {
    // Keep the hidden scalp underneath the tapered crown at both temples.
    if p.y > 1.776 {
      let crown = ramp((p.y-1.776)/0.051)
      return p + CourtPoint3D(-0.072*p.x,-0.011,-0.003)*crown
    }
    guard p.y < 1.72 else { return p }
    if p.z < 0 {
      let base = ramp((1.677-p.y)/0.061)*ramp(-p.z/0.050)
      return p + CourtPoint3D(0,0,0.024*base)
    }
    let x = abs(p.x)
    let front = ramp((p.z-0.025)/0.071)
    let chin = ramp((1.630-p.y)/0.041)*front
    let side = ramp((x-0.021)/0.042)
    let jaw = ramp((1.659-p.y)/0.054)*ramp((p.z-0.025)/0.034)
    let cheek = ramp(1-abs(p.y-1.659)/0.039)*ramp(1-abs(x-0.046)/0.033)
    let nose = ramp(1-x/0.024)*ramp(1-abs(p.y-1.670)/0.030)*front
    let lateral = -p.x*0.077*side*jaw
    let height = 0.0015*chin+0.002*jaw*side+0.0008*nose
    return p + CourtPoint3D(lateral,height,0.003*cheek*front-0.003*chin)
  }

  /// Keep the ear shell, concha and rim together as the lobe rises
  /// toward the base of the nose. Tuck the outer rim closer to the skull.
  static func ear(_ p: CourtPoint3D) -> CourtPoint3D {
    let rim = ramp((abs(p.x)-0.069)/0.030)
    let lobe = ramp((1.691-p.y)/0.041)
    return p + CourtPoint3D(-p.x*(0.068*rim+0.061*lobe),0.009-0.10*(p.y-1.681),0)
  }

  /// Round the back above the ears and graduate the loose ends into
  /// the nape. Use the same map for the undercoat, locks and fine hair.
  static func haircut(_ p: CourtPoint3D) -> CourtPoint3D {
    let back = ramp((0.015-p.z)/0.063)
    let low = ramp((1.722-p.y)/0.111)
    let nape = low*ramp((0.040-p.z)/0.063)
    let occiput = back*ramp(1-abs(p.y-1.743)/0.115)
    let temple = ramp((abs(p.x)-0.051)/0.041)
    let crown = ramp((p.y-1.726)/0.108)
    let fringe = ramp((p.z-0.068)/0.041)*ramp((p.y-1.765)/0.039)
    let part = ramp(1-abs(p.x+0.035)/0.082)
    let behindEar = ramp(1-abs(p.z+0.012)/0.032)*ramp(1-abs(p.y-1.662)/0.050)
    let width = -p.x*(0.067*temple+0.073*nape-0.085*behindEar)
    let lift = 0.023*nape-0.008*crown+0.014*fringe*part
    let depth = -0.008*nape-0.014*occiput+0.011*fringe*part
    let sideburn = ramp((abs(p.x)-0.050)/0.031)*ramp((p.z-0.013)/0.026)
    let trim = 0.006*sideburn*ramp((1.727-p.y)/0.056)
    var q = p + CourtPoint3D(width,lift+trim,depth)
    // Turn the flared tips in along the curve of the skull.
    let r = simd_length(SIMD2(q.x,q.z-0.011))
    let taper = ramp((1.747-p.y)/0.087)
    let excess = max(0,r-0.094+0.013*taper)
    let tuck = back*0.81*excess*excess/(excess+0.003)
    if tuck > 0 {
      q -= CourtPoint3D(q.x,0,q.z-0.011)*(tuck/r)
    }
    return q
  }

  /// The shader reads the fractional smile on each side independently.
  /// The high bits carry jaw, lip rounding and brow tension without using
  /// the eye tracking / sweat channel, even when the mouth is wide open.
  /// Independent flags select the fitted controls (256) and scalp map (512).
  func material(blink: Float, skinned: Bool, glance: Float, sweat: Float,
                roots: Bool = false) -> SIMD4<Float> {
    func steps(_ value: Float) -> Float { (min(1,max(0,value))*64).rounded() }
    return [steps(blink)/64 + 2*steps(focus) + (skinned ? 256 : 0) + (roots ? 512 : 0),
            steps(smile.x)/64 + 2*steps(round), steps(smile.y)/64 + 2*steps(jaw),
            glance + (min(1,max(0,sweat))*16).rounded()/32]
  }

  /// Translation relative to the posed head. The upper lip stays quiet
  /// through a vowel while the lower lip and chin travel together.
  func offset(_ control: Control) -> CourtPoint3D {
    let side: Float = control == .mouthL || control == .cheekL || control == .browL ? -1 : 1
    let lift = (side < 0 ? smile.x : smile.y)*(1-0.56*round)
    switch control {
    case .upperLip:
      return [0,0.0012*jaw+0.0005*(smile.x+smile.y),0.0032*round]
    case .lowerLip:
      return [0,-0.0079*jaw,0.0035*round-0.0013*jaw]
    case .chin:
      return [0,-0.0063*jaw,-0.0022*jaw]
    case .mouthL, .mouthR:
      return [side*(0.0032*lift-0.0045*round),0.0063*lift-0.0019*jaw,-0.0012*lift+0.0018*round]
    case .cheekL, .cheekR:
      return [side*0.0008*lift,0.0039*lift,0.0015*lift]
    case .browL, .browR:
      let rise = 0.0013*lift - 0.0017*focus - 0.00045*blink
      return [-side*0.0007*focus,rise-0.00014*glance.y,0]
    }
  }

  /// Atlas pixels on Head_0. All falloffs end inside the head, leaving the
  /// eyes, nose, ears and shared boundary with the neck on the head joint.
  static func weights(at pixel: SIMD2<Float>) -> [(Control,Float)] {
    let x = abs(pixel.x-768), y = pixel.y
    guard x < 266, y > 228, y < 694 else { return [] }
    func ramp(_ v: Float, _ a: Float, _ b: Float) -> Float {
      let t = min(1,max(0,(v-a)/(b-a)))
      return t*t*(3-2*t)
    }
    func zone(_ cx: Float,_ cy: Float,_ w: Float,_ h: Float) -> Float {
      let r = simd_length(SIMD2((x-cx)/w,(y-cy)/h))
      return 1-ramp(r,0.16,1)
    }
    let left = pixel.x < 768
    if y <= 360 {
      // Anchor the brow above the lash line. The iris and both canthi
      // stay rigidly attached to the head even at full concentration.
      let weight = zone(left ? 105 : 112,left ? 273 : 276,86,29)
      return weight > 0.0001 ? [(left ? .browL : .browR,0.94*weight)] : []
    }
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

  /// Head_0 has a single continuous surface. Shape the rows above
  /// and below the painted seam separately, before applying speech.
  static func mouthProfile(_ p: CourtPoint3D) -> CourtPoint3D {
    let x = abs(p.x)
    guard x < 0.034, p.z > 0.088, p.y > 1.603, p.y < 1.661 else { return p }
    let center = ramp((0.034-x)/0.029)*ramp((p.z-0.088)/0.019)
    let y = p.y
    // Carry the base of the nose into the upper lip. Roll the lip
    // back at the seam and leave a shallow groove above the chin.
    let upper = ramp((1.661-y)/0.0065)*ramp((y-1.6367)/0.0075)
    let groove = ramp(1-abs(y-1.620)/0.013)
    let lower = ramp(1-abs(y-1.6325)/0.0045)
    let relief = 0.0071*upper + 0.00055*lower - 0.00185*groove
    return p + CourtPoint3D(0,0,center*relief)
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
    case .mara: (jaw,chin,cheek,arch,smile,width,lid) = (3.8,1.4,1.0,1.6,1.4,2.4,0.74)
    case .tessa: (jaw,chin,cheek,arch,smile,width,lid) = (1.1,0.9,1.8,1.3,1.1,0.7,0.56)
    case .remy: (jaw,chin,cheek,arch,smile,width,lid) = (-1.5,1.6,0.9,1.2,1.6,1.2,0.35)
    case .luca: (jaw,chin,cheek,arch,smile,width,lid) = (-2.1,1.3,1.5,1.0,0.9,1.7,0.52)
    case .man:  (jaw,chin,cheek,arch,smile,width,lid) = (-2.2,2.4,1.4,1.4,2.0,0.6,0.48)
    case .nico: (jaw,chin,cheek,arch,smile,width,lid) = (-3.4,1.2,2.0,1.9,2.5,2.6,0.42)
    case .raul: (jaw,chin,cheek,arch,smile,width,lid) = (0,0.15,0.68,0.94,0,0.12,0.28)
    default: return nil
    }
  }

  /// Use the same clock as the recorded line. Eye contact breaks before
  /// the nod and returns before the chin rises. No random drift in replays.
  static func interview(_ p: inout AthletePose, athlete: AthleteModel, time: Float, afterLineSmile: Float = 0) {
    guard athlete.usesTourPolish || athlete == .raul else { return }
    let mara = athlete == .mara
    func beat(_ t: Float, _ start: Float, _ hold: Float, _ travel: Float) -> Float {
      let x = Double((t-start)/travel)
      return Float(StrokeAnimation.ease(x)*(1-StrokeAnimation.ease(x-Double(hold/travel))))
    }
    let start: Float = mara ? 1.08 : 1.38
    let glance = beat(time,start,0.45,0.11)
    let nod = beat(time,start+0.11,0.32,0.30)
    let target = p.eyeTarget ?? p.gaze
    p.eyeTarget = target + SIMD2<Float>(mara ? -0.073 : 0.066,-0.049)*glance
    p.gaze += SIMD2<Float>(mara ? -0.029 : 0.021,-0.033)*nod
    // A smile spreads asymmetrically, releasing at the corners for speech.
    let free = (1-p.portraitSpeech)*(1-p.lipRound)
    let smile = p.smile
    let response = min(1,max(0,afterLineSmile))
    // Let the eyes lead and settle the chin slightly on the closing smile.
    // Keep the spoken vowels and the direction of eye contact intact.
    if athlete == .raul {
      p.gaze.y -= 0.038*response
      p.gaze.x += 0.014*response
    }
    let accent = SIMD2<Float>(mara ? 0.12 : 0.04,mara ? 0.04 : 0.13)
    p.smile = simd_clamp(smile*(0.68+0.28*free*response)+accent*(response*free),.zero,.one)
  }

  /// Soften shadows on Mara's facial skin while retaining the eyelids,
  /// mouth opening and nostril contours.
  static func maraCheekNormal(at p: CourtPoint3D, normal: CourtPoint3D) -> CourtPoint3D {
    let x = abs(p.x)
    guard p.y > 1.555, p.y < 1.710, p.z < -0.087 else { return normal }
    func ramp(_ t: Float) -> Float {
      let v = min(1,max(0,t))
      return v*v*(3-2*v)
    }
    // Some rings on the imported face use the opposite winding. Blend
    // toward the matching hemisphere so their normals cannot cancel.
    let crease = ramp(1-abs(p.y-1.582)/0.008)*ramp(1-x/0.021)
    let upper = ramp(1-abs(p.y-1.612)/0.006)*ramp(1-x/0.023)
    let nose = ramp(1-abs(p.y-1.631)/0.022)*ramp(1-abs(x-0.022)/0.010)
    let brow = ramp(1-abs(p.y-1.689)/0.021)*ramp((0.065-x)/0.022)
    let soften = max(0.74*crease,0.46*upper,0.40*nose,0.33*brow)*ramp((-p.z-0.132)/0.026)
    var surface = normal
    if soften > 0 {
      let target = simd_normalize(CourtPoint3D(p.x,0,p.z+0.076))
      let oriented = simd_dot(normal,target) < 0 ? -target : target
      surface = simd_normalize(normal+(oriented-normal)*soften)
    }
    guard p.y < 1.659, x > 0.016, normal.z < 0 else { return surface }
    let side = ramp((x-0.016)/0.019)*ramp((-p.z-0.087)/0.039)
    let height = ramp((p.y-1.555)/0.037)*ramp((1.659-p.y)/0.020)
    let weight = 0.68*side*height*ramp(-normal.z/0.32)
    let round = simd_normalize(CourtPoint3D(p.x*1.13,(p.y-1.639)*0.76,p.z+0.076))
    return simd_normalize(surface+(round-surface)*weight)
  }

  // Shade the cheek, bridge and jaw as continuous arcs. Retain the
  // authored nostrils, lip seam and eyelid normals, including at profile.
  static func surfaceNormal(at p: CourtPoint3D, normal n: CourtPoint3D, model: AthleteModel) -> CourtPoint3D {
    guard p.y > 1.515, p.y < 1.699, p.z < -0.075 else { return n }
    let base = model == .mara ? maraCheekNormal(at:p,normal:n) : n
    func bell(_ d: Float,_ r: Float) -> Float {
      let t = max(0,1-abs(d)/r)
      return t*t*(3-2*t)
    }
    let x = abs(p.x)
    let cheek = bell(x-0.042,0.031)*bell(p.y-1.636,0.029)
    let nose = bell(x,0.020)*bell(p.y-1.648,0.030)
    let jaw = bell(x-0.046,0.035)*bell(p.y-1.569,0.043)
    let blend = (0.48*cheek+0.40*nose+0.31*jaw)*min(1,max(0,(-p.z-0.075)*25))
    guard blend > 0 else { return base }
    let arc = simd_normalize(CourtPoint3D(p.x*(1+2*nose),0.72*(p.y-1.631),p.z+0.062))
    let target = simd_dot(arc,base) < 0 ? -arc : arc
    return simd_normalize(base+(target-base)*blend)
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
    // The photographed seam on Head_0 sits at 1637 mm, rising to
    // 1641 at the corners. Mara’s separate lip rings close near 1595.
    let mouth: Float = reverse ? 1640 : athlete == .mara ? 1595 : athlete.isWoman ? 1598 : 1590
    // Pull the angular lower ear inward around its own attachment,
    // without reaching the brows, jaw hinge or the back of the skull.
    var earOffset = CourtPoint3D.zero
    if athlete == .mara && x > 72 && depth < 0.095 && y < 1659 {
      let ear = fade(x-96,24)*fade(y-1624,35)*fade(depth-0.060,0.025)
      earOffset = CourtPoint3D(-side*0.0038,0.0016,0.0008)*ear
    }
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
      if athlete.usesTourPolish {
        // Ease the corners relative to each mouth seam. Add depth to
        // the lip pads without opening the mouth or stretching the teeth.
        let center = fade(x,27)
        let bow = fade(x-7,9)*fade(y-mouth-5,7)
        dy += 0.78*bow-0.83*fade(y-mouth+5,8)*center-1.45*corner
        dz += (athlete.isWoman ? 1.75 : 1.35)*center*fade(y-mouth,12)
        dz += 1.35*fade(x,15)*fade(y-1634,23)+0.86*orbit*fade(y-eye+15,13)
        if athlete == .nico {
          dx += 1.1*fade(x-55,24)*fade(y-1575,28)
          dz += 1.8*fade(x,28)*fade(y-1568,23)
        }
      }
      if reverse {
        // Release the baked smile, support the lower eyelid and
        // carry the cheek smoothly into the masseter.
        dy -= 1.12*fade(x-34,22)*fade(y-1642,17)
        dz += 0.72*fade(x-36,27)*fade(y-1698,14)
        dz += 0.62*fade(x-49,24)*fade(y-1660,29)
      } else if athlete == .mara {
        // The hollow under the zygoma was strongly faceted in side light.
        // Support it from below and taper gently into the jaw and chin.
        let lower = fade(x-49,30)*fade(y-1613,30)
        dx += 1.45*lower-1.3*fade(x-62,19)*fade(y-1644,21)
        dz += 2.6*lower + 1.45*orbit*fade(y-1654,17)
        dz += 1.35*fade(x,24)*fade(y-1590,13)
        dy += 0.9*fade(x-8,9)*fade(y-1601,10)
        dy += 0.45*fade(x-33,24)*fade(y-1662,9)
      }
    }
    return point + earOffset + CourtPoint3D(side*dx,dy,reverse ? dz : -dz)*(mask*0.001)
  }
}
