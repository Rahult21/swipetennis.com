import Foundation
import simd

/// Court coordinates in metres: x runs across the court, y is height, z runs toward the near baseline.
typealias CourtPoint3D = SIMD3<Float>

extension Vec {
  func world(height: Float = 0) -> CourtPoint3D {
    CourtPoint3D(Float(x), height, Float(y))
  }
}

func serviceImpact(at feet: Vec, side: Int, explosive: Bool, leftHanded: Bool = false) -> CourtPoint3D {
  let facing: Float = side == 0 ? 1 : -1
  return feet.world() + CourtPoint3D((leftHanded ? -0.35 : 0.35) * facing, explosive ? 2.88 : 2.73, -0.32 * facing)
}

extension SIMD3 where Scalar == Float {
  var courtPosition: Vec { Vec(x: Double(x), y: Double(z)) }
}

extension Vec {
  /// Continue the strike-to-bounce bearing to a given court depth.
  func projected(from origin: Vec, toDepth depth: Double) -> Vec {
    let dz = y-origin.y
    guard abs(dz) > 0.00001 else { return self }
    return Vec(x: x+(depth-y)*(x-origin.x)/dz, y: depth)
  }
}

enum CourtNet {
  static let middle = PracticeEngine.width / 2
  static let centerHeight = 0.9144
  static let postHeight = 1.0668
  static let strapWidth = 0.0508
  static let ballRadius = 0.0335
  // Doubles net posts sit three feet outside each doubles sideline.
  static let halfSpan = 10.9728 / 2 + 0.9144
  static let posts = (middle-halfSpan)...(middle+halfSpan)

  static func height(at x: Double) -> Double {
    let relative = min(1,abs(x-middle)/halfSpan)
    return centerHeight + (postHeight-centerHeight)*relative*relative
  }

  static func crossing(from origin: Vec, to landing: Vec) -> (x: Double, fraction: Double)? {
    let before = origin.y-PracticeEngine.net, after = landing.y-PracticeEngine.net
    guard before*after < 0 else { return nil }
    let fraction = before/(before-after)
    let x = origin.x+(landing.x-origin.x)*fraction
    return posts.contains(x) ? (x,fraction) : nil
  }
}

/// Inside faces of the padded court perimeter in the 3D stadium (metres).
/// A dead ball can carry deep into the run-off and lose speed against a pad.
enum CourtRunoff {
  static let rearBoard: Float = 9.68
  static let side: ClosedRange<Double> = -10.84...19.07
  static let depth: ClosedRange<Double> = -9.82...33.59

  static func afterPlay(_ position: Vec) -> Vec {
    func rebound(_ value: Double, within limits: ClosedRange<Double>) -> Double {
      if value < limits.lowerBound { return limits.lowerBound+0.25*(limits.lowerBound-value) }
      if value > limits.upperBound { return limits.upperBound-0.25*(value-limits.upperBound) }
      return value
    }
    return Vec(x:rebound(position.x,within:side),y:rebound(position.y,within:depth))
  }
}

enum MatchPace {
  static let metresPerSecondPerMPH = 0.44704
  static let run = (6 * metresPerSecondPerMPH)...(10 * metresPerSecondPerMPH)
  static let rally = 40.0...50.0

  static func step(from: Vec, toward target: Vec, during dt: Double) -> Vec {
    let distance = from.distance(to:target)
    guard distance > 0 else { return from }
    let fraction = min(1,run.upperBound*max(0,dt)/distance)
    return Vec(x:from.x+(target.x-from.x)*fraction,y:from.y+(target.y-from.y)*fraction)
  }
}

extension BallFlight {
  var launchPoint: CourtPoint3D { strikeOrigin ?? from.world(height: serve ? 2.73 : 0.93) }
  /// Initial 3D displacement per unit of pre-bounce flight progress (metres).
  var initialPathDerivative: Double {
    let horizontal = launchPosition.distance(to: landing)
    let rise = ballisticLob == true ? 4.905*pow(time(at:0.8),2) : Double.pi*loft*1.7
    let vertical = netImpactFraction.map { (rise-Double(launchPoint.y))*$0 }
      ?? ((fault == "net" ? 0.45 : 0) - Double(launchPoint.y) + rise)
    let factor = initialDragFactor
    return hypot(horizontal*factor,vertical*(ballisticLob == true ? 1 : factor))
  }

