import Foundation
import simd

struct BounceImpression {
  let serial: Int
  let position: Vec
  let direction: Float
  let surface: CourtSurface
  var age: Double

  var lifetime: Double {
    switch surface { case .clay: return 3.8; case .grass: return 0.68; case .hard: return 0.24 }
  }
  var visibility: Float { Float(clamp((lifetime - age) / (lifetime * 0.45), 0, 1)) }
}

struct RallyFrame {
  let near: AthletePose
  let far: AthletePose
  let ball: CourtPoint3D
  var bounce: BounceImpression? = nil
  var ballRotation = simd_quatf(angle:0,axis:[0,1,0])

  func blended(to next: Self, by u: Float) -> Self {
    var mark = u >= 1 ? next.bounce : bounce
    if let old = bounce, let new = next.bounce, old.serial == new.serial {
      mark?.age = old.age + (new.age - old.age) * Double(u)
    }
    return Self(near: near.blended(to: next.near, by: u), far: far.blended(to: next.far, by: u),
      ball: ball + (next.ball - ball) * u, bounce:mark,ballRotation:simd_slerp(ballRotation,next.ballRotation,u))
  }
}

struct RecordedStrike {
  let time: Double
  let hitter: Int
  let point: CourtPoint3D
  let gain: Double
  let power: CourtPower?
  var serve = false
  var jumpingSmash = false
  var preparation: Double { serve || power == .ace ? 1.05 : jumpingSmash ? 0.8 : 0.55 }
  var blocked = false
  var fault = false
  var rallyDriveStance: StrokeStance? = nil
}

// Replay samples are already in court coordinates. Resolve the stroke
// chain from the recorded pose, including after a change of ends.
private extension AthletePose {
  var supportHand: BodyJoint { leftHanded ? .grip : .leftHand }
  var racketShoulder: BodyJoint { leftHanded ? .leftShoulder : .rightShoulder }
  var racketElbow: BodyJoint { leftHanded ? .leftElbow : .rightElbow }
  var supportElbow: BodyJoint { leftHanded ? .rightElbow : .leftElbow }
}

/// Only the active point is retained. All three cameras read the same fixed-step samples.
struct PointReplay {
  static let tick = 1.0 / 120
  static let speed = 0.5
  private(set) var playerModels: [AthleteModel]?
  private(set) var avatarAppearance: MatchAvatarAppearance?
  private(set) var frames: [RallyFrame] = []
  private(set) var strikes: [RecordedStrike] = []
  private(set) var bounceTimes: [Double] = []
  private var recordedBounce: Int?
  /// The final bounce belongs to this strike only if it happens after contact.
  var lastShotBounceTime: Double? {
    guard let hit = strikes.last else { return nil }
    // An on-the-rise return can share its sample with the incoming bounce.
    // The outgoing ball has to travel before its own landing can be recorded.
    return bounceTimes.first { $0 > hit.time + Self.tick*0.25 }
  }
  var contactWindow: ClosedRange<Double>? {
    guard let strike = strikes.last else { return nil }
    let low = max(0,strike.time-0.43), high = min(duration,strike.time+0.36)
    return high-low >= Self.tick ? low...high : nil
  }
  static func loopTime(_ seconds: Double, in range: ClosedRange<Double>) -> Double {
    let length = range.upperBound-range.lowerBound
    guard length >= tick else { return range.lowerBound }
    return range.lowerBound + max(0,seconds-range.lowerBound).truncatingRemainder(dividingBy:length)
  }

  private(set) var decisions: [Int: DecisionSnapshot] = [:]
  private(set) var heights: [Int: ContactReading] = [:]
  private(set) var serviceRetry: PracticeEngine?
  private var cuts: Set<Int> = []
  private var gap = true
  private(set) var ceremonyStart: Double?
  private(set) var handshake: MatchHandshake?
  var duration: Double {
    if let ceremonyStart, let handshake { return ceremonyStart + handshake.duration }
    return Double(max(0, frames.count - 1)) * Self.tick
  }
  var canPlay: Bool { !strikes.isEmpty && frames.count > 1 }
  var opening: Double {
    if let winner = strikes.last, let power = winner.power {
      return max(0, winner.time - (power == .ace ? 1.05 : 0.85))
    }
    return max(0, strikes.dropLast().last.map { $0.time - 0.65 } ?? 0)
  }

  mutating func record(_ frame: RallyFrame, game: PracticeEngine, hit: Bool) {
    guard game.demo == nil else { return }
    if game.phase == .serving, game.scoring.server == 0, let preparation = game.servePreparation,
       !preparation.requested, !preparation.isTossing { serviceRetry = game }
    let active = game.phase == .live || game.servePreparation?.isTossing == true ||
      (game.pointResolution?.elapsed ?? .infinity) <= PointResolution.resultDelay
    guard active else { gap = true; return }
    if gap { cuts.insert(frames.count); gap = false }
    if frames.isEmpty {
      playerModels = [game.athleteModel(0),game.athleteModel(1)]
      avatarAppearance = game.avatarAppearance
    }
    frames.append(frame)
    if let mark = frame.bounce, mark.serial != recordedBounce {
      recordedBounce = mark.serial
      bounceTimes.append(duration)
    }
    if hit, let flight = game.flight {
      if flight.fault == nil {
        let receiver = 1-flight.hitter
        decisions[receiver] = DecisionSnapshot(game: game, frame: frame, receiver: receiver)
      }
      if !flight.serve { heights[flight.hitter] = ContactReading(frame: frame, hitter: flight.hitter, flight: flight) }
      let hitter = flight.hitter == 0 ? frame.near : frame.far
      // A fitted smash can use a short hop under a lob. Measure lift above the
      // toe line so these jumps still receive the full smash replay.
      let jumpLine: Float = hitter.saraSmash ? 0.105+0.14*sin(hitter.heelPitch) : 0.20
      let jumpingSmash = flight.stroke == .overhead && min(hitter[.leftShoe].y,hitter[.rightShoe].y) > jumpLine
      strikes.append(RecordedStrike(time: duration, hitter: flight.hitter, point: frame.ball,
        gain: flight.racketContactGain, power: flight.power, serve: flight.serve, jumpingSmash: jumpingSmash, blocked: flight.contactQuality == .stretched || flight.contactQuality == .diving, fault:flight.fault != nil,
        rallyDriveStance:flight.rallyDriveStance))
    }
  }

  func suffix(from first: Int, through end: Int? = nil) -> Self {
    var clip = Self()
    clip.playerModels = playerModels
    clip.avatarAppearance = avatarAppearance
    clip.decisions = decisions
    clip.heights = heights
    clip.serviceRetry = serviceRetry
    let limit = min(frames.count,end ?? frames.count)
    clip.frames = Array(frames[first..<limit])
    let origin = Double(first) * Self.tick
    clip.bounceTimes = bounceTimes.filter { $0 >= origin && $0 < Double(limit)*Self.tick }.map { $0 - origin }
    clip.strikes = strikes.filter { $0.time >= origin - 0.000001 && $0.time < Double(limit)*Self.tick - 0.000001 }.map {
      RecordedStrike(time: max(0,$0.time-origin), hitter: $0.hitter, point: $0.point, gain: $0.gain, power: $0.power, serve: $0.serve, jumpingSmash: $0.jumpingSmash, blocked: $0.blocked, fault:$0.fault,
        rallyDriveStance:$0.rallyDriveStance)
    }
    clip.cuts = Set(cuts.filter { $0 >= first && $0 < limit }.map { $0 - first })
    return clip
  }

  /// A forced error features the winner's preceding legal shot. On a double
  /// fault there is no such stroke, so preserve the actual point-ending serve.
  func winningShot(for winner: Int) -> Self {
    guard let index = winningStrike(for:winner) else { return self }
    return strokeClip(at:index)
  }

  /// A saved match or reconnect can arrive after contact, without the original
  /// camera frames. Rebuild the last flight from its saved strike and trajectory.
  static func restoredFlight(from game: PracticeEngine) -> Self {
    guard var flight = game.flight else { return Self() }
    var sample = game
    sample.phase = .live
    sample.pointResolution = nil
    sample.servePreparation = nil
    sample.players[flight.hitter].pos = flight.from
    let bounce = flight.time(at:0.8)
    let end = min(flight.time(at:1), max(bounce+0.13, flight.elapsed))
    let samples = Int(ceil(end / tick))
    let start = game.time - flight.elapsed
    flight.elapsed = 0
    sample.flight = flight
    var performance = CourtPerformance(game:sample)
    sample.contactSerial += 1
    for i in 0...max(1,samples) {
      let elapsed = Double(i)*tick
      if elapsed >= bounce && elapsed-tick < bounce { sample.bounceSerial += 1 }
      sample.time = start+elapsed
      sample.flight?.elapsed = elapsed
      sample.ball = sample.worldBall.courtPosition
      performance.update(game:sample,dt:tick)
    }
    return performance.replay
  }

