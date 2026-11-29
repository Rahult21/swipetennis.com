import Foundation
import simd

/// Fixed physics steps consume elapsed foreground time. A late display callback
/// can spread catch-up work over frames without slowing the remainder of a rally.
struct CourtFrameClock {
  private var advancedTo: TimeInterval?
  mutating func reset() { advancedTo = nil }
  mutating func advance(to now: TimeInterval) -> Double {
    guard let advancedTo, now >= advancedTo else { self.advancedTo = now; return 0 }
    let delta = min(0.25,now-advancedTo)
    self.advancedTo = advancedTo + delta
    return delta
  }
}

enum CoinFace: String, Codable { case heads = "Heads", tails = "Tails" }

extension TennisVenue {
  /// Horizontal breeze in court coordinates, shared by clothing and arena flags.
  func breeze(at seconds: Double, position: Vec) -> SIMD2<Float> {
    let t = Float(seconds), x = Float(position.x), z = Float(position.y)
    let bearing: Float
    switch self {
    case .harbor: bearing = 0.42
    case .lawn: bearing = 2.12
    case .mesa: bearing = -0.68
    case .night: bearing = 2.72
    }
    let phase = t*0.84 - x*0.12 - z*0.075
    let gust = 0.48 + 0.27*sin(phase) + 0.16*sin(phase*0.52+1.4)
    let ripple = 0.12*sin(t*4.7 + x*0.96 + z*0.42)
    let angle = bearing + 0.38*sin(phase*0.57)
    return SIMD2<Float>(cos(angle),sin(angle)) * (gust+ripple)
  }
}

extension AthletePose {
  mutating func applyBreeze(at seconds: Double, position: Vec, side: Int, venue: TennisVenue, reduceMotion: Bool) {
    guard !reduceMotion else { hemDrift = .zero; return }
    hemDrift = venue.breeze(at:seconds,position:position)*0.035
    let facing: Float = side == 0 ? 1 : -1
    hairSway += SIMD2<Float>(hemDrift.x,-hemDrift.y) * (facing*6.4)
  }
}

struct MatchCoinToss: Codable, Equatable {
  var call: CoinFace?
  var result: CoinFace?
  var server: Int?
  var guestDefers: Bool?
  var winner: Int? {
    guard let call, let result else { return nil }
    return call == result ? 0 : 1
  }
}

extension PracticeEngine {
  var openingToss: MatchCoinToss? { phase == .ready ? matchToss : nil }

  mutating func beginCoinToss(guestDefers: Bool = false) {
    guard phase == .ready, demo == nil, matchToss == nil else { return }
    matchToss = MatchCoinToss(guestDefers:guestDefers ? true : nil)
    for side in players.indices {
      let place = Vec(x: 4.0, y: Self.net + (side == 0 ? 1.03 : -1.03))
      players[side].pos = place
      players[side].destination = place
      players[side].velocity = .zero
    }
  }

  mutating func callCoin(_ face: CoinFace, side: Int, flip: () -> Bool = { Bool.random() }) {
    guard side == 0, let toss = openingToss, toss.call == nil else { return }
    matchToss?.call = face
    matchToss?.result = flip() ? .heads : .tails
  }

  var openingChooser: Int? {
    guard let winner = openingToss?.winner else { return nil }
    // The solo opponent and Cup guests on versions without a toss screen
    // defer their choice. Two current players can each win the decision.
    return settings.local && openingToss?.guestDefers != true ? winner : 0
  }

  mutating func chooseOpeningServe(_ serve: Bool, side: Int) {
    guard openingChooser == side, openingToss?.server == nil else { return }
    let server = serve ? side : 1 - side
    matchToss?.server = server
    scoring.chooseOpeningServer(server)
  }
}

enum TennisVenue: String, Codable, CaseIterable {
  case harbor = "Harbor Glass", mesa = "Copper Terraces", lawn = "Linden Gardens", night = "Midnight Pier"
  var surface: CourtSurface {
    switch self { case .harbor, .night: return .hard; case .mesa: return .clay; case .lawn: return .grass }
  }
  static func standard(_ surface: CourtSurface) -> Self {
    switch surface { case .grass: return .lawn; case .clay: return .mesa; case .hard: return .harbor }
  }
}

