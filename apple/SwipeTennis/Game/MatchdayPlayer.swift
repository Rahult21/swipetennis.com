import Combine
import RealityKit
import SwiftUI

private struct Autograph {
  static let release: Float = 4.58
  let t: Float
  init(time: Double) { t = Float(time.truncatingRemainder(dividingBy:7.2)) }

  func ramp(_ a: Float, _ b: Float) -> Float {
    let u = max(0,min(1,(t-a)/(b-a)))
    return u*u*(3-2*u)
  }
  var signature: Float { ramp(0.85,2.8) }
  var contact: Float { ramp(0.28,0.82)*(1-ramp(2.83,3.28)) }

  // Bring the next unsigned ball in from outside the frame. Its path
  // ends at the cupped palm on the first frame of the next autograph.
  var incomingOffset: CourtPoint3D? {
    let dt = Float(LobbyMove.autograph.duration)-t
    guard dt <= 0.60 else { return nil }
    return [-1.38*dt,3.55*dt-4.905*dt*dt,-1.32*dt]
  }

  // A looping initial and a trailing stroke lie on the front of the felt.
  static func inkPoint(_ u: Float) -> CourtPoint3D {
    let x = -0.020 + u*0.041 + 0.003*sin(u*5 * .pi)
    let y = 0.006 + 0.007*sin(u*5 * .pi)*(1-u) + 0.004*u
    return [x,y,-sqrt(0.0337*0.0337-x*x-y*y)]
  }

  func pose(leftHanded: Bool, model: AthleteModel? = nil, homePosition: Bool = false) -> AthletePose {
    var pose = AthletePose()
    let load = ramp(3.35,4.08)*(1-ramp(4.08,4.59))
    let toss = ramp(4.08,4.67)*(1-ramp(4.90,5.84))
    let lift = ramp(0,0.72)*(1-ramp(3.22,4.05))
    let hips = CourtPoint3D(0.014*load,0.934-0.022*load,0)
    let chest = hips+CourtPoint3D(-0.008*load,0.496+0.003*cos(t*2 * .pi/7.2),-0.034)
    let ballHand = chest+CourtPoint3D(-0.155+0.100*lift,-0.46+0.26*lift+0.44*toss,-0.105-0.17*lift-0.33*toss)
    // Leave a clear path past the widest part of the shorts. The
    // fitted wrist sits behind the palm, so the marker also needs depth.
    let writingRest = chest+CourtPoint3D(0.334,-0.545,-0.139)
    let writingTarget = ballHand+CourtPoint3D(0.079,0.072,-0.031)+Self.inkPoint(signature)
    let writingHand = writingRest+(writingTarget-writingRest)*contact
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    let arm = LimbGeometry(upper:0.29,lower:0.28)
    for right in [false,true] {
      let sign: Float = right ? 1 : -1
      let hip = hips+CourtPoint3D(0.10*sign,0,0)
      let shoe = CourtPoint3D(0.155*sign,0.060,0.054*sign)
      let shoulder = chest+CourtPoint3D(0.175*sign,0,0.016*sign*toss)
      let hand = right ? writingHand : ballHand
      // Sara’s fitted sleeves pull the side seams outward when she
      // flares her elbows. Guide them down during the autograph, then
      // return to the original bend plane for the toss.
      var pole = CourtPoint3D(0.32*sign,-0.23,0.16)
      if model?.usesFittedStance == true {
        pole += (CourtPoint3D(0.075*sign,-0.42,0.10)-pole)*lift
      }
      pose[right ? .rightHip : .leftHip] = hip
      pose[right ? .rightShoe : .leftShoe] = shoe
      pose[right ? .rightKnee : .leftKnee] = leg.hinge(from:hip,to:shoe,guide:hip+[0.12*sign,-0.3,-0.6],fallback:[0,0,-1])
      pose[right ? .rightShoulder : .leftShoulder] = shoulder
      pose[right ? .rightElbow : .leftElbow] = arm.hinge(from:shoulder,to:hand,guide:shoulder+pole,fallback:pole)
      pose[right ? .grip : .leftHand] = hand
    }
    pose[.head] = chest+[0,0.19,-0.02]
    pose.fingerCurl = [0.67-0.51*toss,0.78]
    pose.supportGrip = contact
    let resting = (1-lift)*(1-toss)
    let sway = sin(t*2 * .pi/7.2)
    LobbyPose.relaxArm(&pose, weight:resting, sway:sway)
    pose[.leftElbow] += [-0.017,0,-0.008]*resting
    pose[.leftHand] += [-0.044,0,-0.028]*resting
    if model != nil {
      // Let the writing elbow drop as the pen leaves the ball, before
      // the wrist reaches the hip and straightens the arm.
      let settled = model?.usesFittedStance == true ? 1-contact : 1-ramp(0.18,0.82)+ramp(3.12,3.65)
      LobbyPose.relaxArm(&pose, right:true, weight:settled, sway:sway)
      pose[.rightElbow] += [0.017,0,-0.008]*settled
      pose[.grip] += [0.044,0,-0.028]*settled
    }
    pose[.strings] = pose[.grip]+[0.32,0.34,0.10]
    pose[.racketEdge] = pose[.strings]+[0.06,-0.075,0.092]
    pose.contactWeight = contact
    pose.smile = SIMD2(repeating:0.44+0.40*ramp(2.7,3.4)*(1-ramp(5.8,7.1)))
    pose.gaze = [0.08*sin(t*2 * .pi/7.2),-0.34*lift+0.09*toss]
    pose.blink = ramp(3.07,3.14)*(1-ramp(3.14,3.24))
    if let model {
      LobbyPose.stageStance(&pose, model:model, transfer:0.025*toss-0.049*load, move:.autograph, time:t, homePosition:homePosition)
      // Eyes arrive on the marker and ball just before the head follows.
      let watchMarker = ramp(0.12,0.65)*(1-ramp(2.90,3.46))
      let watchToss = ramp(4.15,4.57)*(1-ramp(5.08,5.70))
      pose.eyeTarget = [0.04-0.14*watchMarker-0.13*watchToss,-0.46*watchMarker+0.33*watchToss]
      pose.gaze = [0.035-0.09*lift-0.10*toss,-0.27*lift+0.22*toss]
      let smile = ramp(2.82,3.60)*(1-ramp(5.95,7.12))
      pose.smile = [0.24+0.37*smile,0.20+0.29*smile]
    }
    if model == .raul { pose.gaze = LobbyPose.raulGaze(.autograph, at:t) }
    if model?.usesFittedStance == true {
      let sign = ramp(0.17,0.78)*(1-ramp(2.77,3.38))
      let thankYou = ramp(2.90,3.74)*(1-ramp(5.76,7.08))
      pose.smile = [0.47-0.23*sign+0.44*thankYou,0.42-0.21*sign+0.38*thankYou]
      pose.gaze.y -= 0.058*sign
      pose.blink = max(pose.blink,LobbyPose.blink(t, at:5.85))
    }
    return leftHanded ? pose.reflectedForLeftHand(across:0) : pose
  }
}

extension LobbyMove {
  var stillTime: Double {
    switch self { case .autograph: 2.6; case .racketTaps: Double(RacketTapSequence.hits[2]); case .interview: 2.05 }
  }

  var accessibilityLabel: String {
    switch self {
    case .autograph: "Player signing a tennis ball"
    case .racketTaps: "Player tapping a tennis ball with a racket"
    case .interview: "Player giving a courtside interview"
    }
  }
}