  /// An earlier jumping smash can be replayed as well as the point-winning stroke.
  func additionalSmash(for winner: Int) -> Self? {
    let since = Double(cuts.max() ?? 0)*Self.tick
    guard let index = strikes.lastIndex(where: { $0.time >= since && $0.jumpingSmash }) else { return nil }
    return index == winningStrike(for:winner) ? nil : strokeClip(at:index)
  }

  private func winningStrike(for winner: Int) -> Int? {
    let since = Double(cuts.max() ?? 0)*Self.tick
    return strikes.lastIndex { $0.time >= since && $0.hitter == winner && !$0.fault } ?? strikes.indices.last
  }

  private func strokeClip(at index: Int) -> Self {
    let since = Double(cuts.max() ?? 0)*Self.tick
    let last = strikes.count-1
    let hit = strikes[index]
    let prior = index > 0 ? strikes[index-1].time+Self.tick : 0
    let first = Int(ceil(max(since,prior,hit.time-hit.preparation)/Self.tick))
    let end = index < last ? Int((strikes[index+1].time/Self.tick).rounded()) : frames.count
    return suffix(from:min(first,end-1),through:end)
  }

  mutating func discard() { self = Self() }

  private func samples(at seconds: Double) -> (Int,Int,Float)? {
    guard !frames.isEmpty else { return nil }
    let index = clamp(seconds, 0, duration) / Self.tick
    let left = min(Int(index), frames.count - 1)
    let right = min(left + 1, frames.count - 1)
    let fraction = Float(index - Double(left))
    if left == right || fraction <= 0.00001 || cuts.contains(right) { return (left,left,0) }
    return (left,right,fraction)
  }

  func frame(at seconds: Double) -> RallyFrame? {
    if let start = ceremonyStart, seconds >= start, let handshake { return handshake.frame(at: seconds - start) }
    guard let (left,right,t) = samples(at:seconds) else { return nil }
    let start = playbackFrame(left)
    return left == right ? start : start.blended(to:playbackFrame(right),by:t)
  }

  // Use symmetric pairs to keep a steady run on time. Clamp the window
  // at a change of scene, including the cut between service attempts.
  private func smoothedPose(at anchor: Int, for key: KeyPath<RallyFrame,AthletePose>) -> AthletePose? {
    var low = anchor, high = anchor
    var pose = frames[anchor][keyPath:key]
    let palm = pose.racketHand, support = pose.supportHand
    guard pose.walkWeight == 0 else { return nil }
    var total: Float = 4
    for offset in 1...3 {
      if low > 0, !cuts.contains(low) { low -= 1 }
      if high+1 < frames.count, !cuts.contains(high+1) { high += 1 }
      if low == high { return nil }
      let a = frames[low][keyPath:key], b = frames[high][keyPath:key]
      guard max(a.walkWeight,b.walkWeight) == 0 else { return nil }
      let weight = Float(4-offset)*2
      total += weight
      pose = pose.blended(to:a.blended(to:b,by:0.5),by:weight/total)
    }
    if playerModels?[key == \RallyFrame.near ? 0 : 1].isWoman == true,
       pose.serviceArmWeight == 0, pose.floorBrace == 0, pose.relaxedFreeArm == 0,
       continuous(anchor-8,anchor+8,for:key) {
      // Carry the free palm through a reversal on the recording clock.
      // Smooth the swing endpoints here too, so the contact curve joins
      // the same path regardless of the display cadence or seek order.
      var grip = CourtPoint3D.zero
      var hand = CourtPoint3D.zero
      var supportWeight: Float = 0
      for delta in -8...8 {
        let sample = frames[anchor+delta][keyPath:key]
        let weight = Float(9-abs(delta))/81
        hand += sample[support]*weight
        if abs(delta) <= 4 {
          // One extra [1,2,1] pass on the four-tick triangular filter.
          let weights: [Float] = [14,12,8,4,1]
          grip += sample[palm]*(weights[abs(delta)]/64)
        }
        supportWeight += sample.supportGrip*weight
      }
      let free = max(0,1-supportWeight*1.5)
      pose[support] += (hand-pose[support])*(free*free*(3-2*free))
      // Damp preparation only. Move the racket as one unit and use the
      // same filtered endpoints for the strike curve on either side.
      if pose.saraVolley || pose.saraSmash {
        let shift = grip-pose[palm]
        pose[palm] += shift
        pose[.strings] += shift
        pose[.racketEdge] += shift
        pose[support] += shift*pose.supportGrip
      }
    }
    // On a low pickup the shaft can briefly align with the intended
    // face normal. The edge then turns half a revolution in two samples.
    // Carry the racket through that turn as a unit around the moving grip.
    if pose.saraVolley, anchor >= 13, anchor+13 < frames.count {
      let range = (anchor-6)...(anchor+6)
      for i in range {
        let a = frames[i-1][keyPath:key], b = frames[i+1][keyPath:key]
        guard a.saraVolley && b.saraVolley,
              simd_dot(a[.racketEdge]-a[.strings],b[.racketEdge]-b[.strings]) < -0.008,
              continuous(i-7,i+7,for:key), continuous(anchor-3,anchor+3,for:key) else { continue }
        let start = frames[i-7][keyPath:key], end = frames[i+7][keyPath:key]
        let t = Float(anchor-i+7)/14
        let blend = min(1,Float(7-abs(anchor-i))/5)
        let envelope = blend*blend*(3-2*blend)
        let guide = simd_slerp(start.racketOrientation(at:start[palm]),end.racketOrientation(at:end[palm]),t)
        // The face turns about the shaft. Averaging the full turns
        // alone would make the tip loop back around the wrist.
        var shaft = CourtPoint3D.zero
        for offset in -3...3 {
          let sample = frames[anchor+offset][keyPath:key]
          shaft += (sample[.strings]-sample[palm])*Float(4-abs(offset))
        }
        guard simd_length_squared(shaft) > 0.01 else { break }
        let tilt = simd_quatf(from:guide.act([0,1,0]),to:simd_normalize(shaft))
        let turn = simd_slerp(pose.racketOrientation(at:pose[palm]),tilt*guide,envelope)
        pose[.strings] = pose[palm]+turn.act([0,0.49,0])
        pose[.racketEdge] = pose[.strings]+turn.act([0.132,0,0])
        break
      }
    }
    return pose
  }

  private func continuous(_ a: Int, _ b: Int, for key: KeyPath<RallyFrame,AthletePose>) -> Bool {
    guard frames.indices.contains(a), frames.indices.contains(b) else { return false }
    let range = min(a,b)...max(a,b)
    return !cuts.contains { $0 > range.lowerBound && $0 <= range.upperBound }
      && range.allSatisfy {
        let pose = frames[$0][keyPath:key]
        return pose.walkWeight == 0 && pose.diveWeight == 0
      }
  }

  private static let driveTicks = 13

