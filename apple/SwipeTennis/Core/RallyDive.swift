import Foundation

struct RallyDive: Codable {
  let progress: Double
  let landing: Vec
  let takeoff: Vec

  static let flightTime = 0.37
  static let reach = 1.31

  init?(game: PracticeEngine, shot: BallFlight, side: Int) {
    let runner = game.players[side]
    guard BallContactWindow.atNet(runner.pos,side:side), !shot.isDefensiveLob,
          shot.kind != .lob, shot.kind != .drop,
          BallContactWindow.netOpportunity(flight:shot,player:runner.pos,side:side,after:0) == nil else { return nil }
    // A full extension is a last resort on a wide passing shot. Do not
    // redirect a playable ball or backpedal to manufacture a dive.
    for progress in [0.735,0.755] {
      let ball = shot.worldBall(at:progress)
      let target = ball.courtPosition
      let distance = runner.pos.distance(to:target)
      guard (0.20...0.88).contains(ball.y), distance >= 1.60,
        (target.y-PracticeEngine.net)*(side == 0 ? 1 : -1) > 0.56 else { continue }
      let direction = Vec(x:(target.x-runner.pos.x)/distance,y:(target.y-runner.pos.y)/distance)
      // Forward and lateral dives keep the player looking at the ball.
      guard abs(direction.x) > 0.8, direction.y*(side == 0 ? 1 : -1) < 0.12 else { continue }
      let landing = Vec(x:target.x-direction.x*Self.reach,y:target.y-direction.y*Self.reach)
      let takeoff = Vec(x:landing.x-direction.x*0.86,y:landing.y-direction.y*0.86)
      let approachTime = shot.time(at:progress)-Self.flightTime
      guard approachTime > 0.12, BallContactWindow.atNet(landing,side:side),
        BallContactWindow.atNet(takeoff,side:side),
        distance > game.runningReach(side,toward:target,in:shot.time(at:progress)-DriveSetup.stepTime)+0.90,
        runner.pos.distance(to:takeoff) <= game.runningReach(side,toward:takeoff,in:approachTime)*0.86+0.06 else { continue }
      self.progress = progress; self.landing = landing; self.takeoff = takeoff
      return
    }
    return nil
  }
}

extension PracticeEngine {
  mutating func planNetPlay() {
    guard demo == nil, assist == nil, queuedPower == nil, var shot = flight,
          !shot.serve, shot.fault == nil, shot.power == nil, !shot.defendedAttack,
          !shot.trainingApproach, !shot.trainingReply else { return }
    let side = 1-shot.hitter
    let feet = players[side].pos
    let close = BallContactWindow.atNet(feet,side:side)
    // A ball passing the player deep can still require a standing block.
    // For a short feed, hold the run behind the bounce and take the rise.
    let depth = (feet.y-shot.landing.y)*(side == 0 ? 1.0 : -1.0)
    shot.takeAfterBounce = !close && Self.isShortBall(shot,receiving:side)
      && shot.kind != .lob && !shot.isDefensiveLob && depth >= -0.90
    shot.rallyDive = close ? RallyDive(game:self,shot:shot,side:side) : nil
    flight = shot
  }

  mutating func approachRallyDive(_ dive: RallyDive, shot: BallFlight, side: Int) {
    guard players[side].netEffort == nil else { return }
    let remaining = shot.time(at:dive.progress)-shot.elapsed
    guard remaining <= RallyDive.flightTime else { return }
    let feet = players[side].pos
    guard BallContactWindow.atNet(feet,side:side), remaining > 0.06, feet.distance(to:dive.landing) <= MatchPace.run.upperBound*remaining else {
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
