import Foundation

enum WinnerCelebration: String, Codable {
  case fistPump, risingFist, doublePump, chestTap, cupEar, racketSalute, saluteCrowd, matchWin

  static let gestures: [Self] = [.fistPump,.risingFist,.doublePump,.chestTap,.cupEar,.racketSalute]

  static func draw(from choices: [Self], avoiding previous: Self?, random: () -> Double) -> Self {
    let pool = choices.filter { $0 != previous }
    return pool[Int(clamp(random(),0,0.999999)*Double(pool.count))]
  }

  static let netOvationDuration = 3.0

  static func select(winner: Int, flight: BallFlight?, previous: Self? = nil, random: () -> Double) -> Self? {
    guard let flight, flight.hitter == winner, flight.fault == nil else { return nil }
    if (flight.netExchange?.attacks ?? 0) >= 2 { return .saluteCrowd }
    return draw(from:gestures,avoiding:previous,random:random)
  }
}

struct BaselineWalk: Codable {
  let side: Int
  let origin: Vec

  private var target: Vec { Vec(x:PracticeEngine.width/2,y:side == 0 ? PracticeEngine.length : 0) }
  private func progress(_ time: Double) -> Double {
    CourtWalk.travel(at:time-2.05,duration:CourtWalk.duration(origin.distance(to:target)))
  }
  func position(at time: Double) -> Vec {
    let u = progress(time)
    return Vec(x:origin.x+(target.x-origin.x)*u,y:origin.y+(target.y-origin.y)*u)
  }
  func pose(at time: Double, reduceMotion: Bool, gesture: WinnerCelebration = .saluteCrowd, model: AthleteModel? = nil) -> AthletePose {
    let startYaw: Float = side == 0 ? 0 : .pi
    let distance = origin.distance(to:target), u = progress(time)
    let direction = distance > 0.01 ? Float(atan2(origin.x-target.x,origin.y-target.y)) : startYaw
    let turn = atan2(sin(direction-startYaw),cos(direction-startYaw))
    var pose = CourtWalk.pose(distance:Float(distance*u),total:Float(distance),travelYaw:direction,
                              side:side,at:position(at:time).world(),
                              style:model == .raul ? CeremonyStyle.profile(.raul) : nil) { mark in
      startYaw+turn*Float(StrokeAnimation.ease(Double(mark)/0.64))
    }
    if gesture == .saluteCrowd {
      pose.saluteCrowd(at:time,reduceMotion:reduceMotion)
    } else if time < 2 {
      let reaction = AthletePose.winnerReaction(at:time,celebration:gesture,reduceMotion:reduceMotion)
      let sign: Float = side == 0 ? 1 : -1
      let blend = Float(StrokeAnimation.ease(time/0.28)*StrokeAnimation.ease((2-time)/0.45))
      for joint: BodyJoint in [.leftElbow,.leftHand,.rightElbow,.grip,.strings,.racketEdge] {
        let shoulder: BodyJoint = joint == .leftElbow || joint == .leftHand ? .leftShoulder : .rightShoulder
        let offset = (reaction[joint]-reaction[shoulder])*CourtPoint3D(sign,1,sign)
        pose[joint] += (pose[shoulder]+offset-pose[joint])*blend
      }
      pose.gaze = reaction.gaze
      pose.smile = reaction.smile*blend
      pose.fingerCurl += (reaction.fingerCurl-pose.fingerCurl)*blend
      pose.reactionFist = reaction.reactionFist
      pose.jawOpen = reaction.jawOpen
    }
    return pose
  }
}

/// A completed point keeps its ball visible before the result card covers the court.
struct PointResolution: Codable {
  static let readyDuration = 3.0
  static let markerDuration = 0.3
  static let resultDelay = 0.75
  static let rallyApplauseDuration = 4.65
  var elapsed = 0.0
  let impact: FaultImpact?
  let reaction: PointReaction?

