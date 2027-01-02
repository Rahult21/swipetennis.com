import Foundation
import simd

enum BodyJoint: Int, CaseIterable {
  case leftShoe, rightShoe, leftKnee, rightKnee, leftHip, rightHip
  case leftShoulder, rightShoulder, leftElbow, rightElbow, leftHand, grip, head, strings, racketEdge
}

enum CourtBodyFrame {
  static func orientation(across: CourtPoint3D, up: CourtPoint3D) -> simd_quatf {
    let forward = simd_cross(across, up)
    guard simd_length_squared(forward) > 1e-10 else { return simd_quatf(real:1,imag:.zero) }
    let x = simd_normalize(across), z = simd_normalize(forward)
    return simd_quatf(simd_float3x3(columns:(x,simd_cross(z,x),z)))
  }
}

/// Feed from the fitted free hand to the underside of the first racket tap.
enum LobbyTapFeed {
  static let release: Float = 0.24
  static let bounce: Float = 0.55
  static let firstTap: Float = 0.86

  static func position(at time: Float, from hand: CourtPoint3D, to strings: CourtPoint3D) -> CourtPoint3D {
    if time <= release { return hand }
    if time >= firstTap { return strings }
    // Keep the same bearing, losing some horizontal speed at the court.
    let fall = bounce-release, rise = firstTap-bounce
    let retention: Float = 0.72
    let elapsed = min(time,bounce)-release + retention*max(0,time-bounce)
    var point = hand + (strings-hand)*(elapsed/(fall+retention*rise))

    // Solve each arc from court contact outwards. Both have acceleration
    // -9.81 m/s² and meet with the bottom of the felt on the floor.
    let radius = Float(CourtNet.ballRadius)
    let dt = abs(time-bounce)
    let duration = time < bounce ? fall : rise
    let height = time < bounce ? hand.y : strings.y
    point.y = radius + dt*((height-radius)/duration + 4.905*(duration-dt))
    return point
  }
}

/// The two bounce lanes and the stroke height are authored in the unmirrored
/// lobby clip. Resolve the directions on the actual skeleton after reflection.
struct LobbyTapArm {
  let lane: Float
  let rise: Float
  var rest: Float = 0

  init(grip: CourtPoint3D) {
    lane = (grip.x-0.27)/0.125
    rise = grip.y-1.02
  }

  func joints(from shoulder: CourtPoint3D, arm: LimbGeometry, right: Bool)
      -> (elbow: CourtPoint3D, wrist: CourtPoint3D) {
    // The upper arm hangs beside the ribs and slightly behind the shoulder.
    // Open the forearm toward the outside bounce instead of flaring the elbow.
    let side: Float = right ? 1 : -1
    let upper = simd_normalize(CourtPoint3D(side*(0.205+0.025*lane),-1,0.21+0.75*rise))
    // Only Raúl's lobby pause lowers the racket. Clear the hem with
    // the knuckles while leaving all five active tap positions intact.
    let hanging = CourtPoint3D(0.25*side,-1,-0.025)
    let direction = rest > 0 ? simd_normalize(upper+(hanging-upper)*rest) : upper
    let elbow = shoulder+direction*arm.upper
    let yaw = side*(-0.095+0.22*lane)
    // Let the wrist rise toward elbow height on the lift without
    // rolling the palm underneath the handle at the top of the bounce.
    let pitch = min(-0.045,max(-0.23,-0.15+rise))
    let forward = cos(pitch)
    let lower = CourtPoint3D(sin(yaw)*forward,sin(pitch),-cos(yaw)*forward)
    let relaxed = CourtPoint3D(0.225*side,-0.96,-0.36)
    let forearm = rest > 0 ? simd_normalize(lower+(relaxed-lower)*rest) : lower
    return (elbow,elbow+forearm*arm.lower)
  }
}

struct AthletePose {
  private var joints = Array(repeating: CourtPoint3D.zero, count: BodyJoint.allCases.count)
  var leftHanded = false
  var racketHand: BodyJoint { leftHanded ? .leftHand : .grip }
  var contactWeight: Float = 0
  var plantedFoot: Int?
  var fittedMatch = false
  var saraForehand = false
  var saraGroundstroke = false
  var saraLob = false
  var saraTouch = false
  var saraVolley = false
  var lowBlock = false
  var volleyGuide: Float = 0
  var driveGuide: Float = 0
  var overheadFollow: Float = 0
  var forehandPreparation: Float = 0
  var forehandFinish: Float = 0
  var saraSmash = false
  var approachCarry: Float = 0
  var reachTransfer = CourtPoint3D.zero
  var lateLunge = false
  var wideServePickup = false
  var greetingReach: Float = 0
  var netStance: Float = 0
  var relaxedFreeArm: Float = 0
  var relaxedRacketArm: Float = 0
  var lobbyTap: LobbyTapArm?
  var walkWeight: Float = 0
  var walking: Bool { walkWeight > 0.5 }
  var sampleTime: Double?
  var hairSway = SIMD2<Float>.zero
  var hairTipLag = SIMD2<Float>.zero
  var curlOffsets = [SIMD3<Float>]()
  /// Gust at the free lengths in court coordinates, independent of head orientation.
  var hairWind = SIMD2<Float>.zero
  var hairTipWind = SIMD2<Float>.zero
  var hemRipple = SIMD2<Float>.zero
  var fabricLag = SIMD2<Float>.zero
  var hemTwist: Float = 0
  /// Horizontal displacement of the loose hem in court coordinates, in metres.
  var hemDrift = SIMD2<Float>.zero
  /// Lift at the player's left and right mouth corners.
  var smile = SIMD2<Float>.zero
  var heelPitch: Float = 0
  var footRoll = SIMD2<Float>.zero
  var fingerCurl = SIMD2<Float>(0.30,0.92)
  var serviceArmWeight: Float = 0
  var tossFollow: Float = 0
  /// Baseline-relative service marker expressed in world z, and its influence.
  var serviceToe = SIMD2<Float>.zero
  var airborneReach: Float = 0
  var diveWeight: Float = 0
  var floorBrace: Float = 0
  var reactionFist: Float = 0
  var victoryLift: Float = 0
  var focus: Float = 0
  var blink: Float = 0
  var jawOpen: Float = 0
  var lipRound: Float = 0
  var portraitSpeech: Float = 0
  var supportGrip: Float = 0
  var shoeYaw = SIMD2<Float>.zero
  /// Player-relative sole heading, recorded through turns past half a rotation.
  var soleHeading: SIMD2<Float>?
  /// Heading difference from touchdown, while a sole pivots on its forefoot.
  var toePivotYaw = SIMD2<Float>.zero
  /// Player-relative yaw and pitch of the gaze, stored with each replay sample.
  var gaze = SIMD2<Float>.zero
  var eyeTarget: SIMD2<Float>?
  var exertion: Float = 0
  var recoveryBreath: Float = 0
  subscript(_ joint: BodyJoint) -> CourtPoint3D {
    get { joints[joint.rawValue] }
    set { joints[joint.rawValue] = newValue }
  }

  /// Resolve the rendered string plane around the fitted hand without sliding the handle.
  func racketOrientation(at palm: CourtPoint3D) -> simd_quatf {
    let shaft = unit(self[.strings]-self[racketHand],fallback:[0,1,0])
    let edge = self[.racketEdge]-self[.strings]
    let normal = unit(simd_cross(edge,shaft),fallback:[0,0,1])
    let frame = simd_quatf(simd_float3x3(columns:(simd_cross(shaft,normal),shaft,normal)))
    guard contactWeight > 0 else { return frame }
    let ball = self[.strings]-palm
    let inPlane = ball-normal*simd_dot(ball,normal)
    guard simd_length_squared(inPlane)>0.0001 else { return frame }
    let turn = simd_quatf(from:simd_normalize(inPlane),to:simd_normalize(ball))
    return simd_slerp(simd_quatf(real:1,imag:.zero),turn,contactWeight)*frame
  }

  /// Move the whole grip in the plane perpendicular to the shaft. In this
  /// frame a forehand sweeps along the rim, while a two-handed backhand
  /// crosses diagonally through the fork. Choose the passing side before
  /// the sweep so the response cannot reverse as the head crosses the face.
  func driveClearance(head: CourtPoint3D, palm: CourtPoint3D) -> CourtPoint3D {
    guard driveGuide > 0, contactWeight < 1 else { return .zero }
    let frame = racketOrientation(at:palm)
    let edge = frame.act([1,0,0])
    let normal = frame.act([0,0,leftHanded ? -1 : 1])
    let shaft = frame.act([0,1,0])
    let offset = head-palm
    let along = simd_dot(offset,shaft)
    let across = 0.78*supportGrip
    let depth = sqrt(max(0,1-across*across))
    let outward = normal*depth-edge*across
    let sweep = edge*depth+normal*across
    let separation = -simd_dot(offset,outward)
    // Allow for the wider fork on the diagonal. Start easing before the
    // frame reaches the temple, then release past the butt or hoop.
    let deficit = min(0.18,0.169+0.06*across-separation)
    guard deficit > 0 else { return .zero }
    let near = 1-ramp(abs(simd_dot(offset,sweep)),0.16,0.59)
    let span = ramp(along,-0.34,0.125)*(1-ramp(along,0.66,0.84))
    let approach = ramp(separation,-0.19,-0.03)
    return outward*(deficit*near*span*approach*driveGuide*(1-contactWeight))
  }

  /// A deep lob can leave the wrist behind the temple. Carry it over
  /// the crown only while the fitted palm crosses the head after impact.
  func overheadLift(head: CourtPoint3D, palm: CourtPoint3D) -> Float {
    guard overheadFollow > 0, contactWeight < 1 else { return 0 }
    let offset = palm-head
    let gap = simd_length(SIMD2<Float>(offset.x,offset.z))
    let near = 1-ramp(gap,0.13,0.33)
    let high = ramp(offset.y,-0.18,0.04)
    return max(0,0.29-offset.y)*near*high*overheadFollow
  }

  /// Turn the finished serve to the server's right at either baseline. Doing
  /// this after reflection keeps the bearing independent of racket hand.
  mutating func faceAdCourt(game: PracticeEngine, side: Int) {
    let yaw = -20 * Float.pi / 180 * serviceArmWeight
    let turn = simd_quatf(angle:yaw,axis:[0,1,0])
    let feet = game.players[side].pos
    let toss = game.servePreparation.map { $0.tossProgress ?? 0 }
    let landing = game.serveLanding?.progress
    // Pivot about the held ball through release. Keep the stance planted
    // while the ball rises, transferring the pivot to contact during takeoff.
    let palm = ServiceToss.palm(feet:feet,side:side,progress:min(Float(toss ?? 1),ServiceToss.release),
                                leftHanded:leftHanded)
    let impact = serviceImpact(at:feet,side:side,explosive:false,leftHanded:leftHanded)
    let lift = Float(ServeMotion.jumpHeight(tossProgress:toss,landingProgress:landing)) / 10
    let shift = (impact-palm)*lift
    let pivot = palm+shift
    for joint in BodyJoint.allCases {
      self[joint] = pivot+turn.act(self[joint]-pivot)
    }
    soleHeading = soleHeading.map { $0 + SIMD2(repeating:yaw) }
    // Carry the fitted lead toe with the airborne body, returning it to
    // the original service marker by touchdown.
    serviceToe.x += (shift-turn.act(shift)).z
  }

  func reflectedForLeftHand(across centerX: Float = Float(PracticeEngine.width)/2) -> Self {
    var out = self
    for j in BodyJoint.allCases { out[j].x = 2*centerX-self[j].x }
    for (a,b) in [(BodyJoint.grip,BodyJoint.leftHand),(.rightElbow,.leftElbow),(.rightShoulder,.leftShoulder),
                  (.rightHip,.leftHip),(.rightKnee,.leftKnee),(.rightShoe,.leftShoe)] {
      let temp = out[a]; out[a] = out[b]; out[b] = temp
    }
    out.leftHanded = true
    out.plantedFoot = plantedFoot.map { 1-$0 }
    out.reachTransfer.x = -reachTransfer.x
    out.gaze.x = -gaze.x
    out.eyeTarget = eyeTarget.map { [-$0.x,$0.y] }
    out.footRoll = SIMD2(footRoll.y,footRoll.x)
    out.fingerCurl = SIMD2(fingerCurl.y,fingerCurl.x)
    out.shoeYaw = -SIMD2(shoeYaw.y,shoeYaw.x)
    out.soleHeading = soleHeading.map { SIMD2(-$0.y,-$0.x) }
    out.toePivotYaw = -SIMD2(toePivotYaw.y,toePivotYaw.x)
    out.hairSway.x = -hairSway.x
    out.hairTipLag.x = -hairTipLag.x
    for i in out.curlOffsets.indices { out.curlOffsets[i].x *= -1 }
    out.fabricLag.x = -fabricLag.x
    out.hemTwist = -hemTwist
    return out
  }

  func blended(to other: Self, by fraction: Float) -> Self {
    if fraction <= 0 { return self }
    if fraction >= 1 { return other }
    // During a change of ends both hands and feet turn around the pelvis.
    // Blending two opposite world headings directly takes the wrists through the ribs.
    let a = self[.rightHip]-self[.leftHip], b = other[.rightHip]-other[.leftHip]
    let turn = atan2(a.z*b.x-a.x*b.z,a.x*b.x+a.z*b.z)
    if max(walkWeight,other.walkWeight) > 0, abs(turn) > 0.02 {
      func turned(_ pose: Self, by angle: Float) -> Self {
        let center = (pose[.leftHip]+pose[.rightHip])*0.5
        let rotation = simd_quatf(angle:angle,axis:[0,1,0])
        var aligned = pose
        for joint in BodyJoint.allCases { aligned[joint] = center+rotation.act(pose[joint]-center) }
        return aligned
      }
      let start = turned(self,by:turn*fraction), end = turned(other,by:turn*(fraction-1))
      return start.blendAligned(to:end,by:fraction)
    }
    return blendAligned(to:other,by:fraction)
  }

  private func blendAligned(to other: Self, by fraction: Float) -> Self {
    var result = self
    if plantedFoot != other.plantedFoot { result.plantedFoot = nil }
    result.forehandPreparation += (other.forehandPreparation-forehandPreparation)*fraction
    result.forehandFinish += (other.forehandFinish-forehandFinish)*fraction
    result.overheadFollow += (other.overheadFollow-overheadFollow)*fraction
    result.driveGuide += (other.driveGuide-driveGuide)*fraction
    result.volleyGuide += (other.volleyGuide-volleyGuide)*fraction
    result.approachCarry += (other.approachCarry-approachCarry)*fraction
    result.reachTransfer += (other.reachTransfer-reachTransfer)*fraction
    result.contactWeight += (other.contactWeight-contactWeight)*fraction
    result.netStance += (other.netStance-netStance)*fraction
    result.greetingReach += (other.greetingReach-greetingReach)*fraction
    result.relaxedFreeArm += (other.relaxedFreeArm-result.relaxedFreeArm)*fraction
    result.relaxedRacketArm += (other.relaxedRacketArm-result.relaxedRacketArm)*fraction
    result.walkWeight += (other.walkWeight-walkWeight)*fraction
    if let a = sampleTime, let b = other.sampleTime { result.sampleTime = a+(b-a)*Double(fraction) }
    result.tossFollow += (other.tossFollow-tossFollow)*fraction
    result.serviceArmWeight += (other.serviceArmWeight-serviceArmWeight)*fraction
    if serviceToe.y > 0 && other.serviceToe.y > 0 {
      result.serviceToe += (other.serviceToe-serviceToe)*fraction
    } else {
      result.serviceToe = [serviceToe.y > 0 ? serviceToe.x : other.serviceToe.x,
        serviceToe.y+(other.serviceToe.y-serviceToe.y)*fraction]
    }
    result.airborneReach += (other.airborneReach-airborneReach)*fraction
    result.diveWeight += (other.diveWeight-diveWeight)*fraction
    result.floorBrace += (other.floorBrace-floorBrace)*fraction
    result.reactionFist += (other.reactionFist-reactionFist)*fraction
    result.victoryLift += (other.victoryLift-victoryLift)*fraction
    result.focus += (other.focus-focus)*fraction
    result.blink += (other.blink-blink)*fraction
    result.jawOpen += (other.jawOpen-jawOpen)*fraction
    result.exertion += (other.exertion-exertion)*fraction
    result.recoveryBreath += (other.recoveryBreath-recoveryBreath)*fraction
    result.lipRound += (other.lipRound-lipRound)*fraction
    result.portraitSpeech += (other.portraitSpeech-portraitSpeech)*fraction
    result.smile += (other.smile-smile)*fraction
    result.hemDrift += (other.hemDrift-hemDrift)*fraction
    result.gaze += (other.gaze - gaze) * fraction
    if eyeTarget != nil || other.eyeTarget != nil {
      let start = eyeTarget ?? gaze
      result.eyeTarget = start+((other.eyeTarget ?? other.gaze)-start)*fraction
    }
    result.shoeYaw += (other.shoeYaw - shoeYaw) * fraction
    if let a = soleHeading, let b = other.soleHeading {
      var blended = a
      for i in 0...1 { blended[i] += atan2(sin(b[i]-a[i]),cos(b[i]-a[i]))*fraction }
      result.soleHeading = blended
    }
    result.toePivotYaw += (other.toePivotYaw-toePivotYaw)*fraction
    result.hairWind += (other.hairWind-hairWind)*fraction
    result.hairTipWind += (other.hairTipWind-hairTipWind)*fraction
    result.fabricLag += (other.fabricLag-fabricLag)*fraction
    result.hemTwist += (other.hemTwist-hemTwist)*fraction
    result.hemRipple += (other.hemRipple-hemRipple)*fraction
    result.hairSway += (other.hairSway-hairSway)*fraction
    result.hairTipLag += (other.hairTipLag-hairTipLag)*fraction
    if curlOffsets.count == other.curlOffsets.count {
      for i in curlOffsets.indices {
        result.curlOffsets[i] += (other.curlOffsets[i]-curlOffsets[i])*fraction
      }
    } else if fraction >= 0.5 {
      result.curlOffsets = other.curlOffsets
    }
    result.fingerCurl += (other.fingerCurl-fingerCurl)*fraction
    result.supportGrip += (other.supportGrip-supportGrip)*fraction
    result.footRoll += (other.footRoll-footRoll)*fraction
    result.heelPitch += (other.heelPitch - heelPitch) * fraction
    for joint in BodyJoint.allCases { result[joint] += (other[joint] - self[joint]) * fraction }
    // Rotate across each shoulder/hip line instead of shrinking its width on a turn.
    for (left,right) in [(BodyJoint.leftHip,BodyJoint.rightHip),(.leftShoulder,.rightShoulder)] {
      let a = self[right]-self[left], b = other[right]-other[left]
      let la = simd_length(a), lb = simd_length(b)
      guard min(la,lb) > 0.0001 else { continue }
      let turn = simd_quatf(from:a/la,to:b/lb)
      let axis = simd_slerp(simd_quatf(real:1,imag:.zero),turn,fraction).act(a/la)
      let centre = (result[right]+result[left])*0.5
      let halfWidth = axis*((la+(lb-la)*fraction)*0.5)
      result[left] = centre-halfWidth
      result[right] = centre+halfWidth
    }
    // Keep the recorded grip path and planted soles. Rebuild each hinge on
    // the shoulder–wrist or hip–ankle axis with the recorded segment lengths.
    for (root,mid,end) in [(BodyJoint.leftHip,BodyJoint.leftKnee,BodyJoint.leftShoe),
                            (.rightHip,.rightKnee,.rightShoe),(.leftShoulder,.leftElbow,.leftHand),
                            (.rightShoulder,.rightElbow,.grip)] {
      let start = result[root], ray = result[end]-start
      let distance = simd_length(ray)
      guard distance > 0.0001 else { continue }
      let axis = ray/distance
      func bend(_ p: Self) -> CourtPoint3D {
        let line = p[end]-p[root], bone = p[mid]-p[root]
        let projected = bone-line*(simd_dot(line,bone)/max(simd_length_squared(line),0.0000001))
        // Transport each recorded bend plane onto the interpolated axis.
        guard simd_length_squared(line) > 0.0000001 else { return .zero }
        return simd_quatf(from:simd_normalize(line),to:axis).act(projected)
      }
      let a = bend(self), b = bend(other)
      let direction: CourtPoint3D
      if min(simd_length_squared(a),simd_length_squared(b)) > 0.0000001 {
        let turn = atan2(simd_dot(axis,simd_cross(a,b)),simd_dot(a,b))
        direction = simd_quatf(angle:turn*fraction,axis:axis).act(simd_normalize(a))
      } else {
        let pole = simd_length_squared(a) > simd_length_squared(b) ? a : b
        direction = unit(pole,fallback:simd_normalize(simd_cross(axis,abs(axis.x)<0.8 ? [1,0,0] : [0,0,1])))
      }
      let upper = simd_mix(simd_distance(self[root],self[mid]),simd_distance(other[root],other[mid]),fraction)
      let lower = simd_mix(simd_distance(self[end],self[mid]),simd_distance(other[end],other[mid]),fraction)
      let along = max(-upper,min(upper,(upper*upper-lower*lower+distance*distance)/(2*distance)))
      result[mid] = start+axis*along+direction*sqrt(max(0,upper*upper-along*along))
    }
    // The racket is a rigid object between samples, including slow-motion scrubbing.
    // Blend its orientation as one frame around the already interpolated hand.
    func rotation(_ p: Self) -> simd_quatf? {
      let shaft = p[.strings]-p[p.racketHand], width = p[.racketEdge]-p[.strings]
      let normal = simd_cross(width,shaft)
      guard simd_length_squared(normal) > 0.000001 else { return nil }
      let y = simd_normalize(shaft), z = simd_normalize(normal)
      return simd_quatf(simd_float3x3(columns:(simd_cross(y,z),y,z)))
    }
    if let a = rotation(self), let b = rotation(other) {
      let q = simd_slerp(a,b,fraction)
      result[.strings] = result[result.racketHand] + q.act([0,0.49,0])
      result[.racketEdge] = result[.strings] + q.act([0.132,0,0])
    }
    return result
  }
}

enum SaraCourtMotion {
  // Each guide is inactive around impact. Let the free arm lead the
  // turn, then carry the hitting wrist only after the ball has left.
  static func forehand(at time: Float) -> (preparation: Float, finish: Float) {
    let turn = ramp(time,-0.40,-0.24)*(1-ramp(time,-0.15,-0.055))
    let wrap = ramp(time,0.04,0.13)*(1-ramp(time,0.29,0.44))
    return (turn,wrap)
  }

  // Limit elbow travel in metres per second. The support arm is free
  // again when it leaves the grip, and both arms are free at impact.
  static func bendSpeed(_ speed: Float, upper: Float, finish: Float,
                        engagement: Float, contact: Float) -> Float {
    let cap = (5.6-3.1*finish)/upper
    return speed-max(0,speed-cap)*engagement*(1-contact)
  }

  // Exact critically damped step for a constant target. Hair and fabric
  // can settle at different rates without changing stiffness at 120 Hz.
  static func follow<V: SIMD>(_ position: V, velocity: V, target: V,
                              rate: Float, dt: Float) -> (position: V, velocity: V) where V.Scalar == Float {
    guard dt > 0 else { return (position,velocity) }
    let offset = position-target
    let slope = velocity+offset*rate
    let decay = exp(-rate*dt)
    return (target+(offset+slope*dt)*decay,(velocity-slope*(rate*dt))*decay)
  }

  static func tipLag(velocity: SIMD2<Float>) -> SIMD2<Float> {
    let lag = velocity * -0.035
    return lag * min(1,0.09/max(0.0001,simd_length(lag)))
  }
}

private func ramp(_ t: Float, _ start: Float, _ end: Float) -> Float {
  let u = max(0, min(1, (t - start) / max(0.00001, end - start)))
  return u * u * (3 - 2 * u)
}

private func unit(_ v: CourtPoint3D, fallback: CourtPoint3D) -> CourtPoint3D {
  simd_length_squared(v) > 0.00001 ? simd_normalize(v) : fallback
}

/// Position the hinge using segment lengths and a preferred bending plane.
private func hinge(_ start: CourtPoint3D, _ end: CourtPoint3D, length: Float, bend: CourtPoint3D) -> CourtPoint3D {
  let axis = unit(end - start, fallback: CourtPoint3D(0, -1, 0))
  let perpendicular = unit(bend - axis * simd_dot(bend, axis), fallback: CourtPoint3D(0, 0, 1))
  let half = simd_distance(start, end) / 2
  return (start + end) / 2 + perpendicular * sqrt(max(0.0004, length * length - half * half))
}


extension AthletePose {
  // The shoe marker is at the sole. The ankle rises on a toe pivot even
  // when the marker stays still. Solve against the same point as the mesh.
  func ankleTarget(_ i: Int) -> CourtPoint3D {
    var ankle = self[i == 0 ? .leftShoe : .rightShoe]
    ankle.y += 0.18*max(0,sin(heelPitch+footRoll[i])-sin(heelPitch))
    return ankle
  }

  // Refit after interpolation. A knee blended to a fixed footprint, or an
  // elbow blended into a celebration, no longer lies on its original arc.
  mutating func fitMatchLimbs(support: (foot: Int, weight: Float)? = nil) {
    guard walkWeight == 0 else { return }
    let leg = LimbGeometry(upper:0.47,lower:0.47)
    let arm = LimbGeometry(upper:0.34,lower:0.34)
    if let foot = plantedFoot ?? support?.foot {
      // Keep the loaded toe stationary while the pelvis settles toward
      // the supporting ankle. Do this again after replay interpolation.
      let ankle = ankleTarget(foot)
      let socket = self[foot == 0 ? .leftHip : .rightHip]
      let weight = plantedFoot == nil ? (support?.weight ?? 0)*(1-contactWeight) : 1
      let shift = (leg.reachable(from:ankle,toward:socket)-socket)*weight
      if simd_length_squared(shift) > 0.000001 {
        for joint: BodyJoint in [.leftHip,.rightHip,.leftShoulder,.rightShoulder,.head] { self[joint] += shift }
        let carry = shift*(1-contactWeight)
        for joint: BodyJoint in [.leftElbow,.rightElbow,.leftHand,.grip,.strings,.racketEdge] { self[joint] += carry }
      }
    }
    let across = unit(self[.rightHip]-self[.leftHip],fallback:[1,0,0])
    let forward = simd_cross([0,1,0],across)
    for i in 0...1 {
      let hip: BodyJoint = i == 0 ? .leftHip : .rightHip
      let knee: BodyJoint = i == 0 ? .leftKnee : .rightKnee
      let shoulder: BodyJoint = i == 0 ? .leftShoulder : .rightShoulder
      let elbow: BodyJoint = i == 0 ? .leftElbow : .rightElbow
      let palm: BodyJoint = i == 0 ? .leftHand : .grip
      let outside = i == 0 ? -across : across
      var ankle = ankleTarget(i)
      // A late recovery step can leave the trailing toe behind the hip.
      // Pick up the unweighted foot at full extension. Keep the supporting
      // shoe fixed and preserve the toe roll used by the rendered rig.
      if plantedFoot != i, simd_distance(self[hip],ankle) > 0.94*0.997 {
        let reachable = leg.reachable(from:self[hip],toward:ankle)
        self[i == 0 ? .leftShoe : .rightShoe] += reachable-ankle
        ankle = reachable
      } else if diveWeight > 0 {
        // Keep the recorded bend through a dive unless the moving ankle
        // is outside its sphere during the slide.
        continue
      }
      let guide = leg.hinge(from:self[hip],to:ankle,guide:self[knee],fallback:forward+outside*0.22)
      self[knee] = LimbGeometry.clearingCourt(guide,from:self[hip],to:ankle,clearance:0.105,outward:outside)
      if diveWeight == 0 {
        self[elbow] = arm.hinge(from:self[shoulder],to:self[palm],guide:self[elbow],fallback:outside-[0,1,0])
      }
    }
  }
}

// Track changes of direction separately from the swing clock. The pelvis
// starts the turn, the shoulders catch up, and both brake before reversing.
private struct TurnMomentum {
  private var rate: Float = 0
  mutating func step(gap: Float, limit: Float, dt: Float, acceleration: Float) -> Float {
    let stop = sqrt(2*acceleration*abs(gap))
    let desired = min(limit,stop)*(gap < 0 ? -1 : 1)
    let change = acceleration*dt
    rate += max(-change,min(change,desired-rate))
    if abs(rate*dt) >= abs(gap), rate*gap >= 0 {
      rate = gap/dt
      return gap
    }
    return rate*dt
  }
}

struct AthleteMotion {
  private var hipMomentum = TurnMomentum()
  private var chestMomentum = TurnMomentum()
  private var lastMatchPose: AthletePose?
  private var netRelease: (impact: Double, duration: Double)?
  private var walkStart: (elapsed: Double, pose: AthletePose)?

  var model: AthleteModel = .woman
  // Work in the capture performer's anatomical frame. The simulation stays in court coordinates.
  private func position(_ p: CourtPoint3D) -> CourtPoint3D {
    model.leftHanded ? [Float(PracticeEngine.width)-p.x,p.y,p.z] : p
  }
  private func vector(_ v: CourtPoint3D) -> CourtPoint3D {
    model.leftHanded ? [-v.x,v.y,v.z] : v
  }
  private var capture = CapturedTransitions()
  private var captureSide: Float = 0
  private var feet = CourtFootwork()
  private var touchdownHeading = [Float?](repeating:nil,count:2)
  private var kneeBends = [LimbBend(),LimbBend()]
  private var previousHeading: SIMD2<Float>?
  private var pivotOffset = SIMD2<Float>.zero
  private var volleyMark: (shoe: BodyJoint, landing: CourtPoint3D, load: Float)?
  private var releasedSupport: Int?
  private var releasingToe: (foot: Int, start: CourtPoint3D, elapsed: Float)?
  private var supportMark: (foot: Int, sole: CourtPoint3D)?
  private var previousSoles = [CourtPoint3D?](repeating:nil,count:2)
  private var returnLanding: (left: CourtPoint3D, right: CourtPoint3D)?
  private var gaze = SIMD2<Float>.zero
  private var exertion: Float = 0
  private var curls = CurlDynamics()
  private var hair = SIMD2<Float>.zero, hairVelocity = SIMD2<Float>.zero
  private var lastHairGaze: Float?
  private var clothLag = SIMD2<Float>.zero, clothVelocity = SIMD2<Float>.zero
  private var clothTwist: Float = 0, twistVelocity: Float = 0
  private var lastShoulderYaw: Float?
  private var lastHipYaw: Float?
  private var lastVelocity: CourtPoint3D?
  private var acceleration = CourtPoint3D.zero
  private var plantShift = CourtPoint3D.zero
  private var lastReceivePose: AthletePose?
  private var swing = StrokeAnimation()
  private var swingDrive: Float = 1
  private var stepInSerial: Int?
  private var stepInStrength: Float = 0
  private var backhandOpenness: Float = 0
  private var stanceSerial: Int?
  private var stanceOffset = CourtPoint3D.zero, plantedOffset = CourtPoint3D.zero
  private var rallySplit: (serial: Int, direction: Float, width: Float, landed: Bool)?
  private var wideDrive: Float = 0
  private var runningDriveSerial: Int?
  private var approachRead: ApproachRead?
  private var nextApproachRead: Double = 0

  // The receive guide marks the ball, not the player's hips. Forecast the
  // first reachable rebound with the same acceleration, braking and contact
  // window as live play. Only advance a copy of the receiving runner.
  private struct ApproachRead {
    let serial: Int
    let impact: Double
    let strike, runner: CourtPoint3D
    let stance: StrokeStance
    let lead: Float
    var baseline = false
  }

  private mutating func readApproach(_ game: PracticeEngine, flight: BallFlight,
                                      side: Int, dt: Double) -> ApproachRead? {
    let player = game.players[side]
    let sign: Float = side == 0 ? 1 : -1
    let velocity = vector(player.velocity.world())
    let forward = -velocity.z*sign
    let current = approachRead.flatMap { $0.serial == game.contactSerial ? $0 : nil }
    let short = PracticeEngine.isShortBall(flight,receiving:side)
    guard dt > 0, dt <= 0.05, flight.time(at:0.8)-flight.elapsed < 0.49,
          !game.attacking[1-side], !game.attacking[side],
          current != nil || (player.velocity.length > 1.45 &&
            (short || forward > max(1.2,abs(velocity.x)*0.85)))
      else { return nil }
    // Recheck the mark during the run, then keep the chosen wing through
    // contact. Crossing the centre of the guide must not exchange hands.
    if let current, game.time < nextApproachRead, current.impact >= game.time { return current }
    if game.time < nextApproachRead && current == nil { return nil }
    approachRead = nil
    nextApproachRead = game.time + 0.06
    var runner = game
    var ball = flight
    for _ in 0..<Int(ceil(0.57/max(dt,PointReplay.tick))) {
      let before = ball.progress
      runner.time += dt
      runner.updateFootwork(dt,humanReceiver:side == 0 || game.settings.local ? side : nil,only:side)
      ball.elapsed += dt
      runner.flight = ball
      if let pass = runner.contactWindow(side,after:before), ball.progress+0.000001 >= pass.entry {
        guard !pass.volley, pass.netStroke == nil else { return nil }
        let phase = ball.rallyReboundSurface == nil ? ball.progress : min(ball.progress,pass.exit)
        let point = ball.worldBall(at:phase)
        let feet = runner.players[side].pos
        let natural = runner.rallyDriveStance(side,incoming:ball,contact:point)
          ?? StrokeAnimation.baselineStance(ballX:Double(point.x),playerX:feet.x,courtSide:side,
            leftHanded:model.leftHanded,style:.groundstroke,defensive:false)
        let gap = (position(point).x-position(feet.world()).x)*sign
        let stance = current?.stance ?? natural ?? (gap < -0.12 ? StrokeStance.backhand : .forehand)
        // Step through a forward ball with the opposite foot. On a wider
        // diagonal, stop the sideways momentum with the travel-side shoe.
        let lead: Float = abs(velocity.x) > forward*1.1 ? (velocity.x*sign > 0 ? 1 : -1) : (stance == .forehand ? -1 : 1)
        let read = ApproachRead(serial:game.contactSerial,impact:runner.time,strike:position(point),
                                runner:position(feet.world()),stance:stance,lead:current?.lead ?? lead)
        approachRead = read
        return read
      }
      if ball.progress >= 1 { break }
    }
    return nil
  }
  private var hitPoint = CourtPoint3D.zero
  private var previousStrings: CourtPoint3D?
  private var carryingPalm: CourtPoint3D?
  private var carryingAxis: CourtPoint3D?
  private var freePalm: CourtPoint3D?
  private var elbowPlanes = [CourtPoint3D?](repeating: nil, count: 2)

  private var upperArmOffsets = [CourtPoint3D?](repeating: nil, count: 2)

  /// Transport each bend plane with the arm. Near full extension a tiny wrist
  /// change otherwise selects the opposite bend plane and flips the elbow.
  private mutating func elbow(_ index: Int, shoulder: CourtPoint3D, palm: CourtPoint3D,
                              preferred: CourtPoint3D, dt: Float, driving: Bool) -> CourtPoint3D {
    let axis = unit(palm-shoulder, fallback: [0,-1,0])
    func planar(_ v: CourtPoint3D) -> CourtPoint3D { v-axis*simd_dot(v,axis) }
    let proposal = planar(preferred)
    let fallback = unit(simd_cross(axis, abs(axis.x) < 0.9 ? [1,0,0] : [0,0,1]), fallback: [0,0,1])
    var plane = unit(proposal, fallback: fallback)
    if let prior = elbowPlanes[index], dt > 0 {
      var carried = unit(planar(prior), fallback: plane)
      if driving, let offset = upperArmOffsets[index] {
        // Of all elbows that reach the handle, start with the one nearest
        // the previous upper arm in shoulder space. This keeps a turning
        // wrist from swinging the elbow around the handle on a low drive.
        let nearest = planar(offset)
        let weight = ramp(simd_length(nearest),0.035,0.15)
        carried = unit(carried+(unit(nearest,fallback:carried)-carried)*weight,fallback:carried)
      }
      let angle = atan2(simd_dot(simd_cross(carried,plane),axis),simd_dot(carried,plane))
      let turn = min(1,simd_length(proposal)*3) * min(1,20*dt)
      plane = simd_quatf(angle:angle*turn,axis:axis).act(carried)
    }
    elbowPlanes[index] = plane
    let joint = hinge(shoulder,palm,length:0.34,bend:plane)
    upperArmOffsets[index] = joint-shoulder
    return joint
  }
  private var insideOutWeight: Float = 0
  private var runningBackhandSerial: Int?
  private var runningSmashSerial: Int?
  private var strokeRead: (serial:Int, compact:Bool, compactChase:Bool)?
  private var transitionStart: CourtPoint3D?
  private var transitionTime: Double = 0

