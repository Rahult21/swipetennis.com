import XCTest
import simd
@testable import TennisCore

final class PointReplayTests: XCTestCase {
  private let tick = PointReplay.tick

  func testSaraSwingGuidesReleaseAtImpactAndAsTheBackhandOpens() {
    XCTAssertEqual(SaraCourtMotion.forehand(at:-0.2).preparation,1)
    XCTAssertEqual(SaraCourtMotion.forehand(at:0.2).finish,1)
    XCTAssertEqual(SaraCourtMotion.forehand(at:0.45).finish,0)
    for ms in -50...40 {
      let guide = SaraCourtMotion.forehand(at:Float(ms)/1000)
      XCTAssertEqual(guide.preparation,0)
      XCTAssertEqual(guide.finish,0)
    }
    func speed(_ grip: Float, _ contact: Float, _ finish: Float) -> Float {
      SaraCourtMotion.bendSpeed(46,upper:0.30,finish:finish,engagement:grip,contact:contact)
    }
    XCTAssertEqual(speed(1,1,0),46)
    XCTAssertEqual(speed(0,0,0),46)
    XCTAssertGreaterThan(speed(0.5,0,0),speed(1,0,0))
    XCTAssertEqual(speed(1,0,1)*0.30,2.5,accuracy:0.00001)
  }

  func testSaraHairAndHemSettleAcrossFrameRates() {
    let target = SIMD2<Float>(0.46,-0.24)
    let skirt = SIMD3<Float>(0.04,-0.06,0.26)
    let hairStep = SaraCourtMotion.follow(.zero,velocity:.zero,target:target,rate:14,dt:0.5)
    let hemStep = SaraCourtMotion.follow(.zero,velocity:.zero,target:skirt,rate:12,dt:0.5)
    for fps in [30,60,120] {
      var hair = SIMD2<Float>.zero, velocity = SIMD2<Float>.zero
      var hem = SIMD3<Float>.zero, drift = SIMD3<Float>.zero
      let dt = 1/Float(fps)
      for _ in 0..<(fps/2) {
        (hair,velocity) = SaraCourtMotion.follow(hair,velocity:velocity,target:target,rate:14,dt:dt)
        (hem,drift) = SaraCourtMotion.follow(hem,velocity:drift,target:skirt,rate:12,dt:dt)
        let tip = SaraCourtMotion.tipLag(velocity:velocity)
        XCTAssertLessThanOrEqual(simd_length(tip),0.090001)
        XCTAssertLessThanOrEqual(simd_dot(velocity,tip),0)
      }
      XCTAssertLessThan(simd_distance(hair,hairStep.0),0.00001)
      XCTAssertLessThan(simd_distance(velocity,hairStep.1),0.00001)
      XCTAssertLessThan(simd_distance(hem,hemStep.0),0.00001)
      XCTAssertLessThan(simd_distance(drift,hemStep.1),0.00001)
    }
  }

  func testSaraReplayMirrorsAndInterpolatesHairWithoutMovingTheGrip() {
    var a = AthletePose()
    a[.grip] = [0.2,1.1,0.3]
    a.hairTipLag = [-0.06,0.02]
    var b = a
    b.hairTipLag = [0.02,0.04]
    let mid = a.blended(to:b,by:0.5)
    XCTAssertEqual(mid[.grip],a[.grip])
    XCTAssertEqual(mid.hairTipLag.x,-0.02,accuracy:0.000001)
    XCTAssertEqual(mid.hairTipLag.y,0.03,accuracy:0.000001)
    let left = mid.reflectedForLeftHand(across:0)
    XCTAssertEqual(left.hairTipLag,[-mid.hairTipLag.x,mid.hairTipLag.y])
  }

  func testFinalHandshakeStartsAtMidcourtAndStaggersThePlayersAtHalfTheBaselineTime() throws {
    let baseline = MatchHandshake(starts: [
      Vec(x:PracticeEngine.width/2,y:PracticeEngine.length),
      Vec(x:PracticeEngine.width/2,y:0)
    ], ball:.zero)
    func centers(_ frame: RallyFrame) -> [Vec] {
      [frame.near,frame.far].map { (($0[.leftHip]+$0[.rightHip])*0.5).courtPosition }
    }

    for (positions, first) in [
      ([Vec(x:2,y:15),Vec(x:6,y:1)],0),
      ([Vec(x:2,y:22),Vec(x:6,y:9)],1)
    ] {
      var replay = PointReplay()
      replay.appendHandshake(from:positions)
      let walk = try XCTUnwrap(replay.handshake)
      XCTAssertEqual(walk.arrival,baseline.arrival/2,accuracy:0.002)
      XCTAssertGreaterThan(walk.starts[1].x-walk.starts[0].x,1)
      for (side, start) in walk.starts.enumerated() {
        let depth = (start.y-PracticeEngine.net)*(side == 0 ? 1 : -1)
        XCTAssertGreaterThan(depth,4)
        XCTAssertLessThan(depth,7)
      }
      let early = centers(walk.frame(at:1)), late = centers(walk.frame(at:2))
      XCTAssertGreaterThan(early[first].distance(to:late[first]),early[1-first].distance(to:late[1-first]))
      let waiting = centers(walk.frame(at:walk.arrival-0.30))
      let arrived = centers(walk.frame(at:walk.arrival))
      XCTAssertLessThan(waiting[first].distance(to:arrived[first]),0.001)
      XCTAssertGreaterThan(waiting[1-first].distance(to:arrived[1-first]),0.08)
    }
  }

  func testEachNewContactSignalsOnceIncludingAHitBetweenTicks() {
    var game = PracticeEngine(settings:.init())
    game.phase = .live
    var performance = CourtPerformance(game:game)
    let aim = Vec(x:3,y:8)
    XCTAssertFalse(performance.update(game:game,dt:PointReplay.tick))
    for (side, stroke) in [(0,TennisStrokeStyle.serve),(1,.groundstroke),(0,.volley),(1,.overhead)] {
      game.launch(side,aim:aim,kind:.line,serve:stroke == .serve,stroke:stroke)
      XCTAssertTrue(performance.update(game:game,dt:PointReplay.tick))
      game.bounceSerial += 1
      XCTAssertFalse(performance.update(game:game,dt:PointReplay.tick))
    }
    var restored = CourtPerformance(game:game)
    XCTAssertFalse(restored.update(game:game,dt:PointReplay.tick))
    XCTAssertEqual(performance.replay.strikes.count,4)
  }

  func testInsideOutForehandUsesRunaroundGeometryOnBothEndsAndHands() throws {
    for side in 0...1 {
      for model in [AthleteModel.iconPlayer, .mara] {
        let direction = (side == 0) != model.leftHanded ? 1.0 : -1.0
        let middle = PracticeEngine.width / 2
        for (runaround, crosses, racketSide, volley, tap) in [
          (true, true, true, false, false), (true, false, true, false, false),
          (true, true, false, false, false), (true, true, true, true, false),
          (true, true, true, false, true), (false, true, true, false, false),
        ] {
          var game = PracticeEngine(settings: .init(local: true, allCourtTraining: false))
          game.playerModels = [model, model]
          game.phase = .live
          let x = middle - direction * (runaround ? 1.42 : -1.42)
          let y = side == 0 ? 22.2 : PracticeEngine.length - 22.2
          let landing = Vec(x: x, y: y + (side == 0 ? -1.83 : 1.83))
          let farX = middle + direction * ((crosses == runaround) ? 2.2 : -2.2)
          let aim = Vec(x: farX, y: side == 0 ? 2.0 : PracticeEngine.length - 2.0)
          game.players[1-side].pos.x = x
          game.players[side].pos = Vec(x: x + (racketSide ? -direction : direction) * 0.48, y: y)
          game.launch(1-side, aim: landing, kind: .cross)
          game.flight!.elapsed = game.flight!.time(at: 1)
          game.players[side].aim = aim
          game.players[side].swipeDepth = 2
          if tap { game.players[side].tappedLanding = aim }
          var motion = CourtPerformance(game: game)
          game.returnBall(side, volley: volley, timing: .clean, random: { 0.8 })
          XCTAssertTrue(motion.update(game: game, dt: tick))
          let flight = try XCTUnwrap(game.flight)
          let insideOut = runaround && crosses && racketSide && !volley && !tap
          XCTAssertEqual(flight.insideOutForehand == true, insideOut)
          XCTAssertNil(flight.timedInsideOut)
          XCTAssertEqual(flight.racketContactGain, 1)
          XCTAssertEqual(motion.replay.strikes.last?.gain, flight.racketContactGain)
          let reloaded = try JSONDecoder().decode(BallFlight.self, from: JSONEncoder().encode(flight))
          XCTAssertEqual(reloaded.racketContactGain, flight.racketContactGain)
        }
      }
    }
  }

  func testOnlyEarlyCleanInsideOutAddsTwentyPercentPaceAndSound() throws {
    var game = PracticeEngine(settings: .init(local:true, surface:.hard, allCourtTraining:false))
    game.playerModels = [.raul,.raul]
    game.phase = .live
    game.players[1].pos = Vec(x:7,y:0)
    game.launch(0,aim:Vec(x:7,y:2),kind:.cross)
    let white = try XCTUnwrap(game.recoveryGuide(0))
    game.recoverFromRing(0)
    game.players[0].pos = white
    let outgoing = try XCTUnwrap(game.flight)
    game.flight?.elapsed = outgoing.time(at:1)
    game.launch(1,aim:Vec(x:2.65,y:22.15),kind:.cross)
    let incoming = try XCTUnwrap(game.flight)
    XCTAssertEqual(incoming.receiverResetAtWhite,true)
    let mark = game.intercept(0)
    let stance = game.forehandFootworkTarget(0,incoming:incoming,toward:mark)
    XCTAssertLessThan(stance.x,mark.x-0.15)
    let window = try XCTUnwrap(BallContactWindow.groundstroke(flight:incoming,player:stance))
    game.players[0].pos = stance
    game.players[0].destination = stance
    game.players[0].velocity = .zero
    game.players[0].settled = 0.25
    let impact = (window.entry+window.exit)/2
    game.flight?.elapsed = incoming.time(at:impact)
    game.ball = incoming.worldBall(at:impact).courtPosition
    game.choose(0,.cross)
    var rushed = game
    rushed.players[0].settled = 0.17
    rushed.returnBall(0,volley:false,timing:.clean,random:{ 0.99 })
    var late = game
    late.returnBall(0,volley:false,timing:.slightlyLate,random:{ 0.99 })
    XCTAssertNil(late.flight?.timedInsideOut)
    var motion = CourtPerformance(game:game)
    var withoutRecovery = game
    withoutRecovery.flight?.receiverResetAtWhite = nil
    game.returnBall(0,volley:false,timing:.clean,random:{ 0.99 })
    withoutRecovery.returnBall(0,volley:false,timing:.clean,random:{ 0.99 })
    let boosted = try XCTUnwrap(game.flight)
    let normal = try XCTUnwrap(rushed.flight)
    XCTAssertTrue(motion.update(game:game,dt:tick))
    XCTAssertEqual(motion.replay.strikes.last?.gain,1.2)
    XCTAssertEqual(withoutRecovery.flight?.timedInsideOut,true)
    XCTAssertNil(normal.timedInsideOut)
    XCTAssertEqual(normal.insideOutForehand,true)
    XCTAssertEqual(normal.racketContactGain,1)
    XCTAssertEqual(boosted.timedInsideOut,true)
    let saved = try JSONDecoder().decode(BallFlight.self,from:JSONEncoder().encode(boosted))
    XCTAssertEqual(saved.racketContactGain,1.2)
    game.end(0,reason:"Winner",tip:"",random:{0.9})
    XCTAssertEqual(game.pointResolution?.highlightOvation,true)
    XCTAssertTrue(game.qualifiesForReplay(viewer:0))
    XCTAssertTrue(game.qualifiesForReplay(viewer:1))
    withoutRecovery.end(1,reason:"Lost",tip:"",random:{0.9})
    XCTAssertNil(withoutRecovery.pointResolution?.highlightOvation)
    XCTAssertNil(boosted.fault)
    XCTAssertEqual(boosted.rallyDriveStance,.forehand)
    XCTAssertEqual(boosted.insideOutForehand,true)
    XCTAssertEqual(normal.time(at:0.8)/boosted.time(at:0.8),1.2,accuracy:0.000001)
  }

  func testInsideOutSwipeAddsHipRotationAndKeepsStringContact() throws {
    func recording(swipeX: Double) -> PointReplay {
      var game = PracticeEngine(settings: .init(local: true, surface: .hard, allCourtTraining: false))
      game.playerModels = [.iconPlayer, .man]
      game.phase = .live
      game.players[0].pos = Vec(x: 2.05, y: 22.6)
      game.players[1].pos = Vec(x: 2.60, y: 1)
      for side in 0...1 { game.players[side].destination = game.players[side].pos }
      game.launch(1, aim: Vec(x: 2.60, y: 20.85), kind: .cross)
      game.selectShotSwipe(Vec(x: swipeX, y: -120), side: 0)
      var motion = CourtPerformance(game: game)
      for _ in 0..<300 {
        game.step(PointReplay.tick, random: { 0.8 })
        motion.update(game: game, dt: tick)
        if let impact = motion.replay.strikes.first(where: { $0.hitter == 0 }),
           motion.replay.duration >= impact.time + 0.45 { break }
      }
      return motion.replay
    }

    let insideOut = recording(swipeX: 76)
    let insideIn = recording(swipeX: -76)
    let across = try XCTUnwrap(insideOut.strikes.first(where: { $0.hitter == 0 }))
    let line = try XCTUnwrap(insideIn.strikes.first(where: { $0.hitter == 0 }))
    XCTAssertEqual(across.gain, 1)
    XCTAssertEqual(line.gain, 1)
    let hit = try XCTUnwrap(insideOut.frame(at: across.time))
    XCTAssertLessThan(simd_distance(hit.near[.strings], hit.ball), 0.002)

    func hipRange(_ recording: PointReplay, contact: Double) throws -> Float {
      let yaw = try stride(from: -0.34, through: 0.22, by: tick).map { offset in
        let p = try XCTUnwrap(recording.frame(at: contact + offset)).near
        let belt = p[.rightHip] - p[.leftHip]
        return atan2(-belt.z, belt.x)
      }
      return yaw.max()! - yaw.min()!
    }
    let acrossTurn = try hipRange(insideOut, contact: across.time)
    let lineTurn = try hipRange(insideIn, contact: line.time)
    XCTAssertEqual(acrossTurn / lineTurn, 1.2, accuracy: 0.12)
  }

