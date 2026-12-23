import XCTest
import simd
@testable import TennisCore

final class MatchRealismTests: XCTestCase {
  func testOfficialSupportsAndContactThroughoutBothGreetings() {
    for woman in [false,true] {
      for right in [true,false] {
        let leg = OfficialFit.leg(right:right,seated:true,woman:woman)
        XCTAssertEqual(leg.sole.y,OfficialFit.footrest,accuracy:0.00001)
        XCTAssertLessThan(leg.knee.z,-0.40)
        XCTAssertEqual(OfficialFit.leg(right:right,seated:false,woman:woman).sole.y,0,accuracy:0.00001)
        let a = OfficialFit.tossArm(right:right,woman:woman,rotation:simd_quatf(angle:0.64,axis:[1,0,0]),snap:1)
        XCTAssertEqual(simd_distance(a.shoulder,a.elbow),0.285,accuracy:0.0001)
        XCTAssertEqual(simd_distance(a.wrist,a.elbow),0.224,accuracy:0.0001)
      }
      let scene = MatchHandshake(starts:[Vec(x:4,y:19),Vec(x:4,y:4)],ball:.zero)
      var prior = MatchHandshake.chairPose(nil,woman:woman)
      var worst: Float = 0, speed: Float = 0, bend: Float = 1
      var contacts = Set<Int>()
      for tick in 0...840 {
        let t = scene.duration-3.5+Double(tick)/240
        let g = scene.chairGreeting(at:t)
        let pose = MatchHandshake.chairPose(g,woman:woman)
        for (a,b) in [(pose.right,prior.right),(pose.left,prior.left)] {
          worst = max(worst,abs(simd_distance(a.elbow,a.palm)-0.31))
          speed = max(speed,simd_distance(a.elbow,b.elbow))
          bend = min(bend,simd_dot(simd_normalize(a.elbow-a.shoulder),a.forward))
          XCTAssertGreaterThan(simd_length(simd_cross(a.forward,a.thumb)),0.12)
        }
        XCTAssertLessThan(simd_distance(pose.left.palm,[-0.132,0.185,-0.305]),0.05)
        if let g, g.clasp == 1 {
          contacts.insert(g.side)
          XCTAssertEqual(g.reach,1)
          XCTAssertEqual(pose.right.curl,0.59,accuracy:0.001)
          let p = scene.frame(at:t)
          let player = g.side == 0 ? p.near : p.far
          XCTAssertEqual(player.fingerCurl.y,pose.right.curl,accuracy:0.001)
          let official = simd_quatf(angle: .pi/2,axis:[0,1,0]).act(pose.right.forward)
          let partner = simd_normalize(player[.grip]-player[.rightElbow])
          XCTAssertLessThan(simd_dot(official,partner),-0.75)
        }
        prior = pose
      }
      XCTAssertEqual(contacts,[0,1])
      XCTAssertLessThan(worst,0.0001)
      XCTAssertLessThan(speed,0.014)
      XCTAssertGreaterThan(bend,-0.86)
    }
  }

  func testUniformKeepsItsElbowVolumeAndWristCoverage() {
    for woman in [false,true] {
      let cloth = OfficialFit.sleeve(woman:woman,cuff:false)
      let cuff = OfficialFit.sleeve(woman:woman,cuff:true)
      XCTAssertEqual(Set(cloth.vertices.map(\.bone)),Set(0...4))
      XCTAssertTrue(cuff.vertices.allSatisfy { $0.bone == 4 })
      for mesh in [cloth,cuff] {
        XCTAssertTrue(mesh.triangles.allSatisfy { Int($0) < mesh.vertices.count })
        XCTAssertTrue(mesh.vertices.allSatisfy { abs(simd_length($0.normal)-1) < 0.0001 })
      }
      let elbow = cloth.vertices.filter { $0.bone == 2 }
      XCTAssertTrue(elbow.allSatisfy { simd_length($0.offset) > 0.049 })
      let pose = MatchHandshake.chairPose(nil,woman:woman)
      for arm in [pose.right,pose.left] {
        let hem = cuff.vertices.map { -$0.offset.y }.max()!
        XCTAssertEqual(simd_distance(arm.wrist,arm.elbow)-hem,0.010,accuracy:0.001)
        XCTAssertEqual(simd_distance(arm.frames[4].act([0,-1,0]),arm.forward),0,accuracy:0.0001)
      }
    }
  }

  func testUmpireCoinFollowsGravityAndSettlesWithTheResultUp() {
    let release = CourtPoint3D(4.9,1.29,12.02)
    let hand = CourtPoint3D(4.8,1.22,12.00)
    XCTAssertEqual(MatchCoinToss.flightProgress(at:MatchCoinToss.releaseTime),0)
    XCTAssertEqual(MatchCoinToss.flightProgress(at:MatchCoinToss.catchTime),1)
    XCTAssertEqual(MatchCoinToss.coinPosition(from:release,to:hand,progress:0),release)
    XCTAssertEqual(simd_distance(MatchCoinToss.coinPosition(from:release,to:hand,progress:1),hand),0,accuracy:0.00001)
    let apex = MatchCoinToss.coinPosition(from:release,to:hand,progress:0.5)
    XCTAssertEqual(apex.y-(release.y+hand.y)/2,1.038,accuracy:0.002)
    for face in [CoinFace.heads,.tails] {
      let normal = CourtPoint3D(0,face == .heads ? 1 : -1,0)
      XCTAssertEqual(MatchCoinToss.coinRotation(face:face,progress:1).act(normal).y,1,accuracy:0.00001)
    }
    XCTAssertLessThan(MatchCoinToss.catchTime,MatchCoinToss.revealTime)
    XCTAssertGreaterThanOrEqual(MatchCoinToss.revealDuration,3)
    XCTAssertLessThanOrEqual(MatchCoinToss.revealDuration,4)
    let closeup = PlayerCamera.tossReveal(coin:hand,aspect:0.46)
    XCTAssertEqual(simd_length(closeup.projected(hand,aspect:0.46)),0,accuracy:0.0001)
    XCTAssertGreaterThan(closeup.eye.y,hand.y)
  }

  func testCoinTossWarmupStaggersToeOffAndSettlesWhenMotionIsDisabled() {
    let base = AthletePose.winnerReaction(at:0,celebration:.saluteCrowd)
    var near = base, far = base, still = base, split = base
    near.warmUpForCoinToss(at:0.32,side:0,activity:1)
    far.warmUpForCoinToss(at:0.32,side:1,activity:1)
    still.warmUpForCoinToss(at:2.35,side:0,activity:0)
    split.warmUpForCoinToss(at:2.35,side:0,activity:1)
    XCTAssertGreaterThan(near.footRoll.x,near.footRoll.y)
    XCTAssertLessThan(far.footRoll.x,far.footRoll.y)
    XCTAssertEqual(near[.leftShoe],base[.leftShoe])
    XCTAssertEqual(still[.leftShoe],base[.leftShoe])
    XCTAssertEqual(still.footRoll,base.footRoll)
    XCTAssertLessThan(still[.leftHip].y,base[.leftHip].y)
    XCTAssertGreaterThan(split[.leftShoe].y,still[.leftShoe].y)
    XCTAssertGreaterThan(split[.rightShoe].y,still[.rightShoe].y)
  }

