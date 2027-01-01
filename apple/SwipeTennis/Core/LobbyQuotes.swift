import Foundation
import simd

enum LobbyMove: String, CaseIterable {
  case autograph, racketTaps, interview

  var duration: Double {
    switch self { case .autograph: 7.2; case .racketTaps: 5.6; case .interview: 6.5 }
  }

  /// Remember the moves already shown in this round across app launches.
  static func next(in defaults: UserDefaults = .standard) -> Self {
    let key = "lobbyMovesShown"
    var shown = (defaults.stringArray(forKey: key) ?? []).compactMap(Self.init(rawValue:))
    var options = allCases.filter { !shown.contains($0) }
    if options.isEmpty {
      // Start a new round without repeating the last move of the old one.
      options = allCases.filter { $0 != shown.last }
      shown.removeAll()
    }
    let move = options.randomElement()!
    shown.append(move)
    defaults.set(shown.map(\.rawValue), forKey: key)
    return move
  }
}

struct LobbyQuotes {
  private var previous: Int?

  mutating func next(for athlete: AthleteModel) -> String {
    // Exclude the same words even when switching between voices.
    let options = (1...7).filter { $0 != previous }
    let index = options.randomElement()!
    previous = index
    let voice = athlete.isWoman ? "female" : "male"
    return "lobby-\(voice)-\(index)"
  }
}

/// A sampled mouth shape. Amplitude alone can't distinguish "ball" from
/// "feel", or close both lips on a voiced M.
struct LobbyMouth: Sendable {
  var jaw: Float = 0
  var round: Float = 0

  static func metered(_ power: Float) -> Self {
    let t = min(1,max(0,(power+36)/22))
    let sound = t*t*(3-2*t)
    return Self(jaw:0.72*sound,round:0.32*sound*(1.16-sound))
  }
}

struct LobbySpeechTrack {
  private struct Cue {
    let start: Double
    let mouth: LobbyMouth
  }
  private let cues: [Cue]
  var duration: Double { cues.last?.start ?? 0 }

  init?(recording: String, duration: Double) {
    guard let line = LobbyPhonemes.lines[recording] else { return nil }
    cues = line.split(separator:" ").compactMap { token in
      let digits = token.prefix(while:{ $0.isNumber })
      guard let tick = Double(digits) else { return nil }
      let shape: LobbyMouth
      switch token.dropFirst(digits.count) {
      case "SIL", "B", "M", "P": shape = .init()
      case "F", "V": shape = .init(jaw:0.07)
      case "S", "Z", "T", "D", "N", "TH", "DH": shape = .init(jaw:0.14)
      case "SH", "ZH", "JH", "CH": shape = .init(jaw:0.22,round:0.54)
      case "W", "UW": shape = .init(jaw:0.29,round:0.96)
      case "OW", "OY", "AO": shape = .init(jaw:0.63,round:0.78)
      case "R", "ER": shape = .init(jaw:0.37,round:0.43)
      case "IY", "IH": shape = .init(jaw:0.40)
      case "EY", "EH", "AH": shape = .init(jaw:0.67)
      case "AA", "AY", "AE", "AW": shape = .init(jaw:0.92)
      default: shape = .init(jaw:0.31)
      }
      return Cue(start:tick/100,mouth:shape)
    }
    // Fall back to metering if the recording is replaced without realigning.
    guard cues.count > 1, abs(self.duration-duration) < 0.045 else { return nil }
  }

  func sample(at time: Double, power: Float) -> LobbyMouth {
    guard time >= 0, time < duration, power > -54,
          let i = cues.lastIndex(where:{ $0.start <= time }) else { return .init() }
    let cue = cues[i]
    let remaining = cues[i+1].start-time
    let elapsed = time-cue.start
    // Cross-fade around each boundary, leaving the midpoint of even
    // short consonants intact. The shape is a function of playback time.
    let j = elapsed < remaining ? i : i+1
    var shape = cue.mouth
    if j > 0, j < cues.count-1 {
      let boundary = cues[j].start
      let width = min(0.036,0.45*min(boundary-cues[j-1].start,cues[j+1].start-boundary))
      if width > 0 && abs(time-boundary) < width {
        let x = Float(0.5 + 0.5*(time-boundary)/width)
        let t = x*x*(3-2*x)
        let a = cues[j-1].mouth, b = cues[j].mouth
        shape = LobbyMouth(jaw:a.jaw+(b.jaw-a.jaw)*t,round:a.round+(b.round-a.round)*t)
      }
    }
    let intensity = min(1,max(0,(power+54)/20))
    shape.jaw *= intensity*(0.72+0.28*LobbyMouth.metered(power).jaw/0.72)
    shape.round *= intensity
    return shape
  }
}

