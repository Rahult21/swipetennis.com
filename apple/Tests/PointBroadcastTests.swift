import XCTest
import simd
@testable import TennisCore

final class PointBroadcastTests: XCTestCase {
  private func rally(_ strokes: [(Int, Int, Bool)]) -> PointReplay {
    var game = PracticeEngine(settings:.init(local:true))
    game.phase = .live
    let frame = RallyFrame(near:.init(),far:.init(),ball:[1,1,1])
    var clip = PointReplay()
    for sample in 0..<480 {
      let event = strokes.first { $0.0 == sample }
      if let (_,hitter,fault) = event {
        game.launch(hitter,aim:Vec(x:4,y:12),kind:.cross)
        if fault { game.flight?.fault = "long" }
      }
      clip.record(frame,game:game,hit:event != nil)
    }
    return clip
  }
  func testGesturesAvoidRepeatsAndHaveDistinctPoses() {
    for gesture in WinnerCelebration.gestures {
      for i in 0...100 {
        XCTAssertNotEqual(gesture,WinnerCelebration.draw(from:WinnerCelebration.gestures,
          avoiding:gesture,random:{ Double(i)/100 }))
      }
    }
    let pump = AthletePose.winnerReaction(at:0.49,celebration:.doublePump)
    let tap = AthletePose.winnerReaction(at:0.89,celebration:.chestTap)
    let ear = AthletePose.winnerReaction(at:0.8,celebration:.cupEar)
    let salute = AthletePose.winnerReaction(at:0.8,celebration:.racketSalute)
    XCTAssertLessThan(pump[.leftHand].y,tap[.leftHand].y-0.08)
    XCTAssertLessThan(simd_distance(ear[.leftHand],ear[.head]),0.30)
    XCTAssertGreaterThan(salute[.strings].y,salute[.head].y+0.35)
  }