private enum LobbyPose {
  static func standing(dip: Float = 0) -> AthletePose {
    var pose = Autograph(time: 0).pose(leftHanded: false)
    for joint in [BodyJoint.leftHip, .rightHip, .leftShoulder, .rightShoulder, .head] { pose[joint].y -= dip }
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    for (hip, knee, shoe) in [(BodyJoint.leftHip, BodyJoint.leftKnee, BodyJoint.leftShoe), (.rightHip,.rightKnee,.rightShoe)] {
      pose[knee] = leg.hinge(from:pose[hip], to:pose[shoe], guide:pose[hip]+[0,-0.25,-0.55], fallback:[0,0,-1])
    }
    pose.smile = [0.67,0.62]
    return pose
  }

  static func blink(_ t: Float, at peak: Float) -> Float {
    let u = min(1,max(0,1-abs(t-peak)/(t < peak ? 0.068 : 0.119)))
    return u*u*(3-2*u)
  }

  static func ease(_ t: Float, _ start: Float, _ end: Float) -> Float {
    let u = min(1,max(0,(t-start)/(end-start)))
    return u*u*(3-2*u)
  }

  static func portraitSmile(_ model: AthleteModel) -> (rest: SIMD2<Float>, peak: SIMD2<Float>)? {
    switch model {
    case .sylvie: ([0.53,0.43], [0.87,0.76])
    case .iconPlayer: ([0.46,0.57], [0.79,0.94])
    case .etta: ([0.49,0.47], [0.79,0.77])
    case .woman: ([0.58,0.55], [0.96,0.91])
    case .faye: ([0.59,0.47], [0.99,0.85])
    default: nil
    }
  }

  static func smileBeat(_ move: LobbyMove, time t: Float) -> Float {
    switch move {
    case .autograph:
      // Smile up after signing, then brighten again once the toss clears.
      let signing = ease(t,0.15,0.95)*(1-ease(t,2.65,3.60))
      let follow = ease(t,4.05,4.45)*(1-ease(t,5.05,5.90))
      return 0.68*(1-signing) - 0.29*follow + 0.31*ease(t,5.4,6.1)*(1-ease(t,6.60,7.14))
    case .racketTaps:
      let catchBall = ease(t,3.8,4.63)*(1-ease(t,4.97,5.57))
      return 0.30 + 0.68*catchBall
    case .interview:
      let pause = ease(t,2.52,3.12)*(1-ease(t,3.32,3.92))
      let finish = ease(t,4.04,4.78)*(1-ease(t,5.84,6.48))
      return 0.43 + 0.44*max(pause,finish)
    }
  }

  static func raulGaze(_ move: LobbyMove, at t: Float) -> SIMD2<Float> {
    func look(_ start: Float, _ arrive: Float, _ hold: Float, _ release: Float) -> Float {
      func soften(_ a: Float, _ b: Float) -> Float {
        let u = min(1,max(0,(t-a)/(b-a)))
        return u*u*u*(10+u*(-15+6*u))
      }
      return soften(start,arrive)*(1-soften(hold,release))
    }
    let phase = 2 * Float.pi * t / Float(move.duration)
    let drift = 0.020*sin(phase)
    switch move {
    case .autograph:
      let sign = look(0.03,1.16,2.78,4.03)
      let toss = look(3.74,4.82,5.03,6.50)
      return [0.025+drift-0.070*sign-0.040*toss,-0.022-0.14*sign+0.095*toss]
    case .racketTaps:
      let court = look(0.07,0.96,1.53,2.58)
      let rebound = look(1.58,2.64,3.63,4.60)
      let catchBall = look(3.79,4.65,4.94,5.56)
      return [0.036+drift+0.083*rebound-0.042*catchBall,-0.021-0.115*court+0.037*rebound-0.071*catchBall]
    case .interview:
      let turn = look(0.42,1.70,3.10,4.55)
      let nod = look(1.48,2.27,2.35,3.27)
      return [0.112+drift+0.055*turn,0.031-0.063*nod]
    }
  }

  // Keep the relaxed arm's direction-based fitting. The elbow leads the
  // thought, the hand opens last, then the forearm folds back to the side.
  private static func interviewGesture(_ pose: inout AthletePose, time t: Float) {
    let lead = ease(t,1.15,1.86)*(1-ease(t,2.07,2.76))
    let sweep = ease(t,1.29,1.99)*(1-ease(t,2.14,2.91))
    let open = ease(t,1.53,2.03)*(1-ease(t,2.28,2.95))
    let shoulder = pose[.leftShoulder]
    let upper = pose[.leftElbow]-shoulder
    let lower = pose[.leftHand]-pose[.leftElbow]
    let elbowDirection: CourtPoint3D = [-0.29,-1,-0.12]
    let palmDirection: CourtPoint3D = [0.14,0.04,-1]
    func arc(_ segment: CourtPoint3D, toward end: CourtPoint3D, by weight: Float) -> CourtPoint3D {
      let turn = simd_quatf(from:simd_normalize(segment),to:simd_normalize(end))
      return simd_slerp(simd_quatf(angle:0,axis:[1,0,0]),turn,weight).act(segment)
    }
    let reach: Float = 0.79
    pose[.leftElbow] = shoulder + arc(upper,toward:elbowDirection,by:reach*lead)
    pose[.leftHand] = pose[.leftElbow] + arc(lower,toward:palmDirection,by:reach*sweep)
    pose.fingerCurl.x -= 0.15*open
    // Let the wrist turn with the reach. The driver times each digit separately.
    pose.relaxedFreeArm -= 0.44*open
  }

