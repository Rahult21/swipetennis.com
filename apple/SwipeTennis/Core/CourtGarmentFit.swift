import Foundation
import simd

// Corrections in metres, applied once in the imported rig's rest pose.
// Standard tops face -Z. Sara and Raúl have separate meshes and fitting paths.
enum CourtGarmentFit {
  private static func ramp(_ x: Float, _ start: Float, _ end: Float) -> Float {
    let t = min(1,max(0,(x-start)/(end-start)))
    return t*t*(3-2*t)
  }

  // The fitted standing model measures 1.81 m from sole to crown and
  // 244 mm from chin to crown. Scale around the skull base for a ratio
  // near 7.5, keeping the neck, gaze and all head attachments together.
  static let raulHeadScale: Float = 0.984

  // Work about each leg's own axis. The two sockets on the native mesh
  // are asymmetric. Never pull the ankles together or move the kneecaps.
  static func raulLeg(_ p: CourtPoint3D) -> CourtPoint3D {
    guard p.y > 0.247, p.y < 0.93 else { return p }
    let right = p.x < 0
    let knee: Float = right ? -0.139 : 0.152
    let ankle: Float = right ? -0.1945 : 0.2044
    let hip: Float = right ? -0.1087 : 0.0733
    let above = max(0,(p.y-0.52)/0.41)
    let below = max(0,(0.52-p.y)/0.43)
    let axis = knee + above*(hip-knee) + below*(ankle-knee)
    let calf = ramp(p.y,0.247,0.338)*(1-ramp(p.y,0.397,0.51))
    let thigh = ramp(p.y,0.524,0.662)*(1-ramp(p.y,0.807,0.93))
    let support = ramp(p.y,0.247,0.302)*(1-ramp(p.y,0.807,0.93))
    // The native quads bulge above the knee, then narrow at the shorts.
    // Redistribute that volume along the bone in both views. Fade back
    // to the underlying mesh inside the shorts, clear of the hip joints.
    let lower = ramp(p.y,0.566,0.653)*(1-ramp(p.y,0.653,0.728))
    let upper = ramp(p.y,0.686,0.764)*(1-ramp(p.y,0.764,0.808))
    // The front-to-back bulge spans more rings than the lateral one.
    let profile = ramp(p.y,0.566,0.647)*(1-ramp(p.y,0.650,0.760))
    let width = 0.066*support + 0.114*calf + 0.096*thigh + 0.043*lower - 0.055*upper
    let depth = 0.046*support + 0.106*calf + 0.090*thigh + 0.060*profile - 0.022*upper
    let middle = 0.013*(1-above-below)-0.021*calf
    // The left thigh's outer edge falls away faster at the opening.
    let side: Float = right ? -1 : 1
    let outer = ramp((p.x-axis)*side,0.012,0.072)
    let supportAtHem = (right ? Float(0.006) : 0.008)*upper-0.004*lower
    let x = p.x+(axis-p.x)*width+side*outer*supportAtHem
    return [x,p.y,p.z+(middle-p.z)*depth]
  }

  // Both shorts panels and their trim share this bind-space cut. The
  // original inseam sits 11 mm left of centre. Fit about that seam so the
  // two unequal openings sit over their own thighs without pinching the rise.
  static func raulShorts(_ p: CourtPoint3D, trim: Bool = false) -> CourtPoint3D {
    // The racket accents share the stripe material and overlap its
    // height range. Restrict the fit to the trunks in the native pose.
    guard abs(p.x) < 0.27, (0.69...1.10).contains(p.y) else { return p }
    let rise = 1-ramp(p.y,0.71,0.974)
    let seam = p.x+0.011
    let inner = 1-ramp(abs(seam),0.003,0.072)
    let right = seam < 0
    // Keep the piping and cloth about 6 mm outside the fitted thighs.
    let cut = (right ? Float(0.175) : 0.202)*(1-ramp(p.y,0.745,0.995))
    let opening = 1-ramp(p.y,0.728,0.914)
    let inset = 0.009*max(-1,min(1,seam/0.020))*inner*opening
    // The piping rises off the front panel above the hip on the source
    // mesh. Set it back into the fabric as the tape reaches the waist.
    let seat = trim ? ramp(p.y,0.875,0.985) : 0
    let x = p.x-seam*cut+inset-p.x*0.04*seat
    let z = p.z-(0.244*p.z+0.006)*opening-0.010*seat
    return [x,p.y+(0.034+0.003*inner)*rise,z]
  }

  // Raúl faces +Z, so his racket arm lies on negative X. Expand each
  // fitted cross-section about its own centre, leaving the rig at rest.
  static func raulRightArm(_ p: CourtPoint3D, sleeve: Bool = false) -> CourtPoint3D {
    guard p.x < 0, p.y > 1.106, p.y < 1.455 else { return p }
    let belowElbow = max(0,1.25-p.y)
    let axisX = -0.2545 + (p.y-1.25)*0.295
    let axisZ = 0.004 + belowElbow*0.16
    // Fade out above the cuff and before the top of the wristband.
    // The jersey also contains the torso. Keep its side seam fixed.
    let arm = ramp(p.y,1.106,1.145)*(1-ramp(p.y,1.355,1.455))
    let panel: Float = sleeve ? ramp(-p.x,0.213,0.236) : 1
    let amount = 0.18*arm*panel
    return p + CourtPoint3D(p.x-axisX,0,p.z-axisZ)*amount
  }

  // Keep the rounded elbow and taper each arm continuously to the
  // inside of its own angled wristband. Dimensions are in bind space.
  static func raulArm(_ p: CourtPoint3D) -> CourtPoint3D {
    let upper = raulRightArm(p)
    let right = p.x < 0
    let rim: Float = right ? 1.095 : 1.109
    let h = p.y-1.250
    let blend = ramp(p.y,rim-0.023,rim-0.006)*(1-ramp(h,0.038,0.093))
    guard blend > 0 else { return upper }

    // Steer the section centre toward the band without bending the
    // elbow axis. The grip and the wristband itself stay on the rig.
    let reach = min(1,max(0,-h-0.040)/(1.210-rim))
    let curve = reach*reach
    let centerX: Float = right ? -0.254+0.23*h-0.0165*curve : 0.245-0.16*h+0.014*curve
    let centerZ: Float = 0.004-0.09*h+0.55*h*h-(right ? 0.007 : 0.0035)*curve
    let radial = CourtPoint3D(p.x-centerX,0,p.z-centerZ)
    let distance = (radial.x*radial.x+radial.z*radial.z).squareRoot()
    guard distance > 0.005 else { return upper }

    let elbow = 0.0395+0.002*ramp(-h,0,0.052)+0.0035*ramp(h,0,0.080)
    let full = elbow*(right ? 1.18 : 1)
    let wrist: Float = right ? 0.0335 : 0.0345
    // Leave room under the terry cloth when the wrist turns inward.
    let clearance = 0.005*ramp(rim-p.y,0,0.013)
    let radius = full+(wrist-full)*ramp(-h,0.052,1.250-rim)-clearance
    let target = CourtPoint3D(centerX,p.y,centerZ)+radial*(radius/distance)
    return upper+(target-upper)*blend
  }

  // Match each panel to a common oval at the seam. A small fraction of
  // the source relief survives so piping and overlapping panels keep depth.
  private static func belt(_ p: CourtPoint3D, width: Float, depth: Float,
                           center: Float, blend: Float) -> CourtPoint3D {
    guard blend > 0 else { return p }
    let x = p.x/width, z = (p.z-center)/depth
    let radius = (x*x+z*z).squareRoot()
    guard radius > 0.1 else { return p }
    let scale = 1 + (1/radius-1)*blend*0.94*ramp(radius,0.16,0.36)
    return [p.x*scale,p.y,(p.z-center)*scale+center]
  }

  // The roster shares a rig, but the compression jerseys, straight tees
  // and Theo's long, narrow polo have different chest and waist profiles.
  struct MensCut {
    let width: Float
    let front: Float
    let waist: Float
    let shoulder: Float
    let arm: Float
    var sleeveScale: Float { 1.045-arm }

    init(_ athlete: AthleteModel) {
      switch athlete {
      case .man:
        (width,front,waist,shoulder,arm) = (0.837,0.108,0.846,0.18,0.14)
      case .luca:
        (width,front,waist,shoulder,arm) = (0.813,0.105,0.824,0.19,0.167)
      case .ellis:
        (width,front,waist,shoulder,arm) = (0.942,0.128,0.929,0.135,0.025)
      case .tomas:
        (width,front,waist,shoulder,arm) = (0.928,0.122,0.992,0.136,0.045)
      case .nico:
        (width,front,waist,shoulder,arm) = (0.907,0.126,0.963,0.13,0.035)
      case .remy:
        (width,front,waist,shoulder,arm) = (0.863,0.11,0.913,0.175,0.112)
      case .finn:
        (width,front,waist,shoulder,arm) = (0.896,0.117,0.951,0.185,0.082)
      default:
        (width,front,waist,shoulder,arm) = (0.886,0.116,0.957,0.11,0.065)
      }
    }
  }

  // Standard men's bind poses share the same shirt pattern. Measurements
  // below are metres relative to the hip pivot, before scaling to height.
  struct MensDrape {
    let cut: MensCut
    let hipOffset: Float
    let waistScale: Float
    let legScale: Float

    init(athlete: AthleteModel, hip: Float) {
      cut = MensCut(athlete)
      hipOffset = hip-0.9827
      waistScale = cut.waist/MensCut(.tomas).waist
      // Leave room at the outside of a rotating thigh on narrow frames.
      legScale = 1+0.41*(waistScale-1)
    }

    func lower(_ angle: Float, rise: Float) -> CourtPoint3D {
      let x = cos(angle), z = sin(angle)
      let wave = 0.009*x + 0.003*sin(3*angle+0.6) + 0.006*max(z,0)
      let flare = ramp(rise,0.23,-0.022)
      let ripple = (0.0028*sin(angle*9+rise*10)+0.0017*cos(angle*15-rise*14))*flare
      let scale = waistScale+(legScale-waistScale)*flare
      let width = (0.176+0.029*flare+ripple)*scale
      let depth = (0.123+0.023*flare+ripple)*scale
      return [width*x,1.029+hipOffset+rise-wave*flare,depth*z-0.018]
    }
  }

  // Work about the actual upper-arm axis. The same mapping is applied to
  // skin, armhole binding and sleeve so they stay together in a stroke.
  static func upperArm(_ p: CourtPoint3D, socket: CourtPoint3D, elbow: CourtPoint3D,
                       cut: MensCut) -> CourtPoint3D {
    let axis = elbow-socket
    let delta = p-socket
    let length2 = (axis*axis).sum()
    guard length2 > 0.01 else { return p }
    let t = (delta*axis).sum()/length2
    let radial = delta-axis*t
    let radius = (radial*radial).sum().squareRoot()
    let envelope = ramp(abs(p.x),0.134,0.203)*ramp(radius,0.155,0.093)
    let cap = ramp(t,-0.44,0.01)*ramp(t,0.65,0.075)
    let arm = ramp(t,0.11,0.55)*ramp(t,1.02,0.78)
    return p-radial*(envelope*(cut.shoulder*cap+cut.arm*arm))
  }

  // Rebuild the pinched section between deltoid and biceps. Measure
  // along the actual bone so the same taper works on both sides and
  // across different arm lengths. The inside edge stays at the armhole.
  static func shoulderSurface(_ p: CourtPoint3D, fitted: CourtPoint3D,
                              socket: CourtPoint3D, elbow: CourtPoint3D, cut: MensCut) -> CourtPoint3D {
    let bone = elbow-socket
    let length = (bone*bone).sum().squareRoot()
    guard length > 0.1 else { return fitted }
    let axis = bone/length
    let d = p-socket
    let along = (axis*d).sum()
    let t = along/length
    guard t > -0.15, t < 0.61 else { return fitted }
    let side: Float = socket.x < 0 ? -1 : 1
    let lateral = CourtPoint3D(-axis.y*side,axis.x*side,0)
    let u = (d*lateral).sum()
    let blend = ramp(t,-0.15,0.115)*ramp(t,0.61,0.42)
      * ramp(u,-0.048,-0.004)*ramp(abs(p.x),abs(socket.x)-0.024,abs(socket.x)+0.026)
    guard blend > 0 else { return fitted }
    let center = socket+axis*along
    let transition = ramp(t,0.025,0.69)
    let depth = -0.010*transition
    let radial = p-center-CourtPoint3D(0,0,depth)
    let radius = (radial*radial).sum().squareRoot()
    guard radius > 0.001 else { return fitted }
    let cap = 0.069*(1-cut.shoulder*0.72)
    let biceps = 0.046*(1-cut.arm)
    let target = cap+(biceps-cap)*transition
    let surface = center+CourtPoint3D(0,0,depth)+radial*(target/radius)
    let delta = surface-fitted
    let outer = ramp(u,0.012,0.048)
    return fitted+CourtPoint3D(delta.x*outer,delta.y*outer,delta.z)*(blend*0.95*ramp(radius,0.115,0.084))
  }