// The speech clock belongs to the recording. It can outlast a complete
// autograph or racket loop. The blink clock continues between lines.
struct LobbyExpression {
  var jaw: Float = 0
  var round: Float = 0
  var smile: Float = 0
  var blink: Float = 0
  var speaking = false

  static func sample(elapsed: Double, power: Float?, afterLine: Double?) -> Self {
    sample(elapsed:elapsed,mouth:power.map(LobbyMouth.metered),afterLine:afterLine)
  }

  static func sample(elapsed: Double, mouth: LobbyMouth?, afterLine: Double?) -> Self {
    func ease(_ x: Double) -> Float {
      let u = Float(max(0,min(1,x)))
      return u*u*(3-2*u)
    }
    func blink(_ time: Double) -> Float {
      ease((time+0.095)/0.085)*(1-ease((time-0.080)/0.145))
    }
    let t = elapsed.truncatingRemainder(dividingBy:12.8)
    var face = Self()
    face.blink = max(blink(t-1.84),blink(t-5.52),blink(t-10.27))
    if let mouth {
      face.speaking = true
      face.jaw = mouth.jaw
      face.round = mouth.round
    } else if let end = afterLine {
      face.jaw = 0
      face.smile = ease(end/0.42)*(1-ease((end-1.55)/1.22))
      if end < 0.78 { face.blink = blink(end-0.19) }
    }
    return face
  }
}

/// Sara's lobby gestures share the prop clock. Sample analytically so a
/// replayed bounce, a reduced-motion still and a live gesture agree.
enum SaraLobbyMotion {
  static func ease(_ t: Float, _ start: Float, _ end: Float) -> Float {
    let u = min(1,max(0,(t-start)/(end-start)))
    return u*u*u*(10+u*(6*u-15))
  }

  static func microphone(_ t: Float) -> Float {
    ease(t,0.03,0.89)*(1-ease(t,5.46,6.45))
  }

  static func follow(_ pose: inout AthletePose, move: LobbyMove, time t: Float) {
    func arc(_ start: Float, _ peak: Float, _ end: Float) -> Float {
      ease(t,start,peak)*(1-ease(t,peak,end))
    }
    let phase = t*(2 * Float.pi/Float(move.duration))
    let turn, dip: Float
    switch move {
    case .interview:
      // The ribs turn first, then the upper arm, forearm and fingers.
      // Elbow and hand follow curved paths of constant segment length.
      let lift = arc(0.86,1.89,3.16)
      let open = arc(1.04,2.04,3.29)
      let release = arc(1.22,2.19,3.39)
      turn = 0.015*arc(0.68,1.74,3.04)-0.009*microphone(t)
      dip = 0.004*lift-0.005*microphone(t)
      let upper = pose[.leftElbow]-pose[.leftShoulder]
      let lower = pose[.leftHand]-pose[.leftElbow]
      let raise = simd_quatf(angle:0.34*lift,axis:simd_normalize([1,0,-0.42]))
      let fold = simd_quatf(angle:1.15*open,axis:[1,0,0])
      let sweep = simd_quatf(angle:-0.23*release+0.04*sin(2*phase),axis:[0,1,0])
      pose[.leftElbow] = pose[.leftShoulder]+raise.act(upper)
      pose[.leftHand] = pose[.leftElbow]+sweep.act(fold.act(lower))
      pose.fingerCurl.x -= 0.12*release
    case .autograph:
      turn = -0.013*arc(0,1.55,3.72)+0.016*arc(3.83,4.61,6.35)
      dip = 0.005*arc(0.15,1.65,3.73)+0.009*arc(3.87,4.58,5.89)
    case .racketTaps:
      turn = -0.014*arc(1.51,3.16,4.65)+0.012*arc(4.28,4.85,5.54)
      dip = 0.007*arc(0.53,0.93,1.32)+0.007*arc(1.29,1.67,2.05)
    }
    // Keep the hands on their targets. Carry each elbow partway with the
    // shoulder while crossing the body, and fully for an unoccupied arm.
    let offset = CourtPoint3D(0,dip+0.002*sin(2*phase),turn+0.003*sin(phase))
    pose[.leftShoulder] += offset
    pose[.rightShoulder] -= offset
    pose[.rightElbow] -= offset*0.53
    if move == .interview {
      pose[.leftElbow] += offset
      pose[.leftHand] += offset
    } else {
      pose[.leftElbow] += offset*0.53
    }
  }
}

