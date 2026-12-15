import Foundation

enum NetStroke: String, Codable {
  case volley, overhead, dive, jump, jumpLob
  var overhead: Bool { self == .overhead || self == .jump }
  var extended: Bool { self == .dive || self == .jump }
  var recovery: Double { self == .dive ? 0.94 : self == .jumpLob ? 0.38 : 0.32 }
}

struct NetEffort: Codable {
  private let recordedStroke: NetStroke
  private let runningLob: Bool?
  var stroke: NetStroke { runningLob == true ? .jumpLob : recordedStroke }
  let serial: Int
  let startTime, impactTime, progress: Double
  let from, landing: Vec
  let target: CourtPoint3D
  let reachable: Bool
  var afterBounce: Bool?
  var fullExtension: Bool?
  var slideDuration: Double?
  var recovery: Double { fullExtension == true ? 1.03+(slideDuration ?? 0.26)*0.68 : stroke.recovery }
  var entryVelocity: Vec?

  private enum CodingKeys: String, CodingKey {
    case recordedStroke = "stroke", runningLob, serial, startTime, impactTime, progress
    case from, landing, target, reachable, afterBounce, entryVelocity, fullExtension, slideDuration
  }

  init(stroke: NetStroke, serial: Int, startTime: Double, impactTime: Double, progress: Double,
       from: Vec, landing: Vec, target: CourtPoint3D, reachable: Bool, afterBounce: Bool? = nil,
       entryVelocity: Vec? = nil) {
    // Cup snapshots also go to earlier builds. They can still decode the
    // moving reach and the host's outgoing lob while a new client shows the jump.
    self.recordedStroke = stroke == .jumpLob ? .volley : stroke
    self.runningLob = stroke == .jumpLob ? true : nil
    self.serial = serial
    self.startTime = startTime
    self.impactTime = impactTime
    self.progress = progress
    self.from = from
    self.landing = landing
    self.target = target
    self.reachable = reachable
    self.afterBounce = afterBounce
    self.entryVelocity = entryVelocity
  }

  func position(at time: Double) -> Vec {
    if stroke == .jumpLob || fullExtension == true {
      // Run through the takeoff, then carry the same momentum to landing.
      let duration = max(0.001,impactTime-startTime)
      let distance = from.distance(to:landing)
      guard distance > 0.0001 else { return landing }
      let direction = Vec(x:(landing.x-from.x)/distance,y:(landing.y-from.y)/distance)
      let entry = entryVelocity ?? .zero
      let initial = clamp(entry.x*direction.x+entry.y*direction.y,0,MatchPace.run.upperBound)
      let average = min(MatchPace.run.upperBound,distance/duration)
      // Spend the available time accelerating, then carry the same horizontal
      // speed through contact. A Hermite curve can demand an impossible burst
      // halfway through a long reach and leave the feet behind the racket.
      let slack = max(0,MatchPace.run.upperBound-average)*duration
      let ramp = min(0.24,duration*0.5,2*slack/max(0.001,MatchPace.run.upperBound-initial))
      let cruise = (distance-initial*ramp*0.5)/max(0.001,duration-ramp*0.5)
      let t = clamp(time-startTime,0,duration)
      let rising = min(t,ramp)
      let travel = initial*rising+0.5*(cruise-initial)*rising*rising/max(0.0001,ramp)+cruise*(t-rising)
      let stopTime = fullExtension == true ? (slideDuration ?? 0.26) : 0.10
      let braking = clamp(time-impactTime,0,stopTime)
      let carry = cruise*braking*(1-braking/(2*stopTime))
      // Fade out the incoming cross-step as the runner turns onto the line.
      let cross = ramp > 0 ? rising*pow(1-rising/ramp,2) : 0
      return Vec(x:from.x+direction.x*(travel+carry)+(entry.x-direction.x*initial)*cross,
                 y:from.y+direction.y*(travel+carry)+(entry.y-direction.y*initial)*cross)
    }
    let duration = impactTime - startTime + 0.10
    let u = StrokeAnimation.ease((time - startTime) / max(0.10, duration))
    return Vec(x: from.x + (landing.x - from.x) * u, y: from.y + (landing.y - from.y) * u)
  }
}

extension BallFlight {
  var isDefensiveLob: Bool { kind == .lob && (contactQuality == .diving || jumpLob == true || netExchangeLob) }
}