  static func stageStance(_ pose: inout AthletePose, model: AthleteModel, transfer: Float = 0,
                          move: LobbyMove, time t: Float, homePosition: Bool = false) {
    let closeStance = model.isWoman
    let raul = model == .raul
    let fitted = model.usesFittedStance
    let phase = t * (2 * .pi / Float(move.duration))
    // A slightly quicker inhale leaves more time for the shoulders
    // to settle. The phase still closes at the end of the idle loop.
    let cycle = 2*phase-0.35
    let breath = sin(cycle+0.17*sin(cycle))
    // Balance the hips and chest independently over the planted shoes.
    var shift = -(pose[.leftHip].x+pose[.rightHip].x)*0.5
    var torsoShift = -(pose[.leftShoulder].x+pose[.rightShoulder].x)*0.5
    var depthShift: Float = 0
    if raul {
      // +Z is away from the camera. Both soles stay down, with a
      // small bias toward the rear right foot instead of the lead leg.
      shift = 0.015+0.10*transfer+0.005*sin(phase)
      torsoShift = 0.78*shift+0.003*sin(phase-0.45)
      depthShift = 0.023+0.004*cos(phase-0.28)
    }
    if move == .racketTaps && raul {
      // Load the outside foot before opening the hoop. Let the chest
      // follow the hips and unwind as the free hand comes up to catch.
      let load = ease(t,1.81,2.62)-ease(t,3.87,4.87)
      let turn = ease(t,1.98,2.75)-ease(t,4.02,4.96)
      let travel: Float = 0.021
      shift += travel*load
      torsoShift += travel*turn
      let twist = 0.013*turn + 0.004*sin(phase*2)
      pose[.rightShoulder].z += twist
      pose[.leftShoulder].z -= twist
      // Lead each stroke with a small shoulder dip, then follow the ball up.
      for (index,hit) in RacketTapSequence.hits.enumerated() {
        let down = index < 2
        let beat = t-hit+(down ? -0.04 : 0.14)
        let dip = ease(beat,-0.30,0)-ease(beat,0,0.35)
        pose[.rightShoulder].y -= 0.009*dip
        depthShift -= 0.008*dip
        pose.gaze.y -= (down ? 0.041 : 0.026)*dip
      }
    }
    if move == .interview && raul {
      // Transfer toward the front shoe before the ribs follow.
      let load = ease(t,0.89,1.71)*(1-ease(t,2.23,2.99))
      let follow = ease(t,1.05,1.89)*(1-ease(t,2.34,3.06))
      let travel: Float = -0.006
      shift += travel*load
      torsoShift += 0.68*travel*follow
      depthShift -= 0.003*load
      let turn = 0.005*follow
      pose[.leftShoulder].z -= turn
      pose[.rightShoulder].z += turn
    }
    let lift: Float = raul ? 0.014 : (move == .interview ? 0.023 : 0.013)
    let pelvis = CourtPoint3D(shift,lift,depthShift)
    let chest = CourtPoint3D(torsoShift,lift+0.003*breath,depthShift-0.010)
    for joint in [BodyJoint.leftHip,.rightHip] { pose[joint] += pelvis }
    for joint in [BodyJoint.leftShoulder,.rightShoulder,.head,.leftElbow,.rightElbow,
                  .grip,.leftHand,.strings,.racketEdge] { pose[joint] += chest }
    pose.recoveryBreath = (raul ? 0.15 : 0.27)+0.14*breath
    // Small refixations during pauses leave the authored toss, speech
    // and autograph eyelines intact.
    if move == .interview && pose.eyeTarget == nil {
      let settle = ease(t,0.32,0.49)-ease(t,1.67,1.83)
      pose.eyeTarget = pose.gaze + [0.039*settle,0.015*breath]
    }
    if raul {
      // The relaxed shoulder drops toward the weight-bearing leg.
      pose[.rightShoulder].y -= 0.32*shift
      pose[.leftShoulder].y += 0.32*shift
      pose[.rightHip].y += 0.20*shift
      pose[.leftHip].y -= 0.20*shift
    }
    if homePosition { RaulLobbyMotion.settle(&pose,move:move,time:t) }
    if (raul || model.usesTourPolish) && move == .interview { interviewGesture(&pose,time:t) }
    if homePosition { RaulLobbyMotion.align(&pose,move:move) }
    if fitted { SaraLobbyMotion.follow(&pose,move:move,time:t) }
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    let depth = (pose[.leftShoe].z + pose[.rightShoe].z) * 0.5
    let width: Float = Float(model.heightCM) * (closeStance ? 0.115/173 : 0.146/188)
    let stagger: Float = (homePosition || raul) ? 0.025 : 0
    for (hip,knee,shoe,sign) in [(BodyJoint.leftHip,BodyJoint.leftKnee,BodyJoint.leftShoe,Float(-1)),
                                (.rightHip,.rightKnee,.rightShoe,Float(1))] {
      pose[shoe].x = sign*width
      pose[shoe].z = depth+sign*stagger
      if closeStance { pose[hip].x -= 0.020*sign*Float(model.heightCM)/169 }
      var guide = pose[hip]+[(closeStance ? 0.012 : 0.066)*sign,-0.25,-0.55]
      if closeStance { guide.x = pose[shoe].x-0.012*sign*Float(model.heightCM)/169 }
      pose[knee] = leg.hinge(from:pose[hip],to:pose[shoe],guide:guide,fallback:[0,0,-1])
    }
    if closeStance {
      pose.soleHeading = [0.08,-0.08]
    } else {
      // Facing −Z, positive yaw opens the left shoe and negative opens
      // the right. Keep the soles planted as his weight shifts over them.
      pose.soleHeading = [0.13,-0.13]
    }
  }

  static func reach(_ pose: inout AthletePose, right: Bool, hand: CourtPoint3D, elbowPole: CourtPoint3D? = nil) {
    if !right { pose.relaxedFreeArm = 0 }
    let shoulder = pose[right ? .rightShoulder : .leftShoulder]
    let sign: Float = right ? 1 : -1
    let pole: CourtPoint3D = elbowPole ?? [0.31*sign,-0.34,0.11]
    let arm = LimbGeometry(upper:0.29,lower:0.28)
    pose[right ? .grip : .leftHand] = hand
    pose[right ? .rightElbow : .leftElbow] = arm.hinge(from:shoulder, to:hand, guide:shoulder+pole, fallback:pole)
  }

  static func relaxArm(_ pose: inout AthletePose, right: Bool = false, weight: Float, sway: Float) {
    let shoulder = pose[right ? .rightShoulder : .leftShoulder]
    let elbowJoint: BodyJoint = right ? .rightElbow : .leftElbow
    let palmJoint: BodyJoint = right ? .grip : .leftHand
    let side: Float = right ? 1 : -1
    // A small bend toward the front, with the palm alongside the thigh.
    // The skin rig retargets these directions to the selected player's reach.
    let elbow = shoulder + simd_normalize(CourtPoint3D(0.13*side,-1,0.05))*0.29
    let palm = elbow + simd_normalize(CourtPoint3D(0.06*side,-1,-0.19+0.034*sway))*0.28
    pose[elbowJoint] += (elbow-pose[elbowJoint])*weight
    pose[palmJoint] += (palm-pose[palmJoint])*weight
    if right {
      pose.relaxedRacketArm = weight
    } else {
      pose.relaxedFreeArm = weight
      pose.supportGrip *= 1-weight
    }
  }

  static func applauding(time: Float, cheer: Bool) -> AthletePose {
    let clap = 0.5 + 0.5*cos(time*(cheer ? 16 : 12))
    var pose = standing(dip: 0.014*(1-clap))
    let spread = 0.027 + 0.11*pow(1-clap,1.4)
    let y: Float = cheer ? 1.34 : 1.24
    reach(&pose,right:false,hand:[-spread,y,-0.29])
    reach(&pose,right:true,hand:[spread,y+0.005,-0.29])
    pose.fingerCurl = [0.19,0.19]
    pose.jawOpen = cheer ? max(0,0.19*sin(time*3.5)) : 0
    pose.gaze = cheer ? [-0.27,0.11] : [0,0.02]
    return pose
  }
}

private struct RacketTapSequence {
  // The hand feed rebounds into two downward taps, then three airborne lifts.
  static let hits: [Float] = [LobbyTapFeed.firstTap, 1.60, 2.72, 3.38, 4.04]
  private static let outsideBounce: Float = 1.94
  private static let catchTime: Float = 4.98
  let t: Float

  init(_ t: Float) { self.t = t }

  private func ramp(_ a: Float, _ b: Float) -> Float {
    let u = min(1,max(0,(t-a)/(b-a)))
    return u*u*(3-2*u)
  }