/// Home lobby only. The eyes acquire a target before the head turns.
/// Use clip time for prop contacts and continuous time for small refixations.
enum RaulLobbyMotion {
  private static func ease(_ x: Float) -> Float {
    let t = min(1,max(0,x))
    return t*t*(3-2*t)
  }

  static func settle(_ p: inout AthletePose, move: LobbyMove, time t: Float) {
    func weight(_ a: Float, _ b: Float, _ c: Float, _ d: Float, lag: Float) -> Float {
      ease((t-a-lag)/(b-a))*(1-ease((t-c-lag)/(d-c)))
    }
    func load(_ lag: Float) -> Float {
      switch move {
      case .autograph: return -weight(0.04,0.94,2.75,3.66,lag:lag)+0.74*weight(3.73,4.43,4.94,6.41,lag:lag)
      case .interview: return -weight(0.14,1.18,2.38,3.67,lag:lag)+0.53*weight(3.73,4.93,5.25,6.26,lag:lag)
      case .racketTaps: return weight(0.18,1.15,3.44,4.51,lag:lag)-0.63*weight(4.43,4.90,5.01,5.44,lag:lag)
      }
    }
    let hip = load(0), chest = load(0.12)
    let lean: Float = move == .autograph ? -0.018*weight(0.17,0.96,2.78,3.74,lag:0) : -0.005*abs(chest)
    for j in [BodyJoint.leftHip,.rightHip] { p[j].x += 0.015*hip }
    // Carry both hands and any prop together. The feet stay planted and
    // the knee solver below the stance pass uses the translated hips.
    let follow = CourtPoint3D(0.020*chest, -0.004*chest*chest, lean)
    for j in [BodyJoint.leftShoulder,.rightShoulder,.head,.leftElbow,.rightElbow,
              .grip,.leftHand,.strings,.racketEdge] { p[j] += follow }
    p[.rightShoulder] += [0,-0.006*chest,0.010*chest]
    p[.leftShoulder] += [0,0.006*chest,-0.010*chest]
    p[.rightHip].z -= 0.003*hip
    p[.leftHip].z += 0.003*hip
  }

  // Keep the pelvis over the planted shoes. The hand targets retain the
  // timing of the autograph, interview and bounce sequence.
  static func align(_ p: inout AthletePose, move: LobbyMove) {
    let hips = (p[.rightHip]+p[.leftHip])*0.5
    let chest = (p[.rightShoulder]+p[.leftShoulder])*0.5
    let center = CourtPoint3D(0.30*hips.x,0.964,0.004)
    let stack = center + CourtPoint3D((chest.x-hips.x)*0.24,0.50+0.002*p.recoveryBreath,
                                     move == .autograph ? -0.014 : -0.004)
    let tilt = (p[.rightShoulder]-p[.leftShoulder])*0.5
    let half = CourtPoint3D(0.185,max(-0.004,min(0.004,tilt.y*0.15)),
                           max(-0.006,min(0.006,tilt.z*0.18)))
    p[.leftHip] = center + [-0.10,0.0022,0]
    p[.rightHip] = center + [0.10,-0.0022,0]
    p[.leftShoulder] = stack-half
    p[.rightShoulder] = stack+half
    p[.head] += stack-chest
  }

  // The ball stays cupped during this pause. Enter and leave at the
  // authored first pose so the cached bounce times are unchanged.
  static let pause = 7.2
  static func restWeight(_ elapsed: Double) -> Float {
    ease(Float(min(elapsed,pause-elapsed))/0.86)
  }

  // Enlarge the drawing surface behind the portrait shortcuts. Compensate
  // in the lens and target so the original headroom and scale stay fixed.
  static let portraitScale: Float = 1.26

  static func stageScale(move: LobbyMove, landscape: Bool) -> Float {
    !landscape && move != .racketTaps ? portraitScale : 1
  }