  private var initialDragFactor: Double {
    guard let drag = airDrag, drag > 0.0001 else { return 1 }
    return expm1(drag)/drag
  }

  mutating func setLaunchSpeed(kph: Double) {
    duration = 3.6 * initialPathDerivative / (0.8 * kph)
  }

  mutating func setRallySpeed(mph: Double, scale: Double = 1) {
    let speed = clamp(mph, MatchPace.rally.lowerBound, MatchPace.rally.upperBound) * scale * MatchPace.metresPerSecondPerMPH
    let range = launchPosition.distance(to:landing)
    airDrag = min(0.60,range*(kind == .slice || kind == .drop ? 0.025 : 0.014))
    if ballisticLob == true {
      // The upper launch angle reaches the chosen landing point with a
      // descending lob. Solve the flight time before recomputing its apex.
      let g = 9.81, h = Double(launchPoint.y)
      // Long defensive lobs need a flatter launch. Relax drag if the target
      // is beyond the range of the chosen speed with this much air resistance.
      let maximumRange = speed/g*sqrt(speed*speed+2*g*h)
      if range*initialDragFactor > maximumRange { airDrag = nil }
      let effectiveRange = range*initialDragFactor
      let energy = speed*speed + g*h
      let discriminant = energy*energy - g*g*(effectiveRange*effectiveRange + h*h)
      let time = sqrt(2*(energy+sqrt(max(0,discriminant))))/g
      duration = time/0.8
      let riseSpeed = 0.5*g*time-h/time
      loft = (h*0.5+riseSpeed*riseSpeed/(2*g))/1.7
    } else {
      duration = initialPathDerivative / (0.8*speed) * (isOutFlight ? 1.25 : 1)
    }
  }

  mutating func setLobArc(apex desiredApex: Double) {
    // Choose hang time from the ball's height and gravity. The simulation
    // keeps running at match speed while the defender recovers from the dive.
    let release = Double(launchPoint.y)
    let apex = max(release+0.12, desiredApex)
    let ascent = sqrt(2 * (apex - release) / 9.81)
    let descent = sqrt(2 * apex / 9.81)
    duration = (ascent + descent) / 0.8
    ballisticLob = true
    loft = (apex - release / 2) / 1.7
  }

  var launchSpeedKPH: Int {
    Int((3.6 * initialPathDerivative / max(0.001, time(at: 0.8))).rounded())
  }
  var launchPosition: Vec { strikeOrigin?.courtPosition ?? from }

  /// The return window ends here. Older saved flights sometimes stored an
  /// endpoint straight ahead of the bounce even on a diagonal shot.
  var reboundEnd: Vec {
    if extendedReboundDuration != nil && !serve { return contact }
    if power != nil && power != .ace { return landing.projected(from:launchPosition,toDepth:contact.y) }
    if serve {
      let depth = hitter == 0 ? min(-0.45,contact.y) : max(PracticeEngine.length+0.45,contact.y)
      return landing.projected(from:launchPosition,toDepth:depth)
    }
    let dx = landing.x-launchPosition.x, dz = landing.y-launchPosition.y
    let distance = hypot(dx,dz)
    guard distance > 0.00001 else { return landing }
    // A short angle can travel almost parallel to the net. Limit the return
    // window by distance along the shot before it runs off the side of court.
    // End the ordinary swing window slightly in front of the receiver’s feet.
    // Placing a footwork marker farther back must not speed up the rebound.
    let depth = reboundDepth ?? abs(contact.y-landing.y)
    let travel = min(depth*1.35,depth*distance/max(0.00001,abs(dz)))
    return Vec(x:landing.x+travel*dx/distance,y:landing.y+travel*dz/distance)
  }

  /// Let a deep ball reach a receiver who is holding the baseline. The
  /// original strike, bounce, bearing and horizontal rebound speed are fixed.
  mutating func extendReceiveWindow(to depth: Double, side: Int) {
    guard side == 0 ? depth > contact.y : depth < contact.y else { return }
    let distance = landing.distance(to: reboundEnd)
    guard distance > 0.001 else { return }
    let previousDuration = reboundDuration
    let speed = rallyReboundSpeed ?? distance / previousDuration
    contact = landing.projected(from: launchPosition, toDepth: depth)
    reboundDepth = abs(depth - landing.y)
    let end = serve ? reboundEnd : contact
    extendedReboundDuration = max(previousDuration, landing.distance(to: end) / speed)
  }

