import Foundation
import simd
import XCTest
@testable import TennisCore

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

  func pose(leftHanded: Bool, model: AthleteModel? = nil, raulMotion: Bool = false) -> AthletePose {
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
      if model == .sara {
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
      let settled = model == .sara ? 1-contact : 1-ramp(0.18,0.82)+ramp(3.12,3.65)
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
      LobbyPose.stageStance(&pose, model:model, transfer:0.025*toss-0.049*load, move:.autograph, time:t, raulMotion:raulMotion)
      // Eyes arrive on the marker and ball just before the head follows.
      let watchMarker = ramp(0.12,0.65)*(1-ramp(2.90,3.46))
      let watchToss = ramp(4.15,4.57)*(1-ramp(5.08,5.70))
      pose.eyeTarget = [0.04-0.14*watchMarker-0.13*watchToss,-0.46*watchMarker+0.33*watchToss]
      pose.gaze = [0.035-0.09*lift-0.10*toss,-0.27*lift+0.22*toss]
      let smile = ramp(2.82,3.60)*(1-ramp(5.95,7.12))
      pose.smile = [0.24+0.37*smile,0.20+0.29*smile]
    }
    if model == .raul { pose.gaze = LobbyPose.raulGaze(.autograph, at:t) }
    if model == .sara {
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
  private static func interviewGesture(_ pose: inout AthletePose, sara: Bool, time t: Float) {
    let lead = ease(t,1.15,1.86)*(1-ease(t,2.07,2.76))
    let sweep = ease(t,1.29,1.99)*(1-ease(t,2.14,2.91))
    let open = ease(t,1.53,2.03)*(1-ease(t,2.28,2.95))
    let shoulder = pose[.leftShoulder]
    let upper = pose[.leftElbow]-shoulder
    let lower = pose[.leftHand]-pose[.leftElbow]
    let elbowDirection: CourtPoint3D = sara ? [-0.24,-1,-0.18] : [-0.29,-1,-0.12]
    let palmDirection: CourtPoint3D = sara ? [0.27,0.16,-1] : [0.14,0.04,-1]
    func arc(_ segment: CourtPoint3D, toward end: CourtPoint3D, by weight: Float) -> CourtPoint3D {
      let turn = simd_quatf(from:simd_normalize(segment),to:simd_normalize(end))
      return simd_slerp(simd_quatf(angle:0,axis:[1,0,0]),turn,weight).act(segment)
    }
    let reach: Float = sara ? 1 : 0.79
    pose[.leftElbow] = shoulder + arc(upper,toward:elbowDirection,by:reach*lead)
    pose[.leftHand] = pose[.leftElbow] + arc(lower,toward:palmDirection,by:reach*sweep)
    pose.fingerCurl.x -= 0.15*open
    // Let the wrist turn with the reach. The driver times each digit separately.
    if !sara { pose.relaxedFreeArm -= 0.44*open }
  }

  static func stageStance(_ pose: inout AthletePose, model: AthleteModel, transfer: Float = 0,
                          move: LobbyMove, time t: Float, raulMotion: Bool = false) {
    let closeStance = model.isWoman
    let raul = model == .raul
    let sara = model == .sara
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
    let speaking = move == .interview && (sara || raul)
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
    if raulMotion { RaulLobbyMotion.settle(&pose,move:move,time:t) }
    if speaking { interviewGesture(&pose,sara:sara,time:t) }
    if raulMotion { RaulLobbyMotion.align(&pose,move:move) }
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    let depth = (pose[.leftShoe].z + pose[.rightShoe].z) * 0.5
    let width: Float = Float(model.heightCM) * (closeStance ? 0.115/173 : 0.146/188)
    let stagger: Float = raul ? 0.025 : 0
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


final class HighlightDiagramTests: XCTestCase {
  func testProjection() throws {
    let sample = try XCTUnwrap(RaulBaseline(.forehand))
    let clip = sample.clip.recording
    let walk = try XCTUnwrap(WinnerWalk(shot:clip,winner:0,celebration:.risingFist))
    let aspect: Float = 0.50
    let lens = try XCTUnwrap(ReplayStrokeCamera(clip)?.frame(aspect:aspect))
    let plan = PointBroadcast(clip,celebration:.risingFist)
    let flights = ReplayFlightCameras(clip,aspect:aspect)
    let greeting = RaulBaseline.greeting(.harbor)
    var items = [[String:Any]]()
    func record(_ key:String,_ camera:PlayerCamera,_ p:AthletePose,_ q:AthletePose?=nil,_ ball:CourtPoint3D?=nil) {
      func point(_ v:CourtPoint3D)->[Int] {
        let a = camera.projected(v,aspect:aspect)
        return [Int(round(125*(1+min(5,max(-5,a.x))))),Int(round(250*(1-min(5,max(-5,a.y)))))]
      }
      func joints(_ pose:AthletePose)->[[Int]] { BodyJoint.allCases.map { point(pose[$0]) } }
      var row:[String:Any] = ["key":key,"a":joints(p),"distance":simd_distance(camera.eye,camera.target)]
      if let q { row["b"] = joints(q) }
      if let ball { row["ball"] = point(ball) }
      items.append(row)
    }
    let t = Float(RaulBaseline.tapsTime)
    var lobby = RacketTapSequence(t).pose()
    let grip = lobby[.grip], rotate = simd_quatf(angle:-0.65,axis:[0,1,0])
    for j: BodyJoint in [.strings,.racketEdge] { lobby[j] = grip+rotate.act(lobby[j]-grip) }
    LobbyPose.stageStance(&lobby,model:.raul,move:.racketTaps,time:t,raulMotion:true)
    record("Lobby",RaulLobbyMotion.camera(aspect:aspect,move:.racketTaps),lobby)
    record("Select",RaulLocker.camera(azimuth:0,closeUp:false,detail:false,eyes:nil),RaulLocker.pose(at:RaulBaseline.lockerTime))
    let hit = sample.frames[sample.contact]
    let center = ((hit.near[.leftHip]+hit.near[.rightHip])*0.5).courtPosition
    let live = PlayerCamera.frame(side:0,player:center,trackedX:Float(center.x),receiver:nil,recovery:nil,
      ball:hit.ball,aspect:aspect,intro:1,reduceMotion:false,style:.baseline)
    record("Live",live,hit.near,hit.far,hit.ball)
    record("Contact",lens,hit.near,nil,hit.ball)
    for i in 0...48 {
      let progress = Double(i)/48
      let time = plan.reactionDuration*progress
      let frame = walk.sample(at:time)
      var pose = frame.pose
      for j in BodyJoint.allCases { pose[j] += frame.position }
      let target = walk.origin + CourtPoint3D(0,1.13,0)
      let dist = max(3.65,1.98/aspect)
      let offset = CourtPoint3D(-sin(Float(0.58))*dist,0.32,-cos(Float(0.58))*dist)
      let cam = PlayerCamera(eye:target+offset,target:target,verticalFOV:36).including(pose,aspect:aspect)
      record("Gesture",cam,pose)
      let rt = plan.sourceTime(at:plan.reactionDuration+PointBroadcast.shotDuration*progress)
      let fr = try XCTUnwrap(clip.frame(at:rt))
      let camera = flights?.camera(at:rt,stroke:lens) ?? lens
      record("Replay",camera,fr.near,fr.far,fr.ball)
      let nt = 0.0 + progress * (greeting.arrival + 1.1 - 0.0)
      let nf = greeting.frame(at:nt)
      record("Net",greeting.camera(at:nt,aspect:aspect,reduceMotion:false),nf.near,nf.far)
    }
    let url = URL(fileURLWithPath:try XCTUnwrap(ProcessInfo.processInfo.environment["FRAME_PATH"]))
    try JSONSerialization.data(withJSONObject:items).write(to:url)
  }
}
