// Corrections in metres, applied once in the imported rig's rest pose.
// Standard tops face -Z. Sara and Raúl have separate meshes and fitting paths.
enum CourtGarmentFit {
  private static func ramp(_ x: Float, _ start: Float, _ end: Float) -> Float {
    let t = min(1,max(0,(x-start)/(end-start)))
    return t*t*(3-2*t)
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

  static func tourTop(_ p: CourtPoint3D, hip: Float, women: Bool) -> CourtPoint3D {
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
    let chest = chestBlend(p)
    let front: Float = -0.135 + 0.94*p.x*p.x + 0.24*(p.y-1.355)*(p.y-1.355)
    let flank = ramp(p.y,1.19,1.307)*ramp(p.y,1.46,1.355)*ramp(abs(p.x),0.315,0.235)
    let widthScale = 1-0.073*flank
    return [lower.x*widthScale,lower.y,lower.z+(front-lower.z)*chest*0.88]
  }

  static func chestBlend(_ p: CourtPoint3D) -> Float {
    ramp(p.y,1.195,1.304)*ramp(p.y,1.493,1.389)*ramp(abs(p.x),0.234,0.155)*ramp(-p.z,0.036,0.105)
  }

  static func tourShorts(_ p: CourtPoint3D, hip: Float, women: Bool) -> CourtPoint3D {
    let h = p.y-hip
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
    return belt(leg,width:0.183+0.029*rise,depth:0.125+0.008*rise,
                center:-0.018,blend:ramp(h,-0.056,0.062))
  }

  // Scale transverse width about the centerline, after the existing
  // thigh/cloth corrections. Release above the knee and below the waist.
  static func hipVolume(_ p: CourtPoint3D, hip: Float) -> CourtPoint3D {
    let h = p.y-hip
    let amount = ramp(h,-0.258,-0.065)*ramp(h,0.118,0.0)*ramp(abs(p.x),0.33,0.266)
    return [p.x*(1+0.15*amount),p.y,p.z]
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