  var reboundDuration: Double {
    if let extendedReboundDuration { return extendedReboundDuration }
    let ordinary = max(0.001,0.2*duration)
    // A power shot can travel from midcourt through the baseline after it
    // lands. Give that distance real time, including the kick of a wide ace.
    if power != nil {
      let incidentSpeed = launchPosition.distance(to:landing)/max(0.001,duration*0.8)
      let exitSpeed = min(25,max(3,incidentSpeed*(power == .overhead ? 0.88 : 0.78)))
      return max(ordinary,landing.distance(to:reboundEnd)/exitSpeed)
    }
    if let speed = rallyReboundSpeed {
      let rise = max(0.001,landing.distance(to:reboundEnd)/speed)
      // Keep moving past the ordinary strike point while the ball is still playable.
      return min(2*rise,max(0.20,rise))
    }
    if airDrag != nil {
      // A low drop completes its second bounce in just under half a second.
      // A drive rises through the playable window, a slice skids below it.
      return max(ordinary,kind == .drop ? 0.475 : kind == .slice ? 0.32 : 0.43)
    }
    return ordinary
  }

  private var rallyReboundSpeed: Double? {
    guard let surface = rallyReboundSurface, fault == nil, power == nil else { return nil }
    let drag = airDrag ?? 0
    let endOfFlightFactor = drag > 0.0001 ? -expm1(-drag)/drag : 1
    let incidentSpeed = launchPosition.distance(to:landing) * endOfFlightFactor / max(0.001,0.8*travelDuration)
    return incidentSpeed > 0.001 ? incidentSpeed * surface.reboundCarry : nil
  }

  var isDeepDrive: Bool {
    let inside = hitter == 0 ? landing.y : PracticeEngine.length-landing.y
    return rallyReboundSurface != nil && !serve && fault == nil && power == nil
      && rallyDive == nil && !defendedAttack && (stroke == .groundstroke || stroke == .slice)
      && (0...2.25).contains(inside)
  }

  var reboundPathEnd: Vec {
    let end = reboundEnd
    guard let speed = rallyReboundSpeed else { return end }
    let distance = landing.distance(to:end)
    guard distance > 0.001 else { return end }
    let scale = speed * reboundDuration / distance
    return Vec(x:landing.x+(end.x-landing.x)*scale,y:landing.y+(end.y-landing.y)*scale)
  }

  var reboundRiseFraction: Double {
    guard let speed = rallyReboundSpeed else { return 1 }
    return clamp(landing.distance(to:reboundEnd)/(speed*reboundDuration),0.001,1)
  }

  func cupContactProgress(at elapsed: Double) -> Double {
    var sample = self
    sample.elapsed = elapsed
    return sample.progress
  }

  func time(at progress: Double) -> Double {
    let bounce = 0.8*travelDuration
    if progress > 0.8 { return bounce+(progress-0.8)/0.2*reboundDuration }
    if let drag = airDrag, drag > 0.0001 {
      return bounce*expm1(drag*progress/0.8)/expm1(drag)
    }
    return progress*travelDuration
  }

  func courtPosition(at progress: Double) -> Vec {
    let before = progress <= 0.8
    let a = before ? launchPosition : landing, b = before ? landing : reboundPathEnd
    let t = clamp(before ? progress/0.8 : (progress-0.8)/0.2,0,1)
    if t == 1 { return b }
    return Vec(x: a.x+(b.x-a.x)*t, y: a.y+(b.y-a.y)*t)
  }

