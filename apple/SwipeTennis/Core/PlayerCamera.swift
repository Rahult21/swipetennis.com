import Foundation
import simd

enum MatchViewpoint: String, CaseIterable {
  case baseline = "Player follow", wide = "Wide court"
  case close = "Close baseline", courtside = "Over the shoulder"

  var zoomLevel: Float { self == .courtside ? 2 : self == .close ? 1 : 0 }
}

extension PracticeEngine {
  func receivingServe(_ side: Int) -> Bool {
    switch phase {
    case .serving, .serveFault: return scoring.server != side
    case .live: return flight?.serve == true && flight?.hitter != side
    default: return false
    }
  }
}

/// A perspective camera fitted to playable positions. The close end may crop
/// unused run-off, but the athlete, ball and next playable ring stay inside.
struct PlayerCamera {
  let eye, target: CourtPoint3D
  let verticalFOV: Float

  static let highlightDistance: Float = 20 * 0.3048
  // Preserve a wider fit for a tall lob or narrow phone.
  var wideHighlight: Self {
    let offset = eye-target
    let length = simd_length(offset)
    guard length > 0, length < Self.highlightDistance else { return self }
    return Self(eye:target+offset*(Self.highlightDistance/length),target:target,verticalFOV:verticalFOV)
  }

  static func netExchange(aspect: Float) -> Self {
    let focus = CourtPoint3D(4.115,1.08,Float(PracticeEngine.net))
    let direction = simd_normalize(CourtPoint3D(-1,0.12,0.26))
    let distance = max(highlightDistance,1.56/(max(0.28,aspect)*tan(Float.pi/8)))
    return Self(eye:focus+direction*distance,target:focus,verticalFOV:45)
  }

  /// Stay ten feet in front of the rear boards for the whole incoming serve.
  /// Pan between the receiver and the visible mark. A wide return needs more
  /// angular coverage, never a dolly backwards through the baseline seats.
  static func serveReturn(side: Int, player: Vec, mark: Vec?, ball: CourtPoint3D,
                          aspect: Float, style: MatchViewpoint, reduceMotion: Bool) -> Self {
    let sign: Float = side == 0 ? 1 : -1
    let end = side == 0 ? Float(PracticeEngine.length) : 0
    let own = player.world(), guide = mark?.world() ?? own
    let fixed = reduceMotion || style == .wide
    let landscape = min(1,max(0,(aspect-0.75)/0.55))
    let centre = Float(PracticeEngine.width/2)
    let lane = own.x + (guide.x-own.x)*0.4
    let x = fixed ? centre : lane + (centre-lane)*(0.12+0.68*landscape)
    let height: Float = fixed ? 13 - 5*landscape : 5.0 + 1.3*landscape - 0.55*style.zoomLevel
    let rail = CourtRunoff.rearBoard - 10*0.3048
    // Only a player deliberately retreating deep into the runoff can move
    // the rail. Leave clearance for their heels and the end wall.
    let depth = fixed ? rail : min(CourtRunoff.rearBoard-0.2,max(rail,(own.z-end)*sign+4.8))
    let eye = CourtPoint3D(x,height,end+sign*depth)
    let near = fixed ? Float(-2.8) : (end-own.z)*sign-0.55
    let far = Float(PracticeEngine.length)+0.9
    let pitch = (atan2(height,depth+near)+atan2(height-3.65,depth+far))/2
    let aim = CourtPoint3D(0,-sin(pitch),-sign*cos(pitch))
    var tangent = tan((46-3*style.zoomLevel) * Float.pi/360)
    // A horizontal span shares one camera depth. Fit its two ends together.
    func fit(_ point: CourtPoint3D, radius: Float = 0) {
      let dz = (eye.z-point.z)*sign, dy = height-point.y
      let distance = max(0.001,dy*(-aim.y)+dz*abs(aim.z))
      let up = dz*(-aim.y)-dy*abs(aim.z)
      let span = max((abs(point.x-x)+radius)/aspect,abs(up))
      tangent = max(tangent,1.08*span/distance)
    }
    if fixed {
      // One stationary composition, including both wide return lanes.
      fit([x,2.35,end+sign*2.8],radius:6)
      fit([x,0,end+sign*2.8])
    } else {
      fit(own+[0,0,sign*0.55],radius:1.12)
      fit(own+[0,2.2,0],radius:1.12)
      fit(guide+[0,0,sign*0.45],radius:0.75)
      fit([centre,3.65,end-sign*far],radius:2)
      fit(ball)
    }
    return Self(eye:eye,target:eye+aim*12,verticalFOV:Self.returnFOV(tangent,height:height,depth:depth,pitch:pitch))
  }