  func testReplayBlendsBentLimbsWithoutShorteningBonesOrMovingTheGrip() {
    var before = AthletePose(), after = AthletePose()
    for (root, middle, end) in [(BodyJoint.leftHip,BodyJoint.leftKnee,BodyJoint.leftShoe),
                                (.rightHip,.rightKnee,.rightShoe),(.leftShoulder,.leftElbow,.leftHand),
                                (.rightShoulder,.rightElbow,.grip)] {
      let x: Float = root == .leftHip || root == .leftShoulder ? -0.2 : 0.2
      let start = CourtPoint3D(x,root == .leftHip || root == .rightHip ? 1 : 1.5,0)
      before[root] = start; after[root] = start
      before[end] = start+[0,-0.6,0]; after[end] = before[end]
      before[middle] = start+[0.20,-0.30,0]
      after[middle] = start+[0,-0.30,0.20]
    }
    let halfway = before.blended(to:after,by:0.5)
    for (root, middle, end) in [(BodyJoint.leftHip,BodyJoint.leftKnee,BodyJoint.leftShoe),
                                (.rightHip,.rightKnee,.rightShoe),(.leftShoulder,.leftElbow,.leftHand),
                                (.rightShoulder,.rightElbow,.grip)] {
      XCTAssertEqual(halfway[end],before[end])
      XCTAssertEqual(simd_distance(halfway[root],halfway[middle]),simd_distance(before[root],before[middle]),accuracy:0.00001)
      XCTAssertEqual(simd_distance(halfway[end],halfway[middle]),simd_distance(before[end],before[middle]),accuracy:0.00001)
    }
  }

  func testStrokeCameraFramesTheWholeRecordedSwingInBothOrientations() throws {
    for stroke in [StudioStroke.serve,.forehand,.backhand,.volley] {
      let clip = try XCTUnwrap(StrokeStudioClip(stroke)).recording.winningShot(for:0)
      let shot = try XCTUnwrap(ReplayStrokeCamera(clip))
      let hit = try XCTUnwrap(clip.strikes.last)
      for aspect: Float in [0.48,2.17] {
        let lens = shot.frame(aspect:aspect)
        for time in stride(from:0.0,through:min(clip.duration,shot.cutToCourt),by:1.0/90) {
          let p = try XCTUnwrap(clip.frame(at:time)).near
          for point in [p[.head]+[0,0.15,0],p[.leftShoe],p[.rightShoe],p[.leftHand],
                        p[.strings]+(p[.strings]-p[.grip])*0.42,p[.racketEdge]] {
            let screen = lens.projected(point,aspect:aspect)
            XCTAssertLessThan(max(abs(screen.x),abs(screen.y)),0.99)
          }
        }
        let p = try XCTUnwrap(clip.frame(at:hit.time)).near
        XCTAssertGreaterThan(lens.projected(p[.head],aspect:aspect).y-lens.projected(p[.rightShoe],aspect:aspect).y,0.40)
      }
    }
  }

  func testServeReplayKeepsTheHittingArmOutsideTheBodyAndShowsTheLanding() throws {
    let clip = try XCTUnwrap(StrokeStudioClip(.serve))
    let shot = try XCTUnwrap(ReplayStrokeCamera(clip.recording))
    XCTAssertGreaterThan(shot.cutToCourt-clip.impact,0.55)
    for offset in stride(from:-0.52,through:-0.25,by:PointReplay.tick/2) {
      let p = try XCTUnwrap(clip.frame(clip.contactTime+offset)).near
      let across = p[.rightShoulder]-p[.leftShoulder]
      let lateral = simd_normalize(SIMD3<Float>(across.x,0,across.z))
      XCTAssertGreaterThan(simd_dot(p[.grip]-p[.rightShoulder],lateral),0.045)
    }
    for aspect: Float in [0.48,2.17] {
      let camera = shot.frame(aspect:aspect)
      XCTAssertLessThan(camera.eye.x,camera.target.x)
      let p = try XCTUnwrap(clip.frame(clip.contactTime)).near
      let head = camera.projected(p[.head],aspect:aspect)
      let elbow = camera.projected(p[.rightElbow],aspect:aspect)-head
      let hand = camera.projected(p[.grip],aspect:aspect)-head
      let arm = hand-elbow
      let closest = elbow+arm*max(0,min(1,-simd_dot(elbow,arm)/simd_length_squared(arm)))
      XCTAssertGreaterThan(simd_length(closest),0.05)
    }
  }

  func testLowGroundstrokesKeepTheLegsLoadedThroughContact() throws {
    for shot in [StudioStroke.forehand,.backhand] {
      let clip = try XCTUnwrap(StrokeStudioClip(shot))
      let impact = try XCTUnwrap(clip.frame(clip.contactTime)).near
      let finish = try XCTUnwrap(clip.frame(clip.contactTime+0.15)).near
      XCTAssertLessThan(impact[.strings].y,0.70)
      let thigh = simd_normalize(impact[.rightHip]-impact[.rightKnee])
      let shin = simd_normalize(impact[.rightShoe]-impact[.rightKnee])
      let kneeFlexion = Float.pi-acos(min(1,max(-1,simd_dot(thigh,shin))))
      XCTAssertGreaterThan(kneeFlexion,Float.pi/6)
      XCTAssertGreaterThan(finish[.rightHip].y-impact[.rightHip].y,0.06)
    }
  }

  func testRunCadenceAndSupportsThroughAcceleration() throws {
    XCTAssertNotNil(RunningStride.sample(phase:0.5))
    for facing: Float in [-1,1] { for heading: Float in [-1.56,0,0.72,1.56] {
      var feet = CourtFootwork(), center = CourtPoint3D.zero
      let direction = CourtPoint3D(sin(heading)*facing,0,-cos(heading)*facing)
      let dt = Float(tick)
      feet.advance(centre:center,velocity:.zero,destination:center,facing:facing,strideBias:.zero,dt:0)
      var steps = 0, airborne = 0, supported = 0
      for i in 0..<360 {
        let speed: Float = min(9,Float(i)*dt*12)
        let previous = feet.left
        center += direction*speed*dt
        feet.advance(centre:center,velocity:direction*speed,destination:center+direction*3,
                     facing:facing,strideBias:.zero,dt:dt)
        if i >= 120 {
          if previous.y > 0.015 && feet.left.y <= 0.015 { steps += 1 }
          if feet.left.y < 0.0005 && previous.y < 0.0005 {
            XCTAssertLessThan(simd_distance(feet.left,previous),0.003)
            supported += 1
          }
          if min(feet.left.y,feet.right.y)>0.035 { airborne += 1 }
        }
      }
      XCTAssertTrue((4...6).contains(steps))
      XCTAssertGreaterThan(supported,35)
      XCTAssertGreaterThan(airborne,20)
    } }
  }

  func testFreeWristTravelsContinuouslyAtReplaySamplingRate() throws {
    for stroke in StudioStroke.allCases {
      let clip = try XCTUnwrap(StrokeStudioClip(stroke))
      var prior = try XCTUnwrap(clip.frame(0)).near
      for t in stride(from:tick,to:clip.duration,by:tick) {
        let next = try XCTUnwrap(clip.frame(t)).near
        XCTAssertLessThan(simd_distance(next[.leftHand],prior[.leftHand]),0.13,
                          "\(stroke.rawValue) free wrist jumped at \(t)")
        if stroke == .serve { XCTAssertLessThan(simd_distance(next[.grip],prior[.grip]),0.16) }
        prior = next
      }
    }
  }

  func testAPlantedShoeStaysOnCourtDuringRunsAndAdjustmentSteps() {
    for facing: Float in [-1, 1] {
      var feet = CourtFootwork()
      var centre = CourtPoint3D(2, 0, 2)
      var liftedLeft = false, liftedRight = false
      let velocity = CourtPoint3D(1.35 * facing,0,2.4 * facing)
      feet.advance(centre: centre, velocity: .zero, destination: centre,
        facing: facing, strideBias: .zero, dt: 0)
      for frame in 0..<300 {
        let moving = frame < 180
        let left = feet.left, right = feet.right
        if moving { centre += velocity * Float(tick) }
        feet.advance(centre: centre, velocity: moving ? velocity : .zero,
          destination: moving ? centre + velocity : centre,
          facing: facing, strideBias: .zero, dt: Float(tick))
        XCTAssertTrue((feet.left == left && feet.left.y == 0) || (feet.right == right && feet.right.y == 0))
        liftedLeft = liftedLeft || feet.left.y > 0.08
        liftedRight = liftedRight || feet.right.y > 0.08
      }
      XCTAssertTrue(liftedLeft && liftedRight)
      XCTAssertEqual(feet.left.y, 0)
      XCTAssertEqual(feet.right.y, 0)
      XCTAssertLessThan(simd_distance(centre, (feet.left + feet.right) / 2), 0.17)
    }
  }

  func testApproachAndVolleyReplayRetainsBothRacketsAtEveryActualImpact() throws {
    var game = PracticeEngine(settings: .init())
    game.phase = .live
    game.players[0].pos = Vec(x: 2, y: 23.4)
    game.players[1].pos = Vec(x: 6.23, y: -0.8)
    for i in 0...1 { game.players[i].destination = game.players[i].pos }
    var motion = CourtPerformance(game: game)
    game.launch(1, aim: Vec(x: 2.35, y: 22.3), kind: .cross)
    motion.update(game: game, dt: tick)
    game.choose(0, .line)
    game.apply(.guidedMove(.receive), side: 0)
    for _ in 0..<2400 where game.phase == .live && game.contactSerial < 4 {
      let previous = try XCTUnwrap(game.flight)
      let serial = game.contactSerial
      game.step(tick, random: { 0.99 })
      motion.update(game: game, dt: tick)
      if serial != game.contactSerial {
        let impact = try XCTUnwrap(game.flight?.strikeOrigin)
        var incoming = previous
        incoming.elapsed += tick
        XCTAssertLessThan(simd_distance(impact, incoming.worldBall(at: incoming.progress)), 0.00001)
        if game.contactSerial == 2 {
          XCTAssertFalse(game.followingApproach[0])
          game.swipeCourt(0, delta: Vec(x: 0, y: -2))
          XCTAssertTrue(game.followingApproach[0])
        }
        if game.contactSerial == 3 { game.apply(.guidedMove(.receive), side: 0) }
      }
    }
    let clip = motion.replay
    XCTAssertTrue(clip.canPlay)
    XCTAssertEqual(game.flight?.stroke, .volley)
    XCTAssertEqual(clip.strikes.map(\.hitter), [1, 0, 1, 0])
    for hit in clip.strikes {
      let frame = try XCTUnwrap(clip.frame(at: hit.time))
      let athlete = hit.hitter == 0 ? frame.near : frame.far
      XCTAssertLessThan(simd_distance(frame.ball, hit.point), 0.00001)
      XCTAssertLessThan(simd_distance(athlete[.strings], frame.ball), 0.00001)
    }
    let penultimate = try XCTUnwrap(clip.strikes.dropLast().last)
    XCTAssertEqual(clip.opening, max(0, penultimate.time - 0.65))
    var ending = clip.finishingShot
    XCTAssertEqual(ending.strikes.map(\.hitter), [0])
    XCTAssertLessThanOrEqual(try XCTUnwrap(ending.strikes.last?.time), 0.55 + tick)
    XCTAssertEqual(ending.frames.last?.ball, clip.frames.last?.ball)
    ending.appendHandshake()
    let arrival = try XCTUnwrap(ending.ceremonyStart) + (try XCTUnwrap(ending.handshake)).arrival
    let shake = try XCTUnwrap(ending.frame(at:arrival+0.55))
    let release = try XCTUnwrap(ending.frame(at:arrival+1.65))
    XCTAssertGreaterThan(simd_distance(release.near[.grip],release.far[.grip]),0.5)
    XCTAssertLessThan(simd_distance(shake.near[.grip], shake.far[.grip]), 0.002)
    let recorded = clip.frames[45], next = clip.frames[46]
    let halfway = try XCTUnwrap(clip.frame(at: 45 * tick + tick * PointReplay.speed))
    XCTAssertLessThan(simd_distance(halfway.ball, (recorded.ball + next.ball) / 2), 0.00001)
    XCTAssertEqual(game.tactics[0].volleys, 1)
  }

  func testForehandStartsAtTheHipsAndFinishesAcrossTheBody() throws {
    try checkForehandStartsAtTheHipsAndFinishesAcrossTheBody(models:nil)
    try checkForehandStartsAtTheHipsAndFinishesAcrossTheBody(models:[.sara,.raul])
  }

  private func checkForehandStartsAtTheHipsAndFinishesAcrossTheBody(models: [AthleteModel]?) throws {
    var game = PracticeEngine(settings: .init(local: true))
    if let models { game.playerModels = models }
    game.phase = .live
    game.players[0].pos = Vec(x: 2.0, y: 23.4)
    game.players[0].destination = game.players[0].pos
    var motion = CourtPerformance(game: game)
    game.launch(1, aim: Vec(x: 2.55, y: 23.4-PracticeEngine.bounceSpacing), kind: .cross)
    motion.update(game: game, dt: tick)
    for _ in 0..<600 {
      game.step(tick, random: { 0.99 })
      motion.update(game: game, dt: tick)
      if motion.replay.strikes.count == 2, (game.flight?.elapsed ?? 0) > 0.25 { break }
    }
    let clip = motion.replay
    let hit = try XCTUnwrap(clip.strikes.first(where: { $0.hitter == 0 }))
    func pose(_ relative: Double) throws -> AthletePose {
      try XCTUnwrap(clip.frame(at: hit.time + relative)).near
    }
    func rotation(_ p: AthletePose, _ right: BodyJoint, _ left: BodyJoint) -> Float {
      let axis = p[right] - p[left]
      return atan2(-axis.z, axis.x)
    }
    let loaded = try pose(-0.17), uncoiling = try pose(-0.10), finish = try pose(0.22)
    let waiting = try pose(-0.45), contact = try pose(0)
    XCTAssertGreaterThan(waiting[.leftHip].y - loaded[.leftHip].y, 0.13)
    XCTAssertGreaterThan(contact[.leftHip].y - loaded[.leftHip].y, 0.11)
    // Compare recovery with the upright stance before the adjustment step.
    XCTAssertEqual(finish[.leftHip].y, try pose(-0.70)[.leftHip].y, accuracy: 0.03)
    let upright = clip.frames.filter { $0.near[.leftHip].y >= waiting[.leftHip].y - 0.04 }
    XCTAssertGreaterThan(Double(upright.count) / Double(clip.frames.count), 0.75)
    XCTAssertGreaterThan(contact.heelPitch, loaded.heelPitch + 0.10)
    XCTAssertGreaterThan(finish[.strings].y, loaded[.strings].y)
    XCTAssertGreaterThan(rotation(uncoiling, .rightHip, .leftHip) - rotation(loaded, .rightHip, .leftHip), 0.1)
    let shouldersAtLoad = rotation(loaded,.rightShoulder,.leftShoulder)
    XCTAssertLessThan(shouldersAtLoad,-1.48) // Close to parallel to the singles sideline.
    let hipsOpening = rotation(uncoiling,.rightHip,.leftHip)-rotation(loaded,.rightHip,.leftHip)
    let shouldersOpening = rotation(uncoiling,.rightShoulder,.leftShoulder)-shouldersAtLoad
    XCTAssertGreaterThan(shouldersOpening,0.08)
    XCTAssertGreaterThan(hipsOpening,shouldersOpening)
    XCTAssertGreaterThan(loaded[.strings].x, loaded[.rightShoulder].x)
    XCTAssertLessThan(finish[.strings].x, finish[.leftShoulder].x)
    XCTAssertGreaterThan(finish[.strings].y, hit.point.y)
  }

