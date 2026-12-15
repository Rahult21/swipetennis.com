import Foundation

/// A mark for the last braking step and a point on the unmodified rebound.
/// Keep both with the flight so the bot, touch controls and replay preparation
/// don't independently change the contact side during the last stride.
struct DriveSetup: Codable {
  let mark: Vec
  let progress: Double
  let stance: StrokeStance
  let brakingDelay: Double

  // The last step is straight up court. Keep the guide and the locked
  // route stationary while the player transfers onto the front foot.
  static let lead = 0.64
  static let transfer = 0.085
  static let stepTime = 0.13
  static let brake = 2.05
  static let followThrough = 0.18

  func velocity(for player: CourtPlayer, incoming: BallFlight, bot: Bool,
                distance: Double, speedLimit: Double, acceleration: Double, dt: Double) -> (Vec,Double) {
    let remaining = incoming.time(at:progress)-incoming.elapsed
    let braking = min(acceleration,13.5)*Self.brake
    let committed = incoming.swipeFinishedAt != nil || bot
    let sign = incoming.hitter == 1 ? 1.0 : -1.0
    let impact = incoming.courtPosition(at:progress)
    let ahead = (player.pos.y-impact.y)*sign
    let canTransfer = remaining >= 0 && remaining < 0.055 && ahead > 0.18
      && player.pos.distance(to:impact) <= BallContactWindow.driveReach
    if committed && remaining <= Self.stepTime && (distance < 0.11 || canTransfer) && player.velocity.length < 1.30 {
      // Push off the rear foot into court. Keep the guide still as the
      // centre of mass passes through it, even on a diagonal chase.
      let room = distance < 0.11 ? Self.transfer+(player.pos.y-mark.y)*sign : min(Self.transfer,ahead-0.15)
      let push = clamp(room/max(dt,0.045),0,min(0.76,speedLimit))
      let brakingNow = player.velocity.y*sign > 0 || abs(player.velocity.x) > 0.05
      return (Vec(x:0,y:-sign*push),brakingNow ? braking : acceleration)
    }
    // Limit the next step by both the stopping distance (including this
    // tick's travel) and time left before the racket meets the ball.
    let half = braking*dt*0.5
    let stop = sqrt(2*braking*distance+half*half)-half
    // A late swipe changes shot timing, never the time needed to stop.
    // Leave a full tick to load the outside foot before contact.
    let limit = max(0,braking*(remaining-dt-(bot ? 0 : 0.018)))
    let speed = min(speedLimit,stop,limit)
    let scale = speed/max(0.0001,distance)
    let desired = Vec(x:(mark.x-player.pos.x)*scale,y:(mark.y-player.pos.y)*scale)
    return (desired,speed < player.velocity.length ? braking : acceleration)
  }
}