  // Interpolate out from the recorded hit in either direction. A shared
  // velocity through contact avoids a pause at the top of the swing.
  private func swingPose(at index: Int, impact: Int, anchor: Int,
                         for key: KeyPath<RallyFrame,AthletePose>, guideDrive: Bool = false) -> AthletePose? {
    guard continuous(impact,anchor,for:key), let endpoint = smoothedPose(at:anchor,for:key) else { return nil }
    let center = frames[index][keyPath:key]
    let contact = frames[impact][keyPath:key]
    let palm = contact.racketHand
    let swingTicks = abs(anchor-impact)
    let t = Float(abs(index-impact))/Float(swingTicks)
    var pose = contact.blended(to:endpoint,by:t)
    let opposite = 2*impact-anchor
    guard continuous(impact,opposite,for:key), let other = smoothedPose(at:opposite,for:key) else { return pose }

    // Cubic Hermite correction to the straight chord. Estimate the outer
    // tangent from four ticks around the join to the recorded footwork.
    let direction = anchor < impact ? -1 : 1
    let inner = anchor-2*direction, outer = anchor+2*direction
    let canMeasure = continuous(inner,outer,for:key)
    var before = canMeasure ? frames[inner][keyPath:key] : contact
    var after = canMeasure ? frames[outer][keyPath:key] : endpoint
    if canMeasure && (contact.saraVolley || contact.saraSmash) {
      // The strike curve joins a filtered running pose. Use the same
      // path on both sides of the join to avoid a kick at the wrist.
      before = smoothedPose(at:inner,for:key) ?? before
      after = smoothedPose(at:outer,for:key) ?? after
    }
    let scale: Float = canMeasure ? Float(swingTicks)/4 : 1
    // Read the racket basis before moving its palm.
    func orientation(_ p: AthletePose) -> simd_quatf { p.racketOrientation(at:p[p.racketHand]) }
    var rotation = orientation(pose)
    // On a drive the hand and racket accelerate through the ball.
    // Leave blocks, serves and last-second lunges on their own timing.
    let drive: Float = swingTicks == Self.driveTicks ? 0.5 : 0
    let ease = -0.5*t*(1-t)*(1-t)
    let exit = t*t*(t-1)
    for joint in BodyJoint.allCases where joint != .strings && joint != .racketEdge {
      let chord = endpoint[joint]-contact[joint]
      let tangent = (after[joint]-before[joint])*scale
      let reverse = other[joint]-contact[joint]
      let speed = joint == palm ? drive : joint == contact.supportHand ? drive*contact.supportGrip : 0
      pose[joint] += (chord+reverse-(chord-reverse)*speed)*ease+(tangent-chord)*exit
    }
    // Interpolating opposite shoulder lines as positions can collapse
    // the chest and reverse its orientation in one tick. Turn about the
    // vertical axis in court-facing coordinates and keep the measured width.
    let sign: Float = key == \RallyFrame.near ? 1 : -1
    for (left,right) in [(BodyJoint.leftHip,BodyJoint.rightHip),(.leftShoulder,.rightShoulder)] {
      func yaw(_ p: AthletePose) -> Float {
        let axis = (p[right]-p[left])*sign
        return atan2(axis.z,axis.x)
      }
      let start = yaw(contact), chord = yaw(endpoint)-start
      let tangent = (yaw(after)-yaw(before))*scale
      let angle = start+chord*t+(chord+yaw(other)-start)*ease+(tangent-chord)*exit
      let width = simd_distance(center[left],center[right])
      let tilt = min(width,max(-width,pose[right].y-pose[left].y))
      let radius = sign*sqrt(max(0,width*width-tilt*tilt))
      let half = CourtPoint3D(radius*cos(angle),tilt,radius*sin(angle))*0.5
      let mid = (pose[right]+pose[left])*0.5
      pose[left] = mid-half
      pose[right] = mid+half
    }
    let woman = playerModels?[key == \RallyFrame.near ? 0 : 1].isWoman == true
    if woman, direction > 0, contact.saraGroundstroke, let support = contact.plantedFoot {
      // A trailing shoe already rolling forward should rise with the
      // recorded stride instead of waiting for the racket to recover.
      let free: BodyJoint = support == 0 ? .rightShoe : .leftShoe
      let lift = min(1,max(0,(contact.footRoll[1-support]-0.16)/0.10))
      if lift > 0, !(impact...anchor).contains(where: { frames[$0][keyPath:key].plantedFoot == 1-support }) {
        let rise = max(0,center[free].y-pose[free].y)
        pose[free].y += rise*lift*(1-t*t*(3-2*t))
      }
    }
    if woman, direction < 0, contact.wideServePickup, let gait = smoothedPose(at:index,for:key) {
      // A wide return has already taken its last running step on the
      // live clock. The long racket chord would otherwise drag both
      // soles along the court between takeoff and the planted lunge.
      let u = min(1,Float(impact-index)/4)
      for joint: BodyJoint in [.leftShoe,.rightShoe] {
        pose[joint] = center[joint]+(gait[joint]-center[joint])*(u*u*(3-2*u))
      }
    } else if woman, direction < 0, swingTicks > Self.driveTicks,
       !contact.saraVolley, !contact.saraSmash, contact.serviceArmWeight == 0 {
      // A long reach can carry both shoes with the racket curve even
      // though a low foot stops and steps again in the recorded gait.
      // Keep that weight transfer and ease back into the exact strike.
      let shoe: BodyJoint = contact[.leftShoe].y < contact[.rightShoe].y ? .leftShoe : .rightShoe
      let start = frames[anchor+2][keyPath:key][shoe]
      let held = frames[anchor+9][keyPath:key][shoe]
      let travel = abs(contact[shoe].x-start.x)
      let stride = min(1,max(0,(travel-0.44)/0.24))
      let load = min(1,max(0,(0.065-simd_distance(start,held))/0.05))
      if stride*load > 0, !(anchor...impact).contains(where: { frames[$0][keyPath:key].plantedFoot != nil }),
         let gait = smoothedPose(at:index,for:key) {
        let u = min(1,Float(impact-index)/8)
        let weight = stride*load*u*u*(3-2*u)
        for joint: BodyJoint in [.leftShoe,.rightShoe] {
          pose[joint] += (gait[joint]-pose[joint])*weight
        }
      }
    }
    if contact.saraVolley || contact.saraSmash {
      // A reversal can bring the feet together between two clear
      // stances. Lift only a travelling shoe, never a recorded plant.
      func lift(_ foot: Int, by need: Float) {
        let interval = min(anchor,impact)...max(anchor,impact)
        guard !interval.contains(where: { frames[$0][keyPath:key].plantedFoot == foot }) else { return }
        let arc = 4*t*(1-t)
        let shoe: BodyJoint = foot == 0 ? .leftShoe : .rightShoe
        pose[shoe].y += 0.155*arc*arc*need*need*(3-2*need)
      }
      func gap(_ p: AthletePose) -> CourtPoint3D { p[.rightShoe]-p[.leftShoe] }
      if contact.saraVolley && swingTicks > Self.driveTicks && direction < 0 {
        // During a long emergency stride the faster shoe must lead
        // across the court before the other knee begins to rise.
        let start = gap(endpoint), finish = gap(contact)
        let travel = SIMD2(finish.x-start.x,finish.z-start.z)
        let from = SIMD2(start.x,start.z)
        let closest = -simd_dot(from,travel)/max(0.0001,simd_length_squared(travel))
        let distance = simd_length(from+travel*closest)
        if closest > 0, closest < 1, distance < 0.23, simd_length(travel) > 0.48 {
          let l = simd_distance(endpoint[.leftShoe],contact[.leftShoe])
          let r = simd_distance(endpoint[.rightShoe],contact[.rightShoe])
          lift(l > r ? 0 : 1,by:min(1,(0.23-distance)/0.13))
        }
      } else {
        // Use one decision for the whole cubic so the lifted foot
        // cannot switch sides partway through a quick split step.
        let start = gap(contact), chord = gap(endpoint)-start
        if simd_length(chord) > 0.30 {
          let change = (gap(after)-gap(before))*scale-chord
          let load = chord+gap(other)-start
          var nearest = start
          for i in 1..<10 {
            let u = Float(i)/10
            let sample = start+chord*u-load*(0.5*u*(1-u)*(1-u))+change*(u*u*(u-1))
            if simd_length_squared(sample) < simd_length_squared(nearest) { nearest = sample }
          }
          let distance = simd_length(nearest)
          if nearest != start, distance < 0.205 {
            lift(nearest.y < 0 ? 0 : 1,by:min(1,(0.205-distance)/0.15))
          }
        }
      }
    }
    // The same tangent correction in rotation space keeps the hoop
    // and shaft rigid even when the racket drops behind the server.
    let origin = orientation(contact)
    func rotationVector(_ end: AthletePose, from start: simd_quatf) -> CourtPoint3D {
      var delta = orientation(end)*start.inverse
      if delta.real < 0 { delta = simd_quatf(vector:-delta.vector) }
      return delta.angle > 0.00001 ? delta.axis*delta.angle : .zero
    }
    let arc = rotationVector(endpoint,from:origin)
    let spin = rotationVector(after,from:orientation(before))*scale
    let reverse = rotationVector(other,from:origin)
    let turn = (arc+reverse-(arc-reverse)*drive)*ease+(spin-arc)*exit
    let angle = simd_length(turn)
    if angle > 0.00001 { rotation = simd_quatf(angle:angle,axis:turn/angle)*rotation }
    if contact.saraSmash {
      // Transport the shaft separately from the rotation of the strings.
      // On a smash the string plane turns almost 180 degrees. Using that
      // twist to steer the shaft can take it through the player's head.
      let dt = Float(swingTicks)*Float(Self.tick)*Float(direction)
      let shaft = origin.act([0,1,0])
      let lift = max(-0.44,min(0.5,sign*shaft.z))
      let lateral = contact.leftHanded ? -sign : sign
      let through = CourtPoint3D(-sign*25,0,lateral*2)
      let shape = t*(1-t)*(1-t)
      let palmTravel = CourtPoint3D(-0.45*lateral,-1.4-10*lift,-4.6*sign)*dt
      let swing = (endpoint[palm]-other[palm])*((1+drive)*0.5)
      let shift = (palmTravel-swing)*shape
      pose[palm] += shift
      pose[contact.racketElbow] += shift*0.5
      let up = CourtPoint3D(0,1,0)
      let start = origin.act(up), end = orientation(endpoint).act(up)
      let bend = simd_quatf(from:start,to:end)
      let chord = bend.angle > 0.00001 ? bend.axis*bend.angle : .zero
      let tangent = spin-end*simd_dot(spin,end)
      let target = chord*(t*t*(3-2*t))+through*(dt*shape)+tangent*exit
      let sweep = simd_length(target)
      let blade = sweep > 0.00001 ? simd_quatf(angle:sweep,axis:target/sweep).act(start) : start
      rotation = simd_quatf(from:rotation.act(up),to:blade)*rotation
    }
    // A crowded two-handed return has no room for the full backswing.
    let crowded = contact.supportGrip > 0.5 && simd_distance(contact[palm],contact[contact.racketShoulder]) < 0.45
    if contact.saraVolley || contact.saraGroundstroke || guideDrive {
      // A wide return can be reached while the whole body is still
      // retreating. Take the hand back earlier and punch through the
      // ball. This changes only the shared tangent, leaving both the
      // recorded strike and the two outside joins untouched.
      let duration = Float(swingTicks)*Float(Self.tick)
      let forward = -sign*Float(direction)
      var speed = forward*(endpoint[.strings].z-other[.strings].z)*(1+drive)/(2*duration)
      var target: Float = contact.saraVolley ? 1.85 : 2.8
      if guideDrive || (contact.saraGroundstroke && !contact.saraForehand && !crowded && swingTicks == Self.driveTicks) {
        // On a running drive the hoop can turn back toward
        // the baseline even as the hands drive forward. Measure the
        // tangent of the rotating shaft at contact, keeping the existing
        // hand path on returns already travelling through the ball.
        let shaft = origin.act([0,0.49,0])
        let tangent = endpoint[palm]-other[palm]+simd_cross(arc-reverse,shaft)
        speed = forward*tangent.z*(1+drive)/(2*duration)
        target = 1.35
      }
      let correction = min(8,max(0,target-speed))*duration*t*(1-t)*(1-t)*forward
      pose[palm].z += correction
      pose[contact.racketElbow].z += 0.5*correction
      if contact.supportGrip > 0.5 {
        pose[contact.supportHand].z += correction
        pose[contact.supportElbow].z += 0.5*correction
      }
    }
    // A curved path can bow beyond a straight arm. Carry the
    // racket with the fitted palm, never extend a forearm to catch up.
    for (shoulder,palm) in [(BodyJoint.rightShoulder,BodyJoint.grip),(.leftShoulder,.leftHand)] {
      let ray = pose[palm]-pose[shoulder]
      let span = simd_length(ray)
      if span > 0.66 { pose[palm] = pose[shoulder]+ray*(0.66/span) }
    }
    pose[.strings] = pose[pose.racketHand]+rotation.act([0,0.49,0])
    pose[.racketEdge] = pose[.strings]+rotation.act([0.132,0,0])
    // A long approach needs extra lead time. Return to the recorded
    // finish promptly so the arm can wrap around the turning shoulders.
    if anchor > impact, swingTicks > Self.driveTicks, let recovery = smoothedPose(at:index,for:key) {
      let u = min(1,t*2)
      pose = pose.blended(to:recovery,by:u*u*(3-2*u))
    }
    return pose
  }