  func pose() -> AthletePose {
    // Take the hoop inside the rebound lane, then open it underneath the
    // ball once it has risen past the rim.
    let clear = ramp(1.65,2.01)*(1-ramp(2.29,2.58))
    let outside = ramp(2.30,2.59)*(1-ramp(4.19,4.62))
    let lift = ramp(2.29,2.61)
    // The downstroke passes through contact and follows through while the
    // feet, hips and shoulders stay planted.
    let downstroke = Self.hits.prefix(2).reduce(Float.zero) { height, hit in
      height + 0.145*(ramp(hit-0.35,hit-0.15)-ramp(hit-0.15,hit+0.12))
        - 0.085*(ramp(hit-0.15,hit+0.12)-ramp(hit+0.12,hit+0.34))
    }
    let upstroke = Self.hits.dropFirst(2).reduce(Float.zero) { height, hit in
      height + 0.055*(ramp(hit-0.20,hit+0.05)-ramp(hit+0.05,hit+0.30))
    }
    var pose = LobbyPose.standing()
    let hand: CourtPoint3D = [0.27+0.125*outside-0.06*clear,
                              1.02+0.034*lift+0.68*downstroke+0.62*upstroke,-0.20+0.018*clear]
    LobbyPose.reach(&pose,right:true,hand:hand)
    // Lift briefly, then push down and across. Release mid-stroke so
    // the open hand follows through and clears the falling ball.
    let feed = ramp(0.09,LobbyTapFeed.release)*(1-ramp(LobbyTapFeed.release,0.61))
    let holdY = 1.12+0.15*ramp(0,0.16)-0.29*ramp(0.16,0.35)+0.13*ramp(4.29,Self.catchTime)
    LobbyPose.reach(&pose,right:false,hand:[-0.08+0.075*feed,holdY,-0.34-0.035*feed])
    pose.supportGrip = 0
    LobbyPose.relaxArm(&pose, weight:ramp(0.30,0.91)*(1-ramp(3.94,4.65)), sway:sin(t*2))
    pose[.strings] = hand+[0.06+0.10*outside-0.167*clear,-0.13+0.095*lift+0.47*downstroke+0.38*upstroke,-0.475]
    pose[.racketEdge] = pose[.strings]+[0.14,0.006-0.061*clear,0.015]
    pose.fingerCurl = [0.29+0.15*ramp(4.52,Self.catchTime),0.80]
    let rising = ramp(Self.outsideBounce,2.33)*(1-ramp(2.44,2.71))
    pose.gaze = [0.12+0.17*rising,-0.26+0.24*lift+0.31*rising]
    pose.blink = max(0,1-abs(t-3.01)*14)
    return pose
  }

  func ball(contacts: [CourtPoint3D], release: CourtPoint3D, held: CourtPoint3D) -> CourtPoint3D {
    let hits = Self.hits
    if t < LobbyTapFeed.release { return held }
    if t < hits[0] {
      return LobbyTapFeed.position(at:t,from:release,to:contacts[0])
    }
    let index = hits.lastIndex(where: { $0 <= t }) ?? 0
    let next = index+1
    let end = next < hits.count ? hits[next] : Self.catchTime
    let u = min(1,(t-hits[index])/(end-hits[index]))
    let from = contacts[index]
    let to = next < contacts.count ? contacts[next] : held
    var ball = from+(to-from)*u
    if index == 1 {
      // Keep the outbound direction through the ground bounce. The longer,
      // higher rebound rises outside the hoop and falls onto the top strings.
      let radius: Float = 0.0335
      if t < Self.outsideBounce {
        let fall = (t-hits[index])/(Self.outsideBounce-hits[index])
        ball.y = from.y+(radius-from.y)*fall*(0.86+0.14*fall)
      } else {
        let rise = (t-Self.outsideBounce)/(end-Self.outsideBounce)
        let apex = max(from.y,to.y)+0.37
        let start = sqrt(apex-radius)
        let remaining = start-(start+sqrt(apex-to.y))*rise
        ball.y = apex-remaining*remaining
      }
    } else if index == 0 {
      // The bounce reaches the court between two fixed string contacts.
      let radius: Float = 0.0335
      let distance = u < 0.5 ? u : 1-u
      let height = u < 0.5 ? from.y : to.y
      ball.y = radius+(height-radius)*(1-4*distance*distance)
    } else {
      let peak: Float = index == 3 ? 0.33 : 0.43
      ball.y += 4*peak*u*(1-u)
    }
    return ball
  }
}

@MainActor func lightPortrait(_ anchor: AnchorEntity, softDaylight: Bool = false, shadowFill: Float = 0) {
  let sun = DirectionalLight()
  sun.light.intensity = softDaylight ? 2820 : 2080
  sun.light.color = softDaylight ? .init(red:1,green:0.985,blue:0.96,alpha:1) : .white
  let keyPosition: CourtPoint3D = softDaylight ? [0,1,0]+ReplayAthlete.portraitKey : [3,5,-4]
  sun.look(at:[0,1,0],from:keyPosition,relativeTo:nil)
  anchor.addChild(sun)
  let fill = DirectionalLight()
  fill.light.intensity = softDaylight ? 370+shadowFill : 770
  if softDaylight { fill.light.color = .init(red:0.84,green:0.92,blue:1,alpha:1) }
  fill.look(at:[0,1,0],from:softDaylight ? [3,2.5,-2] : [-3,2,-2],relativeTo:nil)
  anchor.addChild(fill)
  let rim = DirectionalLight()
  rim.light.intensity = softDaylight ? 910 : 610
  rim.light.color = UIColor(red:0.86, green:0.92, blue:1, alpha:1)
  rim.look(at:[0,1.3,0],from:[-2,4,3],relativeTo:nil)
  anchor.addChild(rim)
}

@MainActor func lightLobbyPlayer(_ anchor: AnchorEntity, kit: AthleteKit) {
  lightPortrait(anchor,softDaylight:true,shadowFill:kit.model.avatar.shadowFill(kit.skinTone))
}

extension RaulLocker {
  static func pose(at seconds: Double?) -> AthletePose {
    let t = Float((seconds ?? 0).truncatingRemainder(dividingBy:period))
    let phase = t*(2 * .pi / Float(period))
    var pose = stance(phase:phase)
    LobbyPose.relaxArm(&pose,weight:1,sway:sin(phase))
    LobbyPose.relaxArm(&pose,right:true,weight:1,sway:sin(phase-0.3))
    pose[.leftHand] += [-0.034,0,-0.024]
    pose[.grip] += [0.048,0.012,-0.060]
    pose.fingerCurl = [0.21,0.84]
    let shaft = simd_normalize(CourtPoint3D(0.28,-0.88,-0.39+0.025*sin(phase)))
    let edge = simd_normalize(simd_cross(shaft,[0,0,1]))
    pose[.strings] = pose[.grip]+shaft*0.49
    pose[.racketEdge] = pose[.strings]+edge*0.14
    expression(&pose,time:t)
    pose.applyBreeze(at:seconds ?? 0,position:.zero,side:0,venue:.mesa,reduceMotion:seconds == nil)
    for joint in BodyJoint.allCases { pose[joint] += mark }
    return pose
  }
}

struct MatchdayPlayer: UIViewRepresentable {
  let model: AthleteModel
  let move: LobbyMove
  let reduceMotion: Bool
  var homeLobby = false
  var heightScale: Float = 1
  var presented: (() -> Void)? = nil

  func makeUIView(context: Context) -> Stage {
    let stage = Stage(model:model,move:move,homeLobby:homeLobby)
    stage.presented = presented
    return stage
  }
  func updateUIView(_ view: Stage, context: Context) {
    view.stageScale = heightScale
    view.animate(!reduceMotion)
  }
  static func dismantleUIView(_ view: Stage, coordinator: ()) {
    view.stopAnimating()
    view.cancelReveal()
    view.scene.anchors.removeAll()
  }

