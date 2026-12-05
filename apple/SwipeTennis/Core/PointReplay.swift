import Foundation
import simd

struct BounceImpression {
  let serial: Int
  let position: Vec
  let direction: Float
  let surface: CourtSurface
  var age: Double

  var lifetime: Double {
    switch surface { case .clay: return 3.8; case .grass: return 0.68; case .hard: return 0.24 }
  }
  var visibility: Float { Float(clamp((lifetime - age) / (lifetime * 0.45), 0, 1)) }
}

struct RallyFrame {
  let near: AthletePose
  let far: AthletePose
  let ball: CourtPoint3D
  var bounce: BounceImpression? = nil
  var ballRotation = simd_quatf(angle:0,axis:[0,1,0])

  func blended(to next: Self, by u: Float) -> Self {
    var mark = u >= 1 ? next.bounce : bounce
    if let old = bounce, let new = next.bounce, old.serial == new.serial {
      mark?.age = old.age + (new.age - old.age) * Double(u)
    }
    return Self(near: near.blended(to: next.near, by: u), far: far.blended(to: next.far, by: u),
      ball: ball + (next.ball - ball) * u, bounce:mark,ballRotation:simd_slerp(ballRotation,next.ballRotation,u))
  }
}

struct RecordedStrike {
  let time: Double
  let hitter: Int
  let point: CourtPoint3D
  let gain: Double
  let power: CourtPower?
  var serve = false
  var jumpingSmash = false
  var preparation: Double { serve || power == .ace ? 1.05 : jumpingSmash ? 0.8 : 0.55 }
  var blocked = false
  var fault = false
}

/// Only the active point is retained. All three cameras read the same fixed-step samples.
struct PointReplay {
  static let tick = 1.0 / 120
  static let speed = 0.5
  private(set) var playerModels: [AthleteModel]?
  private(set) var avatarAppearance: MatchAvatarAppearance?
  private(set) var frames: [RallyFrame] = []
  private(set) var strikes: [RecordedStrike] = []
  private(set) var bounceTimes: [Double] = []
  private var recordedBounce: Int?
  /// The final bounce belongs to this strike only if it happens after contact.
  var lastShotBounceTime: Double? {
    guard let hit = strikes.last else { return nil }
    // An on-the-rise return can share its sample with the incoming bounce.
    // The outgoing ball has to travel before its own landing can be recorded.
    return bounceTimes.first { $0 > hit.time + Self.tick*0.25 }
  }
  var contactWindow: ClosedRange<Double>? {
    guard let strike = strikes.last else { return nil }
    let low = max(0,strike.time-0.43), high = min(duration,strike.time+0.36)
    return high-low >= Self.tick ? low...high : nil
  }
  static func loopTime(_ seconds: Double, in range: ClosedRange<Double>) -> Double {
    let length = range.upperBound-range.lowerBound
    guard length >= tick else { return range.lowerBound }
    return range.lowerBound + max(0,seconds-range.lowerBound).truncatingRemainder(dividingBy:length)
  }

  private(set) var decisions: [Int: DecisionSnapshot] = [:]
  private(set) var heights: [Int: ContactReading] = [:]
  private(set) var serviceRetry: PracticeEngine?
  private var cuts: Set<Int> = []
  private var gap = true
  private(set) var ceremonyStart: Double?
  private(set) var handshake: MatchHandshake?
  var duration: Double {
    if let ceremonyStart, let handshake { return ceremonyStart + handshake.duration }
    return Double(max(0, frames.count - 1)) * Self.tick
  }
  var canPlay: Bool { !strikes.isEmpty && frames.count > 1 }
  var opening: Double {
    if let winner = strikes.last, let power = winner.power {
      return max(0, winner.time - (power == .ace ? 1.05 : 0.85))
    }
    return max(0, strikes.dropLast().last.map { $0.time - 0.65 } ?? 0)
  }

