import XCTest
import simd
@testable import TennisCore

final class StrokeFootworkTests: XCTestCase {
  func testSaraLoadsTheOutsideLegAndFollowsTheFirstRecoveryStep() throws {
    let tick = PointReplay.tick
    var game = PracticeEngine(settings:.init(local:true,surface:.hard,allCourtTraining:false))
    game.playerModels = [.sara,.raul]
    game.phase = .live
    game.players[0].pos = Vec(x:4.115,y:22.6)
    game.players[1].pos = Vec(x:0.8,y:1)
    for i in 0...1 { game.players[i].destination = game.players[i].pos }
    game.launch(1,aim:Vec(x:4.115,y:22.6-PracticeEngine.bounceSpacing),kind:.cross)
    game.apply(.guidedMove(.receive),side:0)
    game.selectShotSwipe(Vec(x:0,y:-75),side:0)

    // Render the same ticks with Sara's underlying body template as a
    // control. Both motions see the very same ball and player positions.
    var motion = CourtPerformance(game:game), template = AthleteMotion(model:.woman)
    var samples: [(sara:AthletePose, base:AthletePose)] = []
    var impact: Int?
    for i in 0..<480 {
      if let impact, i == impact+19 { game.apply(.guidedMove(.recover),side:0) }
      game.step(tick,interactiveRally:true,random:{0.75})
      let hit = motion.update(game:game,dt:tick) && game.flight?.hitter == 0
      if hit { impact = i }
      let frame = try XCTUnwrap(motion.frame)
      samples.append((frame.near,template.sample(game:game,side:0,hit:hit,dt:tick,reduceMotion:false)))
      if let impact, i == impact+36 { break }
    }
    let i = try XCTUnwrap(impact)
    guard samples.indices.contains(i-24), samples.indices.contains(i+36) else {
      return XCTFail("The fixture must include the full load and first recovery step")
    }
    let strike = try XCTUnwrap(motion.replay.strikes.last)
    let contact = try XCTUnwrap(motion.replay.frame(at:strike.time)).near
    XCTAssertTrue(samples[i].sara.saraForehand)
    XCTAssertLessThan(simd_distance(contact[.strings],strike.point),0.0001)
    let load = samples[i-24], finish = samples[i+19], step = samples[i+36]
    XCTAssertGreaterThan(load.sara[.rightHip].x-load.base[.rightHip].x,0.025)
    XCTAssertGreaterThan(finish.base[.leftShoulder].z-finish.sara[.leftShoulder].z,0.025)
    let direction = game.players[0].velocity.world()
    XCTAssertGreaterThan(simd_length(direction),0.5)
    let shift = step.sara[.leftShoulder]-step.base[.leftShoulder]
    XCTAssertGreaterThan(simd_dot(shift,simd_normalize(direction)),0.025)
  }

  private func frames(on side: Int, startX: Double, aimX: Double, short: Bool) throws -> (frames: [AthletePose], hit: Int) {
    func court(_ x: Double, _ z: Double) -> Vec {
      side == 0 ? Vec(x:x,y:z) : Vec(x:PracticeEngine.width-x,y:PracticeEngine.length-z)
    }
    var game = PracticeEngine(settings:.init(local:true,surface:.hard,allCourtTraining:false))
    game.phase = .live
    game.players[side].pos = court(startX,short ? 22.3 : 22.6)
    game.players[1-side].pos = court(4.115,1)
    for i in game.players.indices { game.players[i].destination = game.players[i].pos }
    game.launch(1-side,aim:court(aimX,short ? 17.2 : 21.45),kind:.cross)
    if short { game.flight?.duration = 1.72 }
    game.apply(.guidedMove(.receive),side:side)
    var motion = AthleteMotion(), poses: [AthletePose] = [], impact: Int?
    for i in 0..<420 {
      let serial = game.contactSerial
      game.step(1/120,random:{0.8})
      let hit = serial != game.contactSerial && game.flight?.hitter == side
      poses.append(motion.sample(game:game,side:side,hit:hit,dt:1/120,reduceMotion:false))
      if hit && impact == nil { impact = i }
      if let impact, i >= impact+36 { break }
    }
    return (poses,try XCTUnwrap(impact))
  }