  @MainActor final class Stage: ARView {
    let model: AthleteModel
    private let player: ReplayAthlete
    private var updates: Cancellable?
    private var reveal: Cancellable?
    private var warmupFrames = 0
    var presented: (() -> Void)?
    private let ball = ModelEntity(mesh:.generateSphere(radius:0.0335),materials:[CourtReplayView.tennisBallFelt()])
    private let marker = Entity()
    private let microphone = Entity()
    private let move: LobbyMove
    private var tapContacts: [CourtPoint3D] = []
    private var tapRelease = CourtPoint3D.zero
    private var moveTime = 0.0
    private var ink: [ModelEntity] = []
    private var releasePosition: CourtPoint3D?
    private var elapsed = 0.0
    private var lastPose = 0.0
    #if targetEnvironment(simulator)
    private let reviewFace = ProcessInfo.processInfo.environment["SWIPETENNIS_TEST_FACE"]
    #endif
    private var jaw: Float = 0
    private var rounding: Float = 0
    private var speech: Float = 0
    private let stockPortrait: Bool
    private let homeLobby: Bool
    private let raulMotion: Bool
    var stageScale: Float = 1 {
      didSet { if stageScale != oldValue { setNeedsLayout() } }
    }

    private func express(_ pose: inout AthletePose, time: Float, moving: Bool) {
      let portrait = LobbyPose.portraitSmile(model)
      let warmth = portrait?.peak ?? SIMD2<Float>(0.78,0.71)
      if let portrait {
        let amplitude = LobbyPose.smileBeat(move,time:time)
        let rest = portrait.rest * (move == .racketTaps ? 0.48 : 0.68)
        pose.smile = rest + (portrait.peak-rest)*amplitude
      }
      #if targetEnvironment(simulator)
      if let reviewFace, reviewTime != nil {
        let face = LobbyExpression.sample(elapsed:0,power:nil,afterLine:reviewFace == "blink" ? 0.19 : 0.88)
        pose.jawOpen = 0
        pose.lipRound = 0
        pose.blink = face.blink
        pose.smile += (warmth-pose.smile)*face.smile
        return
      }
      #endif
      let face = Immersion.shared.lobbyExpression(for:model,elapsed:elapsed)
      let dt = Float(min(0.1,elapsed-lastPose))
      // Use the playback clock for every rig, even through a body loop.
      jaw += (face.jaw-jaw)*(1-exp(-dt*(face.jaw > jaw ? 58 : 90)))
      rounding += (face.round-rounding)*(1-exp(-dt*56))
      let speaking: Float = face.speaking ? 1 : 0
      speech += (speaking-speech)*(1-exp(-dt*(face.speaking ? 24 : 11)))
      pose.jawOpen = jaw
      pose.lipRound = rounding
      pose.portraitSpeech = speech
      let relaxed = (portrait?.rest ?? SIMD2<Float>(0.45,0.41))*0.32
      pose.smile += (relaxed-pose.smile)*speech
      if moving {
        if raulMotion {
          // Preserve the authored blinks. A second independent blink clock
          // could close his eyes just as he caught the ball.
          if move == .autograph { pose.blink = max(pose.blink,LobbyPose.blink(time,at:5.97)) }
          if move == .interview { pose.blink = max(pose.blink,LobbyPose.blink(time,at:5.68)) }
        } else {
          pose.blink = model == .raul || model.usesTourPolish ? max(pose.blink,face.blink) : face.blink
        }
        pose.smile += (warmth-pose.smile)*face.smile
        if stockPortrait && move == .interview {
          TourPortrait.interview(&pose,athlete:model,time:time,afterLineSmile:face.smile)
        }
      }
      if raulMotion {
        RaulLobbyMotion.look(&pose,move:move,time:time,elapsed:moving ? Float(elapsed) : 0)
      }
    }
    private let reviewTime: Double?
    private let camera = PerspectiveCamera()

    init(model: AthleteModel, move: LobbyMove, homeLobby: Bool, reviewKit: AthleteKit? = nil) {
      self.model = model
      self.move = move
      #if targetEnvironment(simulator)
      let launchEnvironment = ProcessInfo.processInfo.environment
      let review = launchEnvironment["SWIPETENNIS_TEST_LOBBY_TIME"]
        ?? (move == .autograph ? launchEnvironment["SWIPETENNIS_TEST_AUTOGRAPH_TIME"] : nil)
      reviewTime = review.flatMap(Double.init).flatMap { (0..<move.duration).contains($0) ? $0 : nil }
      #else
      reviewTime = nil
      #endif
      let kit = reviewKit ?? AthleteKit.current(side:0,localSide:0,modelOverride:model)
      stockPortrait = kit.customFace == nil
      self.homeLobby = homeLobby
      raulMotion = homeLobby && kit.isStockRaul
      let refined = model.usesRefinedCourtModel || model.usesTourPolish
      let stamp = CourtReplayView.shadowStamp(opacity:refined ? 0.34 : 0.46)
      let contact = refined ? CourtReplayView.shadowStamp(opacity:0.64) : nil
      player = ReplayAthlete(side:0,sphere:.generateSphere(radius:1),shadow:stamp,kitOverride:kit,footShadow:contact,portrait:true,projectShadow:true,
                             raulShowcase:raulMotion,homeLobby:homeLobby,lobbyMove:move)
      super.init(frame:.zero,cameraMode:.nonAR,automaticallyConfigureSession:false)
      isUserInteractionEnabled = false
      isOpaque = false
      backgroundColor = .clear
      environment.background = .color(.clear)
      renderOptions.formUnion([.disableGroundingShadows,.disableMotionBlur,.disableDepthOfField])
      let anchor = AnchorEntity(world:.zero)
      scene.addAnchor(anchor)
      anchor.addChild(camera)
      anchor.addChild(player.root)
      player.setRacketVisible(false)
      anchor.addChild(ball)
      anchor.addChild(marker)
      let graphite = SimpleMaterial(color:.darkGray,roughness:0.6,isMetallic:false)
      let barrel = ModelEntity(mesh:.generateBox(size:[0.011,0.109,0.011],cornerRadius:0.005),materials:[graphite])
      let tip = ModelEntity(mesh:.generateSphere(radius:0.004),materials:[SimpleMaterial(color:.black,roughness:1,isMetallic:false)])
      barrel.position.y = 0.0665
      tip.position.y = 0.006
      tip.scale = [1,1.5,1]
      marker.addChild(barrel)
      marker.addChild(tip)
      for i in 0..<32 {
        let a = Autograph.inkPoint(Float(i)/32), b = Autograph.inkPoint(Float(i+1)/32)
        let stroke = ModelEntity(mesh:.generateBox(size:[0.0013,simd_distance(a,b)+0.0003,0.0013],cornerRadius:0.0005),materials:[graphite])
        stroke.position = (a+b)*0.5
        stroke.orientation = simd_quatf(from:[0,1,0],to:simd_normalize(b-a))
        ball.addChild(stroke)
        ink.append(stroke)
      }
      // Extend the foot below Sara’s pinky without lowering the grille.
      let extra: Float = model.usesFittedStance ? SaraAthleticFit.Microphone.extensionBelowGrip : 0
      let diameter: Float = model.usesFittedStance ? 2*SaraAthleticFit.Microphone.radius : 0.029
      let handle = ModelEntity(mesh:.generateBox(size:[diameter,0.214+extra,diameter], cornerRadius:0.014),materials:[graphite])
      handle.position.y = 0.046-extra*0.5
      let grille = ModelEntity(mesh:.generateSphere(radius:0.032),materials:[SimpleMaterial(color:.gray,roughness:0.93,isMetallic:true)])
      grille.position.y = 0.173
      grille.scale = [1,1.15,1]
      microphone.addChild(handle)
      microphone.addChild(grille)
      let metal = SimpleMaterial(color:UIColor(white:0.82,alpha:1),roughness:0.32,isMetallic:true)
      for (y,radius,height): (Float,Float,Float) in [(0.173,0.0327,0.003),(0.132,0.018,0.009),(-0.057-extra,0.015,0.008)] {
        let band = ModelEntity(mesh:.generateSphere(radius:radius),materials:[metal])
        band.scale.y = height/(2*radius)
        band.position.y = y
        microphone.addChild(band)
      }
      anchor.addChild(microphone)
      lightLobbyPlayer(anchor,kit:kit)
      camera.camera.fieldOfViewInDegrees = !homeLobby && model.isWoman ? 32.2 : PlayerCamera.lobbyFieldOfView
      if #available(iOS 18, *) { camera.camera.fieldOfViewOrientation = .vertical }
      if move == .racketTaps {
        // Sample the exact release even when a frame skips over it or a
        // preview seeks directly into the bounce.
        let release = LobbyTapFeed.release
        let pose = draw(RacketTapSequence(release).pose(),time:0,clip:release,moving:false)
        tapRelease = heldTapBall(pose,at:release)
        tapContacts = RacketTapSequence.hits.enumerated().map { index, hit in
          draw(RacketTapSequence(hit).pose(), time: 0, clip:hit, moving: false)
          return player.stringContact(above:index >= 2)
        }
      }
      // Show the opening frame before the first scene update. Reduced
      // motion keeps the original posed still.
      drawPose(at:0,moving:raulMotion && !UIAccessibility.isReduceMotionEnabled)
      // On a cold launch the custom skin and cloth pipelines can finish
      // after the basic equipment materials. Reveal the portrait as one unit.
      layer.opacity = 0.001
      reveal = scene.subscribe(to:SceneEvents.Update.self) { [weak self] _ in
        guard let self, window != nil, !bounds.isEmpty else { return }
        warmupFrames += 1
        guard warmupFrames >= 6 else { return }
        cancelReveal()
        layer.opacity = 1
        if !UIAccessibility.isReduceMotionEnabled {
          let fade = CABasicAnimation(keyPath:"opacity")
          fade.fromValue = 0
          fade.toValue = 1
          fade.duration = 0.20
          layer.add(fade,forKey:"portrait")
        }
        presented?()
        presented = nil
      }
    }