  /// Solve the lower screen edge against the rear boundary, allowing for
  /// the tracking lag when a wide serve becomes visible on a narrow phone.
  private static func returnFOV(_ tangent: Float, height: Float, depth: Float, pitch: Float) -> Float {
    let limit = atan2(height,depth-CourtRunoff.rearBoard+0.25)-pitch
    return min(atan(tangent),limit,1.32)*360 / .pi
  }

  func fittingIncomingServe(_ ball: CourtPoint3D, mark: Vec?, aspect: Float) -> Self {
    func extent(_ point: CourtPoint3D) -> Float {
      let p = projected(point,aspect:aspect)
      return max(abs(p.x),abs(p.y))*1.08
    }
    let scale = max(1,extent(ball),mark.map { extent($0.world()) } ?? 0)
    let pitch = atan2(eye.y-target.y,abs(eye.z-target.z))
    let depth = abs(eye.z-Float(PracticeEngine.net))-Float(PracticeEngine.net)
    let fov = Self.returnFOV(tan(verticalFOV * .pi/360)*scale,height:eye.y,depth:depth,pitch:pitch)
    return Self(eye:eye,target:target,verticalFOV:fov)
  }

  static func frame(side: Int, player: Vec, trackedX: Float, receiver: Vec?, recovery: Vec?, ball: CourtPoint3D,
                    aspect: Float, intro: Float, reduceMotion: Bool, style: MatchViewpoint, serving: Bool = false) -> Self {
    let sign: Float = side == 0 ? 1 : -1
    let wide = min(1,max(0,(aspect-0.75)/0.55))
    let t = reduceMotion ? 1 : intro
    let zoom = style.zoomLevel
    let broadcastTarget = CourtPoint3D(4.115,0.55,11.885+sign*(2.1+3.4*wide))
    let follow = reduceMotion ? 0 : min(0.95,max(-0.95,(trackedX-4.115)*0.23))
    let fixedPitch: Float = 0.75-0.17*wide-(reduceMotion ? 0.08*zoom : 0)
    let direction = simd_normalize(CourtPoint3D(follow*0.11+(1-t)*0.38,fixedPitch+(1-t)*2.4,sign))
    let baseline = style != .wide && !reduceMotion
    let amount = baseline ? t*t*(3-2*t) : 0
    let own = player.world()
    // Frame the playable lane between the receiver and the next target. A
    // portrait camera pointed only at the player has to retreat far behind
    // the baseline to keep a crosscourt return in view.
    let trackingWeight = 0.68 + 0.16*wide
    let nextX = Float((receiver ?? recovery ?? player).x)
    let lookAcross = max(-1.55,min(1.55,(nextX-own.x)*0.30))*(1-0.8*wide)
    let focusX = 4.115+(trackedX-4.115)*trackingWeight+lookAcross
    let inset = zoom*1.05 + min(1,zoom)*wide*0.95
    let depth = (serving ? 6.8+0.7*wide : 5.95+1.55*wide) - inset
    let closeTarget = CourtPoint3D(focusX,0.78,own.z-sign*depth)
    let goal = broadcastTarget+(closeTarget-broadcastTarget)*amount
    let pitch = (serving ? 0.535-0.06*wide : 0.455+0.02*wide) - zoom*(serving ? 0.058 : 0.070)
    let closeDir = simd_normalize(CourtPoint3D(0,pitch,sign))
    let view = simd_normalize(direction+(closeDir-direction)*amount)
    let followFOV: Float = serving ? 45+3*wide : 44+4*wide
    let fov = (53+5*wide)*(1-amount)+(followFOV+zoom*(serving ? 2 : -2))*amount
    let xAxis = simd_normalize(simd_cross([0,1,0],view)), yAxis = simd_cross(view,xAxis)
    let tangent = tan(fov * .pi/360)
    var distance: Float = baseline ? 7.0-zoom*0.75 : 12.0
    func include(_ point: CourtPoint3D, margin: Float) {
      let local = point-goal
      let projected = max(abs(simd_dot(local,xAxis))/(max(0.29,aspect)*tangent),abs(simd_dot(local,yAxis))/tangent)
      distance = max(distance,simd_dot(view,local)+margin*projected)
    }
    if amount<1 {
      for x: Float in [-1.64,9.87] { for z: Float in [-2.4,26.4] {
        // The opening shot dissolves continuously from the full stadium to the player.
        let corner = CourtPoint3D(x,0,z)
        include(corner+(own-corner)*amount,margin:1.06)
      } }
    }
    if baseline {
      // Allow space for the hitting arm on both sides and the overhead toss.
      for dx: Float in [-1.12,1.12] {
        include(own+[dx,0,sign*0.55],margin:1.17)
        include(own+[dx,3.12,0],margin:1.12)
      }
      let far = side == 0 ? Float(-1.1) : 24.87
      for x: Float in [-0.42,8.65] { include([x,1.95,far],margin:1.08) }
      for point in [receiver,recovery].compactMap({$0}) {
        for dx: Float in [-0.82,0.82] { include(point.world()+[dx,0,sign*0.45],margin:1.13) }
      }
    }
    if serving {
      // Fit the whole service area so dragging either blue target never moves the camera.
      let net = Float(PracticeEngine.net)
      let serviceLine = Float(ServeGeometry.serviceLine)
      for x: Float in [-0.6,8.83] {
        include([x,0,net],margin:1.08)
        include([x,0,net-sign*(serviceLine+0.6)],margin:1.08)
      }
    }
    if reduceMotion {
      // Hold a steady broadcast frame, with room beyond both baselines.
      for x: Float in [-4,12.23] { for z: Float in [-7.5,31.27] {
        include([x,0,z],margin:1.08)
      } }
    } else { include(ball,margin:1.12) }
    let opening = Self(eye:goal+view*(distance+(1-t)*2.8),target:goal,verticalFOV:fov)
    // Close angles follow the athlete in landscape too. Keep the same
    // safe framing for the racket, toss, live ball and movement targets.
    guard aspect > 1, !reduceMotion, zoom == 0 else { return opening }
    // From the baseline rail both courts stay in shot. Only the lateral
    // framing follows play, so rushing the net does not drag the lens forward.
    let centre: Float = 4.115
    let pan = style == .baseline ? min(0.65,max(-0.65,(trackedX-centre)*0.16)) : 0
    let end = side == 0 ? Float(PracticeEngine.length) : 0
    let extra: Float = style == .wide ? 2.3 : 0
    var rail = Self(eye:[centre+pan*0.40,8.1+extra*0.38,end+sign*(10.7+extra)],
                    target:[centre+pan,0.45,end-sign*7.7],verticalFOV:36.5)
    for x: Float in [-1.37,9.60] {
      rail = rail.including([x,0,end],aspect:aspect,margin:1.04)
      rail = rail.including([x,1.9,Float(PracticeEngine.length)-end],aspect:aspect,margin:1.05)
    }
    for target in [player,receiver,recovery].compactMap({ $0 }) {
      rail = rail.including(target.world()+[0,0,sign*0.24],aspect:aspect,margin:1.06)
      rail = rail.including(target.world(height:2.95),aspect:aspect)
    }
    rail = rail.including(ball,aspect:aspect)
    let blend = min(1,(aspect-1)/0.40)*t*t*(3-2*t)
    return Self(eye:opening.eye+(rail.eye-opening.eye)*blend,target:opening.target+(rail.target-opening.target)*blend,
                verticalFOV:opening.verticalFOV+(rail.verticalFOV-opening.verticalFOV)*blend)
  }