enum AthleteModel: String, CaseIterable { case man = "Man", woman = "Woman" }
enum TennisKit: String, CaseIterable { case crew = "Crew neck", polo = "Polo", sleeveless = "Sleeveless" }
enum KitColor: String, CaseIterable { case tide = "Lagoon", navy = "Midnight", ember = "Ember", violet = "Iris", white = "Chalk" }
enum KitProp: String, CaseIterable { case band = "Headband", visor = "Visor", plain = "None" }

extension PracticeSettings {
  var matchVenue: TennisVenue { venue.flatMap { $0.surface == surface ? $0 : nil } ?? .standard(surface) }
}

extension PointReplay {
  var finishingShot: PointReplay {
    guard let hit = strikes.last else { return self }
    // Keep the wind-up, but stop the clip from including an earlier contact.
    let lead = hit.preparation
    let afterPrevious = strikes.dropLast().last.map { $0.time + Self.tick } ?? 0
    let first = min(frames.count - 1, max(0, Int(ceil(max(afterPrevious, hit.time - lead) / Self.tick))))
    return suffix(from: first)
  }
}

/// Elapsed presentation time is independent of the simulation clock. The
/// contact window runs in half time. Longer flights use the remaining screen
/// time to reach their first bounce without cutting across a racket contact.
struct PointBroadcast {
  let celebration: WinnerCelebration?
  var reactionDuration: Double { celebration == nil ? 0 : 2 }
  static let shotDuration = 3.0
  var duration: Double { reactionDuration + Self.shotDuration }
  let start, contactEnd, end: Double
  init(_ shot: PointReplay, celebration: WinnerCelebration?) {
    self.celebration = celebration == .saluteCrowd ? nil : celebration
    let contact = shot.strikes.last?.time ?? 0
    start = max(0,contact-(shot.strikes.last?.preparation ?? 0.55))
    let landing = shot.lastShotBounceTime.map { $0+0.13 } ?? 0
    end = min(shot.duration,max(start+Self.shotDuration*PointReplay.speed,landing))
    contactEnd = min(end,contact+0.36)
  }
  func sourceTime(at elapsed: Double) -> Double {
    let u = clamp((elapsed-reactionDuration)/Self.shotDuration,0,1)
    let length = max(0,end-start)
    // Linear half-speed through the swing. When a long lob needs more time,
    // accelerate smoothly only in its flight; a short net fault slows to fit.
    let base = min(length,Self.shotDuration*PointReplay.speed)
    let extra = length-base
    let onset = min(0.80,(contactEnd-start)/max(base,PointReplay.tick))
    let after = max(0,(u-onset)/(1-onset))
    return start+base*u+extra*after*after*(3-2*after)
  }
}

/// A full left-right stride is 1.28 m. During stance the ankle moves back
/// at ground speed, so the planted foot stays in place as the hips pass it.
enum CourtWalk {
  static let hipHeight: Float = 0.966
  static let strideLength: Float = 1.28
  static func duration(_ distance: Double) -> Double {
    distance < 0.001 ? 0 : max(0.88, distance / 1.40 + 0.44)
  }

  static func travel(at seconds: Double, duration: Double) -> Double {
    guard duration > 0 else { return 1 }
    let t = clamp(seconds,0,duration), ramp = min(0.44,duration/2)
    if t < ramp { return t*t/(2*ramp*(duration-ramp)) }
    if t > duration-ramp { let left = duration-t; return 1-left*left/(2*ramp*(duration-ramp)) }
    return (t-ramp/2)/(duration-ramp)
  }