  func testForegroundClockRecoversElapsedTimeAfterStallsAndResetsAcrossSuspension() {
    var clock = CourtFrameClock()
    var advanced = 0.0
    for now in [0.0,0.016,0.032,0.23,0.246,0.66,0.676,0.692] {
      let step = clock.advance(to:now)
      XCTAssertLessThanOrEqual(step,0.25)
      advanced += step
    }
    XCTAssertEqual(advanced,0.692,accuracy:0.000001)
    clock.reset()
    XCTAssertEqual(clock.advance(to:300),0)
    XCTAssertEqual(clock.advance(to:300.033),0.033,accuracy:0.000001)
  }

  func testGuestSamplesTheHostServeAndBallAtMatchSpeedBetweenPackets() throws {
    var host = PracticeEngine(settings:.init(local:true,scoring:.tiebreak))
    host.start()
    host.setUpTestServe(host.scoring.server)
    for rally in [false,true] {
      if rally {
        host.phase = .live
        host.launch(0,aim:Vec(x:4,y:2),kind:.cross)
      }
      let first = host
      for _ in 0..<12 { host.step(PointReplay.tick) }
      var window = try XCTUnwrap(CupFrameTransition(from:first,to:host,previousHostTime:first.time))
      var rendered = host
      window.advance(0,game:&rendered)
      XCTAssertEqual(rendered.time,first.time,accuracy:0.00001)
      for _ in 0..<6 { XCTAssertTrue(window.advance(PointReplay.tick,game:&rendered)) }
      XCTAssertEqual(rendered.time,first.time+0.05,accuracy:0.00001)
      if rally {
        XCTAssertEqual(try XCTUnwrap(rendered.flight?.elapsed),0.05,accuracy:0.00001)
        XCTAssertEqual(rendered.ball,rendered.worldBall.courtPosition)
      } else {
        XCTAssertEqual(try XCTUnwrap(rendered.servePreparation?.tossElapsed),
                       (first.servePreparation?.tossElapsed ?? 0)+0.05,accuracy:0.001)
      }
      window.advance(1,game:&rendered)
      XCTAssertEqual(rendered.time,host.time,accuracy:0.000001)
      XCTAssertFalse(window.advance(1,game:&rendered))
      var disconnected = host
      disconnected.time += 2
      XCTAssertNil(CupFrameTransition(from:host,to:disconnected,previousHostTime:host.time))
    }
  }
  func testRefereeAnnouncesTheRevealedFaceOnceEvenWhenTheCallerLoses() throws {
    for result in [CoinFace.heads,.tails] {
      var game = PracticeEngine(settings:.init(local:true))
      game.beginCoinToss()
      var announcer = TossAnnouncer()
      let opening = try XCTUnwrap(game.openingToss)
      XCTAssertEqual(announcer.call(for:opening,revealing:nil),.tossQuestion)
      XCTAssertNil(announcer.call(for:opening,revealing:nil))
      let guess: CoinFace = result == .heads ? .tails : .heads
      game.callCoin(guess,side:0,flip:{ result == .heads })
      let landed = try XCTUnwrap(game.openingToss)
      XCTAssertEqual(landed.winner,1)
      XCTAssertNil(announcer.call(for:landed,revealing:nil))
      XCTAssertNil(announcer.call(for:landed,revealing:guess))
      XCTAssertEqual(announcer.call(for:landed,revealing:result),result == .heads ? .heads : .tails)
      XCTAssertNil(announcer.call(for:landed,revealing:result))
      var reconnect = TossAnnouncer()
      XCTAssertEqual(reconnect.call(for:landed,revealing:result),result == .heads ? .heads : .tails)
    }
  }

  func testWelcomeNeedsAServiceChoiceAndPlaysOnlyOnce() throws {
    var game = PracticeEngine(settings:.init(local:true))
    var announcer = TossAnnouncer()
    game.beginCoinToss()
    game.callCoin(.heads,side:0,flip:{ true })
    XCTAssertFalse(announcer.finish(game.openingToss))
    game.chooseOpeningServe(true,side:0)
    XCTAssertTrue(announcer.finish(game.openingToss))
    game.start()
    XCTAssertFalse(announcer.finish(game.matchToss))
  }

  func testMatchDialogueKeepsItsChoicesAndAvoidsRepeats() throws {
    var rotation = MatchVoiceRotation()
    var previousOpening: String?
    var previousDialogue: HandshakeDialogue?
    for _ in 0..<25 {
      let match = UUID()
      let opening = try XCTUnwrap(rotation.opening(for:match))
      XCTAssertNotEqual(opening,previousOpening)
      XCTAssertNil(rotation.opening(for:match))
      previousOpening = opening
      XCTAssertNil(rotation.handshake(for:match,automatic:false).dialogue)
      let selection = rotation.handshake(for:match,automatic:true)
      let dialogue = try XCTUnwrap(selection.dialogue)
      XCTAssertTrue(selection.speaks)
      if previousDialogue == nil {
        XCTAssertEqual(dialogue.winner.words,"Good match! I had to earn that one.")
        XCTAssertEqual(dialogue.reply.words,"Congratulations. I enjoyed the hit.")
      }
      XCTAssertTrue(["handshake-reply-2","handshake-reply-7"].contains(dialogue.reply.name))
      XCTAssertFalse(dialogue.winner.words.contains("Well played"))
      XCTAssertNotEqual(dialogue.winner.name,previousDialogue?.winner.name)
      XCTAssertNotEqual(dialogue.reply.name,previousDialogue?.reply.name)
      let repeated = rotation.handshake(for:match,automatic:true)
      XCTAssertFalse(repeated.speaks)
      XCTAssertEqual(repeated.dialogue?.winner.name,dialogue.winner.name)
      XCTAssertEqual(repeated.dialogue?.reply.name,dialogue.reply.name)
      previousDialogue = dialogue
    }
  }

  func testWinnerLeadsWithHeadAndCameraBeforeReply() {
    for winner in 0...1 {
      let scene = MatchHandshake(starts:[Vec(x:4,y:20),Vec(x:4,y:3)],ball:.zero,
        firstSpeaker:winner,models:[.raul,.sara],dialogue:.firstExchange)
      let time = scene.arrival+scene.greetingRange(.thanks).lowerBound
      let start = scene.frame(at:time), beat = scene.frame(at:time+0.24)
      let first = [start.near,start.far], second = [beat.near,beat.far]
      XCTAssertLessThan(second[winner][.head].y-first[winner][.head].y,-0.009)
      XCTAssertEqual(second[1-winner][.head].y,first[1-winner][.head].y,accuracy:0.001)
      let camera = scene.camera(at:time+0.24,aspect:0.46,reduceMotion:false)
      XCTAssertGreaterThan((camera.eye.z-camera.target.z)*(winner == 0 ? -1 : 1),0.4)
    }
  }