  // On a soft pickup the hoop can start opening before the hand has
  // finished travelling forward. Measure the incoming path after arm
  // reach has been limited. A small turn about the handle keeps the
  // grip fixed, even when a stretched arm has no more room to extend.
  private func carryThroughContact(_ pose: inout AthletePose, at index: Int, impact: Int,
                                   anchor: Int, for key: KeyPath<RallyFrame,AthletePose>) {
    let strike = frames[impact][keyPath:key]
    let palm = strike.racketHand, support = strike.supportHand, socket = strike.racketShoulder
    let crowded = strike.saraGroundstroke && strike.supportGrip > 0.5
      && simd_distance(strike[palm],strike[socket]) < 0.45
    let ticks = abs(anchor-impact)
    let window = min(ticks,Self.driveTicks)
    guard (strike.saraTouch || crowded), abs(index-impact) < window,
          let incoming = swingPose(at:impact-1,impact:impact,anchor:impact-ticks,for:key) else { return }
    let sign: Float = key == \RallyFrame.near ? 1 : -1
    let step = Float(Self.tick)
    let halfway = incoming.blended(to:strike,by:0.5)
    let speed = sign*(halfway[.strings].z-strike[.strings].z)*2/step
    let minimum: Float = crowded ? 1.15 : 0.55
    guard speed < minimum else { return }
    let forward = CourtPoint3D(0,0,-sign)
    let shaft = strike[.strings]-strike[palm]
    let axis = simd_cross(shaft,forward)
    let leverage = simd_length(axis)

    // Fade the same angular velocity into both sides of impact. Match
    // the original position and slope at the outer joins of the swing.
    let dt = Float(index-impact)*step
    let u = 1-abs(Float(index-impact))/Float(window)
    let shape = dt*u*u
    let gain = (minimum-speed)*1.18
    // A nearly end-on racket has very little turning leverage. Use
    // the available elbow bend before adding a small wrist rotation.
    let room = max(0,0.66-simd_distance(strike[palm],strike[socket]))
    let push = min(0.65*gain,room*20)
    let turnRate = min(10,(gain-push)/max(0.12,leverage))
    // A reaching pickup behind the hip may already use all the wrist
    // turn. Sweep the extended arm about the shoulder for the balance.
    let residual = gain-push-turnRate*leverage
    let sweep = simd_cross(strike[palm]-strike[socket],forward)
    let radius = simd_length(sweep)
    if residual > 0, radius > 0.01 {
      let angle = min(11,residual/radius)*shape
      let rotation = simd_quatf(angle:angle,axis:sweep/radius)
      let ray = pose[palm]-pose[socket]
      let shift = rotation.act(ray)-ray
      for joint in [palm,.strings,.racketEdge] { pose[joint] += shift }
      pose[support] += shift*pose.supportGrip
    }
    if push > 0 {
      let shift = forward*(push*shape)
      let shoulder = pose[socket]
      let ray = pose[palm]+shift-shoulder
      let delta = shoulder+ray*min(1,0.66/max(0.001,simd_length(ray)))-pose[palm]
      for joint in [palm,.strings,.racketEdge] { pose[joint] += delta }
      pose[support] += delta*pose.supportGrip
    }
    guard leverage > 0.0001 else { return }
    let turn = simd_quatf(angle:turnRate*shape,axis:axis/leverage)
    let grip = pose[palm]
    for joint in [BodyJoint.strings,.racketEdge] {
      pose[joint] = grip+turn.act(pose[joint]-grip)
    }
  }

  // The net player can run through the old contact point while the
  // racket is being recovered. Keep a volley out in front of the face.
  // When a high block becomes a smash, raise the hand around the temple.
  private static let netRelease: Float = 0.44