    func cancelReveal() {
      reveal?.cancel()
      reveal = nil
    }

    @available(*, unavailable) required init(frame: CGRect) { fatalError() }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
      super.layoutSubviews()
      guard !bounds.isEmpty else { return }
      #if targetEnvironment(simulator)
      if ProcessInfo.processInfo.environment["SWIPETENNIS_TEST_ROSTER_PORTRAIT"] == "1" {
        let face = player.eyeCenter ?? CourtPoint3D(0,Float(model.heightCM)*0.0093,0)
        let target = face + CourtPoint3D(0,-0.025,0)
        camera.look(at:target,from:target+[0.025,0.025,-0.86],relativeTo:nil)
        return
      }
      #endif
      if homeLobby {
        let view = RaulLobbyMotion.camera(aspect:Float(bounds.width/bounds.height),move:move,
                                          heightScale:stageScale,leftHanded:model.leftHanded)
        camera.camera.fieldOfViewInDegrees = view.verticalFOV
        camera.look(at:view.target,from:view.eye,relativeTo:nil)
        return
      }
      let leftTap = move == .racketTaps && model.leftHanded
      let target = CourtPoint3D(leftTap ? -0.095 : 0,0.92,0)
      let aspect = Float(bounds.width/bounds.height)
      let distance = max(PlayerCamera.lobbyDistance,1.80/max(0.1,aspect))
      // Mirror the viewing angle with the tap so the outside rim stays in frame.
      let yaw: Float = leftTap ? -0.10 : 0.10
      camera.look(at:target,from:target+[sin(yaw)*distance,0.30,-cos(yaw)*distance],relativeTo:nil)
    }

    private var bodyMoving = false

    func stopAnimating() {
      updates?.cancel()
      updates = nil
    }

    func animate(_ moving: Bool) {
      guard reviewTime == nil else { return }
      if moving != bodyMoving {
        bodyMoving = moving
        if !moving { drawPose(at:elapsed,moving:false) }
      }
      guard updates == nil else { return }
      updates = scene.subscribe(to:SceneEvents.Update.self) { [weak self] event in
        guard let self else { return }
        // Reduce Motion keeps the body still. Only articulate the voice.
        if !bodyMoving && speech < 0.001 && !Immersion.shared.isSpeaking(inLobby:model) { return }
        // Avoid skipping a large part of a hand gesture after a slow
        // frame or an app resume. Props and body use the same clock.
        let step = min(event.deltaTime,raulMotion || model.usesFittedStance ? 1.0/30 : 0.10)
        elapsed += step
        if bodyMoving {
          moveTime += step
          let loop = move.duration + (raulMotion && move == .racketTaps ? RaulLobbyMotion.pause : 0)
          if moveTime >= loop {
            moveTime -= loop
            releasePosition = nil
          }
        }
        if elapsed-lastPose >= 1.0/60 - 0.0005 {
          drawPose(at:elapsed,moving:bodyMoving)
          lastPose = elapsed
        }
      }
    }

    private func heldTapBall(_ pose: AthletePose, at t: Float) -> CourtPoint3D {
      let held = player.cuppedBall ?? (player.palm(right:model.leftHanded,pose:pose)+[0,0.04,-0.021])
      guard t <= LobbyTapFeed.release else { return held }
      // Roll off the edge of the opening palm before dropping past the fingers.
      let roll = max(0,1+(t-LobbyTapFeed.release)/0.10)
      let edge = CourtPoint3D(model.leftHanded ? -0.049 : 0.049,-0.009,-0.017)
      return held + edge*(roll*roll)
    }

    #if DEBUG
    var hasFittedPlayer: Bool { player.usesAnatomicalMesh }
    func reviewPose(at time: Double) {
      stopAnimating()
      moveTime = time
      elapsed = time
      drawPose(at:time,moving:true)
    }
    #endif

