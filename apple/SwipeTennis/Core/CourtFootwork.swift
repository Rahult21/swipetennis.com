import Foundation
import simd

/// Step out with the travel-side foot, then bring the pushing foot back underneath the hips.
struct CourtFootwork {
  // A set tennis stance is wider than the 44 cm shoulder span of the avatar.
  static func setHalfWidth(_ readiness: Float) -> Float { 0.242 + 0.038 * readiness }

  private(set) var left = CourtPoint3D.zero
  private(set) var right = CourtPoint3D.zero
  private(set) var runBlend: Float = 0
  private(set) var approachRun: Float = 0
  private(set) var runYaw: Float = 0
  private(set) var footPitch = SIMD2<Float>.zero
  private(set) var armStride: Float = 0
  private(set) var gaitPhase: Float = 0
  private var shuffleLeft = CourtPoint3D.zero, shuffleRight = CourtPoint3D.zero
  private var running = false
  private var retreatTurn: Float = 1
  private(set) var supportCompression: Float = 0
  private var strideVelocity = CourtPoint3D.zero
  private var supportFeet = [CourtPoint3D?](repeating:nil,count:2)
  private var toeOffOffsets = [CourtPoint3D](repeating:.zero,count:2)
  private var previous: CourtPoint3D?
  private var leftSwings = false
  private var stepping = false
  private var replanting = false
  private var lateralDirection: Float = 0
  private var liftOff = CourtPoint3D.zero
  private var touchdown = CourtPoint3D.zero
  private var progress: Float = 0
  private var length: Float = 0.4

  // Anatomical side of the last lateral approach, independent of racket hand.
  private var approachSide: Float = 0
  private(set) var plantedSide: Float = 0
  private var insideStart = CourtPoint3D.zero, insideGoal = CourtPoint3D.zero
  private var firstStep: Float = 0
  private var crossing: Float?
  private var crossStart = CourtPoint3D.zero, crossGoal = CourtPoint3D.zero
  private var collecting: Float = 1
  private(set) var push: Float = 0
  var isTakingRecoveryStep: Bool { firstStep > 0 || crossing != nil }

  /// Take ownership of both ground contacts at the end of a receiver's hop.
  /// Subsequent strides pick each shoe up from its actual landing spot.
  mutating func landSplit(leftOffset: CourtPoint3D, rightOffset: CourtPoint3D) {
    left += leftOffset; right += rightOffset
    left.y = 0; right.y = 0
    shuffleLeft = left; shuffleRight = right
    stepping = false; replanting = false
  }