/// One contact clock shared by the simulation, swing preparation and drawn ball.
struct BallContactWindow {
  static let driveReach = 1.05
  let entry: Double
  var exit: Double
  let volley: Bool
  var overhead = false
  var netStroke: NetStroke?
  var reachable = true

  static func inServiceBox(_ p: Vec, side: Int) -> Bool {
    let depth = (p.y - PracticeEngine.net) * (side == 0 ? 1.0 : -1.0)
    return (0...PracticeEngine.width).contains(p.x) && (0...(PracticeEngine.net - ServeGeometry.serviceLine)).contains(depth)
  }

  static let volleyDepth = 8 * 0.3048

  static func atNet(_ feet: Vec, side: Int) -> Bool {
    inServiceBox(feet,side:side) && abs(feet.y-PracticeEngine.net) <= volleyDepth+1e-9
  }

  /// Search only the nearby section of the airborne trajectory, in metres. Prefer
  /// a shot from planted feet if the same ball will enter comfortable reach.
  static func netOpportunity(flight: BallFlight, player: Vec, side: Int, after: Double) -> Self? {
    guard flight.takeAfterBounce != true, inServiceBox(player, side: side), flight.hitter != side, !flight.serve,
      flight.fault == nil, flight.power == nil, after < 0.8 else { return nil }
    let origin = flight.worldBall(at: 0)
    let from = Vec(x: Double(origin.x), y: Double(origin.z))
    guard let section = intersection(from: from, to: flight.landing, player: player, radius: 1.95) else { return nil }
    let start = section.lowerBound * 0.8, end = section.upperBound * 0.8
    guard after <= end else { return nil }
    let steps = max(1, Int(ceil((end-start) * from.distance(to: flight.landing) / (0.8 * 0.09))))
    let sign = side == 0 ? 1.0 : -1.0
    var best: Self?, bestCost = Double.infinity
    for i in 0...steps {
      let t = max(after, start + (end - start) * Double(i) / Double(steps))
      let point = flight.worldBall(at: t)
      let h = Double(point.y), z = Double(point.z), dx = Double(point.x) - player.x
      let ahead = (player.y - z) * sign
      guard h >= 0.14, (z - PracticeEngine.net) * sign >= 0.05, ahead >= -0.45 else { continue }
      let gap = hypot(dx, ahead)
      let stroke: NetStroke, cost: Double
      var touch = true
      if h >= 2.13 {
        guard flight.kind != .slice && flight.kind != .drop else { continue }
        let reach = hypot(gap / 1.0, max(0, h - 2.16) / 1.00)
        guard reach <= 1.16 else { continue }
        stroke = h <= 2.66 && gap <= 0.74 ? .overhead : .jump
        touch = reach <= 1
        cost = (stroke == .overhead ? 0 : 2) + reach
      } else if gap <= 0.90 {
        stroke = .volley
        cost = 0.8 + t
      } else {
        let reach = hypot(dx / 1.70, ahead / 1.22)
        guard atNet(player,side:side), h <= 1.72, (abs(dx) >= 0.48 || ahead >= 0.85), reach <= 1.14 else { continue }
        stroke = .dive
        touch = reach <= 1
        cost = 3 + reach
      }
      let priority = cost + (touch ? 0 : 6)
      if priority < bestCost {
        bestCost = priority
        best = Self(entry: t, exit: t, volley: true, overhead: stroke.overhead, netStroke: stroke, reachable: touch)
      } else if best?.netStroke == stroke, !stroke.extended, touch, let previous = best,
        t - previous.exit <= max(0.00001, (end-start)/Double(steps) + 0.000001) {
        best?.exit = t
      }
    }
    return best
  }

  static func next(
    flight: BallFlight, player: Vec, side: Int, after progress: Double? = nil
  ) -> BallContactWindow? {
    guard flight.fault == nil, flight.hitter != side else { return nil }
    let current = progress ?? flight.progress
    if inServiceBox(player, side: side) {
      if let air = netOpportunity(flight: flight, player: player, side: side, after: current), air.reachable { return air }
      if let ground = groundstroke(flight: flight, player: player), ground.exit >= current { return ground }
      return nil
    }
    if let window = overhead(flight: flight, player: player, side: side), window.exit >= current {
      return window
    }
    if let window = volley(flight: flight, player: player, side: side), window.exit >= current {
      return window
    }
    if let window = groundstroke(flight: flight, player: player), window.exit >= current {
      return window
    }
    return nil
  }