    private func drawPose(at time: Double, moving: Bool) {
      let resting = raulMotion && move == .racketTaps && reviewTime == nil && (!moving || moveTime >= move.duration)
      let clipTime = resting ? 0 : reviewTime ?? (moving ? moveTime : move.stillTime)
      if move == .autograph {
        drawAutograph(time:clipTime,moving:moving)
        return
      }

      marker.isEnabled = false
      microphone.isEnabled = move == .interview
      for segment in ink { segment.isEnabled = false }
      player.setRacketVisible(move == .racketTaps)
      let t = Float(clipTime)
      if move == .racketTaps {
        let taps = RacketTapSequence(t)
        var sequence = taps.pose()
        // Return the wrist to its starting angle only after the catch.
        let reset = LobbyPose.ease(t,4.99,5.57)
        if reset > 0 { sequence = sequence.blended(to:RacketTapSequence(0).pose(),by:reset) }
        if model != .raul {
          let look = sequence.gaze
          sequence.eyeTarget = [look.x+0.16,look.y-0.24]
          sequence.smile = [0.24,0.20] + SIMD2<Float>(0.14,0.11)*max(0,cos(t*2 * .pi/5.6))
          sequence.blink = LobbyPose.blink(t,at:5.12)
        } else {
          // Track the outside bounce, then glance back to the catching
          // hand. Wait until the ball has settled before blinking.
          let outside = LobbyPose.ease(t,1.66,1.94)-LobbyPose.ease(t,2.35,2.70)
          let catchBall = LobbyPose.ease(t,4.03,4.62)-LobbyPose.ease(t,4.97,5.40)
          sequence.eyeTarget = sequence.gaze + [0.13*catchBall-0.14*outside,0]
          sequence.gaze = LobbyPose.raulGaze(move, at:t)
          sequence.smile = [0.36,0.31] + SIMD2<Float>(0.31,0.28)*catchBall
          sequence.blink = LobbyPose.blink(t,at:5.12)
        }
        let rest = resting ? (moving ? RaulLobbyMotion.restWeight(moveTime-move.duration) : 1) : 0
        let pose = draw(sequence, time: time, clip:t, moving: moving, rest:rest)
        ball.isEnabled = true
        ball.position = taps.ball(contacts:tapContacts,release:tapRelease,held:heldTapBall(pose,at:t))
        ball.orientation = .init(angle: t*8, axis:[1,0,0])
      } else {
        ball.isEnabled = false
        let raise = min(1, t/0.60) * min(1,max(0,(6.32-t)/0.73))
        let lift = model.usesFittedStance ? SaraLobbyMotion.microphone(t) : raise*raise*(3-2*raise)
        var pose = LobbyPose.standing(dip:0.01)
        var hand: CourtPoint3D = [0.20-0.08*lift,1.00+0.24*lift,-0.19-0.15*lift]
        if model.usesFittedStance { hand += CourtPoint3D(0.012,-0.045,-0.046)*(1-lift) }
        let mouth: CourtPoint3D = [0,-0.074,-0.073]
        let axis = simd_normalize(pose[.head]+mouth-hand)
        // Keep Sara’s elbow below the shoulder so the fitted sleeve
        // folds at the underarm while the forearm lifts the microphone.
        let pole: CourtPoint3D? = model.usesFittedStance ? [0.09,-0.42,0.10] : nil
        LobbyPose.reach(&pose,right:true,hand:hand,elbowPole:pole)
        // Face the gripping hand along the handle of the visible prop.
        pose[.strings] = hand+axis*0.49
        pose[.racketEdge] = pose[.strings]+[0.14,0,0]
        pose.fingerCurl = [0.23,0.96]
        LobbyPose.relaxArm(&pose, weight:1, sway:sin(t*1.8))
        let phase = t * (2 * .pi / Float(move.duration))
        let answer = max(0,-cos(phase))
        if model != .raul {
          let nod = max(0,cos(phase*3-1.42))
          let fitted = model.usesFittedStance
          pose.gaze = [0.14+(fitted ? 0.085 : 0.055)*sin(phase),0.039-0.092*nod*nod]
          // Keep eye contact through the nod and reacquire the interviewer
          // before the head has finished rising.
          pose.eyeTarget = [0.17+(fitted ? 0.11 : 0.05)*sin(phase+0.26),0.024-0.042*nod]
          pose.blink = max(LobbyPose.blink(t,at:0.52),LobbyPose.blink(t,at:3.1))
          pose.smile = fitted ? [0.81-0.44*answer,0.71-0.41*answer] : [0.65-0.26*answer,0.59-0.24*answer]
          LobbyPose.relaxArm(&pose, weight:1, sway:sin(phase*2))
        } else {
          // His eyes settle on the interviewer just ahead of a single nod.
          let focus = LobbyPose.ease(t,0.77,1.14)*(1-LobbyPose.ease(t,2.61,3.02))
          pose.gaze = LobbyPose.raulGaze(move, at:t)
          pose.eyeTarget = [0.16+0.052*focus,0.037]
          pose.blink = max(LobbyPose.blink(t,at:0.52),LobbyPose.blink(t,at:3.10))
          pose.smile = [0.58-0.29*answer,0.51-0.25*answer]
          LobbyPose.relaxArm(&pose,weight:1,sway:sin(t*4 * .pi / Float(move.duration)))
        }
        let posed = draw(pose,time:time,clip:t,moving:moving)
        let palm = player.palm(right:!model.leftHanded,pose:posed)
        microphone.position = palm
        let handleAxis = simd_normalize(posed[.strings]-palm)
        microphone.orientation = simd_quatf(from:[0,1,0],to:handleAxis)
      }
    }

    @discardableResult private func draw(_ original: AthletePose, time: Double, clip: Float, moving: Bool, rest: Float = 0) -> AthletePose {
      var pose = original
      // Both the five cached ball contacts and the displayed pose pass here.
      // Read the lane before weight transfer or handedness changes the grip.
      if move == .racketTaps {
        pose.lobbyTap = LobbyTapArm(grip:pose[.grip])
        // Present the hoop outside the wrist so the shaft crosses the
        // knuckles. Rotate the rim with it to preserve the bounce normal.
        let open = simd_quatf(angle:-0.65,axis:[0,1,0])
        let grip = pose[.grip]
        pose[.strings] = grip+open.act(pose[.strings]-grip)
        pose[.racketEdge] = grip+open.act(pose[.racketEdge]-grip)
      }
      LobbyPose.stageStance(&pose,model:model,move:move,time:clip,homePosition:homeLobby)
      if model.leftHanded { pose = pose.reflectedForLeftHand(across:0) }
      pose.applyBreeze(at:time,position:.zero,side:0,venue:.mesa,reduceMotion:!moving)
      if model.usesFittedStance && !moving { pose.sampleTime = nil }
      let interviewTime = move == .interview && (model.usesFittedStance || model == .raul) ? clip : nil
      express(&pose,time:clip,moving:moving)
      if rest > 0 {
        RaulLobbyMotion.lowerRacket(&pose,by:rest)
        let phase = Float(moveTime-move.duration)
        if moving {
          pose.recoveryBreath += 0.11*rest*sin(phase*2.25)
          pose.blink = max(pose.blink,rest*LobbyPose.blink(phase,at:2.37))
        }
      }
      let cup: Float = move == .racketTaps
        ? 1-LobbyPose.ease(clip,LobbyTapFeed.release-0.08,LobbyTapFeed.release+0.03)+LobbyPose.ease(clip,4.92,5.05) : 0
      let up: Float = move == .racketTaps
        ? 1-LobbyPose.ease(clip,LobbyTapFeed.release,0.40)+LobbyPose.ease(clip,4.48,4.80) : 0
      player.draw(pose,plantedPortrait:true,interviewTime:interviewTime,ballHold:cup,palmUp:up,lobbyTime:clip)
      return pose
    }