  // One home-stage lens across the roster. Only the tap lane mirrors
  // with the off-side bounce. Player height and stance stay anatomical.
  static func camera(aspect: Float, move: LobbyMove, heightScale: Float = 1,
                     leftHanded: Bool = false) -> PlayerCamera {
    let taps = move == .racketTaps
    let side: Float = taps && leftHanded ? -1 : 1
    let width = max(0.1,aspect*heightScale)
    let distance = max(PlayerCamera.lobbyDistance,1.80/width)
    let fit = min(1,width*distance/(0.70*PlayerCamera.lobbyDistance))
    let half = tan(PlayerCamera.lobbyFieldOfView * Float.pi/360)/((taps ? 1 : 1.65)*fit)
    let drop = (heightScale-1)*half*distance
    let target = CourtPoint3D(taps ? side*0.096 : 0,(taps ? 0.92 : 1.185)-drop,0)
    let yaw: Float = side*0.10
    let eye = target+CourtPoint3D(sin(yaw)*distance,0.30,-cos(yaw)*distance)
    return PlayerCamera(eye:eye,target:target,verticalFOV:360/Float.pi*atan(half*heightScale))
  }

  static func lowerRacket(_ p: inout AthletePose, by weight: Float) {
    guard weight > 0 else { return }
    let hand = p[.grip]
    let shaft = p[.strings]-hand
    guard simd_length_squared(shaft) > 0.000001 else { return }
    p.lobbyTap?.rest = weight
    // Let the hoop trail the hand. A shaft parallel to the hanging
    // forearm requires a sharp bend to keep the fingers on the handle.
    let down = simd_normalize(CourtPoint3D(0.38,-0.58,0.72))
    let rotation = simd_slerp(simd_quatf(real:1,imag:.zero),
                             simd_quatf(from:simd_normalize(shaft),to:down),weight)
    let grip = hand+(CourtPoint3D(0.30,0.98,-0.11)-hand)*weight
    for joint in [BodyJoint.strings,.racketEdge] { p[joint] = grip+rotation.act(p[joint]-hand) }
    p[.grip] = grip
    p[.leftHand] += (CourtPoint3D(-0.29,0.996,-0.146)-p[.leftHand])*weight
    p[.leftElbow] += (CourtPoint3D(-0.246,1.206,0.018)-p[.leftElbow])*weight
    p.gaze += (SIMD2<Float>(0.018,-0.012)-p.gaze)*weight
    p.eyeTarget = (p.eyeTarget ?? p.gaze)*(1-weight)+p.gaze*weight
  }

  static func look(_ p: inout AthletePose, move: LobbyMove, time t: Float, elapsed: Float) {
    func beat(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
      ease((t-a)/(b-a))*(1-ease((t-c)/(d-c)))
    }
    var target = p.eyeTarget ?? p.gaze
    let relaxed: Float
    switch move {
    case .autograph:
      let sign = beat(0.15,0.96,2.92,3.64), toss = beat(4.13,4.78,5.04,5.92)
      p.gaze.y += -0.17*sign+0.061*toss
      p.gaze.x += 0.035*toss
      let pen = 0.027*sign*sin(6.6*t)
      target.x += pen
      relaxed = 1-max(sign,toss)
    case .racketTaps:
      let hold = beat(0.04,0.53,1.98,2.56)
      let lift = beat(1.82,2.52,4.02,4.76)
      let catchBall = beat(4.16,4.84,4.97,5.54)
      // Focus low on the first two bounces, then follow the airborne
      // lifts with the eyes instead of bobbing the whole head.
      let up = beat(2.73,3.02,3.09,3.36)+beat(3.39,3.68,3.73,4.02)+beat(4.04,4.41,4.51,4.93)
      p.gaze += [0.087*hold+0.077*lift-0.055*catchBall,-0.119*hold-0.095*lift-0.18*catchBall]
      let track = beat(0,0.29,4.14,4.72)
      target = [0.036+0.219*track-0.121*catchBall,-0.021-0.394*track+0.216*lift+0.146*up-0.36*catchBall]
      relaxed = 1-max(track,catchBall)
    case .interview:
      let aside = beat(3.64,3.84,4.27,4.51)
      let follow = beat(3.78,4.19,4.36,4.91)
      p.gaze += [-0.074*follow,-0.024*follow]
      target.x -= 0.14*aside
      relaxed = 1-aside
    }
    let breath = sin(1.64*elapsed+0.21*sin(elapsed))
    p.gaze += SIMD2<Float>(0.009*sin(elapsed*1.17),0.011*breath)*relaxed
    // Short fixations only while free of the pen, ball or interviewer.
    let check = beat(0.68,0.77,1.23,1.35)
    let returnLook = beat(3.06,3.18,3.49,3.63)
    target += SIMD2<Float>(0.043*check-0.027*returnLook,-0.014*check)*relaxed
    p.eyeTarget = target
    p.smile *= SIMD2<Float>(0.72+0.055*breath,0.67+0.038*sin(1.64*elapsed-0.35))
  }
}