  mutating func sample(game: PracticeEngine, side: Int, hit: Bool, dt: Double, reduceMotion: Bool) -> AthletePose {
    // Keep smoothing, foot plants and the walk transition in the same
    // anatomical frame as the stroke. Mirror only the finished pose.
    let pose = sampleAnatomical(game:game,side:side,hit:hit,dt:dt,reduceMotion:reduceMotion)
    var result = model.leftHanded ? pose.reflectedForLeftHand() : pose
    if result.serviceArmWeight > 0, side == game.scoring.server, !game.scoring.serveFromRight {
      result.faceAdCourt(game:game,side:side)
    }
    return result
  }

  private mutating func sampleAnatomical(game: PracticeEngine, side: Int, hit: Bool, dt: Double, reduceMotion: Bool) -> AthletePose {
    let pickup = !reduceMotion && game.demo == nil ? anticipatedPickup(game:game,side:side) : nil
    // The computer has no guided receive mark. On a lateral pass Raúl
    // must start opening the arms while the feet are still moving.
    let player = game.players[side]
    // A deep reply to a net attack can start with a compact two-handed
    // block. Both hands need the same moving target through the last stride.
    let compactPass = swing.stance == .backhand && game.flight?.stroke == .volley
      && game.attacking[1-side] && strokeRead?.compact == true
    let lateralPass = model == .raul && side == 1 && !game.settings.local
      && player.kind.strokeStyle == .groundstroke && abs(player.velocity.x) > 1.8
      && strokeRead?.serial == game.contactSerial && (strokeRead?.compact == false || compactPass)
      && player.netEffort == nil && player.receiveFlight == nil && game.flight.map {
        $0.hitter != side && ($0.stroke == .volley || $0.stroke == .overhead)
          && !$0.defendedAttack && $0.rallyDive == nil && $0.fault == nil
          && $0.progress >= 0.8 && player.destination == $0.contact
      } == true
    let raw = sampleMotion(game:game,side:side,hit:hit,dt:dt,reduceMotion:reduceMotion,
                           pickup:pickup,lateralPass:lateralPass)
    if hit || game.phase != .live || reduceMotion {
      netRelease = hit && model.usesFittedStance && (raw.saraVolley || raw.saraSmash)
        ? (game.time,swing.recoveryDuration) : nil
    }
    guard !reduceMotion, game.demo == nil, dt > 0, dt <= 0.05,
          game.phase == .live || game.isResolvingPoint || game.servePreparation?.isTossing == true else {
      lastMatchPose = nil
      return raw
    }
    // A late, grounded save may move the target hip more than half a
    // metre. Spread that reach over the remaining ticks instead of treating
    // it as a camera cut. Full dives have their own flight and landing.
    let chase: Float? = (pickup ?? game.players[side].netEffort).flatMap { effort in
      guard model.usesSharedCourtRig, effort.stroke == .dive, effort.afterBounce == true,
            effort.fullExtension != true, effort.serial == game.contactSerial,
            game.time < effort.impactTime else { return nil }
      return Float(effort.impactTime-game.time)-(pickup == nil ? 0 : Float(PointReplay.tick))
    }
    let reachFraction = chase.map { min(1,2*Float(dt)/($0+Float(dt))) }
    var result = raw
    defer { lastMatchPose = result }
    // A seek or skipped interval can span the entire landing. A one-tick
    // speed limit against that stale pose would leave both shoes in the air.
    guard let prior = lastMatchPose,
          !model.isWoman || prior.sampleTime.map({ game.time >= $0 && game.time-$0 <= 0.05 }) == true,
          !hit, raw.walkWeight == 0, prior.walkWeight == 0,
          (chase != nil || simd_distance(raw[.rightHip],prior[.rightHip]) < 0.55) else {
      result.fitMatchLimbs()
      return result
    }

    // When a chase becomes a miss the predicted shot disappears immediately.
    // Carry the loaded body out of that pose instead of snapping upright.
    let delta = Float(dt)
    let run = Float(game.players[side].velocity.length)
    let head = simd_distance(raw[.head],prior[.head])
    let hip = simd_distance(raw[.rightHip],prior[.rightHip])
    let speed = max(head,hip)/delta
    let effort = max(raw.airborneReach,raw.serviceArmWeight)
    let base = min(8.4,3.6 + run + 2.5*effort + 2*raw.diveWeight)
    let bodyAmount = min(1,base/max(0.001,speed))
    // Preserve the final approach and the measured strike. On release limit
    // hand travel in shoulder space so a running player can keep moving.
    let hand = raw[.grip]-raw[.rightShoulder]
    let previous = prior[.grip]-prior[.rightShoulder]
    let wristSpeed = simd_distance(hand,previous)/delta
    let forearm = raw[.rightElbow]-raw[.rightShoulder]
    let oldArm = prior[.rightElbow]-prior[.rightShoulder]
    let elbowSpeed = simd_distance(forearm,oldArm)/delta
    let limit = 7.8 + 5.2*max(raw.contactWeight,prior.contactWeight)
    var amount = min(bodyAmount,limit/max(0.001,wristSpeed))
    let elbowLimit = 6.4 + 4.5*max(raw.contactWeight,raw.serviceArmWeight)
    amount = min(amount,elbowLimit/max(0.001,elbowSpeed))
    if swing.timeAfterContact == nil {
      // Let the backhand open throughout a guided slice return. Waiting
      // for the final three ticks concentrates the shoulder turn at impact.
      let runningSlice = model.isWoman && raw.saraTouch && raw.supportGrip > 0.5
        && game.flight?.serve == true && game.players[side].receiveFlight == game.contactSerial
      // A descending lob can reverse the runner as the forehand opens.
      // Let the grip travel with the turn before the last few ticks.
      let lobDrive = game.settings.surface == .clay && raw.saraGroundstroke && swing.stance == .forehand && game.flight?.stroke == .lob
        && game.players[side].receiveFlight == game.contactSerial
      // Release the lag over the final stride. Waiting for the last
      // two ticks here would put both the shoulder and grip into a rush.
      let lock = reachFraction ?? (lateralPass
        ? ramp(-Float(swing.timeUntilContact ?? 1),-0.115,-0.01)
        : ramp(raw.contactWeight,runningSlice || lobDrive ? 0.04 : 0.64,1))
      amount += (1-amount)*lock
    }
    // A low running volley finishes as the arm swing resumes. Carry both
    // hands in shoulder space across that handoff, then release the lag.
    if model.usesSharedCourtRig, let pass = game.flight, pass.stroke == .volley, pass.hitter == side,
       let strike = pass.strikeOrigin, strike.y < 0.85, pass.elapsed > 0.15, pass.elapsed < 0.47 {
      let age = Float(pass.elapsed)
      let blend = ramp(age,0.15,0.24)*(1-ramp(age,0.35,0.47))*ramp(run,0.9,2.1)
      amount = min(amount,1-blend*exp(-delta*39))
    }
    // The next ball can already be in flight when the volley or smash
    // finishes. Ease both arms across that switch on the hitter's clock,
    // without holding back the running stride or the next strike.
    if let release = netRelease {
      let t = Float(game.time-release.impact-release.duration)
      let carry = ramp(t,-0.080,-0.025)*(1-ramp(t,0.045,0.125))
      amount = min(amount,1-carry*(1-raw.contactWeight)*exp(-delta*42))
    }
    if amount < 1 {
      let carried = prior.blended(to:raw,by:amount)
      // A quick wrist change must not delay the chest and then force it
      // to catch up at impact. Transport each arm with its own shoulder.
      let trunk = max(amount,bodyAmount)
      result = prior.blended(to:raw,by:trunk)
      result.sampleTime = raw.sampleTime
      result.wideServePickup = raw.wideServePickup
      result.contactWeight = raw.contactWeight
      result.plantedFoot = raw.plantedFoot
      let shift = result[.rightShoulder]-carried[.rightShoulder]
      for joint: BodyJoint in [.rightElbow,.grip,.strings,.racketEdge] { result[joint] = carried[joint]+shift }
      let free = result[.leftShoulder]-carried[.leftShoulder]
      result[.leftElbow] = carried[.leftElbow]+free
      result[.leftHand] = carried[.leftHand]+free+(shift-free)*carried.supportGrip
      result.supportGrip = carried.supportGrip
      result.floorBrace = carried.floorBrace
    }
    // A shoulder-space filter alone can add the entire running stride
    // to the wrist's travel. Ease both arms in court space on a low
    // block, releasing them as the racket locks onto the incoming ball.
    if model.usesSharedCourtRig, swing.timeAfterContact == nil {
      if game.settings.surface == .hard, raw.saraVolley, raw.lowBlock {
        let travel = simd_distance(result[.grip],prior[.grip])
        let weight = (1-ramp(raw.contactWeight,0.12,0.9))*max(0,1-8.5*delta/max(0.001,travel))
        let offset = (prior[.grip]-result[.grip])*weight
        for joint: BodyJoint in [.grip,.strings,.racketEdge] { result[joint] += offset }
        result[.rightElbow] += (prior[.rightElbow]-result[.rightElbow])*weight
        let free = simd_distance(result[.leftHand],prior[.leftHand])
        let ease = (1-ramp(raw.contactWeight,0.12,0.9))*max(0,1-8.6*delta/max(0.001,free))
        for joint: BodyJoint in [.leftHand,.leftElbow] { result[joint] += (prior[joint]-result[joint])*ease }
      }
      // The counterbalancing elbow can overtake the wrist as the
      // player reverses under a lob. Carry the whole free arm together.
      if raw.saraForehand, game.players[side].receiveFlight == game.contactSerial,
         game.settings.surface == .clay, game.flight?.stroke == .lob {
        let travel = max(simd_distance(result[.leftElbow],prior[.leftElbow]),simd_distance(result[.leftHand],prior[.leftHand]))
        let weight = (1-ramp(raw.contactWeight,0.3,0.95))*max(0,1-8.9*delta/max(0.001,travel))
        for joint: BodyJoint in [.leftHand,.leftElbow] { result[joint] += (prior[joint]-result[joint])*weight }
      }
    }
    if raw.wideServePickup, let pickup, let chase {
      // On the backhand the two hands must cross together. Carry
      // the turn over the loaded leg and let the arms finish opening
      // as the runner brakes, leaving the landing on its own clock.
      let across = vector(pickup.target-pickup.from.world()).x*(side == 0 ? -1 : 1)
      let transfer = ramp(across,0.35,0.95)*ramp(chase,0.025,0.105)
      let step = max(simd_distance(result[.leftElbow],prior[.leftElbow]),
                     simd_distance(result[.rightElbow],prior[.rightElbow]))
      let carrySpeed: Float = game.settings.surface == .clay ? 7.25 : 10.35
      let weight = transfer*(1-min(1,carrySpeed*delta/max(0.001,step)))
      if weight > 0 {
        let carried = prior.blended(to:result,by:1-weight)
        for joint: BodyJoint in [.head,.leftShoulder,.rightShoulder,.leftElbow,.rightElbow,
                                 .leftHand,.grip,.strings,.racketEdge] { result[joint] = carried[joint] }
        // Keep the belt under the turning chest. The hip leads by a
        // small amount, then the supporting ankle sets the knee bend.
        for joint: BodyJoint in [.leftHip,.rightHip,.leftKnee,.rightKnee] {
          result[joint] += (carried[joint]-result[joint])*0.45
        }
        result.supportGrip = carried.supportGrip
      }
    }
    // Keep the feet moving through a lob redirect. Let the long stride
    // close progressively as the lead shoe descends, without delaying
    // its vertical motion or shifting the midpoint of the pair.
    var gather = CourtPoint3D.zero
    if model.isWoman, let lob = game.flight, lob.netExchangeLob, lob.hitter != side,
       lob.elapsed < 0.10, raw.plantedFoot == nil, prior.plantedFoot == nil {
      let gap = raw[.leftShoe]-raw[.rightShoe]
      let old = prior[.leftShoe]-prior[.rightShoe]
      let span = hypot(old.x,old.z)
      let pace = -2.6+10*ramp(Float(lob.elapsed)+delta,0,0.063)
      let contraction = span-hypot(gap.x,gap.z)
      let closing = max(0,contraction-max(0,pace)*delta)-min(0,pace)*delta*ramp(contraction,0.04,0.12)
      let free = ramp(min(raw[.leftShoe].y,raw[.rightShoe].y)-0.06-0.14*sin(raw.heelPitch),0,0.025)
      let reach = ramp(span,0.58,0.80)
      let axis = CourtPoint3D(old.x,0,old.z)/max(span,0.001)
      let slip = old-gap-axis*contraction
      let turn = ramp(contraction,0.05,0.12)
      gather = (axis*closing+CourtPoint3D(slip.x,0,slip.z)*turn)*(0.5*free*reach)
    }
    // A high, rolled heel swings under the knee before the next plant.
    // Limit its speed on the approach and ease out over the first stride
    // after the racket has returned to ready.
    var volley: Float = 0
    if model.usesSharedCourtRig {
      if raw.saraVolley { volley = 1-ramp(Float(swing.timeAfterContact ?? 0),0.16,0.28) }
      if let pass = game.flight, pass.hitter == side, pass.stroke == .volley, let strike = pass.strikeOrigin {
        volley = max(volley,0.52*(1-ramp(strike.y,0.65,0.95))*(1-ramp(Float(pass.elapsed),0.36,0.47)))
      }
      volley *= ramp(feet.runBlend,0.5,0.9)
    }
    let grassDrive = raw.saraGroundstroke && swing.stance == .forehand && game.settings.surface == .grass
    for i in 0...1 {
      let shoe: BodyJoint = i == 0 ? .leftShoe : .rightShoe
      let step = raw[shoe]-prior[shoe]+(i == 0 ? gather : -gather)
      let lifted = ramp(prior[shoe].y-0.06-0.14*sin(prior.heelPitch),0.03,0.08)
      let recovery = volley*lifted*ramp(raw.footRoll[i],0.22,0.48)
      // The outside foot follows the shoulders into the lunge. Let it
      // accelerate through the step without overtaking the moving hips.
      var pace = 7.2+run-2.45*recovery
      if raw.wideServePickup && game.settings.surface == .clay {
        // Once the knee has crossed, let the landing shoe catch up
        // with the hip before the trailing toe leaves the clay.
        pace = 7.2+1.2*(1-ramp(chase ?? 1,0.105,0.145))
      }
      // On grass, brake the loaded sole through the follow-through.
      // Let it gather as the heel lifts and the recovery stride begins.
      if grassDrive, let elapsed = swing.timeAfterContact, elapsed < 0.27, raw.diveWeight == 0 {
        let low = 1-ramp(raw[shoe].y-0.06-0.14*sin(raw.heelPitch),0.004,0.024)
        pace -= (pace-3.1)*low*(1-ramp(Float(elapsed),0.13,0.27))
      }
      // Brake the loaded foot as the player recovers from a low block.
      // Leave the airborne step free to swing through.
      if model.usesSharedCourtRig, game.settings.surface == .hard, let pass = game.flight, pass.hitter == side,
         pass.stroke == .volley, let strike = pass.strikeOrigin, strike.y < 0.85, pass.elapsed < 0.42 {
        let low = 1-ramp(prior[shoe].y-0.06-0.14*sin(prior.heelPitch),0.015,0.05)
        pace -= (pace-2.4)*low*ramp(Float(pass.elapsed),0.1,0.18)*(1-ramp(Float(pass.elapsed),0.32,0.42))
      }
      let travel = max(pace*delta,simd_length(step)*(reachFraction ?? 0))
      result[shoe] = raw.plantedFoot == i ? raw[shoe] :
        prior[shoe]+step*min(1,travel/max(0.0001,simd_length(step)))
    }
    // Under a descending lob or on a running grass drive, one foot
    // can already be planted while the other crosses the court. Roll it
    // off the ground, easing it back down as the weight transfers.
    if model.isWoman, raw.saraGroundstroke, let pass = game.flight,
       pass.stroke == .lob || (grassDrive && pass.stroke == .groundstroke),
       pass.hitter != side, pass.progress >= 0.8,
       game.players[side].receiveFlight == game.contactSerial, raw.diveWeight == 0 {
      let floor = 0.06 + 0.14*sin(result.heelPitch)
      for i in 0...1 where raw.plantedFoot != i {
        let foot: BodyJoint = i == 0 ? .leftShoe : .rightShoe
        let other: BodyJoint = i == 0 ? .rightShoe : .leftShoe
        let change = result[foot]-prior[foot]
        let travel = ramp(hypot(change.x,change.z)/delta,2.0,6.0)
        let supported = 1-ramp(result[other].y-floor,0.004,0.032)
        let lift = min(0.045,max(0,floor+0.045-result[foot].y))*travel*supported
        result[foot].y += min(lift,max(0,prior[foot].y+2.2*delta-result[foot].y))
      }
    }
    result.fitMatchLimbs()
    if model.usesFittedStance || model == .raul || model.usesMensCourtFit, raw.diveWeight > 0, let elapsed = swing.timeAfterContact,
       elapsed > 0.07, elapsed < 0.20 {
      // Settle only the racket arm as the opposite palm takes the landing.
      // Keep the original pose in lastMatchPose so the loaded hand, torso
      // and subsequent swings never inherit the racket's half-tick lag.
      let t = Float(elapsed)
      let brace = ramp(t,0.070,0.115)*(1-ramp(t,0.150,0.200))
      let carried = prior.blended(to:result,by:1-brace*min(0.5,Float(PointReplay.tick)*0.5/delta))
      let shift = result[.rightShoulder]-carried[.rightShoulder]
      var landing = result
      for joint: BodyJoint in [.rightElbow,.grip,.strings,.racketEdge] { landing[joint] = carried[joint]+shift }
      return landing
    }
    return result
  }

  private static let pickupLead = 0.14
  // Prepare earlier for the sliding plant on clay. On grass and hard
  // courts an early weight transfer can drag the shoe on the next step.
  private static func returnLead(_ surface: CourtSurface) -> Double {
    surface == .clay ? 0.45 : 0.30
  }
  private static let lateSaveWindow = 0.08

  // Read a late defensive reach while there is still time to sink into the
  // last stride. Advance only the runner on a copy, leaving the ball and
  // the actual decision to commit to the save on the match clock.
  // Replaying a recorded rally can supply a known pickup. Its windup
  // must follow the original contact clock even if live tactics change.
  var recordedPickups: [Int:NetEffort] = [:]

  private func anticipatedPickup(game: PracticeEngine, side: Int) -> NetEffort? {
    // On a wide serve a guided receiver can still be setting up a normal
    // return when the final running step becomes a grounded save. Read the
    // same decision ahead on a copy so the stance can open in time.
    if model.usesSharedCourtRig, game.phase == .live, side == 0 || game.settings.local,
       var serve = game.flight, serve.serve, serve.hitter != side, serve.fault == nil,
       serve.time(at:1)-serve.elapsed < Self.returnLead(game.settings.surface), game.players[side].receiveFlight == game.contactSerial {
      if let active = game.players[side].netEffort {
        return active.serial == game.contactSerial && active.stroke == .dive &&
          active.afterBounce == true && active.fullExtension != true ? active : nil
      }
      guard game.contactWindow(side) == nil else { return nil }
      if let pickup = recordedPickups[game.contactSerial] { return pickup }
      var runner = game
      while serve.elapsed < serve.time(at:1) {
        runner.time += PointReplay.tick
        runner.attemptRunningDive(side,incoming:serve,guided:true)
        if let effort = runner.players[side].netEffort { return effort }
        runner.updateFootwork(PointReplay.tick,humanReceiver:side,only:side)
        serve.elapsed += PointReplay.tick
        runner.flight = serve
      }
      return nil
    }
    guard side == 1, model.isWoman, game.phase == .live, !game.settings.local,
          var shot = game.flight, shot.defendedAttack, shot.time(at:1)-shot.elapsed < Self.pickupLead else { return nil }
    if let active = game.players[side].netEffort {
      return active.serial == game.contactSerial && active.stroke == .dive && active.afterBounce == true &&
        active.fullExtension != true &&
        active.impactTime-active.startTime < Self.lateSaveWindow ? active : nil
    }
    if let pickup = recordedPickups[game.contactSerial], pickup.impactTime-pickup.startTime < Self.lateSaveWindow {
      return pickup
    }
    var forecast = game
    while shot.elapsed < shot.time(at:1) {
      forecast.time += PointReplay.tick
      forecast.defendNetAttack(shot)
      if let effort = forecast.players[side].netEffort {
        return effort.impactTime-effort.startTime < Self.lateSaveWindow ? effort : nil
      }
      forecast.updateFootwork(PointReplay.tick,only:side)
      shot.elapsed += PointReplay.tick
    }
    return nil
  }

  // Use the same order as the match clock, advancing the receiver
  // before testing the swept contact window. Only the copy moves.
  private func movingInterception(_ game: PracticeEngine, flight: BallFlight,
                                  side: Int, ticks: Int, lowVolley: Bool = false) -> Double? {
    var runner = game
    var ball = flight
    for _ in 0..<ticks {
      if ball.progress >= 1 { break }
      let before = ball.progress
      runner.time += PointReplay.tick
      runner.updateFootwork(PointReplay.tick,humanReceiver:side,only:side)
      ball.elapsed += PointReplay.tick
      runner.flight = ball
      if let pass = runner.contactWindow(side,after:before),
         ball.progress+0.000001 >= pass.entry {
        if lowVolley {
          guard pass.volley, !pass.overhead, BallContactWindow.inServiceBox(runner.players[side].pos,side:side)
          else { return nil }
          return min(ball.progress,pass.exit)
        }
        return !pass.volley && pass.netStroke == nil ? ball.progress : nil
      }
    }
    return nil
  }

