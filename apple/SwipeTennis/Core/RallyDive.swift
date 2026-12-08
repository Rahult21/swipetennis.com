import Foundation

/// Count a rally once when it offers a legal return to a human receiver.
struct DiveRotation: Codable {
  var rallies = 0
  var counted = false
  var completed = false

  mutating func newPoint() { counted = false; completed = false }
  mutating func offer() -> Bool {
    if !counted { counted = true; rallies = min(3,rallies+1) }
    return rallies == 3 && !completed
  }
  mutating func landed() { rallies = 0; completed = true }
}

struct RallyDive: Codable {
  let progress: Double
  let landing: Vec
  let takeoff: Vec

  static let flightTime = 0.37
  static let reach = 1.31

  init?(game: PracticeEngine, shot: BallFlight, side: Int) {
    let runner = game.players[side]
    // Prefer a low interception before the bounce. A defender deeper in the
    // court takes the rising ball instead. Both targets lie on the real flight.
    for progress in [0.735,0.755,0.875,0.905,0.935] {
      let ball = shot.worldBall(at:progress)
      let target = ball.courtPosition
      let distance = runner.pos.distance(to:target)
      guard (0.20...0.88).contains(ball.y), distance >= 1.60,
        (target.y-PracticeEngine.net)*(side == 0 ? 1 : -1) > 0.56 else { continue }
      let direction = Vec(x:(target.x-runner.pos.x)/distance,y:(target.y-runner.pos.y)/distance)
      // Forward and lateral dives keep the player looking at the ball.
      guard direction.y*(side == 0 ? 1 : -1) < 0.54 else { continue }
      let landing = Vec(x:target.x-direction.x*Self.reach,y:target.y-direction.y*Self.reach)
      let takeoff = Vec(x:landing.x-direction.x*0.86,y:landing.y-direction.y*0.86)
      let approachTime = shot.time(at:progress)-Self.flightTime
      guard approachTime > 0.12, PracticeEngine.own(side,landing).distance(to:landing) < 0.025,
        runner.pos.distance(to:takeoff) <= game.runningReach(side,toward:takeoff,in:approachTime)*0.86+0.06 else { continue }
      self.progress = progress; self.landing = landing; self.takeoff = takeoff
      return
    }
    return nil
  }
}

extension PracticeEngine {
  mutating func offerRallyDive() {
    guard demo == nil, assist == nil, queuedPower == nil, var shot = flight,
      !shot.serve, shot.fault == nil, shot.power == nil, !shot.trainingApproach, !shot.trainingReply,
      shot.hitter == 1 || settings.local else { return }
    if diveRotation == nil { diveRotation = DiveRotation() }
    guard diveRotation!.offer(), !shot.isDefensiveLob, !shot.defendedAttack else { return }
    let side = 1-shot.hitter
    // A human opponent keeps their chosen placement. The solo opponent can
    // choose a reachable passing angle before striking; the ball never steers in flight.
    if let plan = RallyDive(game:self,shot:shot,side:side) {
      shot.rallyDive = plan
    } else if !settings.local, shot.stroke == .groundstroke || shot.stroke == .slice || shot.stroke == .lob {
      let runner = players[side].pos
      let across: Double = runner.x < Self.width/2 ? 1 : -1
      for offset in [3.7,2.8,2.1] {
        var candidate = shot
        candidate.kind = .cross
        candidate.stroke = .groundstroke
        candidate.ballisticLob = nil
        candidate.loft = 1.04
        candidate.landing = Self.aim(shot.hitter,Vec(x:runner.x+across*offset,y:runner.y-0.9))
        candidate.contact = Self.receiveMark(landing:candidate.landing,receiver:side)
        candidate.setRallySpeed(mph:45,scale:settings.rallySpeedScale(for:shot.hitter))
        if let plan = RallyDive(game:self,shot:candidate,side:side) {
          candidate.rallyDive = plan; shot = candidate; break
        }
      }
    }
    if shot.rallyDive != nil { flight = shot }
  }

  mutating func approachRallyDive(_ dive: RallyDive, shot: BallFlight, side: Int) {
    guard players[side].netEffort == nil else { return }
    let remaining = shot.time(at:dive.progress)-shot.elapsed
    guard remaining <= RallyDive.flightTime else { return }
    let feet = players[side].pos
    guard remaining > 0.06, feet.distance(to:dive.landing) <= MatchPace.run.upperBound*remaining else {
      flight?.rallyDive = nil
      return
    }
    var effort = NetEffort(stroke:.dive,serial:contactSerial,startTime:time,impactTime:time+remaining,
      progress:dive.progress,from:feet,landing:dive.landing,target:shot.worldBall(at:dive.progress),
      reachable:true,afterBounce:dive.progress>0.8,entryVelocity:players[side].velocity)
    effort.fullExtension = true
    switch settings.surface {
    case .clay: effort.slideDuration = 0.32
    case .grass: effort.slideDuration = 0.27
    case .hard: effort.slideDuration = 0.19
    }
    players[side].netEffort = effort
    players[side].destination = dive.landing
  }
}