  mutating func record(_ frame: RallyFrame, game: PracticeEngine, hit: Bool) {
    guard game.demo == nil else { return }
    if game.phase == .serving, game.scoring.server == 0, let preparation = game.servePreparation,
       !preparation.requested, !preparation.isTossing { serviceRetry = game }
    let active = game.phase == .live || game.servePreparation?.isTossing == true ||
      (game.pointResolution?.elapsed ?? .infinity) <= PointResolution.resultDelay
    guard active else { gap = true; return }
    if gap { cuts.insert(frames.count); gap = false }
    if frames.isEmpty {
      playerModels = [game.athleteModel(0),game.athleteModel(1)]
      avatarAppearance = game.avatarAppearance
    }
    frames.append(frame)
    if let mark = frame.bounce, mark.serial != recordedBounce {
      recordedBounce = mark.serial
      bounceTimes.append(duration)
    }
    if hit, let flight = game.flight {
      if flight.fault == nil {
        let receiver = 1-flight.hitter
        decisions[receiver] = DecisionSnapshot(game: game, frame: frame, receiver: receiver)
      }
      if !flight.serve { heights[flight.hitter] = ContactReading(frame: frame, hitter: flight.hitter, flight: flight) }
      let hitter = flight.hitter == 0 ? frame.near : frame.far
      let jumpingSmash = flight.stroke == .overhead && min(hitter[.leftShoe].y,hitter[.rightShoe].y) > 0.20
      strikes.append(RecordedStrike(time: duration, hitter: flight.hitter, point: frame.ball,
        gain: flight.racketContactGain, power: flight.power, serve: flight.serve, jumpingSmash: jumpingSmash, blocked: flight.contactQuality == .stretched || flight.contactQuality == .diving, fault:flight.fault != nil))
    }
  }

  func suffix(from first: Int, through end: Int? = nil) -> Self {
    var clip = Self()
    clip.playerModels = playerModels
    clip.avatarAppearance = avatarAppearance
    clip.decisions = decisions
    clip.heights = heights
    clip.serviceRetry = serviceRetry
    let limit = min(frames.count,end ?? frames.count)
    clip.frames = Array(frames[first..<limit])
    let origin = Double(first) * Self.tick
    clip.bounceTimes = bounceTimes.filter { $0 >= origin && $0 < Double(limit)*Self.tick }.map { $0 - origin }
    clip.strikes = strikes.filter { $0.time >= origin - 0.000001 && $0.time < Double(limit)*Self.tick - 0.000001 }.map {
      RecordedStrike(time: max(0,$0.time-origin), hitter: $0.hitter, point: $0.point, gain: $0.gain, power: $0.power, serve: $0.serve, jumpingSmash: $0.jumpingSmash, blocked: $0.blocked, fault:$0.fault)
    }
    clip.cuts = Set(cuts.filter { $0 >= first && $0 < limit }.map { $0 - first })
    return clip
  }

  /// A forced error features the winner's preceding legal shot. On a double
  /// fault there is no such stroke, so preserve the actual point-ending serve.
  func winningShot(for winner: Int) -> Self {
    guard let index = winningStrike(for:winner) else { return self }
    return strokeClip(at:index)
  }

  /// A saved match or reconnect can arrive after contact, without the original
  /// camera frames. Rebuild the last flight from its saved strike and trajectory.
  static func restoredFlight(from game: PracticeEngine) -> Self {
    guard var flight = game.flight else { return Self() }
    var sample = game
    sample.phase = .live
    sample.pointResolution = nil
    sample.servePreparation = nil
    sample.players[flight.hitter].pos = flight.from
    let bounce = flight.time(at:0.8)
    let end = min(flight.time(at:1), max(bounce+0.13, flight.elapsed))
    let samples = Int(ceil(end / tick))
    let start = game.time - flight.elapsed
    flight.elapsed = 0
    sample.flight = flight
    var performance = CourtPerformance(game:sample)
    sample.contactSerial += 1
    for i in 0...max(1,samples) {
      let elapsed = Double(i)*tick
      if elapsed >= bounce && elapsed-tick < bounce { sample.bounceSerial += 1 }
      sample.time = start+elapsed
      sample.flight?.elapsed = elapsed
      sample.ball = sample.worldBall.courtPosition
      performance.update(game:sample,dt:tick)
    }
    return performance.replay
  }

  /// An earlier jumping smash can be replayed as well as the point-winning stroke.
  func additionalSmash(for winner: Int) -> Self? {
    let since = Double(cuts.max() ?? 0)*Self.tick
    guard let index = strikes.lastIndex(where: { $0.time >= since && $0.jumpingSmash }) else { return nil }
    return index == winningStrike(for:winner) ? nil : strokeClip(at:index)
  }

  private func winningStrike(for winner: Int) -> Int? {
    let since = Double(cuts.max() ?? 0)*Self.tick
    return strikes.lastIndex { $0.time >= since && $0.hitter == winner && !$0.fault } ?? strikes.indices.last
  }