  private mutating func sampleMotion(game: PracticeEngine, side: Int, hit: Bool, dt: Double, reduceMotion: Bool,
                                     pickup earlyPickup: NetEffort?, lateralPass: Bool) -> AthletePose {
    let player = game.players[side]
    let fitted = game.demo == nil && !reduceMotion
    var centre = position(player.pos.world())
    let velocity = vector(player.velocity.world())
    if let prior = lastVelocity, dt > 0 {
      let change = (velocity-prior)/Float(dt)
      // A remote update or a point ending can stop the root in one sample.
      let load = change*min(1,16/max(0.001,simd_length(change)))
      acceleration += (load-acceleration)*(1-exp(-Float(dt)*13))
    }
    lastVelocity = velocity
    let sign: Float = side == 0 ? 1 : -1
    let up = CourtPoint3D(0, 1, 0), right = CourtPoint3D(sign, 0, 0)
    let forward = CourtPoint3D(0, 0, -sign)
    func local(_ x: Float, _ h: Float, _ depth: Float) -> CourtPoint3D {
      centre + right * x + up * h + forward * depth
    }
    var style = player.kind.strokeStyle
    var plantedLob = false
    var lowBlock = false
    var arrival: Double?
    var target: CourtPoint3D?
    var runningSmash = false
    var approach: ApproachRead?
    var movingBackhand = false
    var movingRebound: (point: CourtPoint3D, remaining: Float)?
    let service = game.servePreparation.flatMap { $0.server == side ? $0 : nil }
    // Swift debug builds reserve space for every branch of this pose solver.
    // Keep prediction, racket motion and the final arm solve in separate stack
    // frames so the first sample also fits during SwiftUI match presentation.
    @inline(never) func readIncomingFlight() {
      if let flight = game.flight, flight.hitter != side, game.phase == .live,
        flight.power == nil,
        !(side == 1 && (flight.opponentError == .unreachable || flight.dropReachable == false)) {
        var window = game.contactWindow(side)
        // On a running slice the moving receiver can intercept the serve
        // before the ball reaches the end of its flight. Read that tick
        // now so the wrist does not overshoot and snap back at impact.
        if fitted, model.isWoman, side == 0 || game.settings.local, style == .slice, flight.serve, flight.fault == nil,
           player.receiveFlight == game.contactSerial, player.netEffort == nil, earlyPickup == nil,
           player.velocity.length > 1.8, flight.time(at:1)-flight.elapsed < 0.24 {
          if let phase = movingInterception(game,flight:flight,side:side,ticks:30) {
            window = BallContactWindow(entry:phase,exit:phase,volley:false)
          }
        }
        // A low, wide pass can enter volley range only at the end of the run.
        // Read the interception at the advancing feet, before the arm has
        // to drop from the ready position to below the knee.
        if fitted, model.usesSharedCourtRig, side == 0, game.attacking[side], player.velocity.y < -1,
           (!BallContactWindow.inServiceBox(player.pos,side:side) || window == nil),
           player.receiveFlight == game.contactSerial,
           player.netEffort == nil, flight.rallyDive == nil, !flight.serve, flight.fault == nil,
           flight.progress < 0.76, flight.progress > 0.44 {
          var runner = game
          var ball = flight
          for _ in 0..<24 {
            runner.time += PointReplay.tick
            runner.updateFootwork(PointReplay.tick,humanReceiver:side,only:side)
            ball.elapsed += PointReplay.tick
            let feet = runner.players[side].pos
            if let pass = BallContactWindow.volley(flight:flight,player:feet,side:side),
               ball.progress >= pass.entry {
              let phase = min(ball.progress,pass.exit)
              let target = ball.worldBall(at:phase)
              if target.y < 0.8, abs(Double(target.x)-feet.x) > 0.40 {
                window = BallContactWindow(entry:phase,exit:pass.exit,volley:true)
              }
              break
            }
            if ball.progress >= 0.76 { break }
          }
        }
        // Crossing the service line changes the playable window. Read a
        // low block at the advancing feet so the handle does not jump to
        // a new height when the runner steps inside the box.
        if fitted, model.usesSharedCourtRig, side == 0, game.attacking[side], player.receiveFlight == game.contactSerial,
           let pass = window, pass.volley, !pass.overhead, player.netEffort == nil, !flight.serve, flight.rallyDive == nil,
           player.velocity.y < 0, flight.worldBall(at:pass.entry).y < 0.63,
           flight.time(at:pass.entry)-flight.elapsed < (game.settings.surface == .hard ? 0.165 : 0.15),
           let phase = movingInterception(game,flight:flight,side:side,ticks:game.settings.surface == .hard ? 22 : 20,lowVolley:true) {
          lowBlock = true
          window = BallContactWindow(entry:phase,exit:phase,volley:true)
        }
        // A lateral run can enter volley range on the very tick of impact.
        // Read the incoming pass at the intended stopping place while the
        // feet close the gap. This prediction affects only stroke preparation.
        if fitted && model.usesSharedCourtRig && window == nil && player.netEffort == nil && flight.rallyDive == nil,
           !flight.serve, flight.fault == nil, BallContactWindow.inServiceBox(player.pos,side:side),
           player.velocity.length > 1, let pass = BallContactWindow.volley(flight:flight,player:player.destination,side:side),
           flight.progress <= pass.exit {
          let depth = flight.landing.y-flight.launchPosition.y
          let crossing = clamp(0.8*(player.pos.y-flight.launchPosition.y)/depth,pass.entry,pass.exit)
          let time = flight.time(at:crossing)-flight.elapsed
          let gap = player.pos.distance(to:player.destination)
          let reach = game.runningReach(side,toward:player.destination,in:max(0,time))
          // Only the high reflex volley needs this early turn. On lower
          // passes the ordinary approach keeps the lead foot grounded.
          let height = flight.worldBall(at:crossing).y
          if height >= 1.65 && height < 2.13 && time > -0.04 && time < 0.32 && gap <= reach+1.05 {
            window = BallContactWindow(entry:crossing,exit:pass.exit,volley:true)
          }
        }
        if fitted && model.usesSharedCourtRig && player.netEffort == nil && flight.rallyDive == nil,
           window?.overhead != true, (game.attacking[side] || BallContactWindow.inServiceBox(player.pos,side:side)),
           let lob = BallContactWindow.overhead(flight:flight,player:player.destination,side:side),
           lob.entry > flight.progress, flight.time(at:lob.entry)-flight.elapsed < 1.15 {
          // Read a reachable lob at the planned stopping point. Waiting for
          // the current shoes to enter the window leaves no time to turn.
          let remaining = flight.time(at:lob.entry)-flight.elapsed
          let travel = game.runningReach(side,toward:player.destination,in:remaining)
          if player.pos.distance(to:player.destination) <= travel+0.36 { window = lob }
        }
        // Inside the box a closing runner can turn a low volley into an
        // overhead, or intercept a pass a tick before the stationary read.
        // Mirror the match clock on a copy, using the previous ball phase
        // with the next foot position. Scheduled dives and jumps use
        // their own contact clocks.
        if fitted, model.usesSharedCourtRig, side == 0, player.receiveFlight == game.contactSerial,
           player.netEffort == nil, flight.rallyDive == nil, !flight.serve, flight.fault == nil,
           BallContactWindow.inServiceBox(player.pos,side:side), flight.progress > 0.47, flight.progress < 0.8,
           player.velocity.length > 1.8, flight.kind == .lob || (game.attacking[side] && abs(player.velocity.x) > 2) {
          var runner = game
          var ball = flight
          for _ in 0..<(flight.kind == .lob ? 39 : 16) {
            runner.time += PointReplay.tick
            runner.updateFootwork(PointReplay.tick,humanReceiver:side,only:side)
            let feet = runner.players[side].pos
            let before = ball.progress
            ball.elapsed += PointReplay.tick
            runner.flight = ball
            if feet.distance(to:ball.courtPosition(at:ball.progress)) < 1.3,
               let pass = BallContactWindow.netOpportunity(flight:ball,player:feet,side:side,after:before),
               pass.reachable, ball.progress + 0.000001 >= pass.entry {
              let phase = min(ball.progress,pass.exit)
              let target = ball.worldBall(at:phase)
              // Leave a lob directly above the feet to the full turn.
              // Only reach early for a low pass outside the body.
              if (pass.netStroke == .overhead && flight.kind == .lob && target.y < 2.3
                  && feet.y-Double(target.z) > 0.10)
                || (pass.netStroke == .volley && flight.kind != .lob && target.y < 0.85
                  && abs(Double(target.x)-feet.x) > 0.40) {
                runningSmash = pass.overhead
                window = BallContactWindow(entry:phase,exit:phase,volley:true,overhead:pass.overhead)
              }
              break
            }
            if ball.progress >= 0.8 { break }
          }
        }
        // Read the first playable rebound on moving feet. A retreating
        // player needs the early hand guide. A lateral pass only needs the
        // last part of the stride, after the turn and plant are established.
        let retreat = model.isWoman && side == 1 && !game.settings.local && flight.stroke == .volley
          && !flight.defendedAttack && flight.fault == nil && flight.progress >= 0.8
          && flight.rallyDive == nil && player.netEffort == nil && player.receiveFlight == nil
          && player.velocity.y < 0 && player.velocity.length > 1.8 && player.destination == flight.contact
        let readBackhand = model == .raul && window == nil && !flight.defendedAttack && !lateralPass
        let movingDrive = readBackhand && side == 1 && !game.settings.local
          && (flight.stroke == .groundstroke || flight.stroke == .volley)
          && flight.progress >= 0.8 && flight.fault == nil
          && style == .groundstroke && player.netEffort == nil && flight.rallyDive == nil
          && player.velocity.length > 1.8 && player.destination == flight.contact
        if fitted, retreat || lateralPass || movingDrive, window?.volley != true {
          var runner = game
          var ball = flight
          for step in 1...(retreat ? 20 : 10) {
            runner.time += PointReplay.tick
            runner.updateFootwork(PointReplay.tick,only:side)
            ball.elapsed += PointReplay.tick
            if let moving = BallContactWindow.groundstroke(flight:flight,player:runner.players[side].pos),
               ball.progress + 0.000001 >= moving.entry {
              if movingDrive {
                // On a deep two-handed return the runner can enter the
                // receive circle on the impact tick. Begin lowering both
                // hands toward that actual intercept before the final step.
                guard game.rallyDriveStance(side,incoming:flight,contact:ball.worldBall(at:ball.progress),
                  arrival:Double(step)*PointReplay.tick) == .backhand else { break }
                movingBackhand = true
              }
              if retreat {
                movingRebound = (position(ball.worldBall(at:ball.progress)),Float(Double(step)*PointReplay.tick))
              }
              // Keep the braking step intact. The hands track the rebound
              // first, then the trunk follows for the final 90 ms.
              if step <= 11 { window = BallContactWindow(entry:ball.progress,exit:moving.exit,volley:false) }
              break
            }
            if ball.progress >= 1 { break }
          }
        }
        if let dive = flight.rallyDive {
          // Read the interception while the outside foot is still on the court.
          // The run-up and the airborne reach prepare the same defensive lob.
          target = position(flight.worldBall(at:dive.progress))
          arrival = max(0,flight.time(at:dive.progress)-flight.elapsed)
          style = .lob
        } else if flight.fault == nil || window != nil {
          var phase = max(flight.progress, window?.entry ?? 1)
          if fitted, model.isWoman, game.demo == nil, style == .groundstroke,
             flight.stroke == .lob, !flight.serve, flight.fault == nil, flight.progress >= 0.8,
             player.receiveFlight == game.contactSerial, player.netEffort == nil,
             window?.volley != true, (side == 0 || game.settings.local) {
            // A runner can brake past the mark on a lob and reverse
            // through the usual running-speed threshold just before the
            // rebound. Read the moving contact on both sides of that turn.
            phase = movingInterception(game,flight:flight,side:side,ticks:26) ?? phase
          } else if game.demo == nil, player.receiveFlight == game.contactSerial,
             player.velocity.length > 1.8, player.netEffort == nil, !flight.serve,
             window?.volley != true, flight.fault == nil {
            // Read the rebound from the runner’s moving feet. A stationary
            // contact window first appears halfway through the unit turn.
            let latest = phase
            let distance = player.pos.distance(to:player.destination)
            if distance > 0.02 {
              var lo = max(flight.progress,0.8), hi = latest
              for _ in 0..<8 {
                let at = (lo+hi)/2
                let travel = game.runningReach(side,toward:player.destination,in:max(0,flight.time(at:at)-flight.elapsed))
                let u = min(1,travel/distance)
                let feet = Vec(x:player.pos.x+(player.destination.x-player.pos.x)*u,
                               y:player.pos.y+(player.destination.y-player.pos.y)*u)
                if let window = BallContactWindow.groundstroke(flight:flight,player:feet), window.entry <= at {
                  hi = at
                } else { lo = at }
              }
              phase = hi
            }
          }
          if window?.volley == true { style = window?.overhead == true ? .overhead : .volley }
          let timedDrive = style == .groundstroke && fitted
          if let window, (style == .volley || style == .slice || timedDrive), dt > 0 {
            // The match tests the contact window once per tick. Aim at the
            // same sample as the outgoing ball to avoid pulling the racket
            // back to a later point on a fast incoming flight.
            let until = max(0,flight.time(at:phase)-flight.elapsed)
            let ticks = ceil(max(0,until/dt-0.000001))
            var projected = flight
            projected.elapsed += ticks*dt
            phase = window.volley ? min(window.exit,projected.progress) : projected.progress
          }
          // A reachable net defense is already committed to a lob. Prepare
          // the lift on the same rebound tick as the incoming groundstroke
          // instead of changing the entire swing when the ball is struck.
          if fitted, model.isWoman, side == 1, !game.settings.local, flight.defendedAttack,
             game.queuedPower == nil, player.netEffort == nil, earlyPickup == nil, window?.volley == false,
             player.destination.distance(to:flight.contact) <= PracticeEngine.contactRadius {
            plantedLob = true
            style = .lob
          }
          arrival = max(0, flight.time(at: phase) - flight.elapsed)
          if side == 0, let assist = game.assist {
            phase = assist.impactProgress
            arrival = max(0, assist.travelTime - assist.elapsed)
            style = assist.power == .overhead && assist.setup != true ? .overhead : .groundstroke
          }
          target = position(flight.worldBall(at: phase))
          if let setup = flight.driveSetup, style == .groundstroke, player.netEffort == nil,
             earlyPickup == nil, window?.volley != true, game.assist == nil {
            // The reach window under the runner's current feet can be a
            // different stroke. Turn and load for the scheduled rebound.
            let remaining = max(0,flight.time(at:setup.progress)-flight.elapsed)
            let point = position(flight.worldBall(at:max(setup.progress,flight.progress)))
            // On a last-ditch diagonal the runner is still braking at
            // impact. Plant over the reachable spot instead of snapping
            // the hips to a mark the feet have not reached.
            let mark = position(setup.mark.world())
            let stride = mark-centre
            let shortfall = min(0.22,Float(setup.brakingDelay)*2)
            let base = mark-stride*min(1,shortfall/max(0.001,simd_length(stride)))
            let read = ApproachRead(serial:game.contactSerial,impact:game.time+remaining,
              strike:point,runner:base,stance:setup.stance,
              lead:setup.stance == .forehand ? -1 : 1,baseline:true)
            approachRead = read
            approach = read
            target = point
            arrival = remaining
          } else if fitted, style == .groundstroke, !flight.serve, flight.fault == nil,
             flight.stroke == .groundstroke, !flight.defendedAttack, flight.rallyDive == nil,
             game.assist == nil, player.netEffort == nil, earlyPickup == nil,
             let read = readApproach(game,flight:flight,side:side,dt:dt) {
            approach = read
            arrival = max(0,read.impact-game.time)
            target = read.strike
          }
        }
      }
    }
    readIncomingFlight()
    if let effort = player.netEffort, effort.stroke == .jumpLob, effort.serial == game.contactSerial {
      arrival = max(0, effort.impactTime-game.time)
      style = .lob
      target = position(effort.target)
    }
    if let elapsed = service?.tossElapsed {
      arrival = max(0, ServePreparation.tossDuration - elapsed)
      style = .serve
      target = position(serviceImpact(at: player.pos, side: side, explosive: game.queuedPower == .ace,leftHanded:model.leftHanded))
    }
    // A missed ball must pass the runner. Only prepare a reach the athlete could make.
    if let goal = target, let remaining = arrival {
      let horizontal = hypot(goal.x - centre.x, goal.z - centre.z)
      let travel = remaining*MatchPace.run.upperBound
      // On an angled rebound the ball reaches the strings to one side of
      // yellow. Start the adjustment when the stance mark is reachable too.
      let canSetFeet = game.flight.map { $0.fault == nil && !($0.serve) &&
        player.pos.distance(to:$0.contact) <= 1.35+travel } ?? false
      if horizontal > 1.40+Float(travel) && !canSetFeet { target = nil; arrival = nil }
    }
    // A net defense is scheduled before the flight advances this tick.
    // Read the same rebound clock until the measured strike takes over.
    if let reach = earlyPickup {
      target = position(reach.target)
      arrival = max(0,reach.impactTime-game.time-PointReplay.tick)
      style = .lob
    }
    let oldFollow = swing.timeAfterContact != nil
    if hit, let outgoing = game.flight {
      hitPoint = position(outgoing.strikeOrigin ?? game.worldBall)
      let defensive = outgoing.contactQuality == .diving || player.netEffort?.stroke.extended == true
        || outgoing.power != nil || game.attacking[1-side]
      let stance = outgoing.rallyDriveStance ?? StrokeAnimation.baselineStance(
        ballX:Double((outgoing.strikeOrigin ?? game.worldBall).x),
        playerX:player.pos.x,courtSide:side,leftHanded:model.leftHanded,style:outgoing.stroke,defensive:defensive)
      let prepared = approachRead.flatMap { read in
        fitted && read.serial == game.contactSerial-1 && outgoing.stroke == .groundstroke
          && outgoing.power == nil && abs(read.impact-game.time) < 0.09 ? read.stance : nil
      }
      swing.hit(style:outgoing.stroke,stance:outgoing.insideOutForehand == true ? .forehand : prepared ?? stance)
      transitionStart = nil
    }
    let lateral = Double(((target ?? position(game.worldBall)).x - centre.x) * sign)
    // The runner may be on the other side of the incoming ball when
    // preparation starts. Choose the wing at the intended landing step.
    let runningReturn = fitted && style == .groundstroke && player.netEffort == nil
      && game.flight?.serve == false && game.flight?.rallyDive == nil
      && game.contactGuide(side).map { player.destination.distance(to:$0) < PracticeEngine.contactRadius+0.18 } == true
    // The shot decision lives in world coordinates. Undo the left-handed
    // pose reflection once, before sharing the read with the impact path.
    let driveStance = target.flatMap { point -> StrokeStance? in
      guard style == .groundstroke, let flight = game.flight, let arrival else { return nil }
      return game.rallyDriveStance(side,incoming:flight,contact:position(point),arrival:arrival)
    }
    var compactChase = false
    let plannedStance = target.flatMap { point -> StrokeStance? in
      if plantedLob {
        // The runner may still be crossing the ball's line on the last step.
        return point.x > position(player.destination.world()).x ? .backhand : .forehand
      }
      // A backhand still needs the chase geometry below to choose its
      // support-hand position and compact last step.
      if driveStance == .forehand { return .forehand }
      if runningReturn, let flight = game.flight,
         let window = BallContactWindow.groundstroke(flight:flight,player:player.destination) {
        let meeting = position(flight.worldBall(at:window.entry))
        let gap = (meeting.x-position(player.destination.world()).x)*sign
        // A diagonal chase can intercept the rebound a stride short of
        // the destination. Read the hands at the moving contact, not at
        // the centre of the receive mark. Keep body balls on their usual
        // wing unless the ball will clearly be outside the backhand hip.
        if (model.usesFittedStance || model == .raul), abs(gap) <= 0.12,
           flight.stroke == .groundstroke, !flight.defendedAttack, !game.attacking[1-side],
           !BallContactWindow.inServiceBox(player.destination,side:side),
           (point.x-Float(PracticeEngine.width/2))*sign < -0.18,
           let arrival, arrival <= 0.60, Float(player.velocity.x)*sign < -0.8 {
          let distance = player.pos.distance(to:player.destination)
          let travel = game.runningReach(side,toward:player.destination,in:arrival)
          let remaining = max(0,1-travel/max(0.001,distance))
          let feetX = player.destination.x+(player.pos.x-player.destination.x)*remaining
          if (point.x-Float(feetX))*sign < -0.35 {
            // The lateral running backhand below already has room for
            // both hands. Keep the short step for a deeper diagonal.
            compactChase = model.usesFittedStance
              && abs(player.pos.x-player.destination.x) <= abs(player.pos.y-player.destination.y)
            return .backhand
          }
        }
        // On a lateral chase to a centered ball, the runner can
        // still be a full stride away at contact. Read the wing at entry to
        // the contact circle so both hands turn onto the handle together.
        if model.isWoman, abs(gap) <= 0.12, !BallContactWindow.inServiceBox(player.destination,side:side),
           player.receiveFlight == game.contactSerial, !game.attacking[1-side],
           abs(player.pos.x-player.destination.x) > abs(player.pos.y-player.destination.y) {
          let distance = player.pos.distance(to:player.destination)
          let stride = min(distance,PracticeEngine.contactRadius)
          let x = player.destination.x+(player.pos.x-player.destination.x)*stride/max(0.001,distance)
          if StrokeAnimation.baselineStance(ballX:Double(position(point).x),playerX:x,courtSide:side,
            leftHanded:model.leftHanded,style:style,defensive:false) == .backhand {
            runningBackhandSerial = game.contactSerial
            return .backhand
          }
        }
        // The runner may finish braking before the swing commits. In the
        // neutral band, keep the wide backhand prepared on the approach
        // instead of dropping the second hand when the feet reach the mark.
        // Preserve Sara’s compact return when the ball crowds her body.
        if model.isWoman, !model.usesFittedStance, runningBackhandSerial == game.contactSerial, backhandOpenness > 0.5,
           abs(gap) <= 0.12, (meeting.x-Float(PracticeEngine.width/2))*sign < -0.18 {
          return .backhand
        }
        if let driveStance { return driveStance }
        return StrokeAnimation.baselineStance(ballX:Double(position(meeting).x),playerX:player.destination.x,
          courtSide:side,leftHanded:model.leftHanded,style:style,defensive:false)
          ?? (gap < -0.12 ? .backhand : .forehand)
      }
      if let driveStance { return driveStance }
      let defending = player.netEffort?.stroke.extended == true || game.flight?.defendedAttack == true
        || game.attacking[1-side] || game.flight?.stroke == .volley || game.flight?.stroke == .overhead
      let setupX = (arrival ?? 0) > 0.23 && player.receiveFlight == game.contactSerial
        ? player.destination.x : player.pos.x
      return StrokeAnimation.baselineStance(ballX:Double(position(point).x),playerX:setupX,
        courtSide:side,leftHanded:model.leftHanded,style:style,defensive:defending)
    }
    swing.update(delta:hit ? 0 : dt,lateralBall:lateral,arrival:arrival,incomingStyle:style,
                 preferredStance:approach?.stance ?? plannedStance)
    let assisted = side == 0 ? game.assist : nil
    let activePower = assisted?.setup == true ? nil : assisted?.power
      ?? (game.flight?.hitter == side && swing.timeAfterContact != nil ? game.flight?.power : nil)
      ?? (service != nil ? game.queuedPower : nil)
    if activePower == .rally { swing.setPowerHand(backhand: (assisted?.backhand ?? game.flight?.powerBackhand ?? false) != model.leftHanded) }
    if oldFollow && swing.timeAfterContact == nil && arrival != nil {
      transitionStart = previousStrings; transitionTime = game.time
    }
    let elapsed = swing.timeAfterContact
    let time = Float(elapsed ?? swing.timeUntilContact.map { -$0 } ?? -2)
    let sideOfBall: Float = swing.stance == .forehand ? 1 : -1
    let strike = elapsed != nil ? hitPoint : target ?? local(sideOfBall * 0.7, 1, 0.28)
    let incomingGap = game.contactGuide(side).map { player.pos.distance(to: $0) }
    let quality = elapsed != nil && game.flight?.hitter == side ? game.flight?.contactQuality
      : incomingGap.map { player.rallyContact(gap: $0) }
    // While the runner still has time to plant, start the unit turn on the
    // approach. The last contact reading decides whether the shot is a block.
    let closingOnBall = game.contactGuide(side).map { player.destination.distance(to: $0) < PracticeEngine.contactRadius+0.18 } ?? false
    let timeToPlant = max(0, (incomingGap ?? 0)-PracticeEngine.contactRadius) / max(1.5,player.velocity.length)
    let canPrepare = closingOnBall && (arrival ?? 0) > timeToPlant+0.23
    let advancingDrive = game.flight.map { f in
      f.hitter == side ? f.returnedShortBall == true : PracticeEngine.isShortBall(f, receiving: side)
    } == true && swing.style == .groundstroke
    let saving = player.netEffort?.stroke == .jumpLob
    let baseline = elapsed == nil ? approach?.baseline == true : game.flight?.steppedIntoDrive == true
    let needsBlock = !baseline && !canPrepare && !advancingDrive && (quality == .stretched || quality == .diving)
    // Once the forward swing starts, changing feet or crossing the yellow
    // ring cannot send the racket back to a different preparation pose.
    let serial = hit || elapsed != nil ? game.contactSerial-1 : game.contactSerial
    if elapsed == nil, let arrival, arrival <= 0.27, strokeRead?.serial != serial {
      strokeRead = (serial,needsBlock,compactChase)
    }
    let committedRead = strokeRead.flatMap { $0.serial == serial ? $0 : nil }
    let shortSwing = committedRead?.compact ?? needsBlock
    // Changing direction during the last stride cannot widen a committed block.
    let compactStep = committedRead?.compactChase ?? compactChase
    let blocked = shortSwing && !saving && swing.style != .serve && swing.style != .overhead
    let planted = quality == .planted && swing.style == .groundstroke
    let volley = swing.style == .volley
    let slice = swing.style == .slice
    let forehand = swing.style == .groundstroke && swing.stance == .forehand
    let receivingDrive = swing.style == .groundstroke && !blocked && activePower == nil && elapsed == nil && arrival != nil
    let fullForehand = forehand && !blocked && (arrival != nil || elapsed != nil)
    let saraGroundstroke = fitted && model.isWoman && swing.style == .groundstroke && activePower == nil
      && player.netEffort == nil && game.flight?.rallyDive == nil && (arrival != nil || elapsed != nil)
    let netMotion = fitted && model.usesSharedCourtRig && activePower == nil && !saving
      && game.flight?.rallyDive == nil && (arrival != nil || elapsed != nil)
    let saraVolley = netMotion && volley && player.netEffort == nil
    let saraSmash = netMotion && swing.style == .overhead
    runningSmash = runningSmash && saraSmash && elapsed == nil && arrival != nil
    if runningSmash { runningSmashSerial = game.contactSerial }
    let saraDrive = saraGroundstroke && forehand
    let saraSwing = saraDrive && !blocked
    var insideOut = false
    if elapsed != nil {
      insideOut = game.flight?.hitter == side && game.flight?.insideOutForehand == true
    } else if fullForehand, driveStance == .forehand, game.flight?.serve == false, activePower == nil,
              player.kind == .cross || player.kind == .angle,
              player.tappedLanding == nil, quality != .stretched, quality != .diving,
              let target, let arrival, arrival < 0.90, let aim = player.aim {
      let origin = position(target).courtPosition
      insideOut = game.isInsideOutForehand(side: side, player: player.pos, contact: origin, aim: aim)
    }
    let insideOutStep = min(1, Float(max(0, dt)) * 22)
    insideOutWeight = insideOut ? insideOutWeight + (1 - insideOutWeight) * insideOutStep : 0
    let insideOutTurn = fullForehand ? insideOutWeight : 0
    // The runaround plants outside the ball, then releases in a short
    // sideways scissor. The lead shoe receives weight before the rear shoe.
    let scissor = reduceMotion || baseline ? 0 : insideOutTurn * ramp(time, -0.055, 0.070) * (1 - ramp(time, 0.135, 0.275))
    // The receive guide describes playable ball position. Place the feet
    // beside that line before impact so the hands can extend across the court.
    let mensDrive = fitted && !model.isWoman && game.phase == .live && swing.style == .groundstroke
      && activePower == nil && !insideOut && player.netEffort == nil && game.flight?.rallyDive == nil
      && game.flight?.defendedAttack != true && game.flight?.serve == false
      && (elapsed != nil || game.flight?.stroke == .groundstroke)
    if elapsed != nil, let read = approachRead, read.serial == serial, abs(read.impact-game.time+Double(time)) < 0.09 {
      approach = read
    }
    if (!baseline && (!fitted || insideOut)) || activePower != nil || swing.style != .groundstroke || player.netEffort != nil {
      approach = nil
    }
    // A sideways chase loads the outside leg in an open stance. Keep
    // its feet level instead of taking the staggered forward step.
    let lateralDrive = mensDrive || (saraGroundstroke && !insideOut && !compactStep
      && game.flight?.serve == false && game.flight?.stroke == .groundstroke
      && game.flight?.defendedAttack != true && !game.attacking[1-side] && !game.attacking[side])
    if hit { plantedOffset = stanceOffset }
    var wantedOffset = CourtPoint3D.zero
    @inline(never) func planStanceOffset() {
      if let elapsed {
        wantedOffset = plantedOffset * (1-ramp(Float(elapsed),0.54,0.85))
      } else if saraSmash, let target, let arrival {
        // Turn and get behind the lob before leaving the court. The marker
        // follows the ball, whereas the feet should finish behind the hand.
        let step = position(player.destination.world())-centre
        let gap = target-centre-step*ramp(simd_length(velocity),0.5,2.6)*ramp(Float(arrival),0.025,0.24)
        let retreat = max(-0.86,min(0.15,simd_dot(gap,forward)-0.53))
        let across = max(-0.54,min(0.46,simd_dot(gap,right)-0.37))
        wantedOffset = (forward*retreat+right*across)*ramp(-Float(arrival),-0.86,-0.30)
      } else if saraVolley, let target, let arrival {
        // Save a half step for the block when closing fast. Let a wide
        // interception stay wide instead of drawing the runner into the ball.
        let gap = simd_dot(target-centre,forward)
        let travel = max(0,simd_dot(velocity,forward))*min(0.18,Float(arrival))
        // A shoulder-high ball uses the available reach vertically.
        // Do not brake a full stride behind that shorter interception.
        let allowance = 1-ramp(target.y,1.25,1.96)
        // A high reflex ball can still overtake a closing player.
        // Brake only when her projected stride would carry her past
        // the ball. Keep the small vertical reach on normal high volleys.
        let overrun = min(0.32,max(0,0.15+travel-gap))
        let behind = max(overrun,min(0.38,max(0,0.70+travel-gap))*allowance)
        wantedOffset = -forward*(behind*ramp(-Float(arrival),-0.45,-0.115))
      } else if swing.style == .groundstroke || swing.style == .lob || slice,
                player.netEffort == nil, game.flight?.rallyDive == nil, let target, let arrival, activePower == nil,
                earlyPickup == nil || game.flight?.serve != true {
        var base = closingOnBall ? position(player.destination.world()) : centre
        var contact = target
        var remaining = arrival
        if closingOnBall, let flight = game.flight,
           let window = BallContactWindow.next(flight: flight, player: player.destination, side: side),
           !window.volley {
          contact = position(flight.worldBall(at: window.entry))
          remaining = max(0,flight.time(at: window.entry)-flight.elapsed)
        }
        if runningReturn {
          // A short ball can be struck on the run before the destination.
          // Estimate the available travel and make room for the racket there.
          let path = base-centre
          let travel = Float(arrival)*simd_length(velocity)
          let predicted = centre+path*min(1,travel/max(0.001,simd_length(path)))
          let early = ramp(simd_length(path)-travel,0.04,0.38)*(1-ramp(Float(arrival),0.35,0.70))
          base += (predicted-base)*early
          contact += (target-contact)*early
        }
        let heightFactor = ramp(contact.y,0.35,0.95)
        let driveWidth: Float = sideOfBall > 0 ? 1.055+0.095*heightFactor : 0.87+0.07*heightFactor
        // Leave space for the support elbow to unfold below the handle
        // on the backhand and for the forehand to clear the front hip.
        let lobWidth: Float = plantedLob ? (sideOfBall < 0 ? 0.87 : 0.97) : 0.76
        let width: Float = blocked ? 0.77 : swing.style == .lob ? lobWidth : slice ? 0.71+0.09*heightFactor : driveWidth
        // Give the forward step room before the racket arrives. The fitted
        // women’s rig uses a shorter reach than Raul’s.
        let fittedDrive = fitted && fullForehand
        // Put the contact in front of the turning shoulder. A running
        // forehand needs more room to brake and a shorter lateral reach.
        let lead: Float = plantedLob && !blocked ? (sideOfBall < 0 ? 0.70 : 0.61) :
          saraDrive ? (blocked ? 0.72 : 0.62) :
          slice ? 0.48 : sideOfBall > 0 ? (fittedDrive ? 0.49 : 0.38) : 0.54
        let runningRoom: Float = runningReturn ? ramp(simd_length(velocity),0.9,2.8) : 0
        let inset: Float = saraSwing ? 0.153 : model.isWoman ? 0.082 : 0.044
        // Raul's native palm and shorter racket need a closer plant. Take the
        // adjustment step before loading the outside leg, on either wing.
        let nativeDrive = model == .raul && swing.style == .groundstroke && !blocked && fitted
        var spacing = (fittedDrive ? width-inset : width) - 0.085*runningRoom - (nativeDrive ? 0.12 : 0)
        // A two-handed drive needs room for the far shoulder. Anticipate
        // the run while there is still time to step, without crowding a
        // compact block or adding the full correction to Raul’s shorter racket.
        if mensDrive, sideOfBall > 0, blocked, stanceSerial == game.contactSerial {
          // Leave a swing lane outside the front thigh during a running block.
          spacing += 0.165*wideDrive
        } else if mensDrive, sideOfBall < 0, stanceSerial == game.contactSerial {
          let inset: Float = nativeDrive ? 0.070 : (blocked ? 0.145 : 0.090)
          let allowance = max(0,spacing-(blocked ? 0.615 : 0.70))
          spacing -= min(allowance,inset)*wideDrive
        }
        // Sara can prepare with two hands and still meet a blocked ball
        // close to her chest. Carry the feet through the diagonal instead
        // of stepping away to make room for a full backhand extension.
        let required = compactStep && blocked
          ? contact - base - right*0.12 - forward*0.72
          : contact - base - right*(sideOfBall*spacing) - forward*lead
        // A late reach takes only the adjustment steps time permits.
        let retreat: Float = slice ? 1.24 : saraDrive ? 1.10 : fittedDrive ? 0.81 : 0.66
        wantedOffset = right*max(-1.10,min(1.10,simd_dot(required,right)))
          + forward*max(-retreat,min(0.66,simd_dot(required,forward)))
        // Finish the spacing step before loading the rear foot on a
        // settled return. The forward stride then moves only the lead shoe.
        let earlySet = saraSwing && game.flight?.serve == false ? 1-ramp(simd_length(velocity),0.4,1.8) : 0
        wantedOffset *= ramp(-Float(remaining),-1.14-0.13*earlySet,-0.49-0.13*earlySet)
        if let serve = game.flight, serve.serve {
          wantedOffset *= ramp(Float(serve.elapsed),0.17,0.38)
        }
      }
    }
    planStanceOffset()
    if let read = approach, read.baseline, elapsed == nil {
      // The simulation has already reserved the depth and most of the
      // swing width. Fit the remaining centimetres before either sole lands.
      let pocket: Float = sideOfBall > 0 ? (model == .raul ? 0.88 : 0.94) : (model == .raul ? 0.73 : 0.78)
      let adjustment = simd_dot(read.strike-read.runner,right)-sideOfBall*pocket
      wantedOffset = right*max(-0.22,min(0.22,adjustment))*ramp(time,-0.85,-0.40)
    } else if let read = approach, elapsed == nil {
      let pocket: Float = sideOfBall > 0 ? (model == .raul ? 0.90 : 0.98) : (model == .raul ? 0.68 : 0.74)
      let mark = read.strike - right*(sideOfBall*pocket) - forward*0.52
      let offset = mark-read.runner
      wantedOffset = right*max(-1.12,min(1.12,simd_dot(offset,right)))
        + forward*max(-1.0,min(0.75,simd_dot(offset,forward)))
    }
    if let save = earlyPickup, game.flight?.serve == true {
      // On the racket side the shoulder leads the torso. Preserve room
      // for the forearm as the feet turn into the lifting shot.
      let across = simd_dot(vector(save.target-save.from.world()),right)
      wantedOffset -= right*(0.235*ramp(across,0.35,0.95))
    }
    let adjustment = wantedOffset - stanceOffset
    let spacingSpeed: Float = approach != nil ? 3.25 : saraDrive && game.flight?.serve == true ? 3.05 : 2.45
    let stepDistance = Float(max(0,dt)) * (elapsed == nil ? spacingSpeed : 2.0)
    let footAdjustment = adjustment * min(1,stepDistance/max(0.0001,simd_length(adjustment)))
    stanceOffset += footAdjustment
    centre += stanceOffset
    let backhand = swing.stance == .backhand && (swing.style == .groundstroke || swing.style == .lob)
    // Choose the base when reading the incoming ball. Keep the lateral
    // outside-leg plant through contact, even after the runner decelerates.
    if elapsed == nil, let arrival, swing.style == .groundstroke {
      if stanceSerial != game.contactSerial {
        stanceSerial = game.contactSerial
        backhandOpenness = 0
        wideDrive = 0
      }
      if arrival > 0.20, let target {
        let lateralRun = abs(Float(player.velocity.x))
        let crossCourt = abs(target.x-centre.x)
        let demand = max(ramp(lateralRun,1.0,3.9),ramp(crossCourt,1.45,3.0))
        backhandOpenness = max(backhandOpenness,demand)
        wideDrive = max(wideDrive,demand)
      }
    }
    let captureKind: CapturedStroke.Kind
    switch swing.style {
    case .serve: captureKind = .serve
    case .overhead: captureKind = .smash
    case .volley: captureKind = .volley
    default: captureKind = backhand ? .backhand : .forehand
    }
    let motionWeight = ramp(time,-0.79,-0.47) * (1 - ramp(time,0.27,0.58))
    let measured = motionWeight > 0 && !blocked && !slice ? CapturedStroke.sample(captureKind,at:time) : nil
    let raulServe = fitted && model == .raul && swing.style == .serve && activePower == nil
    let saraServe = fitted && model.isWoman && model.usesFittedStance && swing.style == .serve && activePower == nil
    func relative(_ v: CourtPoint3D) -> CourtPoint3D { right*v.x + up*v.y + forward*v.z }
    let readiness: Float
    switch game.phase {
    case .ready: readiness = 0
    case .serving: readiness = ramp(Float(game.servePreparation?.elapsed ?? 1), 0, 0.26)
    case .live: readiness = 1
    case .point, .finished, .serveFault:
      readiness = 1 - ramp(Float(game.pointResolution?.elapsed ?? 1), 0.04, 0.35)
    }
    let speed = Float(player.velocity.length)
    let atNet = abs(player.pos.y - PracticeEngine.net) < 5
    let rush = min(1, speed / 5.5)
    let load = ramp(time, volley ? -0.28 : -0.62, -0.16)
    let finish = 1 - ramp(time, 0.20, Float(swing.recoveryDuration))
    let drive = load * finish
    // Barty turns the shoulders while the feet are still finding their line.
    // Keep that early cue small enough for the arms and hips to keep running.
    let mobileSet = receivingDrive && !reduceMotion
      ? ramp(speed,0.60,2.25)*ramp(time,-0.93,-0.58)*(1-ramp(time,-0.38,-0.17)) : 0
    let returningFromShot = game.phase == .live && !game.followingApproach[side] && game.flight?.hitter == side
    let driveRecoveryTime: Float? = returningFromShot ? game.flight.flatMap {
      $0.stroke == .groundstroke && $0.power == nil ? Float($0.elapsed) : nil
    } : nil
    let retreatDistance = player.pos.distance(to:player.destination)
    let commandedRecovery = player.recoveryFlight == game.contactSerial
    let recoverySet = reduceMotion ? 0 : (driveRecoveryTime.map {
      ramp($0,0.20,0.51)*(commandedRecovery ? 1 : ramp(Float(retreatDistance),0.16,0.68))
    } ?? 0)
    let lowBall = min(1, max(0, (1.10 - strike.y) / 0.85))
    let low = lowBall * drive
    let split = Float(game.splitProgress(side) ?? 0)
    let sinceSplit = Float(game.time - game.splitStarted[side])
    // The landing widens toward the first step on a chase. For a ball in
    // reach both feet simply unweight, without moving their ground anchors.
    var rallyHop: Float = 0
    var splitCompression: Float = 0
    var splitLean: Float = 0
    var landingWidth: Float = 0
    var landingBias: Float = 0
    var landRallySplit = false
    if !reduceMotion, game.phase == .live, let incoming = game.flight, incoming.hitter != side,
       !incoming.serve, incoming.fault == nil, incoming.power == nil, !atNet,
       player.netEffort == nil, sinceSplit > 0.35 {
      let flightTime = Float(incoming.elapsed)
      let across = vector(incoming.contact.world()-player.pos.world()).x*sign
      if flightTime < 0.065, speed < 1.60, rallySplit?.serial != game.contactSerial {
        let needToTravel = ramp(abs(across),0.86,1.65)
        rallySplit = (game.contactSerial,max(-1,min(1,across/0.9)),needToTravel,false)
      }
      if let hop = rallySplit, hop.serial == game.contactSerial {
        let airtime = 0.13+0.04*hop.width
        if flightTime < airtime {
          let phase = max(0,flightTime)/airtime
          rallyHop = (0.023+0.039*hop.width)*sin(.pi*phase)
          landingWidth = 0.060*hop.width*ramp(phase,0.05,0.89)
          landingBias = 0.030*hop.direction*hop.width*ramp(phase,0.28,0.98)
        } else if !hop.landed, hop.width > 0 {
          landingWidth = 0.060*hop.width
          landingBias = 0.030*hop.direction*hop.width
          landRallySplit = true
          rallySplit?.landed = true
        }
        let landing = ramp(flightTime,airtime-0.064,airtime+0.004)
           * (1-ramp(flightTime,airtime+0.010,airtime+0.14))
        splitCompression = landing*(0.22+0.78*hop.width)
        splitLean = landing*hop.direction*hop.width
      }
    }
    let waiting = game.phase == .serving && game.servePreparation?.isTossing == false
    let receiver = ReceiverFootwork.pose(game: game, side: side, reduceMotion: reduceMotion)
    // A timed tap and the receiver's split are one physical jump.
    let receiveLift = min(receiver.left.y,receiver.right.y)
    let sinceServeLanding = player.servedAndLandedAt.map { game.time-$0 }
    let recoil = sinceServeLanding.map { Float(ServeMotion.recoveryHop(after:$0)) } ?? 0
    let volleyLanding = saraVolley ? ramp(time,-0.23,-0.10)*(1-ramp(time,0.07,0.24)) : 0
    let hop: Float = reduceMotion ? 0 : max(recoil,0.115*sin(split * .pi)-receiveLift,rallyHop)*(1-volleyLanding)
    let landing = game.serveLanding.flatMap { $0.server == side ? $0.progress : nil }
    // The landing travels into court at running speed, but it is still part of
    // the service jump. Use one leg action until both shoes can resume footwork.
    let serviceWeight = service.map { ramp(Float($0.elapsed), 0, 0.30) }
      ?? (swing.style == .serve && elapsed != nil ? 1 - ramp(time, 0.42, 0.64) : 0)
    // The simulation tracks the service toe. The pelvis and ankle remain
    // behind that mark throughout the toss, takeoff and front-foot landing.
    let retreatWeight = sinceServeLanding.map { 1-ramp(Float($0),0.26,0.48) } ?? 0
    let toeWeight: Float = service != nil ? 1 : max(serviceWeight,retreatWeight)
    centre -= forward*(0.39*toeWeight)
    let effort = earlyPickup ?? player.netEffort
    let effortTime = effort.map { Float(game.time - $0.impactTime + (earlyPickup == nil ? 0 : PointReplay.tick)) } ?? 1
    let windup = effort.map { Float(min(-0.001, $0.startTime - $0.impactTime)) } ?? -0.21
    let actionScale: Float = reduceMotion ? 0.72 : 1
    let extendedDive = effort?.fullExtension == true
    let recovery = Float(effort?.recovery ?? NetStroke.dive.recovery)
    let wideReturn = earlyPickup != nil && game.flight?.serve == true
    let loadStart = earlyPickup == nil ? windup : -Float(wideReturn ? Self.returnLead(game.settings.surface) : Self.pickupLead)
    // Open into the last stride at a steady pace, with short eased
    // sections at lift-off and impact. A long ease-in bunches the weight
    // transfer and the shoulder turn together halfway through the step.
    var strideLoad = ramp(effortTime,loadStart,0)
    if wideReturn {
      let u = min(1,max(0,1-effortTime/loadStart))
      let edge = min(u,1-u)
      let distance = edge < 0.16 ? edge*edge/0.32 : edge-0.08
      strideLoad = u < 0.5 ? distance/0.84 : 1-distance/0.84
    }
    let dive = effort?.stroke == .dive ? strideLoad
      * (1-ramp(effortTime,extendedDive ? 0.26 : 0.18,recovery-0.04))*actionScale : 0
    let airborneDive = extendedDive ? dive : 0
    let slidingSave = fitted && model.usesMensCourtFit && !extendedDive && effort?.afterBounce != true ? dive : 0
    let diveClock: Float? = extendedDive ? effortTime : game.flight.flatMap { flight in
      guard flight.hitter != side, let plan = flight.rallyDive else { return nil }
      return Float(flight.elapsed-flight.time(at:plan.progress))
    }
    let outsidePlant = diveClock.map { ramp($0,-0.66,-0.36)*(1-ramp($0,-0.36,-0.10)) } ?? 0
    let reboundLunge = effort?.afterBounce == true && effort?.fullExtension != true ? dive : 0
    // A late defensive pickup may be level with the runner, leaving the
    // ball behind the shoulder. Set the feet and hips back together before
    // contact so the wrist can stay inside the ball on the lifting shot.
    let pickup = fitted && reboundLunge > 0
    let latePickup = pickup && windup > -0.18
    var retreat: Float = 0
    if pickup, let effort {
      let depth = simd_dot(position(effort.target)-position(effort.landing.world()),forward)
      retreat = min(0.36,max(0,0.36-depth))*reboundLunge
    }
    let landingBrace = effort?.stroke == .dive && (effort?.afterBounce != true || effort?.fullExtension == true)
      ? ramp(effortTime,-0.015,0.16)*(1-ramp(effortTime,extendedDive ? 0.40 : 0.33,
          extendedDive ? 0.91 : 0.78))*actionScale : 0
    let reachDirection = effort.map { unit(vector(CourtPoint3D($0.target.x - Float($0.from.x), 0, $0.target.z - Float($0.from.y))), fallback: right) } ?? right
    let highOverhead = swing.style == .overhead && strike.y > 2.15 && (arrival != nil || elapsed != nil)
    let jumpTime = activePower == .overhead || highOverhead ? time : effortTime
    let jumping = effort?.stroke == .jump || activePower == .overhead || highOverhead
    let jump = jumping ? ramp(jumpTime, activePower == .overhead ? -0.24 : windup, 0)
      * (1 - ramp(jumpTime, 0.015, 0.28)) * actionScale : 0
    let requestedHeight = activePower == .overhead ? Float(0.44) : min(0.59, max(0.12, (effort?.target.y ?? strike.y) - 2.32))
    // On a shorter lob the hitting arm needs room to extend. Keep
    // a low put-away on the court and reserve the jump for the high ball.
    let jumpHeight = saraSmash ? requestedHeight*ramp(strike.y,2.17,2.59) : requestedHeight
    let saveLift = saving ? ramp(effortTime,-0.16,0.016)*(1-ramp(effortTime,0.016,0.22))*actionScale : 0
    let saveLoad = saving ? ramp(effortTime,-0.31,-0.17)*(1-ramp(effortTime,-0.17,-0.028))
      + 0.70*ramp(effortTime,0.12,0.23)*(1-ramp(effortTime,0.23,0.37)) : 0
    let saveHeight = ramp(effort?.target.y ?? 1.14,0.45,1.43)
    let lowSave = saving ? (1-saveHeight)*ramp(effortTime,-0.24,-0.055)*(1-ramp(effortTime,0.055,0.25)) : 0
    let leap = 0.16*saveHeight*saveLift + jumpHeight * jump + (reduceMotion ? 0 : Float(ServeMotion.jumpHeight(tossProgress: service?.tossProgress,
      landingProgress: landing)) * (activePower == .ace ? 0.026 : 0.013))
    // The racket can prepare early while the legs stay tall. Load just before the
    // forward swing, then extend through impact. A low volley needs a later release.
    let gather, extend, depth: Float
    switch swing.style {
    case .serve:
      gather = ramp(time, -0.62, -0.28)
      extend = ramp(time, -0.235, -0.075)
      depth = activePower == .ace ? 0.265 : raulServe ? 0.185 : 0.235
    case .overhead:
      gather = ramp(time,-0.39,-0.23)
      extend = ramp(time,-0.23,-0.045)
      depth = 0.18
    case .lob, .slice:
      gather = ramp(time,-0.39,-0.14)
      extend = ramp(time,-0.060+0.055*lowBall,0.12+0.12*lowBall)
      depth = swing.style == .slice ? 0.08+0.145*lowBall : 0.12+0.17*lowBall
    case .volley:
      gather = ramp(time, -0.22, -0.085)
      extend = ramp(time, -0.075, 0.09 + 0.05 * lowBall)
      depth = saraVolley ? 0.078 + 0.19*lowBall-0.049*ramp(strike.y,1.34,1.97) : 0.065 + 0.145 * lowBall
    default:
      gather = fullForehand ? ramp(time,-0.335,-0.18) : ramp(time,-0.34,-0.145)
      // On a knee-high drive, stay down through the ball. Straightening at the
      // waist-high timing forces the wrist to dip steeply to reach the same contact.
      let lowDrive = swing.style == .groundstroke && !blocked ? lowBall : 0
      extend = fullForehand ? ramp(time,-0.19+0.14*lowDrive,0.046+0.18*lowDrive)
        : ramp(time,-0.14+0.055*lowDrive,0.055+0.102*lowDrive)
      depth = swing.style == .drop || swing.style == .slice ? 0.065 + 0.145 * lowBall : 0.155 + 0.085 * lowBall
    }
    let strokeStrength = elapsed != nil && game.flight?.hitter == side ? game.flight?.swingStrength : player.swingStrength
    let desiredDrive = swing.style == .serve ? 1 : strokeStrength.map { Float(0.76 + 0.48 * $0) } ?? 1
    swingDrive += (desiredDrive - swingDrive) * (1 - exp(-Float(dt) * 24))
    let kneeLoad = readiness * gather * (1 - extend)
    let pushOff = readiness * gather * extend * (1 - ramp(time, 0.06, 0.22))
    // The lead knee softens as the server touches down, then returns to standing height.
    let absorb: Float = saraSmash ? ramp(jumpHeight,0.02,0.15)*ramp(time,0.12,0.26)*(1-ramp(time,0.26,0.44)) : 0
    let landingLoad = swing.style == .serve ? ramp(time, 0.25, 0.41) * (1 - ramp(time, 0.41, 0.63)) : absorb
    let splitLanding = readiness * ramp(sinceSplit, 0.125, 0.204) * (1 - ramp(sinceSplit, 0.204, 0.34))
    // Absorb the last adjustment step, then drive off that leg before contact.
    let wideGroundstroke = !blocked && swing.style == .groundstroke && activePower == nil
      && (arrival != nil || elapsed != nil) ? wideDrive : 0
    let plantFlex: Float = ((fullForehand ? 0.025 : 0) + 0.037*wideGroundstroke)
      * (1-ramp(time,-0.16,-0.035))
    // A running pickup has one loading phase. Adding the full groundstroke
    // squat to the lunge put both thighs level with the belt before impact.
    // A split landing and a unit turn can overlap. Compress the outside
    // leg once instead of stacking a deep squat on the split step.
    let fittedLoad = fitted && swing.style == .groundstroke && !blocked && effort == nil
    let reserve: Float = fittedLoad ? (model.isWoman ? 0.047 : 0.037)*(1-0.75*lowBall) : 0
    let strokeBend = (depth+plantFlex-reserve)*kneeLoad*swingDrive
    let saveBend = 0.092*saveLoad+0.265*lowSave
    let readySet = game.phase == .live && game.flight?.hitter == 1-side
      ? (1-ramp(speed,0.4,1.8))*(1-drive)*(1-serviceWeight) : 0
    let readyBend: Float = model.isWoman ? 0.031 : model == .raul ? 0.018 : 0
    let splitWeight: Float = fittedLoad ? 1-kneeLoad : 1
    // Settle back onto flexed knees as the rear heel comes down.
    let settle: Float = fittedLoad && fullForehand ? 0.023*ramp(time,0.08,0.20)*(1-ramp(time,0.31,0.49)) : 0
    let bend = settle+max(strokeBend,saveBend)+0.016*rush+0.105*landingLoad+0.102*splitLanding*splitWeight+0.062*splitCompression*splitWeight
      + (reduceMotion ? 0 : readySet*readyBend)
    let volleyStep = volley ? drive : 0
    let volleyAngle = strike-centre
    let stepSide = max(-0.23,min(0.23,simd_dot(volleyAngle,right)*0.22))
    let step = (forward*(0.27+0.10*lowBall)+right*stepSide)*volleyStep
    let stance = max(rush,kneeLoad)
    let readyWidth: Float = reduceMotion ? 0 : readySet*(model == .raul ? 0.035 : model.isWoman ? 0.016 : 0)
    if receiver.landing, let offsets = returnLanding {
      feet.landSplit(leftOffset: offsets.left, rightOffset: offsets.right)
    }
    if receiver.finalFlight {
      returnLanding = (relative([receiver.left.x,0,receiver.left.z]), relative([receiver.right.x,0,receiver.right.z]))
    } else { returnLanding = nil }
    // Read the available preparation before the forward swing. Keep that decision
    // through impact, when the incoming flight becomes the outgoing shot.
    let groundedStroke = swing.style != .serve && swing.style != .overhead && effort == nil && !blocked
    if elapsed == nil {
      if stepInSerial != game.contactSerial || arrival == nil {
        stepInSerial = game.contactSerial
        stepInStrength = 0
      }
      if groundedStroke, let arrival, arrival >= 0.24, let gap = incomingGap {
        let balance = 1-ramp(speed,0.65,2.8)
        let inPosition = 1-ramp(Float(gap),0.45,Float(PracticeEngine.contactRadius)+0.15)
        stepInStrength = balance*inPosition
      }
    }
    let open = backhand && swing.style == .groundstroke && !baseline ? backhandOpenness : 0
    let stepIn = groundedStroke && !reduceMotion ? stepInStrength*(1-open)*(1-ramp(speed,1.7,3.3)) : 0
    let driveSet: Float = (swing.style == .groundstroke || slice) && !blocked
      ? ramp(time,-0.74,-0.34)*(1-ramp(time,0.21,0.50))*(1-ramp(speed,1.7,4.5)) : 0
    let stanceDepth: Float = slice ? 0.30 : backhand ? 0.48-0.45*open : planted ? 0.245 : 0.19
    let stepAcross: Float = slice ? 0.12 : backhand ? 0.31-0.365*open : 0.056
    let leadDepth = stanceDepth + (advancingDrive ? 0.075 : 0)
    let outsideWidth: Float = backhand ? 0.045+0.11*open : 0.085
    let outsideStep = forward*(-0.105+0.065*open+0.19*ramp(time,-0.02,0.19)) + right*sideOfBall*outsideWidth
    // Give the shuffle a full landing target as the rear leg loads. It lifts
    // one shoe at a time and keeps each landing fixed in court coordinates.
    let leadRight = swing.stance == .backhand
    let stepLength: Float = volley ? 0.26 : leadRight ? 0.41 : 0.30
    let plantedStride = time >= (volley ? -0.29 : -0.36) ? stepIn*(1-ramp(time,0.22,0.51)) : 0
    let front = forward*(leadDepth*driveSet*(1-stepIn) + stepLength*plantedStride)
      + right*sideOfBall*stepAcross*driveSet
    let collect = stepIn*ramp(time,0.025,0.12)*(1-ramp(time,0.25,0.52))
    let rearSet = outsideStep*driveSet + forward*(0.13*collect)
    let leftSet = leadRight ? rearSet : front
    let rightSet = leadRight ? front : rearSet
    // The flight outlasts the swing. Carry a recovery step to its landing
    // even after the racket has returned to the ready position.
    let footworkTime = arrival != nil || elapsed != nil ? time : driveRecoveryTime.flatMap { $0 < 0.90 ? $0 : nil }
    let lateralDriveTime = !reduceMotion && game.phase == .live && swing.style == .groundstroke
      && effort == nil && activePower == nil ? footworkTime : nil
    let compactRun = model == .raul && fitted && game.phase == .live && effort == nil && activePower == nil
    feet.advance(centre: centre, velocity: velocity, destination: position(player.destination.world())+stanceOffset,
      facing: sign, strideBias: step*(1-stepIn)+leftSet, dt: Float(dt), readiness: max(stance,driveSet), surface: game.settings.surface,
      rightStrideBias: rightSet, lateralDriveTime: lateralDriveTime, readyWidth:readyWidth,
      compactApproach: fitted && model.isWoman && game.phase == .live && effort == nil
        && activePower == nil && (time < -0.345 || time > 0.115),
      brakingVolley: fitted && model.usesSharedCourtRig && game.phase == .live && effort == nil
        && activePower == nil && game.flight?.hitter == side && game.flight?.stroke == .volley
        && (game.flight?.elapsed ?? 0) > 0.30,
      runningDrive: lateralDrive && stanceSerial == serial && wideDrive > 0.55 ? sideOfBall : nil,
      approach: approach.map { ($0.runner + (elapsed == nil ? wantedOffset : plantedOffset),$0.lead,$0.baseline) },
      compactRun: compactRun)
    // Retain the running preparation through the outgoing flight. A
    // reversal into recovery must not change the swing halfway through.
    // Clear the thigh on the penultimate step, before the heel lands.
    let closingDrive = mensDrive && blocked && stanceSerial == serial && wideDrive > 0.55
      && velocity.x*sign*sideOfBall > max(1.5,abs(velocity.z)*1.1)
    if time < 0 && time >= -0.43 && (feet.brakingDrive || closingDrive) { runningDriveSerial = serial }
    let runningStroke = mensDrive && runningDriveSerial == serial && (arrival != nil || elapsed != nil)
    let shortDrive = runningStroke && blocked
    let movingSwing: Float = shortDrive ? ramp(time,-0.43,-0.24)*(1-ramp(time,0.26,0.46)) : 0
    if landRallySplit {
      feet.landSplit(leftOffset:right*(landingBias-landingWidth),rightOffset:right*(landingBias+landingWidth))
      landingWidth = 0
      landingBias = 0
    }
    let recoveryRun = returningFromShot && abs(player.velocity.x) > 0.9
    let captured = capture.step(speed:speed,remaining:player.pos.distance(to:player.destination),recovering:recoveryRun,dt:Float(dt))
    var pose = AthletePose()
    pose.fittedMatch = fitted
    pose.saraForehand = saraDrive
    pose.saraGroundstroke = saraGroundstroke
    pose.saraLob = fitted && model.isWoman && swing.style == .lob && effort?.stroke != .dive
    pose.saraTouch = netMotion && (slice || swing.style == .drop) && player.netEffort == nil
    pose.lowBlock = lowBlock || (saraVolley && strike.y < 0.85 && side == 0 && game.attacking[side]
      && player.receiveFlight == game.contactSerial && player.velocity.y < 0)
    pose.saraVolley = saraVolley
    // Release the high cross-body elbow guide as the volley unwinds.
    pose.volleyGuide = saraVolley ? finish : 0
    if fitted && swing.style == .groundstroke && model.needsDriveClearance {
      // Keep the hit locked. Gradually open the arc as the wrists
      // turn over, including on replays sampled between physics ticks.
      pose.driveGuide = 1-ramp(time,-0.16,-0.06)+ramp(time,0.045,0.165)
    }
    if fitted && model == .raul && swing.style == .overhead && elapsed != nil {
      pose.overheadFollow = ramp(time,0,0.062)*(1-ramp(time,0.088,0.18))
    }
    // Keep the free hand ahead of the shoulder on the turn. After the
    // hit, carry the wrist through pronation without moving contact.
    if fitted && forehand && (model == .man || model == .tomas || model == .anton || (model.usesTourPolish && !model.isWoman)) {
      pose.forehandPreparation = ramp(time,-0.42,-0.25)*(1-ramp(time,-0.13,-0.035))
      pose.forehandFinish = ramp(time,0,0.09)*(1-ramp(time,0.33,0.48))
    } else if model.usesFittedStance && saraSwing {
      let guide = SaraCourtMotion.forehand(at:time)
      pose.forehandPreparation = guide.preparation
      pose.forehandFinish = guide.finish
    }
    pose.saraSmash = saraSmash
    pose.sampleTime = game.time
    pose.serviceArmWeight = serviceWeight
    if toeWeight > 0 { pose.serviceToe = [Float(player.pos.y),toeWeight] }
    if swing.style == .serve || swing.style == .overhead {
      pose.airborneReach = ramp(leap,0.008,0.055)*ramp(time,-0.16,-0.032)*(1-ramp(time,0.035,0.18))
    } else if saving {
      pose.airborneReach = saveHeight*saveLift*ramp(effortTime,-0.095,-0.025)*(1-ramp(effortTime,0.032,0.15))
    }
    pose.heelPitch = receiver.heel + readiness * 0.015 + 0.045 * rush + (swing.style == .groundstroke ? 0.195 : 0.17) * pushOff
    let ankleHeight = 0.06 + 0.14 * sin(pose.heelPitch) + hop + leap
    let splitWidth = 0.05 * ramp(sinceSplit, 0.02, 0.155) * (1 - ramp(sinceSplit, 0.24, 0.4)) * readiness
    let stanceWidth = CourtFootwork.setHalfWidth(stance)
    pose[.leftShoe] = (reduceMotion ? centre - right * stanceWidth : feet.left) + up * ankleHeight
    pose[.rightShoe] = (reduceMotion ? centre + right * stanceWidth : feet.right) + up * ankleHeight
    pose[.leftShoe] += relative(receiver.left)
    pose[.rightShoe] += relative(receiver.right)
    pose[.leftShoe] += right * (landingBias-landingWidth-splitWidth)
    pose[.rightShoe] += right * (landingBias+landingWidth+splitWidth)
    // This save is a grounded lunge. Keep the trailing toe down until
    // the leading shoe receives the load, without the lift of a full dive.
    let shoeLift: Float = earlyPickup == nil ? 1 : 0
    pose[.leftShoe] += (up * (0.18*shoeLift) - reachDirection * 0.45) * dive + forward * (0.19 * jump)
    pose[.rightShoe] += (up * (0.29*shoeLift) - reachDirection * 0.51) * dive + (up * 0.17 - forward * 0.24) * jump
    pose[.leftShoe] += (up * 0.052 - right * 0.115 + forward * 0.042) * scissor
    pose[.rightShoe] += (up * 0.091 - right * 0.072 - forward * 0.075) * scissor
    if airborneDive > 0 {
      // A scissoring takeoff leaves the outside foot last. Both legs trail
      // the pelvis through contact, then the near knee gathers underneath.
      let trail = 1-ramp(effortTime,0.19,0.53)
      let cross = unit(simd_cross(up,reachDirection),fallback:right)
      let outside: Float = simd_dot(cross,right) < 0 ? -1 : 1
      for i in 0...1 {
        let shoe: BodyJoint = i == 0 ? .leftShoe : .rightShoe
        let spread: Float = (i == 0 ? -1 : 1)*outside
        let longLeg = spread < 0
        let length: Float = (longLeg ? 0.74 : 0.53)*trail
        let height: Float = 0.065+(longLeg ? 0.28 : 0.41)*trail
        let target = centre-reachDirection*length+cross*(0.115*spread)+up*height
        pose[shoe] += (target-pose[shoe])*airborneDive
      }
    }
    if reboundLunge > 0, let effort {
      let rightLeads = simd_dot(reachDirection,right) >= 0
      for i in 0...1 {
        let lead = (i == 1) == rightLeads
        let shoe: BodyJoint = i == 1 ? .rightShoe : .leftShoe
        let base = centre + right*(i == 1 ? 0.14 : -0.14)
        // Bring the unloaded leg through with the hips. Leaving it at
        // takeoff forces the shorter fitted legs into an impossible split.
        let trail: Float = fitted ? (model.isWoman ? 0.115 : 0.165) : 0.31
        let step = reachDirection*(lead ? 0.24 : -trail) + forward*(lead ? 0.13 : -0.09)
        let trailHeight: Float = earlyPickup == nil ? 0.12 : 0.06+0.06*ramp(reboundLunge,0.65,1)
        let planted = lead
          ? position(effort.landing.world())+step+right*(i == 1 ? 0.14 : -0.14)+up*0.06
          : base+step+up*trailHeight
        // Turn before pushing off. Moving the outside shoe with the
        // first shoulder turn drags the supporting toe across the court.
        let clayReturn = wideReturn && game.settings.surface == .clay
        let push = lead && clayReturn ? ramp(effortTime,-0.36,-0.17) : 1
        pose[shoe] += ((planted-pose[shoe])*reboundLunge-forward*retreat)*push
        if lead, wideReturn {
          // Roll off the outside foot before the lateral step, then
          // let it accept the weight as the trailing heel releases.
          let roll = clayReturn ? ramp(effortTime,-0.36,-0.3) : ramp(effortTime,-0.29,-0.225)
          let lift = roll*(1-ramp(effortTime,-0.11,-0.025))
          pose[shoe].y += 0.022*lift
        } else if clayReturn {
          let plant = ramp(effortTime,-0.29,-0.21)*(1-ramp(effortTime,-0.11,-0.04))
          pose[shoe].y -= max(0,pose[shoe].y-0.06)*plant*0.72
        }
      }
    }
    if saving {
      let towardRight = simd_dot(reachDirection,right) >= 0
      let trailer: BodyJoint = towardRight ? .leftShoe : .rightShoe
      pose[trailer] += (up*0.15-reachDirection*0.19)*saveLift
    }
    if lowSave > 0, let effort {
      // Reach a low pickup over a loaded outside foot. Keep its landing in
      // court space while the hips pass over it and the rear knee folds.
      let rightLeads = simd_dot(reachDirection,right) >= 0
      let leading: BodyJoint = rightLeads ? .rightShoe : .leftShoe
      let plant = position(effort.landing.world())+reachDirection*0.25+right*(rightLeads ? 0.08 : -0.08)+up*0.06
      pose[leading] += (plant-pose[leading])*lowSave
      let trailing: BodyJoint = rightLeads ? .leftShoe : .rightShoe
      let toe = position(effort.landing.world())-reachDirection*0.51+right*(rightLeads ? -0.09 : 0.09)+up*0.087
      pose[trailing] += (toe-pose[trailing])*lowSave
    }
    if highOverhead {
      // The rear leg passes the front leg after impact on a jumping overhead.
      // Keep the scissors in the airborne part of the stroke.
      let gather = jump*(1-ramp(time,-0.075,0.10))
      pose[.leftShoe] += (up*0.09-forward*0.23)*gather
      pose[.rightShoe] += (up*0.12-forward*0.15)*gather
      let exchange = jump*ramp(time,-0.065,0.17)
      pose[.rightShoe] += forward*(0.40*exchange)
      pose[.leftShoe] -= forward*(0.31*exchange)
    }
    if landingBrace > 0 {
      // The trailing shoe lands first. The other knee gathers under the hips
      // while the free hand takes weight, then both feet recover to standing.
      pose[.rightShoe].y += (0.085-pose[.rightShoe].y)*landingBrace
      pose[.leftShoe] += reachDirection*(0.09*landingBrace)
      pose[.leftShoe].y += (0.10-pose[.leftShoe].y)*landingBrace
    }
    if !reduceMotion {
      // Keep the support foot anchored. Retarget the captured crossover onto the airborne shoe.
      let direction = max(-1,min(1,velocity.x*sign/1.1))
      captureSide += (direction-captureSide)*(1-exp(-Float(dt)*15))
      let mirror = (1+captureSide)*0.5
      for joint in [BodyJoint.leftShoe,.rightShoe] {
        let left = joint == .leftShoe
        let a = left ? captured.right : captured.left
        let b = left ? captured.left : captured.right
        let delta = a+(b-a)*mirror
        // Fade the captured crossover before touchdown. A nearly planted
        // outside shoe should not slide sideways with the lifted stride.
        let airborne = pose[joint].y-ankleHeight
        let weight = ramp(airborne,0.018,0.08)*(1-ramp(airborne,0.085,0.19))
        let cross = max(-0.14,min(0.14,delta.x))*captureSide
        let driven = feet.isTakingRecoveryStep || feet.settingApproach ? Float(0) : weight
        pose[joint] += (right*cross + forward*abs(cross)*0.48 + up*max(-0.030,min(0.060,delta.y)))*driven
      }
    }
    let heelRelease = ramp(time, -0.24, -0.10) * (1 - ramp(time, 0.23, 0.48))
    let rearKick = fitted && !reduceMotion
      ? ramp(time,-0.055,0.155)*(1-ramp(time,0.25,0.52))
      : ramp(time,-0.045,0.18)*(1-ramp(time,0.24,0.51))
    if serviceWeight > 0 {
      // A staggered platform stays planted through the load. Extend both
      // legs first, then fold the trailing leg behind the lead-foot landing.
      let lift = up * ankleHeight
      var leadShoe = centre - right * 0.16 + forward * 0.19 + lift
      if let touchdown = game.serveLanding, touchdown.server == side {
        let remaining = vector(touchdown.to.world() - player.pos.world())
        let residual = remaining*min(1,0.24/max(0.001,simd_length(remaining)))
        leadShoe += residual*ramp(time,0.19,0.335)
      }
      // Let the back leg fold, then collect it beneath the belt while the
      // front leg receives the body. A second straight leg looks like a hop.
      let gather = reduceMotion ? 0 : ramp(time,0.27,0.46)*(1-ramp(time,0.49,0.63))
      // Let the trailing knee fold behind the server to counterbalance
      // the racket. Keep the two shoes separated as seen from the baseline.
      let trail: Float = fitted ? (model.isWoman ? 0.085 : 0.11)*rearKick : 0
      var rearShoe = centre + right * (0.20-0.075*rearKick-0.045*gather+trail)
        - forward * (0.22+0.19*rearKick-0.13*gather+trail)
        + lift + up * ((0.265*rearKick+0.043*gather)*actionScale)
      if saraServe, let measured, time > 0.035, time < 0.56 {
        // The serve capture stores the right ankle relative to the left.
        // Follow its sweep after contact, keeping the platform's lead toe
        // fixed and a lane between the shoes as the back knee comes through.
        var gap = measured.rearFoot
        gap.x = max(0.16,gap.x)
        gap.y = max(0,gap.y)
        let follow = 0.73*ramp(time,0.035,0.16)*(1-ramp(time,0.39,0.56))
        rearShoe += (leadShoe+relative(gap)-rearShoe)*follow
      }
      pose[.leftShoe] += (leadShoe - pose[.leftShoe]) * serviceWeight
      pose[.rightShoe] += (rearShoe - pose[.rightShoe]) * serviceWeight
    }
    // Uncoil the pelvis first, the ribcage second, and release the racket last.
    // On a two-handed backhand the right shoulder points toward the net in preparation.
    // The pelvis opens while the shoulders still hold the coil. The hands then travel through.
    let coil = ramp(time, -0.72, -0.23) * finish
    var hipTurn = backhand ? coil * (0.56 - 1.03 * ramp(time, -0.20, 0.035))
      : sideOfBall * drive * (-0.48 + 0.94 * ramp(time, -0.16, 0.05))
    var chestTurn = backhand ? coil * (1.30 - 2.18 * ramp(time, -0.115, 0.125))
      : sideOfBall * drive * (-0.96 + 1.82 * ramp(time, -0.09, 0.10)) * (volley ? 0.42 : 1)
    if volley || slice {
      let set = ramp(time,slice ? -0.61 : -0.29,slice ? -0.24 : -0.12)
      let release = ramp(time,-0.07,slice ? 0.20 : 0.10)
      let hold = set*(1-ramp(time,slice ? 0.21 : 0.095,slice ? 0.56 : 0.30))
      hipTurn = -sideOfBall*hold*(slice ? 0.41 : saraVolley ? 0.29 : 0.22)*(1-0.80*release)
      let turn: Float = saraVolley ? (sideOfBall < 0 ? 0.89 : 0.61) : 0.48
      chestTurn = -sideOfBall*hold*(slice ? 1.12 : turn)*(1-0.72*release)
    }
    if swing.style == .groundstroke && !blocked {
      // Turn as a unit while there is time to read the bounce. The belt
      // starts opening while the lead shoulder is still pointing upcourt.
      let handed: Float = backhand ? 1 : -1
      let set = ramp(time,-0.79,backhand ? -0.32 : -0.38)
      let reset = 1-ramp(time,0.24,0.58)
      let belt = backhand ? 0.97-0.32*open : 0.98
      let beltFinish: Float = 0.65
      let chestFinish: Float = 1.20
      let ribs = backhand ? Float(1.61) : 1.68
      // The outside knee starts to extend before contact. Let that release
      // lead the belt, with the chest following while the hands are still low.
      let plantDrive = feet.plantedSide == 0 ? 0 : pushOff
      let beltRelease = ramp(time,backhand ? -0.184 : -0.225,backhand ? 0.12 : 0.065)
      let ribRelease = ramp(time,backhand ? -0.118 : -0.155,backhand ? 0.163 : 0.135)
      hipTurn = handed*set*(belt-(belt+beltFinish)*beltRelease-0.085*plantDrive)*reset
      chestTurn = handed*set*(ribs-(ribs+chestFinish)*ribRelease-(backhand ? 0.065*plantDrive : 0))*reset
      chestTurn += handed*0.29*mobileSet
      hipTurn += handed*0.08*mobileSet
      chestTurn *= 1-0.29*recoverySet
      hipTurn *= 1-0.16*recoverySet
    }
    if saving || effort?.stroke == .dive {
      let toward = -atan2(simd_dot(reachDirection,right),max(0.22,simd_dot(reachDirection,forward)))
      let lift = ramp(effortTime,wideReturn ? loadStart : windup, min(-0.055,windup*0.5))*(1-ramp(effortTime,0.18,0.52))
      // Turn toward the wide ball before lifting it. The reaching arm can
      // then extend in front of the chest on either side of the court.
      hipTurn += (0.67*toward-hipTurn)*lift
      chestTurn += (0.96*toward-chestTurn)*lift
    }
    hipTurn *= swingDrive
    chestTurn *= swingDrive
    let running = reduceMotion ? 0 : feet.runBlend
    let shuffleTurn = min(0.28,abs(Float(player.velocity.x))*0.065)*(velocity.x*sign >= 0 ? Float(-1) : 1)
    let moveTurn = shuffleTurn+(feet.runYaw-shuffleTurn)*running
    let armSwing = feet.armStride * (1-drive)
    let runner = running > 0.001 ? RunningStride.sample(phase:feet.gaitPhase) : nil
    let runWeight = running*(1-drive)
    let runningHips = runner.map { $0.trunk.x*runWeight } ?? (0.10*armSwing)
    let runningShoulders = runner.map { $0.trunk.y*runWeight } ?? (-0.13*armSwing)
    pose.footRoll = reduceMotion ? .zero : feet.footPitch
    pose.shoeYaw += SIMD2<Float>(repeating:moveTurn*0.73*(1-drive))
    let outsideLoad = max(reboundLunge,lowSave)
    if outsideLoad > 0 {
      let lead = simd_dot(reachDirection,right) >= 0 ? 1 : 0
      let yaw = -atan2(simd_dot(reachDirection,right),max(0.22,simd_dot(reachDirection,forward)))
      let leadHeading = max(-0.94,min(0.94,yaw))
      pose.shoeYaw[lead] += (leadHeading-pose.shoeYaw[lead])*outsideLoad
      pose.shoeYaw[1-lead] += (leadHeading*0.67-pose.shoeYaw[1-lead])*outsideLoad
      pose.footRoll[1-lead] += 0.36*outsideLoad
    }
    let transfer = ramp(time,-0.115,0.10)*(1-ramp(time,0.27,0.54))
    let stepTransfer = ramp(time,-0.18,0.11)*(1-ramp(time,0.25,0.55))
    let rear = leadRight ? 0 : 1, lead = 1-rear
    // The outside heel releases as the hips open. The lead heel takes the load.
    pose.shoeYaw[rear] += -sideOfBall*driveSet*(0.61-0.95*transfer)
    pose.shoeYaw[lead] += -sideOfBall*driveSet*(0.23-0.40*transfer)
    if !reduceMotion {
      pose.footRoll[rear] += 0.34*transfer*driveSet + 0.14*stepIn*stepTransfer
      pose.footRoll[lead] -= 0.13*pushOff*driveSet
    }
    func axis(_ angle: Float) -> CourtPoint3D { right * cos(angle) + forward * sin(angle) }
    let weight = right * sideOfBall * (0.09*kneeLoad-0.072*transfer*driveSet)
    let approaching = game.followingApproach[side]
    let forwardRun = min(1, max(0, simd_dot(player.velocity.world(), forward) / 5))
    let serviceRock = serviceWeight*(0.075*heelRelease-0.068*ramp(time,-0.80,-0.47)*(1-ramp(time,-0.32,-0.13)))
    let stepPressure = stepIn*(0.045*stepTransfer-0.095*kneeLoad)
    let sliceTransfer = slice ? ramp(time,-0.075,0.15)*(1-ramp(time,0.25,0.54)) : 0
    let driveShift: Float = (0.08 + 0.14 * volleyStep) * drive
    let weightForward = forward * (driveShift + serviceRock + stepPressure + 0.13*sliceTransfer)
    let shoeMid = (pose[.leftShoe] + pose[.rightShoe]) / 2
    let offset = shoeMid - centre
    let support = CourtPoint3D(max(-0.19, min(0.19, offset.x)), 0, max(-0.14, min(0.14, offset.z)))
    var pelvis = centre + support * 0.72 + weight + weightForward + up * (0.99 - bend - 0.046*stepIn*kneeLoad + 0.022 * pushOff + hop + leap)
    // Keep the weight transfer out of blocks, runarounds and defensive
    // pickups, which already have their own plant and reach.
    let transferDrive = (!model.isWoman || model.usesFittedStance) && fitted && game.phase == .live
      && swing.style == .groundstroke && !blocked && !insideOut && activePower == nil
      && player.netEffort == nil && game.flight?.rallyDive == nil && (arrival != nil || elapsed != nil)
    // A pusher redirects the forehand with a compact turn and keeps
    // the chest close to the base for the next exchange.
    let commitment: Float = model.playStyle == .pusher && !backhand ? 0.25 : 1
    var firstStride = CourtPoint3D.zero
    if transferDrive {
      // Sit over the outside shoe as it accepts the load. A wide plant
      // already carries the belt out over the foot in plantShift below.
      let shoe = backhand ? feet.left : feet.right
      let outside = right*sideOfBall
      let base = (1-ramp(shoe.y,0.005,0.055))*(1-ramp(speed,1.1,3.4))
      // The two-handed turn stays on the left leg until the right foot
      // steps across. Keep the hips behind the hands as the belt opens.
      let press = backhand
        ? base*ramp(time,-0.36,-0.20)*(1-ramp(time,-0.17,-0.060))
        : base*ramp(time,-0.39,-0.215)*(1-ramp(time,-0.19,-0.065))
      // The standard rig already shifts laterally during the turn. Allow
      // less extra travel there, and a smaller drop from a lower ready pose.
      let width, depth: Float
      switch model {
      case .sara: (width,depth) = (backhand ? 0.062 : 0.072,0.036)
      case .raul: (width,depth) = (0.055,0.027)
      default:
        width = backhand ? 0.040 : 0.050
        depth = 0.026 - 0.4*model.readyDrop
      }
      let room = max(0,min(width,simd_dot(shoe-pelvis,outside)-0.14))
      // Let the outside leg take the load even on a compact forehand.
      // Keep the shorter forward transfer and follow-through for pushers.
      let lateralLoad: Float = commitment < 1 ? 0.80 : 1
      pelvis += (outside*(room*lateralLoad) - (forward*(backhand ? 0.046 : 0.034) + up*(depth*(1-lowBall)))*commitment)*press

      // Follow actual recovery travel. A player holding the finish
      // should not tip toward centre before starting the first step.
      if driveRecoveryTime != nil {
        // The longer stride needs more time to brace on the lead leg.
        let gather = !model.isWoman
          ? ramp(time,0.115,0.265)*(1-ramp(time,0.345,0.515))
          : ramp(time,0.085,0.23)*(1-ramp(time,0.31,0.49))
        firstStride = velocity*(gather*commitment/max(3.2,speed))
        // Keep the hips over the pushing foot until the other shoe
        // lands. Lead with the chest without dragging the loaded toe.
        pelvis += firstStride*(model.isWoman ? 0.039 : 0.009) - up*(0.033*simd_length(firstStride))
      }
    }
    if raulServe {
      // Coil over the rear shoe, then press toward the lead toe. Let
      // the authored contact pass through unchanged before moving the
      // belt over the landing leg and recovering to the split step.
      let rock = ramp(time,-0.62,-0.33)*(1-ramp(time,-0.31,-0.16))
      let press = ramp(time,-0.32,-0.17)*(1-ramp(time,-0.155,-0.06))
      let land = ramp(time,0.08,0.34)*(1-ramp(time,0.40,0.60))
      pelvis += (right*0.026-forward*0.012)*rock + (forward*0.043-right*0.048)*press
      pelvis += (forward*0.045-right*0.069)*land
    }
    if saraServe {
      // Drive from the loaded back leg toward the front toe. Clear the
      // adjustment before the strike so the existing reach stays intact.
      let press = ramp(time,-0.42,-0.20)*(1-ramp(time,-0.18,-0.055))
      pelvis += (forward*0.056-right*0.082)*press - up*(0.032*kneeLoad)
      // Receive the weight over the left knee, then push away from it as
      // the recovery hop begins. Both legs are fitted to this shift below.
      let land = ramp(time,0.09,0.345)*(1-ramp(time,0.405,0.56))
      pelvis += (forward*0.072-right*0.105)*land - up*(0.035*landingLoad*land)
    }
    // At a stretched pickup the pelvis passes over the outside shoe before the rear leg gathers.
    // Weight shifts laterally on a sideline chase and forward on a short ball.
    if outsideLoad > 0 {
      let lead: BodyJoint = simd_dot(reachDirection,right) >= 0 ? .rightShoe : .leftShoe
      let distance = simd_dot(pose[lead]-pelvis,reachDirection)
      pelvis += reachDirection * min(0.16,max(0,distance-0.10))*outsideLoad
    }
    if game.phase == .live, game.flight?.hitter == 1-side {
      // Sink into the split step, then release before the hitting stride.
      let anticipation: Float = reduceMotion ? 0 : 0.013 * (1 - swingDrive)
      pelvis.y -= (model.readyDrop + anticipation)*readiness*(1-drive)*(1-rush)
    }
    var plantLoad = CourtPoint3D.zero
    if feet.plantedSide != 0 {
      // Carry the belt over the outside knee as the shot loads, then send it
      // toward the stepping shoe while the shoulders finish their rotation.
      let pressure = ramp(time,-0.33,-0.16)*(1-ramp(time,-0.13,0.04))
      let outside = feet.plantedSide > 0 ? feet.right : feet.left
      let toPlant = (outside.x-pelvis.x)*sign*feet.plantedSide
      plantLoad = right*feet.plantedSide*(max(0,min(0.31,toPlant-0.075))*pressure-0.072*feet.push)
      plantLoad.y = -0.044*pressure-0.038*feet.push
    }
    // The shoe can touch down during the load. Transfer the pelvis toward
    // that footprint over several frames, even when the plant arrives late.
    let loadChange = plantLoad-plantShift
    let transferLimit = Float(max(0,dt))*2.4
    plantShift += loadChange*min(1,transferLimit/max(0.0001,simd_length(loadChange)))
    pelvis += plantShift + right*(0.035*splitLean) + (up * 0.048 - right * 0.087) * scissor
    if fullForehand {
      let grounded = driveSet*(1-ramp(speed,1.7,3.4))
      pelvis += forward*(0.09*pushOff*grounded)
      pelvis.y += 0.032*(1-lowBall)*pushOff*grounded
    }
    if !reduceMotion {
      pelvis.y += max(-0.07,min(0.06,captured.pelvis))
      // Lower the belt as weight settles onto the support leg. Backpedals
      // and side steps retain a wider, lower base than a straight sprint.
      let shuffle = 1-running
      let locomotion = rush*(1-serviceWeight)*(1-jump)*(1-dive)*(1-pushOff)
      pelvis.y -= locomotion*(0.028+0.044*shuffle+0.043*feet.supportCompression)
      if compactRun {
        // Keep the recovery stride light. The authored knee load and
        // contact height take over unmodified when preparing the shot.
        pelvis.y += locomotion*runWeight*(0.011+0.017*feet.supportCompression)
      }
    }
    pelvis += relative(receiver.hips) + forward*0.065*transfer*driveSet*swingDrive
    pelvis.y += (runner?.trunk.z ?? 0)*runWeight
    let runDirection = unit(velocity,fallback:forward)
    let courtStride = runWeight*(1-serviceWeight)*(1-jump)*(1-dive)
    let supportSide = cos(2*Float.pi*(feet.gaitPhase-0.18))
    let runAcross = right*cos(feet.runYaw)+forward*sin(feet.runYaw)
    pelvis -= runAcross*(0.024*supportSide*courtStride)
    // Move the seat back as the knees take weight on a low ball. The rib
    // cage will incline over this base, leaving room for the racket to pass.
    let loading = (1-serviceWeight)*(1-jump)*(1-dive)*(reduceMotion ? Float(0) : 1)
    let hipHinge = loading*min(1,0.48*feet.supportCompression*rush+0.57*kneeLoad*(0.4+lowBall*0.6)+0.48*lowSave)
    pelvis -= forward*(0.055*hipHinge)
    let room = effort.map { hypot(position($0.target).x-centre.x,$0.target.z-centre.z) } ?? 1
    let stretch = ramp(room,0.64,1.16)
    // Leave room between the rib cage and the ball for a bent arm and
    // half a racket. A close reflex save loads behind the outside shoe.
    // Load the outside leg while the incoming ball still has flight time.
    // For a full dive the trajectory below already supplies the hip drop.
    pelvis.y -= 0.14*outsidePlant
    pelvis += reachDirection*((-0.12+0.28*stretch)*dive)
    if !extendedDive { pelvis.y -= 0.47*dive }
    // Keep a low reflex save above the folded knees as the shoes slide back.
    if slidingSave > 0 { pelvis.y += (0.37-0.10*landingBrace-pelvis.y)*slidingSave }
    pelvis.y += 0.30*reboundLunge
    pelvis -= forward*retreat
    if fitted {
      let drive: Float = model.isWoman ? 0.055 : 0.035
      pelvis += reachDirection*(drive*reboundLunge*stretch)
    }
    if airborneDive > 0 {
      let landing = ramp(effortTime,0.025,0.17)
      pelvis.y += (0.39-0.22*landing-pelvis.y)*airborneDive
    }
    // Lead the drive with the hips. On the serve, hold the tossing shoulder up until release.
    let powerCoil: Float = activePower == .rally ? (backhand ? 0.18 : -0.24) : activePower == .ace ? -0.35 : 0
    // Turn over a flexed knee even on a rushed return. Keep a smaller
    // backswing, with the belt starting to unwind before the shoulders.
    if movingSwing > 0 {
      let belt = -sideOfBall*(0.43-0.91*ramp(time,-0.185,0.08))
      let ribs = -sideOfBall*(1.02-1.90*ramp(time,-0.122,0.17))
      hipTurn += (belt-hipTurn)*movingSwing
      chestTurn += (ribs-chestTurn)*movingSwing
    }
    let carriedHipYaw = runningHips + powerCoil * (1 - 1.6 * ramp(time,-0.20,0)) * coil + moveTurn * (1 - drive)
    var hips = axis(hipTurn + carriedHipYaw)
    let unitTurn = reduceMotion ? 0 : 0.08*driveSet*(1-ramp(time,-0.16,0.07))
    let turnRange: Float = blocked ? (slice || volley ? 0.84 : 0.42+0.58*movingSwing) : 1+unitTurn
    var shoulders = axis(runningShoulders + chestTurn * turnRange + powerCoil * (1 - 1.8 * ramp(time,-0.12,0.12)) * coil
      + moveTurn * (1 - (backhand ? coil : drive)))
    if let measured, swing.style == .serve || swing.style == .overhead {
      // Keep the pelvis short of the full unit turn. At the trophy the
      // tossing shoulder faces the net while the hitting shoulder stays back.
      let blend = 0.94 * motionWeight
      let hipYaw = max(-1.17,min(1.40,measured.hipYaw))
      let shoulderYaw = max(swing.style == .serve ? -2.04 : -1.88,min(1.52,measured.chestYaw))
      hips = unit(hips + (axis(hipYaw)-hips)*blend,fallback:right)
      shoulders = unit(shoulders + (axis(shoulderYaw)-shoulders)*blend,fallback:right)
    }
    if let measured, swing.style == .groundstroke && !blocked {
      // Retain each player's contact geometry. The captured chest follows
      // the pelvis through preparation and turns through the outgoing ball.
      let amount = motionWeight*(planted ? 0.17 : 0.20)
      hips = unit(hips+(axis(max(-1.25,min(1.12,measured.hipYaw)))-hips)*amount*0.48,fallback:right)
      var capturedYaw = measured.chestYaw
      if forehand, time > -0.23, time < -0.025, let loaded = CapturedStroke.sample(.forehand,at:-0.23) {
        // Keep the non-hitting shoulder closed during the initial pelvic release.
        capturedYaw = loaded.chestYaw+(capturedYaw-loaded.chestYaw)*ramp(time,-0.09,-0.025)
      }
      shoulders = unit(shoulders+(axis(max(-1.62,min(1.66,capturedYaw)))-shoulders)*amount,fallback:right)
    }
    if saraSwing {
      // Load over the outside hip, then let the belt turn first. A runner
      // has less time for a full coil than a player waiting on the bounce.
      let load = ramp(time,-0.66,-0.30)*(1-ramp(time,0.20,0.47))
      let turn = 1-0.26*rush
      let belt = -0.65*turn + (0.65*turn+0.50)*ramp(time,-0.205,0.062)
      let chest = -1.45*turn + (1.45*turn+0.99)*ramp(time,-0.136,0.118)
      hips = unit(hips+(axis(belt)-hips)*(0.68*load),fallback:right)
      shoulders = unit(shoulders+(axis(chest)-shoulders)*(0.75*load),fallback:right)
    }
    // A change in the estimated contact window can switch a run into a block
    // within one tick. The pelvis and rib cage still have rotational inertia.
    let useMomentum = fitted && game.phase == .live
    func continuousAxis(_ line: CourtPoint3D, previous: Float?, speedLimit: Float,
                        momentum: inout TurnMomentum, acceleration: Float, range: Float) -> CourtPoint3D {
      let next = atan2(simd_dot(line,forward),simd_dot(line,right))
      if useMomentum {
        // The shortest arc between a sprint and a backhand can run behind
        // the player. Unwind through the net-facing stance instead, keeping
        // the head on the same side of the shoulder line throughout.
        let target = min(range,max(-range,next))
        guard let previous, dt > 0 else { momentum = TurnMomentum(); return axis(target) }
        let step = momentum.step(gap:target-previous,limit:speedLimit,dt:Float(dt),acceleration:acceleration)
        let yaw = min(range,max(-range,previous+step))
        if yaw != previous+step { momentum = TurnMomentum() }
        return axis(yaw)
      }
      momentum = TurnMomentum()
      guard let previous, dt > 0 else { return line }
      let gap = atan2(sin(next-previous),cos(next-previous))
      let limit = speedLimit*Float(dt)
      return axis(previous+min(limit,max(-limit,gap)))
    }
    let shoulderRelease = ramp(time,-0.16,-0.045)*(1-ramp(time,0.13,0.29))
    if insideOutTurn > 0 {
      let hipYaw = atan2(simd_dot(hips,forward),simd_dot(hips,right))
      hips = axis(hipYaw + (hipYaw - carriedHipYaw) * 0.2 * insideOutTurn)
    }
    hips = continuousAxis(hips,previous:lastHipYaw,speedLimit:(6.2+8.5*shoulderRelease)*(1+0.2*insideOutTurn),momentum:&hipMomentum,acceleration:125+160*shoulderRelease,range:1.46)
    lastHipYaw = atan2(simd_dot(hips,forward),simd_dot(hips,right))
    shoulders = continuousAxis(shoulders,previous:lastShoulderYaw,speedLimit:8.5+(useMomentum ? 9 : 16)*shoulderRelease,momentum:&chestMomentum,acceleration:165+245*shoulderRelease,range:swing.style == .serve ? 2.10 : 1.82)
    if (backhand && swing.style == .groundstroke) || useMomentum {
      let belt = lastHipYaw ?? 0
      let ribs = atan2(simd_dot(shoulders,forward),simd_dot(shoulders,right))
      let separation = atan2(sin(ribs-belt),cos(ribs-belt))
      // Let the pelvis follow once spinal rotation reaches its range on an
      // open base. Both hands can still drive around the front shoulder.
      let connected = ribs-max(-1.01,min(1.01,separation))
      hips = axis(connected)
      lastHipYaw = connected
    }
    if activePower == .rally { pelvis += forward * (0.095 * pushOff) }
    var wrongStep = CourtPoint3D.zero
    if side == 1, let winner = game.flight, winner.power != nil {
      let elapsed = Float(winner.elapsed)
      let reaching = ramp(elapsed,0.075,0.29) * (1 - ramp(elapsed,0.39,0.74))
      let direction: Float = (winner.landing.x >= player.pos.x) != model.leftHanded ? 1 : -1
      wrongStep = CourtPoint3D(direction,0,0) * (reduceMotion ? 0.06 : 0.18) * reaching
      pelvis += wrongStep * 0.35
    }
    @inline(never) func balanceOverFeet() {
      if fitted && groundedStroke && swing.style == .groundstroke && !saving && driveRecoveryTime != nil {
        // Push off the front toe when reversing into recovery. A trailing
        // leg stretched behind the moving hips cannot support a second squat.
        let returning = ramp(time,0.025,0.15)*(1-ramp(time,0.43,0.56))
        for i in 0...1 where returning > 0 {
          let shoe: BodyJoint = i == 0 ? .leftShoe : .rightShoe
          let socket = pelvis+hips*(i == 0 ? -0.14 : 0.14)
          var ray = pose[shoe]-socket
          ray.y = 0
          let span = simd_length(ray)
          let excess = max(0,span-0.54)
          if excess > 0 {
            let release = returning*ramp(excess,0,0.14)
            pose[shoe] -= ray*(excess*release/span)
            pose[shoe].y += min(0.085,excess*0.32)*release
          }
        }
      }
      if saraGroundstroke || saraVolley || saraSmash {
        // Give the swinging shoe a lane over the planted foot during a
        // crossover. A wide step needs no lift. Use the approach direction
        // when the two soles are level, then favour the already raised toe.
        let gap = pose[.rightShoe]-pose[.leftShoe]
        let close = 1-ramp(hypot(gap.x,gap.z),0.08,0.34)
        let pass = ramp(gap.y+0.018*simd_dot(velocity,right),-0.055,0.055)
        let lift = max(0,0.18-abs(gap.y))*close*(1-feet.approachRun*ramp(abs(simd_dot(gap,right)),0.08,0.16))
        pose[.rightShoe].y += lift*pass
        pose[.leftShoe].y += lift*(1-pass)
      }
      if saraGroundstroke && backhand && runningBackhandSerial == serial {
        // Once the leading shoe has left the ground on a running backhand,
        // let the ankle uncurl. Holding the push-off roll here points the
        // toe back under the knee while the shin is still moving forward.
        let raised = pose[.rightShoe].y-0.06-0.14*sin(pose.heelPitch)
        let release = ramp(raised,0.006,0.065)*ramp(pose.footRoll.y,0.30,0.50)
        pose.footRoll.y *= 1-0.50*release
      }
      // On a low put-away the racket-side shoe is already descending.
      // Settle it as the run turns into a shuffle. Let high smashes jump.
      if saraSmash && effort == nil {
        let low = 1-ramp(strike.y,2.14,2.17)
        let arrive = ramp(time,-0.18,-0.035)*(1-ramp(time,0.01,0.105))
        let grounded = low*arrive*ramp(running,0.05,0.28)
        let floor = 0.06+0.14*sin(pose.heelPitch)
        let height = max(0,pose[.rightShoe].y-floor)
        pose[.rightShoe].y -= height*height/(height+0.012)*grounded
      }
      if saraVolley || (approach == nil && saraGroundstroke && (forehand || blocked)) {
        // Bring the last stride under the hip before the knee has to lock.
        // On the run the outside shoe takes the load. With time to step in,
        // the front shoe takes it while the back heel comes through.
        let load = ramp(time,-0.235,-0.048)*(1-ramp(time,0.072,0.225))
        let transfer: Float = saraVolley ? (sideOfBall > 0 ? 1 : 0) : backhand ? 1 : ramp(stepIn,0.20,0.62)
        let floor = 0.06+0.14*sin(pose.heelPitch)
        let shoeHeight = SIMD2(pose[.leftShoe].y-floor,pose[.rightShoe].y-floor)
        for i in 0...1 {
          let shoe: BodyJoint = i == 0 ? .leftShoe : .rightShoe
          let socket = pelvis+hips*(i == 0 ? -0.14 : 0.14)
          var reach = pose[shoe]-socket
          reach.y = 0
          let span = simd_length(reach)
          let support = i == 0 ? transfer : 1-transfer
          let limit: Float = 0.54-0.1*support
          let adjustment = max(0,span-limit)
          let unloaded = ramp(pose[shoe].y-floor,0.002,0.055)
          let move = max(unloaded,ramp(adjustment,0.07,0.24))
          pose[shoe] -= reach*(load*adjustment*move/max(0.001,span))
          // A running volley can reverse the usual order of support.
          // Release the rolling toe as its mate lands. On a shuffle, wait
          // for the other footprint before allowing the trailing step.
          let low = saraVolley ? 1-ramp(strike.y,0.65,0.95) : 0
          let roll = ramp(pose.footRoll[i],0.20,0.52)
          let takeLoad = ramp(pose.footRoll[1-i],0.24,0.48)*ramp(time,-0.115,0.004)
          // A crossing step may still be lifted above its gait target.
          let free = (1-ramp(i == 0 ? feet.right.y : feet.left.y,0.001,0.025))*(1-running)
            * (1-ramp(shoeHeight[1-i],0.004,0.024))
          let release = max(roll*ramp(time,-0.083,0.058),free*ramp(time,-0.065,-0.01))
          let pressure = support*(1-low*release)+(1-support)*takeLoad*low
          pose[shoe].y += (floor-pose[shoe].y)*pressure*load
        }
      }
      if saraVolley {
        // Gather the recovery step beneath the body. The approaching
        // foot can still be travelling away from a late contact as the
        // runner starts to turn, leaving the hips between two wide feet.
        let gather = ramp(time,-0.07,0.10)*(1-ramp(time,0.20,0.30))
        for i in 0...1 {
          let shoe: BodyJoint = i == 0 ? .leftShoe : .rightShoe
          var stride = pose[shoe]-pelvis
          stride.y = 0
          let span = simd_length(stride)
          let unroll = 0.035+0.075*running*ramp(time,0.08,0.19)
          let free = ramp(pose[shoe].y-0.06-0.14*sin(pose.heelPitch),0,unroll)
          let excess = max(0,span-0.56)
          pose[shoe] -= stride*(gather*free*excess/max(0.001,span))
        }
      }
      // Closing straight onto a chest-high block can put both feet in
      // one lane. Project the landing just ahead of the moving belt,
      // then hold that court position through the change of direction.
      if saraVolley && time > -0.16 && time < 0.16 {
        let shoe: BodyJoint = sideOfBall < 0 ? .rightShoe : .leftShoe
        if time <= 0 {
          let gap = pose[.rightShoe]-pose[.leftShoe]
          let close = 1-ramp(hypot(gap.x,gap.z),0.13,0.26)
          let advancing = ramp(simd_dot(velocity,forward),2.2,3.0)*ramp(strike.y,0.85,1.2)
          let width: Float = shoe == .rightShoe ? 0.10 : -0.10
          let mark = centre+velocity*(0.04-time)+right*width
          volleyMark = (shoe,mark,close*advancing)
        }
        if let mark = volleyMark, mark.shoe == shoe {
          let land = ramp(time,-0.115,-0.016)*(1-ramp(time,0.028,0.156))*mark.load
          let change = mark.landing-pose[shoe]
          pose[shoe] += CourtPoint3D(change.x,0,change.z)*land
          let swing = ramp(time,-0.15,-0.08)*(1-ramp(time,-0.08,-0.006))
          pose[shoe].y += 0.076*swing*mark.load
        }
      } else { volleyMark = nil }
      if baseline, let read = approach {
        // Transfer over the staggered base, independent of the direction
        // of the preceding chase. Avoid stacking the running hip shift and
        // the open-stance push on top of the player's actual forward step.
        let pressure = ramp(time,-0.18,0.10)
        let amount = ramp(time,-0.295,-0.125)*(1-ramp(time,0.145,0.34))
        let offset = right*sideOfBall*(0.065-0.098*pressure)+forward*(0.20*pressure-0.062)
        let anchor = read.runner+stanceOffset+offset
        pelvis.x += (anchor.x-pelvis.x)*amount
        pelvis.z += (anchor.z-pelvis.z)*amount
      }
      // Keep some flex through the strike. A low contact comes from the
      // knees so the upper body can rotate without folding at the waist.
      if runningStroke || approach != nil {
        let cushion = ramp(time,-0.21,-0.055)*(1-ramp(time,0.07,0.24))
        pelvis.y -= (0.042+0.072*lowBall)*cushion
      }
      // Lower the hips over the extended support leg before its knee can lock straight.
      for (shoe, hipOffset) in [(pose.ankleTarget(0), -hips * 0.14), (pose.ankleTarget(1), hips * 0.14)] {
        let leg = pelvis + hipOffset - shoe
        let legLength: Float = 0.936
        let height = sqrt(max(0.30, legLength * legLength - leg.x * leg.x - leg.z * leg.z))
        pelvis.y = min(pelvis.y, shoe.y + height)
      }
      if model.usesFittedStance, saraVolley, let prior = lastMatchPose, dt > 0,
         let stamp = prior.sampleTime, game.time >= stamp, game.time-stamp <= 0.05 {
        // When the trailing toe lifts, the leg-length constraint can release
        // in one tick. Extend the loaded knee progressively after touchdown.
        let landing = ramp(time,0.09,0.15)*(1-ramp(time,0.23,0.30))
        let belt = (prior[.leftHip].y+prior[.rightHip].y)*0.5
        pelvis.y -= max(0,pelvis.y-belt-2.1*Float(dt))*landing
      }
    }
    balanceOverFeet()
    if serviceWeight > 0 {
      // Turn the back shoe toward the net as its heel unloads. Express
      // the heading relative to the same pelvic rotation used by the skin.
      let open = ramp(time, -0.205, 0.10)
      let pivot = SIMD2<Float>(-0.37 * (1 - open), -1.27 + 1.20 * open)
      let hipHeading = SIMD2<Float>(repeating: 0.27 * (lastHipYaw ?? 0))
      pose.shoeYaw += (pivot - hipHeading - pose.shoeYaw) * serviceWeight
      let roll = SIMD2<Float>(0.10 * heelRelease, 0.38 * heelRelease + 0.22 * rearKick)
      pose.footRoll += (roll - pose.footRoll) * serviceWeight
    }
    // Drive the torso in the direction of the first step. When braking into
    // the outside leg the acceleration reverses before the feet do.
    var movingLean = velocity*0.006+acceleration*0.0065
    movingLean *= min(1,0.135/max(0.001,simd_length(movingLean)))*rush*(1-0.62*drive)
    if reduceMotion { movingLean *= 0.30 }
    var chest = pelvis + up * (0.49 - 0.018 * kneeLoad) + movingLean
      + forward * (0.015 + receiver.lean + kneeLoad * (0.065 + lowBall * 0.08))
    chest += runDirection*(0.079*courtStride)-up*(0.009*courtStride)
    chest += forward*(0.108*hipHinge)-up*(0.016*hipHinge)
    if transferDrive {
      // Carry the ribs over the front leg after contact. Let the hips
      // lead the change of direction while the racket wraps across.
      // A two-handed finish stays closer to the centre of the stance.
      let carry = backhand
        ? ramp(time,0.085,0.185)*(1-ramp(time,0.215,0.38))
        : ramp(time,0.055,0.16)*(1-ramp(time,0.18,0.36))
      let through: Float = model.isWoman ? 0.056 : 0.048
      let across: Float = backhand ? 0.020 : -0.034
      chest += (forward*through+right*across)*(carry*commitment) + firstStride*(model.isWoman ? 0.046 : 0.060)
    }
    if swing.style == .groundstroke && !blocked {
      let throughLow = lowBall*ramp(time,-0.28,-0.09)*(1-ramp(time,0.08,0.25))
      chest += forward*0.105*throughLow - up*0.044*throughLow
    }
    // Lean into the low first volley; retain the shot finish as the first approach step starts.
    if swing.style == .serve {
      let arch = ramp(time,-0.55,-0.26)*(1-ramp(time,-0.195,-0.012))
      let carry = ramp(time,-0.095,0.082)*(1-ramp(time,0.17,0.45))
      // Hinge over the loaded hips, keep the tossing side high, then
      // straighten through the toss and absorb the landing over the lead knee.
      chest += forward * (0.055*kneeLoad + 0.10*carry + 0.124*landingLoad)
        - right * (0.080*arch) - up * (0.035*kneeLoad + 0.036*landingLoad)
      if saraServe {
        // Let the ribs trail the hips through leg drive, then fold forward
        // over the landing foot as the racket finishes across the body.
        let through = ramp(time,0.045,0.225)*(1-ramp(time,0.32,0.50))
        chest -= forward*(0.068*arch*(1-ramp(time,-0.18,-0.055)))
        chest += (forward*0.082-up*0.030)*through
      }
    }
    if slice { chest += (forward*0.07-up*0.028)*sliceTransfer }
    if volley { chest += (right * sideOfBall * 0.10 + forward * 0.12) * kneeLoad }
    if baseline {
      // Keep the sternum just ahead of the belt through the turn.
      // A low contact uses knee flexion instead of a folded spine.
      let amount = ramp(time,-0.24,-0.11)*(1-ramp(time,0.16,0.33))
      let lean = forward*(0.072+0.048*lowBall)+up*0.478
      chest += (pelvis+lean-chest)*amount
    }
    if approaching {
      let carry = approach == nil ? 1 : ramp(time,0.025,0.19)
      chest += forward * (0.12 * forwardRun * carry)
    }
    chest += (reachDirection * (0.16+0.23*stretch) - up * 0.22) * dive + wrongStep
    chest += (reachDirection*0.19-up*0.11)*lowSave
    // The chest follows the first step as the loaded shoe pushes away.
    chest += right*(0.029*splitLean)
    chest.y -= 0.045*landingBrace
    // A scrambling defender leans from the hips. Preserve the length of
    // the trunk and keep the shoulders above the belt through the scoop.
    let defensiveReach = max(dive, lowSave)
    if defensiveReach > 0 {
      let spine = chest - pelvis
      let horizontal = CourtPoint3D(spine.x, 0, spine.z)
      let prone = 0.47*airborneDive
      let lean = unit(horizontal+reachDirection*prone, fallback: forward)
        * min(0.31+0.175*airborneDive, simd_length(horizontal)+prone)
      let supported = pelvis + lean + up * sqrt(0.49*0.49 - simd_length_squared(lean))
      chest += (supported-chest)*defensiveReach
    }
    let pelvicTilt = 0.012*supportSide*courtStride*feet.supportCompression
    pose[.leftHip] = pelvis-hips*0.14+up*pelvicTilt
    pose[.rightHip] = pelvis+hips*0.14-up*pelvicTilt
    if slidingSave > 0 {
      for i in 0...1 {
        let shoe: BodyJoint = i == 0 ? .leftShoe : .rightShoe
        let socket = pose[i == 0 ? .leftHip : .rightHip]
        var mark = socket - reachDirection*(i == 0 ? 0.70 : 0.79) + hips*(i == 0 ? -0.08 : 0.08)
        mark.y = 0.075 + 0.045*(1-landingBrace)
        pose[shoe] += (mark-pose[shoe])*slidingSave
      }
    }
    if airborneDive > 0 {
      // Keep the sliding ankle behind its hip through touchdown. If ankle
      // and hip coincide vertically the leg would have to fold almost 180°
      // and no knee plane could clear the grass at these two fixed endpoints.
      let gather = ramp(effortTime,0.018,0.115)*(1-ramp(effortTime,0.37,0.73))*airborneDive
      for i in 0...1 {
        let shoe: BodyJoint = i == 0 ? .leftShoe : .rightShoe
        let socket = pose[i == 0 ? .leftHip : .rightHip]
        let behind = simd_dot(socket-pose[shoe],reachDirection)
        let gap = max(0,(i == 0 ? 0.34 : 0.41)-behind)
        pose[shoe] -= reachDirection*(gap*gather)
      }
    }
    let overheadLoad = swing.style == .serve || swing.style == .overhead
    let tiltAmount: Float = activePower == .ace || activePower == .overhead ? 0.13 : 0.095
    var shoulderTilt = overheadLoad ? tiltAmount * (ramp(time,-0.46,-0.20) - 1.70 * ramp(time,-0.15,0.015)) * finish : 0
    if let measured, overheadLoad {
      shoulderTilt += (measured.tilt-shoulderTilt)*motionWeight*0.60
      let trophy = ramp(time,-0.54,-0.32)*(1-ramp(time,-0.19,-0.045))
      shoulderTilt += (swing.style == .serve ? 0.041 : 0.029)*trophy
    }
    shoulderTilt += simd_dot(movingLean,shoulders)*0.19*(1-drive)
    if swing.style == .groundstroke && !blocked { shoulderTilt += sideOfBall*0.042*low }
    if backhand && swing.style == .groundstroke && !blocked {
      // The left shoulder dips with the low backswing and comes up behind
      // the left hand as it drives the two-handed finish.
      shoulderTilt += 0.041*lowBall*(ramp(time,-0.10,0.14)*finish-kneeLoad)
    }
    if model.isWoman, fitted, let service {
      // Bring the tossing shoulder over the front foot as the ball
      // rises. Keep the legal toe mark and the toss trajectory fixed.
      let t = Float(service.tossProgress ?? 0)
      let cradle = serviceWeight*(1-ramp(t,0.02,0.20))
      let reach = ramp(t,0.07,ServiceToss.release)*(1-ramp(t,0.33,0.48))
      chest += (forward*0.071-up*0.025)*cradle
      chest += (forward*0.137-right*0.024)*reach
      shoulderTilt += 0.031*reach
      pose.tossFollow = ramp(t,ServiceToss.release-0.041,0.395)*(1-ramp(t,0.85,0.97))
    }
    shoulderTilt -= 0.052*landingBrace
    let halfWidth = sqrt(max(0.002,0.22*0.22-shoulderTilt*shoulderTilt))
    pose[.leftShoulder] = chest - shoulders * halfWidth + up * shoulderTilt
    pose[.rightShoulder] = chest + shoulders * halfWidth - up * shoulderTilt
    let chestFront = unit(simd_cross(up,shoulders),fallback:forward)
    let chestYaw = atan2(simd_dot(shoulders,forward),simd_dot(shoulders,right))
    if dt>0 && !reduceMotion {
      let tick = min(0.033,Float(dt)), prev = lastShoulderYaw ?? chestYaw
      let turning = atan2(sin(chestYaw-prev),cos(chestYaw-prev))/Float(dt)
      let lateral = velocity.x*sign
      // Loose hair follows the head's turn as well as the body beneath it.
      let headTurn = model.isWoman ? (gaze.x-(lastHairGaze ?? gaze.x))/Float(dt) : 0
      let wanted = SIMD2<Float>(max(-0.48,min(0.48,-0.044*turning-0.035*headTurn-0.025*lateral)),
        max(-0.26,min(0.38,-simd_dot(velocity,forward)*0.035 - 0.16*pushOff + 0.18*landingLoad)))
      lastHairGaze = gaze.x
      // Relative airflow trails a running player; the hem keeps rotating
      // briefly when the hips brake after a stroke.
      let trail = SIMD2<Float>(velocity.x,velocity.z)*(-0.006)+SIMD2<Float>(acceleration.x,acceleration.z)*(-0.0011)
      let wantedTwist = max(-0.27,min(0.27,-turning*0.021))
      if model.usesSharedCourtRig {
        let step = Float(dt)
        (hair,hairVelocity) = SaraCourtMotion.follow(hair,velocity:hairVelocity,target:wanted,rate:14,dt:step)
        let cloth = SaraCourtMotion.follow(SIMD3<Float>(clothLag,clothTwist),
          velocity:SIMD3<Float>(clothVelocity,twistVelocity),target:SIMD3<Float>(trail,wantedTwist),rate:12,dt:step)
        clothLag = [cloth.position.x,cloth.position.y]
        clothTwist = cloth.position.z
        clothVelocity = [cloth.velocity.x,cloth.velocity.y]
        twistVelocity = cloth.velocity.z
      } else {
        hairVelocity += ((wanted-hair)*118-hairVelocity*16)*tick
        hair += hairVelocity*tick
        clothVelocity += ((trail-clothLag)*92-clothVelocity*15)*tick
        clothLag += clothVelocity*tick
        twistVelocity += ((wantedTwist-clothTwist)*115-twistVelocity*15)*tick
        clothTwist += twistVelocity*tick
      }
    } else if reduceMotion {
      hair = .zero; hairVelocity = .zero; lastHairGaze = nil
      clothLag = .zero; clothVelocity = .zero; clothTwist = 0; twistVelocity = 0
    }
    if model.usesSharedCourtRig { pose.hairTipLag = SaraCourtMotion.tipLag(velocity:hairVelocity) }
    pose.fabricLag = clothLag
    pose.hemTwist = clothTwist
    lastShoulderYaw = chestYaw; pose.hairSway = hair
    pose.applyBreeze(at: game.time, position: player.pos, side: side,
      venue: game.settings.matchVenue, reduceMotion: reduceMotion)
    pose.curlOffsets = curls.sample(model:model,pose:pose,reduced:reduceMotion)
    // Track the knees outward over the wider base as the feet plant for the shot.
    // Keep the loaded hard-court footprint during the stroke. Release with the
    // push off, so a moving hip or changing reach cannot drag the support shoe.
    let lowPlant = reboundLunge > 0.85 || (lowSave > 0.78 && leap < 0.012)
    var supportFoot: Int?
    if let foot = feet.approachSupport {
      supportFoot = foot
    } else if feet.brakingDrive || feet.openingRecovery, feet.plantedSide != 0, game.settings.surface != .clay {
      supportFoot = feet.plantedSide > 0 ? 1 : 0
    } else if saraDrive && stepIn > 0.5 && time >= -0.045 && time <= 0.105 && speed < 1.7 {
      supportFoot = 0
    } else if !extendedDive && game.settings.surface == .hard && !reduceMotion {
      if lowPlant { supportFoot = simd_dot(reachDirection,right) >= 0 ? 1 : 0 }
      else if fitted && stepIn > 0.5 && time >= -0.045 && time <= 0.155 && swing.style == .groundstroke {
        supportFoot = leadRight ? 1 : 0
      }
      else if feet.plantedSide != 0 && feet.push < 0.1 { supportFoot = feet.plantedSide > 0 ? 1 : 0 }
    }
    // Once the toe rolls off, wait for a new plant request. Otherwise
    // the same raised shoe is pinned and released on alternating ticks.
    if releasedSupport != supportFoot { releasedSupport = nil }
    if fitted, let i = supportFoot {
      let shoe = pose[i == 0 ? .leftShoe : .rightShoe]
      let lift = shoe.y-0.06-0.14*sin(pose.heelPitch)
      if releasedSupport == i || (supportMark?.foot != i && lift > 0.012) {
        supportFoot = nil
      } else if let mark = supportMark, mark.foot == i {
        let drift = hypot(shoe.x-mark.sole.x,shoe.z-mark.sole.z)
        let ankle = pose.ankleTarget(i)
        let locked = CourtPoint3D(mark.sole.x,ankle.y,mark.sole.z)
        let extended = simd_distance(locked,pose[i == 0 ? .leftHip : .rightHip]) > 0.937
        if drift > 0.055 && (lift > 0.012 || extended) && !feet.openingRecovery {
          releasedSupport = i
          supportFoot = nil
        }
      }
    }
    // Let a planted shoe roll up and catch the recovery stride. A hard
    // cut back to the unpinned ankle would skip part of the first step.
    if !saraDrive { releasingToe = nil }
    else if let mark = supportMark, mark.foot != supportFoot {
      releasingToe = (mark.foot,mark.sole,0)
    }
    if var toe = releasingToe {
      toe.elapsed += Float(max(0,dt))
      let shoe: BodyJoint = toe.foot == 0 ? .leftShoe : .rightShoe
      let u = ramp(toe.elapsed,0,0.119)
      let delta = toe.start-pose[shoe]
      let stride = min(1,hypot(delta.x,delta.z)/0.24)
      pose[shoe].x += delta.x*(1-u)
      pose[shoe].z += delta.z*(1-u)
      pose[shoe].y += 0.065*stride*4*u*(1-u)
      releasingToe = u < 1 && supportFoot != toe.foot ? toe : nil
    }
    if let i = supportFoot {
      let joint: BodyJoint = i == 1 ? .rightShoe : .leftShoe
      let sole = pose[joint]
      if supportMark?.foot != i { supportMark = (i,sole) }
      if let mark = supportMark {
        pose[joint].x = mark.sole.x
        pose[joint].z = mark.sole.z
        pose.plantedFoot = i
      }
    } else { supportMark = nil }
    if feet.approachRun > 0 {
      // The shuffle and running cycles can disagree about the lead foot.
      // After the stroke plant has taken ownership, route just the free
      // shoe past it. Fade the correction as the two feet separate.
      let gap = pose[.rightShoe]-pose[.leftShoe]
      let heading = min(0.8,max(-0.8,simd_dot(velocity,right)/max(1,simd_dot(velocity,forward))))
      let path = unit(forward+right*(heading*feet.approachRun),fallback:forward)
      let lane = simd_cross(path,up)
      let width = simd_dot(gap,lane)
      let near = 1-ramp(abs(simd_dot(gap,path)),0.23,0.55)
      let clear = min(0.16,max(0,0.16-width))
      let height = max(pose[.rightShoe].y,pose[.leftShoe].y)-0.06-0.14*sin(pose.heelPitch)
      let release = ramp(height,0.003,0.034)
      let shift = lane*(clear*near*release*ramp(feet.approachRun,0,0.4))
      let freeRight: Float = supportFoot == 0 ? 1 : supportFoot == 1 ? 0 : ramp(gap.y,-0.058,0.058)
      pose[.rightShoe] += shift*freeRight
      pose[.leftShoe] -= shift*(1-freeRight)
    }
    var soleHeading = SIMD2<Float>.zero
    func solveKnee(_ i: Int, heading: Float) {
      let left = i == 0
      let toeFront = forward*cos(heading)-right*sin(heading)
      let opening = 0.15+0.35*kneeLoad
      let guide = opening-(opening+0.012)*feet.approachRun
      let overToes = toeFront + axis(heading)*(left ? -1 : 1)*guide
      let hip = pose[left ? .leftHip : .rightHip], ankle = pose.ankleTarget(i)
      let outside = axis(heading)*(left ? -1 : 1)
      var bend = overToes+outside*(airborneDive*0.5)
      if fitted && (extendedDive || slidingSave > 0) {
        // Turn the knees out with the hips as the shins trail the dive.
        // A standing toe direction folds the thigh up behind the back.
        let prone = ramp(effortTime,-0.32,-0.19)*(1-ramp(effortTime,0.39,0.66))
        let guide = hips*(left ? -1 : 1)-up*0.48
        bend += (guide-bend)*(extendedDive ? prone : slidingSave)
      }
      let knee = hinge(hip,ankle,length:0.47,bend:bend)
      let trackBend = model.isWoman || (model.usesMensCourtFit && (effort != nil || saraVolley || saraSmash || pose.saraTouch))
      if extendedDive || (fitted && trackBend) {
        let lift: Float = fitted && extendedDive ? 0.10*ramp(effortTime,-0.32,-0.19)*(1-ramp(effortTime,-0.08,0.13)) : 0
        pose[left ? .leftKnee : .rightKnee] = kneeBends[i].follow(knee,shoulder:hip,wrist:ankle,
          time:game.time,floor:0.105+lift,outward:outside,speed:fitted ? 12 : 8)
      } else {
        kneeBends[i] = LimbBend()
        pose[left ? .leftKnee : .rightKnee] = LimbGeometry.clearingCourt(knee,from:hip,to:ankle,
          clearance:0.105,outward:outside)
      }
    }
    for i in 0...1 {
      let left = i == 0
      let sole = pose[left ? .leftShoe : .rightShoe]
      let height = max(0,sole.y-0.06-0.14*sin(pose.heelPitch))
      let desired = 0.27*(lastHipYaw ?? 0)+pose.shoeYaw[i]
      let last = previousHeading?[i] ?? desired
      let reset = previousSoles[i].map { simd_distance($0,sole) > 1.0 } ?? true
      // A planted foot waits for the next step on a sharp reversal. During
      // the swing it can align to the new lane without whipping the ankle.
      let gap = atan2(sin(desired-last),cos(desired-last))
      let turn = Float(max(0,dt))*(6.5+8.5*ramp(height,0.008,0.09))
      let toeTurn = reset ? desired : last+max(-turn,min(turn,gap))
      soleHeading[i] = toeTurn
      if reset { touchdownHeading[i] = nil; pivotOffset[i] = 0 }
      // Keep the pivot until support actually releases. The toe can
      // rise before the last planted sample, and re-anchoring it to the
      // new heading would move the whole shoe sideways in one tick.
      if height > 0.038 && (!fitted || supportFoot != i) { touchdownHeading[i] = nil }
      else if touchdownHeading[i] == nil && height <= 0.008 { touchdownHeading[i] = toeTurn }
      if supportFoot == i, touchdownHeading[i] == nil { touchdownHeading[i] = toeTurn }
      let pivot = touchdownHeading[i].map { max(-1.35,min(1.35,$0-toeTurn)) } ?? 0
      // Release the old forefoot over several frames as weight leaves it.
      // Ankle and toe remain continuous through the first airborne sample.
      let release = Float(max(0,dt))*8
      pivotOffset[i] += max(-release,min(release,pivot-pivotOffset[i]))
      if supportFoot == i { pivotOffset[i] = pivot }
      pose.toePivotYaw[i] = pivotOffset[i]
      previousSoles[i] = sole
      solveKnee(i,heading:toeTurn)
    }
    pose.soleHeading = soleHeading
    previousHeading = soleHeading
    pose[.head] = chest + up * 0.23 + forward * 0.042 + (reachDirection * 0.14 - up * 0.09) * dive

    // Keep the head quiet through impact, then pick up the outgoing ball.
    let receiving = side != game.scoring.server
    let waitingForToss = receiving && game.phase == .ready
    let watch = waitingForToss ? position(game.players[game.scoring.server].pos.world(height:1.4))
      : elapsed.map { $0 < 0.14 } == true ? hitPoint : position(game.worldBall)
    let sight = watch - pose[.head]
    let forwardDistance = max(0.28, simd_dot(sight, forward))
    let yaw = max(-0.88, min(0.88, atan2(simd_dot(sight,right),forwardDistance)))
    let pitch = max(-0.55, min(0.85, atan2(sight.y,max(0.3,hypot(sight.x,sight.z)))))
    let watchingServer = waitingForToss || (receiving && game.phase == .serving)
    let wanted = SIMD2<Float>(yaw, pitch) * (watchingServer ? 1 : readiness)
    let rate: Float = reduceMotion ? 6 : 14
    gaze += (wanted - gaze) * (1 - exp(-rate * Float(max(dt,0))))
    pose.gaze = gaze
    if !reduceMotion {
      // The eyes acquire the ball before the head catches up. Keep the
      // gaze fixed on the hitting zone through contact.
      pose.eyeTarget = wanted
    }
    // Concentration builds through preparation. Exhale through the strike,
    // then release the brow and blink between strokes, clear of contact.
    pose.focus = 0.18*readiness + 0.80*drive
    let exhale = ramp(time,-0.075,0.055)*(1-ramp(time,0.11,0.44))
    // Integrate effort in simulation time. Replay scrubbing and mirrored
    // players then see the same recovery as the live court.
    let returns = Float(game.flight?.rallyReturns ?? max(0,game.rally-1))
    let rallyLoad = game.phase == .live ? min(1,0.075*returns + 0.36*rush + 0.12*drive) : 0
    let response: Float = rallyLoad > exertion ? 1.5 : 0.23
    exertion += (rallyLoad-exertion)*(1-exp(-response*Float(max(0,dt))))
    pose.exertion = exertion
    let seconds = Float(game.time)
    let phase = seconds*2.16+Float(side)*1.7
    let breath = 0.5+0.5*sin(phase-0.14*sin(phase))
    let breathRoom = max(0,1-max(rush,drive,pose.serviceArmWeight,pose.contactWeight,pose.diveWeight))
    pose.jawOpen = 0.32*exhale
    if !reduceMotion {
      pose.recoveryBreath = breathRoom*breath*(0.14+0.78*exertion)
      pose.jawOpen += 0.12*rush*breath + 0.26*exertion*breathRoom*(1-breath)
    }
    // Use an uneven pair of intervals, with a faster closure than opening.
    // Avoid breaking visual contact during the toss or swing.
    let cycle = (seconds+Float(side)*1.33).truncatingRemainder(dividingBy:7.83)
    let lid = cycle < 4 ? cycle-2.71 : cycle-6.05
    let quiet = max(0,1-max(drive,pose.serviceArmWeight,pose.contactWeight))
    pose.blink = ramp(lid,0,0.059)*(1-ramp(lid,0.078,0.19))*quiet*quiet
    if game.isResolvingPoint, let resolution = game.pointResolution {
      let t = Float(resolution.elapsed)
      let lift = ramp(t,0.12,0.52)*(1-ramp(t,2.3,3.3))
      if game.coach.records.last?.winner == side {
        pose.smile = SIMD2(repeating:0.88*lift)
      } else if let ball = game.flight, ball.hitter == side, ball.fault != nil,
                ball.stroke == .volley || ball.stroke == .overhead {
        pose.smile = [0.72*lift,0.27*lift]
      }
      pose.focus *= 1-lift
    }

    @inline(never) func racketPath() -> (CourtPoint3D, CourtPoint3D) {
      let ready = local(0.16, atNet ? 1.48 : 1.29, 0.43)
      var strings: CourtPoint3D
      var shaft: CourtPoint3D
      if volley || slice {
        let ray = strike-centre
        let highVolley: Float = fitted && volley ? ramp(strike.y,1.15,1.61) : 0
        let path = TouchStrokePath(time:time,slice:slice,wing:sideOfBall,
          strike:[simd_dot(ray,right),ray.y,simd_dot(ray,forward)],
          ready:[0.16,atNet ? 1.48 : 1.29,0.43],compact:blocked,highVolley:highVolley,punch:saraVolley)
        strings = centre+relative(path.strings)
        shaft = relative(path.shaft)
        if slice {
          // Guide the hand around the turning shoulder during the takeback.
          // A ball coming behind the feet can otherwise draw the forearm
          // through the chest on the way to its one-handed contact.
          let palm = strings-shaft*0.49
          let set = ramp(time,-0.56,-0.31)*(1-ramp(time,-0.14,-0.035))
          strings += chestFront*max(0,0.26-simd_dot(palm-chest,chestFront))*set
        }
      } else if swing.style == .lob {
        let ray = strike-centre
        let lob = LobPath(time:time,wing:sideOfBall,strike:[simd_dot(ray,right),ray.y,simd_dot(ray,forward)],
                          ready:[0.16,atNet ? 1.48 : 1.29,0.43],rushed:blocked || saving || dive>0)
        strings = centre+relative(lob.strings)
        shaft = relative(lob.shaft)
      } else if blocked {
        // Meet the ball in front with a firm face and only a short extension.
        let set = local(sideOfBall * 0.43, max(0.58, strike.y-0.13), 0.24)
        strings = ready + (set - ready) * load
        strings -= forward*(0.12*load*(1-ramp(time,-0.14,0)))
        strings += (strike - strings) * ramp(time, -0.135, 0)
        strings += (forward*0.17+up*0.18-right*sideOfBall*0.12)*ramp(time,0,0.18)
        strings += (ready - strings) * (1 - finish)
        shaft = up * 0.78 + right * sideOfBall * 0.72
        if movingSwing > 0 {
          let ray = strike-centre
          let path = RunningDrivePath(time:time,backhand:backhand,
            strike:[simd_dot(ray,right),ray.y,simd_dot(ray,forward)])
          strings += (centre+relative(path.strings)-strings)*movingSwing
          shaft += (relative(path.shaft)-shaft)*movingSwing
        }
      } else if swing.style == .groundstroke {
        let ray = strike-centre
        let path = GroundstrokePath(time: time, backhand: backhand,
          strike: [simd_dot(ray,right),ray.y,simd_dot(ray,forward)], rush: rush, power: activePower == .rally,
          shoulderHeight:pose[.rightShoulder].y, compactLoop:saraSwing)
        strings = centre+relative(path.strings)
        shaft = relative(path.shaft)
      } else if overheadLoad, let measured {
        let smash = swing.style == .overhead
        // The tracked wrist leads. The racket drops behind the back, then its
        // long axis comes up on edge before the forearm turns the strings through.
        let trophy = unit(right*(saraSmash ? 0.14 : smash ? -0.24 : 0.26)+up*0.91-forward*0.34,fallback:up)
        let drop = unit(-right*0.28-up*0.92-forward*0.32,fallback:-up)
        let extensionAxis = saraSmash
          ? unit(up*0.96+right*0.055+forward*0.245,fallback:up)
          : unit(up*0.98+right*0.12+forward*0.15,fallback:up)
        let finishAxis = unit(-right*0.68-up*0.70+forward*0.23,fallback:-up)
        let descend = ramp(time,smash ? -0.27 : -0.33,-0.145)
        // Swing around the wrist on an arc. Linear interpolation between these
        // almost opposing directions makes the racket flip in the middle.
        func swingArc(_ from: CourtPoint3D, _ to: CourtPoint3D, _ phase: Float) -> CourtPoint3D {
          let turn = simd_quatf(from:from,to:to)
          return simd_slerp(simd_quatf(real:1,imag:.zero),turn,phase).act(from)
        }
        // A low overhead on the run needs a compact drop beside the head.
        // A full windup leaves the racket inverted in the last stride.
        shaft = swingArc(trophy,drop,runningSmash ? 0.22*descend : descend)
        let rise = runningSmash ? ramp(time,-0.20,-0.045) : ramp(time,-0.145,-0.004)
        shaft = swingArc(shaft,extensionAxis,rise)
        if fitted {
          // Continue over the top of the ball before the arm folds across
          // the body. A second ease-in here made the racket stop at the apex.
          let follow = min(1,max(0,time/(smash ? 0.19 : 0.225)))
          let roll = follow*(2-follow)
          let through = unit(forward*0.92+up*0.24-right*0.32,fallback:forward)
          let first = swingArc(shaft,through,roll)
          let second = swingArc(through,finishAxis,roll)
          shaft = swingArc(first,second,roll)
        } else {
          shaft = swingArc(shaft,finishAxis,ramp(time,0.025,0.235))
        }
        var palm = pose[.rightShoulder]+relative(measured.hand)*0.665
        // Keep the bent hitting arm beside the head while the tossing arm rises.
        // The racket head, rather than the wrist, drops behind the shoulder.
        let trophyWeight = ramp(time,-0.65,-0.39)*(1-ramp(time,-0.14,-0.044))
        let trophyPalm = pose[.rightShoulder]+right*(saraSmash ? 0.29 : smash ? 0.23 : 0.19)+up*0.23-forward*0.19
        palm += (trophyPalm-palm)*(0.87*trophyWeight)
        if !smash {
          // Lift the hitting hand around the outside of the turning rib cage.
          // A court-space chord cuts behind the back midway through the toss.
          let lift = ramp(time,-0.79,-0.36)
          let hand = pose[.rightShoulder]+shoulders*(0.11+0.13*lift)
            + up*(-0.42+0.66*lift)+chestFront*(0.15-0.24*lift)
          palm += (hand-palm)*(1-ramp(time,-0.21,-0.12))
        }
        let crossing = ramp(time,0.068,0.23)*(1-ramp(time,0.34,0.58))
        let finishPalm = pose[.leftHip]+up*(smash ? 0.33 : 0.23)+forward*0.19
        palm += (finishPalm-palm)*(0.82*crossing)
        let lock = ramp(time,-0.15,0)*(1-ramp(time,0,0.19))
        let impactPalm = strike-extensionAxis*0.49
        palm += (impactPalm-palm)*lock
        if fitted {
          let carry = ramp(time,0,0.075)*(1-ramp(time,0.09,0.23))
          palm += (forward*0.075-up*0.06)*carry
        }
        if time > 0.20 {
          // Recover the hand in front of the ribs as the racket turns back up.
          // Interpolating only the strings folds the wrist through the shoulder.
          let readyAxis = unit(up*0.84+forward*0.46+right*0.19,fallback:up)
          let readyPalm = chest + chestFront*0.34 + shoulders*0.11 - up*0.23
          shaft = swingArc(shaft,readyAxis,1-motionWeight)
          strings = readyPalm+(palm-readyPalm)*motionWeight+shaft*0.49
        } else {
          strings = ready+(palm+shaft*0.49-ready)*motionWeight
        }
      } else {
        let existing = swing.pose
        let position = existing.racketCentre
        strings = local(Float(position.x) / 30, Float(position.y) / 30 + leap, 0.23 - 0.25 * kneeLoad)
        let lock = ramp(time, -0.18, 0) * (1 - ramp(time, 0, 0.19))
        strings += (strike - strings) * lock
        shaft = right * Float(-sin(existing.racketAngle)) + up * Float(cos(existing.racketAngle)) + forward * 0.18
      }
      if let measured, swing.style == .groundstroke && !blocked {
        let palm = pose[.rightShoulder] + relative(measured.hand)*0.64
        let recorded = palm+unit(shaft,fallback:up)*0.49
        let onBall = ramp(time,-0.11,-0.005)*(1-ramp(time,0.004,0.13))
        let difference = recorded-strings
        let amount = motionWeight*(1-onBall)*0.26
        strings += unit(difference,fallback:.zero)*min(0.37,simd_length(difference))*amount
      }
      if swing.style == .groundstroke && !blocked && (arrival != nil || elapsed != nil) {
        // The hands trace the outside of the rotating rib cage on the wrap.
        // Holding a finish in court coordinates drags the forearm back through
        // the shirt when the shoulders continue opening under the racket.
        let wrap = ramp(time,0.052,0.245)*(1-ramp(time,0.34,0.57))
        let across = backhand ? Float(0.20) : -0.22
        let carry = ramp(time,0.16,0.31)
        let clearance: Float = backhand ? 0.32-0.085*carry : 0.29-0.15*carry
        let finishLift = wideGroundstroke*(backhand ? 0.13 : 0.042)
        let palm = chest + shoulders*across + up*((backhand ? 0.105+0.066*carry : 0.18+0.065*carry)+finishLift)
          + chestFront*clearance
        // As the chest opens, let the racket continue past the opposite
        // shoulder instead of turning back into court with the rib cage.
        let crossBody: Float = fitted && !backhand ? 0.46 : 0
        let blade = unit(-shoulders*sideOfBall*0.67 + up*(0.45+2*finishLift) - chestFront*0.55 - right*crossBody,fallback:up)
        let followShaft = unit(shaft,fallback:up)
        shaft = simd_slerp(simd_quatf(real:1,imag:.zero),simd_quatf(from:followShaft,to:blade),(backhand ? 0.55 : 0.72)*wrap).act(followShaft)
        strings += (palm+shaft*0.49-strings)*((backhand ? 0.65 : 0.84)*wrap)
      }
      if backhand && swing.style == .groundstroke && !blocked && (arrival != nil || elapsed != nil) {
        // Carry both hands around the front of the ribs. After contact the
        // chest turns under the arms, so a handle left in its old court lane
        // would pull the hitting elbow straight through the shirt.
        let unitShaft = unit(shaft,fallback:up)
        let palm = strings-unitShaft*0.49
        let relativePalm = palm-chest
        let across = simd_dot(relativePalm,shoulders)
        let forwardDepth = simd_dot(relativePalm,chestFront)
        let crossing = ramp(-across,-0.085,0.23)
        let release = ramp(time,-0.09,-0.013)*(1-ramp(time,0.003,0.074))
        let wrap = ramp(time,-0.27,-0.11)*(1-ramp(time,0.27,0.49))
        let clear = chestFront*max(0,0.30-forwardDepth) + shoulders*max(0,-0.18-across)
        let correction = clear*crossing*wrap
        strings += correction*(1-release)
        let adjusted = unit(strings-palm-correction,fallback:unitShaft)
        shaft = simd_slerp(simd_quatf(real:1,imag:.zero),simd_quatf(from:unitShaft,to:adjusted),release).act(unitShaft)
      }
      if jumping && swing.style != .overhead {
        let t = jumping ? jumpTime : time
        let release = ramp(t, -0.15, 0), wrap = ramp(t, 0, 0.23)
        var contact = strike
        if let effort, effort.stroke == .jump {
          contact = effort.reachable ? position(effort.target) : position(effort.target) - up * 0.20 - reachDirection * 0.08
        }
        let raised = local(0.41, 1.98 + leap, -0.28)
        let finishPoint = local(-0.44, 0.90 + leap, 0.38)
        let reach = raised + (contact - raised) * release
        let emphasis = ramp(t, -0.31, -0.15) * (1 - ramp(t, 0.26, 0.49))
        strings += (reach + (finishPoint - reach) * wrap - strings) * emphasis
        let overheadShaft = unit(up * (1.0 - 1.7 * wrap) + right * (0.31 - wrap) + forward * (0.18 + wrap), fallback: up)
        shaft += (overheadShaft - shaft) * emphasis
      }
      if saving, let effort {
        // Drop the string bed below a wide ball, reach across the outside
        // shoe and carry the open face upward while the trailing knee folds.
        let scoop = ramp(effortTime,-0.14,0)
        let follow = ramp(effortTime,0,0.20)
        let weight = ramp(effortTime,-0.35,-0.13)*(1-ramp(effortTime,0.22,0.37))
        let lateral = simd_dot(reachDirection,right)
        let blade = unit(reachDirection*0.81 + forward*(0.19+0.23*max(0,-lateral))
          + up*(-0.48+0.95*follow),fallback:reachDirection)
        // Set the handle in front of the turning ribs on either wing. The
        // string bed can drop outside the hand before following the ball up.
        let lowPalm = chest+shoulders*0.10+chestFront*0.36-up*(0.25+0.13*lowSave)
        let under = lowPalm+blade*0.49
        let followHand = chest+shoulders*(backhand ? 0.16 : 0.04)+chestFront*0.38+up*0.075
        let lifting = followHand+blade*0.49
        let atBall = under+(position(effort.target)-under)*scoop
        strings += (atBall+(lifting-atBall)*follow-strings)*weight
        shaft += (blade-shaft)*weight
      }
      if let effort, dive > 0 {
        var extensionPoint = position(effort.target)
        if !effort.reachable { extensionPoint -= reachDirection * 0.23 }
        // The ball leaves the strings while the player is still travelling.
        // Carry the scoop with the shoulder, then fold the arm outside the
        // landing elbow; a racket left at impact passes through the runner's head.
        let scoop = ramp(effortTime,0,0.12)
        let gather = ramp(effortTime,0.21,0.59)
        let out = unit(reachDirection+right*0.20,fallback:reachDirection)
        let pickupHand = pose[.rightShoulder]+chestFront*0.31+out*0.12-up*0.12
        // A low pickup carries the same open racket face through impact.
        // Referencing a point on the rolling shoulder can reverse the blade
        // as the shoulder passes underneath it.
        let impactBlade: CourtPoint3D
        if extendedDive && fitted && model.usesMensCourtFit {
          // Angle the shaft across the reach so the wrist passes outside the face.
          impactBlade = unit(reachDirection-shoulders*0.54+up*0.12,fallback:out)
        } else if extendedDive {
          impactBlade = unit(reachDirection+right*0.18+up*0.12,fallback:out)
        } else if latePickup {
          impactBlade = unit(out*0.65+up*0.75-forward*0.16,fallback:out)
        } else if pickup {
          // If the runner already caught up, lift with a bent arm in front
          // of the chest instead of wrapping a straight arm around the ball.
          let hand = pose[.rightShoulder]+forward*0.34-up*0.31
          impactBlade = unit(position(effort.target)-hand,fallback:out)
        } else {
          impactBlade = unit(position(effort.target)-pickupHand,fallback:out)
        }
        let finishBlade = unit(out+up*(0.32+0.34*scoop-0.52*gather),fallback:out)
        let blade = unit(impactBlade+(finishBlade-impactBlade)*scoop,fallback:out)
        var followingPalm = pose[.rightShoulder]+out*(0.58-0.32*gather)
        // A late scoop finishes close to the ribs. A full extension here
        // would straighten the elbow abruptly as the shoulder rolls back.
        if fitted && model.isWoman && latePickup && side == 1 && windup > -Float(Self.lateSaveWindow),
           game.flight?.netExchangeLob == true {
          followingPalm -= out*0.24*(1-gather)
        }
        followingPalm += right*(0.11+0.10*gather)
        // On the backhand side the racket passes across the front of the chest.
        // Give the bent elbow room in front as the near shoulder comes back up.
        let crossBody = max(0,-simd_dot(reachDirection,right))
        followingPalm += forward*((0.34+0.23*gather)*crossBody)
        followingPalm.y -= 0.10*crossBody*gather
        followingPalm.y += 0.11*scoop-0.24*gather
        if fitted && extendedDive {
          // Extend past the face and leave room for the free forearm to land.
          let clearance = ramp(effortTime,0,0.12)*(1-gather)
          followingPalm += shoulders*(0.18*clearance)
        }
        let follow = ramp(effortTime,0,0.14)
        extensionPoint += (followingPalm+blade*0.49-extensionPoint)*follow
        if fitted && (extendedDive || wideReturn) && effortTime < 0 {
          // Track the incoming ball from a reachable position as the feet
          // leave the court. Do not pull the chest up to a future impact.
          let ray = extensionPoint-blade*0.49-pose[.rightShoulder]
          let span = simd_length(ray)
          let load = ramp(effortTime,wideReturn ? loadStart : windup,-0.035)
          let reach = 0.41+0.24*load
          extensionPoint -= unit(ray,fallback:out)*max(0,span-reach)*(1-ramp(effortTime,-0.085,0))
        }
        // Bring a running backhand across the chest while the hips
        // are still gathering. The hand can lead without straightening
        // beyond its reachable arc or moving the measured contact.
        let cross = wideReturn ? crossBody*ramp(effortTime,loadStart,-0.18)*(1-ramp(effortTime,-0.18,-0.045)) : 0
        let extensionWeight = dive+(1-dive)*0.52*cross
        strings += (extensionPoint - strings) * extensionWeight
        shaft += (blade-shaft)*extensionWeight
      }
      return (strings, shaft)
    }
    var (strings, shaft) = racketPath()
    // In a chase the grip travels beside the ribs, in opposition to the feet.
    // The outside plant releases this carry into the normal unit turn.
    let footSeparation = min(1,max(-1,simd_dot(pose[.rightShoe]-pose[.leftShoe],forward)/0.48))
    let stride = footSeparation*(1-running)+feet.armStride
    // The chest can keep watching the ball while the hips open to retreat.
    // Carry both hands in this shoulder frame as the legs turn underneath.
    let carryAcross = shoulders
    let carryForward = chestFront
    let chaseCarry = reduceMotion || jumping || waiting ? 0
      : rush*(0.15+0.85*running)*(1-drive)*(1-dive)*readiness*(1-0.66*mobileSet)*(1-0.55*recoverySet)
    func inHeading(_ v: CourtPoint3D) -> CourtPoint3D { carryAcross*v.x+up*v.y+carryForward*v.z }
    var runningGrip = pose[.rightShoulder]+carryAcross*0.12-up*(0.31-stride*0.034)+carryForward*(0.17+stride*0.16)
    if let runner {
      let carry = CourtPoint3D(max(0.08,min(0.20,runner.hand.x*0.42+0.10)),
        max(-0.43,min(-0.19,runner.hand.y*0.52)),max(0.025,min(0.35,runner.hand.z*0.50+0.14)))
      runningGrip += (pose[.rightShoulder]+inHeading(carry)-runningGrip)*(running*0.73)
    }
    let runningShaft = unit(carryAcross*0.43+up*0.80+carryForward*(0.36+stride*0.12),fallback:up)
    strings += (runningGrip+runningShaft*0.49-strings)*chaseCarry
    shaft += (runningShaft-shaft)*chaseCarry
    if elapsed == nil, arrival == nil, game.phase == .live, let incoming = game.flight,
       incoming.hitter != side, !incoming.serve, game.contactWindow(side) == nil,
       speed > 1.0, !game.isResolvingPoint {
      // Finish the chase with a reachable gesture while the ball passes. This cannot generate a hit.
      let until = Float(incoming.time(at:0.99)-incoming.elapsed)
      let effort = ramp(-until,-0.32,-0.04)*(1-ramp(-until,0.015,0.22))
      let ball = position(incoming.worldBall(at:0.99))
      let line = unit(ball-pose[.rightShoulder],fallback:forward)
      let blade = unit(line+up*0.18,fallback:forward)
      let palm = pose[.rightShoulder]+line*0.52+chestFront*0.07
      strings += (palm+blade*0.49-strings)*effort
      shaft += (blade-shaft)*effort
    }
    if recoverySet > 0 {
      // Bring the racket forward and up as the first recovery steps land.
      // Keep the shoulder-driven follow-through through the initial push.
      let blade = unit(up*0.82+chestFront*0.36-shoulders*0.18,fallback:up)
      let handle = chest+chestFront*0.36+shoulders*0.09-up*0.24
      strings += (handle+blade*0.49-strings)*(0.73*recoverySet)
      shaft += (blade-shaft)*(0.67*recoverySet)
    }
    if receiver.readyHands > 0 {
      let handle = chest + right*0.095 + forward*0.36 - up*0.22
      let blade = unit(up*0.82 + forward*0.45 - right*0.16, fallback: up)
      strings += (handle + blade*0.49 - strings)*receiver.readyHands
      shaft += (blade-shaft)*receiver.readyHands
    }
    if let start = transitionStart, !hit {
      let blend = ramp(Float(game.time - transitionTime), 0, min(0.09, Float(arrival ?? 0.1) + Float(game.time - transitionTime)))
      if blend < 1 { strings = start + (strings - start) * blend } else { transitionStart = nil }
    }
    let reaction = game.isResolvingPoint ? game.pointResolution?.reaction : nil
    // Keep the serving hand with the toss, even during the first frame of a rapid serve.
    let rest = game.phase == .serving && service?.isTossing == true ? 0 : 1 - readiness
    let restingShaft = unit(right * 0.47 - up * 0.85 + forward * 0.23, fallback: -up)
    let restingGrip = local(0.32, 0.85, 0.13)
    strings += (restingGrip + restingShaft * 0.49 - strings) * rest
    shaft += (restingShaft - shaft) * rest
    if side == 1, (reaction?.frustration ?? 0) > 0 {
      let t = Float(game.pointResolution?.elapsed ?? 0)
      let lift = ramp(t, 0.09, 0.31), snap = ramp(t, 0.31, 0.48)
      let settle = 1 - ramp(t, 0.55, 0.83)
      let grip = local(0.39, 1.13, 0.24) + (up * 0.21 - forward * 0.10) * lift
        + (forward * 0.19 - up * 0.54) * snap
      let angle = (reduceMotion ? 0.48 : 1.02) * (lift - 1.87 * snap)
      let gestureShaft = unit(right * 0.46 + up * sin(angle) + forward * cos(angle), fallback: right)
      strings += (grip + gestureShaft * 0.49 - strings) * lift * settle
      shaft += (gestureShaft - shaft) * lift * settle
    }
    if hit { strings = hitPoint }
    shaft = unit(shaft, fallback: up)
    if fullForehand && time > 0.005 {
      // Wrap around the front of the hitting shoulder. Rotating the shaft
      // about fixed strings here flips the hand when it passes the armpit.
      let wrist = strings-shaft*0.49-pose[.rightShoulder]
      let depth = simd_dot(wrist,chestFront)
      let transverse = wrist-chestFront*depth
      // Start turning the hand forward while it is still outside the
      // shoulder, so a wrist approaching from behind never crosses a seam.
      let distance = simd_length(transverse)
      let room = 0.32*(1-ramp(distance,0.16,0.49))
      let wrap = ramp(time,0.005,0.07)*(1-ramp(time,0.36,0.50))
      let blend = 1-ramp(distance,0.32,0.55)
      strings += chestFront*max(0,room-depth)*wrap*blend
    }
    if let rebound = movingRebound {
      let guide = ramp(-rebound.remaining,-0.17,-0.018)
      strings += (rebound.point-strings)*guide
      let line = unit(rebound.point-pose[.rightShoulder],fallback:shaft)
      shaft = unit(shaft+(line-shaft)*guide,fallback:shaft)
    }
    // Filter in shoulder space so court translation never delays the hand.
    // Release the constraint into impact to leave the actual ball on the strings.
    let delta = Float(max(0,dt))
    // A running slice needs more time to bring both shoulders
    // around before the receiver steps into the path of the serve.
    let sliceReturn = fitted && model.isWoman && slice && game.flight?.serve == true
      && player.receiveFlight == game.contactSerial && earlyPickup == nil
    let lobDrive = game.settings.surface == .clay && saraDrive && game.flight?.stroke == .lob && player.receiveFlight == game.contactSerial
    let releaseStart: Float = sliceReturn ? -0.145 : lobDrive ? -0.105 : -0.085
    let release = ramp(time,releaseStart,-0.005)*(1-ramp(time,0.012,0.095))
    pose.contactWeight = hit ? 1 : release
    if !hit, delta > 0, let previous = carryingPalm, let oldAxis = carryingAxis {
      let intendedShaft = shaft
      let directionChange = simd_quatf(from:oldAxis,to:shaft)
      let wrap = fullForehand ? ramp(time,0.04,0.13)*(1-ramp(time,0.26,0.40)) : 0
      // Start the overhead acceleration during the drop. Waiting until the
      // final contact window leaves the racket inverted until the last ticks.
      let throwWeight: Float = fitted && overheadLoad
        ? ramp(time,-0.31,-0.16)*(1-ramp(time,0.06,0.24)) : 0
      let angularSpeed = max(14+release*32+wrap*18,14+throwWeight*21)
      let rotation = min(1,angularSpeed*delta/max(0.001,directionChange.angle))
      shaft = simd_slerp(simd_quatf(real:1,imag:.zero),directionChange,rotation).act(oldAxis)
      // During the forehand wrap the wrist leads the rotating racket head.
      // Filtering its angle must not pull the hand back across the body.
      let wristAxis = (fullForehand && time > 0) || throwWeight > 0 ? intendedShaft : shaft
      let desired = strings-wristAxis*0.49-pose[.rightShoulder]
      let change = desired-previous
      let distance = simd_length(change)
      let speed: Float = swing.style == .serve || swing.style == .overhead ? 8.5 : 7.5
      let amount = min(1,(speed+wrap*4)*delta/max(0.0001,distance))
      strings = pose[.rightShoulder]+previous+change*(amount+(1-amount)*release)+shaft*0.49
    }
    // Keep the head moving through the meeting point as the shoulder
    // overtakes the grip. Preserve the measured impact itself.
    if runningSmash || (saraSmash && runningSmashSerial == serial && time > 0 && time < 0.10) {
      let close = ramp(time,-0.18,-0.005)*(1-ramp(time,0,0.10))
      let meeting = strike+forward*(time*6)-up*(time*time*30)
      strings += (meeting-strings)*close
    }
    // The grip is half a metre behind the strings. Reorient it toward a reachable
    // wrist before asking the shoulder to reach. The recorded impact stays fixed.
    let preparedDrive = swing.style == .groundstroke && !blocked && dive == 0 && (arrival != nil || elapsed != nil)
    // Blocked preparations may open into a normal drive on the final
    // stride. Let the hoop trail the predicted ball by a short, shrinking
    // distance on both paths. A swing already moving through is untouched.
    let guideDrive = movingBackhand || (lateralPass && backhand && blocked)
    if swing.style == .groundstroke, dive == 0, guideDrive, fitted,
       let arrival, arrival < 0.080, activePower == nil, player.netEffort == nil {
      let remaining = Float(arrival)
      let close = 1-ramp(remaining,0.014,0.080)
      let trailing = simd_dot(strike-strings,forward)
      strings -= forward*(min(0.090,max(0,remaining*1.8-trailing))*close)
    }
    let armReach: Float
    if model == .raul && fitted && preparedDrive {
      // Leave room for the native shaft and shoulder glide before projecting
      // the handle onto the two arm reach limits.
      armReach = 0.55
    } else if saraVolley || saraSmash {
      // Reserve space for the fitted palm. A high volley needs a little
      // more lean than a low block, not a longer forearm.
      armReach = (saraSmash ? 0.565 : 0.585)-0.025*ramp(strike.y,1.48,2.05)
    } else {
      armReach = saraDrive ? 0.585 : preparedDrive ? 0.615 + 0.035*release : volley && dive == 0 ? 0.60 : 0.66
    }
    let handleToStrings: Float = 0.49
    // Release the supporting hand during takeoff so it can brace on landing.
    let divingSave = fitted && (extendedDive || slidingSave > 0)
    let twoHands = !divingSave && !saraVolley && swing.stance == .backhand && swing.style != .serve && swing.style != .overhead
      && (arrival != nil || elapsed != nil) && rest < 0.98
    @inline(never) func fitRacketToReach() {
      func makeRoom(at shoulder: BodyJoint, handle: Float) {
        let ray = strings-pose[shoulder], distance = simd_length(ray)
        let extra = distance-armReach-handle
        guard extra > 0 else { return }
        let direction = ray/distance
        // Carry the lean into and out of contact. Releasing the entire reach
        // one frame after impact used to pull the pelvis back under the ribs.
        let contactLoad = 1-ramp(abs(time),0.018,0.17)
        let reach = direction * (hit ? extra : min(0.13+0.72*contactLoad,extra))
        // Reach with the trunk. Once the spine is inclined, move the base
        // with it so the distance between the rib cage and pelvis stays human.
        let spine = chest+reach-pelvis
        var baseShift = spine - unit(spine,fallback:up)*min(simd_length(spine),0.536)
        if approach != nil || (lateralDrive && wideDrive > 0 && stanceSerial == serial && (mensDrive || feet.brakingDrive)) {
          // Carry excess reach through the belt rather than shortening
          // the spine to pull both shoulders down to a low backhand.
          let horizontal = CourtPoint3D(spine.x,0,spine.z)
          let lean = horizontal*min(1,0.165/max(0.001,simd_length(horizontal)))
          let supported = lean+up*sqrt(0.485*0.485-simd_length_squared(lean))
          let weight = (approach == nil ? wideDrive : 1)*(1-ramp(abs(time),0.045,0.17))
          baseShift += (spine-supported-baseShift)*weight
        }
        pose[.leftHip] += baseShift
        pose[.rightHip] += baseShift
        if (groundedStroke && stepIn > 0.5) || (leap < 0.045 && dive < 0.20) {
          // Reach over the existing footprints at a grounded contact. Moving a
          // planted shoe with a last-centimetre racket correction gives it a hop.
          solveKnee(0,heading:soleHeading.x)
          solveKnee(1,heading:soleHeading.y)
        } else {
          for joint: BodyJoint in [.leftKnee,.rightKnee,.leftShoe,.rightShoe] { pose[joint] += baseShift }
        }
        pelvis += baseShift; chest += reach
        for joint: BodyJoint in [.leftShoulder,.rightShoulder,.head] { pose[joint] += reach }
        if !hit { strings -= direction * max(0,extra-simd_length(reach)) }
      }
      func limitWrist(at shoulder: BodyJoint, handle: Float, length: Float, minimum: Bool = false) {
        let ray = strings-pose[shoulder], distance = simd_length(ray)
        let wristDistance = simd_length(ray-shaft*handle)
        guard distance > 0.001, minimum ? wristDistance < length : wristDistance > length else { return }
        let line = ray/distance
        let cosine = max(-1,min(1,(distance*distance+handle*handle-length*length)/(2*distance*handle)))
        let planar = unit(shaft-line*simd_dot(shaft,line),fallback:unit(simd_cross(line,right),fallback:forward))
        shaft = unit(line*cosine+planar*sqrt(max(0,1-cosine*cosine)),fallback:line)
      }
      // On a forehand slice that crosses the body, stay on the same side
      // of the handle as the racket drops and starts its follow-through.
      let slicingAcross = model.isWoman && slice && sideOfBall > 0
        && simd_dot(strike-centre,right) < 0 && abs(time) < 0.18
      if fitted, (hit && preparedDrive) || slicingAcross, let previous = carryingPalm, delta > 0 {
        // When the moving contact window closes early, meet the actual ball
        // by pivoting around the strings. Pick the handle nearest the preceding
        // palm before projecting back into both arms’ reach cones.
        let ray = strings-pose[.rightShoulder]-previous
        let gap = simd_length(ray-shaft*handleToStrings)
        let turn = simd_quatf(from:shaft,to:unit(ray,fallback:shaft))
        let weight = ramp(gap,delta*9,delta*22) * (slicingAcross ? 1-ramp(abs(time),0.05,0.18) : 1)
        shaft = simd_slerp(simd_quatf(real:1,imag:.zero),turn,weight).act(shaft)
      }
      if saraVolley {
        // Block a low body ball below the hand. Turning the shaft into a
        // horizontal backhand here forces the hitting elbow out past the hip.
        let low = 1-ramp(strike.y,0.50,0.97)
        let gap = strings-pose[.rightShoulder]
        let narrow = 1-ramp(abs(simd_dot(gap,right)),0.13,0.49)
        let punch = ramp(time,-0.18,-0.045)*(1-ramp(time,0.08,0.24))
        let blade = unit(right*(sideOfBall*0.25)-up*0.90+forward*0.18,fallback:shaft)
        shaft = unit(shaft+(blade-shaft)*(low*narrow*punch),fallback:shaft)
      }
      if preparedDrive || swing.style == .serve || volley || slice {
        limitWrist(at:.rightShoulder,handle:handleToStrings,length:volley ? 0.35 : 0.28,minimum:true)
      }
      if preparedDrive && !blocked {
        // Build extension through the ball without locking the elbow or
        // shifting the actual contact point. The shaft pivots about the strings.
        let release = ramp(time, -0.10, -0.009) * (1 - ramp(time, 0.062, 0.18))
        let reach = armReach * (saraSwing ? 0.875 : twoHands ? 0.88 : 0.96)
        limitWrist(at: .rightShoulder, handle: handleToStrings, length: reach * release, minimum: true)
      }
      makeRoom(at:.rightShoulder,handle:handleToStrings)
      if twoHands {
        makeRoom(at:.leftShoulder,handle:handleToStrings-0.095)
        // Both wrists share a handle. Project the shaft onto the intersection
        // of their reach cones before placing the two palms.
        for _ in 0..<3 {
          limitWrist(at:.leftShoulder,handle:handleToStrings-0.095,length:0.21,minimum:true)
          limitWrist(at:.rightShoulder,handle:handleToStrings,length:armReach)
          limitWrist(at:.leftShoulder,handle:handleToStrings-0.095,length:armReach)
        }
      }
      if overheadLoad {
        let extensionWeight = ramp(time,-0.085,-0.004)*(1-ramp(time,0.018,0.11))
        if saraSmash {
          // The hand rises on the hitting side. On a ball over the left
          // shoulder tilt the head of the racket across, keeping the grip
          // outside the temple and the ball on the centre of the strings.
          let offset = simd_dot(strings-pose[.head],right)
          let side = max(-0.79,min(0.32,(offset-0.255)/handleToStrings))
          let lift = sqrt(max(0.01,1-side*side))
          let axis = right*side+(up*0.966-forward*0.258)*lift
          let tuck = ramp(time,-0.086,-0.012)*(1-ramp(time,0.008,0.072))
          let clear = 1-ramp(offset,0.24,0.42)
          shaft = unit(shaft+(axis-shaft)*(clear*tuck),fallback:shaft)
        }
        let extensionLength: Float = saraSmash ? 0.32 : 0.654
        limitWrist(at:.rightShoulder,handle:handleToStrings,length:extensionLength*extensionWeight,minimum:true)
      }
      if dive > 0 && !extendedDive {
        let extensionLength: Float = pickup ? 0.38 : 0.38+0.22*stretch
        let reach = extensionLength*dive*(1-ramp(effortTime,0.038,0.18))
        limitWrist(at:.rightShoulder,handle:handleToStrings,length:reach,minimum:true)
      }
      limitWrist(at:.rightShoulder,handle:handleToStrings,length:armReach)
      if !hit && swing.style != .serve && dive == 0 && !saving {
        let hand = strings-shaft*handleToStrings
        let below = simd_dot(chest-hand,up)
        let across = simd_dot(hand-chest,shoulders)
        let front = simd_dot(hand-chest,chestFront)
        // Carry a low racket around the front hip through a running pickup.
        // Fade out before impact and leave the measured contact point fixed.
        let width: Float = 0.245
        let fade = ramp(below,0.12,0.32)*(1-ramp(below,0.72,0.86))
        let allowed = 0.265*sqrt(max(0,1-across*across/(width*width)))
        let clear = fade*ramp(front,-0.09,0.015)*ramp(abs(time),0.018,0.096)
        strings += chestFront*(max(0,allowed-front)*clear)
        limitWrist(at:.rightShoulder,handle:handleToStrings,length:armReach)
        if twoHands { limitWrist(at:.leftShoulder,handle:handleToStrings-0.095,length:armReach) }
      }
      // With a standing defensive lift the chest turns under the hand.
      // Lead the recovery with the palm, keeping the whole racket rigid
      // and leaving the measured impact and the arm limit intact.
      if !hit, side == 1, let lob = game.flight, lob.netExchangeLob, dive == 0 {
        let age = Float(lob.elapsed)
        let carry = ramp(age,0,0.035)*(1-ramp(age,0.19,0.32))
        let hand = strings-shaft*handleToStrings
        let pelvis = (pose[.leftHip]+pose[.rightHip])*0.5
        let front = unit(simd_cross(chest-pelvis,pose[.rightShoulder]-pose[.leftShoulder]),fallback:chestFront)
        let gap = simd_dot(hand-pose[.rightShoulder],front)
        strings += front*(max(0,0.16-gap)*carry)
      }
      if !hit {
        // The hip-clearance correction can move the whole racket outside the
        // arm’s sphere even when its shaft already points straight at the ball.
        // Carry the rigid racket back into reach with the palm.
        let wrist = strings-shaft*handleToStrings-pose[.rightShoulder]
        let span = simd_length(wrist)
        if span > armReach { strings -= wrist*(1-armReach/span) }
      }
      pose[.strings] = strings
      pose[.grip] = strings - shaft * 0.49
      // Load the high backhand through the fitted shoulder before contact.
      // The shorter socket-to-wrist span otherwise pulls the strings off the ball.
      if saraVolley && sideOfBall < 0 && strike.y > 1.65 {
        let reach = pose[.grip]-pose[.rightShoulder]
        let span = simd_length(reach)
        let load = ramp(strike.y,1.65,1.90)*ramp(time,-0.12,-0.025)*(1-ramp(time,0.035,0.16))
        pose.reachTransfer = reach*(max(0,span-0.525)*load/max(0.001,span))
      }
      var across = unit(simd_cross(shaft, forward + up * (slice ? 0.42 : volley ? 0.24 : 0.08)), fallback: right)
      if dive > 0 || swing.style == .lob {
        let normal = unit(forward*0.58+up*0.81,fallback:up)
        let openFace = unit(simd_cross(shaft,normal),fallback:across)
        let blend = max(dive, swing.style == .lob ? drive*0.82 : 0)
        across = unit(across+(openFace-across)*blend,fallback:openFace)
      }
      if fullForehand {
        // Show the strings to the side on the unit turn, approach edge-on and
        // roll the face across after extension. Square the face at impact.
        let set = ramp(time,-0.73,-0.39)*(1-ramp(time,-0.19,-0.02))
        let wrap = ramp(time,0.035,0.255)*(1-ramp(time,0.36,0.57))
        across = simd_quatf(angle:-0.92*set+0.98*wrap,axis:shaft).act(across)
      }
      if swing.style == .serve || swing.style == .overhead {
        // During the racket drop the shaft briefly points along the court.
        // Its cross product with the court axis changes sign there. Carry the
        // face about the player’s lateral axis instead of flipping it over.
        if fitted {
          let sideEdge = unit(-right+shaft*simd_dot(right,shaft),fallback:across)
          let weight = ramp(time,-0.48,-0.34)*(1-ramp(time,0.035,0.15))
          let angle = atan2(simd_dot(shaft,simd_cross(across,sideEdge)),simd_dot(across,sideEdge))
          across = simd_quatf(angle:angle*weight,axis:shaft).act(across)
        }
        // Approach the ball edge-first; square the string bed at impact.
        let roll = (-0.91 * (1-ramp(time,-0.09,0)) + 0.76*ramp(time,0,0.115))*motionWeight
        across = simd_quatf(angle:roll,axis:shaft).act(across)
      }
      pose[.racketEdge] = strings + across * 0.132
    }
    fitRacketToReach()
    var offHand = pose[.leftShoulder] - shoulders * (0.18 + drive * 0.12) + forward * 0.23 - up * 0.18
    if let measured, !backhand && swing.style != .serve && swing.style != .overhead {
      offHand += (pose[.leftShoulder]+relative(measured.support)*0.62-offHand)*motionWeight*0.65
    }
    let supportDistance: Float = twoHands ? 0.095 : 0.20
    if twoHands || (swing.pose.supportHandOnGrip && !saving) { offHand = pose[.grip] + shaft*supportDistance }
    if slice && !twoHands && (arrival != nil || elapsed != nil) {
      let release = ramp(time,-0.245,-0.085)*(1-ramp(time,0.22,0.56))
      let throat = pose[.grip]+shaft*0.20
      // Release the throat and spread the free arm as the hitting hand
      // extends. Its counterweight keeps the chest from spinning open.
      let balance = pose[.leftShoulder]-shoulders*0.40-up*0.22-chestFront*0.22
      offHand = throat+(balance-throat)*release
    }
    if swing.style == .lob && !twoHands && (elapsed != nil || arrival != nil) {
      let extend = ramp(time,-0.33,-0.11)*(1-ramp(time,0.18,0.43))
      let balance = pose[.leftShoulder]-shoulders*0.28+chestFront*0.13-up*0.32
      offHand += (balance-offHand)*extend
    }
    if forehand && !twoHands && !blocked && (arrival != nil || elapsed != nil) {
      let onThroat = 1-ramp(time,-0.48,-0.32)
      let fold = saraSwing ? ramp(time,-0.185,0.025) : ramp(time,-0.15,0.085)
      let forwardGuide = ramp(time,-0.55,-0.35)*(1-ramp(time,-0.20,-0.09))
      let balance = pose[.leftShoulder] + right*(0.38+0.066*forwardGuide)
        + forward*(0.28+0.14*forwardGuide) - up*(0.13-0.094*forwardGuide)
      let tucked = saraSwing
        ? chest - shoulders*0.14 + chestFront*0.31 - up*0.145
        : chest - shoulders*0.18 + chestFront*0.27 - up*0.22
      let left = balance+(tucked-balance)*fold
      offHand += (left-offHand)*ramp(time,-0.74,-0.45)*(1-ramp(time,0.31,0.57))
      let throat = pose[.grip]+shaft*0.205
      offHand += (throat-offHand)*onThroat
    }
    if rush > 0.12 && !reduceMotion && !waiting && !jumping && dive == 0 {
      // The free arm counterbalances the opposite shoe when chasing a wide ball.
      let chase = twoHands ? 0 : chaseCarry*(1-rest)
      var pumping = pose[.leftShoulder]-up*(0.36+stride*0.07)-carryAcross*0.10+carryForward*(0.12-stride*0.22)
      if let runner {
        let pump = CourtPoint3D(max(-0.19,min(-0.06,runner.freeHand.x*0.38-0.06)),
          max(-0.46,min(-0.20,runner.freeHand.y*0.59)),max(-0.14,min(0.40,runner.freeHand.z*0.63+0.09)))
        pumping += (pose[.leftShoulder]+inHeading(pump)-pumping)*running
      }
      offHand += (pumping-offHand)*chase
    }
    if saving && !twoHands {
      let balance = pose[.leftShoulder]-shoulders*0.22+chestFront*0.16-up*0.44-reachDirection*0.035
      let release = ramp(effortTime,-0.32,-0.14)*(1-ramp(effortTime,0.16,0.36))
      offHand += (balance-offHand)*release
    }
    if dive > 0 && !twoHands {
      let release = divingSave ? min(dive*2,1) : dive
      let balance = pose[.leftShoulder] - shoulders*0.18 + chestFront*0.20 - up*0.26
      offHand += (balance-offHand)*release
    }
    let handBrace = twoHands ? 0 : landingBrace
    if handBrace > 0 {
      var brace = pose[.leftShoulder] + reachDirection*(0.13+0.10*airborneDive)
      if divingSave { brace -= shoulders*0.16 }
      brace.y = 0.046
      offHand += (brace-offHand)*handBrace
    }
    if !twoHands { offHand += (local(-0.29, 0.85, 0.06) - offHand) * rest }
    if let service {
      let t = Float(service.tossProgress ?? 0)
      let fold = model.isWoman && fitted ? ramp(t,0.63,0.96) : ramp(t,0.68,0.95)
      let tossHand = position(ServiceToss.palm(feet:player.pos,side:side,progress:t,leftHanded:model.leftHanded))
      let tucked = chest-shoulders*0.10-up*0.21+chestFront*0.22
      // Fold the tossing arm around the face, keeping its initial toss and
      // final tuck fixed. A straight chord between them passes through the shoulder.
      let around = (-shoulders*0.18+chestFront*0.22) * (4*fold*(1-fold))
      offHand = tossHand+(tucked-tossHand)*fold+around
    } else if swing.style == .serve, let after = elapsed {
      if raulServe {
        // Carry the same tossing hand across impact and release it as
        // the lead leg receives the landing, clear of the racket path.
        let release = ramp(Float(after),0.14,0.53)
        let pocket = chest-shoulders*0.10-up*0.21+chestFront*0.22
        offHand += (pocket-offHand)*(1-release)
      } else {
        let tuck = 1 - ramp(Float(after),0.10,0.31)
        offHand += (chest - shoulders * 0.07 - up * 0.19 + forward * 0.17 - offHand) * tuck
      }
    } else if swing.style == .overhead {
      let locate = ramp(time,-0.75,-0.38)*(1-ramp(time,-0.17,0.025))
      let tuck = ramp(time,-0.17,0.025)*(1-ramp(time,0.18,0.45))
      let toBall = unit(strike-pose[.leftShoulder],fallback:up)
      let guide = pose[.leftShoulder]+unit(up*0.34+forward*0.32+toBall*0.38,fallback:up)*0.64
      let folded = chest+forward*0.17-up*0.20-shoulders*0.05
      offHand += (guide-offHand)*locate
      offHand += (folded-offHand)*tuck
    }
    if side == 0 && game.flight?.acknowledge == true && game.isResolvingPoint { offHand = local(-0.24, 2.03, 0.12) }
    if !twoHands, recoverySet > 0 {
      let throat = pose[.grip]+shaft*0.20
      offHand += (throat-offHand)*recoverySet
    }
    if receiver.readyHands > 0 && !twoHands {
      let throat = pose[.grip]+shaft*0.20
      offHand += (throat-offHand)*receiver.readyHands
    }
    // While closing the net, keep the free hand ahead of the shirt and
    // let it approach the racket throat from below, without a high elbow.
    let betweenShots = time > 0 ? ramp(time,0.44,0.72) : 1-ramp(time,-0.39,-0.235)
    let carryIn = feet.approachRun*betweenShots*(1-serviceWeight)*(1-dive)
    pose.approachCarry = carryIn
    if carryIn > 0 {
      let cradle = chest-shoulders*(0.115+0.03*stride)+chestFront*0.345-up*(0.19+0.035*stride)
      offHand += (cradle-offHand)*(carryIn*carryIn*(3-2*carryIn))
    }
    if saraVolley {
      // Guide the throat into the set, then counterbalance with the free
      // arm. The backhand opens out while the forehand gathers at the ribs.
      let guide = pose[.grip]+shaft*0.19
      let back = sideOfBall < 0
      let spread = ramp(time,-0.145,0.085)
      let reach = back ? 0.15+0.21*spread : 0.11
      let counter = pose[.leftShoulder]-shoulders*reach
        + chestFront*(back ? 0.23-0.36*spread : 0.29)-up*(back ? 0.24 : 0.21)
      let ready = ramp(time,-0.36,-0.21)*(1-ramp(time,0.15,0.34))
      let open = ramp(time,-0.19,-0.045)
      offHand += (guide+(counter-guide)*open-offHand)*ready
    }
    if forehand && movingSwing > 0 {
      let balance = pose[.leftShoulder]-shoulders*0.19+chestFront*0.32-up*0.18
      offHand += (balance-offHand)*movingSwing
    }
    if fitted && forehand && !blocked && !saving {
      // Fold the counterbalancing arm beside the ribs instead of burying
      // the wrist behind the shirt as the hitting shoulder comes through.
      let tuck = ramp(time,-0.17,0.02)*(1-ramp(time,0.20,0.43))
      let pocket = chest-shoulders*0.22+chestFront*0.31-up*0.19
      offHand += (pocket-offHand)*tuck
    }
    if sliceReturn && !twoHands {
      // Keep the counterbalancing hand ahead of the shoulder while
      // the chest turns. Passing through the socket flips the elbow.
      let reach = offHand-pose[.leftShoulder]
      let forwardGap = simd_dot(reach,forward)
      let carry = ramp(time,-0.28,-0.15)*(1-ramp(time,-0.08,-0.005))
      offHand += forward*(max(0,0.20-forwardGap)*carry)
    }
    let freeReach = offHand-pose[.leftShoulder]
    // A diagonal backhand can use the fitted shoulder blade's 24 mm glide.
    // Clipping the support palm before that solve separates the hands.
    let supportReach = armReach + (model == .raul && fitted && preparedDrive && twoHands ? 0.024 : 0)
    if simd_length_squared(freeReach) > supportReach*supportReach {
      offHand = pose[.leftShoulder]+unit(freeReach,fallback:forward)*supportReach
    }
    // When the opponent lifts a lob, the next wing can change as soon as
    // the runner redirects. Let the free hand finish its stride before
    // closing on the handle during the actual backhand preparation.
    let recoveringLob = fitted && model.isWoman && game.flight?.netExchangeLob == true
      && (arrival ?? 0) > 0.65 && elapsed == nil
    if recoveringLob, let flight = game.flight {
      // Round the outside of the ribs while the torso reverses direction.
      let age = Float(flight.elapsed)
      let swingOut = ramp(age,0,0.065)*(1-ramp(age,0.14,0.28))
      let lane = chest-shoulders*0.32+chestFront*0.23-up*0.26
      offHand += (lane-offHand)*swingOut
    }
    if let last = freePalm, delta > 0, !twoHands || recoveringLob, service == nil {
      let offset = offHand-pose[.leftShoulder]
      let difference = offset-last
      offHand = pose[.leftShoulder]+last+difference*min(1,5.6*delta/max(0.0001,simd_length(difference)))
    }
    @inline(never) func finishPose() -> AthletePose {
      pose[.leftHand] = offHand
      let onHandle: Float = divingSave ? 0 : max(0,1-simd_distance(offHand,pose[.grip]+shaft*supportDistance)/0.10)
      pose.supportGrip = service == nil && swing.style != .serve && handBrace == 0 ? onHandle : 0
      pose.fingerCurl = [0.46+0.42*onHandle+0.06*chaseCarry,0.88+0.10*drive]
      if let service {
        let t = Float(service.tossProgress ?? 0)
        pose.fingerCurl.x = 0.44-0.34*ramp(t,0.12,0.42)+0.21*ramp(t,0.60,0.94)
      }
      pose.lateLunge = latePickup
      pose.wideServePickup = earlyPickup != nil && game.flight?.serve == true
        || (hit && pickup && lastMatchPose?.wideServePickup == true)
      pose.diveWeight = airborneDive
      pose.floorBrace = handBrace
      pose.fingerCurl.x *= 1-0.84*handBrace
      var rightPole = unit(right-up*0.5-forward,fallback:right)
      var leftPole = unit(-right-up*0.5-forward,fallback:-right)
      if let measured {
        let blend = motionWeight*0.87
        rightPole += (unit(relative(measured.elbow),fallback:rightPole)-rightPole)*blend
        leftPole += (unit(relative(measured.supportElbow),fallback:leftPole)-leftPole)*blend
      }
      if preparedDrive {
        // The swing plane follows the shoulders. Both elbows have to clear the
        // torso even when a hand crosses the centreline on a two-handed finish.
        let through = ramp(time,-0.18,0.085)
        let strength = ramp(time,-0.74,-0.40)*(1-ramp(time,0.36,0.55))
        let rightBend = unit(shoulders*(0.78-0.27*through) + chestFront*(0.42+0.63*through) - up*0.68,fallback:rightPole)
        let leftBend = unit(-shoulders*(backhand ? 0.66 : 0.39) + chestFront*(backhand ? 0.84 : 0.27) - up*0.91,fallback:leftPole)
        let fold = ramp(time,0.045,0.245)*(1-ramp(time,0.31,0.55))
        // The upper arms travel with the rotating chest. The elbows rise and
        // fold around the shoulders only after the hands have extended forward.
        let rightFinish = unit(shoulders*0.74 + chestFront*0.68 + up*0.20,fallback:rightBend)
        let leftFinish = unit(-shoulders*0.54 + chestFront*0.93 + up*0.17,fallback:leftBend)
        var guide = rightBend+(rightFinish-rightBend)*fold
        if forehand {
          // Carry the upper arm back at shoulder level with a soft elbow.
          // As the leg extends the hand drops, then the elbow comes through.
          let takeback = ramp(time,-0.70,-0.38)*(1-ramp(time,-0.25,-0.11))
          let wrist = pose[.grip]-pose[.rightShoulder]
          let horizontal = wrist-up*wrist.y
          let direction = unit(horizontal,fallback:-forward)
          // The intersection of the two arm segments with a horizontal plane
          // places the elbow at shoulder level without straightening it rigidly.
          let along = min(0.34,simd_length_squared(wrist)/(2*max(0.01,simd_length(horizontal))))
          let outward = unit(simd_cross(up,direction),fallback:right)
          let side = simd_dot(outward,right) >= 0 ? outward : -outward
          let elbow = direction*along + side*sqrt(max(0,0.34*0.34-along*along))
          guide += (unit(elbow-wrist*0.5,fallback:guide)-guide)*takeback
        }
        // Extend the elbows below the wrists’ swing plane through contact.
        // The non-dominant arm drives the two-handed backhand from the left.
        let extensionBeat = ramp(time,-0.14,-0.035)*(1-ramp(time,0.045,0.16))
        let lowBend = unit(-up+forward*0.22+right*0.16,fallback:guide)
        guide += (lowBend-guide)*extensionBeat
        rightPole += (guide-rightPole)*strength
        var supportBend = leftBend+(leftFinish-leftBend)*(backhand ? fold : 0)
        if backhand { supportBend += (unit(-up+forward*0.20-right*0.16,fallback:leftBend)-supportBend)*extensionBeat }
        leftPole += (supportBend-leftPole)*strength
      }
      if overheadLoad {
        let cocked = ramp(time,-0.63,-0.34)*(1-ramp(time,-0.15,-0.03))
        let throwingElbow = unit(shoulders*0.73-forward*0.50+up*0.10,fallback:rightPole)
        rightPole += (throwingElbow-rightPole)*cocked
      }
      if slice {
        let set = ramp(time,-0.58,-0.32)*(1-ramp(time,0.27,0.56))
        let hitting = unit(chestFront*0.90+shoulders*0.32-up*0.86,fallback:rightPole)
        let counter = unit(-shoulders*0.34-up*0.96-chestFront*0.12,fallback:leftPole)
        rightPole += (hitting-rightPole)*set
        leftPole += (counter-leftPole)*set
      }
      if saraVolley {
        let set = ramp(time,-0.33,-0.15)*(1-ramp(time,0.14,0.35))
        // A pickup below the knee lets the elbow trail the hand. A
        // forward elbow pole can line up with the lowered forearm and
        // flip the elbow above the grip as the shoulder turns.
        let pickup = 1-ramp(strike.y,0.49,1.04)
        let block = unit(shoulders*(0.52-0.31*pickup)+chestFront*(0.31-0.98*pickup)-up*0.97,fallback:rightPole)
        let balance = unit(-shoulders*0.38-up*0.94-chestFront*0.28,fallback:leftPole)
        rightPole += (block-rightPole)*set
        leftPole += (balance-leftPole)*set
        let relaxed = unit(-shoulders*0.25-up*0.92-chestFront*0.15,fallback:leftPole)
        let carrying = unit(shoulders*0.31-up*0.94-chestFront*0.12,fallback:rightPole)
        leftPole += (relaxed-leftPole)*carryIn
        rightPole += (carrying-rightPole)*carryIn
      } else if volley && !blocked && dive == 0 {
        let inFront = ramp(time,-0.31,-0.16)*(1-ramp(time,0.15,0.32))
        rightPole += (unit(shoulders*0.70+chestFront*0.65-up*0.68,fallback:right)-rightPole)*inFront
      }
      if let runner {
        let weight = running*chaseCarry
        // Swing from the shoulder with the elbows below the ribs. Keep a
        // bent carrying arm beside the body as the opposite shoe moves out.
        let rightElbow = CourtPoint3D(0.085,-0.27,min(-0.045,runner.elbow.z*0.52))
        let leftElbow = CourtPoint3D(-0.075,-0.26,min(-0.055,runner.freeElbow.z*0.60))
        rightPole += (unit(inHeading(rightElbow),fallback:rightPole)-rightPole)*weight
        leftPole += (unit(inHeading(leftElbow),fallback:leftPole)-leftPole)*weight
      }
      if defensiveReach > 0 || saving {
        let weight = max(defensiveReach, saveLift)
        let outside = unit(shoulders*0.75 + chestFront*0.32 - up*0.60, fallback:right)
        rightPole += (outside-rightPole)*weight
        let counter = unit(-shoulders*0.22-up*0.65-chestFront*0.25,fallback:-up)
        leftPole += (counter-leftPole)*weight
      }
      if let reaction, !reduceMotion, side == 0 && reaction.affirmation != nil && game.flight?.acknowledge != true {
        let t = ramp(Float(game.pointResolution?.elapsed ?? 0), 0.12, 0.4)
        pose[.leftHand] += (chest + forward * 0.15 - pose[.leftHand]) * t
      }
      if raulServe {
        let fold = ramp(time,-0.12,0.025)*(1-ramp(time,0.28,0.55))
        let tucked = unit(-shoulders*0.21-up*0.91-chestFront*0.12,fallback:-up)
        leftPole += (tucked-leftPole)*fold
      }
      if model.isWoman, fitted, let progress = service?.tossProgress {
        // Lead the trophy turn with the elbow below the hand. When the
        // wrist comes close to the shoulder the original pole can line
        // up with the upper arm and turn over to the opposite side.
        let t = Float(progress)
        let guide = ramp(t,0.20,0.35)*(1-ramp(t,0.47,0.62))
        let low = unit(right*0.24-up*0.92-forward*0.74,fallback:rightPole)
        rightPole += (low-rightPole)*guide
      }
      pose[.rightElbow] = elbow(1,shoulder:pose[.rightShoulder],palm:pose[.grip],preferred:rightPole,dt:delta,driving:preparedDrive)
      pose[.leftElbow] = elbow(0,shoulder:pose[.leftShoulder],palm:pose[.leftHand],preferred:leftPole,dt:delta,driving:preparedDrive)
      carryingPalm = pose[.grip]-pose[.rightShoulder]
      carryingAxis = shaft
      freePalm = pose[.leftHand]-pose[.leftShoulder]
      previousStrings = strings
      if game.phase == .live && !game.isResolvingPoint {
        lastReceivePose = game.flight?.hitter == 1-side ? pose : nil
      } else if let start = lastReceivePose, let resolution = game.pointResolution,
                resolution.elapsed < 0.18, game.flight?.hitter == 1-side {
        // A missed contact removes the incoming target immediately. Let the
        // extended receiver lower the racket and unload the planted leg.
        pose = start.blended(to:pose,by:ramp(Float(resolution.elapsed),0,0.18))
        pose.sampleTime = game.time
      } else {
        lastReceivePose = nil
      }
      if let resolution = game.pointResolution, let walk = resolution.baselineWalk, walk.side == side {
        let walkingPath = model.leftHanded ? BaselineWalk(side:side,origin:position(walk.origin.world()).courtPosition) : walk
        var walking = walkingPath.pose(at:resolution.elapsed,reduceMotion:reduceMotion,gesture:resolution.netGesture ?? .saluteCrowd,model:model)
        walking.sampleTime = pose.sampleTime
        walking.hairWind = pose.hairWind
        walking.hairTipWind = pose.hairTipWind
        walking.hemRipple = pose.hemRipple
        walking.hemDrift = pose.hemDrift
        walking.hairSway = pose.hairSway
        walking.hairTipLag = pose.hairTipLag
        walking.curlOffsets = pose.curlOffsets
        walking.exertion = pose.exertion
        walking.recoveryBreath = pose.recoveryBreath
        // An out ball can keep the winner moving until its second bounce.
        // Begin the transition when the walk actually starts. A fixed takeoff
        // pose also keeps the turning racket on the same arc throughout.
        if fitted {
          if walkStart == nil || resolution.elapsed < (walkStart?.elapsed ?? 0) {
            walkStart = (resolution.elapsed,lastMatchPose ?? pose)
          }
          if let start = walkStart {
            let t = ramp(Float(resolution.elapsed-start.elapsed),0,0.32)
            var result = start.pose.blended(to:walking,by:t)
            result.sampleTime = game.time
            return result
          }
        }
        let result = pose.blended(to:walking,by:ramp(Float(resolution.elapsed),0,0.32))
        return result
      }
      walkStart = nil
      if fitted && model.isWoman && game.phase == .finished,
         game.scoring.winner == 1-side, let resolution = game.pointResolution {
        // Follow the ball out, then exhale and lower the chin. Let the
        // racket settle with the chest while both soles keep their marks.
        let t = Float(resolution.elapsed)
        let settle = ramp(t,0.13,0.62)*(1-ramp(speed,0.8,2.6))
        let blink = ramp(t,0.16,0.23)*(1-ramp(t,0.26,0.38))
        let pivot = (pose[.leftHip]+pose[.rightHip])*0.5
        let bow = simd_quatf(angle:-0.094*settle,axis:right)
        for joint: BodyJoint in [.head,.leftShoulder,.rightShoulder,.leftElbow,.rightElbow,.leftHand,.grip,.strings,.racketEdge] {
          pose[joint] = pivot+bow.act(pose[joint]-pivot)
        }
        pose.gaze += (SIMD2<Float>(-0.12,-0.31)-pose.gaze)*settle
        pose.eyeTarget = pose.gaze-SIMD2<Float>(0,0.064*settle)
        pose.blink = max(pose.blink,blink)
        pose.smile *= 1-settle
        pose.jawOpen = max(pose.jawOpen,0.23*settle)
        pose.hairSway.y -= 0.073*settle
      }
      if game.isResolvingPoint, let resolution = game.pointResolution,
         game.coach.records.last?.winner == side && speed < 0.9 {
        pose.settleForApplause(at:resolution.elapsed,side:side)
      }
      return pose
    }
    return finishPose()
  }
}

