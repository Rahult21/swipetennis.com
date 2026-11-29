import Foundation

enum WinnerCelebration: String, Codable {
  case fistPump, risingFist, saluteCrowd

  static let netOvationDuration = 3.0

  static func select(winner: Int, flight: BallFlight?, random: () -> Double) -> Self? {
    if (flight?.netExchange?.attacks ?? 0) >= 2 { return .saluteCrowd }
    guard let flight, flight.hitter == winner, flight.fault == nil else { return nil }
    let roll = random()
    if roll < 1.0/6 { return .fistPump }
    if roll < 1.0/3 { return .risingFist }
    return nil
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
  func pose(at time: Double, reduceMotion: Bool) -> AthletePose {
    let startYaw: Float = side == 0 ? 0 : .pi
    let distance = origin.distance(to:target), u = progress(time)
    let direction = distance > 0.01 ? Float(atan2(origin.x-target.x,origin.y-target.y)) : startYaw
    let turn = atan2(sin(direction-startYaw),cos(direction-startYaw))
    var pose = CourtWalk.pose(distance:Float(distance*u),total:Float(distance),travelYaw:direction,
                              side:side,at:position(at:time).world()) { mark in
      startYaw+turn*Float(StrokeAnimation.ease(Double(mark)/0.64))
    }
    pose.saluteCrowd(at:time,reduceMotion:reduceMotion)
    return pose
  }
}

/// A completed point keeps its ball visible before the result card covers the court.
struct PointResolution: Codable {
  static let markerDuration = 0.3
  static let resultDelay = 0.75
  var elapsed = 0.0
  let impact: FaultImpact?
  let reaction: PointReaction?

  let celebration: WinnerCelebration?
  var baselineWalk: BaselineWalk?

  init(impact: FaultImpact?, reaction: PointReaction? = nil, celebration: WinnerCelebration? = nil) {
    self.celebration = celebration
    self.impact = impact
    self.reaction = reaction
  }
  var duration: Double {
    celebration == .saluteCrowd ? WinnerCelebration.netOvationDuration : (reaction?.duration ?? Self.resultDelay)
  }

  var isWaiting: Bool { elapsed < duration - 0.000001 }
  var showsMarker: Bool { impact != nil && elapsed < Self.markerDuration - 0.000001 }
}

struct FaultImpact: Codable {
  let point: Vec
  let direction: Vec
  let speed: Double
  let isNet: Bool
  var height: Double { isNet ? 0.45 : 0 }

  init?(flight: BallFlight) {
    guard ["net", "wide", "long"].contains(flight.fault ?? "") else { return nil }
    point = flight.landing
    isNet = flight.fault == "net"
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
    let airborne = min(t,0.55)
    let travel = min(speed*0.68,20)*(-expm1(-0.32*airborne)/0.32
      + 0.53*exp(-0.32*airborne)*(-expm1(-2.8*(t-airborne)))/2.8)
    let bounce = clamp(t / 0.55, 0, 1)
    return (CourtRunoff.afterPlay(Vec(x: point.x + direction.x * travel, y: point.y + direction.y * travel)),
      0.6 * 4 * bounce * (1 - bounce))
  }
}

extension PracticeEngine {
  // The scored point already has a random UUID shared by both Cup peers.
  // Use one stable draw per point so render ticks and reconnects cannot reroll it.
  var arenaOvationTime: Double? {
    guard isResolvingPoint, phase == .point || phase == .finished, let time = pointResolution?.elapsed else { return nil }
    if pointResolution?.celebration == .saluteCrowd { return time < WinnerCelebration.netOvationDuration ? time : nil }
    guard let point = coach.records.last, point.id.uuid.0 < 85, time < 1.45 else { return nil }
    return time
  }

  var presentsNetOvation: Bool { pointResolution?.celebration == .saluteCrowd }
  var needsAutomaticHighlight: Bool { !presentsNetOvation || phase == .finished }

  var isResolvingPoint: Bool { pointResolution?.isWaiting == true }
  var needsSimulation: Bool { phase.isPlaying || isResolvingPoint }
  var showsPointResult: Bool { demo == nil && (phase == .point || phase == .finished) && !isResolvingPoint }
  var showsAffirmation: Bool {
    isResolvingPoint && !presentsNetOvation && pointResolution?.reaction?.affirmation != nil
  }

  /// A dead ball can still be chased while its out bounce is being shown.
  /// Scoring and shot selection stay closed; an affirmation keeps its tap-to-dismiss behavior.
  var acceptsCourtMovement: Bool {
    guard !presentsNetOvation, flight?.isFirstServeFault != true else { return false }
    return phase.isPlaying || (isResolvingPoint && !showsAffirmation
      && ["wide", "long"].contains(flight?.fault ?? ""))
  }

  var botChasesOut: Bool {
    !settings.local && flight?.isFirstServeFault != true && flight?.hitter == 0 && (flight?.fault == "wide" || flight?.fault == "long")
  }

  func outBallChaseTarget(_ side: Int) -> Vec? {
    guard side == 0 || settings.local, acceptsCourtMovement,
      let flight, flight.hitter != side, ["wide", "long"].contains(flight.fault ?? "") else { return nil }
    return Self.own(side, flight.contact)
  }

  @discardableResult
  mutating func dismissAffirmation() -> Bool {
    guard showsAffirmation, var resolution = pointResolution else { return false }
    resolution.elapsed = resolution.duration
    pointResolution = resolution
    if flight != nil { ball = worldBall.courtPosition }
    return true
  }

  mutating func stepPointResolution(_ dt: Double) {
    guard var resolution = pointResolution, resolution.isWaiting else { return }
    if resolution.celebration == .saluteCrowd, resolution.baselineWalk == nil, let winner = coach.records.last?.winner {
      resolution.baselineWalk = BaselineWalk(side:winner,origin:players[winner].pos)
    }
    resolution.elapsed = min(resolution.duration, resolution.elapsed + dt)
    pointResolution = resolution
    if flight != nil { ball = worldBall.courtPosition }
    if botChasesOut, let impact = resolution.impact {
      // Follow the rebound for a few steps while it is still on screen.
      let chase = impact.ball(after: min(PointResolution.resultDelay, resolution.elapsed + 0.14))
      players[1].destination = Self.own(1, chase.position)
    }
    updateFootwork(min(dt,0.04))
    if let walk = resolution.baselineWalk {
      let position = walk.position(at:resolution.elapsed)
      players[walk.side].pos = position
      players[walk.side].destination = position
      players[walk.side].velocity = .zero
    }
    if phase == .serveFault && !resolution.isWaiting { prepareSecondServe() }
  }
}
