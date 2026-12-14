import Foundation

/// Small, quantized offsets for the avatar. No camera coordinates or scan vertices.
struct PlayerFaceShape: Codable, Equatable, Sendable {
  let cheekWidth, jawWidth, chinLength, noseDepth: Int

  init?(vertices: [SIMD3<Float>]) {
    // ARKit face coordinates relative to the eyes, in units of eye spacing.
    var cheek: Float = 0, jaw: Float = 0, chin: Float = 0, nose: Float = 0
    for p in vertices where p.x.isFinite && p.y.isFinite && p.z.isFinite {
      let x = abs(p.x), down = -p.y
      if (0.2...0.6).contains(down) { cheek = max(cheek,x) }
      if (1.0...1.3).contains(down) { jaw = max(jaw,x) }
      if x < 0.25 { chin = max(chin,down) }
      if x < 0.18 && (0.18...0.8).contains(down) { nose = max(nose,p.z) }
    }
    guard (0.72...1.6).contains(cheek), (0.45...1.45).contains(jaw),
          (1.12...2.2).contains(chin), (0.23...1.1).contains(nose) else { return nil }
    func offset(_ value: Float, limit: Int) -> Int {
      max(-limit,min(limit,Int((value*62).rounded())))
    }
    cheekWidth = offset(cheek-1.08,limit:5)
    jawWidth = offset(jaw-0.88,limit:5)
    chinLength = offset(chin-1.62,limit:5)
    noseDepth = offset(nose-0.56,limit:4)
  }

  func fitted(_ point: SIMD3<Float>, eyes: SIMD3<Float>, spacing: Float) -> SIMD3<Float> {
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
    let projection = Float(noseDepth)*falloff(x,0.36)*falloff(p.y+0.45,0.44)
    return point + SIMD3(p.x < 0 ? -width*outer : width*outer,-length,-projection)*(0.001*front)
  }
}

/// Each accepted pose must be held briefly. Either cheek can come first.
struct FaceScanSequence {
  enum Prompt: String {
    case center = "Look straight at the camera"
    case turn = "Turn your head slightly to either side"
    case opposite = "Turn to the other side"
    case steady = "Hold still"
    case processing = "Creating your avatar…"
  }

  private(set) var count = 0
  private var firstTurn: Float = 0
  private var since: Double?
  private var direction: Float = 0
  var prompt: Prompt { [.center,.turn,.opposite,.processing][count] }

  mutating func resetHold() { since = nil }

  mutating func accept(yaw: Float, time: Double) -> Bool {
    let sign: Float = yaw > 0 ? 1 : -1
    let aligned = count == 0 ? abs(yaw) < 0.12 :
      (0.30...0.62).contains(abs(yaw)) && (count == 1 || sign != firstTurn)
    guard count < 3, aligned else { resetHold(); return false }
    if since == nil || (count > 0 && direction != sign) {
      since = time
      direction = sign
    }
    guard let since, time-since >= 0.35 else { return false }
    if count == 1 { firstTurn = sign }
    count += 1
    resetHold()
    return true
  }

  var instruction: Prompt { since == nil ? prompt : .steady }
}