extension PracticeEngine {
  /// Choose the highest comfortable rising contact that leaves time to stop.
  /// Running all the way to the end of the rebound wastes the braking stride.
  func driveSetup(_ side: Int, incoming f: BallFlight) -> DriveSetup? {
    let player = players[side]
    guard demo == nil, assist == nil, queuedPower == nil,
          f.rallyReboundSurface != nil, !f.serve, f.power == nil, f.fault == nil,
          f.stroke == .groundstroke, f.kind != .lob, f.kind != .drop,
          !f.defendedAttack, f.rallyDive == nil, player.netEffort == nil,
          !attacking[side], !Self.isShortBall(f,receiving:side),
          !BallContactWindow.inServiceBox(player.pos,side:side) else { return nil }
    let sign = side == 0 ? 1.0 : -1.0
    let hand = athleteModel(side).leftHanded ? -sign : sign
    let bot = side == 1 && !settings.local
    let delay = bot && settings.avatarBot != nil ? max(0,reactAt-time) : 0
    let origin = player.pos
    let rise = f.reboundRiseFraction
    let carry = abs(f.reboundPathEnd.y-f.landing.y)*rise
    guard carry > 0.05 else { return nil }
    let hold = !bot && player.receiveFlight != contactSerial
    let heldDepth = (origin.y-f.landing.y)*sign
    // A player still reading the shot must be able to catch a later
    // bounce-timed swipe. Reserve the deeper edge of the same window.
    let reading = !bot && f.swipeFinishedAt == nil
    let reboundSpeed = carry/(rise*f.reboundDuration)
    let reserve = reading ? min(2.55,0.18*reboundSpeed-0.46) : 0
    let minimum = max(0.30,((hold ? heldDepth : 0)-DriveSetup.lead)/carry)
    let first = min(1.45,1/rise,max(0.90,minimum,(reserve-DriveSetup.lead)/carry))
    let high = f.courtPosition(at:0.8+0.2*first*rise)
    let offset = (high.x-Self.width/2)*hand
    let around = !bot && f.receiverResetAtWhite == true && f.kind == .cross && offset < -0.22
    let natural: StrokeStance = offset >= -0.0001 ? .forehand : .backhand
    // Shorten the retreat in small increments. Reserve a separate turn
    // and plant for a runaround, or take the natural backhand instead.
    var best: DriveSetup?
    var bestMargin = -Double.infinity
    for stance in around ? [.forehand, natural] : [natural] {
      let spacing = reading ? 0.65 : (stance == .forehand ? 0.79 : 0.73)
      for index in 0...16 {
        let fraction = max(0.30, first - 0.05*Double(index))
        let progress = 0.8 + 0.2*rise*fraction
        let ball = f.courtPosition(at:progress)
        // On the low rise reach farther to the side and a little less
        // in front. That trims the diagonal without crowding either arm.
        let low = reading ? 0 : clamp((0.55-fraction)/0.25,0,1)
        let width = (spacing+(delay > 0 ? -0.05 : 0.035)*low)*(stance == .forehand ? hand : -hand)
        let lead = DriveSetup.lead-0.15*low
        var mark = Self.own(side,Vec(x:ball.x-width,y:ball.y+sign*lead))
        if hold { mark.y = receivingDepth(mark.y,side:side) }
        // Keep room for a late swipe only when the diagonal also leaves
        // enough braking distance. Otherwise intercept earlier on the rise.
        if (mark.y-f.landing.y)*sign < reserve-0.001 { break }
        guard mark.distance(to:ball) <= BallContactWindow.driveReach else { continue }
        let distance = origin.distance(to:mark)
        let (cap,acceleration,_) = runningLimits(side,toward:mark,distance:distance,settingDrive:true)
        let along = (player.velocity.x*(mark.x-origin.x)+player.velocity.y*(mark.y-origin.y))/max(0.001,distance)
        let initial = min(cap,along)
        let turn = sqrt(max(0,player.velocity.length*player.velocity.length-along*along))/acceleration
        let available = f.time(at:progress)-f.elapsed-delay-turn-(stance != natural ? 0.18 : 0)
        // Accelerate, cruise, brake. Project the incoming velocity onto
        // this route so a wrong-footed first step consumes real time.
        let traction = settings.surface == .clay ? 0.74 : settings.surface == .grass ? 0.89 : 1
        let brake = min(acceleration,13.5)*DriveSetup.brake*traction
        let peak = min(cap,sqrt((2*distance+initial*initial/acceleration)/(1/acceleration+1/brake)))
        let ramp = max(0,(peak-initial)/acceleration)
        let cruise = max(0,distance-(initial+peak)*ramp/2-peak*peak/(2*brake))
        let margin = available-ramp-cruise/cap-peak/brake
        let setup = DriveSetup(mark:mark,progress:progress,stance:stance,
          brakingDelay:min(0.24,max(0,(reading ? 0.005 : 0.04)-margin)))
        if margin >= DriveSetup.stepTime { return setup }
        if stance == natural && margin > bestMargin {
          best = setup
          bestMargin = margin
        }
      }
    }
    // A genuine scramble still uses the existing reach / dive rules.
    return bestMargin >= (reading ? -0.35 : -0.12) ? best : nil
  }
}

enum RallyContact: String, Codable {
  case neutral, planted, stretched, diving
  var pace: Double {
    switch self {
    case .planted: return 1.2
    case .stretched, .diving: return 0.8
    case .neutral: return 1
    }
  }
}

extension CourtPlayer {
  var energyLevel: Double { energy ?? 1 }

  func rallyContact(gap: Double) -> RallyContact {
    if gap <= PracticeEngine.contactRadius, settled >= 0.18, velocity.length < 2.2 { return .planted }
    if gap > PracticeEngine.contactRadius || velocity.length > 3.2 || (settled > 0 && settled < 0.075) { return .stretched }
    return .neutral
  }

  mutating func expendEnergy(pace: Double, distance: Double, dt: Double, late: Bool) {
    let excess = max(0, pace - 1)
    let spent = distance * excess * (late ? 0.036 : 0.024)
    let recovered = excess < 0.06 ? dt * 0.005 : 0
    energy = clamp(energyLevel - spent + recovered, 0, 1)
  }
}