extension AthletePose {
  /// Finish the shot, plant, and bring the rib cage back over the supporting
  /// feet before acknowledging the stands. Leave the soles on the court.
  mutating func settleForApplause(at seconds: Double, side: Int) {
    let weight = ramp(Float(seconds),0.22,0.93)
    guard weight > 0 else { return }
    let sign: Float = side == 0 ? 1 : -1
    let left = self[.leftShoe], right = self[.rightShoe]
    let center = (left+right)*0.5
    let facing = simd_quatf(angle:(side == 0 ? 0 : .pi)+0.19,axis:[0,1,0])
    let front = facing.act([0,0,-1])
    let balance = CourtPoint3D(center.x,max(0,center.y-0.06),center.z)
    let upright = AthletePose.winnerReaction(at:0,celebration:.saluteCrowd)
    func racketRotation(_ pose: AthletePose) -> simd_quatf {
      let shaft = unit(pose[.strings]-pose[.grip],fallback:[0,1,0])
      let normal = unit(simd_cross(pose[.racketEdge]-pose[.strings],shaft),fallback:front)
      return simd_quatf(simd_float3x3(columns:(simd_cross(shaft,normal),shaft,normal)))
    }
    let racket = simd_slerp(racketRotation(self),facing*racketRotation(upright),weight)
    for joint in BodyJoint.allCases where joint != .leftShoe && joint != .rightShoe && joint != .strings && joint != .racketEdge {
      let target = balance+facing.act(upright[joint])
      self[joint] += (target-self[joint])*weight
    }
    self[.strings] = self[.grip]+racket.act([0,0.49,0])
    self[.racketEdge] = self[.strings]+racket.act([0.132,0,0])
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    for (hip,knee,foot) in [(BodyJoint.leftHip,BodyJoint.leftKnee,left),(.rightHip,.rightKnee,right)] {
      let pole = front+[hip == .leftHip ? -0.12*sign : 0.12*sign,-0.17,0]
      self[knee] = leg.hinge(from:self[hip],to:foot,guide:self[hip]+pole,fallback:pole)
    }
    fingerCurl += (SIMD2<Float>(0.26,0.90)-fingerCurl)*weight
    serviceArmWeight *= 1-weight
    serviceToe.y *= 1-weight
    supportGrip *= 1-weight
    airborneReach *= 1-weight
  }

