import Foundation

/// Small, quantized offsets for the avatar. No camera coordinates or scan vertices.
struct PlayerFaceShape: Codable, Equatable, Sendable {
  let cheekWidth, jawWidth, chinLength, noseDepth: Int

  // Distances use a reference eye separation of 62 mm.
  private static let eyeSpacing: Float = 62
  private static let neutralDepth: Float = 0.56

  // Older saved faces have only a depth offset.
  private var tipDown: Int?

  init?(vertices: [SIMD3<Float>]) {
    // ARKit face coordinates relative to the eyes, in units of eye spacing.
    var cheek: Float = 0, jaw: Float = 0, chin: Float = 0, nose: Float = 0
    for p in vertices where p.x.isFinite && p.y.isFinite && p.z.isFinite {
      let x = abs(p.x), down = -p.y
      if (0.2...0.6).contains(down) { cheek = max(cheek,x) }
      if (1.0...1.3).contains(down) { jaw = max(jaw,x) }
      if x < 0.25 { chin = max(chin,down) }
      if x < 0.16 && (0.18...0.8).contains(down) && p.z > nose {
        nose = p.z
        tipDown = Int((down*Self.eyeSpacing).rounded())
      }
    }
    guard (0.72...1.6).contains(cheek), (0.45...1.45).contains(jaw),
          (1.12...2.2).contains(chin), (0.23...1.1).contains(nose) else { return nil }
    func offset(_ value: Float, limit: Int) -> Int {
      max(-limit,min(limit,Int((value*Self.eyeSpacing).rounded())))
    }
    cheekWidth = offset(cheek-1.08,limit:5)
    jawWidth = offset(jaw-0.88,limit:5)
    chinLength = offset(chin-1.62,limit:5)
    noseDepth = offset(nose-Self.neutralDepth,limit:4)
  }

  func fitted(_ point: SIMD3<Float>, eyes: SIMD3<Float>, spacing: Float,
              tip: SIMD3<Float>? = nil) -> SIMD3<Float> {
    guard spacing > 0, point.y < eyes.y, point.y > eyes.y-2*spacing else { return point }
    let p = (point-eyes)/spacing
    func falloff(_ distance: Float, _ radius: Float) -> Float {
      let t = min(1,abs(distance)/radius)
      return 1-t*t*(3-2*t)
    }
    let front = falloff(max(0,p.z),0.82)
    let x = abs(p.x)
    let outer = (1-falloff(max(0,x-0.40),0.5))*falloff(max(0,x-1.08),0.36)
    let width = Float(cheekWidth)*falloff(p.y+0.5,0.44) + Float(jawWidth)*falloff(p.y+1.14,0.56)
    let length = Float(chinLength)*falloff(x,0.86)*falloff(p.y+1.56,0.40)
    // Center the scan on this player's actual, already sculpted nose.
    // Taper the correction before reaching the eyes and moving upper lip.
    var center: Float = 0.45, drop: Float = 0, depth = Float(noseDepth)
    if let tipDown, let tip {
      center = (eyes.y-tip.y)/spacing
      drop = min(4,max(-4,Float(tipDown)-center*Self.eyeSpacing))
      let modelDepth = (eyes.z-tip.z)/spacing
      depth = min(5,max(-5,depth+(Self.neutralDepth-modelDepth)*Self.eyeSpacing))
    }
    let nose = falloff(x,0.36)*falloff(p.y+center, min(0.38,center))
    return point + SIMD3(p.x < 0 ? -width*outer : width*outer,
                         -length-drop*nose,-depth*nose)*(0.001*front)
  }
}

/// Coordinates are fractions of the mirrored square camera preview.
struct FaceScanGuide {
  let step: Int
  var oval: CGRect {
    let width: CGFloat = step == 0 ? 0.62 : 0.56
    return CGRect(x:(1-width)/2,y:0.065,width:width,height:0.84)
  }
  var target: CGPoint {
    CGPoint(x:step == 1 ? 0.405 : step == 2 ? 0.595 : 0.5,y:0.56)
  }
}

struct FaceScanSequence {
  enum Prompt: String {
    case center = "Look straight ahead"
    case left = "Turn slightly to your left"
    case right = "Turn slightly to your right"
    case align = "Line up your nose with the green dot"
    case closer = "Move closer to fill the oval"
    case farther = "Move back until your head fits the oval"
    case steady = "Hold still"
    case processing = "Creating your avatar…"
  }

  static let radius: CGFloat = 0.076
  private(set) var count = 0
  private var since: Double?
  private var previous: Double?
  var prompt: Prompt { [.center,.left,.right,.processing][count] }
  var guide: FaceScanGuide { FaceScanGuide(step:count) }
  var target: CGPoint { guide.target }
  var progress: CGFloat {
    guard let since, let previous else { return 0 }
    return min(1,max(0,(previous-since)/0.38))
  }
  private(set) var instruction: Prompt = .center

  mutating func resetHold() {
    since = nil
    previous = nil
    instruction = prompt
  }

  mutating func accept(yaw: Float, nose: CGPoint, time: Double, eyeSpan: CGFloat? = nil) -> Bool {
    guard count < 3 else { return false }
    // Check framing in the displayed crop, including on devices with a
    // different camera field of view. A turn shortens the projected span.
    if let eyeSpan {
      let width = eyeSpan / CGFloat(cos(yaw))
      if !width.isFinite || width < 0.135 || width > 0.30 {
        resetHold()
        instruction = width > 0.30 ? .farther : .closer
        return false
      }
    }
    let angled = count == 0 ? abs(yaw) < 0.16 :
      (0.22...0.62).contains(count == 1 ? -yaw : yaw)
    guard angled else { resetHold(); return false }
    guard hypot(nose.x-target.x,nose.y-target.y) <= Self.radius else {
      resetHold()
      instruction = .align
      return false
    }
    if let previous, time-previous > 0.22 { resetHold() }
    previous = time
    instruction = .steady
    guard let since else { since = time; return false }
    guard time-since >= 0.38 else { return false }
    count += 1
    resetHold()
    return true
  }
}

/// The atlas measures distance from the eyes in units of eye separation.
/// Keep camera shadows and feature outlines off animated surfaces.
enum FacePigment {
  static func smooth(_ value: Float, _ low: Float, _ high: Float) -> Float {
    let t = min(1,max(0,(value-low)/(high-low)))
    return t*t*(3-2*t)
  }

  static func coverage(x: Float, down: Float) -> Float {
    let side = abs(x)
    let outline = smooth(down,-0.84,-0.46) * (1-smooth(down,1.18,1.53))
      * (1-smooth(side,0.64,0.99))
    let socket = (1-smooth(abs(side-0.5),0.27,0.45)) * (1-smooth(abs(down+0.04),0.15,0.31))
    let nose = (1-smooth(side,0.24,0.40)) * (1-smooth(abs(down-0.62),0.20,0.38))
    let lips = (1-smooth(side,0.43,0.62)) * (1-smooth(abs(down-1.08),0.22,0.37))
    return outline*(1-max(socket,nose,lips))
  }
}