  mutating func advance(centre: CourtPoint3D, velocity: CourtPoint3D, destination: CourtPoint3D,
    facing: Float, strideBias: CourtPoint3D, dt: Float, readiness: Float = 1, surface: CourtSurface = .hard, rightStrideBias: CourtPoint3D = .zero, lateralDriveTime: Float? = nil, readyWidth: Float = 0, compactApproach: Bool = false, brakingVolley: Bool = false, runningDrive: Float? = nil,
    approach: (base: CourtPoint3D, lead: Float, baseline: Bool)? = nil,
    compactRun: Bool = false) {
    let restarted = previous.map { simd_distance(centre,$0) >= 1.8 } ?? true
    let forward = -velocity.z*facing
    let remaining = simd_distance(destination,centre)
    // A first step toward the net is already a running step, even when
    // the full sprint cycle hasn't taken over. Pick a narrower landing
    // lane for the free shoe. Leave the pushing foot on its original mark.
    if (compactApproach || approachRun > 0) && !restarted {
      let line = min(1,max(0,(forward-abs(velocity.x)*1.10)/0.84))
      let pace = min(1,max(0,(forward-0.32)/1.52))
      let room = min(1,max(0,(remaining-0.17)/0.68))
      let target: Float = compactApproach ? line*pace*room : 0
      approachRun += (target-approachRun)*(1-exp(-dt*(target > approachRun ? 27 : 16)))
      if target == 0 && approachRun < 0.001 { approachRun = 0 }
    } else { approachRun = 0 }
    let lastLeft = left, lastRight = right
    if let approach, let time = lateralDriveTime, !restarted,
       approachStride(base:approach.base,lead:approach.lead,baseline:approach.baseline,time:time,centre:centre,facing:facing,dt:dt) {
      shuffleLeft = left; shuffleRight = right; previous = centre
      return
    }
    approachStep = nil
    if landing != nil && (restarted || runningDrive == nil || lateralDriveTime == nil) {
      landing = nil; plantedSide = 0
    }
    if let wing = runningDrive, let time = lateralDriveTime, !restarted,
       closeStride(wing:wing,time:time,centre:centre,destination:destination,velocity:velocity,
                   facing:facing,dt:dt,surface:surface) {
      shuffleLeft = left; shuffleRight = right; previous = centre
      return
    }
    left = shuffleLeft
    right = shuffleRight
    if restarted || lateralDriveTime == nil {
      approachSide = 0; plantedSide = 0; firstStep = 0; crossing = nil; push = 0
    }
    if let time = lateralDriveTime, time < 0,
       abs(velocity.x) > max(1.25,abs(velocity.z)*1.3) {
      approachSide = velocity.x*facing > 0 ? 1 : -1
    }
    if let time = lateralDriveTime, !restarted,
       strokeStep(time:time,centre:centre,destination:destination,facing:facing,dt:dt) {
      previous = centre
      shuffleLeft = left; shuffleRight = right
      return
    }
    shuffle(centre:centre,velocity:velocity,destination:destination,facing:facing,
            strideBias:strideBias,rightBias:rightStrideBias,dt:dt,readiness:readiness,surface:surface,
            readyWidth:readyWidth,closingForStroke:lateralDriveTime.map { (-0.76 ... -0.12).contains($0) } ?? false)
    shuffleLeft = left
    shuffleRight = right
    if restarted {
      runBlend = 0; runYaw = 0; footPitch = .zero; armStride = 0; running = false
      supportCompression = 0; retreatTurn = 1; strideVelocity = .zero
      supportFeet = [nil,nil]; toeOffOffsets = [.zero,.zero]
      return
    }
    let speed = simd_length(velocity)
    let lateral = abs(velocity.x) > abs(velocity.z)
    var shufflePitch = SIMD2<Float>.zero
    if stepping && !replanting && speed > 0.2 {
      let strength = min(1,speed/3.4)
      let swing = leftSwings ? 0 : 1
      // Roll off the trailing forefoot as the outside shoe takes the weight.
      // The forward step presents a heel, the shuffle lands nearer the forefoot.
      shufflePitch[1-swing] = strength*(lateral ? 0.21 : 0.32)*progress*progress
      if !lateral && forward < -0.4 {
        // Backpedal on the forefoot and lower the heel under load.
        shufflePitch[1-swing] = strength*(0.23-0.17*sin(.pi*progress))
      }
      shufflePitch[swing] = strength*((lateral ? 0.21 : 0.32)*(1-progress)
        - (forward > 0.4 && !lateral ? 0.13 : 0.035)*progress)
    }
    let rollEase = 1-exp(-dt*36)
    // A shallow adjustment stays square to the net. On a longer chase the hips
    // turn and the legs alternate under the direction of travel.
    let retreat = !lateral && forward < -0.4
    if !running && abs(velocity.x) > 0.5 { retreatTurn = velocity.x*facing > 0 ? -1 : 1 }
    let wasRunning = running
    if running {
      running = speed > (retreat ? 2.9 : 2.45) && remaining > 0.48
    } else if speed > (retreat ? 3.4 : lateral ? 3.55 : 3.1) && remaining > 1.7 {
      running = true
      if runBlend < 0.02 {
        gaitPhase = simd_dot(right-left,velocity) > 0 ? 0.50 : 0
        strideVelocity = velocity
      }
    }
    // The shuffle runs underneath the sprint. After a long volley chase
    // its last footprint can be half a stride behind the landing shoe.
    // Carry the actual touchdown into the first braking step and send
    // only the raised shoe toward the new base.
    if brakingVolley && wasRunning && !running && runBlend > 0.85,
       min(lastLeft.y,lastRight.y) < 0.025, max(lastLeft.y,lastRight.y) > 0.055 {
      let swingLeft = lastLeft.y > lastRight.y
      let anchor = swingLeft ? lastRight : lastLeft
      let stale = swingLeft ? right : left
      // Carry a forward landing if it is beyond the ready stance or
      // the shuffle would lift that same shoe back into the air.
      let ahead = (centre.z-anchor.z)*facing
      if ahead > 0, ahead > 0.28 || stale.y > 0.05, simd_distance(stale,anchor) > 0.36 {
        left = lastLeft
        right = lastRight
        if swingLeft { right.y = 0 } else { left.y = 0 }
        shuffleLeft = left
        shuffleRight = right
        leftSwings = swingLeft
        liftOff = swingLeft ? left : right
        let width = (swingLeft ? -1 : Float(1))*facing
        let lead = velocity*(min(0.30,remaining)/max(0.01,speed))
        touchdown = centre+CourtPoint3D(width*0.23,0,0)+lead
        touchdown.x = anchor.x+width*max(0.28,width*(touchdown.x-anchor.x))
        touchdown.y = 0
        length = 0.45
        lateralDirection = 0
        progress = 0
        stepping = true
        replanting = false
      }
    }
    let settleRate: Float = speed < 0.12 ? 10 : 14
    runBlend += ((running ? 1 : 0)-runBlend)*(1-exp(-dt*(running ? 11 : settleRate)))
    let shuffleLoad: Float = stepping ? sin(.pi*progress) : 0
    supportCompression = shuffleLoad
    if runBlend < 0.002 {
      if runBlend > 0 { supportFeet = [nil,nil]; toeOffOffsets = [.zero,.zero] }
      runBlend = 0; footPitch += (shufflePitch-footPitch)*rollEase; armStride = 0
      return
    }
    // On contact the match can stop the runner in one tick. An airborne foot
    // keeps its direction and stride length while the planted foot brakes.
    let delta = velocity-strideVelocity
    strideVelocity += delta*min(1,dt*14.5/max(0.0001,simd_length(delta)))
    let strideSpeed = simd_length(strideVelocity)
    let direction = strideSpeed > 0.01 ? strideVelocity/strideSpeed : CourtPoint3D(0,0,-facing)
    // On a deep retreat open one hip for a crossover; keep the shoulders
    // sufficiently side-on to see the ball over the lead shoulder.
    let desiredYaw = retreat ? retreatTurn*(1.78+0.42*abs(direction.z))
      : -atan2(direction.x*facing,max(0.12,-direction.z*facing))
    // Reopen toward the net on a reversal. Both lateral lanes and the
    // side-on retreat fit within this range; chasing a wrapped heading
    // can turn the runner an entire revolution while slowing to a shuffle.
    let change = (desiredYaw-runYaw)*(1-exp(-dt*10))
    runYaw += max(-7.8*dt,min(7.8*dt,change))
    let across = CourtPoint3D(cos(runYaw)*facing,0,-sin(runYaw)*facing)
    // Cadence is bounded. Extra distance comes from stride length and a flight
    // phase between toe-off and the opposite foot's next ground contact.
    let lateralRally = lateral && lateralDriveTime != nil
    // Raúl recovers the trailing shoe sooner on open runs. Derive
    // reach from the shorter period to retain ground speed at the plant.
    let quick: Float = compactRun ? min(1,max(0,(strideSpeed-1.5)/2.5)) : 0
    let cadence = 3.10+strideSpeed*0.19+(lateralRally ? 0.24 : 0)
    let stepsPerSecond = min(5.15+0.20*quick,cadence+0.33*quick)
    let period = 2/stepsPerSecond
    gaitPhase = (gaitPhase+dt/period).truncatingRemainder(dividingBy:1)
    // Stay closer to the court on a baseline chase so a player can brake or
    // change direction. A full sprint forward still uses longer flight.
    let support = min(0.49,max(0.21,0.43-strideSpeed*0.015)+(lateralRally ? 0.10 : 0))
    let reach = strideSpeed*period*support*0.5
    let stepPhase = gaitPhase.truncatingRemainder(dividingBy:0.5)
    let compression = stepPhase < support ? sin(.pi*stepPhase/support) : 0
    supportCompression += (compression-shuffleLoad)*runBlend
    for index in 0...1 {
      let phase = (gaitPhase+Float(index)*0.5).truncatingRemainder(dividingBy:1)
      // Once turned into a run the feet land on either side of the travel
      // line. A side shuffle still uses its separate, wider support base.
      let lane = across * ((index == 0 ? -1 : 1)*(0.106-0.032*approachRun))
      let travel, lift, pitch: Float
      if phase < support {
        let contact = phase/support
        travel = reach*(1-2*contact); lift = 0
        pitch = -0.13*(1-contact) + 0.47*contact*contact
      } else {
        let flight = (phase-support)/(1-support)
        // Match ground speed at toe-off and touchdown to avoid a frozen shoe
        // at either end of the swing. The trailing heel recovers under the hip.
        let eased = flight*flight*(3-2*flight)
        travel = reach*(2*eased-1) - strideSpeed*period*(1-support)*flight*(1-flight)*(1-2*flight)
        let arc = sin(.pi*flight)
        // Recover the heel early, then lower the shoe as the knee swings
        // forward. A long, high float made ordinary chases look like bounds.
        let height = min(0.275,0.135+0.019*strideSpeed)*arc*(1.26-0.66*flight)*(lateralRally ? 0.72 : 1)
        lift = height*(1-quick*(0.10+0.16*flight))
        pitch = 0.47*(1-eased)-0.13*eased+(0.36-0.09*quick)*arc
      }
      var shoe = centre+lane+direction*travel+CourtPoint3D(0,lift,0)
      if phase < support {
        // A change of heading or speed moves the hip over a planted shoe.
        // Remember that first court contact until toe-off, including on a cut.
        if supportFeet[index] == nil { supportFeet[index] = shoe }
        let anchor = supportFeet[index] ?? shoe
        toeOffOffsets[index] = anchor-shoe
        shoe = anchor
      } else {
        supportFeet[index] = nil
        let flight = (phase-support)/(1-support)
        shoe += toeOffOffsets[index]*(1-flight*flight*(3-2*flight))
      }
      if index == 0 { left += (shoe-left)*runBlend } else { right += (shoe-right)*runBlend }
      let roll = shufflePitch[index]+(pitch-shufflePitch[index])*runBlend
      footPitch[index] += (roll-footPitch[index])*rollEase
    }
    armStride = cos(2*Float.pi*(gaitPhase-support*0.5))*runBlend
  }