    private func drawAutograph(time: Double, moving: Bool) {
      marker.isEnabled = true
      microphone.isEnabled = false
      player.setRacketVisible(false)
      let beat = Autograph(time: time)
      var pose = beat.pose(leftHanded:model.leftHanded,model:model,homePosition:homeLobby)
      pose.applyBreeze(at:time,position:.zero,side:0,venue:.mesa,reduceMotion:!moving)
      if model.usesFittedStance && !moving { pose.sampleTime = nil }
      express(&pose,time:beat.t,moving:moving)
      let cup = raulMotion
        ? RaulLobbyAction(move:.autograph,time:beat.t).autographCup(release:Autograph.release)
        : 1-LobbyPose.ease(beat.t,Autograph.release-0.11,Autograph.release)
      let inkOffset = Autograph.inkPoint(beat.signature)
      let target = RaulLobbyHands.Marker.Target(offset:inkOffset+[0,0.005*cup,0],contact:beat.contact)
      player.draw(pose,plantedPortrait:true,ballHold:0.68*cup,palmUp:cup,lobbyTime:beat.t,
                  writing:raulMotion ? target : nil)
      let writing = player.palm(right:!model.leftHanded,pose:pose)
      let holding = player.palm(right:model.leftHanded,pose:pose)
      let held = player.cuppedBall.map { $0 + CourtPoint3D(0,0.005*cup,0) } ?? (holding + CourtPoint3D(0,0.026,-0.019))
      let incoming = raulMotion ? beat.incomingOffset : nil
      if let incoming {
        ball.position = held+incoming
        ball.orientation = .init(angle:incoming.y*4,axis:[1,0,0])
      } else if beat.t < Autograph.release {
        releasePosition = nil
        ball.position = held
        ball.orientation = .init(angle:0,axis:[0,1,0])
      } else {
        let dt = beat.t - Autograph.release
        let origin = releasePosition ?? held
        releasePosition = origin
        let side: Float = model.leftHanded ? -1 : 1
        ball.position = origin + CourtPoint3D(0.52*side*dt,3.4*dt-4.905*dt*dt,-3.9*dt)
        ball.orientation = .init(angle:dt*6,axis:[1,0,0])
      }
      ball.isEnabled = incoming != nil || beat.t < Autograph.release+1.0
      for (i,segment) in ink.enumerated() { segment.isEnabled = incoming == nil && Float(i+1)/32 <= beat.signature }
      if let placement = player.markerPlacement {
        marker.position = placement.tip
        marker.orientation = simd_quatf(from:[0,1,0],to:placement.shaft)
        return
      }
      let onBall = held + inkOffset
      let parked = writing + CourtPoint3D(model.leftHanded ? 0.055 : -0.055,-0.032,-0.015)
      // A fixed-length pen follows the fingers on the way in and out.
      // Touch the felt only once it is within reach of the barrel.
      let contact = raulMotion ? beat.contact*(1-LobbyPose.ease(simd_distance(writing,onBall),0.101,0.135)) : beat.contact
      let tip = parked+(onBall-parked)*contact
      marker.position = tip
      let direction = writing-tip
      if simd_length_squared(direction)>0.00001 {
        marker.orientation = simd_quatf(from:[0,1,0],to:simd_normalize(direction))
      }
    }
  }
}

struct CupPodiumView: View {
  let names: [String]
  let models: [AthleteModel]
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase

  var body: some View {
    VStack(spacing: 6) {
      PodiumCourt(models: models, moving: phase == .active && !reduceMotion)
        .frame(height: 210)
        .accessibilityHidden(true)
      HStack(alignment: .top, spacing: 5) {
        ForEach(PodiumCourt.order, id: \.self) { rank in
          VStack(spacing: 4) {
            Text(["1st", "2nd", "3rd", "4th"][rank]).font(.caption.bold())
              .foregroundStyle(rank == 0 ? TennisTheme.accent : .secondary)
            Text(names[rank]).font(.caption.weight(.semibold))
              .multilineTextAlignment(.center).lineLimit(3)
            if rank == 3 {
              Image(systemName:"hands.clap.fill").font(.caption)
                .accessibilityLabel("Applauding the medalists")
            }
          }.frame(maxWidth: .infinity)
        }
      }
    }.padding(.bottom, 10)
  }
}

private struct PodiumCourt: UIViewRepresentable {
  static let order = [1, 0, 2, 3]
  let models: [AthleteModel]
  let moving: Bool

  func makeUIView(context: Context) -> Stage { Stage(models: models) }
  func updateUIView(_ view: Stage, context: Context) { view.animate(moving) }
  static func dismantleUIView(_ view: Stage, coordinator: ()) {
    view.animate(false)
    view.scene.anchors.removeAll()
  }

  @MainActor final class Stage: ARView {
    private let players: [ReplayAthlete]
    private let camera = PerspectiveCamera()
    private var subscription: Cancellable?
    private var elapsed = 0.0
    private var renderedAt = 0.0

    init(models: [AthleteModel]) {
      let ball = MeshResource.generateSphere(radius: 1)
      players = models.map { ReplayAthlete(side:0, sphere:ball, shadow:CourtReplayView.shadowStamp(),
                                         kitOverride:AthleteKit.tour($0)) }
      super.init(frame:.zero,cameraMode:.nonAR,automaticallyConfigureSession:false)
      isOpaque = false
      isUserInteractionEnabled = false
      backgroundColor = .clear
      environment.background = .color(.clear)
      renderOptions.formUnion([.disableGroundingShadows,.disableMotionBlur,.disableDepthOfField])
      let anchor = AnchorEntity(world:.zero)
      scene.addAnchor(anchor)
      anchor.addChild(camera)
      lightPortrait(anchor)
      let heights: [Float] = [0.48,0.31,0.19,0]
      let colors: [UIColor] = [
        UIColor(red:0.78,green:0.56,blue:0.18,alpha:1),
        UIColor(red:0.53,green:0.62,blue:0.67,alpha:1),
        UIColor(red:0.61,green:0.36,blue:0.23,alpha:1)
      ]
      for (column, rank) in PodiumCourt.order.enumerated() {
        let x = 1.44-Float(column)*0.96
        let y = heights[rank]
        if rank < 3 {
          let box = ModelEntity(mesh:.generateBox(size:[0.91,y,0.87],cornerRadius:0.03),
            materials:[SimpleMaterial(color:colors[rank],roughness:0.50,isMetallic:false)])
          box.position = [x,y/2,0]
          anchor.addChild(box)
        }
        let player = players[rank]
        player.root.position = [x,y,0]
        player.setRacketVisible(false)
        if rank == 3 { player.root.orientation = simd_quatf(angle:-0.52,axis:[0,1,0]) }
        anchor.addChild(player.root)
      }
      camera.camera.fieldOfViewInDegrees = 33
      if #available(iOS 18, *) { camera.camera.fieldOfViewOrientation = .vertical }
      pose(moving:false)
    }

    @available(*, unavailable) required init(frame: CGRect) { fatalError() }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
      super.layoutSubviews()
      guard !bounds.isEmpty else { return }
      let distance = max(4.65, 7.75/Float(bounds.width/bounds.height))
      camera.look(at:[0,1.19,0],from:[0,1.43,-distance],relativeTo:nil)
    }

    func animate(_ moving: Bool) {
      if moving, subscription == nil {
        subscription = scene.subscribe(to:SceneEvents.Update.self) { [weak self] frame in
          guard let self else { return }
          elapsed += min(0.10,frame.deltaTime)
          if elapsed-renderedAt >= 1.0/24 {
            pose(moving:true)
            renderedAt = elapsed
          }
        }
      } else if !moving {
        subscription?.cancel()
        subscription = nil
        pose(moving:false)
      }
    }

    private func pose(moving: Bool) {
      for (rank,player) in players.enumerated() {
        let t = Float(elapsed) + Float(rank)*0.57
        var stance = moving || rank == 3 ? LobbyPose.applauding(time: moving ? t : 0.12, cheer:rank == 3) : LobbyPose.standing()
        stance.applyBreeze(at:elapsed,position:.zero,side:0,venue:.mesa,reduceMotion:!moving)
        player.draw(stance)
      }
    }
  }
}