extension PracticeEngine {
  var lateMatch: Bool {
    if scoring.format == .tiebreak {
      return (scoring.points.max() ?? 0) >= (settings.isCareer ? 5 : 4)
    }
    return scoring.games.reduce(0, +) >= 5
  }

  func runningLimits(_ side: Int, toward target: Vec, distance: Double, settingDrive: Bool = false) -> (speed: Double, acceleration: Double, effort: Double) {
    let p = players[side], bot = side == 1 && !settings.local
    let chasing = bot && flight?.hitter == 0 && phase == .live
    let effort = bot ? (chasing ? 1+0.5*clamp((distance-2)/5,0,1) : 1) : p.runPace ?? 1
    let gait: Double
    let guidedPositioning = !bot && p.runPace != nil && flight?.hitter == side
      && (p.recoveryFlight == contactSerial || followingApproach[side])
    if guidedPositioning && (effort == MovementGuide.automaticPace || effort == MovementGuide.boostedPace) {
      gait = effort
    } else if !bot && p.receiveFlight == contactSerial {
      gait = clamp(effort,0.80,1.25)*(p.swingStrength != nil && showsGoldenContact(side) ? 1.25 : 1)
    }
    else if bot { gait = settingDrive ? 1 : min(1,0.90*effort) }
    else if quickNetFeet(side) { gait = 2*min(1,effort) }
    else { gait = (showsGoldenContact(side) ? 1.5 : 1)*clamp(effort,0.6,1.5) }
    let fatigue = 0.70+0.30*min(1,p.energyLevel/0.9)
    let turning = flight?.receiverWrongFooted == true && flight?.hitter == 1-side && phase == .live
    // Take a crossover step when a drive forces a long retreat. Keep the
    // fatigue, wrong-foot penalty and sprint ceiling on the initial push.
    let backingUp = !bot && flight?.hitter == 1-side && flight?.isDeepDrive == true
      && (target.y-p.pos.y)*(side == 0 ? 1.0 : -1.0) > 0.35
    let base = bot ? settings.opponentRunSpeed(chasingDrop:flight?.hitter == 0 && flight?.kind == .drop) : (backingUp ? MatchPace.run.upperBound : 3.65)
    let forwardVelocity = p.velocity.x*(target.x-p.pos.x)+p.velocity.y*(target.y-p.pos.y)
    let braking = p.velocity.length > 1 && (forwardVelocity < 0 || distance < p.velocity.length*p.velocity.length/18)
    let traction = settings.surface == .clay ? (braking ? 0.71 : 0.96) : settings.surface == .hard ? 1.07 : (braking ? 0.89 : 1)
    let firstStep = settingDrive && flight?.isDeepDrive == true && flight?.hitter != side && distance > 1.35
      && p.velocity.length < MatchPace.run.upperBound && !turning
    let acceleration = (firstStep ? 17.0 : 11)*(bot ? PracticeSettings.opponentMovementMultiplier : gait)*fatigue*traction
    let slowAssist = guidedPositioning && effort == MovementGuide.automaticPace
    let minimum = slowAssist ? 0 : MatchPace.run.lowerBound
    let maximum = bot ? settings.opponentRunCeiling : MatchPace.run.upperBound
    let pace = clamp(base*gait*fatigue*(turning ? 0.6 : 1),minimum,maximum)
    return (pace,acceleration,effort)
  }

  /// Back up along the rebound when there is time. On a rushed diagonal
  /// chase, cut across to meet the rising ball instead of chasing its tail.
  func deepReceiveMark(_ side: Int, incoming: BallFlight) -> Vec {
    let player = players[side]
    let sign = side == 0 ? 1.0 : -1.0
    let carry = abs(incoming.reboundPathEnd.y-incoming.landing.y)
    let space = min(2.95,carry+0.35)
    let depth = incoming.landing.y+sign*space
    let behind = incoming.landing.projected(from:incoming.launchPosition,toDepth:depth)
    let arrival = incoming.time(at:0.8)+0.08
    let margin = runningReach(side,toward:behind,in:arrival)-player.pos.distance(to:behind)
    let spacing = max(2.10,space+min(0,margin))
    let y = incoming.landing.y+sign*spacing
    return Self.own(side,incoming.landing.projected(from:incoming.launchPosition,toDepth:y))
  }