  private func guideNetRacket(_ pose: inout AthletePose, smash: Bool, time: Float, sign: Float, impact: Int, key: KeyPath<RallyFrame,AthletePose>) {
    func ramp(_ t: Float, _ a: Float, _ b: Float) -> Float {
      let x = min(1,max(0,(t-a)/(b-a)))
      return x*x*(3-2*x)
    }
    guard pose.diveWeight == 0 else { return }
    let palm = pose.racketHand, support = pose.supportHand, socket = pose.racketShoulder
    let lateral = pose.leftHanded ? -sign : sign
    let hand = pose[palm]
    let lead = time < 0
    let phase = abs(time)
    guard phase < Self.netRelease else { return }
    let stroke = frames[impact][keyPath:key]
    // An overhead taken across the body can bring the hand back toward
    // the nose on the way down. Let it continue out over the court before
    // folding the elbow. The contact point and shaft angle stay fixed.
    let follow = smash && !lead
    if follow && (phase >= 0.25 || lateral*(stroke[.strings].x-stroke[.head].x) >= 0.16) { return }
    var amount: Float = 0
    let latePickup = lead && !smash && stroke[.strings].y < 0.58
      && continuous(impact-22,impact,for:key)
      && !frames[impact-22][keyPath:key].saraVolley
    let sideStep = (smash || latePickup) && lead
    let first = follow ? 5 : sideStep ? 6 : 10
    let last = follow ? 19 : sideStep ? 30 : 36
    var previous = impact
    for offset in stride(from:first,through:last,by:2) {
      let sample = impact+(lead ? -offset : offset)
      guard continuous(previous,sample,for:key) else { break }
      previous = sample
      let frame = frames[sample][keyPath:key]
      let handle = frame[palm]-frame[.head]
      let shaft = frame[.strings]-frame[palm]
      let along = min(1,max(0,-simd_dot(handle,shaft)/max(0.001,simd_length_squared(shaft))))
      let nearest = handle+shaft*along
      let gap = simd_length(nearest)
      let risk = follow ? 1-ramp(gap,0.14,0.235) : 1-ramp(gap,0.17,0.36)
      let margin = sideStep ? 0.30-lateral*nearest.x : (follow ? 0.245 : 0.32)+sign*nearest.z
      amount = max(amount,min(0.40,max(0,margin))*risk)
    }
    if latePickup {
      // The emergency interpolation may sweep across the face even if
      // both recorded ends are clear. Carry a late takeback around the
      // hitting shoulder when it began behind the head.
      let start = frames[impact-22][keyPath:key]
      let behind = sign*(start[palm].z-start[.head].z)
      amount = max(amount,0.24*ramp(behind,0.02,0.21))
    }
    if sideStep && smash {
      let late = continuous(impact-16,impact,for:key) && !frames[impact-16][keyPath:key].saraSmash
      let crowded = 1-ramp(lateral*(stroke[.strings].x-stroke[.head].x),0.10,0.39)
      amount = max(amount,0.23*crowded*(late ? 1 : 0.42))
    }
    // For a high backhand already behind the head, a straight lift
    // crosses the face between two otherwise safe recorded samples.
    // Go around the outside of the temple before reaching back.
    var around: Float = 0
    if lead && !smash {
      let relative = stroke[palm]-stroke[.head]
      let high = ramp(relative.y,-0.24,-0.04)
      let back = ramp(sign*relative.z,0.025,0.16)
      around = high*back*ramp(-lateral*relative.x,0.08,0.23)
    }
    guard amount > 0 || around > 0 else { return }
    let weight = follow ? ramp(phase,0,0.09)*(1-ramp(phase,0.115,0.25))
      : sideStep ? ramp(phase,0,0.089)*(1-ramp(phase,0.205,0.365))
      : ramp(phase,0,0.135)*(1-ramp(phase,0.265,Self.netRelease))
    var shift = (sideStep ? CourtPoint3D(lateral,0,0) : CourtPoint3D(0,0,-sign))*(weight*amount)
    if around > 0 {
      shift.x -= lateral*0.35*around*ramp(phase,0,0.145)*(1-ramp(phase,0.17,0.34))
      shift.z -= sign*0.22*around*ramp(phase,0.087,0.19)*(1-ramp(phase,0.22,0.35))
    }
    let shoulder = pose[socket]
    let ray = hand+shift-shoulder
    let length = simd_length(ray)
    let limit = max(0.61,simd_distance(hand,shoulder))
    let ease = max(0,1-abs(length-limit)/0.056)
    let room = min(1,simd_length(shift)/0.065)
    let reach = min(length,limit)-0.014*ease*ease*room*room*(3-2*room)
    var delta = shoulder+ray*(reach/max(0.001,length))-hand
    if lead && !smash && !sideStep && phase < 0.12 {
      // On a high block, pushing the shaft clear of the face can spend
      // the whole forward stroke before impact. Keep a short punch in
      // reserve where the hoop already has room to pass the cheek.
      let shaft = pose[.strings]-hand
      let headToGrip = hand+delta-pose[.head]
      let along = min(1,max(0,-simd_dot(headToGrip,shaft)/max(0.001,simd_length_squared(shaft))))
      let gap = simd_length(headToGrip+shaft*along)
      let available = min(0.035,max(0,gap-0.18))
      let travel = (pose[.strings].z+delta.z-stroke[.strings].z)*sign
      let reserve = max(0,0.90*phase-travel)
      let envelope = ramp(phase,0,0.04)*(1-ramp(phase,0.065,0.12))
      delta.z += sign*min(available,reserve)*envelope
    }
    pose[palm] += delta
    pose[stroke.racketElbow] += delta*0.5
    pose[.strings] += delta
    pose[.racketEdge] += delta
    if stroke.supportGrip > 0.5 { pose[support] += delta }
  }

  // A running volley can land between two gait plants. In that case
  // let the lower shoe accept the load at its recorded contact position,
  // then roll it off the court as the next stride catches up.
  private func settleVolley(_ pose: inout AthletePose, impact: Int, time: Float, key: KeyPath<RallyFrame,AthletePose>) {
    let contact = frames[impact][keyPath:key]
    let phase = abs(time)
    guard phase < 0.147, contact.plantedFoot == nil, pose.diveWeight == 0 else { return }
    let foot = contact[.leftShoe].y <= contact[.rightShoe].y ? 0 : 1
    let shoe: BodyJoint = foot == 0 ? .leftShoe : .rightShoe
    let floor = 0.06+0.14*sin(contact.heelPitch)
    guard contact[shoe].y < floor+0.016 else { return }
    // If the far heel is already rolling off, the landing foot must
    // descend ahead of the swing curve. Retain the exact impact pose.
    if time < 0 {
      let t = min(1,phase/0.147)
      let early = min(1,max(0,(contact.footRoll[1-foot]-0.45)/0.12))
      let u = max(0,t-(1-t)*early)
      let landing = u*u*u*(4-3*u)
      let roll = min(1,max(0,(contact.footRoll[1-foot]-0.25)/0.18))
      let level = 0.06+0.14*sin(pose.heelPitch)
      let height = max(0,pose[shoe].y-level)
      pose[shoe].y -= height*height/(height+0.011)*roll*(1-landing)
    }
    if time > 0 {
      // Keep the crossing shoe high while the other toe finishes its
      // push. Release them together as the recovery step clears.
      let gap = simd_distance(contact[.leftShoe],contact[.rightShoe])
      let close = min(1,max(0,(0.60-gap)/0.15))
      let roll = close*min(1,max(0,(contact.footRoll[1-foot]-0.50)/0.08))
      let u = phase/0.147
      let arc = 4*u*(1-u)
      let level = 0.06+0.14*sin(pose.heelPitch)
      pose[shoe].y -= max(0,pose[shoe].y-level)*roll*arc*arc*0.78
      let free: BodyJoint = foot == 0 ? .rightShoe : .leftShoe
      pose[free].y += 0.036*roll*arc*arc
    }
    // Use one weight for the whole landing. Changing the lock on
    // every sample makes the toe skid when a knee nears full extension.
    let hip: BodyJoint = foot == 0 ? .leftHip : .rightHip
    let other: BodyJoint = foot == 0 ? .rightShoe : .leftShoe
    let window = (impact-26)...(impact+26)
    guard continuous(window.lowerBound,window.upperBound,for:key) else { return }
    // During a running volley the shoe rolling over its toe can still
    // be the lowest shoe at impact. Follow the recorded stride to find
    // which foot takes the load, independent of the racket's swing.
    if time > 0 {
      let mid = frames[impact+6][keyPath:key]
      let next = frames[impact+12][keyPath:key]
      let left = simd_distance(next[.leftShoe],contact[.leftShoe])
      let right = simd_distance(next[.rightShoe],contact[.rightShoe])
      let moving = left > right ? 0 : 1
      let swing: BodyJoint = moving == 0 ? .leftShoe : .rightShoe
      let stance: BodyJoint = moving == 0 ? .rightShoe : .leftShoe
      let stride = min(1,max(0,(abs(left-right)-0.18)/0.20))
      let roll = min(1,max(0,(contact.footRoll[moving]-0.19)/0.06))
      let load = min(1,max(0,(floor+0.055-contact[stance].y)/0.020))
      // Let the crossover solver handle steps where one shoe passes
      // over the other instead of landing alongside it.
      let room = min(1,max(0,(simd_distance(mid[swing],mid[stance])-0.20)/0.12))
      let amount = stride*roll*load*room
      if amount > 0 && !window.contains(where: { frames[$0][keyPath:key].plantedFoot != nil }) {
        let level = 0.06+0.14*sin(pose.heelPitch)
        let t = min(1,time/0.025)
        let u = min(1,max(0,(time-0.016)/0.092))
        let end = min(1,max(0,(time-0.075)/0.072))
        let weight = amount*(1-end*end*(3-2*end))
        pose[stance].y -= max(0,pose[stance].y-level)*weight*t*t*(3-2*t)
        let rise = 0.14*sin(contact.footRoll[moving])
        let arc = 4*u*(1-u)
        pose[swing].y += weight*rise*arc*arc*(1-u)
      }
    }
    let anchor = contact.ankleTarget(foot)
    var weight: Float = 0.97
    for i in window {
      let frame = frames[i][keyPath:key]
      if frame.plantedFoot == foot { return }
      if abs(i-impact) > 12 { continue }
      let span = simd_distance(anchor,frame[hip])
      let gap = simd_distance(contact[shoe],frame[other])
      weight = min(weight,(1.01-span)/0.15,(gap-0.135)/0.095)
    }
    guard weight > 0 else { return }
    let u = min(1,max(0,(phase-0.035)/0.112))
    let release = u*u*(3-2*u)
    var drift = contact[shoe]-pose[shoe]
    drift.y = 0
    let distance = simd_length_squared(drift)
    let fraction = 1/sqrt(1+distance/0.125)
    let shift = drift*((1-release)*fraction)
    pose[shoe] += shift*weight
    let roll = min(1,max(0,(phase-0.05)/0.097))
    pose[shoe].y += weight*0.046*(distance/(distance+0.026))*16*roll*roll*(1-roll)*(1-roll)
  }