  func testStoppingAtContactCarriesTheAirborneFootThroughItsStride() {
    let dt: Float = 1/120
    for sign: Float in [-1,1] {
      for stop in stride(from:48,through:113,by:3) {
        var feet = CourtFootwork(), root = CourtPoint3D(4,0,20)
        let velocity = CourtPoint3D(sign*3.4,0,-2.8)
        for _ in 0..<stop {
          root += velocity*dt
          feet.advance(centre:root,velocity:velocity,destination:root+velocity*2,facing:1,
                       strideBias:.zero,dt:dt,surface:.clay)
        }
        for _ in 0..<5 {
          let last = [feet.left,feet.right]
          feet.advance(centre:root,velocity:.zero,destination:root,facing:1,strideBias:.zero,dt:dt,surface:.clay)
          for (before,after) in zip(last,[feet.left,feet.right]) {
            XCTAssertLessThan(simd_distance(before,after),0.12,"Stop at tick \(stop)")
          }
        }
      }
    }
  }

  func testSetPlayerStepsIntoTheRecordedReturnOnEitherWingAndCourtEnd() throws {
    try checkSetPlayerStepsIntoTheRecordedReturnOnEitherWingAndCourtEnd(models:nil)
    try checkSetPlayerStepsIntoTheRecordedReturnOnEitherWingAndCourtEnd(models:[.sara,.raul])
  }