  static func pose(distance: Float, effort: Float, yaw: Float, side: Int, at root: CourtPoint3D) -> AthletePose {
    let cycle = distance/strideLength
    let angle = 2 * Float.pi * (cycle-0.04)
    let beat = sin(angle), support = cos(angle)
    let pelvis = CourtPoint3D(-0.024*beat,hipHeight-0.076*support*support*effort,0)
    let hips = simd_quatf(angle:0.075*support*effort,axis:[0,1,0])
    let chest = simd_quatf(angle:-0.10*support*effort,axis:[0,1,0])
    var p = AthletePose()
    let center = CourtPoint3D(pelvis.x*effort,pelvis.y,0)
    let shoulders = center + CourtPoint3D(-center.x*0.36,0.49,-0.025*effort)
    p[.head] = shoulders + [0,0.19,-0.015]
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    for i in 0...1 {
      let right = i == 1, sign: Float = right ? 1 : -1
      let hip: BodyJoint = right ? .rightHip : .leftHip, knee: BodyJoint = right ? .rightKnee : .leftKnee
      let ankle: BodyJoint = right ? .rightShoe : .leftShoe
      let shoulder: BodyJoint = right ? .rightShoulder : .leftShoulder
      let elbow: BodyJoint = right ? .rightElbow : .leftElbow, hand: BodyJoint = right ? .grip : .leftHand
      let phase = (cycle+Float(i)*0.5).truncatingRemainder(dividingBy:1)
      let swing = max(0,(phase-0.60)/0.40)
      let advance = swing*swing*(3-2*swing)
      let footLead = (0.30-phase+advance)*strideLength
      p[hip] = center + hips.act([sign*0.10,sign*0.009*beat*effort,0])
      p[ankle] = [sign*0.108,0.060+0.084*sin(.pi*swing)*effort,-footLead*effort]
      p.footRoll[i] = effort * (0.34*Float(StrokeAnimation.ease(Double((phase-0.35)/0.25)))*(1-swing)
        - 0.12*(1-Float(StrokeAnimation.ease(Double(phase/0.12)))) - 0.12*swing)
      p[knee] = leg.hinge(from:p[hip],to:p[ankle],guide:p[hip]+[sign*0.06,-0.3,-1],fallback:[0,0,-1])
      p[shoulder] = shoulders + chest.act([sign*0.18,0,0])
      let arm = footLead*effort
      p[elbow] = p[shoulder]+[sign*0.040,-0.274,0.035+0.24*arm]
      p[hand] = p[elbow]+[sign*0.018,-0.238,-0.075+0.24*arm]
    }
    let shaft = simd_normalize(CourtPoint3D(0.34,-0.88,0.28))
    p[.strings] = p[.grip]+shaft*0.49
    p[.racketEdge] = p[.strings]+simd_normalize(simd_cross(shaft,[0,0,-1]))*0.132
    let rotation = simd_quatf(angle:yaw,axis:[0,1,0])
    for joint in BodyJoint.allCases { p[joint] = root+rotation.act(p[joint]) }
    p.walking = true
    p.soleHeading = SIMD2(repeating:yaw-(side == 0 ? 0 : .pi))
    return p
  }
}

/// Sample the walk on demand so ending a match never has to synthesize a
/// second recording on the game thread. Distance drives both pace and gait.
struct MatchHandshake {
  enum Greeting {
    case thanks, reply
    var words: String {
      switch self {
      case .thanks: return "Good match. Thanks for playing."
      case .reply: return "Well played. See you next time."
      }
    }
    var start: Double { self == .thanks ? 0.27 : 2.05 }
    var end: Double { self == .thanks ? 2.05 : 3.95 }
  }
  let starts: [Vec]
  let ball: CourtPoint3D
  let venue: TennisVenue
  let startTime: Double
  let firstSpeaker: Int
  private let walks: [Double]
  let arrival: Double
  var duration: Double { arrival + MatchCeremony.duration }

  init(starts: [Vec], ball: CourtPoint3D, venue: TennisVenue = .harbor, startTime: Double = 0, firstSpeaker: Int = 0) {
    self.starts = starts
    self.ball = ball
    self.venue = venue
    self.startTime = startTime
    self.firstSpeaker = firstSpeaker
    walks = starts.enumerated().map { side, start in
      let distance = start.distance(to: Self.place(side))
      return CourtWalk.duration(distance)
    }
    arrival = walks.max() ?? 0
  }

  private static func place(_ side: Int) -> Vec {
    let sign: Double = side == 0 ? 1 : -1
    return Vec(x: 4.115-sign*0.14, y: PracticeEngine.net+sign*0.54)
  }

  func frame(at seconds: Double) -> RallyFrame {
    RallyFrame(near: pose(0, at: seconds), far: pose(1, at: seconds), ball: ball)
  }

  func greeting(at seconds: Double) -> (speaker: Int, line: Greeting)? {
    let t = seconds-arrival
    if (Greeting.thanks.start..<Greeting.thanks.end).contains(t) { return (firstSpeaker,.thanks) }
    if (Greeting.reply.start..<Greeting.reply.end).contains(t) { return (1-firstSpeaker,.reply) }
    return nil
  }

