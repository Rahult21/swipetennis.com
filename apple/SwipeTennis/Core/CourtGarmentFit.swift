// Corrections in metres, applied once in the imported rig's rest pose.
// Standard tops face -Z. Sara and Raúl have separate meshes and fitting paths.
enum CourtGarmentFit {
  private static func ramp(_ x: Float, _ start: Float, _ end: Float) -> Float {
    let t = min(1,max(0,(x-start)/(end-start)))
    return t*t*(3-2*t)
  }

  static func mensTop(_ p: CourtPoint3D, hip: Float) -> CourtPoint3D {
    // The shoulder line is shared across rigs, but the hem follows the pelvis.
    // Blend the armhole and binding with the shirt, leaving the outer arm fixed.
    let chest = ramp(p.y,1.195,1.322)*ramp(p.y,1.49,1.382)*ramp(abs(p.x),0.31,0.245)
    let hem = ramp(p.y-hip,0.178,0.052)
    guard chest > 0 || hem > 0 else { return p }
    let width = 1-0.12*chest-0.10*hem
    // Take most of the depth out of the projecting front, feathering into
    // the sides so the back stays smooth through the shoulder turn.
    let front = ramp(-p.z,0.032,0.116)
    let depth = 1-(0.08+0.09*front)*chest-0.10*hem
    return [p.x*width,p.y,(p.z+0.024)*depth-0.024]
  }

  static func mensSidePanel(_ p: CourtPoint3D, hip: Float) -> CourtPoint3D {
    var fitted = mensTop(p,hip:hip)
    // The outer tips still hang 15–20 mm beyond the shorts after the 10%
    // hem reduction. Roll in only the free edge, leaving the seam fixed.
    let edge = ramp(abs(p.x),0.195,0.233)*ramp(p.y-hip,0.155,0.041)
    fitted.x -= (p.x < 0 ? -0.015 : 0.015)*edge
    return fitted
  }

  static func mensShortsWaistband(_ p: CourtPoint3D, hip: Float, athlete: AthleteModel, tank: Bool) -> CourtPoint3D {
    let height = p.y-hip
    // Keep the exposed shorts and leg openings on their original fit.
    // The underlap begins where the lower part of each shirt covers the belt.
    let underlap = ramp(height,-0.025,0.055)*(tank ? 0.18 : 0.075)
    var inset = underlap
    if tank {
      let cut: Float
      switch athlete {
      case .ellis, .remy: cut = 0.048
      case .finn: cut = 0.102
      default: cut = 0.147
      }
      inset += cut*ramp(height,-0.095,0.035)
    }
    guard inset > 0 else { return p }
    return [p.x*(1-inset),p.y,(p.z+0.024)*(1-inset)-0.024]
  }

  static func womensTop(_ p: CourtPoint3D, hip: Float, athlete: AthleteModel, tank: Bool) -> CourtPoint3D {
    // Sara measures about 245 mm across the waist and 325 mm at the belt.
    // Allow for different original panel widths and for the longer tanks.
    let waistEase: Float
    switch athlete {
    case .woman, .sylvie, .etta: waistEase = 0.125
    case .iconPlayer, .bea: waistEase = 0.075
    default: waistEase = 0.042
    }
    let h = p.y-hip
    let waist = ramp(h,0.07,0.19)*ramp(h,0.365,0.263)
    let belt = ramp(h,-0.055,0.025)*ramp(h,0.195,0.073)
    guard waist > 0 || belt > 0 else { return p }
    // The crew and polo have separate flared side panels. Ease the front
    // and tuck the outer edge along the same curve on both sides of the seam.
    let width = tank ? waistEase*waist + 0.068*belt : 0.035*waist + 0.045*belt
    let outer = max(0,abs(p.x)-0.117)
    let trim = tank ? 0 : 0.44*outer*belt
    let x = p.x*(1+width) - (p.x < 0 ? -trim : trim)
    let depth = 0.055*waist + (tank ? 0.105 : 0.047)*belt
    return [x,p.y,(p.z+0.024)*(1+depth)-0.024]
  }

  static func womensHip(_ p: CourtPoint3D, hip: Float) -> CourtPoint3D {
    let h = p.y-hip
    let band = ramp(h,-0.126,0.018)*ramp(h,0.146,0.069)
    guard band > 0 else { return p }
    return [p.x*(1+0.046*band),p.y,(p.z+0.024)*(1+0.034*band)-0.024]
  }
}