  // Establish a staggered stance around the projected strike. Interpolate
  // from the actual sprint soles, not from the underlying shuffle cycle.
  private struct ApproachStep {
    let start: Float
    let lead: Float
    let front, rear, brake: CourtPoint3D
    var mark: CourtPoint3D
    var reach: Float = 0
    var gather: Float = 0
  }
  private var approachStep: ApproachStep?
  var settingApproach: Bool { approachStep != nil }
  var approachSupport: Int? {
    guard let step = approachStep, step.reach == 1 else { return nil }
    return step.lead > 0 ? 1 : 0
  }

  private mutating func approachStride(base: CourtPoint3D, lead: Float, baseline: Bool, time: Float,
    centre: CourtPoint3D, facing: Float, dt: Float) -> Bool {
    if approachStep == nil {
      guard time >= (baseline ? -0.34 : -0.295), time < -0.11 else { return false }
      let travel = base-centre
      let lane = CourtPoint3D(lead*facing*0.255,0,-0.195*facing)
      let brake = base-lane-travel*min(0.35,0.32/max(0.001,simd_length(travel)))
      approachStep = ApproachStep(start:time,lead:lead,front:lead > 0 ? right : left,
                                  rear:lead > 0 ? left : right,brake:brake,mark:base)
      landing = nil; approachSide = 0; plantedSide = 0
      firstStep = 0; push = 0; crossing = nil
      running = false; stepping = false; replanting = false
      supportFeet = [nil,nil]; toeOffOffsets = [.zero,.zero]
    }
    guard var step = approachStep else { return false }
    leftSwings = step.lead > 0
    guard time >= step.start-0.06, time < (baseline ? 0.205 : 0.145),
          time < 0.055 || simd_distance(centre,step.mark) < 0.31 else { return false }
    if step.reach < 1 {
      let correction = base-step.mark
      step.mark += correction*min(1,dt*3.2/max(0.001,simd_length(correction)))
    }
    let lane = CourtPoint3D(step.lead*facing*0.255,0,-0.195*facing)
    // Land the front shoe before contact, then bring the trailing foot
    // under the hip. Keep the plant in court coordinates through the hit.
    func phase(_ start: Float, _ end: Float) -> Float {
      let u = min(1,max(0,(time-start)/(end-start)))
      return u*u*(3-2*u)
    }
    // After a retreat the outside shoe brakes first. While it plants,
    // bring the lead foot under the body, then step toward the net.
    let loaded: Float = -0.19
    let underHip = step.mark+lane+CourtPoint3D(0,0,0.32*facing)
    // Let the foot with the longer trip start gathering first. Waiting
    // for the short step to finish can force a slide during the swing.
    let rearFirst = simd_distance(step.rear,step.mark-lane) > simd_distance(step.front,underHip)
    let stagger: Float = 0.035
    step.reach = max(step.reach,phase(baseline ? loaded : step.start,-0.060))
    step.gather = max(step.gather,baseline ? phase(step.start+(rearFirst ? 0 : stagger),loaded) : phase(-0.065,0.012))
    func place(_ from: CourtPoint3D, _ to: CourtPoint3D, _ u: Float, _ lift: Float) -> CourtPoint3D {
      var sole = from+(to-from)*u
      sole.y += lift*sin(.pi*u)*min(1,simd_distance(from,to)/0.42)
      return sole
    }
    let gatherLead = phase(step.start+(rearFirst ? stagger : 0),loaded)
    let leadStart = baseline ? place(step.front,underHip,gatherLead,0.036) : step.front
    let front = place(leadStart,step.mark+lane,step.reach,0.085)
    // Break up a long reach with a short support step. Only roll the
    // back toe forward once the other shoe is taking the weight.
    let brake = phase(step.start,step.start*0.52)
    let rear = baseline ? place(step.rear,step.mark-lane,step.gather,0.054)
      : brake < 1 ? place(step.rear,step.brake,brake,0.035)
      : place(step.brake,step.mark-lane,step.gather,0.043)
    left = step.lead > 0 ? rear : front
    right = step.lead > 0 ? front : rear
    let fade = exp(-dt*18)
    runBlend *= fade; armStride *= fade; footPitch *= fade; supportCompression *= fade
    approachStep = step
    return true
  }