  static func coinToss(players: [AthletePose], official: CourtPoint3D, aspect: Float) -> Self {
    let center = CourtPoint3D(4.59,1.02,Float(PracticeEngine.net))
    var frame = Self(eye:center+[-4.0,0.86,0.67],target:center,verticalFOV:43)
    for player in players { frame = frame.including(player,aspect:aspect) }
    for marker in [official,official+[0,1.87,0]*MatchCoinToss.officialScale,
                   official+[-0.48,2.45,0]] {
      frame = frame.including(marker,aspect:aspect,margin:1.18)
    }
    return frame
  }

  static func tossFlight(hand: CourtPoint3D, apex: CourtPoint3D, head: CourtPoint3D, aspect: Float) -> Self {
    let target = (hand+apex)*0.5
    var frame = Self(eye:target+[-1.56,0.31,-0.43],target:target,verticalFOV:38)
    for marker in [hand-[0,0.33,0],apex+[0,0.07,0],head+[0,0.26,0]] {
      frame = frame.including(marker,aspect:aspect,margin:1.13)
    }
    return frame
  }

  static func tossReveal(coin: CourtPoint3D, aspect: Float) -> Self {
    let retreat = max(1,0.48/aspect)
    return Self(eye:coin + CourtPoint3D(-0.10,0.183,0)*retreat,target:coin,verticalFOV:35)
  }