  func camera(at seconds: Double, aspect: Float, reduceMotion: Bool) -> PlayerCamera {
    let close = MatchCeremony.camera(seconds: max(0,seconds-arrival), aspect: aspect, reduceMotion: reduceMotion)
    guard seconds < arrival else { return close }
    let center = CourtPoint3D(4.115,0.9,Float(PracticeEngine.net))
    var wide = PlayerCamera(eye: center+[14,7.2,6.0], target:center, verticalFOV:48)
    for foot in starts {
      wide = wide.including(foot.world(height:1.9),aspect:aspect,margin:1.20)
        .including(foot.world(),aspect:aspect,margin:1.20)
    }
    if reduceMotion { return wide }
    let blend = Float(StrokeAnimation.ease(seconds/max(0.001,arrival)))
    var camera = PlayerCamera(eye:wide.eye+(close.eye-wide.eye)*blend,
      target:wide.target+(close.target-wide.target)*blend,
      verticalFOV:wide.verticalFOV+(close.verticalFOV-wide.verticalFOV)*blend)
    for (side,start) in starts.enumerated() {
      let from = start.world(), to = Self.place(side).world()
      let u = Float(CourtWalk.travel(at:seconds,duration:walks[side]))
      let root = from+(to-from)*u
      for offset: CourtPoint3D in [[-0.34,0,-0.48],[0.34,0,0.48],[0,1.85,0]] {
        camera = camera.including(root+offset,aspect:aspect,margin:1.05)
      }
    }
    return camera
  }

  private func pose(_ side: Int, at seconds: Double) -> AthletePose {
    let sign: Float = side == 0 ? 1 : -1
    let start = starts[side].world(), end = Self.place(side).world()
    let u = Float(CourtWalk.travel(at:seconds,duration:walks[side]))
    let delta = end-start, distance = simd_length(delta)
    let t = seconds-arrival
    let depart = Float(CourtWalk.travel(at:t-4.12,duration:CourtWalk.duration(2.8)))
    let root = start + delta*u + CourtPoint3D(2.8*depart,0,0)
    let facing: Float = side == 0 ? 0 : .pi
    let heading = distance > 0.01 ? atan2(-sign*delta.x,-sign*delta.z) : 0
    let inward = heading*Float(StrokeAnimation.ease(Double(distance*(1-u))/0.55))
    let turn = Float(StrokeAnimation.ease((t-3.82)/0.67))
    let yaw = facing+inward-sign*turn*(.pi/2)
    let travelled = depart > 0 ? 2.8*depart : distance*u
    let remaining = depart > 0 ? 2.8*(1-depart) : distance*(1-u)
    let effort = min(1,min(travelled,remaining)/0.34)
    var body = CourtWalk.pose(distance:travelled,effort:effort,yaw:yaw,side:side,at:root)
    body.sampleTime = startTime+seconds
    let reach = Float(StrokeAnimation.ease((t-0.10)/0.47)*(1-StrokeAnimation.ease((t-2.14)/0.41)))
    let meet = CourtPoint3D(4.115,1.19+0.026*sin(Float(t-0.55)*13),Float(PracticeEngine.net))
    if reach > 0 {
      let across = simd_normalize(body[.rightHip]-body[.leftHip])
      body[.grip] += (meet-body[.grip])*reach
      let arm = LimbGeometry(upper:0.34,lower:0.34)
      let pole = across*0.43-simd_cross([0,1,0],across)
      body[.rightElbow] = arm.hinge(from:body[.rightShoulder],to:body[.grip],guide:body[.rightShoulder]+pole,fallback:pole)
    }
    body.fingerCurl = [0.92,0.25+0.35*reach]
    body.smile = SIMD2(repeating:0.34+0.54*reach)
    if let greeting = greeting(at:seconds) {
      let lineTime = t-greeting.line.start
      let envelope = Float(StrokeAnimation.ease(lineTime/0.14)
        * (1-StrokeAnimation.ease((t-greeting.line.end+0.20)/0.20)))
      // The speaker mouths the caption while the other player acknowledges
      // it. They keep their eyes on each other until both have finished.
      let speaking = greeting.speaker == side
      let nod = speaking ? 0 : Float(StrokeAnimation.ease((lineTime-0.36)/0.21)
        * (1-StrokeAnimation.ease((lineTime-0.57)/0.27)))
      body.jawOpen = speaking ? envelope*(0.10+0.18*abs(sin(Float(lineTime)*10.3))) : 0
      body.gaze = [0.18*envelope,-0.025*envelope-0.23*nod]
      body[.head] += [0,-0.012*nod,-sign*0.010*nod]
    }
    body.applyBreeze(at:startTime+seconds,position:root.courtPosition,side:side,venue:venue,reduceMotion:false)
    return body
  }
}