  // The standard men's upper arm ends in a narrow ring beneath the cuff.
  // Fit it to the same cut as the sleeve. Both skin panels must agree by
  // 160 mm, just before the earliest shared edge with the forearm.
  static func mensBiceps(_ p: CourtPoint3D, fitted: CourtPoint3D, shortSleeve: Bool,
                         socket: CourtPoint3D, elbow: CourtPoint3D, cut: MensCut) -> CourtPoint3D {
    let bone = elbow-socket
    let length = (bone*bone).sum().squareRoot()
    guard length > 0.1 else { return fitted }
    let axis = bone/length
    let along = ((p-socket)*axis).sum()
    guard along > 0.10, along < 0.225 else { return fitted }
    let center = socket+axis*along
    let radial = p-center
    let radius = (radial*radial).sum().squareRoot()
    guard radius > 0.001, radius < 0.098 else { return fitted }
    let overlap: Float = shortSleeve ? 0.023*ramp(along,0.160,0.132) : 0
    let blend: Float = shortSleeve ? 1 : ramp(along,0.135,0.160)
    let target = (0.048+0.005*ramp(along,0.130,0.175))*cut.sleeveScale
    let surface = center-axis*overlap+radial*(target/radius)
    return fitted+(surface-fitted)*(blend*ramp(along,0.225,0.178)*ramp(radius,0.098,0.078))
  }

  // On the women's rigs the muscle is offset from the bone. Recover its
  // shape from the same vertex on the sleeveless mesh, retaining a little
  // clearance inside the cuff. The two versions coincide below the sleeve.
  static func womensBiceps(_ p: CourtPoint3D, exposed: CourtPoint3D,
                           socket: CourtPoint3D, elbow: CourtPoint3D) -> CourtPoint3D {
    let bone = elbow-socket
    let length = (bone*bone).sum().squareRoot()
    guard length > 0.1 else { return p }
    let axis = bone/length
    let along = ((p-socket)*axis).sum()
    let delta = exposed-p
    guard along > 0.080, along < 0.190, (delta*delta).sum() < 0.030*0.030 else { return p }
    let overlap = 0.012*ramp(along,0.154,0.115)
    return p+delta*0.70-axis*overlap
  }

  // Tessa's split-hem pattern already includes ease over the thighs.
  // Give the waistband a gradual rise to a straight outside seam.
  static func tessaShorts(_ p: CourtPoint3D, hip: Float) -> CourtPoint3D {
    let h = p.y-hip
    let rise = ramp(h,0.119,-0.058)
    let side = ramp(abs(p.x),0.080,0.204)
    let leg = CourtPoint3D(p.x*(1-0.075*side),p.y,(p.z+0.031)*0.93-0.031)
    return belt(leg,width:0.149+0.055*rise,depth:0.098+0.023*rise,
                center:-0.026,blend:ramp(h,-0.064,0.045))
  }

  static func leanLeg(_ p: CourtPoint3D, hip: Float, athlete: AthleteModel) -> CourtPoint3D {
    let h = p.y-hip
    guard athlete == .man || athlete == .luca else { return p }
    let reduction: Float = athlete == .luca ? 0.175 : 0.135
    let leg = ramp(h,0.045,-0.096)*ramp(p.y,0.238,0.37)*ramp(abs(p.x),0.27,0.215)
    let axis = min(0.113,max(-0.113,2*p.x))
    return p-CourtPoint3D(p.x-axis,0,p.z+0.03)*(reduction*leg)
  }

  static func tourTop(_ p: CourtPoint3D, hip: Float, athlete: AthleteModel) -> CourtPoint3D {
    let women = athlete.isWoman
    let h = p.y-hip
    let seam: Float = women ? 0.119 : 0.112
    let tuck = ramp(h,seam+0.012,seam-0.026)
    let ease = ramp(h,seam,seam+0.10)
    let width: Float = women ? 0.144-0.014*ease : 0.178-0.009*ease
    let depth: Float = women ? 0.093-0.005*ease : 0.122-0.003*ease
    let lower = belt(p,width:width-0.016*tuck,depth:depth-0.014*tuck,
                     center:women ? -0.026 : -0.018,blend:ramp(h,0.267,seam+0.020)*ramp(abs(p.x),0.269,0.218))
    guard !women else { return lower }
    // A continuous, gently curved front replaces the paired protrusions
    // of the original rig. Fade to the neckline and armholes.
    let cut = MensCut(athlete)
    let flank = ramp(p.y,1.17,1.285)*ramp(p.y,1.485,1.37)*ramp(abs(p.x),0.305,0.195)
    let body = ramp(h,0.329,0.171)*ramp(abs(p.x),0.268,0.210)
    let widthScale = 1-(1-cut.width)*flank-(1-cut.waist)*body*(1-flank)
    let x = lower.x*widthScale
    let front = -cut.front + 1.22*x*x + 0.45*(p.y-1.373)*(p.y-1.373)
    let surfaceZ = lower.z-(lower.z+0.018)*((1-cut.waist)*body+0.09*flank*(1-body)*ramp(-p.z,0.0,0.08))
    let panel = CourtPoint3D(x,p.y,surfaceZ+(front-surfaceZ)*chestBlend(p)*0.94)
    // Blend the wide side inserts into a single ribcage profile.
    let ribs = ramp(h,0.113,0.177)*ramp(p.y,1.387,1.286)
    let side = ramp(abs(p.x),0.073,0.153)*ramp(abs(p.x),0.264,0.214)
    let opening = ramp(p.y,hip+0.165,1.366)
    let span = 0.172*cut.waist + (0.211*cut.width-0.172*cut.waist)*opening
    let ribDepth = 0.113*cut.waist + 0.004*opening
    return belt(panel,width:span,depth:ribDepth,center:-0.014,blend:0.87*ribs*side)
  }

  static func chestBlend(_ p: CourtPoint3D) -> Float {
    ramp(p.y,1.155,1.263)*ramp(p.y,1.483,1.397)*ramp(abs(p.x),0.226,0.161)*ramp(-p.z,0.026,0.099)
  }

  static func tourShorts(_ p: CourtPoint3D, hip: Float, athlete: AthleteModel) -> CourtPoint3D {
    let women = athlete.isWoman
    let h = p.y-hip
    if athlete == .tessa { return tessaShorts(p,hip:hip) }
    if women {
      let rise = ramp(h,0.119,0)
      let band = belt(p,width:0.149+0.036*rise,depth:0.098+0.017*rise,
                      center:-0.026,blend:ramp(h,-0.046,0.057))
      return hipVolume(band,hip:hip)
    }
    // Trim the outside of each leg without closing the inseam or
    // changing the stance. Keep the folded cuff and vent together.
    let outside = ramp(abs(p.x),0.065,0.205)
    let cuff = ramp(h,-0.088,-0.251)
    let leg = CourtPoint3D(p.x*(1-(0.094-0.029*cuff)*outside),p.y+0.022*cuff,
                           (p.z+0.030)*(0.866+0.055*cuff)-0.030)
    let rise = ramp(h,0.112,-0.062)
    let shorts = belt(leg,width:0.183+0.029*rise,depth:0.125+0.008*rise,
                center:-0.018,blend:ramp(h,-0.056,0.062))
    let band = ramp(h,-0.10,0.103)
    let inset = (1-MensCut(athlete).waist)*band
    var fitted = shorts-CourtPoint3D(shorts.x,0,shorts.z+0.018)*inset
    if athlete == .man || athlete == .luca {
      let taper = ramp(h,0.10,-0.055)*ramp(h,-0.236,-0.108)
      fitted.x *= 1-0.068*taper
      fitted = leanLeg(fitted,hip:hip,athlete:athlete)
    }
    // Keep enough cloth around a rotating thigh for the folded lip.
    let clearance = ramp(h,-0.157,-0.227)
    fitted.z += (fitted.z+0.032)*0.055*clearance
    return fitted
  }

  // Scale transverse width about the centerline, after the existing
  // thigh/cloth corrections. Release above the knee and below the waist.
  static func hipVolume(_ p: CourtPoint3D, hip: Float) -> CourtPoint3D {
    let h = p.y-hip
    let amount = ramp(h,-0.258,-0.065)*ramp(h,0.118,0.0)*ramp(abs(p.x),0.33,0.266)
    return [p.x*(1+0.15*amount),p.y,p.z]
  }

  // Continue the existing shirt panels across the top of the skort or
  // shorts. The UVs, side inserts and stitch line stay on the same cloth.
  static func womensShirt(_ p: CourtPoint3D, hip: Float, athlete: AthleteModel) -> CourtPoint3D {
    if athlete.usesAthleticSeparates {
      // Keep the shirt untucked, with the same smooth waist-to-rib curve as
      // Sara's dress. Leave the neckline, embroidery and armholes in place.
      let cut: Float = athlete == .tessa ? 0.093 : 0.081
      let drop = (cut-0.038)*ramp(p.y-hip-cut,0.136,0)
      let q = p-CourtPoint3D(0,drop,0)
      let section = shirtSection(q.y,hip:hip)
      return belt(q,width:section.width,depth:section.depth,center:section.center,blend:shirtPanel(q))
    }
    let top = tourTop(p,hip:hip,athlete:athlete)
    let h = p.y-hip
    guard h < 0.245 else { return top }
    let cut: Float = athlete == .tessa ? 0.093 : 0.081
    let rise = max(0,h-cut)
    let flare = ramp(rise,0.136,0)
    let a = atan2(-(top.z+0.026)*1.56,top.x)
    let ease = 0.0022*sin(9*a+rise*11)+0.0015*cos(5*a-rise*19)
    let width = 0.136+(0.047+ease)*flare
    let depth = 0.090+(0.032+ease)*flare
    let drop = cut-0.038+0.004*cos(a)+0.003*sin(3*a+0.45)
    let panel = CourtPoint3D(width*cos(a),p.y-drop*flare,-0.026-depth*sin(a))
    let fitted = top+(panel-top)*ramp(h,0.245,0.149)
    return gatheredTop(fitted,hip:hip)
  }

  private static func shirtPanel(_ p: CourtPoint3D) -> Float {
    ramp(p.y,1.37,1.24)*ramp(abs(p.x),0.224,0.184)
  }

  private static func shirtSection(_ y: Float, hip: Float) -> (width: Float, depth: Float, center: Float) {
    let body = SaraAthleticFit.section(y)
    let hem = ramp(y-hip,0.185,0.038)
    return (body.width*1.065+0.030*hem,body.depth*1.055+0.018*hem,body.center-0.006*hem)
  }

  // Use the tangent of the fitted section across both panels so the
  // imported crinkles do not survive as dark patches in the lighting.
  static func womensShirtNormal(at p: CourtPoint3D, original: CourtPoint3D, hip: Float) -> CourtPoint3D {
    let blend = shirtPanel(p)
    guard blend > 0 else { return original }
    let section = shirtSection(p.y,hip:hip)
    let u = p.x/section.width, v = (p.z-section.center)/section.depth
    guard u*u+v*v > 0.65 else { return original }
    let a = shirtSection(p.y-0.001,hip:hip), b = shirtSection(p.y+0.001,hip:hip)
    let x = u/section.width, z = v/section.depth
    let slope = x*u*(b.width-a.width)+z*(b.center-a.center+v*(b.depth-a.depth))
    let normal = simd_normalize(CourtPoint3D(x,-500*slope,z))
    guard simd_dot(original,normal) > 0 else { return original }
    return simd_normalize(original+(normal-original)*blend)
  }

  // These rigs already have shoulder joints 10–14% wider than Sara's.
  // Fit the skin and clothing around their original bones, preserving
  // the elbow, wrist, racket grip and the stroke solver's reach.
  struct AthleticSeparates {
    typealias Point = CourtPoint3D
    let shoulder, elbow, wrist, hip, knee, ankle: Point

    private func axis(_ p: Point, _ a: Point, _ b: Point) -> Point {
      let d = b-a
      return a+d*min(1,max(0,simd_dot(p-a,d)/max(1e-8,simd_length_squared(d))))
    }