  /// Keep the entire player-side swing inside a narrow portrait frame, even
  /// when the follow-through and the outgoing ball occupy opposite edges.
  func including(_ athlete: AthletePose, aspect: Float) -> Self {
    var fit = self
    for joint: BodyJoint in [.head,.leftElbow,.rightElbow,.leftHand,.grip,.leftShoe,.rightShoe,.strings,.racketEdge] {
      var p = athlete[joint]
      if joint == .head { p.y += 0.15 }
      if joint == .strings { p += simd_normalize(p-athlete[athlete.racketHand])*0.19 }
      fit = fit.including(p,aspect:aspect,margin:1.16)
    }
    return fit
  }

  /// Back up along the same optical axis when a ball would leave the frame.
  /// The lens, heading and player's eyeline stay steady as it travels past.
  func including(_ ball: CourtPoint3D, aspect: Float, margin: Float = 1.06) -> Self {
    let view = simd_normalize(eye-target), right = simd_normalize(simd_cross([0,1,0],view))
    let up = simd_cross(view,right), ray = ball-eye
    let tangent = tan(verticalFOV * .pi/360)
    let span = max(abs(simd_dot(ray,right))/max(0.29,aspect),abs(simd_dot(ray,up)))
    let retreat = max(0,simd_dot(ray,view)+margin*span/tangent)
    return Self(eye:eye+view*retreat,target:target,verticalFOV:verticalFOV)
  }

  func projected(_ position: CourtPoint3D, aspect: Float) -> SIMD2<Float> {
    let back = simd_normalize(eye-target), right = simd_normalize(simd_cross([0,1,0],back))
    let up = simd_cross(back,right), ray = position-eye
    let half = max(0.001,-simd_dot(ray,back))*tan(verticalFOV * .pi/360)
    return [simd_dot(ray,right)/(half*aspect),simd_dot(ray,up)/half]
  }
}

/// A fixed courtside shot composed from the recorded swing, including its
/// backswing and finish. Scrubbing and changing playback speed keep the same lens.
struct ReplayStrokeCamera {
  let cutToCourt: Double
  private let points: [CourtPoint3D]
  private let direction: CourtPoint3D
  private let fitted: Bool
  private let outgoing: [CourtPoint3D]