  func testRaulGroundstrokesStayWithinNativeReachThroughImpact() throws {
    let defaults = UserDefaults.standard
    let prior = defaults.string(forKey:"athleteModel")
    defaults.set(AthleteModel.raul.rawValue,forKey:"athleteModel")
    defer { defaults.set(prior,forKey:"athleteModel") }
    for stroke in [StudioStroke.forehand,.backhand] {
      for wide in [false,true] {
        let clip = try XCTUnwrap(StrokeStudioClip(stroke,wideBall:wide))
        let hit = try XCTUnwrap(clip.recording.strikes.last { $0.hitter == 0 })
        let contact = try XCTUnwrap(clip.frame(clip.contactTime)).near
        XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.001)
        // Account for the native 38.2 cm shoulder span and 45 cm racket.
        // Arm, palm and the available 10 cm weight shift must cover the grip.
        for tick in -5...5 {
          let p = try XCTUnwrap(clip.frame(clip.contactTime+Double(tick)*PointReplay.tick)).near
          let across = simd_normalize(p[.rightShoulder]-p[.leftShoulder])
          let center = (p[.rightShoulder]+p[.leftShoulder])*0.5
          let shaft = p[.strings]-p[.grip]
          let shift = (shaft-simd_normalize(shaft)*0.45)*p.contactWeight
          let grip = p[.grip]+shift
          XCTAssertLessThan(simd_distance(grip,center+across*0.191),0.635)
          if stroke == .backhand {
            XCTAssertGreaterThan(p.supportGrip,0.95)
            XCTAssertLessThan(simd_distance(p[.leftHand]+shift,center-across*0.191),0.60)
          }
        }
      }
    }
  }

  func testSaraAndRaulLoadBothWingsAndRecoverAtEitherEnd() throws {
    try checkSetPlayerStepsIntoTheRecordedReturnOnEitherWingAndCourtEnd(models:[.sara,.raul],recover:true)
    try checkSetPlayerStepsIntoTheRecordedReturnOnEitherWingAndCourtEnd(models:[.raul,.sara],recover:true)
  }

  func testMensRosterTurnsIntoTheBallAndRecoversOnEitherWing() throws {
    for model in AthleteModel.allCases where !model.isWoman && model != .raul {
      try checkSetPlayerStepsIntoTheRecordedReturnOnEitherWingAndCourtEnd(models:[model,model],recover:true)
    }
  }

  private func checkSetPlayerStepsIntoTheRecordedReturnOnEitherWingAndCourtEnd(
    models: [AthleteModel]?, recover: Bool = false
  ) throws {
    let tick = PointReplay.tick
    for (side, local) in (recover ? [(0,true),(1,true)] : [(0,false),(1,true),(1,false)]) {
      for backhand in [false,true] {
        let facing: Float = side == 0 ? 1 : -1
        let leftHanded = models?[side].leftHanded ?? false
        let onLeft = backhand != leftHanded
        func court(_ x: Double, _ y: Double) -> Vec {
          side == 0 ? Vec(x:x,y:y) : Vec(x:PracticeEngine.width-x,y:PracticeEngine.length-y)
        }
        var game = PracticeEngine(settings:.init(local:local,surface:.hard,allCourtTraining:false))
        if let models { game.playerModels = models }
        game.phase = .live
        game.players[side].pos = court(4.115,22.6)
        game.players[1-side].pos = court(onLeft ? 7.4 : 0.8,1)
        for i in game.players.indices { game.players[i].destination = game.players[i].pos }
        game.launch(1-side,aim:court(4.115,22.6-PracticeEngine.bounceSpacing),kind:.cross)
        if side == 0 || local {
          game.apply(.guidedMove(.receive),side:side)
          game.selectShotSwipe(Vec(x:0,y:-75),side:side)
        }
        var performance = CourtPerformance(game:game)
        var impact: AthletePose?
        var impactTick: Int?
        for i in 0..<480 {
          if recover, let impactTick, i == impactTick+19 { game.apply(.guidedMove(.recover),side:side) }
          game.step(tick,interactiveRally:true,random:{0.75})
          performance.update(game:game,dt:tick)
          if game.flight?.hitter == side {
            if impact == nil {
              impact = side == 0 ? performance.frame?.near : performance.frame?.far
              impactTick = i
            }
            if (game.flight?.elapsed ?? 0) >= (recover ? 0.44 : 0.28) { break }
          }
        }
        let live = try XCTUnwrap(impact)
        let clip = performance.replay.winningShot(for:side)
        let hit = try XCTUnwrap(clip.strikes.last)
        XCTAssertEqual(hit.hitter,side)
        func pose(_ offset: Double) throws -> AthletePose {
          let frame = try XCTUnwrap(clip.frame(at:hit.time+offset))
          return side == 0 ? frame.near : frame.far
        }
        let lead: BodyJoint = onLeft ? .rightShoe : .leftShoe
        let rear: BodyJoint = onLeft ? .leftShoe : .rightShoe
        let ready = try pose(-0.40), loaded = try pose(-0.16), contact = try pose(0), finish = try pose(0.14)
        func hipCentre(_ p: AthletePose) -> CourtPoint3D { (p[.leftHip]+p[.rightHip])/2 }
        let advance = (ready[lead].z-contact[lead].z)*facing
        let transfer = (hipCentre(loaded).z-hipCentre(finish).z)*facing
        // One foot takes the step, the other supports the load. After landing
        // the front sole stays put as the hips and racket travel through.
        XCTAssertLessThan(hypot(ready[rear].x-loaded[rear].x,ready[rear].z-loaded[rear].z),0.035)
        XCTAssertLessThan(hypot(contact[lead].x-finish[lead].x,contact[lead].z-finish[lead].z),0.035)
        let swingLift: Float = try stride(from:-0.34,through:-0.12,by:tick).map { t in
          let p = try pose(t)
          return p[lead].y-p[rear].y
        }.max() ?? 0
        XCTAssertGreaterThan(swingLift,0.035)
        XCTAssertGreaterThan(advance,0.20)
        XCTAssertGreaterThan(transfer,0.10)
        XCTAssertGreaterThan(hipCentre(contact).y-hipCentre(loaded).y,0.05)
        XCTAssertEqual(live[lead].z,contact[lead].z,accuracy:0.001)
        XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.001)
        if recover {
          XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
          if let model = models?[side], !model.isWoman && model != .raul {
            // Bound each visible step at 60 fps during quarter-speed playback.
            // Contact alone misses snapping through preparation and recovery.
            var previous = ready
            var gripStep: Float = 0, headStep: Float = 0
            for frame in 1...192 {
              let current = try pose(-0.40 + Double(frame)*tick/2)
              gripStep = max(gripStep,simd_distance(previous[previous.racketHand],current[current.racketHand]))
              headStep = max(headStep,simd_distance(previous[.head],current[.head]))
              previous = current
            }
            let label = "\(model.displayName) at end \(side), backhand \(backhand)"
            XCTAssertLessThan(gripStep,0.065,label)
            XCTAssertLessThan(headStep,0.04,label)
          }
          let press = try pose(-0.20), carry = try pose(0.17), step = try pose(0.35)
          let outside = facing*(onLeft ? -1 : 1)
          // The incoming ball crosses the geometric window between ticks.
          // The racket must still travel toward the net on the sampled hit.
          let before = try pose(-tick)
          XCTAssertGreaterThan((before[.strings].z-contact[.strings].z)*facing,0,
                               "\(models?[side].displayName ?? "default") at end \(side)")
          let loading = (hipCentre(press).x-hipCentre(ready).x)*outside
          if !backhand, models?[side].playStyle == .pusher {
            XCTAssertGreaterThan(loading,0.040)
            XCTAssertLessThan(loading,0.070)
          } else {
            XCTAssertGreaterThan(loading,backhand ? 0.085 : 0.055)
          }
          func lean(_ p: AthletePose) -> Float {
            (hipCentre(p).z-(p[.leftShoulder].z+p[.rightShoulder].z)*0.5)*facing
          }
          XCTAssertGreaterThan(lean(carry)-lean(step),0.060)
          XCTAssertGreaterThan((hipCentre(step).z-hipCentre(carry).z)*facing,0.25)
          if backhand {
            for p in [press,contact,carry,step] {
              XCTAssertGreaterThan(p.supportGrip,0.90)
              XCTAssertEqual(simd_distance(p[.leftHand],p[.grip]),0.095,accuracy:0.005)
            }
          }
        }
      }
    }
  }

  func testWideBackhandCollectsTheTrailingShoeAndUsesAnOpenBase() throws {
    for side in 0...1 {
      let (poses,impact) = try frames(on:side,startX:6.7,aimX:2.6,short:false)
      let hit = poses[impact], loaded = poses[impact-17]
      let base = hit[.rightShoe]-hit[.leftShoe]
      XCTAssertLessThan(abs(base.z),0.24)
      XCTAssertGreaterThan(abs(base.x),0.48)
      XCTAssertLessThan(simd_length(base),0.85)
      XCTAssertLessThan(simd_distance(hit[.leftShoe],loaded[.leftShoe]),0.06)
      XCTAssertGreaterThan(hit[.leftHip].y-loaded[.leftHip].y,0.08)
      XCTAssertGreaterThan(hit.supportGrip,0.90)
    }
    let closed = try XCTUnwrap(StrokeStudioClip(.backhand))
    let p = try XCTUnwrap(closed.frame(closed.contactTime)).near
    XCTAssertGreaterThan(p[.leftShoe].z-p[.rightShoe].z,0.33)
  }

  func testApproachDrivesUseBothWingsWithLegDriveAndAnAcrossBodyFinish() throws {
    for side in 0...1 {
      for backhand in [false,true] {
        let (poses,impact) = try frames(on:side,startX:4.1,aimX:backhand ? 2.1 : 5.4,short:true)
        let load = poses[impact-18], hit = poses[impact], finish = poses[impact+26]
        let facing: Float = side == 0 ? 1 : -1
        let shootingSide: Float = backhand ? -facing : facing
        let line = load[.rightShoulder]-load[.leftShoulder]
        XCTAssertGreaterThan(abs(atan2(-line.z*facing,line.x*facing)),1.1)
        XCTAssertGreaterThan(hit[.leftHip].y-load[.leftHip].y,0.075)
        func sideOfChest(_ pose: AthletePose) -> Float {
          (pose[.strings].x-(pose[.rightShoulder].x+pose[.leftShoulder].x)/2)*shootingSide
        }
        XCTAssertGreaterThan(sideOfChest(hit),0.68)
        XCTAssertLessThan(sideOfChest(finish),-0.12)
        XCTAssertGreaterThan(finish[.strings].y-hit[.strings].y,0.38)
      }
    }
  }

  func testDiagonalChangeCollectsTheTrailingFootThroughAMediumSpeedCut() {
    var game = PracticeEngine(settings:.init(local:true,surface:.hard))
    game.phase = .live
    game.players[0].pos = Vec(x:4.1,y:16.55)
    var motion = AthleteMotion()
    for (turn,target) in [Vec(x:0.2,y:15.1),Vec(x:7.6,y:15.2),Vec(x:3.2,y:21.5)].enumerated() {
      game.move(0,to:target)
      for frame in 0..<81 {
        game.updateFootwork(1/120)
        game.time += 1/120
        let p = motion.sample(game:game,side:0,hit:false,dt:1/120,reduceMotion:false)
        if turn == 2 && (12...23).contains(frame) {
          XCTAssertLessThan(simd_distance(p[.leftShoe],p[.rightShoe]),1.05)
        }
      }
    }
  }

  func testPlantedShoeTurnsContinuouslyThroughAReversalAndReplayScrub() throws {
    for side in 0...1 {
      func court(_ x: Double,_ y: Double) -> Vec {
        side == 0 ? Vec(x:x,y:y) : Vec(x:PracticeEngine.width-x,y:PracticeEngine.length-y)
      }
      var game = PracticeEngine(settings:.init(local:true,surface:.hard))
      game.phase = .live
      game.players[side].pos = court(4.1,16.55)
      var motion = AthleteMotion(), previous: AthletePose?
      for target in [court(4.3,24.9),court(5.3,22.2),court(7.7,16.5),court(7.0,24.6),court(1.4,22.7)] {
        game.move(side,to:target)
        for _ in 0..<81 {
          game.updateFootwork(1/120)
          game.time += 1/120
          let pose = motion.sample(game:game,side:side,hit:false,dt:1/120,reduceMotion:false)
          let heading = try XCTUnwrap(pose.soleHeading)
          if let previous, let last = previous.soleHeading {
            let mid = try XCTUnwrap(previous.blended(to:pose,by:0.5).soleHeading)
            for foot in 0...1 {
              XCTAssertLessThan(abs(heading[foot]-last[foot]),0.126)
              XCTAssertEqual(mid[foot],(heading[foot]+last[foot])*0.5,accuracy:0.001)
              XCTAssertLessThan(abs(pose.toePivotYaw[foot]-previous.toePivotYaw[foot]),0.068)
            }
          }
          previous = pose
        }
      }
    }
  }

  func testRollLimitPreservesTheBoneThroughExtensionAndReversal() {
    let root = SIMD3<Float>(0,1.1,0)
    let bind = SIMD3<Float>(0,-1,0)
    for hz in [24.0,60,96,120] {
      var roll = LimbRoll()
      for i in 0...Int(hz) {
        let t = Double(i)/hz
        let swing = simd_quatf(angle:Float(t)*1.6,axis:[1,0,0])
        let direction = swing.act(bind)
        let desired = simd_quatf(angle:i == 0 ? 0 : 2.4,axis:direction)*swing
        let end = root+direction*0.42
        let result = roll.follow(desired,from:root,to:end,time:t,speed:9)
        XCTAssertLessThan(simd_distance(root+result.act(bind)*0.42,end),0.00001)
        let expected = simd_quatf(angle:min(2.4,Float(t)*9),axis:direction)*swing
        XCTAssertEqual(abs(simd_dot(expected.vector,result.vector)),1,accuracy:0.00001)
        // A repeated frame must neither advance the roll nor depend on the
        // arbitrary sign used to encode the same rotation.
        let held = roll.follow(simd_quatf(vector:-desired.vector),from:root,to:end,time:t,speed:9)
        XCTAssertEqual(abs(simd_dot(held.vector,result.vector)),1,accuracy:0.00001)
      }
      let end = root+simd_quatf(angle:1.6,axis:[1,0,0]).act(bind)*0.42
      let neutral = simd_quatf(angle:1.6,axis:[1,0,0])
      let reversed = roll.follow(neutral,from:root,to:end,time:1-1/hz,speed:9)
      XCTAssertEqual((reversed*neutral.inverse).angle,2.4-Float(9/hz),accuracy:0.0001)
      let seek = roll.follow(neutral,from:root,to:end,time:0,speed:9)
      XCTAssertEqual(seek.vector,neutral.vector)
    }
  }

  func testDriveClearanceKeepsContactAndMirrorsBothHands() {
    XCTAssertEqual(AthleteModel.allCases.filter(\.needsDriveClearance).count,17)
    XCTAssertFalse(AthleteModel.sara.needsDriveClearance)
    XCTAssertFalse(AthleteModel.raul.needsDriveClearance)
    for support: Float in [0,0.5,1] {
      var p = AthletePose()
      p.supportGrip = support
      p[.grip] = [0.1,1.5,0]
      p[.strings] = p[.grip]+[0,0.49,0]
      p[.racketEdge] = p[.strings]+[0.132,0,0]
      let head = p[.grip]+[0,0.3,0]
      XCTAssertEqual(p.driveClearance(head:head,palm:p[.grip]),.zero)
      p.driveGuide = 1
      let correction = p.driveClearance(head:head,palm:p[.grip])
      XCTAssertGreaterThan(simd_length(correction),0.15)
      XCTAssertEqual(correction.y,0,accuracy:0.00001)
      XCTAssertEqual(p.driveClearance(head:head+[0,1,0],palm:p[.grip]),.zero)
      let mirror = SIMD3<Float>(-1,1,1)
      let left = p.reflectedForLeftHand(across:0)
      let mirrored = left.driveClearance(head:head*mirror,palm:left[.leftHand])
      XCTAssertLessThan(simd_distance(mirrored,correction*mirror),0.00001)
      p.contactWeight = 1
      XCTAssertEqual(p.driveClearance(head:head,palm:p[.grip]),.zero)
    }
  }

  func testLowStretchCarriesTheKneeAcrossAReversingGuide() {
    for length: Float in [0.39,0.43,0.46] {
      let leg = LimbGeometry(upper:length,lower:length)
      let hip = SIMD3<Float>(0,0.32,0), ankle = SIMD3<Float>(0.36,0.12,0)
      for hz in [30.0,60.0,80.0,120.0] {
        var bend = LimbBend()
        var last: SIMD3<Float>?
        for tick in 0...12 {
          let pole = SIMD3<Float>(0,0,tick < 6 ? -1 : 1)
          let target = leg.hinge(from:hip,to:ankle,guide:hip+pole,fallback:pole)
          let knee = bend.follow(target,shoulder:hip,wrist:ankle,time:Double(tick)/hz,
                                 floor:0.106,outward:pole,speed:5.4/length,floorEase:0.16*length)
          if let last { XCTAssertLessThan(simd_distance(knee,last),6/Float(hz)) }
          XCTAssertGreaterThanOrEqual(knee.y,0.10599)
          XCTAssertEqual(simd_distance(hip,knee),length,accuracy:0.00001)
          XCTAssertEqual(simd_distance(ankle,knee),length,accuracy:0.00001)
          last = knee
        }
      }
    }
  }

  func testDiveClearancePreservesReachAndReleasesBeforeTheBrace() {
    for sign: Float in [-1,1] {
      let torso = simd_normalize(SIMD3<Float>(0.8*sign,0.10,-0.6))
      let hip = SIMD3<Float>(2,0.43,4)
      let reach: Float = 0.69
      let head = hip+torso*reach
      func adjusted(_ grip: SIMD3<Float>, _ weight: Float, _ brace: Float) -> SIMD3<Float> {
        LimbGeometry.divePosture(torso,hip:hip,headReach:reach,grip:grip,weight:weight,brace:brace)
      }
      XCTAssertEqual(adjusted(head,0,0),torso)
      XCTAssertEqual(adjusted(head,1,1),torso)
      XCTAssertEqual(adjusted(head+torso,1,0),torso)
      for lateral: Float in [-0.08,0,0.08] {
        let grip = head+SIMD3<Float>(lateral,0.04,0)
        let lifted = adjusted(grip,1,0.1)
        XCTAssertEqual(simd_length(lifted),1,accuracy:0.00001)
        XCTAssertGreaterThan(simd_distance(hip+lifted*reach,grip),0.17)
      }
    }
  }

  func testKneeStartsClearingTheFloorBeforeADeepSlide() {
    for length: Float in [0.39,0.44,0.47] {
      let chain = LimbGeometry(upper:length,lower:length)
      let floor: Float = 0.106
      var bend = LimbBend()
      var previous: SIMD3<Float>?
      let radius = sqrt(length*length-0.30*0.30)
      for tick in 0...40 {
        let y = floor+radius+0.10-Float(tick)*0.005
        let hip = SIMD3<Float>(0,y,0), ankle = hip+[0.60,0,0]
        let reference = chain.hinge(from:hip,to:ankle,guide:hip+[0,-1,0],fallback:[0,0,1])
        let knee = bend.follow(reference,shoulder:hip,wrist:ankle,time:Double(tick)/120,
                               floor:floor,outward:[0,0,1],floorEase:0.16*length)
        XCTAssertGreaterThanOrEqual(knee.y,floor-0.00001)
        XCTAssertEqual(simd_distance(knee,hip),length,accuracy:0.00001)
        XCTAssertEqual(simd_distance(knee,ankle),length,accuracy:0.00001)
        if tick == 18 { XCTAssertGreaterThan(abs(knee.z),0.04) }
        if let previous { XCTAssertLessThan(simd_distance(knee,previous),0.016) }
        previous = knee
      }
    }
  }

  func testBentElbowKeepsItsPlaneWhenTheWristPassesTheBody() {
    let chain = LimbGeometry(upper:0.32,lower:0.28)
    let shoulder = SIMD3<Float>(0,1.35,0)
    for hz in [30.0,60.0,120.0] {
      var bend = LimbBend(), previous = SIMD3<Float>.zero
      for i in 0..<Int(hz/2) {
        let t = Double(i)/hz
        let wrist = shoulder+SIMD3<Float>(0.18+0.18*Float(t),-0.30,-0.12)
        // At this wrist orientation two very different elbows can hold the same handle.
        let pole = SIMD3<Float>(i < 3 ? -1 : 1,0,-0.1)
        let wanted = chain.hinge(from:shoulder,to:wrist,guide:shoulder+pole,fallback:pole)
        let e = bend.follow(wanted,shoulder:shoulder,wrist:wrist,time:t)
        XCTAssertEqual(simd_distance(e,shoulder),chain.upper,accuracy:0.0001)
        XCTAssertEqual(simd_distance(e,wrist),chain.lower,accuracy:0.0001)
        if i > 0 { XCTAssertLessThan(simd_distance(e,previous),Float(5.0/hz)) }
        let held = bend.follow(wanted,shoulder:shoulder,wrist:wrist,time:t)
        XCTAssertLessThan(simd_distance(e,held),0.00005)
        previous = e
      }
      let earlier = Double(Int(hz/2)-2)/hz
      let lastWrist = shoulder+SIMD3<Float>(0.18+0.18*Float(earlier),-0.30,-0.12)
      let alternate = chain.hinge(from:shoulder,to:lastWrist,guide:shoulder+[-1,0,0],fallback:[-1,0,0])
      let backward = bend.follow(alternate,shoulder:shoulder,wrist:lastWrist,time:earlier)
      XCTAssertLessThan(simd_distance(previous,backward),Float(5.0/hz))
      let wrist = shoulder+SIMD3<Float>(0.28,-0.30,-0.12)
      let target = chain.hinge(from:shoulder,to:wrist,guide:shoulder+[1,0,0],fallback:[1,0,0])
      XCTAssertLessThan(simd_distance(bend.follow(target,shoulder:shoulder,wrist:wrist,time:2),target),0.00001)
    }
  }

  func testKneeAngleRetargetsToUnequalAvatarBones() {
    for limb in [LimbGeometry(upper:0.406,lower:0.415),LimbGeometry(upper:0.444,lower:0.464)] {
      for degrees in [18,38,70,104] {
        let theta = Float(degrees) * .pi/180
        let span = limb.span(matching:[0,-1,0],lowerRay:[0,-cos(theta),sin(theta)])
        let socket = SIMD3<Float>(0,span,0), ankle = SIMD3<Float>.zero
        let knee = limb.hinge(from:socket,to:ankle,guide:[0,span/2,-0.36],fallback:[0,0,-1])
        let measured = acos(simd_dot(simd_normalize(knee-socket),simd_normalize(ankle-knee)))
        XCTAssertEqual(measured,theta,accuracy:0.002)
        XCTAssertEqual(simd_distance(socket,knee),limb.upper,accuracy:0.0001)
        XCTAssertEqual(simd_distance(knee,ankle),limb.lower,accuracy:0.0001)
      }
    }
  }
}