  // The foot has to slow down before a lock as well as speed up after
  // release. Allow a longer approach to a fast defensive plant.
  private func fitFootwork(_ pose: inout AthletePose, at index: Int, for key: KeyPath<RallyFrame,AthletePose>, reaching: Bool = false) {
    var support: (foot: Int, weight: Float)?
    defer { pose.fitMatchLimbs(support:support) }
    guard pose.diveWeight == 0 else { return }
    // Raul has already shortened the approach for his native reach. Let
    // the recorded feet take over smoothly at impact so the lookahead
    // cannot pull his lead leg toward a different frame's plant.
    let native = playerModels?[key == \RallyFrame.near ? 0 : 1].avatar.skeleton == .raul
    let blend: Float = native && pose.serviceArmWeight == 0 ? 1-pose.contactWeight : 1
    for direction in [-1,1] {
      let approach = direction == 1 && reaching
      for step in 1...(approach ? 13 : 8) {
        let i = index+step*direction
        guard frames.indices.contains(i), !cuts.contains(direction < 0 ? i+1 : i) else { break }
        let sample = frames[i][keyPath:key]
        guard sample.walkWeight == 0, sample.diveWeight == 0 else { break }
        if let foot = sample.plantedFoot {
          if foot != pose.plantedFoot {
            let shoe: BodyJoint = foot == 0 ? .leftShoe : .rightShoe
            // A fast crossover may have nearly a metre left to travel
            // when the usual eight-tick deceleration starts. Use a fixed
            // lookback from touchdown, so the ramp stays on one clock.
            var ticks: Float = 9
            if approach, continuous(i-9,i,for:key) {
              let distance = simd_distance(sample[shoe],frames[i-9][keyPath:key][shoe])
              ticks += 5*min(1,max(0,(distance-0.42)/0.28))
            }
            guard Float(step) < ticks else { break }
            let t = 1-Float(step)/ticks
            let weight = t*t*(3-2*t)*blend
            pose[shoe] += (sample[shoe]-pose[shoe])*weight
            if weight > (support?.weight ?? 0) { support = (foot,weight) }
          }
          break
        }
      }
    }
  }

  // Use the recorded foot pass, independently of the duration of the
  // racket swing. The moving shoe needs time to lift before the two
  // ankles change sides, even if the return is a last-second block.
  private func clearCrossover(_ pose: inout AthletePose, at index: Int, contactDistance: Int, netStep: Float, for key: KeyPath<RallyFrame,AthletePose>) {
    let net = netStep > 0
    guard pose.saraGroundstroke || net, pose.diveWeight == 0 else { return }
    let radius = 15
    // Let the landing settle on the exact recorded contact. The swing
    // controller may retime at the bounce, so use replay time here.
    let phase = min(1,Float(contactDistance)/(10-2*netStep))
    let release = phase*phase*(3-2*phase)
    let lower = max(1,index-radius), upper = min(frames.count-1,index+radius)
    guard lower <= upper else { return }
    var left = CourtPoint3D.zero, right = CourtPoint3D.zero
    var total: Float = 0
    for i in lower...upper {
      let before = frames[i-1][keyPath:key], after = frames[i][keyPath:key]
      let a = before[.rightShoe]-before[.leftShoe]
      let b = after[.rightShoe]-after[.leftShoe]
      let fraction: Float
      if net {
        // On the approach either foot can overtake along the court.
        // Locate the closest pass in the plane of the court, even when
        // the toes never exchange sides in the lateral direction.
        let travel = SIMD2<Float>(b.x-a.x,b.z-a.z)
        let stride = simd_length_squared(travel)
        guard stride > 0.000004 else { continue }
        fraction = -simd_dot(SIMD2<Float>(a.x,a.z),travel)/stride
        guard fraction >= 0 && fraction < 1 else { continue }
      } else {
        guard (a.x < 0) != (b.x < 0), abs(b.x-a.x) > 0.002,
              before.saraGroundstroke, after.saraGroundstroke else { continue }
        fraction = -a.x/(b.x-a.x)
      }
      guard continuous(index,i,for:key), !cuts.contains(i) else { continue }
      let gap = a+(b-a)*fraction
      if net && hypot(gap.x,gap.z) > 0.23 { continue }
      let u = min(1,abs(Float(index-i+1)-fraction)/Float(radius))
      let foot: BodyJoint = simd_distance(after[.rightShoe],before[.rightShoe]) >
        simd_distance(after[.leftShoe],before[.leftShoe]) ? .rightShoe : .leftShoe
      let landing = foot == .rightShoe ? 1 : 0
      let begin = max(0,i-radius), end = min(frames.count-1,i+radius)
      guard net || (frames[begin][keyPath:key].saraGroundstroke && frames[end][keyPath:key].saraGroundstroke),
            !(begin...end).contains(where: { frames[$0][keyPath:key].plantedFoot == landing }) else { continue }
      // A shoe already passing above the other needs no detour.
      let vertical = min(1,max(0,(0.17-abs(gap.y))/0.09))
      let spacing = net ? hypot(gap.x,gap.z) : abs(gap.z)
      let depth = min(1,max(0,(0.285-spacing)/0.11))
      let carried = before.saraGroundstroke && after.saraGroundstroke
        && frames[begin][keyPath:key].saraGroundstroke && frames[end][keyPath:key].saraGroundstroke
      let weight = (1-u*u*(3-2*u))*release*vertical*depth*(carried ? 1 : netStep)
      // Give only the swinging shoe extra room on a tight pass.
      let lane = max(0,0.23-spacing)*weight
        + max(0,0.16-spacing)*0.12*weight
      let settle = min(1,max(0,(Float(contactDistance)-5)/14))
      // The wide return follows the recorded shoe heights. Keep the
      // passing lane, but only add lift if the support foot is down.
      let support = foot == .rightShoe ? BodyJoint.leftShoe : .rightShoe
      let height = pose[support].y-0.06-0.14*sin(pose.heelPitch)
      let grounded: Float = pose.wideServePickup ? min(1,max(0,(0.024-height)/0.024)) : 1
      let lift = max(0,0.12+0.035*netStep-abs(gap.y))*weight*(1-netStep*(1-settle))*grounded
      let forward = (gap.z < 0) == (foot == .rightShoe)
      var offset = CourtPoint3D(0,lift,forward ? -lane : lane)
      if net {
        let normal = simd_normalize(CourtPoint3D(b.z-a.z,0,a.x-b.x))
        let side: Float = simd_dot(normal,gap) < 0 ? -1 : 1
        offset = normal*(side*lane*(foot == .rightShoe ? 1 : -1))+CourtPoint3D(0,lift,0)
      }
      // Blend overlapping passes on a reversal. Picking the strongest
      // step would swap the lifted shoe within one frame.
      if foot == .rightShoe { right += offset } else { left += offset }
      total += weight
    }
    pose[.leftShoe] += left/max(1,total)
    pose[.rightShoe] += right/max(1,total)
  }