extension PlayerCamera {
  static let lobbyDistance: Float = 3.98
  static let lobbyFieldOfView: Float = 34
}

/// The locker changes the view around one standing player. Neither the
/// camera angle nor the wardrobe feeds back into the pose.
enum RaulLocker {
  static let mark = CourtPoint3D(4.115,0,24.6)
  static let period = 7.2


  /// A quiet standing loop independent of the leaning autograph animation.
  /// The shoe marks stay fixed while the pelvis transfers weight between them.
  static func stance(phase: Float) -> AthletePose {
    var pose = AthletePose()
    let transfer = sin(phase)
    let breath = sin(2*phase-0.35)
    let hips = CourtPoint3D(0.009*transfer,0.964,0.004)
    let chest = hips + CourtPoint3D(-0.002*transfer,0.50+0.002*breath,0)
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    for right in [false,true] {
      let sign: Float = right ? 1 : -1
      // The native left chain is about five millimetres longer.
      let hip = hips + CourtPoint3D(0.10*sign,sign*(0.0006*transfer-0.0022),0)
      let shoe = CourtPoint3D(0.135*sign,0.060,0.012*sign)
      let forward = CourtPoint3D(0.10*sign,0,-1)
      pose[right ? .rightShoe : .leftShoe] = shoe
      pose[right ? .rightHip : .leftHip] = hip
      pose[right ? .rightKnee : .leftKnee] = leg.hinge(from:hip,to:shoe,guide:hip+forward,fallback:forward,extensionLimit:0.998)
      pose[right ? .rightShoulder : .leftShoulder] = chest + CourtPoint3D(0.175*sign,-0.003*sign*transfer,0)
    }
    pose[.head] = chest + [0,0.19,-0.008]
    pose.soleHeading = [0.10,-0.10]
    pose.recoveryBreath = 0.15+0.14*breath
    return pose
  }

  static func camera(azimuth: Float, closeUp: Bool, detail: Bool, eyes: CourtPoint3D?) -> PlayerCamera {
    let direction = CourtPoint3D(sin(azimuth),0,-cos(azimuth))
    if closeUp {
      // Orbit the skull, not a point on the front of the face. This keeps
      // the crop stable when the user turns from profile to the back.
      let center = (eyes ?? mark+[0,1.71,-0.12])+CourtPoint3D(0,-0.024,0.086)
      return PlayerCamera(eye:center+direction*1.85+[0,0.024,0],target:center,verticalFOV:13)
    }
    let target = mark+[0,detail ? 1.13 : 0.92,0]
    // Use a narrower field of view for the clothing crop, without moving
    // the lens into the racket or magnifying the nearer arm.
    return PlayerCamera(eye:target+direction*PlayerCamera.lobbyDistance+[0,detail ? 0.09 : 0.30,0],
                        target:target,verticalFOV:detail ? 17 : PlayerCamera.lobbyFieldOfView)
  }

  static func expression(_ pose: inout AthletePose, time t: Float) {
    let phase = t*(2 * .pi / Float(period))
    let breath = sin(2*phase-0.35)
    func rise(_ start: Float, _ duration: Float) -> Float {
      let u = min(1,max(0,(t-start)/duration))
      return u*u*(3-2*u)
    }
    func blink(_ start: Float) -> Float {
      rise(start,0.064)-rise(start+0.090,0.126)
    }
    // Acquire a point just off camera and let the head catch up. The
    // second blink is lighter. All cues settle before the loop wraps.
    let aside = rise(1.24,0.10)-rise(3.08,0.13)
    let follow = rise(1.34,0.37)-rise(3.19,0.42)
    let down = rise(5.81,0.12)-rise(6.60,0.14)
    pose.gaze = [0.009+0.024*follow,-0.014+0.006*breath-0.010*down]
    pose.eyeTarget = pose.gaze+[0.018*aside-0.013*follow,-0.012*down]
    pose.blink = max(blink(3.02),blink(6.55)*0.96)
    let recognition = rise(3.27,0.54)-rise(4.38,1.06)
    pose.smile = SIMD2<Float>(0.25,0.22)*recognition
    pose.jawOpen = 0
    pose.lipRound = 0
    pose.portraitSpeech = 0
  }
}

