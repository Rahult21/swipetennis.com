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
  func wind(at seconds: Double, position: Vec) -> (bearing: Float, strength: Float) {
    let t = Float(seconds), x = Float(position.x), z = Float(position.y)
    let bearing: Float
    switch self {
    case .harbor: bearing = 0.42
    case .lawn: bearing = 2.12
    case .mesa: bearing = -0.68
    case .night: bearing = 2.72
    }
    let phase = t*0.84 - x*0.12 - z*0.075
    // A gust crosses the court, swells, then dies. Local eddies vary
    // with position so two players feel the same front at different times.
    let pulse = max(0,sin(phase*0.50+0.7)+0.23*sin(phase*0.31))
    let gust = min(1, pulse*pulse) * (0.82 + 0.16*sin(phase*1.7))
    let ripple = 0.12*sin(t*4.7 + x*0.96 + z*0.42)
    let angle = bearing + 0.38*sin(phase*0.57)
    return (angle,gust*(1+ripple))
  }

  func breeze(at seconds: Double, position: Vec) -> SIMD2<Float> {
    let wind = wind(at:seconds,position:position)
    return SIMD2<Float>(cos(wind.bearing),sin(wind.bearing))*wind.strength
  }
}

extension AthletePose {
  mutating func applyBreeze(at seconds: Double, position: Vec, side: Int, venue: TennisVenue, reduceMotion: Bool) {
    sampleTime = seconds
    guard !reduceMotion else {
      hemDrift = .zero; hairWind = .zero; hairTipWind = .zero; hemRipple = .zero
      return
    }
    hemDrift = venue.breeze(at:seconds,position:position)*0.035
    hairWind = venue.breeze(at:seconds-0.17,position:position)
    hairTipWind = venue.breeze(at:seconds-0.36,position:position)
    let strength = simd_length(hemDrift)
    // Carry the ripple with the recorded pose so pause, scrubbing and slow
    // motion sample the same loose edge on both sides of the body.
    let t = Float(seconds)*6.4-Float(position.x)*0.35-Float(position.y)*0.19
    hemRipple = SIMD2<Float>(sin(t)+0.28*sin(t*1.67),sin(t-1.4)+0.28*sin(t*1.67-1.0))*strength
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

enum AthleteModel: String, CaseIterable {
  case woman = "Woman", mara = "Mara", iconPlayer = "Icon player"
  case man = "Man", ilan = "Ilan", nico = "Nico"

  var displayName: String {
    switch self {
    case .woman: return "Asha"
    case .man: return "Theo"
    default: return rawValue
    }
  }
  var isWoman: Bool { self == .woman || self == .mara || self == .iconPlayer }
  var meshName: String {
    switch self {
    case .woman: return "CourtWoman"
    case .mara: return "CourtMara"
    case .iconPlayer: return "CourtIconPlayer"
    case .man: return "CourtMan"
    case .ilan: return "CourtIlan"
    case .nico: return "CourtNico"
    }
  }
}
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

/// Walk between fixed footprints, including the first push-off and final gathering step.
enum CourtWalk {
  static let hipHeight: Float = 0.966
  static let strideLength: Float = 1.20
  static func duration(_ distance: Double) -> Double {
    distance < 0.001 ? 0 : max(0.88, distance / 1.25 + 0.44)
  }

  static func travel(at seconds: Double, duration: Double) -> Double {
    guard duration > 0 else { return 1 }
    let t = clamp(seconds,0,duration), ramp = min(0.44,duration/2)
    if t < ramp { return t*t/(2*ramp*(duration-ramp)) }
    if t > duration-ramp { let left = duration-t; return 1-left*left/(2*ramp*(duration-ramp)) }
    return (t-ramp/2)/(duration-ramp)
  }

  static func pose(distance: Float, total: Float, travelYaw: Float, side: Int, at root: CourtPoint3D,
                   headingAt: (Float) -> Float) -> AthletePose {
    let stride = total > 0 ? 2*total/max(1,(2*total/strideLength).rounded(.up)) : strideLength
    let effort = max(0,min(1,min(distance,total-distance)/0.28))
    let cycle = distance/stride+0.30
    let angle = 2 * Float.pi * (cycle-0.04)
    let beat = sin(angle), support = cos(angle)
    let yaw = headingAt(distance)
    let rotation = simd_quatf(angle:yaw,axis:[0,1,0])
    let forward = CourtPoint3D(-sin(travelYaw),0,-cos(travelYaw))
    // Over the middle of single support the belt shifts toward that foot,
    // the free hip drops, and the chest counterbalances over the planted leg.
    let center = CourtPoint3D(-0.022*beat*effort,hipHeight-(0.012+0.017*support*support)*effort,0.017*effort)
    let hips = simd_quatf(angle:-0.09*support*effort,axis:[0,1,0])
    let chest = simd_quatf(angle:0.105*support*effort,axis:[0,1,0])
    var p = AthletePose()
    let shoulders = center + CourtPoint3D(-center.x*0.48,0.49-0.004*effort,-0.057*effort)
    p[.head] = shoulders + [0,0.19,-0.015]
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    var soleHeading = SIMD2<Float>.zero
    for i in 0...1 {
      let right = i == 1, sign: Float = right ? 1 : -1
      let hip: BodyJoint = right ? .rightHip : .leftHip, knee: BodyJoint = right ? .rightKnee : .leftKnee
      let ankle: BodyJoint = right ? .rightShoe : .leftShoe
      let shoulder: BodyJoint = right ? .rightShoulder : .leftShoulder
      let elbow: BodyJoint = right ? .rightElbow : .leftElbow, hand: BodyJoint = right ? .grip : .leftHand
      let phase = (cycle+Float(i)*0.5).truncatingRemainder(dividingBy:1)
      let previous = distance+(0.30-phase)*stride
      let from = max(0,min(total,previous)), to = max(0,min(total,previous+stride))
      let liftOff = max(0,previous+0.26*stride)
      let landing = min(total,previous+0.69*stride)
      let swing = max(0,min(1,(distance-liftOff)/max(0.001,landing-liftOff)))
      let blend = swing*swing*swing*(10+swing*(-15+6*swing))
      let step = (to-from)/stride
      let arc = sin(.pi*swing)
      let lift = arc*arc*min(1,step*1.55)
      func footprint(_ mark: Float) -> CourtPoint3D {
        let heading = headingAt(mark)
        return forward*(mark-distance)+[sign*0.088*cos(heading),0,-sign*0.088*sin(heading)]
      }
      let back = footprint(from), front = footprint(to)
      let foot = back+(front-back)*blend
      let heading = headingAt(from)+(headingAt(to)-headingAt(from))*blend
      soleHeading[i] = heading-(side == 0 ? 0 : .pi)
      p[hip] = center + hips.act([sign*0.10,-sign*0.009*beat*effort,0])
      // The trailing heel rises on the rolling sole. The toe then passes
      // close to the court under the hip before the heel leads the next step.
      let early = 1-Float(StrokeAnimation.ease(Double((swing-0.20)/0.34)))
      let late = Float(StrokeAnimation.ease(Double((swing-0.55)/0.25)))
      let clearance = lift*(0.042+0.021*early+0.006*late)
      p[ankle] = rotation.inverse.act(foot)+[0,0.060+clearance,0]
      let heelRise = Float(StrokeAnimation.ease(Double((phase-0.36)/0.20)))
      let heelStrike = 1-Float(StrokeAnimation.ease(Double(phase/0.13)))
      p.footRoll[i] = effort*(0.31*heelRise*(1-swing)-0.105*(heelStrike+late))
      p[knee] = leg.hinge(from:p[hip],to:p[ankle],guide:p[hip]+[sign*0.04,-0.3,-1],fallback:[0,0,-1])
      p[shoulder] = shoulders + chest.act([sign*0.18,sign*0.009*beat*effort,0])
      let armAngle = -simd_dot(foot,forward)*(right ? 0.79 : 1.09)
      let upper = simd_quatf(angle:armAngle,axis:[1,0,0])
      let lower = simd_quatf(angle:armAngle+(right ? 0.43 : 0.28)+0.18*max(0,armAngle),axis:[1,0,0])
      p[elbow] = p[shoulder]+upper.act([sign*0.035,-0.276,0])
      p[hand] = p[elbow]+lower.act([sign*0.015,-0.247,0])
    }
    let wristTurn = simd_quatf(angle:(0.13*support+0.055*beat)*effort,axis:[1,0,0])
    let shaft = wristTurn.act(simd_normalize(CourtPoint3D(0.34,-0.88,0.28)))
    p[.strings] = p[.grip]+shaft*0.49
    p[.racketEdge] = p[.strings]+simd_normalize(simd_cross(shaft,[0,0,-1]))*0.132
    for joint in BodyJoint.allCases { p[joint] = root+rotation.act(p[joint]) }
    let nextHeading = headingAt(min(total,distance+0.28))
    p.gaze.x = -0.55*atan2(sin(nextHeading-yaw),cos(nextHeading-yaw))*effort
    p.fabricLag = SIMD2<Float>(forward.x,forward.z)*(-0.009*effort)
    p.hemTwist = -0.055*beat*effort
    p.walkWeight = 1
    p.soleHeading = soleHeading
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
    let leaving = depart > 0
    let path = leaving ? Float.pi / -2 : facing+heading
    let length: Float = leaving ? 2.8 : distance
    let travelled = leaving ? length*depart : distance*u
    var body = CourtWalk.pose(distance:travelled,total:length,travelYaw:path,side:side,at:root) { mark in
      if leaving {
        return facing-sign*(.pi/2)*Float(StrokeAnimation.ease(Double(mark)/0.66))
      }
      return facing+heading*Float(StrokeAnimation.ease(Double(distance-mark)/0.72))
    }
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
    // They notice one another before the clasp. The second player returns the smile a beat later.
    let lead = side == firstSpeaker
    let hello = Float(StrokeAnimation.ease((t+(lead ? 0.94 : 0.54))/0.82)
      * (1-StrokeAnimation.ease((t-3.66)/1.05)))
    let smile: Float = 0.07+(lead ? 0.81 : 0.70)*hello
    body.smile = [smile,smile+0.07*hello]
    body.gaze = [0.28*hello,0.025*hello]
    let blinkTime = (seconds+(lead ? 1.67 : 0.35)).truncatingRemainder(dividingBy:3.9)
    body.blink = Float(StrokeAnimation.ease(blinkTime/0.075)*(1-StrokeAnimation.ease((blinkTime-0.075)/0.11)))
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
      body.gaze.y -= 0.26*nod
      body.smile += SIMD2(repeating:(speaking ? 0.025*envelope : 0.13*nod))
      body.lipRound = speaking ? envelope*0.35*max(0,sin(Float(lineTime)*8.7)) : 0
      body[.head] += [0,-0.012*nod,-sign*0.010*nod]
    }
    body.applyBreeze(at:startTime+seconds,position:root.courtPosition,side:side,venue:venue,reduceMotion:false)
    return body
  }
}