  func testForehandWrapCarriesTheHandContinuouslyPastTheShoulder() throws {
    let clip = try XCTUnwrap(StrokeStudioClip(.forehand))
    var previous: CourtPoint3D?
    for tick in 4...38 {
      let pose = try XCTUnwrap(clip.frame(clip.contactTime+Double(tick)*PointReplay.tick)).near
      let wrist = pose[.grip]-pose[.rightShoulder]
      if let previous { XCTAssertLessThan(simd_distance(wrist,previous),0.105,"Follow-through frame \(tick)") }
      previous = wrist
    }
  }

  func testBothForehandsSetTheElbowHighDropTheHeadAndWrapAfterExtension() throws {
    for side in 0...1 {
      let sign: Float = side == 0 ? 1 : -1
      var game = PracticeEngine(settings:.init(local:true,surface:.hard,allCourtTraining:false))
      game.phase = .live
      game.players[side].pos = Vec(x:4.115,y:side == 0 ? 22.6 : PracticeEngine.length-22.6)
      game.players[1-side].pos = Vec(x:4.115,y:side == 0 ? 1 : PracticeEngine.length-1)
      for index in 0...1 { game.players[index].destination = game.players[index].pos }
      var performance = CourtPerformance(game:game)
      game.launch(1-side,aim:Vec(x:4.115+Double(sign)*2.65,y:side == 0 ? 21.5 : PracticeEngine.length-21.5),kind:.cross)
      game.apply(.guidedMove(.receive),side:side)
      for _ in 0..<420 {
        game.step(tick,random:{0.8})
        performance.update(game:game,dt:tick)
        if game.flight?.hitter == side && (game.flight?.elapsed ?? 0) > 0.34 { break }
      }
      let clip = performance.replay, hit = try XCTUnwrap(clip.strikes.last)
      XCTAssertEqual(hit.hitter,side)
      func pose(_ time: Double) throws -> AthletePose {
        let frame = try XCTUnwrap(clip.frame(at:hit.time+time))
        return side == 0 ? frame.near : frame.far
      }
      let set = try pose(-0.265), low = try pose(-0.085), contact = try pose(0)
      let through = try pose(0.065), finish = try pose(0.245)
      let shoulders = simd_normalize(set[.rightShoulder]-set[.leftShoulder])
      XCTAssertGreaterThan(abs(shoulders.z),0.96)
      let upper = simd_normalize(set[.rightElbow]-set[.rightShoulder])
      XCTAssertLessThan(abs(upper.y),0.24)
      XCTAssertGreaterThan((set[.strings].z-set[.rightShoulder].z)*sign,0.5)
      XCTAssertGreaterThan(set[.strings].y-set[.grip].y,0.20)
      XCTAssertGreaterThan(set[.strings].y-low[.strings].y,0.8)
      XCTAssertGreaterThan((contact[.rightHip].y-low[.rightHip].y),0.035)
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      // The head must keep moving into and out of contact on a full drive.
      let before = try pose(-1.0/60), after = try pose(1.0/60)
      XCTAssertGreaterThan(60*simd_distance(before[.strings],contact[.strings]),8.0)
      XCTAssertGreaterThan(60*simd_distance(contact[.strings],after[.strings]),8.0)
      XCTAssertGreaterThan((contact[.strings].z-through[.strings].z)*sign,0.08)
      XCTAssertGreaterThan(through[.strings].y,contact[.strings].y+0.16)
      XCTAssertLessThan((finish[.grip].x-finish[.leftShoulder].x)*sign,0)
      XCTAssertGreaterThan(finish[.grip].y,finish[.leftShoulder].y)
    }
  }

  func testBothBackhandsCoilThenExtendThroughImpactAndFinishHigh() throws {
    for side in 0...1 {
      let sign: Float = side == 0 ? 1 : -1
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      let x = 4.0, depth = side == 0 ? 23.4 : PracticeEngine.length-23.4
      game.players[side].pos = Vec(x: x, y: depth)
      game.players[side].destination = game.players[side].pos
      var motion = CourtPerformance(game: game)
      game.launch(1-side, aim: Vec(x: x-Double(sign)*0.58, y: depth-Double(sign)*PracticeEngine.bounceSpacing), kind: .cross)
      motion.update(game: game, dt: tick)
      for _ in 0..<800 {
        game.step(tick, random: { 0.99 }); motion.update(game: game, dt: tick)
        if game.flight?.hitter == side && (game.flight?.elapsed ?? 0) >= 0.23 { break }
      }
      let clip = motion.replay
      let hit = try XCTUnwrap(clip.strikes.first { $0.hitter == side })
      func pose(_ t: Double) throws -> AthletePose {
        let frame = try XCTUnwrap(clip.frame(at: hit.time+t))
        return side == 0 ? frame.near : frame.far
      }
      func yaw(_ p: AthletePose, hips: Bool = false) -> Float {
        let axis = hips ? p[.rightHip]-p[.leftHip] : p[.rightShoulder]-p[.leftShoulder]
        return atan2(-axis.z*sign, axis.x*sign)
      }
      let coil = try pose(-0.21), opening = try pose(-0.115), impact = try pose(0), finish = try pose(0.22)
      let waiting = try pose(-0.45)
      XCTAssertGreaterThan(waiting[.leftHip].y-opening[.leftHip].y, 0.12)
      XCTAssertGreaterThan(impact[.leftHip].y-opening[.leftHip].y, 0.10)
      XCTAssertEqual(finish[.leftHip].y, waiting[.leftHip].y, accuracy: 0.03)
      XCTAssertGreaterThan(yaw(coil), 1.15)
      XCTAssertGreaterThan(yaw(coil)-yaw(coil, hips: true), 0.55)
      XCTAssertLessThan(yaw(opening, hips: true), yaw(coil, hips: true)-0.17)
      XCTAssertGreaterThan(yaw(opening), 1.15)
      XCTAssertLessThan(yaw(finish), -0.65)
      XCTAssertLessThan(simd_distance(impact[.strings], hit.point), 0.0001)
      for p in [coil,opening,impact,finish] { XCTAssertEqual(simd_distance(p[.leftHand],p[.grip]), 0.095, accuracy: 0.002) }
      XCTAssertGreaterThan((finish[.strings].x-finish[.rightShoulder].x)*sign, 0.12)
      XCTAssertGreaterThan(finish[.strings].y, hit.point.y)
    }
  }

  func testBackhandDrivesKeepBothHandsOnTheHandleOnBothEnds() throws {
    for (side, model) in [(0, AthleteModel.faye), (1, .finn)] {
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      var players = [AthleteModel.man, AthleteModel.woman]
      players[side] = model
      game.playerModels = players
      let sign = side == 0 ? 1.0 : -1.0
      let sideOfBall = model.leftHanded ? sign : -sign
      let depth = side == 0 ? 23.4 : PracticeEngine.length-23.4
      game.players[side].pos = Vec(x: 4, y: depth)
      game.players[side].destination = game.players[side].pos
      var motion = CourtPerformance(game: game)
      game.launch(1-side, aim:Vec(x:4+sideOfBall*0.58,y:depth-sign*PracticeEngine.bounceSpacing), kind:.cross)
      motion.update(game:game, dt:tick)
      for _ in 0..<800 {
        game.step(tick, random:{0.99})
        motion.update(game:game, dt:tick)
        if game.flight?.hitter == side && (game.flight?.elapsed ?? 0) >= 0.30 { break }
      }
      let clip = motion.replay
      let strike = try XCTUnwrap(clip.strikes.first { $0.hitter == side })
      let offHand: BodyJoint = model.leftHanded ? .grip : .leftHand
      let hittingShoulder: BodyJoint = model.leftHanded ? .leftShoulder : .rightShoulder
      for offset in [0.0, 0.07, 0.14] {
        let frame = try XCTUnwrap(clip.frame(at: strike.time + offset))
        let pose = side == 0 ? frame.near : frame.far
        XCTAssertGreaterThan(pose.supportGrip, 0.70)
        XCTAssertEqual(simd_distance(pose[offHand], pose[pose.racketHand]), 0.095, accuracy: 0.035)
        if offset == 0 {
          XCTAssertGreaterThan(simd_distance(pose[pose.racketHand], pose[hittingShoulder]), 0.45)
          XCTAssertLessThan(simd_distance(pose[.strings], strike.point), 0.0002)
        }
      }
    }
  }

  func testBothPlayersStandTallAtBaselineAndNetWhileWaitingAndBetweenPoints() throws {
    var game = PracticeEngine(settings: .init())
    var motion = CourtPerformance(game: game)
    func snapshot() -> AthletePose { motion.update(game: game, dt: tick); return motion.frame!.near }
    let idle = snapshot()
    XCTAssertEqual(idle.heelPitch, 0)
    game.start()
    game.servePreparation!.elapsed = 0.4
    let ready = snapshot()
    XCTAssertLessThan(ready[.head].y, idle[.head].y - 0.03, "The receiver cushions the opening hop")
    XCTAssertEqual(ReceiverFootwork.pose(game: game, side: game.scoring.server, reduceMotion: false).hips, .zero)
    XCTAssertLessThan(ready.heelPitch, 0.03)
    game.phase = .live
    game.players[0].pos.y = PracticeEngine.net + 2
    game.players[0].destination = game.players[0].pos
    for _ in 0..<60 { _ = snapshot() }
    for p in [motion.frame!.near,motion.frame!.far] {
      XCTAssertEqual(p[.head].y, idle[.head].y, accuracy: 0.02)
      let thigh = simd_normalize(p[.leftHip] - p[.leftKnee])
      let shin = simd_normalize(p[.leftKnee] - p[.leftShoe])
      XCTAssertGreaterThan(simd_dot(thigh, shin), cos(Float.pi/8), "Waiting knees flex less than 22.5 degrees")
    }
    game.launch(1, aim: Vec(x: 1, y: 20), kind: .cross)
    _ = snapshot()
    game.end(0, reason: "", tip: "")
    for _ in 0..<96 { game.step(tick); _ = snapshot() }
    let last = try XCTUnwrap(motion.replay.frames.last)
    for p in [last.near,last.far] {
      XCTAssertEqual(p.heelPitch, 0)
      XCTAssertEqual(p[.head].y, idle[.head].y, accuracy: 0.025)
      XCTAssertLessThan(p[.strings].y, p[.rightHip].y)
    }
  }

  func testTwoServeFaultsKeepTossesAndLandingsAndSkipIdleTime() throws {
    var game = PracticeEngine(settings: .init(local: true))
    game.scoring = PracticeScore(format: .tennis, firstServer: 0)
    game.start()
    var motion = CourtPerformance(game: game)
    for attempt in 1...2 {
      let count = motion.replay.frames.count
      for _ in 0..<200 {
        game.step(tick)
        motion.update(game: game, dt: tick)
      }
      XCTAssertEqual(count, motion.replay.frames.count)
      game.requestServe(0)
      var sawBounce = false
      for _ in 0..<1500 {
        game.swingAtTestToss(0)
        game.step(tick, random: { 0 })
        motion.update(game: game, dt: tick)
        if game.pointResolution?.elapsed == 0, let impact = game.pointResolution?.impact {
          sawBounce = true
          XCTAssertEqual(game.worldBall, impact.point.world(height: Float(impact.height)))
        }
        if game.showsPointResult || (attempt == 1 && game.servePreparation?.number == 2) { break }
      }
      XCTAssertTrue(sawBounce)
    }
    XCTAssertTrue(game.showsPointResult)
    XCTAssertEqual(motion.replay.strikes.count, 2)
    for hit in motion.replay.strikes {
      let frame = try XCTUnwrap(motion.replay.frame(at: hit.time))
      XCTAssertEqual(frame.near[.strings].y, 2.73, accuracy: 0.0001)
      XCTAssertLessThan(simd_distance(frame.ball, frame.near[.strings]), 0.00001)
      let loaded = try XCTUnwrap(motion.replay.frame(at: hit.time - 0.30)).near
      let rising = try XCTUnwrap(motion.replay.frame(at: hit.time - 0.08)).near
      XCTAssertLessThan(min(loaded[.leftShoe].y, loaded[.rightShoe].y), 0.09)
      XCTAssertGreaterThan(rising[.leftHip].y - rising[.leftShoe].y,
        loaded[.leftHip].y - loaded[.leftShoe].y + 0.13)
    }
    game.start()
    XCTAssertFalse(CourtPerformance(game: game).replay.canPlay)
  }
}

extension PointReplayTests {
  func testTrailingLegReleasesBeforeOverextensionDuringRecovery() {
    var pose = AthletePose()
    pose[.leftHip] = [0,0.72,0]
    pose[.rightHip] = [0.28,0.72,0]
    pose[.leftShoe] = [0,0.06,0.20]
    pose[.rightShoe] = [0.28,0.06,1.02]
    pose.plantedFoot = 0
    let support = pose[.leftShoe]
    pose.fitMatchLimbs()
    XCTAssertEqual(pose[.leftShoe],support)
    XCTAssertGreaterThan(pose[.rightShoe].y,support.y)
    XCTAssertLessThan(simd_distance(pose[.rightHip],pose.ankleTarget(1)),0.94)
    XCTAssertEqual(simd_distance(pose[.rightKnee],pose.ankleTarget(1)),0.47,accuracy:0.001)
  }

  // Repeat the touch controls that drew a low pickup near the umpire and
  // consecutive lobs over the receiver's shoulder in two match replays.
  private enum RallyPlan { case balanced, approach, shortAngles, alternating }

  /// Hold the scripted step locations steady while the live recovery guide evolves.
  private func recoverForPoseFixture(_ game: inout PracticeEngine) {
    guard game.canReset(0), game.flight?.fault == nil else { return }
    let opponent = game.players[1].lastHittingPosition ?? game.players[1].pos
    let middle = PracticeEngine.width/2
    let limit = PracticeEngine.recoveryOffsetLimit
    let x = middle+clamp(middle-opponent.x,-limit,limit)
    let spacing = PracticeEngine.length+6*0.3048
    let depth = opponent.y+sqrt(spacing*spacing-(x-opponent.x)*(x-opponent.x))
    let y = clamp(depth,PracticeEngine.length-limit,PracticeEngine.length+limit)
    game.resetPosition(0,to:Vec(x:x,y:y),pace:MovementGuide.boostedPace)
  }