  // One last stride owns both shoes. Blending a sprint into an unrelated
  // shuffle can otherwise lift both soles just as the player brakes.
  private struct Landing {
    let wing: Float
    let start: Float
    let outside, inside: CourtPoint3D
    var mark: CourtPoint3D
    var phase: Float = 0
    var gather: Float = 0
  }
  private var landing: Landing?
  private var recoveringRun = false
  var brakingDrive: Bool { landing != nil }
  // Keep the outside toe planted until the opening step can take weight.
  var openingRecovery: Bool { plantedSide != 0 && firstStep > 0 && firstStep < 0.76 }

  private mutating func closeStride(wing: Float, time: Float, centre: CourtPoint3D,
    destination: CourtPoint3D, velocity: CourtPoint3D, facing: Float, dt: Float, surface: CourtSurface) -> Bool {
    if landing == nil && (plantedSide != 0 || time < -0.265 || time >= -0.105) { return false }
    let outward = CourtPoint3D(wing*facing,0,0)
    let path = destination-centre
    let travel = min(1,max(0,-time)*simd_length(velocity)/max(0.001,simd_length(path)))
    let target = centre+path*travel+outward*0.33
    if landing == nil {
      // Inside one shuffle step the normal stroke plant is already
      // braking. Do not pick that foot up again for a running landing.
      guard simd_length(path) > 0.58,
            simd_dot(velocity,outward) > max(1.5,abs(velocity.z)*1.1) else { return false }
      landing = Landing(wing:wing,start:time,outside:wing > 0 ? right : left,
                        inside:wing > 0 ? left : right,mark:target)
      stepping = false; replanting = false; running = false
      supportFeet = [nil,nil]; toeOffOffsets = [.zero,.zero]
      approachSide = 0; lateralDirection = wing
    }
    guard var step = landing else { return false }
    let overrun = time >= 0 && simd_dot(centre-step.mark,outward) > 0.12
    if step.wing != wing || time < step.start-0.08 || overrun {
      landing = nil; plantedSide = 0; leftSwings = wing > 0
      return false
    }
    if time > 0.14 {
      // Hand both settled shoes to strokeStep. Preserve the outside mark
      // until the inside foot has opened toward the recovery target.
      landing = nil
      plantedSide = step.phase == 1 && step.gather == 1 ? wing : 0
      recoveringRun = plantedSide != 0
      collecting = 1; firstStep = 0; push = 0; crossing = nil
      leftSwings = wing > 0
      return false
    }
    // Track the projected belt only until touchdown. Keep the mark fixed
    // through impact, with a short decelerating skid on clay.
    let duration = max(0.08,-step.start-0.065)
    step.phase = min(1,max(step.phase+dt/duration,(time-step.start)/duration))
    let u = step.phase
    if u < 1 {
      let correction = target-step.mark
      step.mark += correction*min(1,dt*3.5/max(0.001,simd_length(correction)))
    } else {
      plantedSide = wing
      if surface == .clay {
        step.mark += outward*(max(0,min(1,-time/0.065))*dt*0.84)
      }
    }
    func stride(_ from: CourtPoint3D, _ to: CourtPoint3D, _ phase: Float, _ height: Float) -> CourtPoint3D {
      let smooth = phase*phase*(3-2*phase)
      var shoe = from+(to-from)*smooth
      shoe.y += height*min(1,simd_distance(from,to)/0.32)*sin(.pi*phase)
      return shoe
    }
    let outside = stride(step.outside,step.mark,u,0.092)
    // Let the push-off foot trail, then gather under the inside hip.
    step.gather = min(1,max(step.gather,(time-step.start-0.048)/(-step.start+0.005)))
    let inside = stride(step.inside,step.mark-outward*0.62-CourtPoint3D(0,0,0.09*facing),step.gather,0.077)
    left = wing > 0 ? inside : outside
    right = wing > 0 ? outside : inside
    let fade = exp(-dt*18)
    runBlend *= fade; armStride *= fade; footPitch *= fade; supportCompression *= fade
    landing = step
    return true
  }