  /// Leave space on the racket side of the body before a reachable
  /// groundstroke. The original target stays valid for rushed or net replies.
  func forehandFootworkTarget(_ side: Int, incoming: BallFlight, toward target: Vec) -> Vec {
    if let setup = incoming.driveSetup { return setup.mark }
    let player = players[side]
    if incoming.takeAfterBounce == true, incoming.hitter != side, incoming.kind != .drop,
       player.netEffort == nil, target == incoming.contact {
      // Keep the receiving guide fixed while making room for the rising
      // ball beside the body. Include its sideways travel after the bounce.
      let rise = incoming.courtPosition(at:0.8+0.14*incoming.reboundRiseFraction)
      let wing = rise.x < Self.width/2 ? -1.0 : 1.0
      let x = target.x + clamp(rise.x-wing*0.56-target.x,-0.58,0.58)
      let stance = Self.own(side,Vec(x:x,y:target.y))
      // A late diagonal chase still needs the direct route to the guide.
      let time = incoming.time(at:0.8) - incoming.elapsed
      if player.destination == stance || player.pos.distance(to:stance) <= runningReach(side,toward:stance,in:time) {
        if BallContactWindow.groundstroke(flight:incoming,player:stance) != nil { return stance }
      }
      return target
    }
    guard demo == nil, incoming.hitter != side, incoming.fault == nil, incoming.power == nil,
          incoming.rallyDive == nil, player.netEffort == nil, incoming.kind != .lob,
          incoming.stroke != .volley, incoming.stroke != .overhead, !incoming.defendedAttack,
          !BallContactWindow.inServiceBox(target,side:side), incoming.progress < 0.94 else { return target }
    let hand = ((side == 0) != athleteModel(side).leftHanded) ? 1.0 : -1.0
    let runaround = (side == 0 || settings.local) && incoming.receiverResetAtWhite == true
      && !incoming.serve && incoming.kind == .cross
      && (target.x-Self.width/2)*hand < -0.22
    guard var window = BallContactWindow.groundstroke(flight:incoming,player:target),
          window.exit >= incoming.progress else { return target }
    var stance = target
    for _ in 0..<3 {
      let ball = incoming.worldBall(at:max(window.entry,incoming.progress))
      let ballSide = (Double(ball.x)-Self.width/2)*hand
      guard ballSide > 0.18 || (runaround && ballSide < -0.22) else { return target }
      let adjustment = (Double(ball.x)-target.x)*hand - 0.42
      stance = Self.own(side,Vec(x:target.x+hand*clamp(adjustment,-0.72,0.20),y:target.y))
      guard let contact = BallContactWindow.groundstroke(flight:incoming,player:stance),
            contact.exit >= incoming.progress else { return target }
      window = contact
    }
    let time = incoming.time(at:window.entry)-incoming.elapsed - (runaround ? 0.18 : 0)
    let alreadyThere = player.pos.distance(to:stance) < 0.20
    guard alreadyThere || time > 0.18 &&
      player.pos.distance(to:stance) <= runningReach(side,toward:stance,in:time)+(runaround ? 0.20 : Self.contactRadius) else { return target }
    // Verify the new contact still lies on the open side after moving the stance.
    let ball = incoming.worldBall(at:max(window.entry,incoming.progress))
    guard (Double(ball.x)-stance.x)*hand > 0.16 else { return target }
    return stance
  }

  /// Horizontal distance a runner can cover before a specific ball arrives.
  /// A wrong-footed first step uses time to reverse the existing velocity.
  func runningReach(_ side: Int, toward target: Vec, in seconds: Double) -> Double {
    let p = players[side], distance = p.pos.distance(to:target)
    guard distance > 0.001, seconds > 0 else { return 0 }
    let (cap,acceleration,_) = runningLimits(side,toward:target,distance:distance)
    let toward = min(cap,(p.velocity.x*(target.x-p.pos.x)+p.velocity.y*(target.y-p.pos.y))/distance)
    let ramp = min(seconds,(cap-toward)/acceleration)
    return max(0,toward*ramp+0.5*acceleration*ramp*ramp+cap*(seconds-ramp))
  }