  func testChairGreetingHasTwoDistinctContactsAndReachableArms() {
    for winner in 0...1 {
      let scene = MatchHandshake(starts:[Vec(x:4,y:20),Vec(x:4,y:3)],ball:.zero,
        firstSpeaker:winner,models:[.raul,.sara],dialogue:.firstExchange)
      var order: [Int] = []
      for i in 0...420 {
        let t = scene.duration-3.5+Double(i)/120
        guard let g = scene.chairGreeting(at:t) else { continue }
        let frame = scene.frame(at:t)
        let bodies = [frame.near,frame.far]
        for woman in [false,true] {
          let rig = MatchHandshake.chairPose(g,woman:woman)
          XCTAssertEqual(simd_distance(rig.shoulder,rig.elbow),0.285,accuracy:0.001)
          XCTAssertEqual(simd_distance(rig.elbow,rig.palm),0.31,accuracy:0.001)
          if g.reach == 1 {
            if order.last != g.side { order.append(g.side) }
            let world = MatchHandshake.chair+simd_quatf(angle:.pi/2,axis:[0,1,0]).act(rig.palm)
            XCTAssertLessThan(simd_distance(world,bodies[g.side][.grip]),0.001)
            XCTAssertLessThan(simd_distance(world,bodies[g.side][.rightShoulder]),0.59)
            XCTAssertEqual(bodies[1-g.side].greetingReach,0)
            for ratio: Float in [0.45,2.2] {
              let camera = scene.camera(at:t,aspect:ratio,reduceMotion:false)
              for point in [world,MatchHandshake.chair+[0,0.9,0],bodies[0][.head],bodies[1][.head]] {
                XCTAssertLessThan(simd_reduce_max(abs(camera.projected(point,aspect:ratio))),1)
              }
            }
          }
        }
      }
      XCTAssertEqual(order,[winner,1-winner])
      XCTAssertNil(scene.chairGreeting(at:scene.duration))
    }
  }

  func testNoKneeSnapAtFullExtensionOnWalkToChair() {
    let scene = MatchHandshake(starts:[Vec(x:3.975,y:21),Vec(x:4.255,y:3)],ball:.zero,
      models:[.raul,.sara],dialogue:.firstExchange)
    var a = scene.frame(at:0), b = scene.frame(at:1.0/120)
    var peak: Float = 0
    for tick in 2...Int(scene.duration*120) {
      let c = scene.frame(at:Double(tick)/120)
      for (x,y,z) in [(a.near,b.near,c.near),(a.far,b.far,c.far)] {
        for knee: BodyJoint in [.leftKnee,.rightKnee] {
          peak = max(peak,simd_length(z[knee]-2*y[knee]+x[knee]))
        }
      }
      a = b
      b = c
    }
    XCTAssertLessThan(peak,0.012)
  }

  func testFinalScoreDrivesHandshakeCaptionVoiceAndFaceOnEitherSide() throws {
    XCTAssertEqual(MatchHandshake.reviewWinner(match:nil,point:1,hitter:0),1)
    XCTAssertEqual(MatchHandshake.reviewWinner(match:nil,point:nil,hitter:1),1)
    for models: [AthleteModel] in [[.raul,.sara],[.raul,.raul]] {
      for side in 0...1 {
        let winner = MatchHandshake.reviewWinner(match:side,point:1-side,hitter:1-side)
        var clip = PointReplay()
        clip.appendHandshake(from:[Vec(x:4,y:21),Vec(x:4,y:3)],winner:winner,models:models,dialogue:.firstExchange)
        let scene = try XCTUnwrap(clip.handshake)
        let start = try XCTUnwrap(clip.ceremonyStart)
        for line in MatchHandshake.Greeting.allCases {
          let speaker = line == .thanks ? side : 1-side
          let t = scene.arrival+scene.greetingRange(line).lowerBound+0.45
          let frame = try XCTUnwrap(clip.frame(at:start+t))
          let poses = [frame.near,frame.far]
          let expected = HandshakeDialogue.firstExchange.line(for:line)
          XCTAssertEqual(scene.greeting(at:t)?.speaker,speaker)
          XCTAssertEqual(scene.words(for:line),expected.words)
          XCTAssertEqual(scene.recording(for:line,player:models[1-speaker]),expected.recording(for:models[speaker]))
          XCTAssertGreaterThan(poses[speaker].portraitSpeech,0.9)
          XCTAssertGreaterThan(poses[speaker].jawOpen,0.05)
          XCTAssertEqual(poses[1-speaker].portraitSpeech,0)
          XCTAssertEqual(poses[1-speaker].jawOpen,0)
          XCTAssertEqual(poses[1-speaker].lipRound,0)
        }
      }
    }
  }

  func testHandshakeSpeakersAndTimingFollowTheRecordedClipLengths() {
    let dialogue = HandshakeDialogue(winner:MatchVoiceLines.winner[2],reply:MatchVoiceLines.reply[9])
    let models = [AthleteModel.sara,.raul]
    for winner in 0...1 {
      let handshake = MatchHandshake(starts:[Vec(x:4,y:16),Vec(x:4,y:7)],ball:.zero,
                                     firstSpeaker:winner,models:models,dialogue:dialogue)
      let first = handshake.greetingRange(.thanks), reply = handshake.greetingRange(.reply)
      XCTAssertEqual(first.upperBound-first.lowerBound,dialogue.winner.duration(for:models[winner]),accuracy:0.000001)
      XCTAssertEqual(reply.upperBound-reply.lowerBound,dialogue.reply.duration(for:models[1-winner]),accuracy:0.000001)
      XCTAssertEqual(reply.lowerBound-first.upperBound,0.16,accuracy:0.000001)
      XCTAssertEqual(handshake.words(for:.reply),dialogue.reply.words)
      XCTAssertEqual(handshake.recording(for:.thanks, player:models[winner]),dialogue.winner.recording(for:models[winner]))
      XCTAssertEqual(handshake.greeting(at:handshake.arrival+first.lowerBound+0.5)?.speaker,winner)
      XCTAssertEqual(handshake.greeting(at:handshake.arrival+reply.lowerBound+0.5)?.speaker,1-winner)
      XCTAssertNil(handshake.greeting(at:handshake.arrival+first.upperBound+0.08))
      let frame = handshake.frame(at:handshake.arrival+reply.lowerBound+0.5)
      XCTAssertGreaterThan(winner == 0 ? frame.far.jawOpen : frame.near.jawOpen,0.05)
      XCTAssertEqual(winner == 0 ? frame.near.jawOpen : frame.far.jawOpen,0)
      XCTAssertEqual(handshake.duration,handshake.arrival+reply.upperBound+MatchCeremony.exitDuration,accuracy:0.000001)
    }
  }

  func testSecondServeOutOrInTheNetCallsDoubleFaultBeforeTheScore() {
    for reason in ["wide","net"] {
      for number in [1,2] {
        var game = PracticeEngine(settings:.init(local:true))
        game.start()
        game.launch(0,aim:Vec(x:2,y:7),kind:.cross,fault:reason,serve:true,serveNumber:number)
        game.phase = .live
        game.servePreparation = nil
        for _ in 0..<800 where game.phase == .live { game.step(1/120,random:{ 0.9 }) }
        let result = RefereeCall.lineCall(from:.live,to:game)
        XCTAssertEqual(result,number == 2 ? .doubleFault : reason == "wide" ? .out : nil)
        XCTAssertNil(RefereeCall.lineCall(from:game.phase,to:game))
        if number == 2 {
          XCTAssertTrue(game.pointResolution?.doubleFault == true)
          XCTAssertGreaterThanOrEqual(game.pointResolution?.duration ?? 0,1.30)
        }
      }
    }
  }