  /// Hold a real landing through the turn. On a recovery command the inside
  /// shoe opens toward the target before the outside shoe leaves the court.
  private mutating func strokeStep(time: Float, centre: CourtPoint3D, destination: CourtPoint3D,
                                    facing: Float, dt: Float) -> Bool {
    let toTarget = destination-centre
    if plantedSide == 0 {
      guard approachSide != 0, time > -0.48, time < -0.035, runBlend < 0.27,
            simd_length(toTarget) < 0.63 else { return false }
      let shoe = approachSide > 0 ? right : left
      guard shoe.y < 0.022, (shoe.x-centre.x)*facing*approachSide > 0.20 else { return false }
      recoveringRun = false
      plantedSide = approachSide
      if plantedSide > 0 { right.y = 0 } else { left.y = 0 }
      insideStart = plantedSide > 0 ? left : right
      var delta = insideStart-shoe
      delta.y = 0
      if simd_length(delta) > 0.84 {
        // Finish the trailing shuffle. Leaving this shoe where the sprint
        // ended forces the pelvis down between feet more than a metre apart.
        insideGoal = shoe+simd_normalize(delta)*0.69
        insideGoal.y = 0
        collecting = 0
      } else { collecting = 1 }
      firstStep = 0; push = 0
      running = false; runBlend = 0; armStride = 0; supportCompression = 0
      supportFeet = [nil,nil]; toeOffOffsets = [.zero,.zero]
      stepping = false; replanting = false
    }
    let outsideRight = plantedSide > 0
    let outside = outsideRight ? right : left
    let inward: Float = -plantedSide*facing
    let returning = time >= 0 && toTarget.x*inward > 0.18 && abs(toTarget.x) > abs(toTarget.z)*0.7
    if let phase = crossing {
      let u = min(1,phase+dt/0.185)
      let arc = sin(.pi*u)
      var step = crossStart+(crossGoal-crossStart)*(u*u*(3-2*u))
      step.y += 0.096*arc
      step.z -= 0.070*facing*arc
      if outsideRight { right = step } else { left = step }
      footPitch[outsideRight ? 1 : 0] *= max(0,1-dt*13)
      crossing = u
      if u >= 1 {
        leftSwings = !outsideRight
        lateralDirection = -plantedSide
        plantedSide = 0; firstStep = 0; crossing = nil; push = 0
      }
      return true
    }
    if time > 0.58 || (firstStep == 0 && abs(centre.x-outside.x) > 0.62) ||
       (simd_length(toTarget) > 0.45 && !returning && firstStep == 0) {
      plantedSide = 0; firstStep = 0; push = 0
      return false
    }
    var inside = outsideRight ? left : right
    if returning || firstStep > 0 {
      if firstStep == 0 {
        insideStart = inside
        let distance = simd_length(toTarget)
        insideGoal = centre + CourtPoint3D(0.22*inward,0,0) + toTarget/distance*min(0.44,distance)
        if recoveringRun {
          // The recovery target can reverse before the runner has stopped.
          // Open from the gathered stance without reaching past the hips.
          let opening = max(0.17,min(0.22,0.58-(insideStart.x-centre.x)*inward))
          insideGoal = insideStart + CourtPoint3D(inward*min(opening,distance),0,
            max(-0.16,min(0.16,insideGoal.z-insideStart.z)))
          insideGoal.y = 0
        } else {
          // On a wide base the inside shoe may already be near the target.
          let step = (insideGoal.x-insideStart.x)*inward
          insideGoal.x += inward*max(0,min(0.25,distance)-step)
        }
      }
      firstStep = min(1,firstStep+dt/0.185)
      let u = firstStep*firstStep*(3-2*firstStep)
      inside = insideStart+(insideGoal-insideStart)*u
      inside.y += 0.092*sin(.pi*firstStep)
      push = sin(.pi*firstStep)
    } else {
      if collecting < 1 {
        collecting = min(1,collecting+dt/0.19)
        let u = collecting*collecting*(3-2*collecting)
        inside = insideStart+(insideGoal-insideStart)*u
        inside.y += 0.085*sin(.pi*collecting)
      } else { inside.y = max(0,inside.y-dt*0.75) }
    }
    let outsideIndex = outsideRight ? 1 : 0
    let pitch = 0.34*firstStep*firstStep
    footPitch[outsideIndex] += (pitch-footPitch[outsideIndex])*min(1,dt*30)
    footPitch[1-outsideIndex] *= max(0,1-dt*26)
    if outsideRight { left = inside } else { right = inside }
    if firstStep == 1 {
      // If the belt is still over the outside leg, gather with a shuffle
      // instead of crossing both feet in front of a trailing pelvis.
      let balanced = !recoveringRun || ((inside.x-centre.x)*inward < 0.39
        && toTarget.z*facing < 0.22*abs(toTarget.x))
      if toTarget.x*inward > 1.05 && returning && balanced {
        // The long recovery uses a crossover once the inside step has landed.
        // Pass on the courtward side of the support shoe and let it stay put.
        crossStart = outside
        crossGoal = inside + CourtPoint3D(inward*0.23,0,-facing*0.24)
        crossing = 0
        push = 1
      } else {
        leftSwings = !outsideRight
        lateralDirection = -plantedSide
        plantedSide = 0; firstStep = 0; push = 0
      }
    }
    return true
  }