    func arm(_ point: Point) -> Point {
      let x = abs(point.x)
      guard point.y > 1.035, point.y < 1.535, x > 0.125 else { return point }
      let p = Point(x,point.y,point.z)
      let upper = p-axis(p,shoulder,elbow), lower = p-axis(p,elbow,wrist)
      let radial = simd_length_squared(upper) < simd_length_squared(lower) ? upper : lower
      let coverage = ramp(x,0.125,0.194)*ramp(simd_length(radial),0.133,0.086)
      let trim = 0.134-0.065*ramp(p.y,1.20,1.32)+0.05*ramp(p.y,1.35,1.43)
      let q = p-radial*(coverage*trim*ramp(p.y,wrist.y-0.010,wrist.y+0.065))
      return [point.x < 0 ? -q.x : q.x,q.y,q.z]
    }

    func leg(_ point: Point) -> Point {
      let x = abs(point.x)
      guard point.y > 0.18, point.y < knee.y+0.295, x < 0.28 else { return point }
      let p = Point(x,point.y,point.z)
      let mid = p.y > knee.y ? axis(p,knee,hip) : axis(p,ankle,knee)
      // Align Sara's quad and calf landmarks to each knee.
      let delta = Point(0,0.5067-knee.y,0)
      let shaped = SaraAthleticFit.leg(p+delta)-delta
      let h = p.y-knee.y
      let blend = ramp(p.y,0.18,0.285)*ramp(h,0.194,0.103)
      let bulk = blend*(-0.050+0.192*ramp(h,-0.13,-0.02))
      let joint = ramp(h,-0.10,0)*ramp(h,0.125,0)
      var q = p+(shaped-p)*blend+Point(p.x-mid.x,0,p.z-mid.z)*bulk
      q.x += (p.x-mid.x)*0.041*joint
      return upperThigh([point.x < 0 ? -q.x : q.x,point.y,q.z],skort:false)
    }

    // The hems sit 16–20 cm above the knee. The original inner edge
    // turns back toward the outside before it gets there. Add most of
    // the width on the inside and release it only under the liner.
    private func upperThigh(_ p: Point, skort: Bool) -> Point {
      let h = p.y-knee.y
      guard h > 0.096, h < 0.295 else { return p }
      let release = ramp(h,0.295,0.230)
      // The shorts follow each thigh. The skirt spans both legs and
      // needs only the outer clearance, with no pull at the centre seam.
      let x = abs(p.x)
      let side = skort ? x*0.024 : (x-0.179)*0.130*ramp(x,0,0.040)
      let width = side*ramp(h,0.096,0.231)
      let depth = (p.z+0.040)*0.086*ramp(h,0.130,0.223)
      return p+Point(p.x < 0 ? -width : width,0,depth)*release
    }

    func hem(_ p: Point, skort: Bool) -> Point {
      let room = ramp(p.y,0.935,0.748)
      let cloth = p+Point(p.x*0.048,0,(p.z+0.03)*0.068)*room
      return upperThigh(cloth,skort:skort)
    }
  }

  // Sara's short sleeves are sewn directly to the chest. Keep more
  // upper arm influence for the overhead reach on court.
  // Channels are chest, clavicle, deltoid and upper arm on the same side.
  // A zero vector marks points outside this part of the skeleton.
  static func saraSleeveWeights(_ points: [CourtPoint3D], triangles: [UInt32],
                                original: [SIMD4<Float>], onCourt: Bool) -> [SIMD4<Float>] {
    guard points.count == original.count, triangles.count.isMultiple(of:3) else { return original }
    var weights = original
    var blend = [Float](repeating:0,count:points.count)
    var active = [Int]()
    // UV cuts may duplicate a sewn vertex. Share its neighbors so the
    // two copies cannot separate when the shoulder turns forward.
    var sewn = [CourtPoint3D:Int]()
    var copies = [(Int,Int)]()
    var index = Array(points.indices)
    for (i,p) in points.enumerated() where original[i] != .zero {
      let x = abs(p.x)
      guard x > 0.060, x < 0.256, p.y > 1.25, p.y < 1.50 else { continue }
      if let first = sewn[p] {
        index[i] = first
        copies.append((i,first))
        continue
      }
      sewn[p] = i
      // Leave the slanted cuff on the arm. Across the lower armhole
      // give part of the arm's pull back to the ribs, retaining rotation.
      let cuff = ramp(x-1.44*max(0,p.y-1.336),0.203,0.177)
      let side = ramp(x,0.070,0.108)*ramp(x-0.48*max(0,p.y-1.350),0.193,0.103)
      let share = (onCourt ? 0.42 : 0.72)*side*ramp(p.y,1.475,1.365)*ramp(p.y,1.26,1.29)*cuff
      let w = original[i]
      weights[i] = w+SIMD4(w.z+w.w,0,-w.z,-w.w)*share
      blend[i] = 0.86*ramp(p.y,1.29,1.34)*ramp(p.y,1.50,1.45)
        * ramp(x,0.067,0.12)*ramp(x,0.256,0.205)*cuff
      if blend[i] > 0 { active.append(i) }
    }
    guard triangles.allSatisfy({ Int($0) < points.count }) else { return original }
    var neighbors = [[(Int,Float)]](repeating:[],count:points.count)
    func connect(_ a: Int, _ b: Int) {
      guard blend[a] > 0, original[b] != .zero, a != b else { return }
      let d = points[a]-points[b]
      let distance = sqrt(d.x*d.x+d.y*d.y+d.z*d.z)
      neighbors[a].append((b,1/max(0.003,distance)))
    }
    for i in stride(from:0,to:triangles.count,by:3) {
      let a = index[Int(triangles[i])], b = index[Int(triangles[i+1])], c = index[Int(triangles[i+2])]
      connect(a,b); connect(b,a)
      connect(b,c); connect(c,b)
      connect(c,a); connect(a,c)
    }
    // Diffuse over the sewn surface only. Nearby cloth on opposite
    // sides of a fold must remain independently movable.
    var next = weights
    for _ in 0..<16 {
      for i in active {
        var sum = SIMD4<Float>.zero, total: Float = 0
        for (j,w) in neighbors[i] { sum += weights[j]*w; total += w }
        if total > 0 { next[i] = weights[i]+(sum/total-weights[i])*blend[i] }
      }
      swap(&weights,&next)
    }
    for (i,first) in copies { weights[i] = weights[first] }
    return weights
  }

  // Give the fabric a little room over the ribs and a soft diagonal fold
  // near each underarm. Use the same displacement on the trim and cloth.
  static func saraLobbyDrape(_ p: CourtPoint3D) -> CourtPoint3D {
    let x = abs(p.x)
    let panel = ramp(p.y,1.205,1.294)*ramp(p.y,1.456,1.348)*ramp(x,0.198,0.142)
    var fitted = p
    if panel > 0 {
      let side = ramp(x,0.045,0.140)
      let fold = sin(66*(p.y-1.29-0.36*x))*side
      let ease = panel*(0.0045+0.0018*fold)
      fitted += CourtPoint3D(p.x/0.16,0,(p.z+0.024)/0.125)*ease
    }
    // Give the bent upper arm room inside the sleeve. Expand around
    // its own bind axis and stop before the piping at the cuff.
    let width = abs(fitted.x)
    let cuff = ramp(width-1.44*(p.y-1.336),0.202,0.167)
    let roll = cuff*ramp(width,0.151,0.192)*ramp(width,0.256,0.214)*ramp(p.y,1.45,1.39)
    guard roll > 0 else { return fitted }
    let sign: Float = p.x < 0 ? -1 : 1
    let axis = CourtPoint3D(sign*0.66,-0.75,0)
    let offset = fitted-CourtPoint3D(sign*0.166,1.43,-0.023)
    let along = (offset*axis).sum()/(axis*axis).sum()
    return fitted+(offset-axis*along)*(0.14*roll)
  }

  // Sara's one-piece dress has several overlapping rows at the waist.
  // Keep their heights and skinning while continuing the same tapered
  // profile from the bodice into the pleats.
  static func dressWaist(_ p: CourtPoint3D, hip: Float) -> CourtPoint3D {
    let h = p.y-hip
    guard h > -0.04, h < 0.18, abs(p.x) < 0.23 else { return p }
    let radial = p.z+0.021
    let outer = ramp(sqrt(p.x*p.x+2*radial*radial),0.114,0.141)
    let blend = ramp(h,-0.04,0.024)*ramp(h,0.18,0.115)*ramp(abs(p.x),0.23,0.19)
    let drop = ramp(h,0.161,-0.052)
    return belt(p,width:0.136+0.051*drop,depth:0.096+0.027*drop,
                center:-0.021,blend:blend*outer)
  }

  // Let a little slack collect above the waist.
  // Use bind-space coordinates so the side inserts follow the same fold.
  static func gatheredTop(_ p: CourtPoint3D, hip: Float) -> CourtPoint3D {
    let h = p.y-hip
    let gather = ramp(h,0.119,0.146)*ramp(h,0.285,0.153)*ramp(abs(p.x),0.20,0.15)
    guard gather > 0 else { return p }
    let a = atan2(-p.z-0.026,p.x)
    let crease = sin(87*h+1.5*sin(3*a)+0.6*cos(5*a))
    let slack = 0.0035+0.0023*crease+0.0013*cos(10*a+8*h)
    return p+CourtPoint3D(cos(a),0,-sin(a))*(gather*slack)
  }

  // Hold the yoke flat and release the folds gradually below it. The
  // skirt and its animation guides must use the same profile. Leave the
  // liner, socks and shoes in Sara's shared mesh at their authored depth.
  static func skirtDrape(_ p: CourtPoint3D, hip: Float, dress: Bool) -> CourtPoint3D {
    let h = p.y-hip
    let band = ramp(h,0.119,0.076)*ramp(h,-0.275,-0.229)
    guard band > 0 else { return p }
    let center: Float = dress ? -0.021 : -0.026
    let radial = p.z-center
    let radius = sqrt(p.x*p.x+2*radial*radial)
    let outer = dress ? ramp(radius,0.118,0.175) : 1
    let drop = max(0,min(1,(0.10-h)/0.32))
    let width = 0.149+0.076*drop+0.008*sin(.pi*drop)
    let depth = 0.098+0.054*drop
    let smooth = belt(p,width:width,depth:depth,center:center,blend:band*outer*(dress ? 0.78 : 0.88))
    let a = atan2(-radial,p.x)
    let release = ramp(h,0.03,-0.19)*outer*band
    let phase = 12*a+0.34*sin(3*a)+0.56*h
    let pleat = 0.0055*cos(phase)+0.0015*sin(2*phase)
    let tail = 0.003*sin(3*a+0.5)-0.005*max(0,-sin(a))
    let lip = ramp(h,-0.191,-0.214)
    let offset = release*(pleat+0.002*lip)
    return smooth+[cos(a)*offset,release*tail*lip,-sin(a)*offset]
  }

  static func skortWaist(_ p: CourtPoint3D, hip: Float, athlete: AthleteModel) -> CourtPoint3D {
    // Top course heights measured above thighR in the shipped USDZs.
    let edge: Float
    switch athlete {
    case .sylvie: edge = 0.085
    case .mara: edge = 0.086
    case .faye: edge = 0.092
    case .lina: edge = 0.095
    case .bea: edge = 0.097
    case .woman: edge = 0.122
    case .zuri: edge = 0.117
    case .tessa: edge = 0.119
    default: edge = 0.118
    }
    let h = p.y-hip
    let raised = p + CourtPoint3D(0,(0.119-edge)*ramp(h,0,edge),0)
    let rise = ramp(raised.y-hip,0.119,0)
    return belt(raised,width:0.149+0.032*rise,depth:0.098+0.013*rise,
                center:-0.026,blend:ramp(h,-0.012,0.067))
  }

  static func womensHip(_ p: CourtPoint3D, hip: Float) -> CourtPoint3D {
    let h = p.y-hip
    let band = ramp(h,-0.126,0.018)*ramp(h,0.146,0.069)
    guard band > 0 else { return p }
    return [p.x*(1+0.046*band),p.y,(p.z+0.024)*(1+0.034*band)-0.024]
  }
}

/// Rounded patella and paired calf bellies around each rig's own shin axis.
/// The tendon tapers back into the original sock line. All units are metres.
struct CourtLowerLeg {
  let knee, ankle: CourtPoint3D
  let forward: Float