/// Local directions for Raúl's lobby gestures. Interpolate the upper arm
/// and forearm separately so folding or straightening cannot flip the elbow.
struct RaulLobbyAction {
  typealias V = CourtPoint3D
  let move: LobbyMove
  let time: Float
  struct Arm {
    let upper, lower: V
    let supination: Float
  }

  private func ease(_ start: Float, _ end: Float) -> Float {
    let t = max(0,min(1,(time-start)/(end-start)))
    return t*t*(3-2*t)
  }

  private var prepareCatch: Float { ease(6.42,Float(LobbyMove.autograph.duration)) }

  func autographCup(release: Float) -> Float {
    1-ease(release-0.28,release)+prepareCatch
  }

  func arm(right: Bool, rest: Float) -> Arm? {
    let sign: Float = right ? 1 : -1
    let period = Float(move.duration)
    let phase = time*2*Float.pi / period
    var upper = V(0.164*sign,-1,0.022)
    var lower = V(0.164*sign,-1,-0.149+0.021*sin(phase))
    var roll: Float = 0
    func arc(_ a: V, _ b: V, _ t: Float) -> V {
      let start = simd_normalize(a)
      let turn = simd_quatf(from:start,to:simd_normalize(b))
      return simd_slerp(simd_quatf(real:1,imag:.zero),turn,t).act(start)
    }
    switch move {
    case .racketTaps:
      // The racket hand retains the five authored string contacts.
      guard !right else { return nil }
      let feed = ease(0,0.155)-ease(0.155,0.43)
      let reach = ease(0.06,0.31)-ease(0.31,0.75)
      let lift = (1-ease(0.25,0.91)+ease(3.96,4.78))*(1-rest)
      let catchLift = ease(4.18,4.86)-ease(4.86,5.54)
      upper = arc(upper,[-0.18+0.23*reach,-0.92,-0.38-0.16*reach],lift)
      lower = arc(lower,[0.52+0.15*reach,-0.28+0.42*feed-0.25*reach+0.12*catchLift,-0.91],lift)
      roll = (1-ease(0.20,0.70)+ease(4.10,4.81))*(1-0.52*rest)
    case .autograph:
      if right {
        // Lead with the elbow. The pen arrives as the wrist finishes
        // the arc, then leaves the ball before the arm drops.
        let lift = ease(0.13,0.80)-ease(2.92,3.65)
        let write = ease(0.23,0.84)-ease(2.80,3.52)
        let pen = ease(0.85,2.8)
        let stroke = sin(5*Float.pi*pen)*(1-pen)
        // Lead the tip onto the front of the ball. The elbow comes
        // back as the signature travels so the barrel clears the felt.
        upper = arc(upper,[0.23+0.02*pen,-0.82,-0.90+0.36*pen],lift)
        lower = arc(lower,[-0.73+0.18*pen,0.095+0.13*pen+0.031*stroke,-0.76],write)
      } else {
        let lift = ease(0,0.71)-ease(3.22,4.03)
        let toss = ease(4.03,4.76)-ease(4.91,5.89)
        upper = arc(upper,[-0.31,-0.91,-0.39],lift)
        lower = arc(lower,[0.70,-0.01,-0.72],lift)
        upper = arc(upper,[-0.20,-0.55,-0.83],toss)
        lower = arc(lower,[0.27,0.33,-0.91],toss)
        // Prepare the palm before the loop wraps, rather than flipping
        // from fingers-down to a fully open palm on the first frame.
        roll = 0.42*(1-ease(0,0.72)+prepareCatch)+ease(0,0.72)-ease(4.40,4.99)
      }
    case .interview:
      guard !right else { return nil } // microphone follows its handle
      upper = arc(upper,[-0.29,-1,-0.12],ease(1.15,1.86)-ease(2.07,2.76))
      lower = arc(lower,[0.14,-0.20,-1],ease(1.29,1.99)-ease(2.14,2.91))
      roll = 0.24*(ease(1.50,2.05)-ease(2.25,2.90))
    }
    return Arm(upper:simd_normalize(upper),lower:simd_normalize(lower),supination:roll)
  }
}