  private mutating func shuffle(centre: CourtPoint3D, velocity: CourtPoint3D, destination: CourtPoint3D,
    facing: Float, strideBias: CourtPoint3D, rightBias: CourtPoint3D, dt: Float, readiness: Float,
    surface: CourtSurface, readyWidth: Float, closingForStroke: Bool) {
    let base = CourtPoint3D((Self.setHalfWidth(readiness) + readyWidth) * facing, 0, (0.025 + 0.03 * readiness) * facing)
    guard let last = previous, simd_distance(centre, last) < 1.8 else {
      previous = centre; left = centre - base; right = centre + base
      stepping = false; replanting = false; lateralDirection = 0
      return
    }
    previous = centre
    let speed = simd_length(velocity)
    let travel = simd_distance(centre, last)
    let remaining = simd_distance(destination, centre)
    let lateral = abs(velocity.x) > max(0.09, abs(velocity.z) * 1.1)
    let direction: Float = lateral ? (velocity.x * facing > 0 ? 1 : -1) : 0
    if !stepping {
      let moving = speed > 0.12 && remaining > 0.04
      let retreat = velocity.z*facing > abs(velocity.x)
      length = lateral ? min(0.57, 0.15 + speed * 0.13)
        : retreat ? min(0.48,0.19+speed*0.085) : min(0.78, 0.21 + speed * 0.13)
      if surface == .grass { length *= 0.84 }
      if closingForStroke, lateral, speed > 1.15, remaining < 1.45 {
        // Trade the long reaching step for a quicker closing step. Once
        // lifted, the shoe keeps this landing target until it touches down.
        let compact = min(1,max(0,(1.45-remaining)/0.87))
        length *= 1-0.24*compact
      }
      let lead = moving ? velocity / speed * min(remaining, length * 1.15) : .zero
      let goals = (left: centre - base + lead + strideBias, right: centre + base + lead + rightBias)
      let leftGap = simd_distance(left, goals.left), rightGap = simd_distance(right, goals.right)
      guard max(leftGap, rightGap) > (moving ? 0.085 : 0.04 + 0.075 * readiness) else {
        if !moving { lateralDirection = 0 }
        return
      }
      if direction != 0 && direction != lateralDirection { leftSwings = direction < 0 }
      else if !moving { leftSwings = leftGap > rightGap }
      lateralDirection = direction
      liftOff = leftSwings ? left : right
      touchdown = leftSwings ? goals.left : goals.right
      if approachRun > 0, remaining > 0.72, -velocity.z*facing > abs(velocity.x) {
        // Keep the intended depth of the step. Only narrow the sideways
        // part of the free shoe's landing. Preserve diagonal stroke bias.
        let lane = CourtPoint3D(-velocity.z,0,velocity.x)/speed
        // A diagonal cut needs room outside the supporting ankle.
        let direct = min(1,max(0,(0.48-abs(lane.z))/(0.48-0.27)))
        let inset = max(0,simd_dot(base,lane)-0.112)*direct
        touchdown += lane*((leftSwings ? 1 : -1)*inset*min(1,approachRun*1.7))
      }
      if lateral {
        // A closing foot must leave space under the body. It cannot pass the planted shoe.
        let plantedX = (leftSwings ? right.x : left.x) * facing
        let x = touchdown.x * facing
        touchdown.x = (leftSwings ? min(x, plantedX - 0.47) : max(x, plantedX + 0.47)) * facing
      }
      progress = 0; stepping = true; replanting = false
    }
    let reversing = lateral && lateralDirection != 0 && direction != lateralDirection
    if reversing && !replanting {
      // Brake an airborne shoe where it is. The new lead steps out after it lands.
      liftOff = leftSwings ? left : right
      touchdown = [liftOff.x,0,liftOff.z]
      replanting = true; progress = 0
    }
    progress = min(1, progress + (replanting ? dt / 0.065 : max(travel / length, dt * 4.7)))
    let u = progress * progress * (3 - 2 * progress)
    var shoe = liftOff + (touchdown - liftOff) * u
    if surface == .clay && lateral && speed > 2.6 && remaining < 1.7 && !replanting {
      // The planted outside shoe slides with the body during deceleration.
      let slide = (centre-last)*0.54
      if leftSwings { right += slide } else { left += slide }
    }
    if !replanting { shoe.y += (0.055 + min(speed, 6) * (lateral ? 0.010 : 0.025)) * sin(progress * .pi) }
    if leftSwings { left = shoe } else { right = shoe }
    // On a fast lateral shuffle the trailing toe pushes off before the
    // opening foot lands. Let it clear the surface rather than pulling the
    // pelvis down between shoes that are over a metre apart.
    if lateral && speed > 0.65 && !replanting {
      let dir = velocity/speed
      let openingShoe = leftSwings ? left : right
      func releaseToe(_ shoe: CourtPoint3D) -> CourtPoint3D {
        let trailing = simd_dot(centre-shoe,dir)-0.49
        // When the opening shoe arrives, collect the pushing foot before
        // the hips sink between two widely separated straight legs.
        let spread = simd_dot(openingShoe-shoe,dir)-0.98
        let excess = max(trailing,spread)
        guard excess > 0 else { return shoe }
        let push = min(excess,(speed+1.4)*dt)
        let lift = min(dt*1.6,max(0,min(0.09,excess*0.48)-shoe.y))
        return shoe+dir*push+[0,lift,0]
      }
      if leftSwings { right = releaseToe(right) } else { left = releaseToe(left) }
    }
    if progress >= 1 {
      if leftSwings { left = touchdown } else { right = touchdown }
      leftSwings.toggle(); stepping = false
    }
  }
}