  func fitted(_ p: CourtPoint3D) -> CourtPoint3D {
    let length = knee.y-ankle.y
    guard length > 0.2 else { return p }
    let t = (knee.y-p.y)/length
    guard t > -0.20, t < 0.73 else { return p }
    let axis = knee+(ankle-knee)*max(0,t)
    let dx = p.x-axis.x, z = forward*(p.z-axis.z)
    guard abs(dx) < 0.12, abs(z) < 0.15 else { return p }
    func bell(_ x: Float, _ width: Float) -> Float {
      let k = max(0,1-x*x/(width*width))
      return k*k
    }
    let cap = bell(t+0.002,0.158)*bell(dx,0.054)*bell(z-0.065,0.063)
    let outer = dx*(p.x < 0 ? -1 : 1)
    let calf = bell(t-0.32+0.03*min(1,max(-1,outer/0.044)),0.247)
    let tendon = bell(t-0.60,0.13)
    let side = bell(z+0.018,0.108)*bell(dx,0.117)
    let back = bell(z+0.062,0.086)*bell(dx,0.095)
    let shin = bell(t-0.33,0.31)*bell(dx,0.035)*bell(z-0.052,0.049)
    let lateral = dx*side*(0.107*calf-0.095*tendon-0.044*bell(t-0.095,0.09))
    let depth = 0.0058*cap-0.006*back*calf+0.002*shin+0.002*back*tendon
    return p+[lateral,0,forward*depth]
  }
}

/// CourtSara's measurements are in bind metres, before height scaling.
/// Fit the visible dress panels and the skin to the same landmarks.
enum SaraAthleticFit {
  typealias Point = CourtPoint3D

  private static func ramp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
    let t = min(1,max(0,(x-lo)/(hi-lo)))
    return t*t*(3-2*t)
  }

  private static func bell(_ x: Float, _ center: Float, _ width: Float) -> Float {
    let u = (x-center)/width
    let f = max(0,1-u*u)
    return f*f
  }

  // Sara's bodice is the visible torso. Several rows in the original
  // pattern flare in opposite directions. Ease those rows toward one
  // continuous section from the waistband to the lower ribs.
  private static func panel(_ p: Point) -> Float {
    ramp(p.y,1.012,1.058)*(1-ramp(p.y,1.215,1.303))*(1-ramp(abs(p.x),0.161,0.189))
  }

  fileprivate static func section(_ y: Float) -> (width: Float, depth: Float, center: Float) {
    // The obliques slope out to the ribs above the natural waist. Keep
    // the abdomen slightly forward as the back curves into the waistband.
    let hip = 1-ramp(y,1.009,1.137)
    let ribs = ramp(y,1.122,1.296)
    let chest = ramp(y,1.154,1.324)
    return (0.143+0.003*hip+0.014*ribs,0.099+0.002*hip+0.015*chest,
            -0.016-0.004*hip-0.016*chest)
  }

  static func upperBody(_ p: Point) -> Point {
    guard p.y > 1.014, p.y < 1.515, abs(p.x) < 0.385 else { return p }
    var q = p
    let amount = panel(p)
    if amount > 0 {
      let (width,depth,center) = section(p.y)
      let z = p.z-center
      let r = simd_length(SIMD2(p.x/width,z/depth))
      // The inner tuck must stay inside the skirt. Keep a little ease at
      // the side seams without pressing a horizontal ridge into the front.
      if r > 0.50 {
        let side = ramp(abs(p.x),0.064,0.138)
        // A single shallow diagonal pull near either seam leaves the
        // front panel smooth, including on the narrower imported rows.
        let ease = 0.006*side*bell(p.y,1.058+0.24*(0.14-abs(p.x)),0.036)
        let blend = 0.966*amount*ramp(r,0.50,0.72)
        q += Point(p.x,0,z)*(((1+ease)/r-1)*blend)
      }
    }
    return shoulder(q,side:p.x < 0 ? -1 : 1)
  }

  // Imported fold normals can survive even after the cloth has been
  // flattened. Follow the local section and its slope across the waist.
  static func shirtNormal(at p: Point, original: Point) -> Point {
    // Overlapping waist rows are double-sided. Use the outward normal
    // of the same belt for both layers so the tucked edge casts no stripe.
    if (0.982...1.049).contains(p.y), abs(p.x) < 0.17 {
      let radial = Point(p.x,0,2*(p.z+0.021))
      if simd_length_squared(radial) > 0.013 {
        let outward = simd_normalize(simd_normalize(radial)+Point(0,0.16,0))
        let amount = ramp(p.y,0.982,0.998)*(1-ramp(p.y,1.029,1.049))
        let base = simd_dot(original,outward) < 0 ? -original : original
        return simd_normalize(base+(outward-base)*amount)
      }
    }
    let amount = panel(p)
    guard amount > 0 else { return original }
    let (w,d,c) = section(p.y)
    let u = p.x/w, v = (p.z-c)/d
    guard u*u+v*v > 0.65 else { return original }
    let a = section(p.y-0.001), b = section(p.y+0.001)
    let dx = u*(b.width-a.width)*500
    let dz = ((b.center-a.center)+v*(b.depth-a.depth))*500
    let slope = u/w*dx+v/d*dz
    let outward = simd_normalize(Point(u/w,-slope,v/d))
    guard simd_dot(original,outward) > 0.20 else { return original }
    return simd_normalize(original+(outward-original)*(amount*0.93))
  }

  private static func shoulder(_ p: Point, side: Float) -> Point {
    let x = abs(p.x)
    guard x > 0.113, p.y > 1.181 else { return p }
    let socket = Point(0.1657*side,1.4306,-0.0227)
    let axis = simd_normalize(Point(0.1869*side,-0.2105,-0.0052))
    let along = simd_dot(p-socket,axis)
    let radial = p-socket-axis*max(0,along)
    let arm = ramp(x,0.132,0.195)*(1-ramp(simd_length(radial),0.068,0.105))
    let cap = bell(along,0.047,0.116)
    let muscle = bell(along,0.169,0.094)
    let taper = bell(along,0.249,0.045)
    let round = 0.054*cap+0.082*muscle-0.024*taper
    let front = bell(p.z,-0.061,0.045)
    return p+(radial*round+Point(0,0,-0.0022*front*muscle))*arm
  }

  static func leg(_ p: Point) -> Point {
    guard p.y > 0.167, p.y < 0.758, abs(p.x) < 0.28 else { return p }
    let side: Float = p.x < 0 ? -1 : 1
    let h = p.y-0.5067
    let axisX = 0.1502-0.076*h
    let axisZ = -0.0538+(h > 0 ? 0.084*h : -0.048*h)
    let x = abs(p.x)-axisX, z = p.z-axisZ
    // The lateral quad peaks higher than the teardrop on the inside.
    // Both taper to zero under the liner. Retain the moving knee cap.
    let outer = ramp(x,-0.038,0.043)
    let quad = bell(h,0.112+0.032*outer,0.106)
    let inner = (1-outer)*bell(h,0.066,0.056)
    let knee = bell(h,0,0.048)
    let calf = bell(h,-0.128-0.024*outer,0.112)
    let ankle = bell(h,-0.267,0.072)
    let width = 0.105*quad+0.048*inner-0.033*knee+0.044*calf-0.037*ankle
    let depth = -0.005*quad*bell(z,-0.062,0.070)+0.0035*calf*bell(z,0.060,0.070)
    return p+[side*x*width,0,depth]
  }

  // CourtSara has two loose skin strips above each old fabric cuff.
  // Discard only islands fully inside those bounds. Keep every vertex
  // connected to the continuous arm, even when indices are reordered.
  static func wristIslands(points: [Point], triangles: [UInt32]) -> Set<UInt32> {
    var candidates = Set<UInt32>()
    for (i,p) in points.enumerated() where (0.395...0.469).contains(abs(p.x))
      && (1.09...1.13).contains(p.y) && (-0.14 ... -0.085).contains(p.z) {
      candidates.insert(UInt32(i))
    }
    guard !candidates.isEmpty else { return [] }
    var neighbors = [UInt32:[UInt32]]()
    for i in stride(from:0,to:triangles.count,by:3) {
      let a = triangles[i], b = triangles[i+1], c = triangles[i+2]
      if candidates.contains(a) { neighbors[a,default:[]] += [b,c] }
      if candidates.contains(b) { neighbors[b,default:[]] += [a,c] }
      if candidates.contains(c) { neighbors[c,default:[]] += [a,b] }
    }
    var keep = neighbors.keys.filter { v in neighbors[v]!.contains { !candidates.contains($0) } }
    while let v = keep.popLast() {
      if candidates.remove(v) != nil { keep += neighbors[v] ?? [] }
    }
    return candidates
  }

  struct Forearm {
    let wrist, axis: Point
    init(elbow: Point, wrist: Point) {
      self.wrist = wrist
      axis = simd_normalize(elbow-wrist)
    }

    // Classify across the forearm, not the model's horizontal axis.
    // Even the adducted thumb and little finger get the full palm tint.
    func handCoverage(at p: Point) -> Float {
      1-ramp(simd_dot(p-wrist,axis),0.018,0.085)
    }

    func fitted(_ p: Point) -> Point {
      let along = simd_dot(p-wrist,axis)
      guard along > -0.054, along < 0.235 else { return p }
      let radial = p-wrist-axis*along
      let radius = simd_length(radial)
      guard radius > 0.0001, radius < 0.063 else { return p }
      // The thin diameter of the stock wrist is only 34 mm. Round that
      // axis more than the broad one, fading into the heel of the palm.
      let edge = 1-ramp(radius,0.038,0.057)
      let wristWeight = ramp(along,-0.054,-0.009)*(1-ramp(along,0.043,0.103))
      let target = 0.026+0.0024*ramp(along,0.012,0.082)
      let pad = (0.0029+0.65*max(0,target-radius))*wristWeight*edge
      // Broaden the heel into the palm, fading out before the knuckles.
      // No longitudinal scale, so the grip and fingertips stay registered.
      let heel = 0.034*bell(along,-0.026,0.028)*edge
      let muscle = 0.065*bell(along,0.149,0.086)*(1-ramp(radius,0.042,0.063))
      return p+radial*(muscle+heel+pad/radius)
    }

    // The twist bone is halfway up the forearm but also carries the
    // wrist and cuff. Let it follow more of the palm roll so blending
    // the two rotations does not flatten the racket wrist.
    static func rollFraction(_ fraction: Float) -> Float {
      fraction+0.88*fraction*(1-fraction)
    }

    // Keep the short wrist section and cuff on the same roll axis.
    // A direct hand/elbow blend pinches the wrist during pronation.
    func twistShare(at p: Point) -> Float {
      let h = simd_dot(p-wrist,axis)
      return ramp(h,-0.029,0.007)*(1-ramp(h,0.064,0.127))
    }

    // One rigid, slightly tapered ring on the forearm twist joint.
    // The outer rows roll back onto the skin at both ends of the band.
    func cuff(_ p: Point) -> Point {
      let axial = simd_dot(p-wrist,axis)
      let t = min(1,max(0,(axial-0.044)/0.041))
      let outward = p-wrist-axis*axial
      guard simd_length_squared(outward) > 0.000001 else { return p }
      let lip = bell(t,0,0.28)+bell(t,1,0.28)
      let radius = 0.0317+0.0025*t-0.0157*lip
      return wrist+axis*(0.032+0.044*ramp(t,0.14,0.86))+simd_normalize(outward)*radius
    }
  }

  /// Segment positions are accumulated from the local digit hierarchy.
  /// Taper pads about their own bones without shifting a joint or fingertip.
  struct Digit {
    let base, bone: Point
    let number, segment: Int

    func offset(_ p: Point) -> Point {
      let t = min(1,max(0,simd_dot(p-base,bone)/max(0.000001,simd_length_squared(bone))))
      let radial = p-base-bone*t
      let tip = segment == 3 ? ramp(t,0.12,1) : 0
      let joint = bell(t,0,0.46)
      let pad: Float = number == 1 ? 0.030 : 0.014
      let amount = (pad+0.039*joint-0.115*tip)*(1-ramp(simd_length(radial),0.012,0.021))
      return radial*amount
    }
  }

  static func digits(joints: [String], translations: [Point]) -> [Int:Digit] {
    guard joints.count == translations.count else { return [:] }
    var result = [Int:Digit]()
    for side in ["L","R"] {
      guard let wrist = joints.firstIndex(of:"hand"+side) else { continue }
      for number in 1...5 {
        let chain = (1...3).compactMap { joints.firstIndex(of:"digit\(number)\($0)"+side) }
        guard chain.count == 3 else { continue }
        var base = translations[wrist]
        for (k,index) in chain.enumerated() {
          base += translations[index]
          result[index] = Digit(base:base,bone:translations[chain[min(2,k+1)]],number:number,segment:k+1)
        }
      }
    }
    return result
  }

  // Finger centres must clear the handle along the entire bone, including
  // the middle of the chord. Keep the measured lengths and axial spacing.
  static func gripRadius(from: Float, chordSquared: Float, digit: Int, segment: Int,
                         handleRadius: Float = 0.0175) -> Float {
    // In CourtSara the digit anchors run along the back of each finger.
    // Include the distance from that line to the centre of the pad.
    let inset: Float = [0.006,0.007,0.0075,0.0055][digit-2]
    let pad: Float = inset+[0.007,0.0065,0.0055][segment-1]-(digit == 5 ? 0.0009 : 0)
    let clearance = handleRadius+pad
    let tangent = sqrt(max(0,from*from-clearance*clearance))
    let reach = max(0,sqrt(max(0,chordSquared))-tangent)
    let first = handleRadius+0.0105+inset
    return max(segment == 1 ? first : clearance,sqrt(clearance*clearance+reach*reach))
  }

  enum Microphone {
    // Metres along the shaft from the palm landmark. Keep the bottom band
    // clear of the little finger, even when the mic is lowered.
    static let radius: Float = 0.0145
    static let extensionBelowGrip: Float = 0.019
    static let thumb: [Point] = [[0.019,0.036,0.015],[0.033,0.012,-0.007],[0.026,-0.019,-0.002]]

    static func slide(digit: Int, segment: Int, height: Float) -> Float {
      // Guide the knuckles into parallel rows. Settle the pads against the
      // handle before curling the last phalanx around the far side.
      let row: Float = 0.005-0.0195*Float(digit-2)
      return (row-height)*(segment == 1 ? 0.65 : 1)
    }
  }

  static let thumbGrip: [Point] = [[0.019,0.036,0.015],[0.0366,0.013,-0.006],[0.0296,-0.019,-0.001]]
}