  let celebration: WinnerCelebration?
  var netGesture: WinnerCelebration?
  var baselineWalk: BaselineWalk?
  var wasMatchPoint: Bool?
  var longRally: Bool?
  var highlightOvation: Bool?
  var doubleFault: Bool?

  init(impact: FaultImpact?, reaction: PointReaction? = nil, celebration: WinnerCelebration? = nil) {
    self.celebration = celebration
    self.impact = impact
    self.reaction = reaction
  }
  var duration: Double {
    if highlightOvation == true { return 0.15 }
    let ordinary = celebration == .saluteCrowd ? WinnerCelebration.netOvationDuration : (reaction?.duration ?? Self.resultDelay)
    return max(ordinary,longRally == true ? Self.rallyApplauseDuration : 0, doubleFault == true ? 1.32 : 0)
  }

  var isWaiting: Bool { elapsed < duration - 0.000001 }
  var showsMarker: Bool { impact != nil && elapsed < Self.markerDuration - 0.000001 }
}

struct FaultImpact: Codable {
  static let reboundDuration = 0.55
  let point: Vec
  let direction: Vec
  let speed: Double
  let isNet: Bool
  let netContactHeight: Double?
  var height: Double { isNet ? netContactHeight ?? 0.45 : 0 }

  init?(flight: BallFlight) {
    guard ["net", "wide", "long"].contains(flight.fault ?? "") else { return nil }
    point = flight.landing
    isNet = flight.fault == "net"
    netContactHeight = flight.netImpactFraction.map { _ in flight.altitude(at:0.8) }
    let distance = max(0.001, flight.launchPosition.distance(to: flight.landing))
    direction = Vec(x: (flight.landing.x - flight.launchPosition.x) / distance,
      y: (flight.landing.y - flight.launchPosition.y) / distance)
    speed = distance / max(0.001, flight.time(at:0.8))
  }

  /// A net contact drops back on the hitter's side; an out bounce keeps travelling and slows.
  func ball(after elapsed: Double) -> (position: Vec, height: Double) {
    let t = clamp(elapsed, 0, PointResolution.resultDelay)
    if isNet {
      let recoil = 0.65 * (1 - exp(-t * 5))
      return (Vec(x: point.x + direction.x * recoil * 0.25,
        y: point.y - direction.y * recoil), max(0, height - 4.9 * t * t))
    }
    let airborne = min(t, Self.reboundDuration)
    let travel = min(speed*0.68,20)*(-expm1(-0.32*airborne)/0.32
      + 0.53*exp(-0.32*airborne)*(-expm1(-2.8*(t-airborne)))/2.8)
    let bounce = clamp(t / Self.reboundDuration, 0, 1)
    return (CourtRunoff.afterPlay(Vec(x: point.x + direction.x * travel, y: point.y + direction.y * travel)),
      0.6 * 4 * bounce * (1 - bounce))
  }
}

extension PracticeEngine {
  // The scored point already has a random UUID shared by both Cup peers.
  // Use one stable draw per point so render ticks and reconnects cannot reroll it.
  var arenaOvationTime: Double? {
    guard pointResolution?.highlightOvation != true, isResolvingPoint, phase == .point || phase == .finished, let time = pointResolution?.elapsed else { return nil }
    if pointResolution?.longRally == true { return time < PointResolution.rallyApplauseDuration ? time : nil }
    if pointResolution?.celebration == .saluteCrowd { return time < WinnerCelebration.netOvationDuration ? time : nil }
    guard let point = coach.records.last, point.id.uuid.0 < 85, time < 1.45 else { return nil }
    return time
  }

  var presentsNetOvation: Bool { pointResolution?.celebration == .saluteCrowd && pointResolution?.highlightOvation != true }
  func qualifiesForReplay(viewer: Int) -> Bool {
    guard phase == .point || phase == .finished else { return false }
    if phase == .finished || pointResolution?.wasMatchPoint == true || pointResolution?.highlightOvation == true { return true }
    if (flight?.rallyReturns ?? max(0, rally - 1)) > 6 { return true }
    guard let flight, !flight.serve, flight.fault == nil, flight.hitter == viewer,
          coach.records.last?.winner == viewer else { return false }
    let stance = flight.from
    let baseline = viewer == 0 ? Self.length : 0
    return (0...Self.width).contains(stance.x) && (stance.y - Self.net) * (baseline - stance.y) > 0
  }