  func testFlightCutsKeepCrosscourtBallInBothOrientations() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init(local:true))
      game.phase = .live
      game.launch(side,aim:Vec(x:7,y:3),kind:.cross)
      var clip = PointReplay()
      for i in 0...210 {
        let u = Float(i-66)/108
        let z = side == 0 ? 22-19*u : 2+19*u
        let ball = CourtPoint3D(1+6*u,abs(1-u)*(1+2*u),z)
        var frame = RallyFrame(near:.init(),far:.init(),ball:ball)
        if i == 174 { frame.bounce = .init(serial:1,position:ball.courtPosition,direction:0,surface:.hard,age:0) }
        clip.record(frame,game:game,hit:i == 66)
      }
      for aspect: Float in [0.46,2.17] {
        let cameras = try XCTUnwrap(ReplayFlightCameras(clip,aspect:aspect))
        XCTAssertNil(cameras.camera(at:0.55,stroke:nil))
        let plan = PointBroadcast(clip,celebration:.risingFist)
        XCTAssertEqual(plan.end,174*PointReplay.tick+0.10,accuracy:0.00001)
        XCTAssertEqual(plan.start,66*PointReplay.tick-0.14,accuracy:0.00001)
        XCTAssertGreaterThan(cameras.finish,cameras.cut)
        XCTAssertNotEqual(cameras.flight.eye,cameras.landing.eye)
        for t in stride(from:cameras.cut,through:1.5,by:PointReplay.tick) {
          let lens = try XCTUnwrap(cameras.camera(at:t,stroke:nil))
          XCTAssertGreaterThanOrEqual(simd_distance(lens.eye,lens.target),6.0959)
          let screen = lens.projected(try XCTUnwrap(clip.ball(at:t)),aspect:aspect)
          XCTAssertLessThan(max(abs(screen.x),abs(screen.y)),0.8)
        }
      }
    }
  }

  func testOnlyInsideWinnersBelongToTheLocalViewer() {
    for side in 0...1 {
      func scored(_ y: Double, x: Double = 4, serve: Bool = false, fault: String? = nil) -> PracticeEngine {
        var game = PracticeEngine(settings:.init())
        game.phase = .live
        game.players[side].pos = Vec(x:x,y:y)
        game.launch(side,aim:Vec(x:4,y:PracticeEngine.net),kind:.cross,fault:fault,serve:serve)
        game.players[side].pos = Vec(x:4,y:PracticeEngine.net)
        game.end(fault == nil ? side : 1-side,reason:"",tip:"")
        return game
      }
      let inside = side == 0 ? 20.0 : 4.0
      XCTAssertTrue(scored(inside).qualifiesForReplay(viewer:side))
      XCTAssertFalse(scored(inside).qualifiesForReplay(viewer:1-side))
      XCTAssertFalse(scored(side == 0 ? PracticeEngine.length : 0).qualifiesForReplay(viewer:side))
      XCTAssertFalse(scored(inside,x:-0.2).qualifiesForReplay(viewer:side))
      XCTAssertFalse(scored(inside,serve:true).qualifiesForReplay(viewer:side))
      XCTAssertFalse(scored(inside,fault:"long").qualifiesForReplay(viewer:1-side))
    }
  }

  func testLongRallyStartsAtSevenReturnsAndExcludesBothServeAttempts() throws {
    for returns in [6,7] {
      var game = PracticeEngine(settings:.init())
      game.phase = .live
      let aim = Vec(x:4,y:4)
      game.launch(0,aim:aim,kind:.line,fault:"wide",serve:true)
      game.launch(0,aim:aim,kind:.line,serve:true,serveNumber:2)
      for i in 0..<returns { game.launch(1-i%2,aim:aim,kind:.cross) }
      game.end(0,reason:"",tip:"")
      let restored = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
      for viewer in 0...1 { XCTAssertEqual(restored.qualifiesForReplay(viewer:viewer),returns == 7) }
      XCTAssertTrue(PointReplay.restoredFlight(from:restored).canPlay)
    }
  }

  func testSavedAndConvertedMatchPointsQualifyForBothViewers() {
    for format in PracticeScoring.allCases {
      var game = PracticeEngine(settings:.init(scoring:format))
      game.scoring = PracticeScore(format:format,oneGame:true)
      for _ in 0..<(format == .tennis ? 3 : 6) { game.scoring.award(1) }
      for winner in [0,1] {
        var point = game
        point.phase = .live
        point.launch(1-winner,aim:Vec(x:3,y:12),kind:.line,fault:"long")
        point.end(winner,reason:"",tip:"")
        for viewer in 0...1 { XCTAssertTrue(point.qualifiesForReplay(viewer:viewer)) }
      }
    }
  }

  func testNetPointFramesTheRaisedHandBeforeTheWalkBack() {
    for side in 0...1 {
      let origin = Vec(x:3.6,y:side == 0 ? 14.4 : 9.3)
      let walk = BaselineWalk(side:side,origin:origin)
      let hold = walk.pose(at:0.55,reduceMotion:false), nod = walk.pose(at:0.74,reduceMotion:false)
      XCTAssertGreaterThan(hold[.leftHand].y,hold[.head].y)
      XCTAssertLessThan(nod.gaze.y,hold.gaze.y-0.3)
      XCTAssertEqual(walk.position(at:1.8),origin)
      let salute = walk.pose(at:1.8,reduceMotion:true)
      XCTAssertGreaterThan(salute[.leftHand].y,salute[.head].y)
      let finish = walk.pose(at:3,reduceMotion:false)
      XCTAssertLessThan(finish[.leftHand].y,finish[.leftShoulder].y)
      let goal = Vec(x:PracticeEngine.width/2,y:side == 0 ? PracticeEngine.length : 0)
      XCTAssertLessThan(walk.position(at:3).distance(to:goal),origin.distance(to:goal)-0.8)
      XCTAssertEqual(walk.position(at:20),goal)
      for ratio: Float in [0.46,2.16] {
        let camera = MatchCeremony.saluteView(winner:origin,side:side,aspect:ratio)
        XCTAssertLessThan(camera.eye.y,2)
        for point in [hold[.head],hold[.leftHand],hold[.leftHip],hold[.rightShoulder]] {
          let screen = camera.projected(point,aspect:ratio)
          XCTAssertLessThan(max(abs(screen.x),abs(screen.y)),0.96)
        }
        XCTAssertGreaterThan(camera.projected(hold[.leftHand],aspect:ratio).y
          - camera.projected(hold[.leftHip],aspect:ratio).y,0.75)
      }
      var game = PracticeEngine(settings:.init())
      var result = PointResolution(impact:nil,reaction:PointReaction(affirmation:TennisAffirmation.all[0]),celebration:.saluteCrowd)
      result.baselineWalk = walk
      game.pointResolution = result
      game.phase = .point
      XCTAssertFalse(game.qualifiesForReplay(viewer:side))
      XCTAssertFalse(game.dismissAffirmation())
      game.stepPointResolution(2.99)
      XCTAssertFalse(game.showsPointResult)
      game.stepPointResolution(0.01)
      XCTAssertEqual(game.players[side].pos,walk.position(at:3))
      XCTAssertTrue(game.showsPointResult)
      game.phase = .finished
      XCTAssertTrue(game.qualifiesForReplay(viewer:side))
    }
  }

  func testWinnerDriveEndsBeforeOpponentsErrorAndDoubleFaultStillHasAFilm() throws {
    let clip = rally([(60,1,false),(180,0,false),(345,1,true)])
    let shot = clip.winningShot(for:0)
    XCTAssertEqual(shot.strikes.map(\.hitter),[0])
    XCTAssertFalse(try XCTUnwrap(shot.strikes.last).fault)
    XCTAssertLessThan(shot.duration-0.55,Double(345-180)*PointReplay.tick)
    let fault = rally([(60,1,true),(280,1,true)]).winningShot(for:0)
    XCTAssertEqual(fault.strikes.count,1)
    XCTAssertTrue(try XCTUnwrap(fault.strikes.first).fault)
  }
  func testOneSecondGestureAndTwoSecondHighlightUseWallTime() throws {
    let shot = rally([(90,0,false)]).winningShot(for:0)
    let plan = PointBroadcast(shot,celebration:.risingFist)
    XCTAssertEqual(plan.reactionDuration,1)
    let plain = PointBroadcast(shot,celebration:nil)
    XCTAssertEqual(plain.duration,2)
    XCTAssertEqual(plan.duration,3)
    XCTAssertEqual(plain.sourceTime(at:0.3),plan.sourceTime(at:1.3),accuracy:0.000001)
    XCTAssertEqual(plan.sourceTime(at:0),plan.sourceTime(at:1))
    XCTAssertEqual(plan.sourceTime(at:1.3)-plan.sourceTime(at:1.1),0.1,accuracy:0.000001)
    XCTAssertEqual(plan.sourceTime(at:3),plan.end,accuracy:0.000001)
    var previous = plan.start
    for frame in 0...180 {
      let t = plan.sourceTime(at:Double(frame)/60)
      XCTAssertGreaterThanOrEqual(t,previous)
      XCTAssertLessThanOrEqual(t,shot.duration)
      previous = t
    }
  }
  func testWideHighlightKeepsFeetAndTorsoStillAndRaisesOnlyFreeHand() throws {
    for side in 0...1 {
      let clip = rally([(90,side,false)])
      let winner = try XCTUnwrap(WinnerWalk(shot:clip,winner:side,celebration:.risingFist))
      for left in [false,true] {
        let camera = winner.highlightCamera(aspect:0.46,leftHanded:left)
        XCTAssertGreaterThanOrEqual(simd_distance(camera.eye,camera.target),6.0959)
        let hand: BodyJoint = left ? .grip : .leftHand
        let base = winner.highlightPose(at:0,reduceMotion:false,leftHanded:left)
        for tick in 1...60 {
          let p = winner.highlightPose(at:Double(tick)/60,reduceMotion:false,leftHanded:left)
          for j: BodyJoint in [.leftShoe,.rightShoe,.leftHip,.rightHip,.leftShoulder,.rightShoulder,.head,.strings] {
            XCTAssertEqual(p[j],base[j])
          }
          if tick >= 30 { XCTAssertGreaterThan(p[hand].y,p[.head].y) }
          XCTAssertLessThan(abs(camera.projected(winner.origin+p[hand],aspect:0.46).x),0.95)
        }
      }
      var shot = clip
      shot.appendHandshake(from:[Vec(x:3,y:23),Vec(x:6,y:0)],winner:side)
      let h = try XCTUnwrap(shot.handshake)
      XCTAssertEqual(h.arrival-h.highlight.lowerBound,0.52,accuracy:0.0001)
      XCTAssertEqual(h.greeting(at:h.highlight.upperBound-0.001)?.speaker,1-side)
      XCTAssertEqual(h.highlight.upperBound,h.arrival+h.greetingRange(.reply).upperBound)
      XCTAssertLessThan(h.highlight.upperBound,h.duration)
    }
  }

  func testOnlyAnUnreturnedLegalWinnerCanSelectAPointCelebration() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init(local:true))
      game.phase = .live
      game.launch(side,aim:Vec(x:4,y:12),kind:.cross)
      for bucket in 0..<6 {
        let roll = { (Double(bucket)+0.5)/6.0 }
        var point = game
        point.end(side,reason:"Winner",tip:"",random:roll)
        let resolution = try XCTUnwrap(point.pointResolution)
        let saved = try JSONDecoder().decode(PointResolution.self,from:JSONEncoder().encode(resolution))
        XCTAssertEqual(saved.celebration,WinnerCelebration.gestures[bucket])
        XCTAssertNil(WinnerCelebration.select(winner:1-side,flight:game.flight,random:roll))
      }
      for fault in ["net","wide","long"] {
        game.flight?.fault = fault
        XCTAssertNil(WinnerCelebration.select(winner:side,flight:game.flight,random:{ 0 }))
        XCTAssertNil(WinnerCelebration.select(winner:1-side,flight:game.flight,random:{ 0 }))
      }
    }
    XCTAssertNil(try JSONDecoder().decode(PointResolution.self,from:Data(#"{"elapsed":0}"#.utf8)).celebration)
  }

  func testRisingFistLiftsFromWaistWithTwoSyllables() {
    let low = AthletePose.winnerReaction(at:0.22,celebration:.risingFist)
    let first = AthletePose.winnerReaction(at:0.47,celebration:.risingFist)
    let closure = AthletePose.winnerReaction(at:0.68,celebration:.risingFist)
    let second = AthletePose.winnerReaction(at:0.95,celebration:.risingFist)
    XCTAssertGreaterThan(first.jawOpen,0.6)
    XCTAssertLessThan(closure.jawOpen,0.05)
    XCTAssertGreaterThan(second.jawOpen,0.82)
    XCTAssertGreaterThan(second.lipRound,closure.lipRound)
    XCTAssertGreaterThan(second[.leftHand].y-low[.leftHand].y,0.38)
    XCTAssertGreaterThan(second.reactionFist,0.96)
    let classic = AthletePose.winnerReaction(at:0.68,celebration:.fistPump)
    XCTAssertGreaterThan(classic[.leftHand].y,classic[.head].y)
    XCTAssertLessThan(classic.gaze.x,-0.8)
    XCTAssertEqual(classic.jawOpen,0)
  }

  func testRaulWalkLiftsEachShoeAndKeepsTheSupportFootPlanted() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init(local:true))
      game.playerModels = [.raul,.raul]
      game.phase = .live
      game.launch(side,aim:Vec(x:4,y:12),kind:.cross)
      var shot = PointReplay()
      for tick in 0..<4 {
        var p = AthletePose.winnerReaction(at:0,celebration:.risingFist)
        for joint in BodyJoint.allCases { p[joint] += [Float(tick),0,side == 0 ? 16 : 6] }
        shot.record(.init(near:p,far:p,ball:[7,1,10]),game:game,hit:tick == 1)
      }
      let walk = try XCTUnwrap(WinnerWalk(shot:shot,winner:side,celebration:.risingFist))
      var peak: [Float] = [0,0]
      var previous = walk.sample(at:0)
      for tick in 1...240 {
        let frame = walk.sample(at:Double(tick)/120)
        var planted = false
        for (i,shoe) in [BodyJoint.leftShoe,.rightShoe].enumerated() {
          let foot = frame.pose[shoe]+frame.position
          peak[i] = max(peak[i],foot.y-0.060)
          let travel = simd_distance(foot,previous.pose[shoe]+previous.position)
          if abs(foot.y-0.060)<0.00001 && travel<0.0001 { planted = true }
        }
        XCTAssertTrue(planted)
        previous = frame
      }
      for height in peak { XCTAssertTrue((0.068...0.081).contains(height),"Lifted by \(height)") }
    }
  }

  func testWalkBackPlantsEachFootAndPreservesFormThroughoutAllGestures() throws {
    for side in 0...1 {
      for gesture in WinnerCelebration.gestures {
        var game = PracticeEngine(settings:.init(local:true))
        game.phase = .live
        game.launch(side,aim:Vec(x:4,y:12),kind:.cross)
        var shot = PointReplay()
        for tick in 0..<4 {
          var p = AthletePose.winnerReaction(at:0,celebration:gesture)
          for joint in BodyJoint.allCases { p[joint] += [Float(tick),0,side == 0 ? 16 : 6] }
          shot.record(.init(near:p,far:p,ball:[7,1,10]),game:game,hit:tick == 1)
        }
        let walk = try XCTUnwrap(WinnerWalk(shot:shot,winner:side,celebration:gesture))
        XCTAssertEqual(walk.origin.x,3,accuracy:0.001)
        XCTAssertNil(WinnerWalk(shot:shot,winner:1-side,celebration:gesture))
        let end = walk.sample(at:2).position
        XCTAssertGreaterThan((end.z-walk.origin.z)*(side == 0 ? 1 : -1),0.60)
        let rest = walk.sample(at:0).pose
        var previous = walk.sample(at:0)
        for tick in 1...240 {
          let frame = walk.sample(at:Double(tick)/120)
          var planted = false
          for (hip,knee,shoe) in [(BodyJoint.leftHip,BodyJoint.leftKnee,BodyJoint.leftShoe),(.rightHip,.rightKnee,.rightShoe)] {
            let ankle = frame.pose[shoe]+frame.position
            let other = previous.pose[shoe]+previous.position
            planted = planted || (abs(ankle.y-0.06)<0.00001 && simd_distance(ankle,other)<0.0001)
            XCTAssertEqual(simd_distance(frame.pose[hip],frame.pose[knee]),0.465,accuracy:0.0001)
            XCTAssertEqual(simd_distance(frame.pose[knee],frame.pose[shoe]),0.445,accuracy:0.0001)
          }
          XCTAssertTrue(planted)
          for (a,b) in [(BodyJoint.leftShoulder,BodyJoint.rightShoulder),(.leftHip,.rightHip),
                         (.leftShoulder,.leftElbow),(.leftElbow,.leftHand),(.rightShoulder,.rightElbow),
                         (.rightElbow,.grip),(.grip,.strings)] {
            XCTAssertEqual(simd_distance(frame.pose[a],frame.pose[b]),simd_distance(rest[a],rest[b]),accuracy:0.0001)
          }
          previous = frame
        }
      }
    }
  }
  func testResetFromEitherSidelineNeverCrossesFeetOrOvershootsTheBaseline() throws {
    for side in 0...1 {
      let sign: Float = side == 0 ? 1 : -1
      let baseline: Float = side == 0 ? Float(PracticeEngine.length) : 0
      for x: Float in [-1.1,4.115,9.3] {
        var game = PracticeEngine(settings:.init(local:true))
        game.phase = .live
        game.launch(side,aim:Vec(x:4,y:12),kind:.cross)
        var pose = AthletePose.winnerReaction(at:0,celebration:.risingFist)
        let hip = (pose[.leftHip]+pose[.rightHip])*0.5
        for joint in BodyJoint.allCases { pose[joint] += [x-hip.x,0,baseline-hip.z] }
        var clip = PointReplay()
        clip.record(.init(near:pose,far:pose,ball:[2,1,8]),game:game,hit:true)
        let walk = try XCTUnwrap(WinnerWalk(shot:clip,winner:side,celebration:.risingFist))
        for tick in 0...120 {
          let frame = walk.sample(at:Double(tick)/60)
          XCTAssertGreaterThan((frame.pose[.rightShoe].x-frame.pose[.leftShoe].x)*sign,0.30)
          XCTAssertEqual(frame.position.z,baseline,accuracy:0.00001)
        }
      }
    }
  }
  func testLegAndArmLengthsStayFixedEvenWhenTargetsAreUnreachable() {
    let bone = LimbGeometry(upper:0.31,lower:0.25)
    for length: Float in [0,0.01,0.135,0.5,0.565,0.9,1.5] {
      let root = SIMD3<Float>(0.1,1.2,-0.1), target = root+[length,0,0]
      let end = bone.reachable(from:root,toward:target)
      let hinge = bone.hinge(from:root,to:end,guide:root+[0.22,0.01,0],fallback:[1,0,0])
      XCTAssertEqual(simd_distance(root,hinge),bone.upper,accuracy:0.00001)
      XCTAssertEqual(simd_distance(hinge,end),bone.lower,accuracy:0.00001)
    }
  }
  func testReplayFindsOutgoingLandingWhenReturnAndIncomingBounceShareATick() throws {
    var game = PracticeEngine(settings:.init(local:true))
    game.phase = .live
    game.launch(0,aim:Vec(x:3,y:1),kind:.cross)
    var replay = PointReplay()
    var frame = RallyFrame(near:.init(),far:.init(),ball:[1,0.1,1])
    frame.bounce = BounceImpression(serial:4,position:Vec(x:2,y:20),direction:0,surface:.hard,age:0)
    replay.record(frame,game:game,hit:true)
    XCTAssertNil(replay.lastShotBounceTime)
    frame.bounce = BounceImpression(serial:5,position:Vec(x:4,y:2),direction:0,surface:.hard,age:0)
    replay.record(frame,game:game,hit:false)
    XCTAssertEqual(try XCTUnwrap(replay.lastShotBounceTime),PointReplay.tick)
  }
  func testDiscardRemovesFramesContactsDecisionsAndBounceState() {
    var clip = rally([(70,0,false),(183,1,false)])
    XCTAssertTrue(clip.canPlay)
    XCTAssertFalse(clip.decisions.isEmpty)
    clip.discard()
    XCTAssertTrue(clip.frames.isEmpty && clip.strikes.isEmpty && clip.decisions.isEmpty)
    XCTAssertNil(clip.lastShotBounceTime)
    XCTAssertNil(clip.serviceRetry)
  }
}