/// Raúl's close-up cut, in metres on the +Z-facing import. Fit the mesh
/// once, leaving match geometry and the shared skeleton untouched.
enum RaulPortraitFit {
  typealias Point = CourtPoint3D

  private static func ramp(_ value: Float, _ a: Float, _ b: Float) -> Float {
    let t = min(1,max(0,(value-a)/(b-a)))
    return t*t*(3-2*t)
  }

  static let headDrop: Float = 0.012
  static let shoulderSpread: Float = -0.001

  static func neck(_ p: Point, blendSides: Bool = true) -> Point {
    let band = ramp(p.y,1.502,1.562)
    let join = ramp(p.y,1.554,1.635)
    let nape = ramp(-p.z,-0.012,0.043)
    // The upper rings already follow the head. Continue the nape into
    // the occiput while keeping the throat tucked behind the chin.
    let tuck = ramp(p.y,1.606,1.655)
    // Taper toward the hinge over the full length of the neck. The old
    // top flare projected beyond the jaw immediately below the ear.
    let side = band*(0.065+0.050*join-0.12*tuck)
    let back = nape*band*(0.006+0.017*join-0.028*tuck)
    return napeSurface(p+[p.x*side,0,-back],skull:false,blendSides:blendSides)
  }

  // The two meshes meet behind the ear. Match depth and tangent over
  // their overlap, then turn the last neck rings inside the skull.
  private static func napeWeight(_ p: Point) -> Float {
    let back = ramp(-p.z,-0.009,0.016)*(1-ramp(abs(p.x),0.036,0.061))
    return back*ramp(p.y,1.586,1.615)*(1-ramp(p.y,1.653,1.676))
  }

  // Around the ear the surface turns from the back of the skull to
  // the side of the jaw. Fit the lateral radius there, not the depth.
  // Both shells are carried by the head joint throughout this strip.
  private static func jawJoin(_ p: Point) -> (weight: Float, height: Float, radius: Float, normal: Point)? {
    let x = abs(p.x)
    guard x > 0.023, x < 0.074, p.z > -0.030, p.z < 0.070,
          p.y > 1.565, p.y < 1.671 else { return nil }
    let t = min(1,max(0,p.z/0.061))
    let rise = p.y-1.641+0.036*t*t*(3-2*t)
    let band = ramp(rise,-0.040,-0.010)*(1-ramp(rise,0.009,0.030))
    let side = ramp(x,0.032,0.045)*(1-ramp(x,0.065,0.074))
    let w = side*band*ramp(p.z,-0.030,-0.010)*(1-ramp(p.z,0.048,0.070))
    guard w > 0 else { return nil }
    let z = p.z-0.016
    let radius = 0.059-10*z*z+rise*(0.19+7*rise)
    // Derivatives of the same curve keep lighting continuous on both
    // sides even where the imported vertex rows don't line up.
    let dy = 0.19+14*rise
    let dz = -20*z+dy*(0.036/0.061)*6*t*(1-t)
    let n = simd_normalize(Point(copysign(1,p.x),-dy,-dz))
    return (w,rise,radius,n)
  }

  static func napeSurface(_ p: Point, skull: Bool, blendSides: Bool = true) -> Point {
    guard p.y > 1.565, p.y < 1.676 else { return p }
    let side = blendSides ? jawJoin(p) : nil
    // Hand off from depth to width in bind space, so changing the
    // depth of one shell cannot shift the other's side contour.
    let w = napeWeight(p)*(1-(side?.weight ?? 0))
    let y = p.y-1.627
    let contour = -0.034-10*y*y+8.2*p.x*p.x
    let inset = skull ? 0.007*(1-ramp(p.y,1.619,1.637)) : 0.010*ramp(p.y,1.634,1.653)
    var q = p+Point(0,0,w*(contour+inset-p.z))
    if let join = side {
      // Tuck the hidden ends in opposite directions. A narrow crossover
      // avoids coincident faces while the two visible surfaces meet.
      let bias = join.height*(skull ? 0.06 : -0.06)
      q.x += join.weight*(copysign(join.radius+bias,q.x)-q.x)
    }
    return q
  }

  static func napeNormal(_ p: Point, _ normal: Point, blendSides: Bool = true) -> Point {
    guard p.y > 1.565, p.y < 1.676 else { return normal }
    let w = napeWeight(p)
    let tangent = simd_normalize(Point(16.4*p.x,-20*(p.y-1.627),-1))
    var surface = w > 0 ? simd_normalize(normal+(tangent-normal)*w) : normal
    if blendSides, let join = jawJoin(p) {
      surface = simd_normalize(surface+(join.normal-surface)*join.weight)
    }
    // Continue the tangent round the front of the throat. The original
    // neck rings are sparse here and otherwise catch light individually.
    let throat = ramp(p.y,1.565,1.588)*(1-ramp(p.y,1.606,1.630))
      * ramp(p.z,0.015,0.048)*(1-ramp(p.z,0.073,0.093))*(1-ramp(abs(p.x),0.033,0.060))
    if throat > 0 {
      let slope = ramp(p.y,1.577,1.609)
      let radial = simd_normalize(Point(p.x,-0.009-0.053*slope,p.z-0.012))
      surface = simd_normalize(surface+(radial-surface)*throat)
    }
    return surface
  }

  static func thigh(_ p: Point) -> Point {
    let quad = ramp(p.y,0.520,0.665)*(1-ramp(p.y,0.757,0.865))
    guard quad > 0 else { return p }
    let h = (p.y-0.52)/0.41
    let center = p.x < 0 ? -0.139+0.0303*h : 0.152-0.0787*h
    let dx = p.x-center
    let lateral = p.x < 0 ? -dx : dx
    let front = ramp(p.z,0.010,0.075)
    // Outside sweep runs high. The medial head sits lower, just above
    // the patella. Fade both reliefs before the cloth covers the leg.
    let sweep = ramp(p.y,0.538,0.625)*(1-ramp(p.y,0.695,0.753))
    let medial = ramp(p.y,0.524,0.569)*(1-ramp(p.y,0.584,0.678))
    let outside = ramp(lateral,-0.026,0.033)
    let width = quad*(0.064+0.139*outside)+0.074*sweep+0.100*medial*(1-outside)
    let inner = 1-ramp(abs(lateral+0.036),0.005,0.037)
    let outer = 1-ramp(abs(lateral-0.052),0.003,0.050)
    let ridge = 1-ramp(abs(lateral-0.009+0.08*(p.y-0.614)),0,0.039)
    let relief = 0.007*inner*medial + sweep*(0.005*outer+0.006*ridge)
    let depth = (p.z-0.013*(1-h))*(0.104+0.061*front)*quad
    return p+[dx*width,0,depth+front*relief]
  }

  static func isShorts(_ p: Point) -> Bool {
    abs(p.x) < 0.27 && (0.70...1.10).contains(p.y)
  }

  static func shorts(_ p: Point) -> Point {
    guard isShorts(p) else { return p }
    let opening = 1-ramp(p.y,0.755,0.937)
    let outside = ramp(abs(p.x+0.011),0.035,0.153)
    let side: Float = p.x < -0.011 ? -1 : 1
    let crease = p.y-0.858-0.52*abs(p.x+0.011)
    let tension = exp(-360*crease*crease)*ramp(p.z,0.045,0.097)
    let hem = 1-ramp(p.y,0.748,0.767)
    let x = side*outside*(0.016*opening+0.002*hem)
    let z = p.z*(0.148*opening+0.018*hem)+0.0028*tension*sin(79*crease)
    return p+[x,(0.014+0.006*outside)*opening,z]
  }

  static func shortsNormal(_ p: Point, _ n: Point) -> Point {
    guard isShorts(p), abs(n.z) > 0.64 else { return n }
    // Quiet the dimples in the imported front panels without softening
    // the pressed hem, the inseam or the silhouette.
    let panel = ramp(abs(n.z),0.64,0.96)*ramp(abs(p.x),0.008,0.042)
    let field = ramp(p.y,0.751,0.789)*(1-ramp(p.y,0.961,1.02))
    let axis = Point(n.x*0.82,n.y*0.21,n.z)
    return simd_normalize(n+(axis-n)*(panel*field))
  }

  static func arm(_ p: Point) -> Point {
    let bulk = ramp(p.y,1.111,1.24)*(1-ramp(p.y,1.348,1.438))
    let axis = (p.x < 0 ? Float(-1) : 1)*(0.2545-0.295*(p.y-1.25))
    return p+Point(p.x-axis,0,p.z-0.004)*(0.008*bulk)
  }

  static func top(_ p: Point) -> Point {
    let x = abs(p.x)
    let y = p.y
    let shoulder = ramp(y,1.326,1.49)*ramp(x,0.065,0.19)
    let taper = ramp(y,1.093,1.369)*(1-ramp(x,0.178,0.242))
    let chest = ramp(y,1.20,1.37)*(1-ramp(y,1.422,1.53))*(1-ramp(x,0.145,0.198))
    let seam = ramp(x,0.085,0.158)*(1-ramp(x,0.16,0.202))
    let pull = 0.0025*seam*exp(-160*(y-1.166)*(y-1.166))*sin((y-0.42*x)*61)
    // Give the chest and shoulder caps room. Keep the front smooth and
    // concentrate the small amount of fabric tension at the side seams.
    // Keep the waist and collar fixed. Take depth off the rib cage and
    // round down the deltoids without scaling the entire sleeve inward.
    let sleeve = ramp(x,0.192,0.241)*ramp(y,1.245,1.346)
    let dx = -p.x*(0.015*taper+0.025*shoulder)-0.058*(p.x-copysign(0.205,p.x))*sleeve
    let dy = -0.003*shoulder+0.006*ramp(y,1.455,1.527)*(1-ramp(x,0.082,0.188))
    let panel = ramp(y,1.04,1.095)*(1-ramp(y,1.258,1.345))*(1-ramp(x,0.108,0.165))
    let curve = 0.108+0.023*ramp(y,1.12,1.32)-1.04*x*x
    let smooth = (curve-p.z)*panel*ramp(p.z,0.038,0.088)*0.86
    let collar = ramp(y,1.475,1.501)*(1-ramp(x,0.022,0.063))*ramp(p.z,0.04,0.07)
    let depth = -p.z*(0.053*chest+0.055*sleeve)+smooth+0.002*collar
    return p+[dx,dy,depth+pull*ramp(p.z,0.015,0.082)]
  }
}