  init?(_ replay: PointReplay) {
    guard let hit = replay.strikes.last, let impact = replay.frame(at:hit.time) else { return nil }
    cutToCourt = hit.time+(hit.serve ? 0.58 : 0.38)
    let body = hit.hitter == 0 ? impact.near : impact.far
    let hip = (body[.rightHip]+body[.leftHip])*0.5
    let facing: Float = hit.hitter == 0 ? 1 : -1
    let side: Float = abs(hit.point.x-hip.x) < 0.12 ? facing : (hit.point.x >= hip.x ? 1 : -1)
    // At net, stay behind the volleyer's shoulder so the mesh never crosses the face.
    let netSide: Float = abs(hip.z-Float(PracticeEngine.net)) < 2.3 ? 0.44 : -0.77
    // From the tossing-arm side, the raised hitting arm clears the face and
    // the racket drop and landing remain visible in the same shot.
    fitted = replay.playerModels?[hit.hitter].usesFittedReplayPresentation == true
    if body.diveWeight > 0.5, fitted {
      // Look across the dive. Looking along the spine hides the trailing
      // legs behind the torso and the racket in front of the face.
      let line = body[.head]-hip
      var lateral = simd_cross([0,1,0],line)
      if lateral.z*facing > 0 { lateral = -lateral }
      direction = simd_normalize(lateral+[0,0.16,0])
    } else if fitted && !hit.serve && !hit.jumpingSmash && netSide < 0 {
      // Looking along the shaft can hide the ball behind the hand or
      // project the strings through the body. Pick one courtside angle
      // for the entire stroke, keeping the plant and grip in view.
      let grip = body[body.racketHand]
      let stance = body[.rightShoe]-body[.leftShoe]
      func visibility(_ yaw: Float) -> Float {
        let horizontal = CourtPoint3D(facing*cos(yaw),0,side*sin(yaw))
        func span(_ delta: CourtPoint3D, _ goal: Float) -> Float {
          min(1,abs(simd_dot(horizontal,delta))/goal)
        }
        return 2*span(hit.point-hip,0.76)+span(grip-hip,0.40)
          + 1.6*span(hit.point-grip,0.38)+span(stance,0.42)
      }
      let angles: [Float] = [-0.68,-0.36,-0.10,0.24,0.56,0.82]
      let yaw = angles.max { visibility($0) < visibility($1) } ?? 0
      direction = simd_normalize([side*sin(yaw),0.14,-facing*cos(yaw)])
    } else {
      direction = hit.serve ? simd_normalize([-0.92*facing,0.15,-1.0*facing])
                            : simd_normalize([side*0.82,0.09,facing*netSide])
    }
    let first = max(0,Int(floor((hit.time-hit.preparation)/PointReplay.tick)))
    let last = min(replay.frames.count-1,Int(ceil(cutToCourt/PointReplay.tick)))
    var envelope: [CourtPoint3D] = []
    var flight: [CourtPoint3D] = []
    for index in first...last {
      let frame = replay.frames[index]
      let pose = hit.hitter == 0 ? frame.near : frame.far
      for joint in BodyJoint.allCases { envelope.append(pose[joint]) }
      envelope.append(pose[.head]+[0,0.17,0])
      envelope.append(pose[.leftShoe]-[0,0.08,0])
      envelope.append(pose[.rightShoe]-[0,0.08,0])
      let tip = pose[.strings]-pose[pose.racketHand]
      envelope.append(pose[.strings]+tip*0.42)
      if hit.serve && Double(index)*PointReplay.tick <= hit.time { envelope.append(frame.ball) }
      if fitted && Double(index)*PointReplay.tick > hit.time { flight.append(frame.ball) }
    }
    points = envelope
    outgoing = flight
  }

  func frame(aspect: Float) -> PlayerCamera {
    let shot = compose(direction,aspect:aspect)
    // A return heading straight down the lens can hide the player
    // behind a close-up of the ball before the cut to the court.
    func obstructed(_ camera: PlayerCamera) -> Bool {
      Self.obstructed(camera) || outgoing.contains { simd_distance_squared(camera.eye,$0) < 1.5*1.5 }
    }
    guard fitted && obstructed(shot) else { return shot }
    // Keep a single view for the stroke. A wide portrait composition can
    // back through a seated judge or the umpire even on a midcourt pickup.
    for angle: Float in [0.42,-0.42,0.84,-0.84] {
      let view = simd_quatf(angle:angle,axis:[0,1,0]).act(direction)
      let alternate = compose(view,aspect:aspect)
      if !obstructed(alternate) { return alternate }
    }
    return shot
  }