  /// Take the last running steps toward a wide ball, then leave the court
  /// to lift it. An ordinary stroke in racket reach keeps its input window.
  mutating func prepareJumpLob(_ side: Int, incoming: BallFlight, dt: Double) {
    let p = players[side]
    guard incoming.driveSetup == nil, demo == nil, queuedPower == nil, assist == nil, incoming.hitter != side,
          incoming.fault == nil, incoming.power == nil, incoming.missedSwingWindow != true,
          p.netEffort == nil, incoming.progress < 0.98 else { return }
    let impact = incoming.kind == .drop ? 0.91 : 0.99
    let remaining = incoming.time(at: impact)-incoming.elapsed
    guard remaining > 0.07 && remaining <= 0.82 else { return }
    let ball = incoming.worldBall(at: impact)
    let target = ball.courtPosition
    let dx = target.x-p.pos.x, dy = target.y-p.pos.y
    let gap = hypot(dx,dy)
    guard gap > Self.contactRadius+0.30, gap <= 4.0 else { return }
    let direction = Vec(x: dx/gap,y: dy/gap)
    let ordinaryTravel = runningReach(side,toward:target,in:remaining)
    // If the current position already offers a normal stroke, the player
    // keeps that timing window even when the end of the rebound is farther away.
    guard gap-ordinaryTravel > Self.contactRadius, contactWindow(side) == nil else { return }
    // Pick a landing behind the string bed. At most a racket's reach is
    // supplied by the airborne stroke; the rest is covered by moving feet.
    var landing = Self.own(side,Vec(x: target.x-0.76*direction.x,y: target.y-0.76*direction.y))
    if side == 0 || settings.local { landing.y = receivingDepth(landing.y,side:side) }
    let travel = p.pos.distance(to:landing)
    guard landing.distance(to:target) <= 0.91,
          remaining <= max(0.34,0.16+travel/MatchPace.run.upperBound), travel <= MatchPace.run.upperBound*remaining else { return }
    players[side].netEffort = NetEffort(stroke:.jumpLob,serial:contactSerial,startTime:time-dt,
      impactTime:time-dt+remaining,progress:impact,from:p.pos,landing:landing,target:ball,
      reachable:true,afterBounce:true,entryVelocity:p.velocity)
    players[side].destination = landing
    players[side].recoveryFlight = nil
  }

  // A committed lateral or forward chase can finish in a dive beyond ordinary racket reach.
  mutating func attemptRunningDive(_ side: Int, incoming: BallFlight, guided: Bool = false) {
    let p = players[side]
    guard incoming.takeAfterBounce != true, incoming.driveSetup == nil, demo == nil, assist == nil, queuedPower == nil, incoming.power == nil, incoming.fault == nil,
          !incoming.trainingApproach, incoming.opponentError == nil, incoming.dropReachable != false, (guided || incoming.kind != .drop),
          p.netEffort == nil, p.diveDecision != contactSerial, incoming.progress >= 0.84,
          BallContactWindow.atNet(p.pos,side:side) else { return }
    let remaining = incoming.time(at: 1) - incoming.elapsed
    guard remaining > 0, remaining <= 0.22 else { return }
    let impact = incoming.worldBall(at: 1)
    let to = guided ? impact.courtPosition : incoming.contact
    let gap = p.pos.distance(to: to)
    let toward = (p.velocity.x * (to.x - p.pos.x) + p.velocity.y * (to.y - p.pos.y)) / max(0.001, gap)
    let residual = gap - (guided ? runningReach(side, toward: to, in: remaining) : max(0, toward) * remaining)
    if guided {
      guard residual > Self.contactRadius, residual <= 1.85, contactWindow(side) == nil else { return }
    } else {
      guard p.velocity.length > 1.8, toward > 1.2, residual > 1.15, residual <= 1.85 else { return }
    }
    let ahead = (p.pos.y - to.y) * (side == 0 ? 1.0 : -1.0)
    guard guided || ahead >= -0.15 || abs(to.x - p.pos.x) >= abs(ahead) else { return }
    players[side].diveDecision = contactSerial
    let landing = Self.own(side, Vec(x: to.x - (to.x - p.pos.x) * 0.76 / gap,
                                    y: to.y - (to.y - p.pos.y) * 0.76 / gap))
    guard BallContactWindow.atNet(landing,side:side), gap-MatchPace.run.upperBound*remaining <= 1.25 else { return }
    players[side].netEffort = NetEffort(stroke: .dive, serial: contactSerial, startTime: time,
      impactTime: time + remaining, progress: 1, from: p.pos, landing: landing,
      target: impact, reachable: true, afterBounce: true)
    players[side].destination = landing
  }
}