extension RaulPortraitFit {
  /// Shape the front of the original jersey and its binding together.
  /// The neck insert is already underneath. Follow the slope of the
  /// sternum as the centre drops to keep the cloth above that insert.
  static func poloOpening(_ p: Point) -> Point {
    guard abs(p.x) < 0.043, p.y > 1.43, p.z > 0.040 else { return p }
    let notch = max(0,1-abs(p.x)/0.043)
    let front = ramp(p.z,0.040,0.065)
    let dip = notch*front*ramp(p.y,1.430,1.512)
    let depth = 0.006+0.016*ramp(p.y,1.482,1.510)
    return p+[0,-0.022*dip,depth*dip]
  }

  /// A raised neckband rolls out into two pointed leaves. All three
  /// curves run from the open placket to the centre of the nape.
  struct Collar {
    var points = [Point]()
    var normals = [Point]()
    var uv = [SIMD2<Float>]()
    var indices = [UInt32]()

    init() {
      let seam: [Point] = [
        [0.016,1.494,0.095], [0.041,1.510,0.077], [0.073,1.525,0.040],
        [0.091,1.537,0.005], [0.075,1.534,-0.046], [0.041,1.533,-0.070], [0,1.533,-0.079]
      ]
      let fold: [Point] = [
        [0.018,1.515,0.099], [0.043,1.538,0.071], [0.067,1.563,0.041],
        [0.078,1.577,0.006], [0.065,1.581,-0.043], [0.035,1.582,-0.062], [0,1.582,-0.068]
      ]
      let edge: [Point] = [
        [0.086,1.498,0.107], [0.096,1.518,0.093], [0.105,1.533,0.066],
        [0.110,1.536,0.005], [0.093,1.535,-0.069], [0.050,1.530,-0.092], [0,1.528,-0.097]
      ]
      let steps = 4
      let stand = 2
      let width = stand+steps+1
      for sign: Float in [-1,1] {
        for row in 0...(fold.count-1)*steps {
          let i = min(row/steps,fold.count-2)
          let t = Float(row-i*steps)/Float(steps)
          func along(_ path: [Point]) -> Point {
            let a = path[i], b = path[i+1]
            let m = (b-path[max(i-1,0)])*0.5
            let n = (path[min(i+2,path.count-1)]-a)*0.5
            return a+(b-a)*(t*t*(3-2*t))+(m*(1-t)-n*t)*(t*(1-t))
          }
          let base = along(seam), inside = along(fold), outside = along(edge)
          let radial = simd_normalize(Point(inside.x,0,inside.z))
          for col in -stand...steps {
            var p: Point
            if col < 0 {
              // Turn in towards the neck just below the crest.
              let t = Float(col+stand)/Float(stand)
              p = base+(inside-base)*t-radial*(0.016*t*(1-t))
            } else {
              let v = Float(col)/Float(steps)
              let roll = v*(1-v)
              p = inside+(outside-inside)*v
              p += radial*(0.018*roll)
              p.y += 0.018*roll
            }
            p.x *= sign
            points.append(p)
            normals.append(.zero)
            uv.append([-p.x,p.y])
            guard row > 0, col > -stand else { continue }
            let d = points.count-1, a = d-width-1
            for (b,c) in [(a+1,d),(d,d-1)] {
              let u = sign > 0 ? b : c, w = sign > 0 ? c : b
              let normal = simd_cross(points[u]-points[a],points[w]-points[a])
              for k in [a,u,w] {
                indices.append(UInt32(k))
                normals[k] += normal
              }
            }
          }
        }
      }
      normals = normals.map { simd_normalize($0) }
      let half = points.count/2
      // Average the mirrored normals where the leaves meet at the back.
      for k in (half-width)..<half {
        let n = simd_normalize(normals[k]+normals[k+half])
        normals[k] = n
        normals[k+half] = n
      }
      for start in [0,half] {
        var previous = 0
        for k in stride(from:start+width-1,to:start+half,by:width) {
          let p = points[k]
          let inset = simd_normalize(Point(p.x*0.25,0.036,p.z))
          let next = points.count
          let normal = simd_normalize(p-points[k-steps])
          for q in [p,p-inset*0.006] {
            points.append(q)
            normals.append(normal)
            uv.append([-q.x,q.y])
          }
          if previous > 0 {
            let face = [previous,previous+1,next,next,previous+1,next+1]
            indices += (start == 0 ? Array(face.reversed()) : face).map(UInt32.init)
          }
          previous = next
        }
      }
    }
  }
}

extension RaulPortraitFit {
  // Preserve the length of every segment. Reducing both transverse
  // dimensions by sqrt(0.8) gives 80% of the original section area.
  static let lobbyRadius = sqrt(Float(0.80))

  private static func slim(_ p: Point, x: Float, z: Float = 0) -> Point {
    p+Point(p.x-x,0,p.z-z)*(lobbyRadius-1)
  }

  static func lobbyLimb(_ p: Point, arm: Bool) -> Point {
    let right = p.x < (arm ? 0 : -0.012)
    let side: Float = right ? -1 : 1
    if arm {
      let h = p.y-1.25
      let x = 0.2545-0.302*max(0,h)-(right ? 0.283 : 0.136)*min(0,h)
      return slim(p,x:side*x,z:0.164*max(0,-h))
    }
    let h = p.y-0.52
    let upper: Float = right ? 0.139-0.074*h : 0.152-0.192*h
    let lower: Float = right ? 0.139-0.129*h : 0.152-0.122*h
    return slim(p,x:side*(h > 0 ? upper : lower),z:0.013-0.032*max(h,0))
  }

  // The two lower panels follow separate legs. Fade back to one pelvis
  // axis above the rise, keeping the centre seam joined.
  static func lobbyTrunks(_ p: Point) -> Point {
    guard isShorts(p) else { return p }
    let x = p.x+0.012
    let center = min(1,max(-1,x/0.096))*0.108*(1-ramp(p.y,0.775,0.942))
    return slim(lobbyShorts(p),x:center-0.012)
  }

  // Add exactly two inches to the previous 38.1 mm drop. Distribute
  // the extra length through the lower torso and relax the folded edge
  // outwards so the jersey and both tapes lie over the waistband.
  static func lobbyShirt(_ p: Point) -> Point {
    let drop = 1-ramp(p.y,1.040,1.211)
    let extensionWeight = 1-ramp(p.y,1.040,1.302)
    let lower = 1-ramp(p.y,1.054,1.159)
    let opening = 1-ramp(p.y,1.048,1.132)
    let x = p.x+0.016
    let y = -0.0381*drop-0.0508*extensionWeight
    let q = p+Point(x*(0.044*lower+0.027*opening),y,p.z*(0.014*lower+0.055*opening))
    var torso = slim(q,x:-0.016*(1-ramp(p.y,1.05,1.32)))
    // Fair the side seam across the waist, keeping piping on the panel.
    let dart = 0.053*(1-ramp(abs(q.y-1.126),0,0.040))
    let fold = 0.022*(1-ramp(abs(q.y-1.083),0,0.036))
    torso.x += x*(dart-fold)
    // The neck insert and collar have a shared opening. Keep the front
    // panel outside the insert while tapering into the slimmer chest.
    let collar = ramp(p.y,1.38,1.46)*(1-ramp(abs(p.x),0.045,0.125))
    torso.z += (q.z-torso.z)*collar
    // Leave each sleeve centred on its arm, including the binding.
    let sleeve = ramp(abs(p.x),0.165,0.209)*ramp(p.y,1.246,1.316)
    let axis = copysign(0.2545-0.302*(p.y-1.25),p.x)
    return torso+(slim(q,x:axis)-torso)*sleeve
  }

  // The inside seam of the imported cuff sits up to 77 mm from the
  // humerus. Fit the tape and the jersey around the same upper-arm axis
  // in the bind pose. Preserve the material's small thickness at the rim.
  static func sleeve(_ p: Point, upperWeight: Float, skin: Bool = false, binding: Bool = false) -> Point {
    guard upperWeight > 0, p.y > 1.24 else { return p }
    let sign: Float = p.x < 0 ? -1 : 1
    let axis = simd_normalize(Point(sign*0.0635,-0.210,0))
    let socket = Point(sign*0.191,1.460,0.003)
    let height = simd_dot(p-socket,axis)
    let blend = ramp(upperWeight,0.25,0.96)*ramp(height,0.030,0.098)
    guard blend > 0 else { return p }
    let radial = p-(socket+height*axis)
    let radius = simd_length(radial)
    guard radius > 0.001 else { return p }
    let right = sign < 0
    let depth = ramp(height,0.058,0.125)
    let target: Float = (right ? 0.052 : 0.048) + 0.010*(1-depth)
    if skin {
      // Tuck the covered deltoid inside the sleeve. Fade out above the
      // elbow so flexion still uses the original forearm and elbow fit.
      let excess = max(0,radius-(target-0.004))
      return p-radial*(excess/radius*blend*(1-ramp(height,0.137,0.183)))
    }
    // Square the binding to the arm instead of the world horizontal.
    let across = simd_dot(radial,Point(-sign*axis.y,abs(axis.x),0))
    let level = (right ? 0.012 : 0.001)+0.15*across
    // Keep the white binding above the navy panel as both turn.
    let outer = target + (binding ? 0.0013 : 0)
    return p + (radial*((outer/radius-1)*0.92)-axis*level)*blend
  }

  // Additional shaping is applied once to the lobby clone, after the
  // shared portrait fit. All distances below are in metres.
  static func lobbyElbow(_ p: Point) -> Point {
    let h = p.y-1.25
    let weight = ramp(h,-0.149,-0.077)*(1-ramp(h,0.064,0.120))
    guard weight > 0 else { return p }
    let right = p.x < 0
    let side: Float = right ? -1 : 1
    let below = (sqrt(h*h+0.0004)-h)*0.5
    let center = Point(side*(0.2545-0.286*(h+below)+(right ? 0.283 : 0.136)*below),
                       p.y,0.164*below)
    let radial = p-center
    let length = simd_length(radial)
    guard length > 0.008 else { return p }
    let n = radial/length
    // A shallow narrowing between biceps and forearm, a bony point
    // behind the hinge and a little more width across the epicondyles.
    let hinge = exp(-pow((h-0.001)/0.028,2))
    let belly = exp(-pow((h+0.067)/0.054,2))
    let upper = ramp(h,0.010,0.088)
    let width = 0.040+0.003*hinge+0.006*belly+0.013*upper
    let depth = 0.040+0.006*belly+0.013*upper
    let back = ramp(-n.z,0.25,0.95)
    let tip = 0.006*back*hinge
    let inside = 0.003*ramp(n.z,0.30,0.94)*hinge
    let contour = center+Point(n.x*width,0,n.z*depth-tip-inside)
    return p+(contour-p)*(0.84*weight)
  }

  // Average adjacent face normals on the sculpted sections. Projecting
  // every vertex onto an oval compresses the radial derivative, which
  // otherwise gives the inside of the elbow a dark, pinched crease.
  static func lobbyNormals(_ points: [Point], _ normals: [Point], triangles: [UInt32], arm: Bool) -> [Point] {
    guard points.count == normals.count, triangles.count % 3 == 0 else { return normals }
    var area = [Point](repeating:.zero,count:points.count)
    for k in stride(from:0,to:triangles.count,by:3) {
      let a = Int(triangles[k]), b = Int(triangles[k+1]), c = Int(triangles[k+2])
      guard max(a,b,c) < points.count else { return normals }
      let n = simd_cross(points[b]-points[a],points[c]-points[a])
      area[a] += n
      area[b] += n
      area[c] += n
    }
    return points.indices.map { i in
      let y = points[i].y
      let w = arm ? ramp(y,1.098,1.16)*(1-ramp(y,1.327,1.37))
                  : ramp(y,0.522,0.551)*(1-ramp(y,0.75,0.807))
      guard w > 0, simd_length_squared(area[i]) > 1e-16 else { return normals[i] }
      let n = simd_normalize(area[i])
      let outward = simd_dot(n,normals[i]) < 0 ? -n : n
      return simd_normalize(normals[i]+(outward-normals[i])*w)
    }
  }

  // Support the inside and outside of the hinge with one rotating section.
  // Ordinary linear blends shrink by cos(bend / 2) across the pivot.
  static func elbowSupport(_ y: Float) -> Float {
    1-ramp(abs(y-1.25),0.009,0.080)
  }