  private func strokeClip(at index: Int) -> Self {
    let since = Double(cuts.max() ?? 0)*Self.tick
    let last = strikes.count-1
    let hit = strikes[index]
    let prior = index > 0 ? strikes[index-1].time+Self.tick : 0
    let first = Int(ceil(max(since,prior,hit.time-hit.preparation)/Self.tick))
    let end = index < last ? Int((strikes[index+1].time/Self.tick).rounded()) : frames.count
    return suffix(from:min(first,end-1),through:end)
  }

  mutating func discard() { self = Self() }

  private func samples(at seconds: Double) -> (Int,Int,Float)? {
    guard !frames.isEmpty else { return nil }
    let index = clamp(seconds, 0, duration) / Self.tick
    let left = min(Int(index), frames.count - 1)
    let right = min(left + 1, frames.count - 1)
    let fraction = Float(index - Double(left))
    if left == right || fraction <= 0.00001 || cuts.contains(right) { return (left,left,0) }
    return (left,right,fraction)
  }

  func frame(at seconds: Double) -> RallyFrame? {
    if let start = ceremonyStart, seconds >= start, let handshake { return handshake.frame(at: seconds - start) }
    guard let (left,right,t) = samples(at:seconds) else { return nil }
    let start = playbackFrame(left)
    return left == right ? start : start.blended(to:playbackFrame(right),by:t)
  }

  // Replay can look ahead without adding input latency. Average matched pairs
  // around the sample so a fast, steady swing keeps its timing. Clamp each
  // side of the window at impact and never borrow a pose across a service cut.
  private func playbackFrame(_ index: Int) -> RallyFrame {
    let frame = frames[index]
    guard let models = playerModels, models.contains(where: \.usesFittedMatchMotion) else { return frame }
    func filtered(_ side: Int, _ key: KeyPath<RallyFrame,AthletePose>) -> AthletePose {
      let center = frame[keyPath:key]
      guard models[side].usesFittedMatchMotion,
            center.walkWeight == 0, center.diveWeight == 0 else { return center }
      // The contact weight peaks for several ticks. Anchor only the
      // recorded strike, tapering toward it on either side of the swing.
      let swingTicks = 7 // 58 ms on either side of impact at 120 Hz
      let impact = strikes.first { $0.hitter == side && abs($0.time/Self.tick-Double(index)) < Double(swingTicks) }
        .map { Int(($0.time/Self.tick).rounded()) }
      if impact == index { return center }
      var anchor = index
      if let impact {
        let end = impact + (impact < index ? swingTicks : -swingTicks)
        guard frames.indices.contains(end), frames.indices.contains(impact),
              !cuts.contains(where: { $0 > min(end,impact) && $0 <= max(end,impact) }),
              (min(end,impact)...max(end,impact)).allSatisfy({ i in
                let sample = frames[i][keyPath:key]
                return sample.diveWeight == 0 && sample.walkWeight == 0
              }) else { return center }
        anchor = end
      }
      var low = anchor, high = anchor
      var pose = frames[anchor][keyPath:key]
      guard pose.walkWeight == 0, pose.diveWeight == 0 else { return center }
      var total: Float = 4
      for offset in 1...3 {
        if low > 0, !cuts.contains(low) { low -= 1 }
        if high+1 < frames.count, !cuts.contains(high+1) { high += 1 }
        if low == high { return center }
        let a = frames[low][keyPath:key], b = frames[high][keyPath:key]
        guard max(a.walkWeight,b.walkWeight,a.diveWeight,b.diveWeight) == 0 else { return center }
        let weight = Float(4-offset)*2
        total += weight
        pose = pose.blended(to:a.blended(to:b,by:0.5),by:weight/total)
      }
      if let impact {
        let t = Float(abs(index-impact))/Float(swingTicks)
        pose = frames[impact][keyPath:key].blended(to:pose,by:t)
      }
      // Keep recorded facial, cloth and foot controls on their original clock.
      var result = center
      for joint in BodyJoint.allCases { result[joint] = pose[joint] }
      if let foot = center.plantedFoot {
        let shoe: BodyJoint = foot == 0 ? .leftShoe : .rightShoe
        result[shoe] = center[shoe]
      }
      result.fitMatchLimbs()
      return result
    }
    return RallyFrame(near:filtered(0,\.near),far:filtered(1,\.far),ball:frame.ball,
                      bounce:frame.bounce,ballRotation:frame.ballRotation)
  }