  static func obstructed(_ shot: PlayerCamera) -> Bool {
    let start = SIMD2(shot.eye.x,shot.eye.z)
    let ray = SIMD2(shot.target.x,shot.target.z)-start
    func intersects(_ seat: SIMD2<Float>, radius: Float) -> Bool {
      let t = min(1,max(0,simd_dot(seat-start,ray)/max(0.001,simd_length_squared(ray))))
      return simd_distance(start+t*ray,seat) < radius
    }
    return intersects([11.1,11.8],radius:1.45) || intersects([-4.25,5.485],radius:1.1)
        || intersects([-4.25,18.285],radius:1.1)
  }

  private func compose(_ direction: CourtPoint3D, aspect: Float) -> PlayerCamera {
    let across = simd_normalize(simd_cross([0,1,0],direction))
    let up = simd_cross(direction,across)
    var low = SIMD3<Float>(repeating:.infinity), high = -low
    for point in points {
      let view = SIMD3(simd_dot(point,across),simd_dot(point,up),simd_dot(point,direction))
      low = simd_min(low,view)
      high = simd_max(high,view)
    }
    let mid = (low+high)*0.5
    let target = across*mid.x+up*mid.y+direction*mid.z
    let lens: Float = 33
    let halfHeight = max((high.y-low.y)*0.5,(high.x-low.x)*0.5/max(0.25,aspect))
    let distance = max(3.9,halfHeight*1.16/tan(lens * .pi/360)+(high.z-mid.z))
    return PlayerCamera(eye:target+direction*distance,target:target,verticalFOV:lens)
  }
}

/// Hold both players in frame through their exchange, then lift the camera
/// above the seat backs for a view of the arena.
enum MatchCeremony {
  static func saluteView(winner: Vec, side: Int, aspect: Float) -> PlayerCamera {
    let sign: Float = side == 0 ? 1 : -1
    let focus = winner.world(height:1.39)
    // Shoot across the free shoulder with the applauding gallery behind it.
    // Limit the forward offset so the net never comes between face and lens.
    let depth = min(1.6,max(0,abs(focus.z-Float(PracticeEngine.net))-0.22))
    let eye = focus+CourtPoint3D(-1.75*sign,0.12,-depth*sign)
    var camera = PlayerCamera(eye:eye,target:focus,verticalFOV:42)
    for x: Float in [-0.53,0.53] {
      camera = camera.including(focus+[x,0.69,0],aspect:aspect,margin:1.12)
      camera = camera.including(focus+[x,-0.59,0],aspect:aspect,margin:1.12)
    }
    return camera
  }