  // CourtRaul has level sections at uneven intervals. Recover each section
  // from height, independent of vertex order or duplicated texture seams.
  // Measure width about the sloping femur, retaining the front/back relief.
  static func lobbyThighSections(_ points: [Point]) -> [Point] {
    var result = points
    for side: Float in [-1,1] {
      let selected = points.indices.filter {
        (0.542...0.811).contains(points[$0].y) && (points[$0].x+0.012)*side > 0
      }.sorted { points[$0].y < points[$1].y }
      var rest = selected[...]
      while let first = rest.first {
        let ring = rest.prefix { points[$0].y-points[first].y < 0.004 }
        rest = rest.dropFirst(ring.count)
        let xs = ring.map { points[$0].x }
        guard let lo = xs.min(), let hi = xs.max(), hi-lo > 0.080 else { continue }
        let y = ring.reduce(Float.zero) { $0+points[$1].y }/Float(ring.count)
        let h = y-0.52
        let axis: Float = side < 0 ? -0.139+0.074*h : 0.152-0.192*h
        let radius: Float = 0.072+0.14*(y-0.60)-0.00028*pow(max(0,(y-0.60)*25),2)
        let weight = ramp(y,0.542,0.609)*(1-ramp(y,0.773,0.811))
        for i in ring {
          let x = points[i].x
          let target = axis+radius*((x-lo)*2/(hi-lo)-1)
          result[i].x += weight*(target-x)
        }
      }
    }
    return result
  }

  static func lobbyQuad(_ p: Point) -> Point {
    let h = p.y-0.52
    let mask = ramp(h,0.005,0.036)*(1-ramp(h,0.151,0.214))
    guard mask > 0 else { return p }
    let side: Float = p.x < 0 ? -1 : 1
    let axis: Float = p.x < 0 ? 0.139-0.074*h : 0.152-0.192*h
    let x = p.x*side-axis
    let front = ramp(p.z,0.002,0.068)
    // The lower medial teardrop and higher lateral sweep flank the
    // quadriceps tendon. Use broad relief and let the normals catch light.
    let low = exp(-pow((h-0.056)/0.048,2))
    let high = exp(-pow((h-0.107)/0.075,2))
    let medial = low*exp(-pow((x+0.039-0.105*h)/0.028,2))
    let lateral = high*exp(-pow((x-0.034-0.094*h)/0.032,2))
    let tendon = exp(-pow((x+0.004)/0.021,2))*low
    let height = 0.0075*medial+0.007*lateral-0.0018*tendon
    let breadth = 0.005*high*ramp(x,0.018,0.061)-0.005*low*ramp(-x,0.017,0.056)
    return p+Point(side*breadth,0,height*front)*mask
  }

  static func lobbyShorts(_ p: Point) -> Point {
    guard isShorts(p) else { return p }
    let q = lobbyWaist(p)
    let x = abs(p.x+0.011)
    let leg = 1-ramp(p.y,0.764,0.927)
    let outside = ramp(x,0.141,0.222)
    let edge = 1-ramp(p.y,0.744,0.777)
    // Raise the outside of the opening and turn a narrow hem back
    // over the leg. The side tapes use exactly the same cut.
    let side: Float = p.x < -0.011 ? -1 : 1
    let y = leg*(0.010*outside+0.004*ramp(x,0.004,0.047))
    let lip = 0.0016*edge
    let front = ramp(p.z,0.041,0.093)
    let rise = ramp(p.y,0.782,0.902)*(1-ramp(p.y,0.949,1.033))
    // Arch the upper compression fold down from the fly, with a
    // shorter, shallower return running up toward the outside pocket.
    let dx = x-0.107
    let gather = p.y-0.880-3.4*dx*dx+0.10*dx+0.025*p.x
    let lower = p.y-0.839-0.19*dx-0.032*p.x
    let fold = gather*exp(-pow(gather/0.022,2))*0.215
    let turn = lower*exp(-pow(lower/0.016,2))*0.152
    let upperMask = ramp(x,0.013,0.051)*(1-ramp(x,0.103,0.202))
    let lowerMask = ramp(x,0.042,0.096)*(1-ramp(x,0.124,0.191))
    let pull = fold*upperMask+turn*lowerMask
    let bridge = 0.007*rise*(1-ramp(x,0,0.047))
    return q+Point(side*outside*(lip+0.003*leg),y,front*(pull+bridge+0.003*leg)+p.z*lip*8)
  }

  static func lobbyWaist(_ p: Point) -> Point {
    guard isShorts(p) else { return p }
    // Take in the hidden band and both side tapes. Release the fabric
    // gradually below the new hem, leaving the thighs and cuff untouched.
    let tuck = ramp(p.y,0.883,0.977)
    return p-Point((p.x+0.016)*0.082,0,p.z*0.060)*tuck
  }
}

/// Shared bind-space surfaces for Raúl's portraits and court rig. Dimensions in metres.
/// Keep the original wrist, curl joints and handle attachment points.
struct RaulLobbyHands {
  typealias V = CourtPoint3D
  struct Vertex {
    var point: V
    var normal: V
    let joint, next: Int
    let blend: Float
  }
  private(set) var vertices: [Vertex] = []
  private(set) var indices: [UInt32] = []

  // Draw one continuous skin along a series of elliptical sections.
  // Derive normals along the surface so the pads and cuffs round over.
  private mutating func surface(sides: Int, rows: Int, closeTip: Bool = false, make: (Int,Float,Float) -> Vertex) {
    let base = vertices.count
    for row in 0..<rows {
      for i in 0..<sides {
        let a = 2*Float.pi*Float(i)/Float(sides)
        vertices.append(make(row,cos(a),sin(a)))
      }
    }
    for row in 0..<rows {
      for i in 0..<sides {
        let start = base+row*sides
        let k = start+i, j = start+(i+1)%sides
        let across = vertices[j].point-vertices[start+(i+sides-1)%sides].point
        let along = vertices[row == rows-1 ? k : k+sides].point-vertices[row == 0 ? k : k-sides].point
        vertices[k].normal = simd_normalize(simd_cross(across,along))
        if row+1 < rows {
          indices += [k,j,k+sides,j,j+sides,k+sides].map(UInt32.init)
        }
      }
    }
    if closeTip {
      let last = base+(rows-1)*sides
      for i in 2..<sides { indices += [last,last+i-1,last+i].map(UInt32.init) }
    }
  }

  // The imported butt cap is an open, nine-sided tube. The relaxed
  // grip exposes its inside, so close just the outer ring in bind space.
  static func endCap(_ points: [V], origin: V) -> [UInt32] {
    let axis = simd_normalize(V(-0.245,-0.964,0.105))
    let center = origin-axis*0.0525
    let x = simd_normalize(simd_cross(axis,[0,0,1]))
    let y = simd_cross(x,axis)
    var rim = points.indices.filter { i in
      let d = points[i]-center
      return abs(simd_dot(d,axis)) < 0.0002 && abs(simd_length(d)-0.0157) < 0.0002
    }
    guard rim.count == 9 else { return [] }
    func angle(_ i: Int) -> Float {
      let d = points[i]-center
      return atan2(simd_dot(d,y),simd_dot(d,x))
    }
    rim.sort { angle($0) < angle($1) }
    var result = [UInt32]()
    for i in 2..<rim.count { result += [rim[0],rim[i-1],rim[i]].map(UInt32.init) }
    return result
  }

  // One local coordinate system for the arm, both terry edges and the
  // heel of the palm. The native arm stops inside the cuff, so the last
  // wrist rings extend under it and are carried by the forearm alone.
  struct Wrist {
    let origin, axis, lateral, forward: V

    init(elbow: V, hand: V) {
      origin = hand
      axis = simd_normalize(elbow-hand)
      lateral = simd_normalize(simd_cross(axis,[0,0,1]))
      forward = simd_cross(lateral,axis)
    }

    func point(_ height: Float, _ x: Float, _ z: Float) -> V {
      origin + axis*height + lateral*x + forward*z
    }

    func forearm(_ p: V) -> V {
      let h = (p.y-origin.y)/axis.y
      guard h < 0.138 else { return p }
      // Fade the imported offset out above the upper edge of the cuff.
      // Keep a small, elliptical section tucked below the rolled seam.
      let center = origin+axis*h
      let radial = V(p.x-center.x,0,p.z-center.z)
      let length = simd_length(radial)
      guard length > 0.001 else { return p }
      let n = radial/length
      let u = max(0,min(1,(h-0.037)/0.070))
      let radius = 0.025+0.010*u
      let t = max(0,min(1,(0.138-h)/0.062))
      let fitted = point(h,radius*n.x,radius*1.035*n.z)
      return p+(fitted-p)*(t*t*(3-2*t))
    }
  }

  // The marker passes between the index pad and the thumb. A separate
  // grip keeps the much wider racket handle and microphone unchanged.
  enum Marker {
    static let pinch = V(-0.296,0.940,0.091)
    static let direction = simd_normalize(V(0.38,-0.76,-0.53))

    struct Target {
      let offset: V
      let contact: Float
    }

    struct Placement {
      let rotation: simd_quatf
      let tip, shaft: V
    }

    static func place(wrist: V, rest: V, rotation: simd_quatf, target: V, contact: Float) -> Placement {
      let pad = pinch-rest
      let delta = target-wrist
      let projection = simd_dot(pad,direction)
      // Intersect the pen line with the wrist-to-felt radius. Only the
      // barrel can slide through the pinch. No bone is stretched.
      let square = simd_length_squared(delta)-simd_length_squared(pad)+projection*projection
      let reach = min(0.080,max(0.022,sqrt(max(0,square))-projection))
      let extensionLength = 0.046+contact*(reach-0.046)
      let local = pad+direction*extensionLength
      let initial = rotation.act(local)
      let directionToTarget = simd_length_squared(delta) > 1e-8 ? simd_normalize(delta) : simd_normalize(initial)
      let correction = simd_quatf(from:simd_normalize(initial),to:directionToTarget)
      let turn = simd_slerp(simd_quatf(real:1,imag:.zero),correction,contact)
      let hand = turn*rotation
      return Placement(rotation:hand,tip:wrist+hand.act(local),shaft:hand.act(-direction))
    }
  }

  static func bands(joints: [String], bind: [V]) -> Self? {
    guard joints.count == bind.count else { return nil }
    var mesh = Self()
    // Rounded seams tuck inside the wrist. Each cuff belongs entirely
    // to its forearm so pronation cannot twist or flatten the fabric.
    let section: [(Float,Float)] = [
      (6,16),(4,25),(4,31),(5,34),(7,35),(9,35),(11,34.5),
      (21,35),(42,36),(52,37),(54,37),(56,37.5),(58,37),(60,35),(60,30),(59,18)
    ]
    for suffix in ["L","R"] {
      guard let fore = joints.firstIndex(of:"forearm"+suffix),
            let hand = joints.firstIndex(of:"hand"+suffix) else { return nil }
      let frame = Wrist(elbow:bind[fore],hand:bind[hand])
      mesh.surface(sides:32,rows:section.count) { row,c,s in
        let (height,radius) = section[row]
        let r = radius*0.001*RaulPortraitFit.lobbyRadius
        let point = frame.point(height*0.001,c*r,-s*r)
        return Vertex(point:point,normal:.zero,joint:fore,next:fore,blend:0)
      }
    }
    return mesh
  }