  private func fittedReplay(_ models: [AthleteModel], surface: CourtSurface,
                              seed: Int, through last: Int, interactive: Bool = true,
                              plan: RallyPlan = .balanced) -> PointReplay {
    let name = "\(surface)-\(seed)-\(last)-\(plan)"
    if let runs = PoseFeed.rallies[name] {
      return PoseFeed.replay(runs,models:models)
    }
    var game = PracticeEngine(settings:.init(surface:surface,allCourtTraining:false,scoring:.tiebreak))
    game.playerModels = models
    var state = UInt64(seed)
    func random() -> Double {
      state = state &* 6364136223846793005 &+ 1
      return Double(state >> 32)/4294967296
    }
    var clip = PointReplay()
    for point in 1...last {
      game.start(random:random)
      var motion = CourtPerformance(game:game)
      var contact = -1
      for _ in 0..<12000 {
        guard game.needsSimulation else { break }
        if game.humanServing && game.phase == .serving {
          game.requestServe(0)
          game.swingAtTestToss(0)
        }
        if interactive, game.phase == .live, let flight = game.flight, contact != game.contactSerial {
          contact = game.contactSerial
          let choice = (point+contact+seed)%8
          if flight.hitter == 0 {
            let approach: Bool
            switch plan {
            case .balanced: approach = choice%3 == 0
            case .alternating: approach = !choice.isMultiple(of:2)
            case .approach: approach = choice%7 != 0
            case .shortAngles: approach = choice%4 != 0
            }
            if approach {
              game.apply(.guidedMove(.approach),side:0)
            } else {
              recoverForPoseFixture(&game)
            }
          } else {
            game.apply(.guidedMove(.receive),side:0)
            if game.canTapNetShot(0) {
              let placement = plan == .shortAngles
                ? Vec(x:choice%2 == 0 ? 6.1 : 2.1,y:choice < 4 ? 2.5 : 5.1)
                : Vec(x:choice%2 == 0 ? 7 : 1,y:4)
              game.tapCourt(0,at:placement)
            } else if choice == 2 || choice == 5 {
              game.selectTouchShot(choice == 2 ? .slice : .drop,side:0,epoch:game.shotGestureEpoch(0))
            } else {
              let targets = plan == .shortAngles
                ? [1.52,6.3,4.2,4.9,0.82,7.2,1.3,5.45]
                : [1.1,6.95,3.4,5.1,0.65,7.5,1.7,5.8]
              let x = targets[choice]
              game.selectShotSwipe(Vec(x:choice%3 == 0 ? 41 : 0,y:choice < 4 ? -138 : -88),
                side:0,displayedLanding:Vec(x:x,y:choice < 4 ? 1.05 : 3.5))
            }
          }
        }
        game.step(tick,interactiveRally:interactive,random:random)
        motion.update(game:game,dt:tick)
      }
      clip = motion.replay
    }
    return clip
  }