  var handshakeRacketAxis: CourtPoint3D {
    let across = unit(self[.rightHip]-self[.leftHip],fallback:[1,0,0])
    let forward = simd_cross(CourtPoint3D(0,1,0),across)
    let arm = unit(self[.leftHand]-self[.leftElbow],fallback:[0,-1,0])
    if walking { return unit(-across*0.29-forward*0.43+arm*0.36+[0,-0.76,0],fallback:[0,-1,0]) }
    return unit(-across*0.34+forward*0.16+arm*0.20+[0,-0.88,0],fallback:[0,-1,0])
  }

  mutating func warmUpForCoinToss(at seconds: Double, side: Int, activity: Float) {
    let t = Float(seconds) + (side == 0 ? 0 : 0.63)
    let across = unit(self[.rightHip]-self[.leftHip],fallback:[1,0,0])
    let forward = simd_cross(CourtPoint3D(0,1,0),across)
    let transfer = sin(t*4.8)
    let cycle = t.truncatingRemainder(dividingBy:3.2)
    let spring = ramp(cycle,2.21,2.35)*(1-ramp(cycle,2.35,2.52))
    let landing = ramp(cycle,2.39,2.55)*(1-ramp(cycle,2.55,2.79))
    let hop = 0.043*spring*activity
    let dip: Float = 0.036 + activity*(0.016*abs(transfer) + 0.051*landing)
    let shift = across*(0.046*activity*transfer) + forward*0.018 + [0,hop-dip,0]
    for joint: BodyJoint in [.leftHip,.rightHip,.leftShoulder,.rightShoulder,.head,.strings,.racketEdge] {
      self[joint] += shift
    }
    let legs: [(BodyJoint,BodyJoint,BodyJoint)] = [(.leftHip,.leftKnee,.leftShoe),(.rightHip,.rightKnee,.rightShoe)]
    let geometry = LimbGeometry(upper:0.465,lower:0.445)
    for (index, joints) in legs.enumerated() {
      let (hip,knee,shoe) = joints
      let sign: Float = index == 0 ? -1 : 1
      let rock = max(0,-sign*transfer)
      footRoll[index] += activity*(0.28*rock + 0.12*spring)
      self[shoe].y += hop
      let ankle = self[shoe]+[0,0.18*max(0,sin(heelPitch+footRoll[index])-sin(heelPitch)),0]
      let guide = self[knee]+forward*0.12+across*(sign*0.028)
      self[knee] = geometry.hinge(from:self[hip],to:ankle,guide:guide,fallback:forward)
    }
  }