  static func volley(flight: BallFlight, player: Vec, side: Int, allowOutFlight: Bool = false) -> BallContactWindow? {
    guard flight.takeAfterBounce != true, !flight.serve, flight.fault == nil || (allowOutFlight && flight.isOutFlight), flight.hitter != side else {
      return nil
    }
    let dy = flight.landing.y - flight.launchPosition.y
    guard abs(dy) > 0.001,
      let segment = intersection(from: flight.launchPosition, to: flight.landing, player: player, radius: 0.9)
    else { return nil }
    let ownSide = ((side == 0 ? 12.685 : 11.085) - flight.launchPosition.y) / dy
    let lowBall: Double
    if flight.ballisticLob == true {
      lowBall = descendingLobProgress(flight, height: 1.7) / 0.8
    } else {
      lowBall = flight.loft >= 2 ? 1 - asin(min(1, 1.7 / (flight.loft * 1.7))) / .pi : 0
    }
    let entry = max(segment.lowerBound, ownSide, lowBall) * 0.8
    let exit = min(segment.upperBound * 0.8, 0.76)
    guard entry < exit else { return nil }
    return BallContactWindow(entry: entry, exit: exit, volley: true)
  }

  private static func descendingLobProgress(_ flight: BallFlight, height: Double) -> Double {
    var high = 0.4, low = 0.8
    for _ in 0..<12 {
      let t = (high + low) / 2
      if flight.altitude(at: t) > height { high = t } else { low = t }
    }
    return low
  }

  static func overheadTarget(flight: BallFlight, side: Int) -> (point: Vec, progress: Double)? {
    guard !flight.serve, flight.kind != .drop, flight.kind != .slice,
      flight.fault == nil, flight.hitter != side else { return nil }
    if flight.ballisticLob == true || flight.isDefensiveLob {
      guard flight.altitude(at: 0.4) >= 2.55 else { return nil }
      let progress = descendingLobProgress(flight, height: 2.55)
      let point = flight.courtPosition(at: progress)
      guard (point.y - PracticeEngine.net) * (side == 0 ? 1 : -1) > 0.7 else { return nil }
      return (point, progress)
    }
    guard flight.loft >= 2 else { return nil }
    let fraction = 1 - asin(min(1, 2.65 / (flight.loft * 1.7))) / .pi
    let point = Vec(
      x: flight.launchPosition.x + (flight.landing.x - flight.launchPosition.x) * fraction,
      y: flight.launchPosition.y + (flight.landing.y - flight.launchPosition.y) * fraction)
    guard side == 0 ? point.y > PracticeEngine.net + 0.7 : point.y < PracticeEngine.net - 0.7 else {
      return nil
    }
    return (point, fraction * 0.8)
  }

  static func overhead(flight: BallFlight, player: Vec, side: Int) -> BallContactWindow? {
    guard let target = overheadTarget(flight: flight, side: side),
      player.distance(to: target.point) <= PracticeEngine.contactRadius + 0.000001 else { return nil }
    if flight.ballisticLob == true || flight.isDefensiveLob {
      return Self(entry: target.progress, exit: target.progress, volley: true, overhead: true, netStroke: .overhead)
    }
    guard let segment = intersection(
        from: flight.launchPosition, to: flight.landing, player: player,
        radius: PracticeEngine.contactRadius)
    else { return nil }
    let peak = flight.loft * 1.7
    let high = 1 - asin(min(1, 2.95 / peak)) / .pi
    let low = 1 - asin(min(1, 2.2 / peak)) / .pi
    let entry = max(high, segment.lowerBound) * 0.8
    let exit = min(low, segment.upperBound) * 0.8
    guard entry <= exit else { return nil }
    return BallContactWindow(entry: entry, exit: exit, volley: true, overhead: true)
  }