  var isResolvingPoint: Bool { pointResolution?.isWaiting == true }
  var needsSimulation: Bool { phase.isPlaying || isResolvingPoint }
  var showsPointResult: Bool { demo == nil && (phase == .point || phase == .finished) && !isResolvingPoint }
  var showsAffirmation: Bool {
    isResolvingPoint && !presentsNetOvation && pointResolution?.reaction?.affirmation != nil
  }

  var acceptsCourtMovement: Bool { phase.isPlaying && !isResolvingPoint }

  var secondOutBounce: Vec? {
    guard let resolution = pointResolution, let impact = resolution.impact, !impact.isNet,
          resolution.elapsed + 1e-9 >= FaultImpact.reboundDuration else { return nil }
    return impact.ball(after: FaultImpact.reboundDuration).position
  }

  var botChasesOut: Bool { !settings.local && outBallChaseTarget(1) != nil }

  func outBallChaseTarget(_ side: Int) -> Vec? {
    guard phase == .live, !isResolvingPoint, let flight, flight.hitter != side,
      flight.isOutFlight, flight.progress < 0.8 else { return nil }
    return Self.own(side, flight.contact)
  }

  /// Keep the receiver's momentum through the out call. Scoring and racket
  /// contact end at the first bounce, but the runner tracks the rebound.
  mutating func finishFaultFootwork() {
    for side in players.indices {
      followingApproach[side] = false
      if let impact = pointResolution?.impact, !impact.isNet, flight?.hitter == 1-side {
        let end = impact.ball(after: FaultImpact.reboundDuration).position
        players[side].destination = Self.own(side, end)
        players[side].netEffort = nil
      } else {
        players[side].destination = players[side].pos
        players[side].velocity = .zero
      }
    }
  }

  @discardableResult
  mutating func dismissAffirmation() -> Bool {
    guard showsAffirmation, var resolution = pointResolution else { return false }
    if resolution.impact?.isNet == false, resolution.elapsed < FaultImpact.reboundDuration { return false }
    resolution.elapsed = resolution.duration
    pointResolution = resolution
    if flight != nil { ball = worldBall.courtPosition }
    return true
  }

  mutating func stepPointResolution(_ dt: Double) {
    guard var resolution = pointResolution, resolution.isWaiting else { return }
    if presentsNetOvation, resolution.baselineWalk == nil,
       resolution.impact?.isNet != false || secondOutBounce != nil, let winner = coach.records.last?.winner {
      resolution.baselineWalk = BaselineWalk(side:winner,origin:players[winner].pos)
    }
    let previousTime = resolution.elapsed
    resolution.elapsed = min(resolution.duration, resolution.elapsed + dt)
    pointResolution = resolution
    if flight != nil { ball = worldBall.courtPosition }
    if let impact = resolution.impact, !impact.isNet, let flight {
      let receiver = 1-flight.hitter
      let remaining = FaultImpact.reboundDuration - previousTime
      if remaining > 1e-9 {
        updateFootwork(min(dt, remaining), only: receiver)
        if resolution.elapsed + 1e-9 >= FaultImpact.reboundDuration {
          bounceSerial += 1
          players[receiver].destination = players[receiver].pos
          players[receiver].velocity = .zero
        }
      }
    } else if resolution.impact == nil { updateFootwork(min(dt,0.04)) }
    if let walk = resolution.baselineWalk {
      let position = walk.position(at:resolution.elapsed)
      players[walk.side].pos = position
      players[walk.side].destination = position
      players[walk.side].velocity = .zero
    }
    if phase == .serveFault && !resolution.isWaiting { prepareSecondServe() }
  }
}