  private func playbackFrame(_ index: Int) -> RallyFrame {
    let frame = frames[index]
    guard let models = playerModels else { return frame }
    func filtered(_ side: Int, _ key: KeyPath<RallyFrame,AthletePose>, at index: Int) -> AthletePose {
      let frame = frames[index]
      let center = frame[keyPath:key]
      guard center.walkWeight == 0, center.diveWeight < 0.90 else { return center }
      // A desperate return can be called just 70 ms before impact. Use
      // the recorded approach to give that last stride time to develop.
      let lungeTicks = 34
      var nearest: (impact: Int, anchor: Int, blocked: Bool, guideDrive: Bool)?
      var overheadArc = CourtPoint3D.zero
      var netStroke: (smash: Bool, time: Float, impact: Int)?
      var netStep: Float = 0
      var transfer = CourtPoint3D.zero
      var fittedStroke = center.saraGroundstroke
      var contactDistance = lungeTicks
      var closest = lungeTicks
      for hit in strikes where hit.hitter == side {
        let impact = Int((hit.time/Self.tick).rounded())
        contactDistance = min(contactDistance,abs(index-impact))
        if models[side].usesSharedCourtRig, abs(index-impact) < 120, frames.indices.contains(impact) {
          let strike = frames[impact][keyPath:key]
          if strike.saraVolley || strike.saraSmash {
            // The shoes finish recovering after the racket. Keep each
            // on its own clock, including through a quick second volley.
            let x = min(1,Float(120-abs(index-impact))/30)
            netStep = max(netStep,x*x*(3-2*x))
            let time = Float(index-impact)*Float(Self.tick)
            if abs(time) < abs(netStroke?.time ?? Self.netRelease), continuous(index,impact,for:key) {
              netStroke = (strike.saraSmash,time,impact)
            }
          }
        }
        // Carry a difficult groundstroke over the loaded leg in advance.
        // Waiting for the grip to reach full extension in the fitted rig
        // concentrates the entire weight shift into the last few frames.
        if models[side].usesSharedCourtRig, abs(index-impact) < 23, frames.indices.contains(impact) {
          let strike = frames[impact][keyPath:key]
          let uninterrupted = continuous(index,impact,for:key)
          if uninterrupted {
            // A last-second save may replace the anticipated groundstroke.
            // Keep one reach solve through impact so the rig cannot shed
            // the entire hip adjustment on the frame the ball is struck.
            fittedStroke = strike.saraGroundstroke
          }
          let pickup = strike.saraTouch || (hit.blocked && !hit.serve && strike.diveWeight == 0 && strike.floorBrace == 0)
          if uninterrupted && (fittedStroke || strike.saraSmash || strike.saraVolley || pickup) {
            let trunk = (strike[.rightShoulder]+strike[.leftShoulder]-strike[.rightHip]-strike[.leftHip])*0.5
            let wrist = strike[strike.racketHand]-strike[strike.racketShoulder]
            let reach = wrist+CourtPoint3D(0.40*trunk.x,0.13,0.40*trunk.z)
            let span = simd_length(reach)
            let u = min(1,max(0,Float(abs(index-impact)-3)/20))
            // Allow for the lower measured shoulder on a reaching volley
            // or a grounded smash. Transfer before the arm straightens.
            let margin: Float = fittedStroke || pickup ? 0.54 : strike.saraSmash ? 0.543 : 0.575
            let limit: Float = fittedStroke ? 0.168 : 0.165
            transfer = reach*(min(limit,max(0,span-margin))*(1-u*u*(3-2*u))/max(0.001,span))
          }
        }
        if impact == index {
          // A foot may land on the very next tick. Ease the free ankle
          // into that plant without moving the hitting hand or the ball.
          var contact = center
          contact.reachTransfer = transfer
          fitFootwork(&contact,at:index,for:key)
          return contact
        }
        let distance = abs(index-impact)
        guard distance < closest, frames.indices.contains(impact) else { continue }
        let contact = frames[impact][keyPath:key]
        guard contact.diveWeight == 0 else { continue }
        if hit.jumpingSmash, index > impact, distance < 22, continuous(impact,index,for:key) {
          // A lob can sail past the hitting shoulder before takeoff. Bring
          // the hand up and over the head before it descends in front.
          // The arc joins both ends with zero change in velocity.
          let sign: Float = side == 0 ? 1 : -1
          let behind = (contact[contact.racketHand].z-contact[.head].z)*sign
          let t = Float(distance)/22
          let lift = 4*t*(1-t)
          overheadArc = CourtPoint3D(0,0.24,-0.14*sign)*(lift*lift*min(1,max(0,behind/0.28)))
        }
        // A reflex volley can be scored as a regular hit even when the
        // player has to cover a large gap in the last 33 milliseconds.
        let suddenReach = impact >= 4 && !cuts.contains(where: { $0 > impact-4 && $0 <= impact })
          && simd_distance(frames[impact-4][keyPath:key][.head],contact[.head]) > 0.30
        let stretched = hit.blocked || contact.lateLunge || suddenReach
        let ticks = hit.serve ? 9 : stretched ? lungeTicks : Self.driveTicks
        guard distance < ticks else { continue }
        closest = distance
        // Raúl can still be retreating while his racket starts forward.
        // Follow the recorded drive through the replay on either wing.
        let guideDrive = models[side] == .raul && !hit.blocked && hit.rallyDriveStance != nil
        nearest = (impact,impact+(index < impact ? -ticks : ticks),hit.blocked,guideDrive)
      }
      let pose: AthletePose
      if let nearest {
        guard let swing = swingPose(at:index,impact:nearest.impact,anchor:nearest.anchor,for:key,
                                    guideDrive:nearest.guideDrive) else { return center }
        var adjusted = swing
        if models[side].usesSharedCourtRig && !nearest.blocked {
          carryThroughContact(&adjusted,at:index,impact:nearest.impact,anchor:nearest.anchor,for:key)
        }
        pose = adjusted
      } else {
        guard let smoothed = smoothedPose(at:index,for:key) else { return center }
        // Fade the running filter through takeoff instead of switching it
        // off as soon as the first dive sample enters the lookahead window.
        let u = max(0,(center.diveWeight-0.35)/0.55)
        pose = smoothed.blended(to:center,by:u*u*(3-2*u))
      }
      // Keep recorded facial, cloth and foot controls on their original clock.
      var result = center
      result.reachTransfer = transfer
      result.saraGroundstroke = fittedStroke
      if models[side].isWoman, let nearest, index < nearest.impact, nearest.impact-index < 7 {
        // A defensive switch can drop the raised heel in a single tick.
        // Ease the pitch into the recorded strike before refitting the knee.
        let hit = frames[nearest.impact][keyPath:key]
        let prior = frames[nearest.impact-1][keyPath:key]
        if hit.serviceArmWeight == 0, !hit.saraVolley, !hit.saraSmash,
           abs(prior.heelPitch-hit.heelPitch) > 0.035 || simd_length(prior.footRoll-hit.footRoll) > 0.09 {
          let u = Float(nearest.impact-index)/7
          let weight = 1-u*u*(3-2*u)
          result.heelPitch += (hit.heelPitch-result.heelPitch)*weight
          result.footRoll += (hit.footRoll-result.footRoll)*weight
        }
      }
      for joint in BodyJoint.allCases { result[joint] = pose[joint] }
      if overheadArc != .zero {
        let hand = result.racketHand
        let shoulder = result[result.racketShoulder]
        let reach = result[hand]+overheadArc-shoulder
        let shift = shoulder+reach*min(1,0.66/max(0.001,simd_length(reach)))-result[hand]
        result[hand] += shift
        result[.strings] += shift
        result[.racketEdge] += shift
      }
      if let netStroke {
        // A reflex block may have no predicted contact at all. Start
        // fitting the wrist on the replay clock so the rig does not
        // transfer the whole shoulder load in a single rendered frame.
        let phase = max(0,1-abs(netStroke.time)/0.115)
        result.contactWeight = max(result.contactWeight,phase*phase*(3-2*phase))
        guideNetRacket(&result,smash:netStroke.smash,time:netStroke.time,sign:side == 0 ? 1 : -1,impact:netStroke.impact,key:key)
        // A grounded overhead can finish between two running steps.
        // Settle the last step and keep it low through the release.
        if netStroke.smash, abs(netStroke.time) < 0.13 {
          let hit = frames[netStroke.impact][keyPath:key]
          let shoe: BodyJoint = hit.leftHanded ? .leftShoe : .rightShoe
          let level = 0.06+0.14*sin(result.heelPitch)
          let rise = max(0,result[shoe].y-level)
          let t = abs(netStroke.time)/0.13
          let roll = 4*t*(1-t)
          let low = min(1,max(0,(2.22-hit[.strings].y)/0.075))
          let grounded = min(1,max(0,(0.085+0.14*sin(hit.heelPitch)-hit[shoe].y)/0.015))
          let pressure: Float = netStroke.time < 0 ? 0.26 : 0.72
          result[shoe].y -= rise*roll*roll*low*grounded*pressure
        }
        if !netStroke.smash {
          settleVolley(&result,impact:netStroke.impact,time:netStroke.time,key:key)
        }
      }
      if models[side].isWoman, contactDistance > 7, center.serviceArmWeight == 0,
         center.floorBrace == 0, center.relaxedFreeArm == 0,
         continuous(index-1,index+1,for:key) {
        // A lone recorded touch while crossing the throat is not a hold.
        // Attaching for that tick pulls the wrist across the chest twice.
        let prior = frames[index-1][keyPath:key].supportGrip
        let next = frames[index+1][keyPath:key].supportGrip
        result.supportGrip = min(center.supportGrip,max(prior,next))
      }
      // A wide two-handed save can land before the racket curve reaches
      // contact. Follow the recorded descent between the two joins so the
      // swing cannot lift both shoes off the court a second time.
      if models[side].isWoman, let nearest, index < nearest.impact, center.plantedFoot == nil {
        let strike = frames[nearest.impact][keyPath:key]
        let edge = min(nearest.impact-index,index-nearest.anchor)
        let u = min(1,Float(edge)/4)
        if !nearest.blocked, !strike.saraVolley, !strike.saraSmash, strike.plantedFoot == nil,
           strike.serviceArmWeight == 0, strike.diveWeight == 0, strike.supportGrip > 0.5 {
          let distance = abs(strike[.leftShoe].x-strike[.rightShoe].x)
          let wide = min(1,max(0,(distance-0.48)/0.19))
          let weight = u*u*(3-2*u)*wide
          for joint: BodyJoint in [.leftShoe,.rightShoe] {
            result[joint].y -= max(0,result[joint].y-center[joint].y)*weight
          }
        }
      }
      if let foot = center.plantedFoot {
        let shoe: BodyJoint = foot == 0 ? .leftShoe : .rightShoe
        result[shoe] = center[shoe]
      }
      // The last lateral stride on a wide serve can cross just like a
      // reflex volley. Give the moving shoe the same clearance.
      let crossover = center.wideServePickup ? Float(1) : netStep
      clearCrossover(&result,at:index,contactDistance:contactDistance,netStep:crossover,for:key)
      let reaching = models[side].usesSharedCourtRig && nearest.map { $0.blocked && index < $0.impact } == true
      fitFootwork(&result,at:index,for:key,reaching:reaching)
      return result
    }
    func stepped(_ side: Int, _ key: KeyPath<RallyFrame,AthletePose>) -> AthletePose {
      var pose = filtered(side,key,at:index)
      // On a running overhead the last airborne stride can alternate
      // between two hip turns. Carry the legs into contact on one arc.
      // Keep both endpoints, the upper body and any planted shoe intact.
      if models[side] == .raul, pose.plantedFoot == nil, pose.diveWeight == 0, pose.walkWeight == 0 {
        for hit in strikes where hit.hitter == side && !hit.serve {
          let impact = Int((hit.time/Self.tick).rounded())
          let remaining = impact-index
          guard remaining > 0, remaining < 10, continuous(impact-10,impact+5,for:key),
                frames[impact+5][keyPath:key].overheadFollow > 0 else { continue }
          let start = filtered(side,key,at:impact-10)
          let end = filtered(side,key,at:impact)
          guard simd_distance(start[.rightHip],end[.rightHip]) > 0.30 else { continue }
          let carried = start.blended(to:end,by:1-Float(remaining)/10)
          for joint: BodyJoint in [.leftHip,.rightHip,.leftKnee,.rightKnee,.leftShoe,.rightShoe] {
            pose[joint] = carried[joint]
          }
          pose.airborneReach = carried.airborneReach
          pose.shoeYaw = carried.shoeYaw
          pose.toePivotYaw = carried.toePivotYaw
          pose.footRoll = carried.footRoll
          pose.heelPitch = carried.heelPitch
          pose.soleHeading = carried.soleHeading
          break
        }
      }
      guard models[side].usesSharedCourtRig, pose.plantedFoot == nil, pose.diveWeight == 0, pose.walkWeight == 0 else { return pose }
      var weight: Float = 0
      for hit in strikes where hit.hitter == side {
        let impact = Int((hit.time/Self.tick).rounded())
        let distance = abs(impact-index)
        guard distance < 120, frames.indices.contains(impact) else { continue }
        let strike = frames[impact][keyPath:key]
        // A blocked reach also retimes a full step. Protect a crossover
        // inside that long approach even when the shot is scored as a lob.
        if hit.blocked && index < impact && distance < 34 {
          let t = min(1,Float(34-distance)/10,Float(distance)/10)
          weight = max(weight,t*t*(3-2*t))
        }
        if strike.saraVolley || strike.saraSmash {
          let t = min(1,Float(120-distance)/20)
          weight = max(weight,t*t*(3-2*t))
        }
      }
      guard weight > 0 else { return pose }
      // Find the closest pass on the retimed stride. Sample on fixed
      // replay ticks so each shoe follows the same arc at every speed.
      let radius = 12
      var total: Float = 0, release: Float = 1
      var push = CourtPoint3D.zero
      var last: CourtPoint3D?
      for i in max(0,index-radius-4)...min(frames.count-1,index+radius+4) {
        let sample = frames[i][keyPath:key]
        if sample.plantedFoot != nil {
          let t = min(1,Float(abs(i-index))/Float(radius))
          release = min(release,t*t*(3-2*t))
        }
        guard i.isMultiple(of:4) else { continue }
        guard continuous(index,i,for:key) else { last = nil; continue }
        let probe = filtered(side,key,at:i)
        let b = probe[.rightShoe]-probe[.leftShoe]
        defer { last = b }
        guard let a = last else { continue }
        let delta = b-a
        let f = min(1,max(0,-simd_dot(a,delta)/max(0.000001,simd_length_squared(delta))))
        let gap = a+delta*f
        let distance = simd_length(gap)
        guard distance < 0.20 else { continue }
        let t = min(1,abs(Float(index-i+4)-4*f)/Float(radius))
        let arc = (1-t*t*(3-2*t))*min(1,(0.20-distance)/0.06)
        let normal = distance > 0.004 ? gap/distance : CourtPoint3D(side == 0 ? 1 : -1,0,0)
        push += normal*((0.20-distance)*arc)
        total += arc
      }
      guard total > 0 else { return pose }
      push *= weight*release/max(0.85,total)
      let shift = CourtPoint3D(push.x,0,push.z)*0.5
      pose[.leftShoe] -= shift
      pose[.rightShoe] += shift
      pose[.rightShoe].y += max(0,push.y)
      pose[.leftShoe].y += max(0,-push.y)
      pose.fitMatchLimbs()
      return pose
    }
    return RallyFrame(near:stepped(0,\.near),far:stepped(1,\.far),ball:frame.ball,
                      bounce:frame.bounce,ballRotation:frame.ballRotation)
  }