  /// Build the requested drive, then shorten its original trajectory to the
  /// instant the ball reaches the tape. The same flight is relayed to peers.
  mutating func shapeDrive(overNetAt height: Double, speed: Double, scale: Double = 1) -> Bool {
    guard fault == nil, let crossing = CourtNet.crossing(from:launchPosition,to:landing) else {
      setRallySpeed(mph:speed,scale:scale)
      return false
    }
    let progress = 0.8*crossing.fraction
    let chord = Double(launchPoint.y)*(1-crossing.fraction)
    let arch = 1.7*sin(.pi*crossing.fraction)
    loft = max(0,(height-chord)/arch)
    setRallySpeed(mph:speed,scale:scale)
    guard altitude(at:progress)-CourtNet.ballRadius < CourtNet.height(at:crossing.x) else { return false }
    let impactTime = time(at:progress)
    landing = Vec(x:crossing.x,y:PracticeEngine.net)
    contact = landing
    duration = impactTime/0.8
    airDrag = airDrag.map { $0*crossing.fraction }
    netImpactFraction = crossing.fraction
    fault = "net"
    returnedShortBall = false
    receiverWrongFooted = nil
    explanation = "The drive caught the net tape."
    return true
  }

  func altitude(at progress: Double) -> Double {
    if progress <= 0.8 {
      let t = clamp(progress/0.8,0,1), ground: Double = fault == "net" ? 0.45 : 0
      if let fraction = netImpactFraction {
        let original = t*fraction
        return Double(launchPoint.y)*(1-original)+sin(original * .pi)*loft*1.7
      }
      if ballisticLob == true {
        let elapsed = time(at:progress), hang = time(at:0.8)
        return Double(launchPoint.y)*(1-elapsed/hang) + 4.905*elapsed*(hang-elapsed)
      }
      return Double(launchPoint.y)*(1-t)+ground*t+sin(t * .pi)*loft*1.7
    }
    let t = clamp((progress-0.8)/0.2,0,1)
    if power == .overhead { return 5.5*sin(t * .pi/2) }
    if kind == .drop { return 0.28*4*t*(1-t) }
    let kick = (serveProfile?.kick ?? 1)*(power == .ace ? 1.25 : 1)
    let surfaceBounce = rallyReboundSurface?.bounce ?? 1
    let arc = min(2,t/reboundRiseFraction)
    return sin(arc * .pi/2)*(kind == .slice ? 0.54 : 1.14)*kick*surfaceBounce
  }

  func worldBall(at progress: Double) -> CourtPoint3D {
    courtPosition(at: progress).world(height: Float(altitude(at: progress)))
  }

  /// Continue from the last reachable ball. Normal drives crest near the
  /// return window, then descend, bounce again and lose horizontal speed.
  func runout(after elapsed: Double) -> CourtPoint3D {
    let t = clamp(elapsed,0,PointResolution.resultDelay)
    let end = reboundPathEnd, h = max(0,altitude(at: 1))
    let fallTime = sqrt(2*h/9.81), first = min(t,fallTime), after = max(0,t-first)
    let rebound = after*max(0,4.0*fallTime-4.905*after)
    let height = max(0,h-4.905*first*first)+rebound
    let groundSpeed = kind == .drop ? 0.17 : 0.64
    let travelTime = -expm1(-0.22*first)/0.22
      + groundSpeed*exp(-0.22*first)*(-expm1(-2.8*after))/2.8
    let scale = travelTime/reboundDuration
    let position = Vec(x:end.x+(end.x-landing.x)*scale,y:end.y+(end.y-landing.y)*scale)
    // During the result beat the power smash is still above the 2.24 m
    // backstop. Its high rebound clears the padding and carries into the seats.
    let final = power == .overhead ? position : CourtRunoff.afterPlay(position)
    return final.world(height:Float(height))
  }
}

extension PracticeEngine {
  var worldBall: CourtPoint3D {
    if let resolution = pointResolution {
      if let impact = resolution.impact {
        let rebound = impact.ball(after: resolution.elapsed)
        return rebound.position.world(height: Float(rebound.height))
      }
      if let flight, flight.progress >= 1 { return flight.runout(after: resolution.elapsed) }
    }
    if let serve = servePreparation, phase == .serving {
      let feet = players[serve.server].pos
      return ServiceToss.ball(feet:feet,side:serve.server,progress:Float(serve.tossProgress ?? 0),explosive:queuedPower == .ace,leftHanded:athleteModel(serve.server).leftHanded)
    }
    return flight.map { $0.worldBall(at: $0.progress) } ?? ball.world()
  }
}