  func testIdenticalLowDriveClearsCenterButClipsHigherDownTheLineTape() throws {
    XCTAssertEqual(CourtNet.height(at:CourtNet.middle),0.9144,accuracy:1e-6)
    XCTAssertEqual(CourtNet.height(at:CourtNet.posts.lowerBound),1.0668,accuracy:1e-6)
    for side in [0,1] {
      let near = side == 0 ? 22.8 : 0.97, far = side == 0 ? 0.97 : 22.8
      let source = Vec(x:0.55,y:near)
      func shot(to x: Double) -> BallFlight {
        BallFlight(from:source,landing:Vec(x:x,y:far),contact:Vec(x:x,y:far),
          strikeOrigin:source.world(height:0.90),duration:1,hitter:side,explanation:"",loft:1)
      }
      var diagonal = shot(to:7.68)
      var line = shot(to:0.55)
      XCTAssertGreaterThan(diagonal.from.distance(to:diagonal.landing),line.from.distance(to:line.landing))
      XCTAssertFalse(diagonal.shapeDrive(overNetAt:0.970,speed:47))
      XCTAssertNil(diagonal.fault)
      XCTAssertTrue(line.shapeDrive(overNetAt:0.970,speed:47))
      XCTAssertEqual(line.fault,"net")
      XCTAssertEqual(line.landing.y,PracticeEngine.net,accuracy:1e-7)
      XCTAssertEqual(try XCTUnwrap(FaultImpact(flight:line)).height,0.970,accuracy:1e-6)
      let copy = try JSONDecoder().decode(BallFlight.self,from:JSONEncoder().encode(line))
      XCTAssertEqual(copy.altitude(at:0.8),line.altitude(at:0.8),accuracy:1e-6)
      var cleanLine = shot(to:0.55)
      XCTAssertFalse(cleanLine.shapeDrive(overNetAt:1.12,speed:47))
    }
  }

  func testSkipTossChoosesOnceBeforeOrDuringTheRevealAndPreservesExistingDecisions() throws {
    for serving in [false,true] { for called in [false,true] {
      var game = PracticeEngine(settings: .init(local:true))
      game.beginCoinToss()
      if called { game.callCoin(.tails, side:0, flip:{true}) }
      game.skipOpeningToss(draw: { serving })
      CupInput(kind:"skipToss").apply(to:&game,side:1)
      game.skipOpeningToss(draw: { XCTFail("Rerolled"); return !serving })
      var saved = try JSONDecoder().decode(PracticeEngine.self, from:JSONEncoder().encode(game))
      saved.start()
      XCTAssertEqual(saved.phase,.serving)
      XCTAssertEqual(saved.scoring.server, serving ? 0 : 1)
    } }
    var game = PracticeEngine(settings:.init(local:true))
    game.beginCoinToss()
    game.callCoin(.heads,side:0,flip:{false})
    game.chooseOpeningServe(true,side:1)
    CupInput(kind:"skipToss").apply(to:&game,side:0)
    XCTAssertEqual(game.scoring.server,1)
    XCTAssertEqual(game.openingToss?.skipped,true)
  }

  func testTossPersistsOneCallAndOnlyTheWinnerCanChooseOnSharedCourt() throws {
    for face in [CoinFace.heads, .tails] {
      for heads in [true,false] {
        for serve in [true,false] {
          var game = PracticeEngine(settings:.init(local:true,scoring:.tiebreak))
          game.beginCoinToss()
          game.callCoin(face,side:1,flip:{ heads })
          XCTAssertNil(game.openingToss?.call)
          game.callCoin(face,side:0,flip:{ heads })
          game.start()
          XCTAssertEqual(game.phase,.ready)
          game = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
          game.beginCoinToss()
          game.callCoin(face == .heads ? .tails : .heads,side:0,flip:{ !heads })
          let winner = (face == .heads) == heads ? 0 : 1
          XCTAssertEqual(game.openingToss?.winner,winner)
          game.chooseOpeningServe(serve,side:1-winner)
          XCTAssertNil(game.openingToss?.server)
          game.chooseOpeningServe(serve,side:winner)
          let server = serve ? winner : 1-winner
          XCTAssertEqual(game.scoring.server,server)
          game.start()
          XCTAssertEqual(game.servePreparation?.server,server)
          XCTAssertNil(game.openingToss)
          game.scoring.award(1)
          XCTAssertEqual(game.scoring.server,1-server)
        }
      }
    }
  }

  func testSoloPlayerMayReceiveWhenOpponentDefersAndSeededScoreKeepsRotation() {
    var game = PracticeEngine(settings:.init(scoring:.tiebreak))
    game.scoring.award(1)
    game.beginCoinToss()
    game.callCoin(.heads,side:0,flip:{ false })
    XCTAssertEqual(game.openingToss?.winner,1)
    XCTAssertEqual(game.openingChooser,0)
    game.chooseOpeningServe(false,side:0)
    game.start()
    XCTAssertEqual(game.scoring.server,1)
    XCTAssertEqual(game.scoring.points,[0,1])
    game.scoring.award(1)
    XCTAssertEqual(game.scoring.server,1)
    game.scoring.award(1)
    XCTAssertEqual(game.scoring.server,0)
  }