  func testForehandGuidesReleaseAtContactAndStayOnTheSelectedRigs() throws {
    for model: AthleteModel in [.man,.anton,.tomas,.ilan,.sara,.raul] {
      let clip = fittedReplay([model,.raul],surface:.grass,seed:31061,through:1,plan:.shortAngles)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(3).first)
      XCTAssertEqual(hit.rallyDriveStance,.forehand)
      let active = model == .man || model == .anton || model == .tomas || model == .sara
      let turn = try XCTUnwrap(clip.frame(at:hit.time-0.18)).near
      let follow = try XCTUnwrap(clip.frame(at:hit.time+0.16)).near
      XCTAssertEqual(turn.forehandPreparation > 0,active,model.displayName)
      XCTAssertEqual(follow.forehandFinish > 0,active,model.displayName)
      XCTAssertEqual(turn.forehandFinish,0)
      XCTAssertEqual(follow.forehandPreparation,0)
      let impact = try XCTUnwrap(clip.frame(at:hit.time)).near
      XCTAssertEqual(impact.forehandPreparation,0)
      XCTAssertEqual(impact.forehandFinish,0)
      XCTAssertLessThan(simd_distance(impact[.strings],hit.point),0.001)
    }
  }

  func testRaulOverheadClearsOnlyTheCloseFollowThrough() throws {
    let clip = fittedReplay([.raul,.sara],surface:.grass,seed:21630,through:1,plan:.approach)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(10).first)
    XCTAssertEqual(hit.hitter,0)
    let head = CourtPoint3D(0,1.56,0)
    let palm = head+CourtPoint3D(-0.015,0.083,-0.052)
    for delay in [-0.075,0,0.25] {
      let p = try XCTUnwrap(clip.frame(at:hit.time+delay)).near
      XCTAssertEqual(p.overheadLift(head:head,palm:palm),0)
    }
    var p = try XCTUnwrap(clip.frame(at:hit.time+0.075)).near
    XCTAssertGreaterThan(p.overheadLift(head:head,palm:palm),0.17)
    XCTAssertEqual(p.overheadLift(head:head,palm:palm+[0,0,0.5]),0)
    XCTAssertEqual(p.overheadLift(head:head,palm:palm-[0,0.4,0]),0)
    p.contactWeight = 1
    XCTAssertEqual(p.overheadLift(head:head,palm:palm),0)
    let sara = fittedReplay([.sara,.raul],surface:.grass,seed:21630,through:1,plan:.approach)
    let other = try XCTUnwrap(sara.strikes.dropFirst(10).first)
    XCTAssertEqual(sara.frame(at:other.time+0.075)?.near.overheadFollow,0)
  }

  func testMensExtremeReachesKeepContactAndClearTheBody() throws {
    let models = AthleteModel.allCases.filter { !$0.isWoman && $0 != .raul }
    XCTAssertEqual(models.count,11)
    // Include a hard-court dive alongside the grass and clay motion fixtures.
    let cases: [(CourtSurface,Int,Int,Int,RallyPlan)] = [
      (.grass,31061,1,7,.shortAngles), (.hard,10089,3,2,.balanced),
      (.clay,20042,2,4,.approach), (.grass,21630,1,10,.approach)
    ]
    for model in models {
      for (surface,seed,point,index,plan) in cases {
        let clip = fittedReplay([model,.raul],surface:surface,seed:seed,through:point,plan:plan)
        let label = "\(model) seed \(seed)"
        let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first,label)
        XCTAssertEqual(hit.hitter,0,label)
        let contact = try XCTUnwrap(clip.frame(at:hit.time)).near
        XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001,label)
        switch seed {
        case 31061:
          XCTAssertTrue(hit.blocked,label)
          XCTAssertLessThan(max(contact[.leftShoe].y,contact[.rightShoe].y),0.18,label)
          XCTAssertGreaterThan(min(contact[.leftHip].y,contact[.rightHip].y),0.30,label)
        case 10089: XCTAssertGreaterThan(contact.diveWeight,0.95,label)
        case 20042: XCTAssertTrue(contact.saraVolley,label)
        default: XCTAssertTrue(contact.saraSmash,label)
        }

        var previous: AthletePose?
        for offset in -50...65 {
          let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(offset)*tick)).near
          let hand = pose[pose.racketHand], blade = pose[.strings]-hand
          let projection = simd_dot(pose[.head]-hand,blade)/simd_length_squared(blade)
          let nearest = hand+blade*max(0,min(1,projection))
          XCTAssertGreaterThan(simd_distance(pose[.head],nearest),0.16,label)
          if let previous, seed == 31061 {
            for knee in [BodyJoint.leftKnee,.rightKnee] {
              XCTAssertLessThan(simd_distance(pose[knee],previous[knee]),0.10,label)
            }
          }
          previous = pose
        }
      }
    }
  }

  func testSaraCarriesTheArmsAndKneesThroughTheReturnToReady() throws {
    // These events are after impact, when the grip returns to the running
    // pose, the leading knee takes weight, or the free hand braces a dive.
    let cases: [(CourtSurface,Int,Int,Int,Int,BodyJoint)] = [
      (.hard,21394,1,9,35,.leftHand), (.clay,21394,1,11,69,.grip),
      (.clay,20712,4,3,15,.grip), (.grass,21438,9,3,20,.leftHip)
    ]
    for (surface,seed,point,index,offset,joint) in cases {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:.approach)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertEqual(hit.hitter,0)
      let contact = try XCTUnwrap(clip.frame(at:hit.time)).near
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      let i = Int((hit.time/tick).rounded())+offset
      guard clip.frames.indices.contains(i-3), clip.frames.indices.contains(i+3) else {
        return XCTFail("Missing recovery frames for seed \(seed)")
      }
      for j in (i-2)...(i+2) {
        let a = clip.frames[j-1].near[joint], b = clip.frames[j].near[joint], c = clip.frames[j+1].near[joint]
        // Bound the change in displacement at 120 Hz, including direction.
        XCTAssertLessThan(simd_distance(b-a,c-b),0.065,"\(seed) \(joint) at \(j-i+offset)")
      }
      if contact.diveWeight > 0 {
        let loaded = try XCTUnwrap(clip.frames.dropFirst(i).first { $0.near.floorBrace > 0.99 }).near
        XCTAssertEqual(loaded[.leftHand].y,0.046,accuracy:0.005)
        XCTAssertLessThan(loaded.supportGrip,0.05)
      }
    }
  }

  func testSaraDrivesThroughLateReturnsWithoutStretchingTheHittingArm() throws {
    for (surface,seed,point,index) in [(CourtSurface.hard,10019,9,1),(.grass,10089,5,13),(.clay,10097,3,4)] {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertEqual(hit.hitter,0)
      let contact = try XCTUnwrap(clip.frame(at:hit.time)).near
      let before = try XCTUnwrap(clip.frame(at:hit.time-tick/2)).near
      let after = try XCTUnwrap(clip.frame(at:hit.time+tick/2)).near
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      XCTAssertLessThan(simd_distance(contact[.rightShoulder],contact[.grip]),0.60)
      XCTAssertGreaterThan(before[.strings].z-after[.strings].z,0.005)
      let ground = 0.06+0.14*sin(contact.heelPitch)
      XCTAssertLessThan(min(contact[.leftShoe].y,contact[.rightShoe].y)-ground,0.02)
      for frame in -72...48 {
        let sample = try XCTUnwrap(clip.frame(at:hit.time+Double(frame)*tick/2))
        XCTAssertEqual(simd_distance(sample.near[.strings],sample.near[.grip]),0.49,accuracy:0.0001)
        XCTAssertEqual(sample.far.reachTransfer,.zero)
        XCTAssertFalse(sample.far.saraGroundstroke)
      }
    }
  }

  func testSaraDrivesTheHoopForwardOnAnExtendedTwoHandedBackhand() throws {
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:30017,through:7,plan:.shortAngles)
    let hit = try XCTUnwrap(clip.strikes.first { abs($0.time-632*tick) < tick/2 })
    let contact = try XCTUnwrap(clip.frame(at:hit.time)).near
    let before = try XCTUnwrap(clip.frame(at:hit.time-tick/2)).near
    XCTAssertTrue(contact.saraGroundstroke)
    XCTAssertGreaterThan(contact.supportGrip,0.9)
    XCTAssertGreaterThanOrEqual(simd_distance(contact[.grip],contact[.rightShoulder]),0.45)
    XCTAssertGreaterThan(before[.strings].z,contact[.strings].z)
    XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
  }

  func testSaraPunchesForwardOnACrowdedTwoHandedReturn() throws {
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:10043,through:7)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(2).first)
    let contact = try XCTUnwrap(clip.frame(at:hit.time)).near
    XCTAssertGreaterThan(contact.supportGrip,0.9)
    XCTAssertLessThan(simd_distance(contact[.grip],contact[.rightShoulder]),0.45)
    let before = try XCTUnwrap(clip.frame(at:hit.time-tick/2)).near
    let after = try XCTUnwrap(clip.frame(at:hit.time+tick/2)).near
    XCTAssertGreaterThan(before[.strings].z-after[.strings].z,0.004)
    XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
  }

  func testSaraPreparesThePlantedLobBeforeContactOnBothWings() throws {
    let cases: [(CourtSurface,Int,Int,Int,RallyPlan)] = [
      (.hard,20793,8,4,.approach), (.clay,31671,8,4,.shortAngles), (.hard,10113,10,7,.balanced)
    ]
    for (surface,seed,point,shot,plan) in cases {
      let clip = fittedReplay([.raul,.sara],surface:surface,seed:seed,through:point,plan:plan)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(shot).first)
      XCTAssertEqual(hit.hitter,1)
      let index = Int((hit.time/tick).rounded())
      for i in (index-15)...(index+15) {
        let before = clip.frames[i-1].far, after = clip.frames[i].far
        for joint: BodyJoint in [.leftHip,.rightHip,.grip,.leftElbow,.rightElbow] {
          let limit: Float = joint == .leftHip || joint == .rightHip ? 0.05 : 0.10
          XCTAssertLessThan(simd_distance(before[joint],after[joint]),limit,"\(seed) \(joint) at \(i-index)")
        }
      }
      XCTAssertLessThan(simd_distance(clip.frames[index].far[.strings],hit.point),0.0001)
    }
  }

  func testSaraRollsIntoDefensiveContactWithoutDroppingTheHeelInOneTick() throws {
    let clip = fittedReplay([.raul,.sara],surface:.clay,seed:31671,through:8,plan:.shortAngles)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(4).first)
    XCTAssertEqual(hit.hitter,1)
    let recorded = clip.frames[Int((hit.time/tick).rounded())].far
    let contact = try XCTUnwrap(clip.frame(at:hit.time)).far
    XCTAssertEqual(contact.footRoll,recorded.footRoll)
    XCTAssertEqual(contact.heelPitch,recorded.heelPitch)
    XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
    var last = contact
    for offset in 1...8 {
      let pose = try XCTUnwrap(clip.frame(at:hit.time-Double(offset)*tick)).far
      XCTAssertLessThan(abs(pose.heelPitch+pose.footRoll.x-last.heelPitch-last.footRoll.x),0.06)
      last = pose
    }
  }

  func testSaraBrakesThenStepsIntoTheWideReturn() throws {
    let clip = fittedReplay([.raul,.sara],surface:.hard,seed:10046,through:9)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(4).first)
    let start = try XCTUnwrap(clip.frame(at:hit.time-28*tick)).far
    let end = try XCTUnwrap(clip.frame(at:hit.time-23*tick)).far
    let step = try XCTUnwrap(clip.frame(at:hit.time-14*tick)).far
    XCTAssertGreaterThan(simd_distance(start[.leftHip],end[.leftHip]),0.10)
    XCTAssertLessThan(simd_distance(start[.leftShoe],end[.leftShoe]),0.035)
    XCTAssertGreaterThan(step[.leftShoe].y-0.06-0.14*sin(step.heelPitch),0.045)
    let contact = try XCTUnwrap(clip.frame(at:hit.time)).far
    XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
  }

  func testSaraMeetsTheWideVolleyReboundWithoutASuddenGripChange() throws {
    let clip = fittedReplay([.raul,.sara],surface:.hard,seed:10046,through:9)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(4).first)
    let index = Int((hit.time/tick).rounded())
    XCTAssertEqual(hit.hitter,1)
    for i in (index-20)...index {
      let a = clip.frames[i-1].far, b = clip.frames[i].far
      for joint: BodyJoint in [.leftHand,.grip,.leftElbow,.rightElbow,.strings] {
        XCTAssertLessThan(simd_distance(a[joint],b[joint]),0.15,"\(joint) at \(i-index)")
      }
    }
    XCTAssertLessThan(simd_distance(clip.frames[index].far[.strings],hit.point),0.0001)
  }

  func testSaraLandsTheWideReturnAndCarriesTheStrideIntoALob() throws {
    let wide = fittedReplay([.raul,.sara],surface:.hard,seed:10046,through:9)
    let hit = try XCTUnwrap(wide.strikes.dropFirst(4).first)
    for i in -26...0 {
      let pose = try XCTUnwrap(wide.frame(at:hit.time+Double(i)*tick/2)).far
      let lower = min(pose[.leftShoe].y,pose[.rightShoe].y)
      XCTAssertLessThan(lower-0.06-0.14*sin(pose.heelPitch),0.030)
    }
    let lob = fittedReplay([.sara,.raul],surface:.hard,seed:10087,through:9)
    let start = try XCTUnwrap(lob.strikes.dropFirst(7).first)
    let turn = Int((start.time/tick).rounded())+458
    for i in (turn-4)...(turn+9) {
      for shoe: BodyJoint in [.leftShoe,.rightShoe] {
        let before = lob.frames[i-1].near[shoe]-lob.frames[i-2].near[shoe]
        let after = lob.frames[i].near[shoe]-lob.frames[i-1].near[shoe]
        XCTAssertLessThan(simd_distance(before,after),0.065)
      }
    }
  }

  func testSaraKeepsOneReachSolveWhenALateSaveReplacesTheDrive() throws {
    let clip = fittedReplay([.raul,.sara],surface:.hard,seed:10046,through:9)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(4).first)
    XCTAssertEqual(hit.hitter,1)
    let contact = try XCTUnwrap(clip.frame(at:hit.time)).far
    XCTAssertFalse(contact.saraGroundstroke)
    for i in -12...12 {
      let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).far
      XCTAssertEqual(pose.saraGroundstroke,contact.saraGroundstroke)
      XCTAssertEqual(pose.reachTransfer,.zero)
    }
  }

  func testSaraKeepsClearanceWhenCrossingIntoTheLastStride() throws {
    for (surface,seed,point,index) in [(CourtSurface.hard,10043,7,6),(.grass,10089,5,13)] {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      var gap = Float.infinity
      for i in -145...24 {
        let p = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).near
        gap = min(gap,simd_distance(p[.leftShoe],p[.rightShoe]))
      }
      XCTAssertGreaterThan(gap,0.145)
    }
  }

  func testSaraRunsUnderHerHipsBeforeTheHighBackhandVolley() throws {
    // Hard court, fourth point. Sara closes the net through two strides
    // before opening out to take the high ball on her backhand.
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:10063,through:4)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(9).first)
    let strike = try XCTUnwrap(clip.frame(at:hit.time)).near
    XCTAssertTrue(strike.saraVolley)
    XCTAssertLessThan(simd_distance(strike[.strings],hit.point),0.0001)
    var leftLoaded = false, rightLoaded = false
    for i in -170 ... -50 {
      let p = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).near
      let spread = p[.rightKnee].x-p[.leftKnee].x
      XCTAssertGreaterThan(spread,0.10)
      XCTAssertLessThan(spread,0.295)
      XCTAssertGreaterThan(simd_distance(p[.leftShoe],p[.rightShoe]),0.135)
      let floor = 0.06+0.14*sin(p.heelPitch)
      leftLoaded = leftLoaded || (p[.leftShoe].y < floor+0.015 && p[.rightShoe].y > floor+0.09)
      rightLoaded = rightLoaded || (p[.rightShoe].y < floor+0.015 && p[.leftShoe].y > floor+0.09)
      for (hip,knee) in [(BodyJoint.leftHip,BodyJoint.leftKnee),(.rightHip,.rightKnee)] {
        XCTAssertEqual(simd_distance(p[hip],p[knee]),0.47,accuracy:0.003)
      }
    }
    XCTAssertTrue(leftLoaded && rightLoaded)
    XCTAssertGreaterThan(abs(strike[.leftShoe].x-strike[.rightShoe].x),0.30)
  }

  func testSaraPassesTheThroatWithoutAOneTickRegrip() throws {
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:10087,through:9)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(7).first)
    let crossing = hit.time+916.0/240
    let raw = try XCTUnwrap(clip.frames.dropFirst(Int((crossing/tick).rounded())).first)
    XCTAssertEqual(raw.near.supportGrip,0,accuracy:0.001)
    let index = Int((crossing/tick).rounded())
    for i in (index-12)...(index+12) {
      let a = clip.frames[i-1].near, b = clip.frames[i].near
      for joint: BodyJoint in [.leftHand,.leftElbow] {
        XCTAssertLessThan(simd_distance(a[joint],b[joint]),0.08,"\(joint) at \(i-index)")
      }
    }
    let at = try XCTUnwrap(clip.frame(at:crossing))
    XCTAssertEqual(at.near.supportGrip,0,accuracy:0.001)
    XCTAssertLessThan(simd_distance(at.ball,raw.ball),0.0001)
    var previous = try XCTUnwrap(clip.frame(at:crossing-0.1)).near
    for offset in -23...24 {
      let sample = try XCTUnwrap(clip.frame(at:crossing+Double(offset)/240)).near
      XCTAssertLessThan(simd_distance(previous[.leftHand],sample[.leftHand]),0.045)
      previous = sample
    }
  }

  func testRaulTracksTheReboundThroughTheLastLateralStride() throws {
    // An overhead to the forehand and a low volley to the backhand.
    // Replay already eased both shots, so inspect the original live ticks.
    for (surface,seed,point,index) in [(CourtSurface.clay,30628,8,11),(.grass,30848,5,5)] {
      let clip = fittedReplay([.zuri,.raul],surface:surface,seed:seed,through:point,plan:.shortAngles)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertEqual(hit.hitter,1)
      XCTAssertFalse(hit.blocked)
      let i = Int((hit.time/tick).rounded())
      guard clip.frames.indices.contains(i-20), clip.frames.indices.contains(i+4) else {
        return XCTFail("Missing lateral return for seed \(seed)")
      }
      for j in (i-19)...(i+4) {
        let a = clip.frames[j-1].far, b = clip.frames[j].far
        XCTAssertLessThan(simd_distance(a[.grip],b[.grip]),0.18,"\(seed) at \(j-i)")
        XCTAssertLessThan(simd_distance(a[.head],b[.head]),0.11,"\(seed) at \(j-i)")
      }
      XCTAssertLessThan(simd_distance(clip.frames[i].far[.strings],hit.point),0.0001)
      let contact = try XCTUnwrap(clip.frame(at:hit.time)).far
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      var previous = try XCTUnwrap(clip.frame(at:hit.time-5*tick/2)).far
      for j in -4...4 {
        let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(j)*tick/2)).far
        XCTAssertGreaterThan(pose[.strings].z,previous[.strings].z)
        previous = pose
      }
    }
  }

  func testRaulDrivesThroughADeepBackhandInTheFullAndTrimmedReplay() throws {
    // Raúl enters the receive circle on the hit tick. The live preparation
    // and the two replay curves must meet the same low, rising ball.
    for surface in [CourtSurface.clay,.hard] {
      let clip = fittedReplay([.faye,.raul],surface:surface,seed:30259,through:12,plan:.shortAngles)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(6).first)
      XCTAssertEqual(hit.hitter,1)
      XCTAssertEqual(hit.rallyDriveStance,.backhand)
      let i = Int((hit.time/tick).rounded())
      guard clip.frames.indices.contains(i-40), clip.frames.indices.contains(i+40) else {
        return XCTFail("Missing deep backhand on \(surface)")
      }
      let pre = clip.frames[i-1].far, at = clip.frames[i].far
      XCTAssertGreaterThan(pre.supportGrip,0.95)
      XCTAssertLessThan(simd_distance(pre[.grip],at[.grip]),0.08)
      XCTAssertGreaterThan(at[.strings].z,pre[.strings].z)
      XCTAssertLessThan(simd_distance(at[.strings],hit.point),0.0001)
      let trimmed = clip.suffix(from:i-40,through:i+41)
      for sample in [clip,trimmed] {
        let strike = try XCTUnwrap(sample.strikes.first { $0.point == hit.point })
        XCTAssertEqual(strike.rallyDriveStance,.backhand)
        let before = try XCTUnwrap(sample.frame(at:strike.time-tick/2)).far
        let contact = try XCTUnwrap(sample.frame(at:strike.time)).far
        let after = try XCTUnwrap(sample.frame(at:strike.time+tick/2)).far
        XCTAssertGreaterThan(contact[.strings].z,before[.strings].z)
        XCTAssertGreaterThan(after[.strings].z,contact[.strings].z)
        XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      }
    }
  }

  func testRaulPreparesBothHandsWhileClosingOnADeepVolleyRebound() throws {
    // The stationary contact window appears just two ticks before impact.
    // Raúl is still closing laterally at nearly 3 m/s on both surfaces.
    for surface in [CourtSurface.grass,.clay] {
      let clip = fittedReplay([.finn,.raul],surface:surface,seed:20022,through:3,plan:.alternating)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(5).first)
      XCTAssertEqual(hit.hitter,1)
      let i = Int((hit.time/tick).rounded())
      guard clip.frames.indices.contains(i-10), clip.frames.indices.contains(i) else {
        return XCTFail("Missing volley return on \(surface)")
      }
      for j in (i-9)...i {
        let a = clip.frames[j-1].far, b = clip.frames[j].far
        XCTAssertLessThan(simd_distance(a[.grip],b[.grip]),0.22,"\(surface) at \(j-i)")
      }
      let before = clip.frames[i-1].far, contact = clip.frames[i].far
      XCTAssertGreaterThan(before.supportGrip,0.95)
      XCTAssertLessThan(simd_distance(before[.grip],contact[.grip]),0.10)
      XCTAssertGreaterThan(contact[.strings].z,before[.strings].z)
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      let prior = try XCTUnwrap(clip.frame(at:hit.time-tick/2)).far
      let replay = try XCTUnwrap(clip.frame(at:hit.time)).far
      XCTAssertGreaterThan(replay[.strings].z,prior[.strings].z)
      XCTAssertLessThan(simd_distance(replay[.strings],hit.point),0.0001)
    }
  }

  func testSaraSetsBothHandsBeforeTheRunningBackhand() throws {
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:20094,through:7,plan:.approach)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(2).first)
    XCTAssertEqual(hit.hitter,0)
    let index = Int((hit.time/tick).rounded())
    for i in (index-18)...index {
      let a = clip.frames[i-1].near, b = clip.frames[i].near
      XCTAssertGreaterThan(b.supportGrip,0.95)
      for joint: BodyJoint in [.leftHand,.grip,.leftElbow,.rightElbow] {
        XCTAssertLessThan(simd_distance(a[joint],b[joint]),0.10,"\(joint) at \(i-index)")
      }
    }
    XCTAssertLessThan(simd_distance(clip.frames[index].near[.strings],hit.point),0.0001)
  }

  func testDiagonalBackhandChaseSetsBothHandsBeforeLiveContact() throws {
    // Sara meets this rebound well before she reaches the receive mark.
    // Inspect the original live ticks, as replay eases a last-tick regrip.
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:10046,through:3)
    for (index,side) in [(2,0),(3,1)] {
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertEqual(hit.hitter,side)
      let i = Int((hit.time/tick).rounded())
      let key: KeyPath<RallyFrame,AthletePose> = side == 0 ? \.near : \.far
      guard clip.frames.indices.contains(i-13), clip.frames.indices.contains(i) else {
        return XCTFail("Missing approach to strike \(index)")
      }
      for j in (i-12)...i {
        let p = clip.frames[j][keyPath:key], prev = clip.frames[j-1][keyPath:key]
        XCTAssertGreaterThan(p.supportGrip,0.90)
        XCTAssertEqual(simd_distance(p[.leftHand],p[.grip]),0.095,accuracy:0.005)
        for hand: BodyJoint in [.leftHand,.grip] {
          XCTAssertLessThan(simd_distance(p[hand],prev[hand]),0.14,"\(index) \(hand) at \(j-i)")
        }
      }
      XCTAssertLessThan(simd_distance(clip.frames[i][keyPath:key][.strings],hit.point),0.0001)
      let contact = try XCTUnwrap(clip.frame(at:hit.time))[keyPath:key]
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
    }
  }

  func testSaraLoadsTheFarSideLobBeforeTheLastStride() throws {
    let clip = fittedReplay([.raul,.sara],surface:.hard,seed:20793,through:7,plan:.approach)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(9).first)
    XCTAssertEqual(hit.hitter,1)
    XCTAssertTrue(hit.blocked)
    let index = Int((hit.time/tick).rounded())
    for i in (index-18)...index {
      let a = clip.frames[i-1].far, b = clip.frames[i].far
      XCTAssertEqual(b.diveWeight,0)
      for joint: BodyJoint in [.rightHip,.leftHip,.grip,.leftElbow,.rightElbow] {
        XCTAssertLessThan(simd_distance(a[joint],b[joint]),0.16,"\(joint) at \(i-index)")
      }
    }
    XCTAssertLessThan(simd_distance(clip.frames[index].far[.strings],hit.point),0.0001)
  }

  func testSaraCarriesTheGripThroughACrossBodySliceAndLowRunningVolley() throws {
    let cases: [(CourtSurface,Int,Int,RallyPlan)] = [
      (.clay,20053,9,.approach), (.hard,31392,7,.shortAngles), (.grass,30823,3,.shortAngles)
    ]
    for (surface,seed,point,plan) in cases {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:plan)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(4).first)
      XCTAssertEqual(hit.hitter,0)
      let index = Int((hit.time/tick).rounded())
      for i in (index-12)...(index+12) {
        let previous = clip.frames[i-1].near, current = clip.frames[i].near
        for joint: BodyJoint in [.grip,.rightElbow] {
          XCTAssertLessThan(simd_distance(previous[joint],current[joint]),0.12,"\(seed) \(joint) at \(i-index)")
        }
      }
      XCTAssertLessThan(simd_distance(clip.frames[index].near[.strings],hit.point),0.0001)
    }
  }

  func testSaraSwingsTheFreeHandOutsideTheRibsDuringLobRecovery() throws {
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:10087,through:9)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(7).first)
    let turn = Int((hit.time/tick).rounded())+472
    for i in (turn-6)...(turn+6) {
      let pose = clip.frames[i].near
      let waist = (pose[.leftHip]+pose[.rightHip])*0.5
      let arm = pose[.leftHand]-waist
      XCTAssertGreaterThan(hypot(arm.x,arm.z),0.20)
    }
  }

  func testSaraTracksTheMovingInterceptionThroughLowVolleysAndOverheads() throws {
    let cases: [(CourtSurface,Int,Int,Int,RallyPlan)] = [
      (.hard,31487,8,4,.shortAngles), (.clay,20793,6,8,.approach),
      (.grass,20793,6,8,.approach), (.clay,20042,2,10,.approach)
    ]
    for (surface,seed,point,stroke,plan) in cases {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:plan)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(stroke).first)
      XCTAssertEqual(hit.hitter,0)
      let index = Int((hit.time/tick).rounded())
      let contact = clip.frames[index].near
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      for i in (index-10)...index {
        let a = clip.frames[i-1].near, b = clip.frames[i].near
        if hit.point.y > 2 { XCTAssertTrue(a.saraSmash) }
        for joint: BodyJoint in [.rightShoulder,.rightElbow,.leftElbow,.grip] {
          XCTAssertLessThan(simd_distance(a[joint],b[joint]),0.15,"\(seed) \(surface) \(joint) at \(i-index)")
        }
      }
    }
  }

  func testSaraCarriesBothArmsThroughTheRunningVolleyRelease() throws {
    for (surface,seed,point) in [(CourtSurface.hard,31392,7),(.grass,30823,3)] {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:.shortAngles)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(4).first)
      let index = Int((hit.time/tick).rounded())
      for i in (index+33)...(index+46) {
        let a = clip.frames[i-1].near, b = clip.frames[i].near, c = clip.frames[i+1].near
        for joint: BodyJoint in [.grip,.rightElbow,.leftElbow] {
          let change = simd_distance(b[joint]-a[joint],c[joint]-b[joint])
          XCTAssertLessThan(change,0.055,"\(seed) \(joint) at \(i-index)")
        }
      }
    }
  }

  func testSaraPreparesTheMovingVolleyBeforeEnteringTheContactWindow() throws {
    let clip = fittedReplay([.sara,.raul],surface:.grass,seed:21388,through:17,plan:.approach)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(9).first)
    let index = Int((hit.time/tick).rounded())
    XCTAssertEqual(hit.hitter,0)
    let contact = clip.frames[index].near
    let previous = clip.frames[index-1].near
    XCTAssertGreaterThan(simd_length(contact.reachTransfer),0.02)
    XCTAssertLessThan(simd_distance(previous.reachTransfer,contact.reachTransfer),0.015)
    XCTAssertTrue(previous.saraVolley)
    XCTAssertLessThan(simd_distance(previous[.grip],contact[.grip]),0.09)
    XCTAssertLessThan(simd_distance(previous[.rightHip],contact[.rightHip]),0.08)
    XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
  }

  func testSaraLowersIntoTheLateReturnWithoutASingleTickLunge() throws {
    let clip = fittedReplay([.sara,.raul],surface:.clay,seed:10113,through:9)
    let hit = try XCTUnwrap(clip.strikes.dropFirst().first)
    XCTAssertTrue(hit.blocked)
    XCTAssertEqual(hit.hitter,0)
    let index = Int((hit.time/tick).rounded())
    for i in (index-12)...index {
      let a = clip.frames[i-1].near, b = clip.frames[i].near
      for joint: BodyJoint in [.rightHip,.leftHip,.grip] {
        XCTAssertLessThan(simd_distance(a[joint],b[joint]),0.18,"\(joint) at \(i-index)")
      }
    }
    XCTAssertLessThan(simd_distance(clip.frames[index].near[.strings],hit.point),0.0001)
  }

  func testSaraKeepsShoeClearanceDuringTheBlockedReturn() throws {
    for surface in [CourtSurface.clay,.grass] {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:10113,through:9)
      let hit = try XCTUnwrap(clip.strikes.dropFirst().first)
      XCTAssertTrue(hit.blocked)
      for i in -48 ... -32 {
        let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(i)/240)).near
        let gap = pose[.leftShoe]-pose[.rightShoe]
        XCTAssertGreaterThan(hypot(gap.x,gap.z),0.14,"\(surface) at \(i)")
      }
      let impact = try XCTUnwrap(clip.frame(at:hit.time)).near
      XCTAssertLessThan(simd_distance(impact[.strings],hit.point),0.0001)
    }
  }

  func testSaraRollsOffTheTrailingToeOnARunningVolley() throws {
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:31392,through:7,plan:.shortAngles)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(4).first)
    let contact = try XCTUnwrap(clip.frame(at:hit.time)).near
    XCTAssertTrue(contact.saraVolley)
    XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
    let step = try XCTUnwrap(clip.frame(at:hit.time+8*tick)).near
    let floor = 0.06+0.14*sin(step.heelPitch)
    XCTAssertLessThan(step[.leftShoe].y-floor,0.004)
    XCTAssertGreaterThan(step[.rightShoe].y-floor,0.008)
  }

  func testSaraTransfersWeightOntoTheLandingFootOnLowVolleys() throws {
    let cases: [(CourtSurface,Int,Int,BodyJoint)] = [
      (.hard,31392,7,.rightShoe),(.grass,30823,3,.rightShoe),(.clay,30022,14,.leftShoe)
    ]
    for (surface,seed,point,free) in cases {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:.shortAngles)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(4).first)
      let index = Int((hit.time/tick).rounded())
      let stance: BodyJoint = free == .leftShoe ? .rightShoe : .leftShoe
      let shot = clip.frames[index].near
      XCTAssertTrue(shot.saraVolley)
      XCTAssertLessThan(simd_distance(shot[.strings],hit.point),0.0001)
      for i in index...(index+6) {
        let pose = clip.frames[i].near
        let floor = 0.06+0.14*sin(pose.heelPitch)
        XCTAssertLessThan(pose[stance].y-floor,0.005)
        XCTAssertGreaterThan(pose[free].y-floor,0.020)
      }
      if free == .rightShoe {
        for i in (index-26)...(index+18) {
          for knee: BodyJoint in [.leftKnee,.rightKnee] {
            let step = simd_distance(clip.frames[i-1].near[knee],clip.frames[i].near[knee])
            XCTAssertLessThan(step,0.105,"\(seed) \(knee) at \(i-index)")
          }
        }
      }
    }
  }

  func testSaraKeepsTheVolleyLandingWhenBrakingIntoAShuffle() throws {
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:20231,through:5,plan:.approach)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(7).first)
    let impact = Int((hit.time/tick).rounded())
    let landing = clip.frames[impact+65].near[.rightShoe]
    for i in (impact+66)...(impact+78) {
      let pose = clip.frames[i].near
      let shift = pose[.rightShoe]-landing
      XCTAssertLessThan(hypot(shift.x,shift.z),0.005)
      XCTAssertLessThan(pose[.rightShoe].y-0.06-0.14*sin(pose.heelPitch),0.005)
    }
  }

  func testSaraBringsTheSoleDownBeforeABriefNetContact() throws {
    let cases: [(CourtSurface,Int,Int,Int,RallyPlan)] = [
      (.grass,31213,1,7,.shortAngles),(.clay,20042,2,10,.approach),(.clay,20059,7,4,.approach)
    ]
    for (surface,seed,point,index,plan) in cases {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:plan)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertFalse(hit.jumpingSmash)
      for i in -24...24 {
        let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).near
        let height = min(pose[.leftShoe].y,pose[.rightShoe].y)-0.06-0.14*sin(pose.heelPitch)
        XCTAssertLessThan(height,0.030,"\(seed) at \(i)")
      }
    }
  }

  func testSaraVolleyRecoveryKeepsContactAndReplaysInEitherDirection() throws {
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:10063,through:4)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(9).first)
    let contact = try XCTUnwrap(clip.frame(at:hit.time))
    let recorded = clip.frames[Int((hit.time/tick).rounded())]
    XCTAssertEqual(contact.near[.leftHand],recorded.near[.leftHand])
    XCTAssertLessThan(simd_distance(contact.near[.strings],hit.point),0.0001)
    let frames = try (0...144).map { try XCTUnwrap(clip.frame(at:hit.time+Double($0)/240)) }
    for step in [8,5,4,3,2,1] {
      for i in stride(from:144,through:0,by:-step) {
        let frame = try XCTUnwrap(clip.frame(at:hit.time+Double(i)/240))
        XCTAssertEqual(frame.near[.leftHand],frames[i].near[.leftHand])
        XCTAssertEqual(frame.near[.leftElbow],frames[i].near[.leftElbow])
        XCTAssertEqual(frame.far[.grip],frames[i].far[.grip])
        XCTAssertEqual(frame.ball,frames[i].ball)
      }
    }
  }

  func testSaraApproachLanesKeepThePushFootPlantedOnEitherEnd() {
    for sign: Float in [-1,1] {
      for speed: Float in [2.4,5.2] {
        let velocity = CourtPoint3D(0,0,-speed*sign)
        var feet = CourtFootwork(), centre = CourtPoint3D.zero
        feet.advance(centre:centre,velocity:.zero,destination:centre,facing:sign,
                     strideBias:.zero,dt:0,compactApproach:true)
        XCTAssertGreaterThan(abs(feet.right.x-feet.left.x),0.50)
        var supports = 0
        for i in 0..<240 {
          let prior = feet.left
          centre += velocity*Float(tick)
          feet.advance(centre:centre,velocity:velocity,destination:centre+velocity,facing:sign,
                       strideBias:.zero,dt:Float(tick),compactApproach:true)
          guard i > 85 else { continue }
          let width = (feet.right.x-feet.left.x)*sign
          XCTAssertGreaterThan(width,0.12)
          XCTAssertLessThan(width,0.25)
          if feet.left.y < 0.0005 && prior.y < 0.0005 {
            XCTAssertLessThan(simd_distance(feet.left,prior),0.003)
            supports += 1
          }
        }
        XCTAssertGreaterThan(supports,30)
      }
    }
  }

  func testReversingUnderALobKeepsTheStrokeContinuous() throws {
    for (model,seed,point,plan) in [(AthleteModel.faye,21602,9,RallyPlan.approach),
                                     (.sylvie,30103,5,.shortAngles)] {
      let clip = fittedReplay([model,.raul],surface:.clay,seed:seed,through:point,plan:plan)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(3).first)
      XCTAssertEqual(hit.hitter,0)
      let index = Int((hit.time/tick).rounded())
      XCTAssertLessThan(simd_distance(clip.frames[index].near[.strings],hit.point),0.0001)
      for i in (index-10)...(index+4) {
        let a = clip.frames[i-1].near, b = clip.frames[i].near
        for joint: BodyJoint in [.grip,.leftHand,.rightElbow,.leftElbow] {
          XCTAssertLessThan(simd_distance(a[joint],b[joint]),0.18,
            "\(model.rawValue) \(joint) at \(i-index)")
        }
      }
    }
  }

  func testLeftHandedReceiverSetsBothHandsBeforeBrakingOnTheServe() throws {
    // The serve lands on Ellis's backhand half. As he brakes, it passes
    // just 28 mm to the racket side of his feet. Read the finishing step
    // early enough to avoid changing hands on the last simulation tick.
    for surface in [CourtSurface.hard, .grass, .clay] {
      let clip = fittedReplay([.ellis,.nico],surface:surface,seed:20001,through:1)
      let hit = try XCTUnwrap(clip.strikes.dropFirst().first)
      XCTAssertEqual(hit.hitter,0)
      XCTAssertTrue(clip.strikes.first?.serve == true)
      let index = Int((hit.time/tick).rounded())
      guard clip.frames.indices.contains(index-1), clip.frames.indices.contains(index) else {
        return XCTFail("Missing receive frames on \(surface)")
      }
      let before = clip.frames[index-1].near, contact = clip.frames[index].near
      XCTAssertGreaterThan(before.supportGrip,0.95)
      XCTAssertGreaterThan(contact.supportGrip,0.95)
      for hand in [BodyJoint.grip,.leftHand] {
        XCTAssertLessThan(simd_distance(before[hand],contact[hand]),0.10,"\(surface) \(hand)")
      }
      XCTAssertGreaterThan(before[.strings].z,contact[.strings].z)
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      let prior = try XCTUnwrap(clip.frame(at:hit.time-tick/2)).near
      let replay = try XCTUnwrap(clip.frame(at:hit.time)).near
      XCTAssertGreaterThan(prior[.strings].z,replay[.strings].z)
      XCTAssertLessThan(simd_distance(replay[.strings],hit.point),0.0001)
    }
  }

  func testRunningSliceMeetsTheServeWithoutReversingTheWrist() throws {
    for model in [AthleteModel.mara,.tessa,.bea,.sara] {
      let clip = fittedReplay([model,.raul],surface:.hard,seed:20793,through:5,plan:.approach)
      let hit = try XCTUnwrap(clip.strikes.dropFirst().first)
      let index = Int((hit.time/tick).rounded())
      let contact = clip.frames[index].near
      XCTAssertTrue(contact.saraTouch)
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      // The returner steps inside the service trajectory. The racket
      // should arrive at the meeting point without reaching past it.
      let previous = clip.frames[index-1].near
      XCTAssertLessThan(simd_distance(previous[.strings],hit.point),0.09,model.rawValue)
      for i in (index-12)...index {
        let a = clip.frames[i-1].near, b = clip.frames[i].near
        for joint: BodyJoint in [.leftElbow,.rightElbow,b.racketHand] {
          XCTAssertLessThan(simd_distance(a[joint],b[joint]),0.18,
            "\(model.rawValue) \(joint) at \(i-index)")
        }
      }
    }
  }

  func testGuidedApproachKeepsTheGripMovingThroughLowContacts() throws {
    for (model,surface,seed,point,index,limit) in [
      (AthleteModel.zuri,CourtSurface.hard,20793,5,3,Float(0.14)),
      (.sara,.clay,20053,2,6,0.19)
    ] {
      let clip = fittedReplay([model,.raul],surface:surface,seed:seed,through:point,plan:.approach)
      let strike = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertEqual(strike.hitter,0)
      let impact = Int((strike.time/tick).rounded())
      for replay in [false,true] {
        func sample(_ offset: Int) throws -> AthletePose {
          if replay { return try XCTUnwrap(clip.frame(at:strike.time+Double(offset)*tick)).near }
          return clip.frames[impact+offset].near
        }
        let contact = try sample(0)
        XCTAssertLessThan(simd_distance(contact[.strings],strike.point),0.0001)
        var prior = try sample(-12)
        for offset in -11...3 {
          let pose = try sample(offset)
          XCTAssertLessThan(simd_distance(prior[pose.racketHand],pose[pose.racketHand]),limit,
            "\(model.rawValue) replay=\(replay) at \(offset)")
          prior = pose
        }
      }
    }
  }

  func testGuidedTurnsAndVolleyRecoveryAtThirtyHertz() throws {
    // Check the four-tick interval around each change of direction.
    // The single-tick contact checks miss the combined turn and stride.
    for (model,surface,seed,point,index,joint,end,replay,limit) in [
      (AthleteModel.sara,CourtSurface.clay,20053,2,6,BodyJoint.leftElbow,-8,false,Float(0.30)),
      (.tessa,.hard,20793,7,6,.leftHand,-8,false,0.295),
      (.tessa,.hard,20793,5,3,.leftHand,-16,true,0.295),
      (.zuri,.hard,20793,5,3,.grip,-12,false,0.28),
      (.lina,.hard,20793,5,3,.rightShoe,32,true,0.10)
    ] {
      let clip = fittedReplay([model,.raul],surface:surface,seed:seed,through:point,plan:.approach)
      let strike = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertEqual(strike.hitter,0)
      let impact = Int((strike.time/tick).rounded())
      func pose(_ offset: Int) throws -> AthletePose {
        if replay { return try XCTUnwrap(clip.frame(at:strike.time+Double(offset)*tick)).near }
        return clip.frames[impact+offset].near
      }
      let before = try pose(end-4), after = try pose(end)
      XCTAssertLessThan(simd_distance(before[joint],after[joint]),limit,
        "\(model.rawValue) \(joint) replay=\(replay) at \(end)")
      XCTAssertLessThan(simd_distance(try pose(0)[.strings],strike.point),0.0001)
    }
  }

  func testWomenPrepareTheWideClayReturnBeforeTheLastStride() throws {
    for model in AthleteModel.allCases where model.isWoman {
      let clip = fittedReplay([model,.raul],surface:.clay,seed:20053,through:1,plan:.approach)
      let hit = try XCTUnwrap(clip.strikes.dropFirst().first)
      XCTAssertEqual(hit.hitter,0)
      let impact = Int((hit.time/tick).rounded())
      // Sample both the recorded live pose and replay, including the
      // last step before the running save and the start of recovery.
      for replay in [false,true] {
        func pose(_ offset: Int) throws -> AthletePose {
          if replay { return try XCTUnwrap(clip.frame(at:hit.time+Double(offset)*tick)).near }
          return clip.frames[impact+offset].near
        }
        let contact = try pose(0)
        XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001,model.rawValue)
        // Include the first shoulder turn and every possible phase of a
        // 30 Hz sample. A single phase can miss a fast crossover entirely.
        let samples = try (-60...12).map(pose)
        for (i,current) in samples.enumerated() where i >= 4 {
          let offset = i-60
          let previous = samples[i-4]
          for joint: BodyJoint in [.leftElbow,.rightElbow,.leftKnee,.rightKnee,.leftShoe,.rightShoe] {
            let limit: Float = joint == .leftShoe || joint == .rightShoe ? 0.29 : 0.325
            XCTAssertLessThan(simd_distance(previous[joint],current[joint]),limit,
              "\(model.rawValue) \(joint) replay=\(replay) at \(offset)")
          }
        }
      }
    }
  }

  func testWomensFittedReplayAndVictoryRespectRacketSide() throws {
    for model in AthleteModel.allCases where model.isWoman {
      let clip = fittedReplay([model,.raul],surface:.grass,seed:30823,through:3,plan:.shortAngles)
      let hits = clip.strikes.filter { $0.hitter == 0 }
      XCTAssertFalse(hits.isEmpty,model.rawValue)
      for hit in hits {
        let pose = try XCTUnwrap(clip.frame(at:hit.time)).near
        XCTAssertTrue(pose.fittedMatch,model.rawValue)
        XCTAssertEqual(pose.leftHanded,model.leftHanded)
        XCTAssertLessThan(simd_distance(pose[.strings],hit.point),0.0001)
        for hz in [30,48,60,80,120,240] {
          for delta in [-1.0,1.0] {
            let t = hit.time+delta/Double(hz)
            guard t >= 0, t <= clip.duration else { continue }
            let sample = try XCTUnwrap(clip.frame(at:t)).near
            XCTAssertEqual(simd_distance(sample[.strings],sample[sample.racketHand]),0.49,accuracy:0.0001)
          }
        }
      }
      let walk = try XCTUnwrap(WinnerWalk(shot:clip,winner:0,celebration:.matchWin))
      let start = walk.sample(at:0,leftHanded:model.leftHanded).pose
      let high = walk.sample(at:0.94,leftHanded:model.leftHanded).pose
      XCTAssertEqual(high[.leftShoe],start[.leftShoe])
      XCTAssertEqual(high[.rightShoe],start[.rightShoe])
      XCTAssertGreaterThan(high[high.racketHand].y,high[model.leftHanded ? .leftShoulder : .rightShoulder].y+0.25)
      XCTAssertNotNil(walk.victoryCamera(aspect:0.46))
    }
  }

  func testSaraVictoryLoadsBeforeTheAsymmetricRaiseAndKeepsBothSolesDown() throws {
    let clip = fittedReplay([.sara,.raul],surface:.hard,seed:10057,through:12)
    let walk = try XCTUnwrap(WinnerWalk(shot:clip,winner:0,celebration:.matchWin))
    let start = walk.sample(at:0).pose, load = walk.sample(at:0.22).pose
    let leading = walk.sample(at:0.50).pose, high = walk.sample(at:0.94).pose
    XCTAssertLessThan(load[.rightHip].y,start[.rightHip].y-0.03)
    XCTAssertGreaterThan(leading[.leftHand].y,leading[.grip].y+0.15)
    XCTAssertGreaterThan(high[.grip].y,high[.rightShoulder].y+0.30)
    XCTAssertGreaterThan(high[.leftHand].y,high[.leftShoulder].y+0.32)
    XCTAssertGreaterThan(high.smile.x,0.8)
    let cameras = try [Float(0.46),0.52,0.75,1.50].map { ($0,try XCTUnwrap(walk.victoryCamera(aspect:$0))) }
    var maximum: Float = 0
    var prior = start
    for i in 1...480 {
      let p = walk.sample(at:Double(i)/240).pose
      XCTAssertEqual(p[.leftShoe],start[.leftShoe])
      XCTAssertEqual(p[.rightShoe],start[.rightShoe])
      XCTAssertEqual(simd_distance(p[.grip],p[.strings]),0.49,accuracy:0.0001)
      XCTAssertLessThan(simd_distance(p[.strings],prior[.strings]),0.032)
      let tip = p[.strings]+simd_normalize(p[.strings]-p[.grip])*0.19
      for (aspect,camera) in cameras {
        for mark in [tip,p[.leftHand],p[.leftShoe],p[.rightShoe],p[.grip]] {
          let screen = camera.projected(walk.origin+mark,aspect:aspect)
          maximum = max(maximum,abs(screen.x),abs(screen.y))
        }
      }
      prior = p
    }
    XCTAssertLessThan(maximum,0.96)
  }

  func testSaraStepsThroughVolleysOnBothWings() throws {
    for (surface,seed,point,index) in [(CourtSurface.hard,10031,5,3),(.grass,10133,10,6),(.clay,10152,4,15)] {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertEqual(hit.hitter,0)
      let contact = try XCTUnwrap(clip.frame(at:hit.time)).near
      XCTAssertTrue(contact.saraVolley)
      XCTAssertFalse(contact.saraGroundstroke)
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      XCTAssertGreaterThan(contact[.head].z-hit.point.z,0.10)
      let before = try XCTUnwrap(clip.frame(at:hit.time-tick/2)).near
      let after = try XCTUnwrap(clip.frame(at:hit.time+tick/2)).near
      XCTAssertGreaterThan(before[.strings].z-after[.strings].z,0.004)
      let sole = 0.06+0.14*sin(contact.heelPitch)
      XCTAssertLessThan(min(contact[.leftShoe].y,contact[.rightShoe].y)-sole,0.025)
      for i in -60...60 {
        let sample = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2))
        XCTAssertLessThan(simd_distance(sample.near[.grip],sample.near[.rightShoulder]),0.665)
        XCTAssertEqual(simd_distance(sample.near[.grip],sample.near[.strings]),0.49,accuracy:0.001)
        XCTAssertFalse(sample.far.saraVolley || sample.far.saraSmash)
        XCTAssertEqual(sample.far.reachTransfer,.zero)
      }
    }
  }

  func testSaraClearsHerTempleOnALateLowBlockAndAHighVolley() throws {
    let cases: [(CourtSurface,Int,Int,Int,RallyPlan)] = [
      (.hard,10167,5,5,.balanced),(.clay,10235,1,9,.balanced),(.grass,21388,17,9,.approach)
    ]
    for (surface,seed,point,index,plan) in cases {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:plan)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      let strike = try XCTUnwrap(clip.frame(at:hit.time)).near
      XCTAssertTrue(strike.saraVolley)
      XCTAssertLessThan(simd_distance(strike[.strings],hit.point),0.0001)
      for i in -72...72 {
        let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).near
        let axis = pose[.strings]-pose[.grip]
        let along = simd_dot(pose[.head]-pose[.grip],axis)/simd_length_squared(axis)
        let closest = pose[.grip]+axis*min(1,max(0,along))
        XCTAssertGreaterThan(simd_distance(pose[.head],closest),0.15)
      }
    }
  }

  func testSaraPunchesForwardOnTheFarSideAndRecoversWithoutAShoeJump() throws {
    let clip = fittedReplay([.raul,.sara],surface:.hard,seed:10194,through:5)
    let hit = try XCTUnwrap(clip.strikes.dropFirst(8).first)
    XCTAssertEqual(hit.hitter,1)
    let contact = try XCTUnwrap(clip.frame(at:hit.time))
    XCTAssertTrue(contact.far.saraVolley)
    XCTAssertFalse(contact.near.saraVolley)
    XCTAssertLessThan(simd_distance(contact.far[.strings],hit.point),0.0001)
    let before = try XCTUnwrap(clip.frame(at:hit.time-tick/2)).far
    let after = try XCTUnwrap(clip.frame(at:hit.time+tick/2)).far
    XCTAssertGreaterThan(after[.strings].z-before[.strings].z,0.004)

    // This second point used to release the crossing foot on the
    // last frame of the racket recovery, well before its own landing.
    let rally = fittedReplay([.sara,.raul],surface:.hard,seed:10089,through:4)
    let block = try XCTUnwrap(rally.strikes.dropFirst(7).first)
    var previous: AthletePose?
    var velocity: CourtPoint3D?
    for i in 84...128 {
      let pose = try XCTUnwrap(rally.frame(at:block.time+Double(i)*tick/2)).near
      if let previous {
        let step = pose[.leftShoe]-previous[.leftShoe]
        if let velocity { XCTAssertLessThan(simd_length(step-velocity),0.015) }
        velocity = step
      }
      previous = pose
    }
  }

  func testSaraCradlesTheServiceBallAndKeepsTheStrikeFixed() throws {
    for point in [2,3] {
      let rally = fittedReplay([.sara,.raul],surface:.hard,seed:10063,through:point)
      let serve = try XCTUnwrap(rally.strikes.first)
      XCTAssertTrue(serve.serve)
      XCTAssertEqual(serve.hitter,0)
      for sample in -224 ... -160 {
        let frame = try XCTUnwrap(rally.frame(at:serve.time+Double(sample)*tick/2))
        XCTAssertLessThan(simd_distance(frame.near[.leftHand],frame.ball),0.006)
      }
      let pose = try XCTUnwrap(rally.frame(at:serve.time)).near
      XCTAssertLessThan(simd_distance(pose[.strings],serve.point),0.0001)
    }
  }

  func testSaraCarriesStretchedPickupsForwardWithoutMovingContact() throws {
    for (surface,seed,point,index) in [(CourtSurface.clay,30335,5,11),(.grass,31061,1,15),
                                      (.hard,30363,6,6),(.hard,30931,5,19)] {
      let replay = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:.shortAngles)
      let hit = try XCTUnwrap(replay.strikes.dropFirst(index).first)
      let contact = try XCTUnwrap(replay.frame(at:hit.time)).near
      XCTAssertTrue(contact.saraTouch)
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      let before = try XCTUnwrap(replay.frame(at:hit.time-tick/2)).near
      XCTAssertGreaterThan(before[.strings].z,contact[.strings].z)
      for i in -36...36 {
        let pose = try XCTUnwrap(replay.frame(at:hit.time+Double(i)*tick/2)).near
        XCTAssertEqual(simd_distance(pose[.strings],pose[.grip]),0.49,accuracy:0.001)
        XCTAssertEqual(simd_distance(pose[.strings],pose[.racketEdge]),0.132,accuracy:0.001)
      }
      let reverse = try XCTUnwrap(replay.frame(at:hit.time-tick/2)).near
      XCTAssertEqual(reverse[.strings],before[.strings])
    }
  }

  func testSaraSeparatesHerShoesBeforeDuringAndAfterNetContact() throws {
    let cases: [(CourtSurface,Int,Int,Int,ClosedRange<Int>)] = [
      (.hard,20021,6,7,-192 ... -158),
      (.hard,20231,5,7,-24 ... 24),
      (.clay,20108,1,11,4 ... 52)
    ]
    for (surface,seed,point,index,window) in cases {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:.approach)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertEqual(hit.hitter,0)
      var previous: AthletePose?, before: AthletePose?
      for i in window {
        let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).near
        XCTAssertGreaterThan(simd_distance(pose[.leftShoe],pose[.rightShoe]),0.14,"seed \(seed), sample \(i)")
        if let last = previous, let first = before {
          for foot: BodyJoint in [.leftShoe,.rightShoe] {
            let change = (pose[foot]-last[foot])-(last[foot]-first[foot])
            XCTAssertLessThan(simd_length(change),0.018,"seed \(seed), sample \(i)")
          }
        }
        before = previous
        previous = pose
      }
    }
  }

  func testSaraClearsTheTrailingFootWhenReversingIntoAVolley() throws {
    let cases: [(CourtSurface,Int,Int,Int,RallyPlan)] = [
      (.hard,31392,7,4,.shortAngles),(.grass,30823,3,4,.shortAngles),
      (.clay,21637,3,8,.approach),(.hard,20059,7,4,.approach)
    ]
    for (surface,seed,point,index,plan) in cases {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:plan)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      for i in -68...0 {
        let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).near
        XCTAssertGreaterThan(simd_distance(pose[.leftShoe],pose[.rightShoe]),0.145)
      }
    }
  }

  func testSaraKeepsTheRacketSteadyWhenTurningTheFaceOnLowPickups() throws {
    for (surface,seed,point,index) in [(CourtSurface.clay,30928,9,3),(.grass,30661,7,7),(.grass,31596,1,3)] {
      let rally = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:.shortAngles)
      let hit = try XCTUnwrap(rally.strikes.dropFirst(index).first)
      let contact = try XCTUnwrap(rally.frame(at:hit.time)).near
      XCTAssertTrue(contact.saraVolley)
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      var previous: CourtPoint3D?
      var velocity: CourtPoint3D?
      for i in -84...24 {
        let pose = try XCTUnwrap(rally.frame(at:hit.time+Double(i)*tick/2)).near
        XCTAssertEqual(simd_distance(pose[.strings],pose[.grip]),0.49,accuracy:0.001)
        if let previous {
          let step = pose[.strings]-previous
          if let velocity { XCTAssertLessThan(simd_length(step-velocity),0.030) }
          velocity = step
        }
        previous = pose[.strings]
      }
    }
  }

  func testSaraFollowsThroughClearOfHerFaceOnCrossBodyOverheads() throws {
    for (surface,seed,point,index) in [(CourtSurface.grass,21630,1,10),(.clay,21114,2,6)] {
      let clip = fittedReplay([.sara,.raul],surface:surface,seed:seed,through:point,plan:.approach)
      let hit = try XCTUnwrap(clip.strikes.dropFirst(index).first)
      XCTAssertEqual(hit.hitter,0)
      let contact = try XCTUnwrap(clip.frame(at:hit.time)).near
      XCTAssertTrue(contact.saraSmash)
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.0001)
      for i in 0...48 {
        let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).near
        let shaft = pose[.strings]-pose[.grip]
        let projection = simd_dot(pose[.head]-pose[.grip],shaft)/simd_length_squared(shaft)
        let nearest = pose[.grip]+shaft*min(1,max(0,projection))
        XCTAssertGreaterThan(simd_distance(pose[.head],nearest),0.17)
        XCTAssertEqual(simd_length(shaft),0.49,accuracy:0.001)
        XCTAssertLessThan(simd_distance(pose[.rightShoulder],pose[.grip]),0.665)
      }
    }
  }

  func testSaraMovesUnderConsecutiveOverheadsBeforeSwingingThrough() throws {
    let rally = fittedReplay([.sara,.raul],surface:.hard,seed:10089,through:4)
    for index in [13,15] {
      let hit = try XCTUnwrap(rally.strikes.dropFirst(index).first)
      XCTAssertEqual(hit.hitter,0)
      let frame = try XCTUnwrap(rally.frame(at:hit.time))
      XCTAssertTrue(frame.near.saraSmash)
      XCTAssertFalse(frame.far.saraSmash)
      XCTAssertGreaterThan(frame.near[.head].z-hit.point.z,0.10)
      XCTAssertLessThan(simd_distance(frame.near[.strings],hit.point),0.0001)
      let before = try XCTUnwrap(rally.frame(at:hit.time-tick/2)).near
      let after = try XCTUnwrap(rally.frame(at:hit.time+tick/2)).near
      XCTAssertGreaterThan(before[.strings].z-after[.strings].z,0.05)
      var prior: AthletePose?
      for i in -96...96 {
        let pose = try XCTUnwrap(rally.frame(at:hit.time+Double(i)*tick/2)).near
        XCTAssertEqual(simd_distance(pose[.grip],pose[.strings]),0.49,accuracy:0.001)
        XCTAssertLessThan(simd_distance(pose[.rightShoulder],pose[.grip]),0.665)
        if let prior { XCTAssertLessThan(simd_distance(pose[.grip],prior[.grip]),0.065) }
        prior = pose
      }
    }
  }

  func testSaraAndRaulStayVisibleWhenTheReturnTravelsTowardTheLens() throws {
    for models: [AthleteModel] in [[.sara,.raul],[.raul,.sara]] {
      let clip = fittedReplay(models,surface:.hard,seed:17,through:3,interactive:false).winningShot(for:1)
      let hit = try XCTUnwrap(clip.strikes.last)
      let shot = try XCTUnwrap(ReplayStrokeCamera(clip))
      for aspect: Float in [0.48,804.0/1556.0,2.17] {
        let camera = shot.frame(aspect:aspect)
        let distances = stride(from:hit.time,through:shot.cutToCourt,by:tick/2).compactMap {
          clip.ball(at:$0).map { simd_distance(camera.eye,$0) }
        }
        XCTAssertGreaterThan(try XCTUnwrap(distances.min()),1.25)
      }
    }
  }

  func testSaraAndRaulKeepTheSolePivotThroughPushOff() throws {
    for models: [AthleteModel] in [[.sara,.raul],[.raul,.sara]] {
      let clip = fittedReplay(models,surface:.hard,seed:17,through:3,interactive:false)
      let hit = try XCTUnwrap(clip.strikes.last)
      XCTAssertEqual(hit.hitter,1)
      var previous: Float?
      var samples = 0
      for i in 0...38 {
        let p = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).far
        guard p.plantedFoot == 0 else { previous = nil; continue }
        let heading = try XCTUnwrap(p.soleHeading).x+p.toePivotYaw.x
        if let previous {
          let change = heading-previous
          XCTAssertLessThan(abs(atan2(sin(change),cos(change))),0.04)
          samples += 1
        }
        previous = heading
      }
      XCTAssertGreaterThan(samples,20)
    }
  }

  func testSaraAndRaulClearTheirHeadsWhenTheLobGetsBehindThem() throws {
    for models: [AthleteModel] in [[.sara,.raul],[.raul,.sara]] {
      let clip = fittedReplay(models,surface:.clay,seed:10027,through:5).winningShot(for:0)
      let hit = try XCTUnwrap(clip.strikes.last)
      XCTAssertTrue(hit.jumpingSmash)
      let contact = try XCTUnwrap(clip.frame(at:hit.time)).near
      if models[0] == .sara {
        XCTAssertTrue(contact.saraSmash)
        XCTAssertGreaterThan(contact[.head].z-contact[.grip].z,0.12)
      } else {
        XCTAssertGreaterThan(contact[.grip].z-contact[.head].z,0.20)
      }
      XCTAssertLessThan(simd_distance(contact[.strings],hit.point),0.001)
      var prior = contact
      for i in 1...48 {
        let pose = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).near
        XCTAssertGreaterThan(simd_distance(pose[.grip],pose[.head]),0.18)
        XCTAssertLessThan(simd_distance(pose[.grip],pose[.rightShoulder]),0.665)
        XCTAssertLessThan(simd_distance(pose[.grip],prior[.grip]),0.055)
        XCTAssertEqual(simd_distance(pose[.grip],pose[.strings]),0.49,accuracy:0.001)
        prior = pose
      }
    }
  }

  func testSaraAndRaulLowPickupCameraAvoidsTheUmpire() throws {
    for models: [AthleteModel] in [[.sara,.raul],[.raul,.sara]] {
      let clip = fittedReplay(models,surface:.grass,seed:10004,through:1).winningShot(for:0)
      let hit = try XCTUnwrap(clip.strikes.last)
      XCTAssertLessThan(hit.point.y,0.60)
      let shot = try XCTUnwrap(ReplayStrokeCamera(clip))
      for aspect: Float in [0.48,804.0/1556.0,2.17] {
        let camera = shot.frame(aspect:aspect)
        XCTAssertFalse(ReplayStrokeCamera.obstructed(camera))
        let pose = try XCTUnwrap(clip.frame(at:hit.time)).near
        for joint in [BodyJoint.head,.leftShoe,.rightShoe,.strings] {
          let point = camera.projected(pose[joint],aspect:aspect)
          XCTAssertLessThan(max(abs(point.x),abs(point.y)),1)
        }
      }
    }
  }

  func testSaraAndRaulBraceTheirDivesAndKeepTheWristInsideWideReturns() throws {
    // The same baseline sequence used to force a dive. All extensions
    // now have to start in the eight-foot zone.
    for models: [AthleteModel] in [[.sara,.raul],[.raul,.sara]] {
      var game = PracticeEngine(settings:.init(surface:.grass,allCourtTraining:false,scoring:.tiebreak))
      game.playerModels = models
      var seed: UInt64 = 81
      func random() -> Double {
        seed = seed &* 6364136223846793005 &+ 1
        return Double(seed >> 32)/4294967296
      }
      var returns = 0
      for point in 1...7 {
        game.start(random:random)
        var motion = CourtPerformance(game:game)
        var last = -1
        for _ in 0..<12000 {
          guard game.needsSimulation else { break }
          if game.humanServing && game.phase == .serving {
            game.requestServe(0)
            game.swingAtTestToss(0)
          }
          if game.phase == .live, let flight = game.flight, game.contactSerial != last {
            last = game.contactSerial
            if flight.hitter == 1 {
              game.apply(.guidedMove(.receive),side:0)
              let targets = [1.5,6.4,3.4,5.1,0.9,7.4]
              let x = targets[(point+last)%targets.count]
              game.selectShotSwipe(Vec(x:0,y:-108),side:0,displayedLanding:Vec(x:x,y:1.7))
            } else {
              recoverForPoseFixture(&game)
            }
          }
          game.step(tick,interactiveRally:true,random:random)
          motion.update(game:game,dt:tick)
        }
        let clip = motion.replay
        for hit in clip.strikes where hit.hitter == 0 {
          let pose = try XCTUnwrap(clip.frame(at:hit.time)).near
          XCTAssertLessThan(simd_distance(pose[.strings],hit.point),0.001)
          if pose.lateLunge {
            XCTAssertGreaterThan(pose[.strings].x-pose[.grip].x,0.15)
            XCTAssertLessThan(pose[.rightShoulder].x,pose[.grip].x+0.15)
            XCTAssertGreaterThan(pose[.rightShoulder].z,hit.point.z)
          }
          returns += 1
          XCTAssertLessThan(pose.diveWeight,0.9)
        }
      }
      XCTAssertGreaterThan(returns,0)
      // A genuinely wide pass at the net still needs a full brace.
      for wing in [-1.0,1.0] {
        var netGame = PracticeEngine(settings:.init(local:true,surface:.grass,allCourtTraining:false))
        netGame.playerModels = models
        netGame.phase = .live
        netGame.players[0].pos = Vec(x:4.1,y:PracticeEngine.net+2.15)
        netGame.players[1].pos = Vec(x:4.1-wing*0.7,y:0.65)
        for side in 0...1 { netGame.players[side].destination = netGame.players[side].pos }
        netGame.launch(1,aim:Vec(x:4.1+wing*2.85,y:13.4),kind:.cross)
        var motion = CourtPerformance(game:netGame)
        for _ in 0..<170 {
          netGame.step(tick,interactiveRally:true,random:{0.81})
          motion.update(game:netGame,dt:tick)
        }
        let clip = motion.replay
        let hit = try XCTUnwrap(clip.strikes.first { $0.hitter == 0 })
        let pose = try XCTUnwrap(clip.frame(at:hit.time)).near
        XCTAssertGreaterThan(pose.diveWeight,0.9)
        XCTAssertLessThan(simd_distance(pose[.strings],hit.point),0.001)
        for i in 38...76 {
          let p = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*tick/2)).near
          XCTAssertGreaterThan(p.floorBrace,0.90)
          XCTAssertLessThan(p[.leftHand].y,0.085)
          XCTAssertLessThan(p[.leftKnee].y,p[.leftHip].y+0.04)
          XCTAssertLessThan(p[.rightKnee].y,p[.rightHip].y+0.04)
        }
      }
    }
  }

  func testSaraRaulTiebreakKeepsStrikeFramesAndSmoothsRecovery() throws {
    var game = PracticeEngine(settings:.init(allCourtTraining:false,scoring:.tiebreak))
    game.playerModels = [.sara,.raul]
    var seed: UInt64 = 98
    func random() -> Double {
      seed = seed &* 6364136223846793005 &+ 1
      return Double(seed >> 32)/4294967296
    }
    var maxHead: Float = 0, maxHand: Float = 0
    var maxQuarterHead: Float = 0, maxQuarterGrip: Float = 0
    var maxArmError: Float = 0, maxReach: Float = 0, maxLeg: Float = 0
    var hitters = Set<Int>()
    for _ in 0..<25 where game.phase != .finished {
      game.start(random:random)
      var motion = CourtPerformance(game:game)
      for _ in 0..<7200 {
        guard game.needsSimulation else { break }
        if game.phase == .serving && game.humanServing {
          game.requestServe(game.scoring.server)
          game.swingAtTestToss(game.scoring.server)
        }
        game.step(tick,random:random)
        motion.update(game:game,dt:tick)
      }
      let clip = motion.replay
      for strike in clip.strikes {
        hitters.insert(strike.hitter)
        let frame = try XCTUnwrap(clip.frame(at:strike.time))
        let hitter = strike.hitter == 0 ? frame.near : frame.far
        XCTAssertLessThan(simd_distance(hitter[.strings],strike.point),0.0001)
        // Compare the two visible steps on either side of impact. A
        // correct contact position alone cannot detect a stopped racket.
        let key: KeyPath<RallyFrame,AthletePose> = strike.hitter == 0 ? \.near : \.far
        let before = try XCTUnwrap(clip.frame(at:strike.time-tick/2))[keyPath:key]
        let after = try XCTUnwrap(clip.frame(at:strike.time+tick/2))[keyPath:key]
        let incoming = hitter[.strings]-before[.strings]
        let outgoing = after[.strings]-hitter[.strings]
        XCTAssertLessThan(simd_distance(incoming,outgoing),0.026)
      }
      var previous: RallyFrame?
      for (i,raw) in clip.frames.enumerated() {
        let frame = try XCTUnwrap(clip.frame(at:Double(i)*tick))
        defer { previous = frame }
        XCTAssertLessThan(simd_distance(frame.ball,raw.ball),0.0001)
        guard let previous, let now = frame.near.sampleTime, let then = previous.near.sampleTime,
              now-then < tick*1.1 else { continue } // Skip the cut between service attempts.
        // At 60 Hz, quarter speed displays two samples per 120 Hz tick.
        let middle = try XCTUnwrap(clip.frame(at:(Double(i)-0.5)*tick))
        for (start,mid,end) in [(previous.near,middle.near,frame.near),(previous.far,middle.far,frame.far)] {
          for (a,b) in [(start,mid),(mid,end)] {
            maxQuarterHead = max(maxQuarterHead,simd_distance(a[.head],b[.head]))
            maxQuarterGrip = max(maxQuarterGrip,simd_distance(a[.grip],b[.grip]))
            maxArmError = max(maxArmError,abs(simd_distance(b[.rightShoulder],b[.rightElbow])-0.34))
            maxReach = max(maxReach,simd_distance(b[.rightShoulder],b[.grip]))
            maxLeg = max(maxLeg,simd_distance(b[.leftHip],b.ankleTarget(0)),simd_distance(b[.rightHip],b.ankleTarget(1)))
            XCTAssertEqual(simd_distance(b[.grip],b[.strings]),0.49,accuracy:0.001)
            if b.floorBrace > 0.8 {
              XCTAssertLessThan(b.supportGrip,0.05)
            }
          }
        }
        for (a,b,source) in [(previous.near,frame.near,raw.near),(previous.far,frame.far,raw.far)] {
          maxHead = max(maxHead,simd_distance(a[.head],b[.head]))
          maxHand = max(maxHand,simd_distance(a[a.racketHand],b[b.racketHand]))
          XCTAssertEqual(simd_distance(b[b.racketHand],b[.strings]),0.49,accuracy:0.001)
          if let foot = source.plantedFoot {
            let shoe: BodyJoint = foot == 0 ? .leftShoe : .rightShoe
            XCTAssertLessThan(simd_distance(b[shoe],source[shoe]),0.0001)
          }
        }
      }
    }
    XCTAssertEqual(game.phase,.finished)
    XCTAssertEqual(hitters,[0,1])
    XCTAssertLessThan(maxHead,0.10)
    XCTAssertLessThan(maxHand,0.19)
    XCTAssertLessThan(maxQuarterHead,0.04)
    XCTAssertLessThan(maxQuarterGrip,0.065)
    XCTAssertLessThan(maxArmError,0.001)
    XCTAssertLessThan(maxReach,0.68)
    XCTAssertLessThan(maxLeg,0.941)
  }
}

extension PointReplayTests {
  func testStandaloneSmashRestoresAboveShoulderOnBothEnds() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init())
      game.playerModels = [.sara,.raul]
      game.phase = .live
      game.players[side].pos = Vec(x:3.9,y:PracticeEngine.net + (side == 0 ? 1.8 : -1.8))
      game.launch(side,aim:Vec(x:7.3,y:side == 0 ? 3.6 : 20),kind:.line,stroke:.overhead)
      let replay = PointReplay.restoredFlight(from:game)
      let frame = try XCTUnwrap(replay.frame(at:0))
      let pose = side == 0 ? frame.near : frame.far
      XCTAssertGreaterThan(frame.ball.y,pose[.head].y+0.30)
      XCTAssertGreaterThan(pose[pose.racketHand].y,pose[.rightShoulder].y)
      XCTAssertLessThan(simd_distance(pose[.strings],frame.ball),0.0001)
    }
  }
}