  static let exitDuration = MatchHandshake.walkToChair + 3.10
  static let duration = MatchHandshake.Greeting.reply.end + exitDuration
  static func distanceToNet(at seconds: Double) -> Double {
    0.54 + 1.18*(1-StrokeAnimation.ease(seconds/1.05))
  }
  static func camera(seconds: Double, aspect: Float, reduceMotion: Bool,
                     conversationEnd: Double = MatchHandshake.Greeting.reply.end) -> PlayerCamera {
    let center = CourtPoint3D(4.115,0,11.885)
    // Fit both approaching bodies in a portrait frame, then close in on the clasp.
    // The stationary accessibility camera holds the initial two-player composition.
    let separation = Float(distanceToNet(at:reduceMotion ? 0 : seconds))
    let horizontalTangent = max(0.26,aspect)*tan(Float(43)*(.pi/360))
    let openingRadius = max(4.5,(0.90*separation+0.40)/horizontalTangent+0.45*separation+0.28)
    if reduceMotion {
      return PlayerCamera(eye:center+[0.90*openingRadius,2.15,0.435*openingRadius],
                          target:center+[0,1.03,0],verticalFOV:46)
    }
    func ease(_ a: Double,_ b: Double) -> Float { Float(StrokeAnimation.ease((seconds-a)/(b-a))) }
    let duration = conversationEnd + exitDuration
    let release = conversationEnd+1.35
    let rise = ease(release,duration-0.4), expand = ease(release,duration-1.95), orbit = ease(release,duration-0.15)
    // Settle at shoulder height for the exchange so the smile and clasp share the frame.
    let greeting = ease(0.12,1.08)*(1-ease(conversationEnd-1.50,conversationEnd-0.10))
    let target = center+[0,1.04+0.37*greeting-0.68*rise,0]
    let angle = Float(1.12)-(2 * .pi+1.12)*orbit
    let claspRadius = max(2.20,0.80/horizontalTangent+0.32)
    let nearRadius = openingRadius+(claspRadius-openingRadius)*greeting
    let radius = (nearRadius+(23.5-nearRadius)*expand)*(1-0.985*ease(duration-1.8,duration))
    let halfFOV = tan(Float(56) * .pi/360)
    let seatingWidth: Float = 22.0, seatingDepth: Float = 29.6, galleryHeight: Float = 8.5
    let overheadHeight = max(seatingDepth,seatingWidth/max(0.26,aspect))*1.07/halfFOV+galleryHeight
    let height = 0.72-0.52*greeting+rise*(overheadHeight-0.72)
    return PlayerCamera(eye:target+[sin(angle)*radius,height,cos(angle)*radius],
                        target:target,verticalFOV:43+13*expand)
  }
}

/// Two fixed lenses after impact. Fit each to its whole section of recorded
/// flight so a fast crosscourt ball never forces the lens to zoom mid-shot.
struct ReplayFlightCameras {
  let cut, finish: Double
  let flight, landing: PlayerCamera

  init?(_ clip: PointReplay, aspect: Float) {
    guard let hit = clip.strikes.last, !hit.fault else { return nil }
    let plan = PointBroadcast(clip,celebration:nil)
    let end = plan.end
    let bounce = min(clip.lastShotBounceTime ?? end,end)
    let start = hit.time + min(0.085,(bounce-hit.time)*0.22)
    guard bounce-start > 0.10, let target = clip.ball(at:bounce) else { return nil }
    let split = min(bounce-0.12,plan.sourceTime(at:PointBroadcast.shotDuration*0.69))
    // Skip a fleeting middle view on short putaways.
    let last = split-start >= 0.26 ? split : start
    cut = start
    finish = last
    let sign: Float = hit.hitter == 0 ? 1 : -1
    let side: Float = target.x > Float(PracticeEngine.width/2) ? -1 : 1
    func fit(_ focus: CourtPoint3D, offset: CourtPoint3D, from: Double, to: Double) -> PlayerCamera {
      var lens = PlayerCamera(eye:focus+offset,target:focus,verticalFOV:43).wideHighlight
      let first = max(0,Int(floor(from/PointReplay.tick)))
      let final = min(clip.frames.count-1,Int(ceil(to/PointReplay.tick)))
      for i in first...final {
        lens = lens.including(clip.frames[i].ball,aspect:aspect,margin:1.32)
      }
      return lens
    }
    let center = (hit.point+target)*0.5
    let depth = abs(hit.point.z-target.z)*0.5+3
    flight = fit(center,offset:[-side*2.1,depth*0.60,sign*depth],from:start,to:last)
    // Look down the incoming line from the opposite diagonal. Leave enough
    // surface below the ball to read its first bounce against the court lines.
    let focus = target + CourtPoint3D(0,0.51,sign*0.65)
    landing = fit(focus,offset:[side*2.8,1.62,sign*4.6],from:last,to:end)
  }

  func camera(at seconds: Double, stroke: PlayerCamera?) -> PlayerCamera? {
    seconds < cut ? stroke : seconds < finish ? flight : landing
  }
}