  static func fingers(joints: [String], bind: [V], gripping: Bool? = nil, signing: Bool = false) -> Self? {
    guard joints.count == bind.count, let free = joints.firstIndex(of:"handL"),
          let grip = joints.firstIndex(of:"handR"),
          let thumb = joints.firstIndex(of:"opposition") else { return nil }
    var mesh = Self()
    let shaft = simd_normalize(V(-0.135,0,1))
    let across = simd_cross(V(0,1,0),shaft)
    let handle = V(-0.314,0.951,0.065)
    let tips: [V] = [[0.266,0.892,0.096],[0.254,0.885,0.075],
                     [0.248,0.893,0.055],[0.247,0.910,0.034]]
    // Position along the finger (0, 1, 2 are the three hinges) and
    // section radius in mm. Narrow the creases and round the fingertip.
    let profile: [(Float,Float)] = [
      (0.39,8.65),(0.56,8.6),(0.76,8.5),(0.92,8.55),(1.04,8.45),
      (1.24,8.1),(1.48,7.7),(1.76,7.45),(1.96,7.55),(2.18,7.35),
      (2.43,7.2),(2.64,6.95),(2.78,6.35),(2.90,4.85),(2.98,2.6),(3,0.3)
    ]
    var roots = [[Int](),[Int]()]
    for digit in 0..<4 {
      let bones = (0..<3).compactMap { joints.firstIndex(of:"curl\(digit)\($0)") }
      guard bones.count == 3 else { return nil }
      let size: Float = [1,1.035,0.97,0.86][digit]
      let spread = Float(1.5)-Float(digit)
      for holding in [false,true] where gripping == nil || gripping == holding {
        func center(_ t: Float) -> V {
          if holding {
            if signing {
              // A bent index meets the narrow shaft, the middle finger
              // supports it below and the last two fingers tuck inward.
              let start = V(-0.340,0.960,0.065)+shaft*(spread*0.0168)
              let end = [V(-0.2975,0.9344,0.0934),V(-0.2946,0.931,0.0776),
                         V(-0.301,0.939,0.057),V(-0.305,0.945,0.041)][digit]
              let u = t/3
              let v = 1-u
              let a = start+V(-0.002,-0.028,0.003)
              let b = end+V(-0.015,-0.018,0.001)
              return (start*v+a*(3*u))*(v*v)+(end*u+b*(3*v))*(u*u)
            }
            // Curl from the back of the hand around the handle, leaving
            // the index a little higher and the small finger tucked in.
            let angle = -0.53+t*(1.17+0.024*Float(digit))
            let lane = spread*0.0169+(digit == 0 ? 0.0016 : 0)
            let radial = across*cos(angle)+V(0,sin(angle),0)
            return handle+shaft*lane-radial*(0.0155+0.0072*size)
          }
          let k = min(2,max(0,Int(t)))
          // Smooth the tangent through each joint instead of joining
          // straight segments at a hard corner. Keep every pivot in place.
          let a = bind[bones[k]], b = k == 2 ? tips[digit] : bind[bones[k+1]]
          let prev = k == 0 ? a-(b-a) : bind[bones[k-1]]
          let next = k == 0 ? bind[bones[2]] : (k == 1 ? tips[digit] : b+(b-a))
          let u = t-Float(k)
          let tangent = (b-prev)*(1-u)-(next-a)*u
          let arc = (b-a)*(u*u*(3-2*u))+tangent*(0.5*u*(1-u))
          return a+arc+V(0,0,spread*0.0034*max(0,1-t/3))
        }
        roots[holding ? 1 : 0].append(mesh.vertices.count)
        mesh.surface(sides:12,rows:profile.count,closeTip:true) { row,c,s in
          let (position,radius) = profile[row]
          let t: Float = holding && row < 2 ? (row == 0 ? 0.16 : 0.35) : position
          let direction = simd_normalize(center(t+0.08)-center(t-0.08))
          let depth = simd_normalize(simd_cross(direction,shaft))
          let width = simd_cross(depth,direction)
          let pad: Float = 1.04-0.19*min(1,max(0,(t-2.08)/0.50))
          let offset = width*c+depth*(s*pad)
          let point = center(t)+offset*(radius*size*0.001*RaulPortraitFit.lobbyRadius)
          let k = min(2,max(0,Int(t+0.5)))
          let u = min(1,max(0,0.5+(t-Float(k))*1.36))
          let weight = u*u*(3-2*u)
          let parent = k == 0 ? free : bones[k-1]
          return Vertex(point:point,normal:.zero,joint:holding ? grip : parent,
                        next:holding ? grip : bones[k],blend:holding ? 0 : weight)
        }
      }
    }
    var smoothing = [Int:Float]()
    for hand in 0...1 where !roots[hand].isEmpty {
      guard let fore = joints.firstIndex(of:hand == 0 ? "forearmL" : "forearmR") else { return nil }
      let wrist = hand == 0 ? free : grip
      mesh.joinPalm(roots[hand],wrist:wrist,fore:fore,frame:Wrist(elbow:bind[fore],hand:bind[wrist]),
                    thumb:hand == 0 ? thumb : grip,holding:hand == 1,signing:signing,smoothing:&smoothing)
    }
    mesh.softenWebs(smoothing)
    // Share normals as well as positions and joint weights across each web.
    var area = [V](repeating:.zero,count:mesh.vertices.count)
    for i in stride(from:0,to:mesh.indices.count,by:3) {
      let a = Int(mesh.indices[i]), b = Int(mesh.indices[i+1]), c = Int(mesh.indices[i+2])
      let p = mesh.vertices[a].point
      let n = simd_cross(mesh.vertices[b].point-p,mesh.vertices[c].point-p)
      area[a] += n
      area[b] += n
      area[c] += n
    }
    for i in area.indices where simd_length_squared(area[i]) > 1e-20 {
      mesh.vertices[i].normal = simd_normalize(area[i])
    }
    return mesh
  }

  // Relax just the knuckle transition on the assembled surface. Each
  // valley follows both adjacent fingers. The thumb pivot, pads, tips
  // and the cylindrical surface in contact with the grip stay fixed.
  private mutating func softenWebs(_ weights: [Int:Float]) {
    var amount = [Float](repeating:0,count:vertices.count)
    for (i,value) in weights { amount[i] = value }
    var neighbors = [[Int]](repeating:[],count:vertices.count)
    for k in stride(from:0,to:indices.count,by:3) {
      for j in 0..<3 {
        let a = Int(indices[k+j]), b = Int(indices[k+(j+1)%3])
        if amount[a] > 0 { neighbors[a].append(b) }
      }
    }
    let active = vertices.indices.filter { !neighbors[$0].isEmpty }
    var points = vertices.map(\.point)
    for _ in 0..<4 {
      for i in active {
        let mean = neighbors[i].reduce(V.zero) { $0+vertices[$1].point }/Float(neighbors[i].count)
        points[i] += (mean-points[i])*amount[i]
      }
      for i in active { vertices[i].point = points[i] }
    }
  }

  private mutating func joinPalm(_ roots: [Int], wrist: Int, fore: Int, frame: Wrist, thumb: Int,
                                 holding: Bool, signing: Bool, smoothing: inout [Int:Float]) {
    for root in roots {
      for i in 0..<24 { smoothing[root+i] = i < 12 ? 0.52 : 0.17 }
    }
    // Bridge the two facing edges of each pair of twelve-sided knuckles.
    // Walk the remaining boundary once, from index to pinky and back.
    for i in 0..<3 {
      for j in 0..<2 {
        let a = roots[i]+5+j, b = roots[i+1]+1-j
        let next = roots[i+1]+(12-j)%12
        indices += [a,b,a+1,b,next,a+1].map(UInt32.init)
      }
    }
    var rim = [roots[0]]
    for r in roots { rim += (1...5).map { r+$0 } }
    rim.append(roots[3]+6)
    for r in roots.reversed() { rim += (7...11).map { r+$0 } }

    // Height, thickness radius and breadth radius in mm. The palm rolls
    // onto the handle on the grip side and opens into a shallow cup on the left.
    let rows: [(Float,Float,Float)] = [
      (976,14,39),(984,17,39),(996,20,37),(1008,22,34),
      (1020,24,31),(1030,26,29),(1043,27,29),(1060,28,29),(1076,27,28)
    ]
    let origin = frame.origin
    // The two palms have opposite thumb sides but the same winding.
    let first = holding ? rim.count-4 : 0
    var socket = [[Int]]()
    var last = rim
    for (row,section) in rows.enumerated() {
      let (height,depth,width) = section
      let heel = min(1,Float(row)/5)
      let center = holding ? V(-0.330,0,0.065) : V(0.282,0,0.055)
      let mid = center+(origin-center)*heel
      var ring = [V]()
      for i in rim.indices {
        let angle = 2*Float.pi*Float(i)/Float(rim.count)
        let c = cos(angle), s = sin(angle)
        let z = width*0.001*c*(1.26-0.26*c*c)*RaulPortraitFit.lobbyRadius
        let x = -depth*0.001*s*(1.27-0.27*s*s)*RaulPortraitFit.lobbyRadius
        let tilt: Float = holding ? -0.135 : 0.23
        if row >= 5 {
          ring.append(frame.point(height*0.001-origin.y,x,z))
        } else {
          ring.append(V(mid.x+x+tilt*z*(1-heel),height*0.001,mid.z+z))
        }
      }
      let fractions: [Float] = row == 0 ? [0.20,0.43,0.70,1] : [1]
      for u in fractions {
        var current = [Int](repeating:-1,count:rim.count)
        for i in rim.indices {
          // Reserve a patch on the radial side of each palm. Build
          // the thumb directly on its boundary, without an inset tube.
          if (1...3).contains(row) && (1...3).contains(i-first) { continue }
          current[i] = vertices.count
          if row == 0 { smoothing[current[i]] = u < 1 ? 0.58 : 0.24 }
          let root = vertices[rim[i]]
          // Round the knuckle into the back of the hand. Fade the
          // finger grooves before the section reaches the palm.
          var point = ring[i]
          if u < 1 {
            let pad = root.point-vertices[rim[i]+12].point
            let run = ring[i]-root.point
            let tangent = pad*min(2,simd_length(run)/max(0.001,simd_length(pad)))
            point = root.point+run*(u*u*(2-u))+tangent*(u*(1-u)*(1-u))
          }
          if row == 0 && u < 1 {
            vertices.append(Vertex(point:point,normal:.zero,joint:root.joint,next:root.next,blend:root.blend*(1-u)))
          } else {
            let influence: Float = row >= 5 ? 1 : (row == 4 ? 0.30 : 0)
            vertices.append(Vertex(point:point,normal:.zero,joint:fore,next:wrist,blend:1-influence))
          }
        }
        for i in rim.indices {
          if (1...4).contains(row) && (0..<4).contains(i-first) { continue }
          let j = (i+1)%rim.count
          indices += [current[i],current[j],last[i],current[j],last[j],last[i]].map(UInt32.init)
        }
        last = current
        if u == 1 && row <= 4 { socket.append((0...4).map { current[(first+$0)%rim.count] }) }
      }
    }
    joinThumb(socket,wrist:wrist,thumb:thumb,holding:holding,signing:signing,smoothing:&smoothing)
  }

  private mutating func joinThumb(_ socket: [[Int]], wrist: Int, thumb: Int, holding: Bool,
                                  signing: Bool, smoothing: inout [Int:Float]) {
    // Continue the four edges of the opening around the thenar pad.
    var last = (1...4).reversed().map { socket[0][$0] }
    last += (0..<4).map { socket[$0][0] }
    last += (0..<4).map { socket[4][$0] }
    last += (1...4).reversed().map { socket[$0][4] }
    for i in last { smoothing[i] = 0.56 }

    // Centre in mm, radius in mm and contribution of the opposition joint.
    let path: [(V,Float,Float)]
    if holding && signing {
      path = [
        ([-301,994,78],13.8,0),([-294,985,83],12,0),([-289,973,87],10.5,0),
        ([-286,962,89],9.5,0),([-286,952,89],9,0),([-286,947.5,89],8.2,0),
        ([-287,943.5,89],6.3,0),([-288,940.5,89],3.7,0),([-289,939.5,89],0.5,0)
      ]
    } else if holding {
      path = [
        ([-301,995,77],13.6,0),([-295,986,82],12,0),([-291,977,85],10.5,0),
        ([-291,969,86],9.8,0),([-294,963,84],9,0),([-297,960,82],8.1,0),
        ([-299,958,80],6.5,0),([-301,957,78],3.7,0),([-302,956,77],0.5,0)
      ]
    } else {
      path = [
        ([260,997,72],13.5,0.20),([252,990,75],11.7,0.50),
        ([246,980,77],10.2,0.82),([242,970,78],9.1,1),
        ([239,961,78],9.3,1),([237,955,77],8.2,1),
        ([236,951,76],6.5,1),([236,948,75],3.7,1),([236,947,75],0.5,1)
      ]
    }
    let attachment = holding ? V(-312,998,72) : V(273,998,69)
    for (row,section) in path.enumerated() {
      let (center,radius,blend) = section
      let previous = row == 0 ? attachment : path[row-1].0
      let axis = simd_normalize(path[min(row+1,path.count-1)].0-previous)
      let a = simd_normalize(simd_cross(axis,holding ? V(-0.5,0,0.86) : V(-0.5,0,-0.86)))
      let b = simd_cross(axis,a)
      let start = vertices.count
      for i in last.indices {
        let t = Float(i-2)*Float.pi/8
        let point = (center+radius*(a*cos(t)+b*sin(t)))*0.001
        if row < 2 { smoothing[start+i] = row == 0 ? 0.51 : 0.25 }
        vertices.append(Vertex(point:point,normal:.zero,joint:wrist,next:thumb,blend:blend))
        let j = (i+1)%last.count
        indices += [last[i],last[j],start+i,last[j],start+j,start+i].map(UInt32.init)
      }
      last = Array(start..<vertices.count)
    }
    for i in 2..<last.count { indices += [last[0],last[i-1],last[i]].map(UInt32.init) }
  }
}