  func ball(at seconds: Double) -> CourtPoint3D? {
    guard let (left,right,t) = samples(at:seconds) else { return nil }
    return frames[left].ball+(frames[right].ball-frames[left].ball)*t
  }
}

struct ShoeContact {
  let x: Double
  let intensity: Double
  let surface: CourtSurface
}

struct CourtPerformance {
  private var shoeRaised = Array(repeating: false,count:4)
  private var lastStep = [-1.0,-1.0]
  private(set) var steps: [ShoeContact] = []
  private var athletes = [AthleteMotion(), AthleteMotion()]
  private var serial: Int
  private var bounceSerial: Int
  private var previousFlight: BallFlight?
  private var spin = BallRotation()
  private var mark: BounceImpression?
  private(set) var frame: RallyFrame?
  private(set) var replay = PointReplay()

  mutating func discardReplay() { replay.discard() }

  init(game: PracticeEngine) {
    for side in 0...1 { athletes[side].model = game.athleteModel(side) }
    serial = game.contactSerial
    bounceSerial = game.bounceSerial
    previousFlight = game.flight
  }

  @discardableResult
  mutating func update(game: PracticeEngine, dt: Double, reduceMotion: Bool = false) -> Bool {
    for side in athletes.indices where athletes[side].model != game.athleteModel(side) {
      athletes[side] = AthleteMotion()
      athletes[side].model = game.athleteModel(side)
    }
    let hit = serial != game.contactSerial && game.flight != nil
    serial = game.contactSerial
    let near = athletes[0].sample(game: game, side: 0, hit: hit && game.flight?.hitter == 0, dt: dt, reduceMotion: reduceMotion)
    let far = athletes[1].sample(game: game, side: 1, hit: hit && game.flight?.hitter == 1, dt: dt, reduceMotion: reduceMotion)
    mark?.age += dt
    if let current = mark, current.age >= current.lifetime { mark = nil }
    if bounceSerial != game.bounceSerial {
      // A return can follow a ground impact within one simulation step.
      let bounced = hit ? previousFlight : game.flight
      if let bounced, bounced.fault != "net" {
        let bearing = atan2(bounced.landing.x - bounced.launchPosition.x,bounced.landing.y - bounced.launchPosition.y)
        mark = BounceImpression(serial:game.bounceSerial,position:game.secondOutBounce ?? bounced.landing,direction:Float(bearing),
                                surface:game.settings.surface,age:0)
      }
      bounceSerial = game.bounceSerial
    }
    previousFlight = game.flight
    spin.advance(game,dt:dt)
    let next = RallyFrame(near:near,far:far,ball:game.worldBall,bounce:mark,ballRotation:spin.orientation)
    steps.removeAll(keepingCapacity:true)
    if dt > 0 && game.phase.isPlaying {
      for side in 0...1 {
        let body = side == 0 ? near : far
        let speed = game.players[side].velocity.length
        for foot in 0...1 {
          let index = side*2+foot
          let shoe = body[foot == 0 ? .leftShoe : .rightShoe]
          let lift = shoe.y - 0.06 - 0.14*sin(body.heelPitch)
          if lift > 0.048 { shoeRaised[index] = true }
          if lift < 0.022 && shoeRaised[index] {
            shoeRaised[index] = false
            if speed > 1 && game.time-lastStep[side] > 0.15 {
              steps.append(ShoeContact(x:Double(shoe.x),intensity:min(1,speed/5),surface:game.settings.surface))
              lastStep[side] = game.time
            }
          }
        }
      }
    }
    frame = next
    if dt > 0 { replay.record(next, game: game, hit: hit) }
    return hit
  }
}

extension PointReplay {
  mutating func appendHandshake(from positions: [Vec]? = nil, finalFrame: RallyFrame? = nil, venue: TennisVenue = .harbor,
                                winner: Int = 0) {
    guard ceremonyStart == nil else { return }
    let last = finalFrame ?? frames.last
    let feet = positions ?? last.map { frame in
      [frame.near,frame.far].map { (($0[.leftShoe]+$0[.rightShoe])*0.5).courtPosition }
    }
    guard let feet, feet.count == 2 else { return }
    ceremonyStart = frames.isEmpty ? 0 : duration + Self.tick
    handshake = MatchHandshake(afterFinalPointAt: feet, ball: last?.ball ?? .zero, venue:venue, startTime:last?.near.sampleTime ?? 0,
                               firstSpeaker:winner)
  }
}
