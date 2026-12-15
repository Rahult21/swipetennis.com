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

  /// Map the generic skin's undeformed UV landmarks into a level portrait.
  /// All coordinates are in eye separations. This transform is transient.
  struct Registration {
    let brow, nose, mouth, chin: Float
    let noseWidth, mouthWidth, cheek: Float
    let mouthOffset, noseOffset: Float

    init?(brow: Float, nose: SIMD2<Float>, mouth: SIMD2<Float>, chin: Float,
          noseWidth: Float, mouthWidth: Float, cheek: Float) {
      guard (0.12...0.55).contains(brow), (0.48...1.12).contains(nose.y),
            (0.76...1.58).contains(mouth.y), mouth.y-nose.y > 0.16,
            (0.26...1.05).contains(chin-mouth.y), (0.35...0.86).contains(noseWidth),
            (0.46...1.26).contains(mouthWidth), (0.75...1.55).contains(cheek),
            abs(nose.x) < 0.18, abs(mouth.x) < 0.20 else { return nil }
      self.brow = brow
      self.nose = nose.y
      self.mouth = mouth.y
      self.chin = chin
      self.noseWidth = noseWidth
      self.mouthWidth = mouthWidth
      self.cheek = cheek
      noseOffset = nose.x
      mouthOffset = mouth.x
    }

    func source(x: Float, down: Float, mirrored: Bool = false) -> SIMD2<Float> {
      let side = abs(x)
      // Centre the lip seam and nasal base independently. Taper the
      // horizontal correction on the way out to the cheekbones.
      let nasal = (1-smooth(abs(down-0.86),0.08,0.40))*(1-smooth(side,0.25,0.66))
      let lips = (1-smooth(abs(down-1.26),0.08,0.36))*(1-smooth(side,0.47,0.82))
      let sign: Float = mirrored ? -1 : 1
      let sx = x*(1+smooth(side,0.50,0.95)*(cheek/1.12-1))
        + nasal*(sign*noseOffset+x*(noseWidth/0.58-1))
        + lips*(sign*mouthOffset+x*(mouthWidth/0.97-1))
      let sy: Float
      switch down {
      case ..<(-0.22): sy = down+0.22-brow
      case ..<0: sy = down*brow/0.22
      case ..<0.86: sy = down*nose/0.86
      case ..<1.26: sy = nose+(down-0.86)*(mouth-nose)/0.40
      default: sy = mouth+(down-1.26)*(chin-mouth)/0.56
      }
      return SIMD2(sx,sy)
    }

    static func coverage(x: Float, down: Float) -> Float {
      let side = abs(x)
      let outline = smooth(down,-0.90,-0.49)*(1-smooth(side,0.76,1.03))
        * (1-smooth(down,1.51-0.40*side*side,1.71-0.34*side*side))
      let eye = (1-smooth(abs(side-0.50),0.23,0.34))*(1-smooth(abs(down),0.115,0.19))
      let seam = (1-smooth(side,0.40,0.61))*(1-smooth(abs(down-1.26),0.082,0.19))
      let nostril = (1-smooth(side,0.25,0.39))*(1-smooth(abs(down-0.75),0.21,0.32))
      return outline*(1-max(eye,seam,nostril))
    }
  }

  // The tracked portrait fades above the bottom of the chin. Continue
  // facial hair over the generic man's skin island, including the underside
  // of the jaw. UV coordinates follow the curved mouth seam of CourtMan.
  static func beardCoverage(u: Float, v: Float, jawDensity: Float, upperDensity: Float) -> Float {
    let side = abs(v-0.48316)
    guard side < 0.094, u > 0.848, u < 0.981 else { return 0 }
    let along = smooth(side,0.005,0.082)
    let jaw = smooth(u,0.918-0.065*along,0.948-0.058*along)
    let lip = 0.903+0.005*min(1,side*side/0.00042)
    let upper = (1-smooth(abs(u-lip+0.014),0.001,0.009))*(1-smooth(side,0.016,0.031))
    let border = (1-smooth(side,0.053,0.094))*(1-smooth(u,0.953-0.022*along,0.981-0.024*along))
    return border*max(jaw*jawDensity,upper*upperDensity)
  }

  static func maleRow(forFemaleRow row: Int) -> Int {
    let down = Float(row)/255*3.4-1.2
    let adjusted = down + 0.17*smooth(down,0,0.98)
    return min(255,Int(((adjusted+1.2)*255/3.4).rounded()))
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