  func ball(at seconds: Double) -> CourtPoint3D? {
    guard let (left,right,t) = samples(at:seconds) else { return nil }
    return frames[left].ball+(frames[right].ball-frames[left].ball)*t
  }
}

struct ShoeContact {
  let x: Double
  let intensity: Double
  let surface: CourtSurface
}

struct CourtPerformance {
  private var shoeRaised = Array(repeating: false,count:4)
  private var lastStep = [-1.0,-1.0]
  private(set) var steps: [ShoeContact] = []
  private var athletes = [AthleteMotion(), AthleteMotion()]
  private var serial: Int
  private var bounceSerial: Int
  private var previousFlight: BallFlight?
  private var spin = BallRotation()
  private var mark: BounceImpression?
  private(set) var frame: RallyFrame?
  private(set) var replay = PointReplay()

  mutating func discardReplay() { replay.discard() }

  init(game: PracticeEngine, recordedPickups: [Int:NetEffort] = [:]) {
    for side in 0...1 {
      athletes[side].model = game.athleteModel(side)
      athletes[side].recordedPickups = recordedPickups
    }
    serial = game.contactSerial
    bounceSerial = game.bounceSerial
    previousFlight = game.flight
  }

  @discardableResult
  mutating func update(game: PracticeEngine, dt: Double, reduceMotion: Bool = false) -> Bool {
    for side in athletes.indices where athletes[side].model != game.athleteModel(side) {
      athletes[side] = AthleteMotion()
      athletes[side].model = game.athleteModel(side)
    }
    let hit = serial != game.contactSerial && game.flight != nil
    serial = game.contactSerial
    let near = athletes[0].sample(game: game, side: 0, hit: hit && game.flight?.hitter == 0, dt: dt, reduceMotion: reduceMotion)
    let far = athletes[1].sample(game: game, side: 1, hit: hit && game.flight?.hitter == 1, dt: dt, reduceMotion: reduceMotion)
    mark?.age += dt
    if let current = mark, current.age >= current.lifetime { mark = nil }
    if bounceSerial != game.bounceSerial {
      // A return can follow a ground impact within one simulation step.
      let bounced = hit ? previousFlight : game.flight
      if let bounced, bounced.fault != "net" {
        let bearing = atan2(bounced.landing.x - bounced.launchPosition.x,bounced.landing.y - bounced.launchPosition.y)
        mark = BounceImpression(serial:game.bounceSerial,position:game.secondOutBounce ?? bounced.landing,direction:Float(bearing),
                                surface:game.settings.surface,age:0)
      }
      bounceSerial = game.bounceSerial
    }
    previousFlight = game.flight
    spin.advance(game,dt:dt)
    let next = RallyFrame(near:near,far:far,ball:game.worldBall,bounce:mark,ballRotation:spin.orientation)
    steps.removeAll(keepingCapacity:true)
    if dt > 0 && game.phase.isPlaying {
      for side in 0...1 {
        let body = side == 0 ? near : far
        let speed = game.players[side].velocity.length
        for foot in 0...1 {
          let index = side*2+foot
          let shoe = body[foot == 0 ? .leftShoe : .rightShoe]
          let lift = shoe.y - 0.06 - 0.14*sin(body.heelPitch)
          if lift > 0.048 { shoeRaised[index] = true }
          if lift < 0.022 && shoeRaised[index] {
            shoeRaised[index] = false
            if speed > 1 && game.time-lastStep[side] > 0.15 {
              steps.append(ShoeContact(x:Double(shoe.x),intensity:min(1,speed/5),surface:game.settings.surface))
              lastStep[side] = game.time
            }
          }
        }
      }
    }
    frame = next
    if dt > 0 { replay.record(next, game: game, hit: hit) }
    return hit
  }
}

extension PointReplay {
  mutating func appendHandshake(from positions: [Vec]? = nil, finalFrame: RallyFrame? = nil, venue: TennisVenue = .harbor,
                                winner: Int = 0, models: [AthleteModel]? = nil, dialogue: HandshakeDialogue? = nil) {
    guard ceremonyStart == nil else { return }
    let last = finalFrame ?? frames.last
    let feet = positions ?? last.map { frame in
      [frame.near,frame.far].map { (($0[.leftShoe]+$0[.rightShoe])*0.5).courtPosition }
    }
    guard let feet, feet.count == 2 else { return }
    ceremonyStart = frames.isEmpty ? 0 : duration + Self.tick
    handshake = MatchHandshake(afterFinalPointAt: feet, ball: last?.ball ?? .zero, venue:venue, startTime:last?.near.sampleTime ?? 0,
                               firstSpeaker:winner,models:models ?? playerModels,dialogue:dialogue)
  }
}
