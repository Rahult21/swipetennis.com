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
      let jumpingSmash = flight.stroke == .overhead && min(hitter[.leftShoe].y,hitter[.rightShoe].y) > 0.20
      strikes.append(RecordedStrike(time: duration, hitter: flight.hitter, point: frame.ball,
        gain: flight.racketContactGain, power: flight.power, serve: flight.serve, jumpingSmash: jumpingSmash, blocked: flight.contactQuality == .stretched || flight.contactQuality == .diving, fault:flight.fault != nil))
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
      RecordedStrike(time: max(0,$0.time-origin), hitter: $0.hitter, point: $0.point, gain: $0.gain, power: $0.power, serve: $0.serve, jumpingSmash: $0.jumpingSmash, blocked: $0.blocked, fault:$0.fault)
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
                         for key: KeyPath<RallyFrame,AthletePose>) -> AthletePose? {
    guard continuous(impact,anchor,for:key), let endpoint = smoothedPose(at:anchor,for:key) else { return nil }
    let center = frames[index][keyPath:key]
    let contact = frames[impact][keyPath:key]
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
    let before = canMeasure ? frames[inner][keyPath:key] : contact
    let after = canMeasure ? frames[outer][keyPath:key] : endpoint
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
      let speed = joint == .grip ? drive : joint == .leftHand ? drive*contact.supportGrip : 0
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
    // A crowded two-handed return has no room for the full backswing.
    // Preserve the timing of the extended two-handed drive.
    let crowded = contact.supportGrip > 0.5 && simd_distance(contact[.grip],contact[.rightShoulder]) < 0.45
    if contact.saraGroundstroke && (contact.saraForehand || crowded || swingTicks > Self.driveTicks) {
      // A wide return can be reached while the whole body is still
      // retreating. Take the hand back earlier and punch through the
      // ball. This changes only the shared tangent, leaving both the
      // recorded strike and the two outside joins untouched.
      let duration = Float(swingTicks)*Float(Self.tick)
      let forward = -sign*Float(direction)
      let speed = forward*(endpoint[.strings].z-other[.strings].z)*(1+drive)/(2*duration)
      let correction = min(8,max(0,2.8-speed))*duration*t*(1-t)*(1-t)*forward
      pose[.grip].z += correction
      pose[.rightElbow].z += 0.5*correction
      if contact.supportGrip > 0.5 {
        pose[.leftHand].z += correction
        pose[.leftElbow].z += 0.5*correction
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

  // The foot has to slow down before a lock as well as speed up after
  // release. Ease over eight ticks on either side of the recorded plant.
  private func fitFootwork(_ pose: inout AthletePose, at index: Int, for key: KeyPath<RallyFrame,AthletePose>) {
    var support: (foot: Int, weight: Float)?
    defer { pose.fitMatchLimbs(support:support) }
    guard pose.diveWeight == 0 else { return }
    for direction in [-1,1] {
      for step in 1...8 {
        let i = index+step*direction
        guard frames.indices.contains(i), !cuts.contains(direction < 0 ? i+1 : i) else { break }
        let sample = frames[i][keyPath:key]
        guard sample.walkWeight == 0, sample.diveWeight == 0 else { break }
        if let foot = sample.plantedFoot {
          if foot != pose.plantedFoot {
            let shoe: BodyJoint = foot == 0 ? .leftShoe : .rightShoe
            let t = 1-Float(step)/9
            let weight = t*t*(3-2*t)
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
  private func clearCrossover(_ pose: inout AthletePose, at index: Int, contactDistance: Int, for key: KeyPath<RallyFrame,AthletePose>) {
    guard pose.saraGroundstroke, pose.diveWeight == 0 else { return }
    let radius = 15
    // Let the landing settle on the exact recorded contact. The swing
    // controller may retime at the bounce, so use replay time here.
    let phase = min(1,Float(contactDistance)/10)
    let release = phase*phase*(3-2*phase)
    let lower = max(1,index-radius), upper = min(frames.count-1,index+radius)
    guard lower <= upper else { return }
    var left = CourtPoint3D.zero, right = CourtPoint3D.zero
    var total: Float = 0
    for i in lower...upper {
      let before = frames[i-1][keyPath:key], after = frames[i][keyPath:key]
      let a = before[.rightShoe]-before[.leftShoe]
      let b = after[.rightShoe]-after[.leftShoe]
      guard (a.x < 0) != (b.x < 0), abs(b.x-a.x) > 0.002,
            before.saraGroundstroke, after.saraGroundstroke,
            continuous(index,i,for:key), !cuts.contains(i) else { continue }
      let fraction = -a.x/(b.x-a.x)
      let gap = a+(b-a)*fraction
      let u = min(1,abs(Float(index-i+1)-fraction)/Float(radius))
      let foot: BodyJoint = simd_distance(after[.rightShoe],before[.rightShoe]) >
        simd_distance(after[.leftShoe],before[.leftShoe]) ? .rightShoe : .leftShoe
      let landing = foot == .rightShoe ? 1 : 0
      let begin = max(0,i-radius), end = min(frames.count-1,i+radius)
      guard frames[begin][keyPath:key].saraGroundstroke, frames[end][keyPath:key].saraGroundstroke,
            !(begin...end).contains(where: { frames[$0][keyPath:key].plantedFoot == landing }) else { continue }
      // A shoe already passing above the other needs no detour.
      let vertical = min(1,max(0,(0.17-abs(gap.y))/0.09))
      let depth = min(1,max(0,(0.285-abs(gap.z))/0.11))
      let weight = (1-u*u*(3-2*u))*release*vertical*depth
      let lane = max(0,0.23-abs(gap.z))*weight
      let lift = max(0,0.12-abs(gap.y))*weight
      let forward = (gap.z < 0) == (foot == .rightShoe)
      let offset = CourtPoint3D(0,lift,forward ? -lane : lane)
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
    guard let models = playerModels, models.contains(where: \.usesFittedMatchMotion) else { return frame }
    func filtered(_ side: Int, _ key: KeyPath<RallyFrame,AthletePose>) -> AthletePose {
      let center = frame[keyPath:key]
      guard models[side].usesFittedMatchMotion,
            center.walkWeight == 0, center.diveWeight < 0.90 else { return center }
      // A desperate return can be called just 70 ms before impact. Use
      // the recorded approach to give that last stride time to develop.
      let lungeTicks = 34
      var nearest: (impact: Int, anchor: Int)?
      var overheadArc = CourtPoint3D.zero
      var transfer = CourtPoint3D.zero
      var fittedStroke = center.saraGroundstroke
      var contactDistance = lungeTicks
      var closest = lungeTicks
      for hit in strikes where hit.hitter == side {
        let impact = Int((hit.time/Self.tick).rounded())
        contactDistance = min(contactDistance,abs(index-impact))
        // Carry a difficult groundstroke over the loaded leg in advance.
        // Waiting for the grip to reach full extension in the fitted rig
        // concentrates the entire weight shift into the last few frames.
        if models[side] == .sara, abs(index-impact) < 23, frames.indices.contains(impact) {
          let strike = frames[impact][keyPath:key]
          let uninterrupted = continuous(index,impact,for:key)
          if uninterrupted {
            // A last-second save may replace the anticipated groundstroke.
            // Keep one reach solve through impact so the rig cannot shed
            // the entire hip adjustment on the frame the ball is struck.
            fittedStroke = strike.saraGroundstroke
          }
          if uninterrupted && fittedStroke {
            let trunk = (strike[.rightShoulder]+strike[.leftShoulder]-strike[.rightHip]-strike[.leftHip])*0.5
            let wrist = strike[.grip]-strike[.rightShoulder]
            let reach = wrist+CourtPoint3D(0.40*trunk.x,0.13,0.40*trunk.z)
            let span = simd_length(reach)
            let u = min(1,max(0,Float(abs(index-impact)-3)/20))
            transfer = reach*(min(0.168,max(0,span-0.54))*(1-u*u*(3-2*u))/max(0.001,span))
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
        nearest = (impact,impact+(index < impact ? -ticks : ticks))
      }
      let pose: AthletePose
      if let nearest {
        guard let swing = swingPose(at:index,impact:nearest.impact,anchor:nearest.anchor,for:key) else { return center }
        pose = swing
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
      for joint in BodyJoint.allCases { result[joint] = pose[joint] }
      if overheadArc != .zero {
        let hand = result.racketHand
        let shoulder = result[result.leftHanded ? .leftShoulder : .rightShoulder]
        let reach = result[hand]+overheadArc-shoulder
        let shift = shoulder+reach*min(1,0.66/max(0.001,simd_length(reach)))-result[hand]
        result[hand] += shift
        result[.strings] += shift
        result[.racketEdge] += shift
      }
      if let foot = center.plantedFoot {
        let shoe: BodyJoint = foot == 0 ? .leftShoe : .rightShoe
        result[shoe] = center[shoe]
      }
      clearCrossover(&result,at:index,contactDistance:contactDistance,for:key)
      fitFootwork(&result,at:index,for:key)
      return result
    }
    return RallyFrame(near:filtered(0,\.near),far:filtered(1,\.far),ball:frame.ball,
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

  init(game: PracticeEngine) {
    for side in 0...1 { athletes[side].model = game.athleteModel(side) }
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
                                winner: Int = 0) {
    guard ceremonyStart == nil else { return }
    let last = finalFrame ?? frames.last
    let feet = positions ?? last.map { frame in
      [frame.near,frame.far].map { (($0[.leftShoe]+$0[.rightShoe])*0.5).courtPosition }
    }
    guard let feet, feet.count == 2 else { return }
    ceremonyStart = frames.isEmpty ? 0 : duration + Self.tick
    handshake = MatchHandshake(afterFinalPointAt: feet, ball: last?.ball ?? .zero, venue:venue, startTime:last?.near.sampleTime ?? 0,
                               firstSpeaker:winner)
  }
}