  mutating func holdRacketForCoinToss() {
    let across = unit(self[.rightHip]-self[.leftHip],fallback:[1,0,0])
    let forward = simd_cross(CourtPoint3D(0,1,0),across)
    let stride = simd_dot(self[.leftShoe]-self[.rightShoe],forward)
    let rightPalm = self[.rightHip]+across*0.14+[0,-0.10,0]+forward*(0.12+0.38*stride)
    self[.grip] = rightPalm
    self[.leftHand] = self[.leftHip]-across*0.15+[0,-0.09,0]+forward*(0.10-0.28*stride)
    self[.rightElbow] = hinge(self[.rightShoulder],self[.grip],length:0.34,bend:across*0.43-forward)
    self[.leftElbow] = hinge(self[.leftShoulder],self[.leftHand],length:0.34,bend:-across*0.43-forward)
    fingerCurl = [0.92,0.25]
  }
}

extension AthletePose {
  /// Acknowledge the crowd once, lowering the free hand as the walk begins.
  mutating func saluteCrowd(at seconds: Double, reduceMotion: Bool = false) {
    let t = Float(seconds)
    let lift = ramp(t,0.08,0.57)*(1-ramp(t,1.85,2.42))
    guard lift > 0 else { return }
    let across = unit(self[.rightShoulder]-self[.leftShoulder],fallback:[1,0,0])
    let up = CourtPoint3D(0,1,0), forward = simd_cross(up,across)
    let shoulder = self[.leftShoulder]
    let raised = shoulder - across*0.26 + up*0.53 + forward*0.12
    self[.leftHand] += (raised-self[.leftHand])*lift
    self[.leftElbow] = hinge(shoulder,self[.leftHand],length:0.34,bend:-across+forward*0.2)
    fingerCurl.x *= 1-lift
    reactionFist *= 1-lift
    smile += (SIMD2<Float>(repeating:0.92)-smile)*lift
    let nod = reduceMotion ? 0 : ramp(t,0.55,0.74)*(1-ramp(t,0.74,1.00))
    gaze += (SIMD2<Float>(-0.72,0.12-0.54*nod)-gaze)*lift
    self[.head] += (forward*0.027-up*0.025)*nod
  }