  func testCupGuestWithoutTossControlsCanReceiveOrServeAfterReconnect() throws {
    for serves in [false,true] {
      var host = PracticeEngine(settings:.init(local:true,scoring:.tiebreak))
      host.beginCoinToss(guestDefers:true)
      host.callCoin(.heads,side:0,flip:{false})
      host = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(host))
      XCTAssertEqual(host.openingToss?.winner,1)
      XCTAssertEqual(host.openingChooser,0)
      host.chooseOpeningServe(serves,side:0)
      host.start()
      XCTAssertEqual(host.servePreparation?.server,serves ? 0 : 1)
    }
  }

  func testFirstAndSecondServeHoldTheLandingUntilReset() throws {
    for side in 0...1 {
      for second in [false,true] {
        var game = PracticeEngine(settings:.init(local:true))
        game.scoring = PracticeScore(format:.tennis,firstServer:side)
        game.start()
        if second { game.prepareSecondServe() }
        let sign: Double = side == 0 ? -1 : 1
        let baseline = side == 0 ? PracticeEngine.length : 0
        func inside(_ value: Double) -> Double { (value-baseline)*sign }
        XCTAssertEqual(inside(game.players[side].pos.y),-0.0508,accuracy:0.00001)
        game.setUpTestServe(side)
        let tick = 1.0/120
        while game.phase == .serving { game.step(tick,interactiveRally:true,random:{0.9}) }
        let landing = try XCTUnwrap(game.serveLanding)
        XCTAssertEqual(inside(landing.to.y),0.3048,accuracy:0.00001)
        XCTAssertEqual(game.players[side].destination,landing.to)
        var deepest = inside(game.players[side].pos.y)
        for _ in 0..<108 {
          game.step(tick,interactiveRally:true,random:{0.9})
          deepest = max(deepest,inside(game.players[side].pos.y))
        }
        XCTAssertEqual(deepest,0.3048,accuracy:0.001)
        XCTAssertEqual(game.players[side].pos,landing.to)
        XCTAssertNotNil(game.players[side].servedAndLandedAt)
        XCTAssertEqual(ServeMotion.recoveryHop(after:0),0,accuracy:0.000001)
        XCTAssertEqual(ServeMotion.recoveryHop(after:0.13),0.076,accuracy:0.000001)
        XCTAssertEqual(ServeMotion.recoveryHop(after:0.26),0,accuracy:0.000001)
      }
    }
  }

  func testOlderSavedServeResumesAtTheLineWithoutRestartingTheTossOrFlight() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init(local:true))
      game.scoring = PracticeScore(format:.tennis,firstServer:side)
      game.start()
      let oldStance = Vec(x:game.players[side].pos.x,y:side == 0 ? 24.6 : -0.8)
      game.players[side].pos = oldStance
      game.players[side].destination = oldStance
      game.servePreparation?.tossElapsed = 0.38
      let target = game.servePreparation!.target
      game = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
      game.restoreCourtFootwork()
      XCTAssertEqual(game.players[side].pos.y,ServeGeometry.stanceDepth(side))
      XCTAssertEqual(game.servePreparation?.tossElapsed,0.38)
      XCTAssertEqual(game.servePreparation?.target,target)

      game.phase = .live
      game.servePreparation = nil
      game.launch(side,aim:target,kind:.cross,serve:true)
      let oldPlant = Vec(x:oldStance.x,y:side == 0 ? PracticeEngine.length-0.65 : 0.65)
      game.serveLanding = ServeLanding(server:side,from:oldStance,to:oldPlant,elapsed:0.21)
      game.players[side].destination = oldPlant
      let release = game.flight?.launchPosition
      game = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
      game.restoreCourtFootwork()
      let landing = try XCTUnwrap(game.serveLanding)
      XCTAssertEqual(landing.elapsed,0.21)
      XCTAssertEqual(landing.to.y,ServeGeometry.landingDepth(side))
      XCTAssertEqual(game.players[side].pos,landing.position)
      XCTAssertEqual(game.players[side].destination,landing.to)
      XCTAssertEqual(game.flight?.launchPosition,release)
      XCTAssertEqual(game.flight?.landing,target)
    }
  }

  func testWalkFromFinalPositionsMeetsAtNetWithBothPalmsAndKeepsCameraOnPlayers() {
    let positions = [Vec(x:0.35,y:25.6),Vec(x:6.5,y:3.25)]
    let walk = MatchHandshake(starts:positions,ball:.zero)
    let first = walk.frame(at:0), clasp = walk.frame(at:walk.arrival+1.04)
    XCTAssertGreaterThan(walk.arrival,7)
    for body in [clasp.near,clasp.far] {
      for (hip,knee,foot) in [(BodyJoint.leftHip,BodyJoint.leftKnee,BodyJoint.leftShoe),
                              (.rightHip,.rightKnee,.rightShoe)] {
        let thigh = simd_normalize(body[knee]-body[hip])
        let shin = simd_normalize(body[foot]-body[knee])
        XCTAssertGreaterThan(simd_dot(thigh,shin),cos(Float(15) * .pi/180))
      }
    }
    XCTAssertLessThan(simd_distance(clasp.near[.grip],clasp.far[.grip]),0.002)
    XCTAssertEqual(clasp.near[.grip].z,Float(PracticeEngine.net),accuracy:0.001)
    for (i,body) in [first.near,first.far].enumerated() {
      let center = ((body[.leftHip]+body[.rightHip])*0.5).courtPosition
      XCTAssertLessThan(center.distance(to:positions[i]),0.14)
    }
    for aspect: Float in [0.46,2.12] {
      for t in stride(from:0.0,through:walk.arrival,by:0.1) {
        let camera = walk.camera(at:t,aspect:aspect,reduceMotion:false)
        let frame = walk.frame(at:t)
        for body in [frame.near,frame.far] {
          for joint in [BodyJoint.head,.leftShoe,.rightShoe] {
            let pixel = camera.projected(body[joint],aspect:aspect)
            XCTAssertLessThan(max(abs(pixel.x),abs(pixel.y)),1)
          }
        }
      }
    }
  }

  func testWalkingPlantsAlternateFeetAndSwingsTheOppositeArmOnBothSides() {
    let starts = [Vec(x:4.0,y:24.0),Vec(x:4.3,y:0)]
    let walk = MatchHandshake(starts:starts,ball:.zero)
    for side in 0...1 {
      var previous: AthletePose?
      var lifts = [Float](repeating:0,count:2)
      var plants = [Int](repeating:0,count:2)
      for tick in 120...480 {
        let frame = walk.frame(at:Double(tick)/120)
        let p = side == 0 ? frame.near : frame.far
        let forward = simd_normalize(simd_cross([0,1,0],p[.rightHip]-p[.leftHip]))
        for (i,shoe) in [BodyJoint.leftShoe,.rightShoe].enumerated() {
          lifts[i] = max(lifts[i],p[shoe].y)
          if let previous, p[shoe].y < 0.061 && simd_distance(p[shoe],previous[shoe]) < 0.001 { plants[i] += 1 }
        }
        let legLead = simd_dot(p[.leftShoe]-p[.rightShoe],forward)
        let armLead = simd_dot((p[.grip]-p[.rightShoulder])-(p[.leftHand]-p[.leftShoulder]),forward)
        if abs(legLead) > 0.3 { XCTAssertGreaterThan(legLead*armLead,0) }
        previous = p
      }
      for i in 0...1 {
        XCTAssertGreaterThan(plants[i],140)
        XCTAssertGreaterThan(lifts[i],0.140)
        XCTAssertLessThan(lifts[i],0.155)
      }
      XCTAssertEqual(lifts[0],lifts[1],accuracy:0.003)
    }
  }

  func testWalkingHeadStaysNearStandingHeightThroughEachWeightTransfer() {
    for side in 0...1 {
      let yaw = Float(side) * .pi+0.4
      let direction = CourtPoint3D(-sin(yaw),0,-cos(yaw))
      for length: Float in [0.24,2.6,12] {
        func pose(at distance: Float) -> AthletePose {
          CourtWalk.pose(distance:distance,total:length,travelYaw:yaw,side:side,at:direction*distance) { _ in yaw }
        }
        let standing = pose(at:0)[.head].y
        let heights = (0...480).map { pose(at:length*Float($0)/480)[.head].y }
        XCTAssertEqual(pose(at:length)[.head].y,standing,accuracy:0.0001)
        XCTAssertLessThan(standing-heights.min()!,0.020)
        XCTAssertLessThan(heights.max()!-heights.min()!,0.019)
        if length > 1 { XCTAssertGreaterThan(heights.max()!-heights.min()!,0.004) }
        // A long trailing step can pull a fitted torso down even when the
        // capture's head stays level. Check both ends of the path.
        for d in [min(0.07,length/2),max(length-0.07,length/2)] {
          let body = pose(at:d)
          for shoe in [BodyJoint.leftShoe,.rightShoe] {
            let reach = simd_dot(body[shoe]-direction*d,direction)
            XCTAssertLessThan(abs(reach),0.29)
          }
        }
      }
    }
  }

  func testPostMatchWalkLowersTheSoleGentlyOnBothFeet() {
    for woman in [false,true] { for side in 0...1 {
      var previous = [Float](repeating:0,count:2)
      var landings = [Int](repeating:0,count:2)
      var peak: Float = 0
      for tick in 0...600 {
        let d = 1+Float(tick)*Float(CourtWalk.cruisingSpeed)/120
        let pose = CourtWalk.pose(distance:d,total:9,travelYaw:0,side:side,at:[0,0,-d],
          carryingLeft:true,womenStride:woman) { _ in 0 }
        for (index,shoe) in [BodyJoint.leftShoe,.rightShoe].enumerated() {
          let height = pose[shoe].y-0.06
          peak = max(peak,height)
          if height < 0.00001 && previous[index] >= 0.00001 {
            landings[index] += 1
            XCTAssertLessThan(previous[index]*120,0.05)
          }
          previous[index] = height
        }
      }
      XCTAssertGreaterThan(peak,0.080)
      XCTAssertLessThan(peak,0.094)
      XCTAssertGreaterThanOrEqual(landings.min()!,4)
    } }
  }

  func testWalkingHeelLeadsAtLandingAndRollsOntoTheToeBeforeLiftoff() {
    var heelLead = [false,false], toeOff = [false,false]
    for tick in 0...360 {
      let d = 1+Float(tick)/240
      let pose = CourtWalk.pose(distance:d,total:6,travelYaw:0,side:0,at:[0,0,-d]) { _ in 0 }
      for (i,shoe) in [BodyJoint.leftShoe,.rightShoe].enumerated() where pose[shoe].y <= 0.06001 {
        if pose.footRoll[i] < -0.28 { heelLead[i] = true }
        if pose.footRoll[i] > 0.69 { toeOff[i] = true }
      }
    }
    XCTAssertEqual(heelLead,[true,true])
    XCTAssertEqual(toeOff,[true,true])
  }

  func testSharedBodyFrameTracksBothPlayersThroughHandshakeAndExit() {
    for leader in 0...1 {
      let walk = MatchHandshake(starts:[Vec(x:3,y:20),Vec(x:5,y:3.6)],ball:.zero,firstSpeaker:leader)
      var previous = [SIMD3<Float>?](repeating:nil,count:2)
      for tick in 0...Int(walk.duration*120) {
        let frame = walk.frame(at:Double(tick)/120)
        for (side,pose) in [frame.near,frame.far].enumerated() {
          let across = pose[.rightShoulder]-pose[.leftShoulder]
          let up = (pose[.rightShoulder]+pose[.leftShoulder])-(pose[.rightHip]+pose[.leftHip])
          let rotation = CourtBodyFrame.orientation(across:across,up:up)
          let forward = rotation.act([0,0,1])
          let shoulders = simd_normalize(across)
          XCTAssertGreaterThan(simd_dot(rotation.act([1,0,0]),shoulders),0.9999)
          if let last = previous[side] { XCTAssertGreaterThan(simd_dot(last,forward),0.99) }
          previous[side] = forward
        }
      }
    }
  }

  func testPlayersReachOnApproachAndTakeTurnsLeadingTheWalkToTheChair() {
    for leader in 0...1 {
      let scene = MatchHandshake(starts:[Vec(x:3,y:20),Vec(x:5,y:3.6)],ball:.zero,firstSpeaker:leader)
      let closing = scene.frame(at:scene.arrival-0.25)
      for p in [closing.near,closing.far] {
        XCTAssertGreaterThan(p.greetingReach,0.15)
        XCTAssertLessThan(p.greetingReach,0.65)
      }
      let departure = MatchHandshake.Greeting.reply.end
      let clasp = scene.frame(at:scene.arrival+0.7), exit = scene.frame(at:scene.arrival+departure+0.45)
      let still = scene.camera(at:scene.arrival+departure+0.65,aspect:0.46,reduceMotion:true)
      for (i,pair) in [(clasp.near,exit.near),(clasp.far,exit.far)].enumerated() {
        let x = pair.1[.leftHip].x-pair.0[.leftHip].x
        if i == leader { XCTAssertGreaterThan(x,0.18) } else { XCTAssertEqual(x,0,accuracy:0.005) }
      }
      for t in stride(from:departure+0.65,through:MatchCeremony.duration,by:0.15) {
        let frame = scene.frame(at:scene.arrival+t)
        let camera = scene.camera(at:scene.arrival+t,aspect:0.46,reduceMotion:true)
        XCTAssertEqual(camera.eye,still.eye)
        for p in [frame.near,frame.far] {
          for joint in [BodyJoint.head,.leftShoe,.rightShoe] {
            let point = camera.projected(p[joint],aspect:0.46)
            XCTAssertLessThan(max(abs(point.x),abs(point.y)),1)
          }
        }
      }
    }
  }

  func testSaraCruisingStrideHasNoAbruptChangesAtCaptureKeysOrHeelStrikes() {
    // Sample the cruising section at 120 Hz across several complete strides.
    // A speed bound alone misses one-frame changes in velocity at a key.
    func sample(_ tick: Int) -> AthletePose {
      let distance = 1+Float(tick)*Float(CourtWalk.cruisingSpeed)/120
      return CourtWalk.pose(distance:distance,total:9,travelYaw:0,side:0,
        at:[0,0,-distance],carryingLeft:true,womenStride:true) { _ in 0 }
    }
    var a = sample(0), b = sample(1)
    var head: Float = 0, hands: Float = 0, roll: Float = 0
    for tick in 2...640 {
      let c = sample(tick)
      func change(_ joint: BodyJoint) -> Float {
        simd_length((c[joint]-b[joint])-(b[joint]-a[joint]))
      }
      head = max(head,change(.head))
      hands = max(hands,change(.grip),change(.leftHand))
      roll = max(roll,simd_length((c.footRoll-b.footRoll)-(b.footRoll-a.footRoll)))
      a = b
      b = c
    }
    XCTAssertLessThan(head,0.0006)
    XCTAssertLessThan(hands,0.002)
    XCTAssertLessThan(roll,0.006)
  }

  func testSaraLooksAheadOnceSheHasTurnedAwayFromTheNet() {
    for side in 0...1 {
      let scene = MatchHandshake(afterFinalPointAt:[Vec(x:3.4,y:24.6),Vec(x:1.6,y:-0.94)],
        ball:.zero,venue:.harbor,startTime:0,firstSpeaker:side,
        models:side == 0 ? [.sara,.raul] : [.raul,.sara])
      for i in 0...120 {
        let frame = scene.frame(at:scene.duration-Double(i)/120)
        let pose = side == 0 ? frame.near : frame.far
        XCTAssertLessThan(abs(pose.gaze.x),0.1)
      }
    }
  }

  func testSaraCarriesTheWalkingArmIntoTheClaspWithoutAnElbowCut() {
    let starts = [Vec(x:3.4,y:24.6),Vec(x:1.6,y:-0.94)]
    for side in 0...1 {
      for winner in 0...1 {
        let scene = MatchHandshake(afterFinalPointAt:starts,ball:.zero,venue:.harbor,startTime:0,
          firstSpeaker:winner,models:side == 0 ? [.sara,.raul] : [.raul,.sara])
        let original = MatchHandshake(afterFinalPointAt:starts,ball:.zero,venue:.harbor,startTime:0,
          firstSpeaker:winner,models:[.raul,.raul])
        var previous = scene.frame(at:0)
        for i in 1...Int(scene.duration*240) {
          let t = Double(i)/240
          let frame = scene.frame(at:t)
          let pose = side == 0 ? frame.near : frame.far
          let prior = side == 0 ? previous.near : previous.far
          XCTAssertLessThan(simd_distance(prior[.rightElbow],pose[.rightElbow]),0.020)
          XCTAssertLessThan(simd_distance(prior[.grip],pose[.grip]),0.023)
          XCTAssertLessThan(min(pose[.leftShoe].y,pose[.rightShoe].y),0.0601)
          XCTAssertGreaterThan(simd_distance(pose[.leftShoe],pose[.rightShoe]),0.12)
          for shoe in [BodyJoint.leftShoe,.rightShoe] where max(pose[shoe].y,prior[shoe].y) <= 0.060001 {
            XCTAssertLessThan(simd_distance(pose[shoe],prior[shoe]),0.0001)
          }
          if (0.38...1.02).contains(t-scene.arrival) {
            XCTAssertLessThan(simd_distance(frame.near[.grip],frame.far[.grip]),0.0001)
          }
          if i%24 == 0 {
            let base = original.frame(at:t)
            for joint in BodyJoint.allCases {
              XCTAssertEqual((side == 0 ? frame.far : frame.near)[joint],(side == 0 ? base.far : base.near)[joint])
            }
          }
          previous = frame
        }
      }
    }
  }

  func testGroundedFeetStayPlantedThroughTheApproachAndTurnToLeave() {
    let walk = MatchHandshake(starts:[Vec(x:0.4,y:13.1),Vec(x:5.4,y:6.7)],ball:.zero)
    var previous = walk.frame(at:0)
    for tick in 1...Int(walk.duration*120) {
      let frame = walk.frame(at:Double(tick)/120)
      for (before,after) in [(previous.near,frame.near),(previous.far,frame.far)] {
        for shoe in [BodyJoint.leftShoe,.rightShoe] where max(before[shoe].y,after[shoe].y) <= 0.06001 {
          XCTAssertLessThan(simd_distance(before[shoe],after[shoe]),0.0001)
        }
      }
      previous = frame
    }
  }

  func testEveryRallyLaunchUsesTheMeasuredSpeedBandOnBothCourtEnds() throws {
    // Different surfaces and styles change the pace within the band. Measure
    // displacement on the drawn 3D flight, including its height and drag.
    for surface in CourtSurface.allCases {
      for side in 0...1 {
        for kind in ShotKind.allCases {
          for fault in [nil,"wide","net"] as [String?] {
            var game = PracticeEngine(settings:.init(difficulty:.tough,surface:surface))
            game.phase = .live
            game.players[side].pos = Vec(x:1.4,y:side == 0 ? 22.3 : 1.47)
            game.launch(side,aim:Vec(x:6.1,y:side == 0 ? 3.2 : 20.57),kind:kind,fault:fault)
            let flight = try XCTUnwrap(game.flight)
            let sample = 0.0002
            let distance = simd_distance(flight.worldBall(at:sample),flight.worldBall(at:0))
            let mph = Double(distance)/flight.time(at:sample)/0.44704
            XCTAssertGreaterThanOrEqual(mph,39.94)
            XCTAssertLessThanOrEqual(mph,50.06)
            XCTAssertEqual(flight.worldBall(at:0.8).courtPosition.x,flight.landing.x,accuracy:0.00001)
            var restored = try JSONDecoder().decode(BallFlight.self,from:JSONEncoder().encode(flight))
            for fraction in [0.10,0.52,0.84,0.98] {
              restored.elapsed = restored.time(at:fraction)
              XCTAssertEqual(restored.progress,fraction,accuracy:0.00001)
            }
          }
        }
      }
    }
  }

  func testRatedBaselineDriveMeetsPaceTargetsAndCarriesThroughTheBounce() throws {
    for (difficulty, seconds) in [(Difficulty.easy,1.4),(.medium,1.3),(.tough,1.2)] {
      var contactTimes: [CourtSurface:Double] = [:]
      var heights: [CourtSurface:Double] = [:]
      for surface in CourtSurface.allCases {
        var settings = PracticeSettings(local:true,difficulty:difficulty,surface:surface,allCourtTraining:false)
        settings.rallyRatings = RallyRatings()
        var game = PracticeEngine(settings:settings)
        game.phase = .live
        game.players[0].pos = Vec(x:4,y:22)
        game.players[1].pos = Vec(x:4,y:2)
        game.launch(1,aim:Vec(x:4,y:20.8),kind:.cross)
        let incoming = try XCTUnwrap(game.flight)
        let progress = 0.8+0.2*1.2/incoming.landing.distance(to:incoming.reboundPathEnd)
        game.flight?.elapsed = incoming.time(at:progress)
        game.ball = incoming.courtPosition(at:progress)
        game.players[0].aim = Vec(x:4,y:2)
        game.returnBall(0,volley:false,timing:.clean,random:{ 0.99 })
        let drive = try XCTUnwrap(game.flight)
        XCTAssertEqual(drive.hitter,0)
        XCTAssertEqual(drive.contactQuality,.neutral)
        let contact = try XCTUnwrap(BallContactWindow.groundstroke(flight:drive,player:drive.contact))
        contactTimes[surface] = drive.time(at:contact.entry)
        heights[surface] = drive.altitude(at:0.8+0.2*drive.reboundRiseFraction)
        let dt = 0.0001
        var before = drive, after = drive
        before.elapsed = drive.time(at:0.8)-dt
        after.elapsed = drive.time(at:0.8)+dt
        let incidentSpeed = before.position.distance(to:drive.landing)/dt
        let reboundSpeed = after.position.distance(to:drive.landing)/dt
        XCTAssertEqual(reboundSpeed/incidentSpeed,surface.reboundCarry,accuracy:0.001)
        XCTAssertGreaterThan(drive.landing.distance(to:drive.reboundPathEnd),drive.landing.distance(to:drive.reboundEnd))
      }
      XCTAssertEqual(try XCTUnwrap(contactTimes[.hard]),seconds,accuracy:0.03)
      XCTAssertGreaterThan(try XCTUnwrap(contactTimes[.clay]),try XCTUnwrap(contactTimes[.grass]))
      XCTAssertLessThan(try XCTUnwrap(heights[.grass]),try XCTUnwrap(heights[.hard]))
      XCTAssertLessThan(try XCTUnwrap(heights[.hard]),try XCTUnwrap(heights[.clay]))
    }
  }

  func testRatedRallyAcceptsACleanAndSlightlyLateSwipeOnTheMovingRebound() throws {
    for fps in [30.0,60,120] {
      for (delay, roll, expectsMishit) in [(0.0,0.16,false),(0.055,0.16,true),(0.055,0.83,false)] {
        var settings = PracticeSettings(local:true,difficulty:.tough,surface:.hard,allCourtTraining:false)
        settings.rallyRatings = RallyRatings(near:7.5,far:5.4)
        var game = PracticeEngine(settings:settings)
        game.phase = .live
        game.players[1].pos = Vec(x:4,y:2)
        game.players[1].destination = game.players[1].pos
        game.launch(1,aim:Vec(x:4,y:22),kind:.cross)
        let incoming = try XCTUnwrap(game.flight)
        let release = incoming.time(at:0.8)+delay
        game.players[0].pos = incoming.contact
        game.players[0].destination = incoming.contact
        for _ in 0..<300 where game.flight!.elapsed+0.000001 < release {
          game.step(1/fps,interactiveRally:true,random:{ roll })
        }
        let swipe = Vec(x:24,y:-82)
        game.apply(.shotSwipe(swipe),side:0,shotEpoch:try XCTUnwrap(game.shotGestureEpoch(0)))
        for _ in 0..<30 where game.contactSerial == 1 {
          game.step(1/fps,interactiveRally:true,random:{ roll })
        }
        let outgoing = try XCTUnwrap(game.flight)
        XCTAssertEqual(outgoing.hitter,0,"\(fps) fps, delay \(delay)")
        XCTAssertEqual(outgoing.fault != nil,expectsMishit,"\(fps) fps, delay \(delay)")
        XCTAssertEqual(outgoing.swingStrength,ShotSwipe.strength(swipe.length))
        let reloaded = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
        XCTAssertEqual(reloaded.settings.rallyRatings?.near,7.5)
        XCTAssertEqual(reloaded.settings.rallyRatings?.far,5.4)
        XCTAssertEqual(reloaded.flight?.reboundDuration,outgoing.reboundDuration)
      }
    }
  }

  func testRereadingOrScrubbingAGustKeepsTheSameWindAndFabricMotion() {
    let position = Vec(x:3,y:19)
    var start = AthletePose(), end = AthletePose()
    start.hairSway = [0.18,-0.09]
    start.fabricLag = [-0.013,0.006]
    start.hemTwist = 0.12
    start.applyBreeze(at:4.2,position:position,side:0,venue:.mesa,reduceMotion:false)
    let original = start
    start.applyBreeze(at:4.2,position:position,side:0,venue:.mesa,reduceMotion:false)
    XCTAssertEqual(start.hairWind,original.hairWind)
    XCTAssertEqual(start.hairSway,original.hairSway)
    end.applyBreeze(at:5,position:position,side:0,venue:.mesa,reduceMotion:false)
    let halfway = start.blended(to:end,by:0.5)
    XCTAssertEqual(halfway.fabricLag,start.fabricLag*0.5)
    XCTAssertEqual(halfway.hemTwist,0.06,accuracy:0.0001)
    XCTAssertLessThan(simd_length(halfway.hairWind-(start.hairWind+end.hairWind)*0.5),0.00001)
    XCTAssertLessThan(simd_length(halfway.hemRipple-(start.hemRipple+end.hemRipple)*0.5),0.00001)
  }

  func testLightBreezePersistsBetweenGustsAndReachesBothPlayersAtDifferentTimes() {
    for venue in TennisVenue.allCases {
      let near = Vec(x:4,y:22), far = Vec(x:4,y:2)
      let samples = (0...480).map { t -> (Float,Float) in
        let time = Double(t)/12
        return (simd_length(venue.breeze(at:time,position:near)),simd_length(venue.breeze(at:time,position:far)))
      }
      XCTAssertTrue(samples.allSatisfy { $0.0 > 0.18 && $0.1 > 0.18 })
      XCTAssertTrue(samples.contains { $0.0 < 0.32 && $0.1 < 0.32 })
      XCTAssertTrue(samples.contains { $0.0 > 0.6 })
      XCTAssertTrue(samples.contains { abs($0.0-$0.1) > 0.35 })
    }
  }

  func testWindMovesFreeFabricInTheSameCourtDirectionAndRespectsReduceMotion() {
    let here = Vec(x:4,y:12)
    var near = AthletePose(), far = AthletePose(), next = AthletePose(), still = AthletePose()
    near.applyBreeze(at:4,position:here,side:0,venue:.lawn,reduceMotion:false)
    far.applyBreeze(at:4,position:here,side:1,venue:.lawn,reduceMotion:false)
    next.applyBreeze(at:5.25,position:here,side:0,venue:.lawn,reduceMotion:false)
    still.applyBreeze(at:4,position:here,side:0,venue:.lawn,reduceMotion:true)
    XCTAssertEqual(near.hemDrift,far.hemDrift)
    XCTAssertEqual(near.hairWind,far.hairWind)
    XCTAssertEqual(near.hairTipWind,far.hairTipWind)
    XCTAssertNotEqual(near.hairWind,near.hairTipWind)
    XCTAssertGreaterThan(simd_length(near.hairWind),0.1)
    XCTAssertNotEqual(near.hemRipple.x,near.hemRipple.y)
    XCTAssertGreaterThan(simd_length(near.hemDrift-next.hemDrift),0.001)
    XCTAssertLessThan(simd_length(near.hemDrift),0.04)
    XCTAssertEqual(still.hemDrift,.zero)
    XCTAssertEqual(still.hairWind,.zero)
    XCTAssertEqual(still.hairTipWind,.zero)
    XCTAssertEqual(still.hemRipple,.zero)
  }

  func testBothPlayersExchangeGreetingsBeforeLeavingTheNet() throws {
    for winner in 0...1 {
      let walk = MatchHandshake(starts:[Vec(x:1.5,y:22), Vec(x:6,y:2)],ball:.zero,firstSpeaker:winner)
      XCTAssertNil(walk.greeting(at:walk.arrival))
      for line in [MatchHandshake.Greeting.thanks,.reply] {
        let t = walk.arrival+line.start+0.55
        let greeting = try XCTUnwrap(walk.greeting(at:t))
        XCTAssertEqual(greeting.line,line)
        XCTAssertEqual(greeting.speaker,line == .thanks ? winner : 1-winner)
        let frame = walk.frame(at:t)
        let players = [frame.near,frame.far]
        for pose in players { XCTAssertGreaterThan(min(pose.smile.x,pose.smile.y),0.68) }
        XCTAssertGreaterThan(players[greeting.speaker].gaze.y,players[1-greeting.speaker].gaze.y+0.15)
        XCTAssertGreaterThan(players[greeting.speaker].jawOpen,0.08)
        XCTAssertLessThan(players[1-greeting.speaker].jawOpen,0.01)
        for aspect: Float in [0.46,2.12] {
          let camera = walk.camera(at:t,aspect:aspect,reduceMotion:false)
          for body in players {
            let head = camera.projected(body[.head],aspect:aspect)
            let hand = camera.projected(body[.grip],aspect:aspect)
            XCTAssertLessThan(max(abs(head.x),abs(head.y),abs(hand.x),abs(hand.y)),1)
          }
        }
      }
      XCTAssertNil(walk.greeting(at:walk.arrival+MatchHandshake.Greeting.reply.end+0.05))
    }
  }

  func testPlayerSettlesOverPlantedFeetWithoutFoldingTheRacketDuringApplause() throws {
    let serve = try XCTUnwrap(StrokeStudioClip(.serve))
    let original = try XCTUnwrap(serve.frame(serve.contactTime+0.40)).near
    for side in 0...1 {
      for t in stride(from:0.0, through:1.3, by:1.0/120) {
        var pose = original
        pose.settleForApplause(at:t,side:side)
        pose.saluteCrowd(at:t,reduceMotion:false)
        XCTAssertEqual(pose[.leftShoe],original[.leftShoe])
        XCTAssertEqual(pose[.rightShoe],original[.rightShoe])
        XCTAssertEqual(simd_distance(pose[.grip],pose[.strings]),0.49,accuracy:0.001)
        XCTAssertEqual(simd_distance(pose[.strings],pose[.racketEdge]),0.132,accuracy:0.001)
        if t >= 1 {
          let support = (pose[.leftShoe]+pose[.rightShoe])/2
          let hips = (pose[.leftHip]+pose[.rightHip])/2
          XCTAssertLessThan(hypot(support.x-hips.x,support.z-hips.z),0.10)
          if t <= 1.05 { XCTAssertGreaterThan(pose[.leftHand].y,pose[.head].y) }
        }
      }
    }
  }

  func testBothPlayersReactToAnEasyNetMiss() throws {
    for hitter in 0...1 {
      for stroke in [TennisStrokeStyle.volley, .overhead] {
        var game = PracticeEngine(settings:.init(local:true))
        game.phase = .live
        game.launch(hitter,aim:Vec(x:4,y:7),kind:.cross)
        game.flight?.stroke = stroke
        game.flight?.fault = "net"
        game.end(1-hitter,reason:"Net",tip:"",random:{0.6})
        game.pointResolution?.elapsed = 0.55
        var performance = CourtPerformance(game:game)
        performance.update(game:game,dt:PointReplay.tick)
        let frame = try XCTUnwrap(performance.frame)
        let missed = hitter == 0 ? frame.near : frame.far
        let won = hitter == 0 ? frame.far : frame.near
        XCTAssertGreaterThan(missed.smile.x-missed.smile.y,0.3)
        XCTAssertGreaterThan(won.smile.x,0.7)
        XCTAssertEqual(won.smile.x,won.smile.y,accuracy:0.001)
      }
    }
  }
}