  /// A compact block uses the actual ball path and can be played off the hip.
  static func cupPickup(flight: BallFlight, player: Vec, side: Int, from: Double, through: Double) -> Double? {
    func reachable(from start: Double, to end: Double) -> Double? {
      guard end >= start else { return nil }
      // Sample both ends and the closest point: a fast rebound can cross reach between ticks.
      let a = flight.courtPosition(at: start), b = flight.courtPosition(at: end)
      let dx = b.x - a.x, dy = b.y - a.y
      let nearest = clamp(((player.x-a.x)*dx + (player.y-a.y)*dy) / max(0.000001, dx*dx + dy*dy), 0, 1)
      return [end, start + nearest * (end - start), start].first { progress in
        let ball = flight.worldBall(at: progress)
        let depth = ball.courtPosition.y
        return ball.y >= 0.12 && ball.y <= 2.1
          && (side == 0 ? depth > PracticeEngine.net : depth < PracticeEngine.net)
          && player.distance(to: ball.courtPosition) <= 1.20
      }
    }
    if let rebound = reachable(from: max(0.800001, from), to: through) { return rebound }
    guard !flight.serve, flight.takeAfterBounce != true else { return nil }
    return reachable(from: from, to: min(0.799999, through))
  }

  static func groundstroke(flight: BallFlight, player: Vec) -> BallContactWindow? {
    // A moving player may pass close to the ball before reaching the guide. Let that player
    // finish positioning instead of forcing an early, off-balance return outside yellow.
    if flight.serve, flight.power == nil {
      // The baseline mark lies on the rebound. Stepping in can meet it earlier.
      guard let segment = intersection(from: flight.landing, to: flight.reboundEnd,
        player: player, radius: PracticeEngine.contactRadius) else { return nil }
      let entry = max(0.81,0.8+segment.lowerBound*0.2)
      let exit = 0.8+segment.upperBound*0.2
      guard entry <= exit else { return nil }
      return Self(entry: entry, exit: exit, volley: false)
    }
    if flight.isDeepDrive || flight.driveSetup != nil {
      // Intersect the moving ball with the actual feet. Prefer the
      // planned strike only inside this physically reachable interval.
      let end = flight.reboundPathEnd
      guard let segment = intersection(from:flight.landing,to:end,player:player,radius:driveReach) else { return nil }
      let sign = flight.hitter == 1 ? 1.0 : -1.0
      let pastHip = ((player.y-flight.landing.y)*sign+0.65)/max(0.001,abs(end.y-flight.landing.y))
      let rise = flight.reboundRiseFraction
      let exit = min(1.7*rise,segment.upperBound,pastHip)
      let preferred = flight.driveSetup.map { min(exit,($0.progress-0.8)/0.2) } ?? 0
      let entry = max(0.30*rise,segment.lowerBound,preferred)
      guard entry <= exit else { return nil }
      return Self(entry:0.8+0.2*entry,exit:0.8+0.2*exit,volley:false)
    }
    guard player.distance(to: flight.contact) <= PracticeEngine.contactRadius + 0.000001 else {
      return nil
    }
    let end = flight.reboundEnd
    let hand = Vec(x:player.x+end.x-flight.contact.x,y:player.y+end.y-flight.contact.y)
    guard
      let segment = intersection(
        from: flight.landing, to: flight.reboundPathEnd, player: hand,
        radius: PracticeEngine.contactRadius)
    else { return nil }
    // Let the ball rise off the bounce, then strike as soon as it enters racket reach.
    let rise = flight.reboundRiseFraction
    let entry = 0.8 + max((flight.serve && flight.serveNumber == 2 ? 0.04 : 0.06) * rise, segment.lowerBound * 0.2)
    let exit = 0.8 + 0.2 * min(1.7*rise,segment.upperBound)
    guard entry <= exit else { return nil }
    return BallContactWindow(entry: entry, exit: exit, volley: false)
  }

  private static func intersection(from: Vec, to: Vec, player: Vec, radius: Double) -> ClosedRange<
    Double
  >? {
    let dx = to.x - from.x
    let dy = to.y - from.y
    let lengthSquared = dx * dx + dy * dy
    if lengthSquared < 0.000001 { return player.distance(to: from) <= radius ? 0...1 : nil }
    let px = player.x - from.x
    let py = player.y - from.y
    let nearest = (px * dx + py * dy) / lengthSquared
    let distanceSquared = max(0, px * px + py * py - nearest * nearest * lengthSquared)
    guard distanceSquared <= radius * radius + 0.000001 else { return nil }
    let halfWindow = sqrt(max(0, radius * radius - distanceSquared) / lengthSquared)
    let entry = max(0, nearest - halfWindow)
    let exit = min(1, nearest + halfWindow)
    return entry <= exit ? entry...exit : nil
  }
}