  /// Upper-body performance in player space, facing the net.
  static func winnerReaction(at seconds: Double, celebration: WinnerCelebration, reduceMotion: Bool = false, expressive: Bool = false) -> Self {
    let t = Float(max(0,min(2,seconds)))
    func beat(_ a: Float,_ b: Float,_ c: Float,_ d: Float) -> Float {
      ramp(t,a,b)*(1-ramp(t,c,d))
    }
    let load = beat(0.02,0.27,0.27,0.49)
    let matchWin = celebration == .matchWin
    let victory = matchWin ? beat(0.12,0.78,1.11,1.96) : 0
    let pump = celebration == .saluteCrowd || matchWin ? 0 : beat(0.18,0.48,0.91,1.46)
    let rising = celebration == .risingFist
    let raise: Float = celebration != .fistPump && !rising ? 0 : rising ? beat(0.26,0.72,0.93,1.47) : pump
    var p = Self()
    let hips = simd_quatf(angle:-0.14+raise*0.14,axis:[0,1,0])
    let turn = -0.18+0.40*raise
    let chest = simd_quatf(angle:turn,axis:[0,1,0])*simd_quatf(angle:load*0.08,axis:[1,0,0])
    let hip = CourtPoint3D(load*0.024-raise*0.035,0.912-load*0.023+raise*0.008,0)
    let shoulder = hip+chest.act([0,0.49,-0.038])
    p[.leftHip] = hip+hips.act([-0.10,0,0]); p[.rightHip] = hip+hips.act([0.10,0,0])
    let collar = chest*simd_quatf(angle:-raise*0.075,axis:[0,0,1])
    p[.leftShoulder] = shoulder+collar.act([-0.175,0,0])
    p[.rightShoulder] = shoulder+collar.act([0.175,0,0])
    p[.leftShoe] = [-0.205,0.061,-0.075]; p[.rightShoe] = [0.177,0.061,0.08]
    p[.leftKnee] = hip+[-0.18,-0.43,-0.12]; p[.rightKnee] = hip+[0.15,-0.43,-0.09]
    // Lift the free upper arm out from the ribs. Curl the forearm above
    // the elbow and keep the knuckles beside the temple through the hold.
    let upperStart = CourtPoint3D(-0.09,-0.24,0.032)
    let foreStart = rising ? CourtPoint3D(0.07,-0.075,-0.207) : CourtPoint3D(0.045,-0.19,-0.13)
    let upperEnd = rising ? CourtPoint3D(-0.075,-0.09,-0.23) : CourtPoint3D(-0.23,0.04,-0.12)
    let foreEnd = rising ? CourtPoint3D(0.03,0.22,-0.025) : CourtPoint3D(0.035,0.27,-0.045)
    func lifted(_ from: CourtPoint3D, _ to: CourtPoint3D) -> CourtPoint3D {
      let rotation = simd_quatf(from:simd_normalize(from),to:simd_normalize(to))
      return chest.act(simd_slerp(simd_quatf(real:1,imag:.zero),rotation,raise).act(from))
    }
    p[.leftElbow] = p[.leftShoulder]+lifted(upperStart,upperEnd)
    p[.leftHand] = p[.leftElbow]+lifted(foreStart,foreEnd)
    p[.rightElbow] = p[.rightShoulder]+chest.act([0.07,-0.23,0.055])
    p[.grip] = p[.rightElbow]+chest.act([0.02,-0.225,-0.145])
    let shaft = simd_normalize(chest.act([0.38,-0.89,-0.14]))
    let edge = simd_normalize(simd_cross(shaft,chest.act([0,0,-1])))
    p[.strings] = p[.grip]+shaft*0.49; p[.racketEdge] = p[.strings]+edge*0.132
    p[.head] = shoulder+chest.act([0,0.185,-0.02])
    let toFist = p[.leftHand] - p[.head]
    let glance = beat(0.06,0.36,1.02,1.38)
    p.gaze = [min(1.15,max(-1.15,atan2(toFist.x,-toFist.z)))*glance,
              atan2(toFist.y,hypot(toFist.x,toFist.z))*glance]
    p.fingerCurl = [0.36+pump*0.64,0.86]
    // “Come” opens into a vowel, closes at /m/, then opens again for “on”.
    let first = beat(0.30,0.43,0.52,0.66), second = beat(0.70,0.85,1.04,1.26)
    p.jawOpen = rising ? first*0.72+second*0.94 : 0
    p.lipRound = rising ? second : 0
    p.blink = beat(1.13,1.19,1.21,1.30)
    p.reactionFist = beat(0.09,0.31,1.03,1.42)
    p.smile = SIMD2(repeating: 0.84 * ramp(t,0.18,0.54))
    // Rotate each segment independently so the wrist follows an arc and
    // the racket stays rigid even between the key poses.
    func arm(_ from: CourtPoint3D,_ to: CourtPoint3D,_ weight: Float) -> CourtPoint3D {
      let q = simd_quatf(from:simd_normalize(from),to:simd_normalize(to))
      return simd_slerp(simd_quatf(real:1,imag:.zero),q,weight).act(from)
    }
    let hold = beat(0.12,0.52,1.06,1.58)
    switch celebration {
    case .doublePump, .chestTap, .cupEar:
      let accent = beat(0.32,0.49,0.52,0.71)+beat(0.72,0.89,0.94,1.20)
      let upper, fore: CourtPoint3D
      switch celebration {
      case .doublePump:
        upper = arm([-0.10,-0.14,-0.20],[-0.09,-0.24,0.05],accent)
        fore = arm([0.01,0.18,-0.16],[0.01,0.045,-0.23],accent)
        p.jawOpen = 0.76*accent
      case .chestTap:
        upper = arm([-0.08,-0.16,-0.19],[-0.06,-0.23,-0.10],accent)
        fore = arm([0.16,0.17,-0.04],[0.16,0.145,-0.055],accent)
      default:
        upper = [-0.23,0.015,-0.12]
        fore = [0.19,0.15,0.055]
        p.reactionFist = 0
        p.fingerCurl.x = 0.36-0.22*hold
      }
      p[.leftElbow] = p[.leftShoulder]+chest.act(arm(upperStart,upper,hold))
      p[.leftHand] = p[.leftElbow]+chest.act(arm(foreStart,fore,hold))
      p.gaze = celebration == .cupEar ? [-0.81,0.14]*hold : [-0.24,-0.18*accent]*hold
    case .racketSalute:
      let wave = reduceMotion ? 0 : sin((t-0.52)*10)*0.15*hold
      p[.rightElbow] = p[.rightShoulder]+chest.act(arm([0.07,-0.23,0.055],[0.21,0.08,-0.09],hold))
      p[.grip] = p[.rightElbow]+chest.act(arm([0.02,-0.225,-0.145],[0.08,0.25,-0.06],hold))
      let lift = simd_quatf(angle:2.38*hold+wave,axis:chest.act([0,0,1]))
      p[.strings] = p[.grip]+lift.act(shaft)*0.49
      p[.racketEdge] = p[.strings]+lift.act(edge)*0.132
      p.reactionFist = 0
      p.fingerCurl.x = 0.36
      p.gaze = [0.64,0.16]*hold
    default: break
    }
    if matchWin {
      // Lift from the shoulders and keep the racket pointing away from the head.
      p[.leftElbow] += chest.act([-0.20,0.42,-0.06])*victory
      p[.leftHand] += chest.act([-0.30,0.87,-0.03])*victory
      p[.rightElbow] += chest.act([0.20,0.42,-0.06])*victory
      p[.grip] += chest.act([0.28,0.88,0.025])*victory
      let lift = simd_quatf(angle:2.10*victory,axis:chest.act([0,0,1]))
      p[.strings] = p[.grip]+lift.act(shaft)*0.49
      p[.racketEdge] = p[.strings]+lift.act(edge)*0.132
      p.gaze = [-0.15,0.10]*victory
      p.fingerCurl = [0.48+0.42*victory,0.92]
      p.reactionFist = 0
      p.victoryLift = victory
      p.smile = [0.96,0.86]*victory
      p.exertion = 0.64*victory
    }
    if !reduceMotion && (expressive || matchWin) {
      // Hair and cloth arrive after the strongest part of the arm action.
      let follow = beat(0.28,0.65,0.91,1.62)
      let lag = follow*sin((t-0.24)*9.2)
      p.hairSway += [0.16*lag,0.09*follow]
      p.hemTwist += 0.14*lag
      p.fabricLag += [-0.017*follow,0.011*lag]
      p.exertion = max(p.exertion,0.53*follow)
    }
    if celebration == .saluteCrowd {
      p.reactionFist = 0
      p.saluteCrowd(at:seconds,reduceMotion:reduceMotion)
    }
    return p
  }
}

/// A courtside cut to the winner's final court position. They face the net
/// and step back to reset, keeping each stance foot anchored until toe-off.
struct WinnerWalk {
  let side: Int
  let origin: CourtPoint3D
  let celebration: WinnerCelebration
  private let stride: CourtPoint3D
  private let sign: Float
  private let firstFoot: Int
  private let winnerModel: AthleteModel?

  init?(shot: PointReplay, winner: Int, celebration: WinnerCelebration) {
    guard let ending = shot.frames.last, celebration != .saluteCrowd else { return nil }
    if celebration != .matchWin {
      guard let strike = shot.strikes.last, strike.hitter == winner, !strike.fault else { return nil }
    }
    let pose = winner == 0 ? ending.near : ending.far
    let hip = (pose[.leftHip]+pose[.rightHip])*0.5
    origin = [hip.x,0,hip.z]
    side = winner
    self.celebration = celebration
    winnerModel = shot.playerModels?[winner]
    sign = winner == 0 ? 1 : -1
    let baseline = CourtPoint3D(Float(PracticeEngine.width/2),0,winner == 0 ? Float(PracticeEngine.length) : 0)
    let path = baseline-origin
    stride = path * min(1.0/3,0.255/max(0.001,simd_length(path)),0.16/max(0.001,abs(path.x)))
    firstFoot = stride.x*sign <= 0 ? 0 : 1
  }

  func highlightCamera(aspect: Float, leftHanded: Bool) -> PlayerCamera {
    let target = origin + CourtPoint3D(0,1.02,0)
    let lateral: Float = leftHanded ? 0.42 : -0.42
    let direction = simd_normalize(CourtPoint3D(lateral*sign,0.085,-sign))
    let distance = max(PlayerCamera.highlightDistance,1.10/(max(0.28,aspect)*tan(Float.pi/9)))
    return PlayerCamera(eye:target+direction*distance,target:target,verticalFOV:40)
  }

  // Keep the base, chest and racket still. Rotate the two arm segments
  // independently so the free hand rises without stretching the elbow.
  func highlightPose(at seconds: Double, reduceMotion: Bool, leftHanded: Bool) -> AthletePose {
    var p = AthletePose.winnerReaction(at:0,celebration:.risingFist)
    let u = reduceMotion ? Float(1) : Float(StrokeAnimation.ease(seconds/0.42))
    func lift(_ segment: CourtPoint3D, toward target: CourtPoint3D) -> CourtPoint3D {
      let rotation = simd_quatf(from:simd_normalize(segment),to:simd_normalize(target))
      return simd_slerp(simd_quatf(real:1,imag:.zero),rotation,u).act(segment)
    }
    let arm = p[.leftElbow]-p[.leftShoulder], forearm = p[.leftHand]-p[.leftElbow]
    p[.leftElbow] = p[.leftShoulder]+lift(arm,toward:[-0.16,0.055,-0.18])
    p[.leftHand] = p[.leftElbow]+lift(forearm,toward:[0.04,0.23,-0.03])
    p.fingerCurl.x = 0.4+0.6*u
    p.reactionFist = u
    p.smile = SIMD2(repeating:0.7*u)
    if !reduceMotion {
      let t = Float(seconds)
      p.jawOpen = 0.68*ramp(t,0.1,0.26)*(1-ramp(t,0.28,0.43))
        + 0.84*ramp(t,0.43,0.57)*(1-ramp(t,0.68,0.91))
      p.lipRound = p.jawOpen*ramp(t,0.36,0.48)
    }
    if leftHanded { p = p.reflectedForLeftHand(across:0) }
    for joint in BodyJoint.allCases { p[joint] *= [sign,1,sign] }
    return p
  }

  /// Hold the lens through the whole gesture. Framing the current
  /// racket tip makes the camera rush in and out twice in two seconds.
  func victoryCamera(aspect: Float) -> PlayerCamera? {
    guard let model = winnerModel, model.isWoman, celebration == .matchWin else { return nil }
    let lead = model.leftHanded ? -sign : sign
    let target = origin+CourtPoint3D(0.19*lead,1.20,0)
    let view = CourtPoint3D(-0.57*lead,0.062,-0.82*sign)
    let distance = max(5.02,3.33/max(0.29,aspect))
    return PlayerCamera(eye:target+view*distance,target:target,verticalFOV:36)
  }

  /// Exhale into the front foot, let the free fist lead, and keep
  /// the heavier racket moving a little longer on the way down.
  private static func victory(at seconds: Float, model: AthleteModel) -> AthletePose {
    let t = min(2,max(0,seconds))
    func beat(_ a: Float,_ b: Float,_ c: Float,_ d: Float) -> Float {
      ramp(t,a,b)*(1-ramp(t,c,d))
    }
    // A longer arm takes a little longer to lift. Preserve the two-second
    // finish and the separate clocks for the free hand and racket.
    let scale = Float(model.heightCM)/169
    let lag = 0.45*(scale-1)
    let load = beat(0,0.22,0.22,0.55)
    let rise = beat(0.18,0.69,1.10,1.89)
    let free = beat(0.10,0.68+lag,1.04,1.83)
    let racket = beat(0.25,0.89+lag,1.23,1.99)
    let unwind = ramp(t,1.25,2)
    let hip = CourtPoint3D(0.015+0.033*load-0.068*rise-0.035*unwind,
                           0.924-0.055*load+0.019*rise,-0.035*rise)
    let belt = simd_quatf(angle:-0.13+0.14*rise,axis:[0,1,0])
    let torso = simd_quatf(angle:-0.23+0.31*free-0.17*racket+0.35*unwind,axis:[0,1,0])
      * simd_quatf(angle:-0.10*load+0.048*rise,axis:[1,0,0])
    let shoulder = hip+torso.act([0,0.49,-0.037])
    var p = AthletePose()
    p.sampleTime = Double(t)
    p[.head] = shoulder+torso.act([0,0.185,-0.025])
    p[.leftShoe] = [-0.164,0.06,-0.095]
    p[.rightShoe] = [0.151,0.06,0.079]
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    for i in 0...1 {
      let right = i == 1, side: Float = right ? 1 : -1
      let joint: BodyJoint = right ? .rightHip : .leftHip
      let shoe: BodyJoint = right ? .rightShoe : .leftShoe
      let arm: BodyJoint = right ? .rightShoulder : .leftShoulder
      let elbow: BodyJoint = right ? .rightElbow : .leftElbow
      p[joint] = hip+belt.act([side*0.10,0,0])
      p[right ? .rightKnee : .leftKnee] = leg.hinge(from:p[joint],to:p[shoe],
        guide:p[joint]+[side*0.12,0,-1],fallback:[0,0,-1])
      let lift = right ? racket : free
      let bend = right ? beat(0.24,0.59,0.59,0.9) : beat(0.1,0.40,0.40,0.74)
      p[arm] = shoulder+torso.act([side*0.177,0.031*lift,0])
      // Sweep each link along an arc. Linear hand interpolation would
      // fold the wrist into the shoulder halfway through the lift.
      let alpha = 0.17+(right ? 2.18 : 2.37)*lift
      let beta = 0.13+(right ? 2.35 : 2.59)*lift+0.43*bend
      let upper = CourtPoint3D(side*sin(alpha),-cos(alpha),0.035-0.46*bend-0.38*sin(.pi*lift))
      let fore = CourtPoint3D(side*sin(beta)*0.52,-cos(beta),-0.44-0.46*bend-0.33*sin(.pi*lift))
      p[elbow] = p[arm]+torso.act(simd_normalize(upper)*(0.265*scale))
      p[right ? .grip : .leftHand] = p[elbow]+torso.act(simd_normalize(fore)*(0.265*scale))
    }
    let handle = torso*simd_quatf(angle:0.42+2.07*racket,axis:[0,0,1])
    p[.strings] = p[.grip]+handle.act([0,-0.49,0])
    p[.racketEdge] = p[.strings]+handle.act([0.132,0,0])
    p.relaxedFreeArm = 1-ramp(free,0.04,0.70)
    p.relaxedRacketArm = 0.66*(1-ramp(racket,0.02,0.63))
    p.victoryLift = free
    p.fingerCurl = [0.30+0.67*free,0.89]
    p.gaze = [-0.16+0.36*unwind,-0.13*load+0.17*rise]
    p.blink = max(beat(0.06,0.12,0.14,0.23),beat(1.37,1.43,1.45,1.55))
    let joy = ramp(t,0.16,0.59)*(1-0.37*unwind)
    p.smile = [0.97*joy,0.90*joy]
    p.jawOpen = 0.36*beat(0.28,0.58,0.83,1.34)
    p.exertion = 0.66-0.21*unwind
    p.recoveryBreath = 0.62*rise
    p.hairSway = [0.15*(racket-free),0.10*load-0.075*rise]
    p.hemTwist = 0.09*(free-racket)
    p.fabricLag = [0.013*(rise-load),0.009*load]
    return p
  }

  func sample(at seconds: Double, reduceMotion: Bool = false, expressive: Bool = false, leftHanded: Bool = false) -> (pose: AthletePose, position: CourtPoint3D) {
    let t = Float(seconds)
    var pose = AthletePose.winnerReaction(at:seconds,celebration:celebration,reduceMotion:reduceMotion,expressive:expressive)
    if celebration == .matchWin {
      if let model = winnerModel, model.isWoman, !reduceMotion { pose = Self.victory(at:t,model:model) }
      if leftHanded { pose = pose.reflectedForLeftHand(across:0) }
      for joint in BodyJoint.allCases { pose[joint] *= [sign,1,sign] }
      return (pose,origin)
    }
    let clock = max(0,min(4,(t-0.14)/0.45))
    let beat = min(3,Int(clock)), phase = clock-Float(beat)
    let swing = ramp(phase,0.055,0.945)
    let arc = sin(.pi*swing)
    let effort = min(1,simd_length(stride)/0.20)
    let moving = (firstFoot+beat)%2
    let supportSide: Float = moving == 0 ? 1 : -1
    // The last foot collects at the baseline instead of taking another stride.
    let old = Float(max(0,beat-1)), next = Float(min(3,beat+1))
    let raulStep = winnerModel == .raul && !reduceMotion
    // In the slow-motion reset, lift before translating and finish
    // travelling before setting the sole down. The other foot stays fixed.
    let travel = raulStep ? swing*swing*(3-2*swing) : swing
    let movingStep = old+(next-old)*travel
    let standingStep = Float(beat)
    // Carry the pelvis evenly between contacts instead of tying its velocity
    // to the swinging ankle. Bias weight over the planted foot at midstance.
    let transfer: Float
    switch beat {
    case 0: transfer = phase*phase
    case 3: transfer = phase*(2-phase)
    default: transfer = phase
    }
    let progress = (old+standingStep)*0.5+(next-old)*0.5*transfer
    let sway = supportSide*0.020*arc*effort
    let position = origin+stride*progress+CourtPoint3D(sign*sway,0,0)
    let lift = 0.013*arc*effort
    let armBeat = supportSide*arc*effort
    let torsion = supportSide*cos(.pi*phase)*effort*ramp(clock,0,0.65)*(1-ramp(clock,3.35,4))
    let pelvis = (pose[.leftHip]+pose[.rightHip])*0.5
    let hips = simd_quatf(angle:0.076*torsion,axis:[0,1,0])
    let chest = simd_quatf(angle:-0.052*torsion,axis:[0,1,0])
    for joint: BodyJoint in [.leftHip,.rightHip] { pose[joint] = pelvis+hips.act(pose[joint]-pelvis) }
    for joint: BodyJoint in [.leftShoulder,.rightShoulder,.head,.leftElbow,.rightElbow,.leftHand,.grip,.strings,.racketEdge] {
      pose[joint] = pelvis+chest.act(pose[joint]-pelvis)
    }
    for (shoulder,joints,angle) in [
      (BodyJoint.rightShoulder,[BodyJoint.rightElbow,.grip,.strings,.racketEdge],0.17*armBeat),
      (.leftShoulder,[.leftElbow,.leftHand],-0.16*armBeat*ramp(t,1.10,1.56))
    ] {
      let pivot = pose[shoulder], swing = simd_quatf(angle:angle,axis:[1,0,0])
      for joint in joints { pose[joint] = pivot+swing.act(pose[joint]-pivot) }
    }
    if leftHanded { pose = pose.reflectedForLeftHand(across:0) }
    for joint in BodyJoint.allCases {
      pose[joint] *= [sign,1,sign]
      pose[joint].y += lift
    }
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    for (i,hip,knee,shoe) in [(0,BodyJoint.leftHip,BodyJoint.leftKnee,BodyJoint.leftShoe),
                              (1,.rightHip,.rightKnee,.rightShoe)] {
      let isMoving = i == moving
      let foothold = isMoving ? movingStep : standingStep
      let clearance: Float = raulStep ? (0.059+0.008*(next-old))*(1+0.44*(0.5-swing)) : 0.042
      let ankle = CourtPoint3D((i == 0 ? -0.155 : 0.155)*sign,
                               0.060+(isMoving ? clearance*arc*effort : 0),
                               (i == firstFoot ? 0.02 : -0.02)*sign)
      // On a diagonal reset the outside shoe leads laterally. The other
      // collects underneath the hip without crossing the planted leg.
      let lateralStart = Float(beat/2)*1.5
      let lateralStep = lateralStart + (isMoving ? travel : Float(beat%2))*1.5
      let placement = CourtPoint3D(stride.x*lateralStep,0,stride.z*foothold)
      pose[shoe] = ankle+placement-(position-origin)
      let pole = CourtPoint3D(i == 0 ? -0.09*sign : 0.09*sign,0,-sign)
      pose[knee] = leg.hinge(from:pose[hip],to:pose[shoe],guide:pose[hip]+pole,fallback:pole)
      let roll: Float = raulStep ? 0.18+0.12*(1-swing) : 0.13
      pose.footRoll[i] = isMoving ? roll*sin(2 * .pi*swing)*effort : 0
    }
    return (pose,position)
  }
}

extension AthletePose {
  /// The locker camera looks at this mark. Seed a complete neutral rig
  /// without running a point or evaluating match footwork during navigation.
  static func lockerBase(for model: AthleteModel) -> Self {
    var pose = AthletePose()
    let mark = CourtPoint3D(4.115, 0.06, 24.6)
    pose[.leftShoe] = mark
    pose[.rightShoe] = mark
    pose.lockerWarmup(model:model, at:0)
    pose.sampleTime = nil
    pose.soleHeading = nil
    return pose
  }

  /// Start from the standing frame every time. Leave the feet planted while
  /// the weight settles onto one leg, counter-rotating hips and shoulders.
  mutating func poseForLocker(model: AthleteModel, closeUp: Bool, time: TimeInterval?, garmentDetail: Bool = false) {
    let t = Float((time ?? 0).truncatingRemainder(dividingBy: 3600))
    let open: Bool
    let tempo: Float
    switch model.playStyle {
    case .shotmaker: (open, tempo) = (model.isWoman, 1.56)
    case .bigServer, .aggressiveBaseliner: (open, tempo) = (false, 1.78)
    case .allCourt, .serveAndVolley, .chipAndCharger: (open, tempo) = (true, 1.65)
    case .grinder, .counterpuncher: (open, tempo) = (false, 1.48)
    case .pusher, .junkballer: (open, tempo) = (true, 1.32)
    }
    // Stagger the breaths by stature and give each player a distinct beat.
    let cadence = tempo + Float(model.heightCM - 180) * 0.006
    let beat = sin(t * cadence)
    let sway = sin(t * (0.56 * cadence))
    // Keep the racket below the chest for a clear view of the kit.
    let lively = !model.usesFittedStance && !garmentDetail && (model == .woman || model.playStyle == .counterpuncher)
    let wide = model == .man || model.playStyle == .bigServer
    let cycle = t.truncatingRemainder(dividingBy: 8.8)
    let flourish = min(1, max(0, (cycle - 4.6) / 1.15))
    let spin = flourish * flourish * (3 - 2 * flourish)
    let wave = sin(.pi * flourish)
    let lift = model.usesFittedStance ? wave*wave : wave
    let step = lively ? 0.032 + 0.012 * beat : 0
    let hand: Float = leftHanded ? -1 : 1
    let settle: Float = model == .raul ? 0.066 : open ? -0.061 : 0.038
    // The same mark is seen from both sides as the locker camera orbits.
    // Keep Sara's weight between her heels and turn only with the racket.
    let centered = model.usesFittedStance
    let shift = centered ? 0.004*sway : hand * (settle + 0.019 * sway)
    // Raul's head follows the shirt frame, including in the portrait.
    let angle: Float = model == .raul ? (closeUp ? -0.18 : -0.12) : (open ? -0.32 : 0.29)
    let turn = centered ? 0.008*beat - 0.025*lift : hand * (angle + 0.038 * beat - 0.085 * lift)
    let lean: Float = lively ? -0.075 : wide ? -0.036 : -0.016
    let shoulderRoll: Float = centered ? 0.004 * sway : wide ? -0.048 : -shift
    let inhale: Float = model.usesFittedStance ? 0.004 * beat : 0
    let pivot = (self[.leftHip] + self[.rightHip]) * 0.5
    let chest = (self[.leftShoulder] + self[.rightShoulder]) * 0.5
    for joint in [BodyJoint.leftHip, .rightHip] {
      let offset = self[joint] - pivot
      self[joint] = pivot + simd_quatf(angle: -turn * 0.4, axis: [0,1,0]).act(offset)
        + CourtPoint3D(shift, offset.x * shift - step, 0)
    }
    for joint in [BodyJoint.leftShoulder, .rightShoulder, .leftElbow, .rightElbow,
                  .leftHand, .grip, .strings, .racketEdge, .head] {
      let offset = self[joint] - chest
      self[joint] = chest + simd_quatf(angle: turn, axis: [0,1,0]).act(offset)
        + CourtPoint3D(shift * 0.39, offset.x * shoulderRoll - step + inhale, lean)
    }
    let lead: BodyJoint = leftHanded ? .leftShoe : .rightShoe
    let trail: BodyJoint = leftHanded ? .rightShoe : .leftShoe
    if model.usesFittedStance {
      // Start from a standing portrait, independent of the return-ready
      // width, heel lift and knee guides on the incoming court frame.
      let center = (self[lead]+self[trail])*0.5
      self[.rightShoe] = center+[0.112,0,-0.012]
      self[.leftShoe] = center+[-0.112,0,0.012]
      soleHeading = [0.11,-0.11]
      heelPitch = 0
      footRoll = .zero
      sampleTime = time
      for (hip,knee,shoe) in [(BodyJoint.leftHip,BodyJoint.leftKnee,BodyJoint.leftShoe),(.rightHip,.rightKnee,.rightShoe)] {
        self[knee] = (self[hip]+self[shoe])*0.5 + [0,0,-0.062]
      }
    } else {
      self[lead].z -= 0.095
      self[trail].z += wide ? 0.045 : 0.085
      self[trail].x += hand * (wide || lively ? -0.054 : 0.045)
      self[lead].x += hand * (wide ? 0.042 : 0)
      shoeYaw = SIMD2<Float>(0.14, -0.16)
    }
    let free: BodyJoint = leftHanded ? .grip : .leftHand
    let elbow: BodyJoint = leftHanded ? .rightElbow : .leftElbow
    let hip: BodyJoint = leftHanded ? .rightHip : .leftHip
    if lively {
      self[free] = pivot + CourtPoint3D(-hand * 0.115, 0.23, -0.365)
      self[elbow] = pivot + CourtPoint3D(-hand * 0.31, 0.19, -0.105)
      fingerCurl[leftHanded ? 1 : 0] = 0.43
    } else if model.usesFittedStance {
      self[free] = self[hip]+CourtPoint3D(-hand*0.05,-0.047,-0.141)
      self[elbow] = self[hip]+CourtPoint3D(-hand*0.176,0.148,0.126)
      relaxedFreeArm = 0.77
      fingerCurl[leftHanded ? 1 : 0] = 0.19
    } else if open && !wide {
      self[free] = self[hip] + CourtPoint3D(-hand * 0.094, -0.025, -0.125)
      self[elbow] = self[hip] + CourtPoint3D(-hand * 0.28, 0.18, 0.09)
      relaxedFreeArm = 0.75
      fingerCurl[leftHanded ? 1 : 0] = 0.18
    } else {
      self[free] += CourtPoint3D(-hand * 0.01, -0.085, -0.08)
      self[elbow].x += hand * 0.048
    }
    let hittingElbow: BodyJoint = leftHanded ? .leftElbow : .rightElbow
    let direction: CourtPoint3D
    if lively {
      self[racketHand] = pivot + CourtPoint3D(hand * 0.185, 0.115 + beat * 0.018, -0.37)
      self[hittingElbow] = pivot + CourtPoint3D(hand * 0.30, 0.18, -0.09)
      direction = [-hand * 0.80, 0.48, -0.29]
    } else if model.usesFittedStance {
      self[racketHand] = pivot + CourtPoint3D(hand*(0.246+0.009*sway),-0.134+0.011*beat,-0.179)
      // Keep the elbow guide clear of the fitted shirt through the
      // inhale so the wrist follows one continuous arc into the roll.
      self[hittingElbow] = pivot + CourtPoint3D(hand*0.265,0.140,0.084)
      direction = [hand*0.14,-0.92,-0.30]
    } else if model == .raul {
      self[racketHand] = pivot + CourtPoint3D(0.31 + 0.024 * sway, 0.16, -0.33)
      self[hittingElbow] = pivot + CourtPoint3D(0.315, 0.18, -0.035)
      direction = [0.67, 0.72 + beat * 0.06, -0.23]
    } else {
      self[racketHand] += CourtPoint3D(hand * 0.053, 0.012 + beat * 0.013, -0.10)
      direction = [hand * (wide ? 0.36 : 0.60), -0.72, -0.38]
    }
    // Roll the racquet about its handle while the grip briefly loosens.
    self[racketHand] += CourtPoint3D(hand * 0.035, 0.075, -0.043) * lift
    fingerCurl[leftHanded ? 0 : 1] = 0.94 - 0.27 * lift
    let shaft = simd_normalize(direction + CourtPoint3D(hand * 0.046 * sway, 0.13 * lift, 0))
    let roll = simd_quatf(angle: hand * (2 * .pi * spin + 0.12 * beat), axis: shaft)
    let edge = simd_normalize(simd_cross(shaft, CourtPoint3D(0.24 * hand,0,1)))
    self[.strings] = self[racketHand] + shaft * 0.49
    self[.racketEdge] = self[.strings] + roll.act(edge) * 0.14
    hairSway = [0.035 * sway, 0.022 * beat + 0.035 * lift]
    fabricLag = [0.008 * sway, 0.005 * beat]
    recoveryBreath = 0.38 + 0.32 * beat
    let glance = max(0, sin(1.15 * t) - 0.72) * 0.41 - hand * 0.09 * lift
    gaze = [(closeUp ? 0.19 : 0.05) + glance + turn * 0.22, 0.006 + beat * 0.014]
    eyeTarget = [(closeUp ? 0.18 : 0) + glance, 0.015]
    smile = (open ? SIMD2<Float>(0.84,0.71) : SIMD2<Float>(0.56,0.72)) + SIMD2(repeating:0.07 * beat)
    if model == .raul { smile = [0.33 + beat * 0.08, 0.85 + beat * 0.09] }
    if wide { focus = 0.32 + 0.11 * beat }
    let phase = t.truncatingRemainder(dividingBy: open ? 4.7 : 5.3)
    blink = max(0, 1 - abs(phase - 3.1) / 0.115)
    if model.usesFittedStance {
      // Acknowledge the viewer, look down just before the racket roll and
      // lift the eyes back first. Keep both endpoints of the idle loop quiet.
      let glance = ramp(cycle,4.29,4.59)-ramp(cycle,5.26,5.61)
      let follow = ramp(cycle,4.41,4.87)-ramp(cycle,5.40,5.93)
      let greeting = ramp(cycle,0.47,1.27)-ramp(cycle,2.12,3.41)
      let returnSmile = ramp(cycle,5.58,6.29)-ramp(cycle,7.27,8.66)
      let warmth = greeting+0.81*returnSmile
      smile = [0.59+0.36*warmth-0.23*follow,0.52+0.34*warmth-0.19*follow]
      if model.usesTourPolish {
        let rest = model.isWoman ? SIMD2<Float>(0.45,0.40) : SIMD2<Float>(0.33,0.40)
        smile = rest + SIMD2<Float>(0.29,0.24)*(warmth-0.48*follow)
      }
      gaze = [hand*0.075*follow+0.012*sway,0.015+0.012*beat-0.10*follow]
      eyeTarget = [hand*0.16*glance,0.012-0.32*glance]
      blink = max(ramp(cycle,3.03,3.10)-ramp(cycle,3.11,3.23),
                  ramp(cycle,5.42,5.49)-ramp(cycle,5.50,5.64))
    }
  }
}

extension AthletePose {
  /// A split-step, compact shadow forehand and reaction volley for the Front
  /// preview. Sample from the standing frame so dragging never accumulates drift.
  mutating func lockerWarmup(model: AthleteModel, at seconds: Double) {
    let pace: Double
    switch model.playStyle {
    case .serveAndVolley, .chipAndCharger: pace = 1.13
    case .aggressiveBaseliner, .bigServer: pace = 1.05
    case .counterpuncher, .grinder: pace = 1.09
    case .junkballer, .pusher: pace = 0.93
    case .shotmaker, .allCourt: pace = 1
    }
    let t = Float((seconds*pace).truncatingRemainder(dividingBy:5.6))
    func beat(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
      ramp(t,a,b)-ramp(t,c,d)
    }
    let split = beat(0.12,0.30,0.30,0.49) + beat(2.98,3.16,3.16,3.35)
    let load = beat(0.34,0.61,0.92,1.48) + beat(3.20,3.46,3.68,4.05)
    let coil = beat(0.48,1.08,1.15,1.75)
    let drive = beat(1.15,1.65,1.69,2.21)
    let finish = beat(1.61,2.13,2.26,2.93)
    let block = beat(3.54,3.98,4.16,4.83)
    let breathe = sin(t*(2 * .pi/5.6))
    let center = (self[.leftShoe]+self[.rightShoe])*0.5
    let hand: Float = model.leftHanded ? -1 : 1
    leftHanded = model.leftHanded
    sampleTime = seconds
    let transfer = 0.078*coil-0.060*finish+0.068*block
    let spring = 0.036*split
    let hip = CourtPoint3D(center.x+hand*transfer,0.897+spring-0.064*load+0.024*finish,center.z)
    let turn = hand*(-0.53*coil+0.18*drive+0.56*finish-0.22*block)
    let hips = simd_quatf(angle:turn*0.43,axis:[0,1,0])
    let chest = simd_quatf(angle:turn,axis:[0,1,0])
    let collar = hip + CourtPoint3D(0,0.493-0.015*load+0.006*breathe,-0.055-0.042*load)
    self[.leftHip] = hip + hips.act([-0.10,0,0])
    self[.rightHip] = hip + hips.act([0.10,0,0])
    self[.leftShoulder] = collar + chest.act([-0.18,0,0])
    self[.rightShoulder] = collar + chest.act([0.18,0,0])
    self[.head] = collar + [0,0.216,-0.036]
    heelPitch = 0
    soleHeading = [0.15,-0.15]
    footRoll = hand > 0 ? [0.16*coil,0.24*finish] : [0.24*finish,0.16*coil]
    let stance = 0.205+0.027*split
    self[.leftShoe] = [center.x-stance,0.06+spring,center.z-hand*0.05]
    self[.rightShoe] = [center.x+stance,0.06+spring,center.z+hand*0.05]
    for (i,leg) in [(BodyJoint.leftHip,BodyJoint.leftKnee),(.rightHip,.rightKnee)].enumerated() {
      self[leg.1] = (self[leg.0]+ankleTarget(i))*0.5 + [i == 0 ? -0.04 : 0.04,0,-0.14]
    }

    // Lead with the hand, then let the racket catch up and wrap across
    // the chest. Both targets remain in front of the body during recovery.
    let lateral = 0.15+0.28*coil+0.16*drive-0.27*finish+0.21*block
    let height = 0.18-0.08*coil-0.02*drive+0.22*finish+0.10*block
    let reach = 0.37-0.19*coil+0.15*drive+0.07*finish+0.13*block
    self[racketHand] = hip + [hand*lateral,height,-reach]
    let free: BodyJoint = leftHanded ? .grip : .leftHand
    self[free] = hip + [hand*(-0.145+0.10*coil-0.17*finish-0.16*block),
                         0.21+0.11*coil-0.09*finish,-0.345-0.17*coil+0.12*finish]
    for right in [false,true] {
      let shoulder: BodyJoint = right ? .rightShoulder : .leftShoulder
      let wrist: BodyJoint = right ? .grip : .leftHand
      self[right ? .rightElbow : .leftElbow] = hinge(self[shoulder],self[wrist],
        length:0.325,bend:[right ? 0.9 : -0.9,-0.76,0.3])
    }
    // Keep the ready racket on the hitting side so the strings don't
    // obscure the face while the player waits between repetitions.
    let shaft = simd_normalize(CourtPoint3D(hand*(0.36+0.38*coil+0.22*drive-1.21*finish+0.12*block),
      0.54-0.21*coil-0.38*drive-0.22*finish+0.10*block,
      -0.60+0.78*coil-0.28*drive+0.45*finish))
    let edge = simd_normalize(simd_cross(shaft,[0,0,1]))
    self[.strings] = self[racketHand]+shaft*0.49
    self[.racketEdge] = self[.strings]+edge*0.14
    fingerCurl = leftHanded ? [0.94,0.45] : [0.45,0.94]
    gaze = [hand*(0.22*coil-0.16*finish+0.19*block),-0.08-0.08*drive]
    eyeTarget = gaze
    blink = beat(2.47,2.56,2.56,2.66)
    smile = [0.42+0.17*breathe,0.60]
    hairSway = [0.05*turn,0.04*split]
    fabricLag = [-0.06*turn,0.02*load]
  }
}

/// The two signed sides of a bend meet at the same hem. Measure the
/// current pose instead of advancing a fabric clock during replay.
struct CourtFabricLoad: Equatable {
  let bend: Int
  let turn: Int

  init(_ p: AthletePose) {
    let hip = (p[.leftHip]+p[.rightHip])*0.5
    let chest = (p[.leftShoulder]+p[.rightShoulder])*0.5
    let up = chest-hip
    let pelvis = p[.rightHip]-p[.leftHip]
    let shoulders = p[.rightShoulder]-p[.leftShoulder]
    // Horizontal hip and shoulder directions isolate twist from arm reach.
    let cross = pelvis.z*shoulders.x-pelvis.x*shoulders.z
    let dot = pelvis.x*shoulders.x+pelvis.z*shoulders.z
    let twist = abs(cross)+abs(dot) > 0.001 ? atan2(cross,dot) : 0
    let tilt = atan2(hypot(up.x,up.z),max(0.12,up.y))
    let legs = (p[.leftKnee]+p[.rightKnee])*0.5
    let crouch = max(0,0.44-(hip.y-legs.y))
    let fold = min(1,1.35*tilt+min(0.32,2.2*crouch))
    bend = Int((fold*15).rounded())
    turn = Int((min(1,max(-1,twist/0.91))*7).rounded())
  }

  // The layout occupies the low 16 bits. The extra byte still fits an
  // exact Float integer, including the highest women's garment flags.
  var code: Int { bend | ((turn+7)<<4) }
  func encoded(layout: Int) -> Float { Float((layout & 0xffff) | (code<<16)) }
}
