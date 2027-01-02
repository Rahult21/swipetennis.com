import XCTest
import simd
@testable import TennisCore

final class CourtPresentationTests: XCTestCase {
  func testNetStanceLastsThroughBothLinesAndReleasesOnEachPlayersFirstStep() {
    for leader in 0...1 {
      let scene = MatchHandshake(afterFinalPointAt:[Vec(x:3.4,y:24.6),Vec(x:1.6,y:-0.94)],
        ball:.zero,venue:.harbor,startTime:0,firstSpeaker:leader,models:[.tessa,.iconPlayer])
      let end = MatchHandshake.Greeting.reply.end
      for side in 0...1 {
        func pose(_ t: Double) -> AthletePose {
          let frame = scene.frame(at:scene.arrival+t)
          return side == 0 ? frame.near : frame.far
        }
        let leave = end + (leader == side ? 0 : 0.51)
        let planted = pose(0)
        XCTAssertEqual(pose(-1).netStance,0)
        for tick in 0...Int(leave*120) {
          let p = pose(Double(tick)/120)
          XCTAssertEqual(p.netStance,1,accuracy:0.00001)
          for foot in [BodyJoint.leftShoe,.rightShoe] {
            XCTAssertLessThan(simd_distance(p[foot],planted[foot]),0.00001)
          }
        }
        XCTAssertEqual(pose(leave+0.14).netStance,0.5,accuracy:0.001)
        XCTAssertEqual(pose(leave+0.3).netStance,0)
        XCTAssertEqual(pose(2.4).greetingReach,0)
      }
    }
  }

  func testHandshakeKeepsClaspContinuousAndPreservesNonPilotMensWalk() {
    let starts = [Vec(x:3.4,y:24.6),Vec(x:1.6,y:-0.94)]
    for side in 0...1 {
      func scene(_ models: [AthleteModel]?) -> MatchHandshake {
        MatchHandshake(afterFinalPointAt:starts,ball:.zero,venue:.harbor,startTime:0,
          firstSpeaker:0,models:models)
      }
      let original = scene(nil)
      for model in AthleteModel.allCases {
        let walk = scene(AthleteModel.roster(localSide:side,selected:model))
        func pose(_ scene: MatchHandshake, _ time: Double) -> AthletePose {
          let frame = scene.frame(at:time)
          return side == 0 ? frame.near : frame.far
        }
        if model.isWoman || CeremonyStyle.profile(model) != nil {
          let onset = walk.arrival-(side == 0 ? 0.62 : 0.50)
          for time in [onset,walk.arrival+1.62] {
            let before = pose(walk,time-0.002), after = pose(walk,time+0.002)
            XCTAssertLessThan(simd_distance(before[.rightElbow],after[.rightElbow]),0.020,model.rawValue)
          }
          let clasp = walk.frame(at:walk.arrival+0.55)
          XCTAssertLessThan(simd_distance(clasp.near[.grip],clasp.far[.grip]),0.0001,model.rawValue)
          XCTAssertNotNil(pose(walk,1).eyeTarget,model.rawValue)
          XCTAssertLessThan(abs(pose(walk,walk.duration-0.5).gaze.x),0.1,model.rawValue)
        } else {
          for time in [1,walk.arrival+0.55,walk.duration-0.5] {
            let current = pose(walk,time), legacy = pose(original,time)
            for joint in BodyJoint.allCases {
              XCTAssertEqual(current[joint],legacy[joint],model.rawValue)
            }
            XCTAssertEqual(current.gaze,legacy.gaze,model.rawValue)
          }
        }
      }
    }
  }

  func testLobbyFeedBouncesOnceBeforeReachingTheUndersideOfTheRacket() {
    let release = LobbyTapFeed.release, bounce = LobbyTapFeed.bounce, tap = LobbyTapFeed.firstTap
    let radius = Float(CourtNet.ballRadius)
    for side: Float in [-1,1] {
      for height: Float in [0.74,0.85,0.96] {
        let hand = CourtPoint3D(0.05*side,1.20,-0.40)
        let strings = CourtPoint3D(0.59*side,height,-0.62)
        func ball(_ t: Float) -> CourtPoint3D { LobbyTapFeed.position(at:t,from:hand,to:strings) }
        XCTAssertEqual(ball(release),hand)
        XCTAssertEqual(ball(bounce).y,radius)
        XCTAssertEqual(ball(tap),strings)
        let step: Float = 0.01
        let incoming = (ball(bounce)-ball(bounce-step))/step
        let outgoing = (ball(bounce+step)-ball(bounce))/step
        XCTAssertLessThan(outgoing.y,-incoming.y)
        XCTAssertLessThan(abs(outgoing.x),abs(incoming.x))
        for (start,end) in [(release,bounce),(bounce,tap)] {
          let mid = (start+end)/2
          let acceleration = (ball(mid-step).y-2*ball(mid).y+ball(mid+step).y)/(step*step)
          XCTAssertEqual(acceleration,-9.81,accuracy:0.01)
          var previous = ball(start)
          for frame in 1...120 {
            let point = ball(start+(end-start)*Float(frame)/120)
            XCTAssertGreaterThanOrEqual(point.y,radius)
            XCTAssertGreaterThan((point.x-previous.x)*side,0)
            XCTAssertLessThan(point.z,previous.z)
            if start == release { XCTAssertLessThan(point.y,previous.y) }
            else { XCTAssertGreaterThan(point.y,previous.y) }
            previous = point
          }
        }
      }
    }
  }

  func testLobbyTapKeepsTheElbowTuckedAndWristSlightlyLower() {
    // Cover the inside clearance, ground bounce, outside lift and catch
    // across a range of fitted limb lengths. The grip is still unmirrored.
    for scale: Float in [0.90, 1, 1.12] {
      let arm = LimbGeometry(upper:0.29*scale, lower:0.26*scale)
      for x: Float in [0.21, 0.27, 0.395] {
        var lastHeight: Float = 0
        for i in 0...160 {
          let grip = CourtPoint3D(x,0.962+Float(i)*0.001,-0.20)
          let tap = LobbyTapArm(grip:grip)
          let shoulder = CourtPoint3D(0.18,1.40,-0.03)
          let (elbow,wrist) = tap.joints(from:shoulder,arm:arm,right:true)
          XCTAssertEqual(simd_distance(shoulder,elbow),arm.upper,accuracy:0.00001)
          XCTAssertEqual(simd_distance(elbow,wrist),arm.lower,accuracy:0.00001)
          XCTAssertGreaterThan(elbow.z,shoulder.z+0.04)
          XCTAssertLessThan(abs(elbow.x-shoulder.x),0.075)
          XCTAssertLessThan(wrist.y,elbow.y-0.009)
          XCTAssertGreaterThan(wrist.y,elbow.y-0.065)
          XCTAssertLessThan(wrist.z,elbow.z-0.15)
          XCTAssertGreaterThan(wrist.y,lastHeight)
          lastHeight = wrist.y
          let mirror = CourtPoint3D(-1,1,1)
          let left = tap.joints(from:shoulder*mirror,arm:arm,right:false)
          XCTAssertEqual(left.elbow,elbow*mirror)
          XCTAssertEqual(left.wrist,wrist*mirror)
        }
      }
    }
  }

  func testLockerBaseCentersEveryRigOnThePreviewMark() {
    for model in AthleteModel.allCases {
      let pose = AthletePose.lockerBase(for:model)
      XCTAssertEqual(pose.leftHanded, model.leftHanded)
      let center = (pose[.leftShoe] + pose[.rightShoe]) * 0.5
      XCTAssertEqual(center.x, 4.115, accuracy:0.001)
      XCTAssertEqual(center.z, 24.6, accuracy:0.001)
      XCTAssertGreaterThan(pose[.head].y, 1.4)
      for joint in BodyJoint.allCases {
        XCTAssertTrue(simd_length(pose[joint] - center) < 2, model.rawValue)
      }
    }
  }

  func testLockerIdleKeepsFeetPlantedAndRacketAttachedAcrossTheRoster() {
    for model in AthleteModel.allCases {
      let base = AthletePose.lockerBase(for:model)
      var still = base
      still.poseForLocker(model:model,closeUp:false,time:nil)
      XCTAssertEqual(still.blink, 0)
      for t in [0.0, 1.1, 3.1, 4.7, 5.175, 5.75, 10.2] {
        var pose = base
        pose.poseForLocker(model:model,closeUp:true,time:t)
        for foot in [BodyJoint.leftShoe, .rightShoe] {
          XCTAssertEqual(pose[foot], still[foot])
        }
        XCTAssertEqual(simd_distance(pose[.strings],pose[pose.racketHand]), 0.49, accuracy:0.0001)
        XCTAssertEqual(pose.blink, t == 3.1 ? 1 : 0, accuracy:0.0001)
        XCTAssertTrue(pose.racketOrientation(at:pose[pose.racketHand]).angle.isFinite)
        let edge = pose[.racketEdge] - pose[.strings]
        XCTAssertEqual(simd_length(edge), 0.14, accuracy:0.0001)
        XCTAssertEqual(simd_dot(edge, pose[.strings] - pose[pose.racketHand]), 0, accuracy:0.0001)
        if t == 5.175 {
          let restingEdge = still[.racketEdge] - still[.strings]
          XCTAssertLessThan(simd_dot(edge,restingEdge), -0.015)
        }
      }
    }
  }

  func testSaraLobbyGesturesCloseSmoothlyAndKeepPropTargets() {
    for move in LobbyMove.allCases {
      func frame(_ time: Double) -> AthletePose {
        var p = AthletePose()
        p[.leftShoulder] = [-0.185,1.46,0]
        p[.rightShoulder] = [0.185,1.46,0]
        p[.leftElbow] = p[.leftShoulder]+[-0.04,-0.28,0.015]
        p[.leftHand] = p[.leftElbow]+[-0.02,-0.27,-0.05]
        p[.grip] = [0.17,1.23,-0.31]
        SaraLobbyMotion.follow(&p,move:move,time:Float(time))
        return p
      }
      let first = frame(0)
      var prior = first
      var excursion: Float = 0
      for sample in 1...780 {
        let p = frame(Double(sample)*move.duration/780)
        excursion = max(excursion,simd_distance(p[.leftShoulder],first[.leftShoulder]))
        XCTAssertEqual(p[.grip],first[.grip])
        XCTAssertEqual(p[.leftShoulder]+p[.rightShoulder],[0,2.92,0])
        if move == .interview {
          for (a,b) in [(BodyJoint.leftShoulder,BodyJoint.leftElbow),(.leftElbow,.leftHand)] {
            XCTAssertEqual(simd_distance(p[a],p[b]),simd_distance(first[a],first[b]),accuracy:0.00001)
          }
        } else {
          XCTAssertEqual(p[.leftHand],first[.leftHand])
        }
        for j in [BodyJoint.leftShoulder,.leftElbow,.leftHand,.rightElbow] {
          XCTAssertLessThan(simd_distance(p[j],prior[j]),0.011)
        }
        prior = p
      }
      XCTAssertGreaterThan(excursion,0.007)
      XCTAssertLessThan(simd_distance(first[.leftHand],prior[.leftHand]),0.00001)
      XCTAssertLessThan(simd_distance(first[.leftShoulder],prior[.leftShoulder]),0.00001)
    }
    XCTAssertEqual(SaraLobbyMotion.microphone(0),0)
    XCTAssertEqual(SaraLobbyMotion.microphone(2),1)
    XCTAssertEqual(SaraLobbyMotion.microphone(6.5),0)
  }

  func testSaraInspectionStaysLevelThroughBreathAndRacketTurn() {
    let base = AthletePose.lockerBase(for:.sara)
    for i in 0...528 {
      var p = base
      p.poseForLocker(model:.sara,closeUp:i.isMultiple(of:2),time:Double(i)/60)
      let line = p[.rightShoulder]-p[.leftShoulder]
      XCTAssertLessThan(abs(line.y),0.002)
      XCTAssertLessThan(abs(line.z),0.013)
      XCTAssertLessThan(abs(p[.leftHip].y-p[.rightHip].y),0.001)
      XCTAssertLessThan(abs(p[.head].x-4.115),0.004)
      XCTAssertLessThan(abs(p.gaze.x),0.09)
    }
  }

  func testSaraLockerReturnsHerAttentionToTheViewerWithoutMovingHerFeet() {
    let base = AthletePose.lockerBase(for:.sara)
    func frame(_ t: Double) -> AthletePose {
      var pose = base
      pose.poseForLocker(model:.sara,closeUp:true,time:t)
      return pose
    }
    var previous = frame(0)
    for i in 1...2200 {
      let next = frame(Double(i)/240)
      XCTAssertEqual(next[.leftShoe],previous[.leftShoe])
      XCTAssertEqual(next[.rightShoe],previous[.rightShoe])
      XCTAssertLessThan(simd_distance(next.gaze,previous.gaze),0.005)
      XCTAssertLessThan(simd_distance(next.smile,previous.smile),0.009)
      XCTAssertLessThan(simd_distance(next[.grip],previous[.grip]),0.003)
      previous = next
    }
    XCTAssertLessThan(frame(4.55).eyeTarget!.y,frame(4.55).gaze.y)
    XCTAssertGreaterThan(frame(5.63).eyeTarget!.y,frame(5.63).gaze.y)
    XCTAssertGreaterThan(frame(6.4).smile.y,frame(5).smile.y+0.3)
  }

  func testRaulRosterAndSavedMatch() throws {
    let player = AthleteModel.raul
    XCTAssertFalse(player.isWoman)
    XCTAssertFalse(player.leftHanded)
    XCTAssertEqual(player.template, .ilan)
    XCTAssertEqual(player.meshName, "CourtRaul")
    XCTAssertEqual(player.heightCM, AthleteModel.ilan.heightCM)
    for side in 0...1 {
      var game = PracticeEngine(settings:.init())
      game.playerModels = AthleteModel.roster(localSide:side,selected:player)
      let saved = try JSONEncoder().encode(game)
      XCTAssertEqual(try JSONDecoder().decode(PracticeEngine.self,from:saved).athleteModel(side),player)
    }
  }

  func testSaraUsesWomensFootworkAndSurvivesMatchRestore() throws {
    let sara = AthleteModel.sara
    XCTAssertTrue(sara.isWoman)
    XCTAssertFalse(sara.leftHanded)
    XCTAssertEqual(sara.heightCM, AthleteModel.woman.heightCM)
    XCTAssertEqual(sara.template, .woman)
    XCTAssertEqual(sara.meshName, "CourtSara")
    for side in 0...1 {
      var game = PracticeEngine(settings:.init())
      game.playerModels = AthleteModel.roster(localSide:side,selected:sara)
      let data = try JSONEncoder().encode(game)
      XCTAssertEqual(try JSONDecoder().decode(PracticeEngine.self,from:data).athleteModel(side),sara)
    }
  }

  func testMidnightBlueIsAvailableOnEitherSideOfTheCourt() {
    let player = AthleteModel.midnightBlue
    XCTAssertEqual(player.displayName, "Paes")
    XCTAssertFalse(player.isWoman)
    XCTAssertFalse(player.leftHanded)
    XCTAssertEqual(player.template, .ilan)
    XCTAssertEqual(player.meshName, "CourtMidnightBlue")
    for candidate in AthleteModel.allCases {
      for side in 0...1 {
        let lineup = AthleteModel.roster(localSide:side,selected:candidate)
        XCTAssertEqual(lineup[side],candidate)
        XCTAssertNotEqual(lineup[1-side].isWoman,candidate.isWoman)
      }
    }
  }

  func testTourWardrobesHaveDistinctClothingAndCoverEachBackground() {
    for women in [true,false] {
      let roster = AthleteModel.allCases.filter { $0.isWoman == women }
      XCTAssertEqual(Set(roster.map(\.background)),Set(TourBackground.allCases))
    }
    let signatures = AthleteModel.allCases.map { model in
      let kit = AvatarWardrobe.tour(model)
      return [kit.shirt.rawValue,kit.color.rawValue,kit.bottoms.rawValue,
              kit.headwear.rawValue,kit.shoe.rawValue,kit.wristband.rawValue].joined(separator:"/")
    }
    XCTAssertEqual(Set(signatures).count,AthleteModel.allCases.count)
  }

  func testCustomSlotsKeepTheirOwnNamesAndBaseRigs() {
    var locker = AvatarLockerState()
    let woman = SavedAvatar(model:.tessa,name:"Sidney",wardrobe:.tour(.tessa))
    let man = SavedAvatar(model:.nico,name:"Court Blue",wardrobe:.tour(.nico))
    locker.save(woman)
    locker.save(man)
    XCTAssertEqual(locker.active(for:.nico),man)
    XCTAssertNil(locker.active(for:.tessa))
    XCTAssertEqual(AvatarLockerState(data:locker.data),locker)
    locker.activeCustom = nil
    XCTAssertNil(locker.active(for:.nico))
    XCTAssertEqual(locker.slot(women:true),woman)
    locker.save(woman)
    locker.delete(women:true)
    XCTAssertNil(locker.active(for:.tessa))
    XCTAssertEqual(locker.slot(women:false),man)
    XCTAssertTrue(woman.model.leftHanded)
  }

  func testRaulTourKitAndCustomLooksSurvivePracticeAndReplay() throws {
    let suite = "RaulKit-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
    defer { defaults.removePersistentDomain(forName:suite) }
    let tour = AvatarWardrobe.tour(.raul)
    XCTAssertEqual(tour,AvatarWardrobe(shirt:.polo,color:.navy,bottoms:.white,
      wristband:.chalk,shoe:.midnight,racket:.classic,skinTone:.honey,outfit:.navy))
    var locker = AvatarLockerState()
    defaults.set(locker.data,forKey:AvatarLockerState.key)
    XCTAssertEqual(AvatarLockerState.wardrobe(for:.raul,defaults:defaults),tour)
    defaults.set(KitColor.ember.rawValue,forKey:"kitColor")
    let pieces = tour.applyingLegacySettings(defaults)
    XCTAssertNil(pieces.outfit)
    XCTAssertEqual(pieces.color,.ember)
    for look in [tour,pieces,.previousRaul] {
      locker.save(.init(model:.raul,name:"Custom",wardrobe:look))
      defaults.set(locker.data,forKey:AvatarLockerState.key)
      let selected = AvatarLockerState.wardrobe(for:.raul,defaults:defaults)
      XCTAssertEqual(selected,look)
      var game = PracticeEngine(settings:.init())
      game.avatarAppearance = .init(model:.raul,wardrobe:selected)
      game.phase = .live
      let restored = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
      var replay = PointReplay()
      replay.record(RallyFrame(near:AthletePose(),far:AthletePose(),ball:.zero),game:restored,hit:false)
      XCTAssertEqual(replay.suffix(from:0).avatarAppearance?.playbackWardrobe(saved:nil),look)
    }
  }

  func testOldRaulMatchResolvesOnlyUnclaimedTourUniform() throws {
    struct OldSnapshot: Encodable {
      let model: AthleteModel
      let wardrobe: AvatarWardrobe
    }
    for model in [AthleteModel.raul,.sara] {
      let old = OldSnapshot(model:model,wardrobe:.previousRaul)
      let snapshot = try JSONDecoder().decode(MatchAvatarAppearance.self,from:JSONEncoder().encode(old))
      XCTAssertEqual(snapshot.playbackWardrobe(saved:nil),model == .raul ? .tour(.raul) : old.wardrobe)
      let saved = SavedAvatar(model:model,name:"Original",wardrobe:old.wardrobe)
      XCTAssertEqual(snapshot.playbackWardrobe(saved:saved),old.wardrobe)
      XCTAssertEqual(snapshot.wardrobe,old.wardrobe)
    }
  }

  func testMatchKeepsItsOutfitAcrossSaveAndReplay() throws {
    var engine = PracticeEngine(settings:.init())
    var look = AvatarWardrobe.tour(.tessa)
    look.color = .violet
    engine.avatarAppearance = MatchAvatarAppearance(model:.tessa,wardrobe:look)
    let restored = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(engine))
    XCTAssertEqual(restored.avatarAppearance?.model,.tessa)
    XCTAssertEqual(restored.avatarAppearance?.wardrobe,look)
    engine.phase = .live
    var replay = PointReplay()
    replay.record(RallyFrame(near:AthletePose(),far:AthletePose(),ball:.zero),game:engine,hit:false)
    XCTAssertEqual(replay.suffix(from:0).avatarAppearance?.wardrobe,look)
  }


  func testSplitLandingWidensFeetAndAbsorbsWeightBeforeReturningUpright() {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init(local:true))
      game.phase = .live
      var motion = AthleteMotion()
      let ready = motion.sample(game:game,side:side,hit:false,dt:0,reduceMotion:false)
      game.splitStarted[side] = game.time
      func pose(_ t: Double) -> AthletePose {
        game.time = t + game.splitStarted[side]
        return motion.sample(game:game,side:side,hit:false,dt:PointReplay.tick,reduceMotion:false)
      }
      let airborne = pose(0.09), landed = pose(0.204), recovered = pose(0.45)
      XCTAssertGreaterThan(airborne[.leftShoe].y, ready[.leftShoe].y + 0.09)
      XCTAssertEqual(landed[.leftShoe].y, ready[.leftShoe].y,accuracy:0.001)
      XCTAssertGreaterThan(simd_distance(landed[.leftShoe],landed[.rightShoe]),
                           simd_distance(ready[.leftShoe],ready[.rightShoe]) + 0.08)
      XCTAssertLessThan(landed[.head].y,ready[.head].y - 0.035)
      XCTAssertEqual(recovered[.head].y,ready[.head].y,accuracy:0.01)
    }
  }

  func testGazeTracksInEachPlayersOwnFrameAndReturnsToRest() {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init(local:true))
      game.phase = .live
      let pos = game.players[side].pos
      let sign = side == 0 ? 1.0 : -1.0
      game.ball = Vec(x:pos.x+sign*3,y:pos.y-sign*2)
      var motion = AthleteMotion()
      var pose = AthletePose()
      for _ in 0..<90 { pose = motion.sample(game:game,side:side,hit:false,dt:PointReplay.tick,reduceMotion:false) }
      XCTAssertGreaterThan(pose.gaze.x,0.5)
      XCTAssertLessThan(pose.gaze.y,0)
      game.phase = .ready
      for _ in 0..<90 { pose = motion.sample(game:game,side:side,hit:false,dt:PointReplay.tick,reduceMotion:false) }
      XCTAssertEqual(pose.gaze.x,0,accuracy:0.001)
    }
  }

  func testAllReceiversFindTheServerBeforeTheirHeadsFinishTurning() throws {
    var game = PracticeEngine(settings:.init(local:true))
    game.scoring = PracticeScore(format:.tennis,firstServer:1)
    game.phase = .ready
    game.players[0].pos = Vec(x:1,y:24)
    game.players[1].pos = Vec(x:7,y:0)
    for model in AthleteModel.allCases {
      var motion = AthleteMotion()
      motion.model = model
      let ready = motion.sample(game:game,side:0,hit:false,dt:PointReplay.tick,reduceMotion:false)
      let target = try XCTUnwrap(ready.eyeTarget)
      XCTAssertGreaterThan(target.x,ready.gaze.x,model.displayName)
      XCTAssertGreaterThan(ready.gaze.x,0,model.displayName)
      XCTAssertNil(motion.sample(game:game,side:0,hit:false,dt:PointReplay.tick,reduceMotion:true).eyeTarget)
    }
  }

  func testCourtEffortAndBreathingForEveryPlayer() {
    for model in AthleteModel.allCases {
      var game = PracticeEngine(settings:.init(local:true))
      var motion = AthleteMotion()
      motion.model = model
      game.phase = .live
      game.rally = 1
      let fresh = motion.sample(game:game,side:0,hit:false,dt:0.02,reduceMotion:false)
      game.rally = 18
      var peak = fresh
      for tick in 1...48 {
        game.time = Double(tick)/30
        peak = motion.sample(game:game,side:0,hit:false,dt:1.0/30,reduceMotion:false)
      }
      XCTAssertGreaterThan(peak.exertion,fresh.exertion+0.6,model.displayName)
      XCTAssertGreaterThan(peak.recoveryBreath,0,model.displayName)
      game.phase = .point
      let rest = motion.sample(game:game,side:0,hit:false,dt:24,reduceMotion:true)
      XCTAssertLessThan(rest.exertion,0.05,model.displayName)
      XCTAssertEqual(rest.recoveryBreath,0,model.displayName)
    }
  }

  func testPoseFoldsPreserveMaterialFlagsAndReactToTurn() {
    var p = AthletePose()
    p[.leftHip] = [-0.1,1,0]; p[.rightHip] = [0.1,1,0]
    p[.leftShoulder] = [-0.2,1.47,0]; p[.rightShoulder] = [0.2,1.47,0]
    let neutral = CourtFabricLoad(p)
    XCTAssertEqual(neutral.turn,0)
    p[.leftShoulder].z = -0.34
    let turn = CourtFabricLoad(p)
    XCTAssertGreaterThan(turn.bend,neutral.bend)
    XCTAssertNotEqual(turn.turn,0)
    p[.leftShoulder].z = 0; p[.rightShoulder].z = -0.34
    XCTAssertEqual(CourtFabricLoad(p).turn,-turn.turn)
    for flags in [0,4098,16384,32778,65535] {
      let packed = Int(turn.encoded(layout:flags))
      XCTAssertEqual(packed & 65535, flags)
      XCTAssertEqual(packed >> 16,turn.code)
      XCTAssertEqual(neutral.encoded(layout:packed),neutral.encoded(layout:flags))
    }
  }

  func testLegContoursRespectRigAndSockLine() {
    for front: Float in [-1,1] {
      let leg = CourtLowerLeg(knee:[0.13,0.52,0],ankle:[0.13,0.09,0],forward:front)
      let cap = CourtPoint3D(0.13,0.52,front*0.065)
      let calf = CourtPoint3D(0.16,0.38,-front*0.06)
      XCTAssertGreaterThan(front*(leg.fitted(cap)-cap).z,0.004)
      XCTAssertGreaterThan(leg.fitted(calf).x,calf.x)
      XCTAssertLessThan(front*(leg.fitted(calf)-calf).z,0)
      for point: CourtPoint3D in [[0.17,0.19,0],[0.12,0.69,0],[0.13,0.09,0]] {
        XCTAssertEqual(leg.fitted(point),point)
      }
    }
  }

  func testRecoverySettlesAfterLongRallyAndSurvivesInterpolation() {
    var game = PracticeEngine(settings:.init(local:true))
    game.phase = .live
    game.rally = 18
    var motion = AthleteMotion()
    motion.model = .mara
    var hard = AthletePose()
    for _ in 0..<120 { hard = motion.sample(game:game,side:0,hit:false,dt:PointReplay.tick,reduceMotion:false) }
    XCTAssertGreaterThan(hard.exertion,0.7)
    game.phase = .point
    let recovering = motion.sample(game:game,side:0,hit:false,dt:PointReplay.tick,reduceMotion:false)
    XCTAssertGreaterThan(recovering.recoveryBreath,0)
    let resting = motion.sample(game:game,side:0,hit:false,dt:30,reduceMotion:true)
    XCTAssertLessThan(resting.exertion,0.05)
    XCTAssertEqual(resting.recoveryBreath,0)
    XCTAssertEqual(recovering.blended(to:resting,by:0.5).exertion,(recovering.exertion+resting.exertion)/2,accuracy:0.001)
  }

  func testMatchVictoryKeepsTheFeetDownAndRaisesBothHands() {
    let start = AthletePose.winnerReaction(at:0,celebration:.matchWin)
    let peak = AthletePose.winnerReaction(at:0.85,celebration:.matchWin)
    XCTAssertEqual(start[.leftShoe],peak[.leftShoe])
    XCTAssertEqual(start[.rightShoe],peak[.rightShoe])
    XCTAssertGreaterThan(peak[.leftHand].y,peak[.leftShoulder].y+0.36)
    XCTAssertGreaterThan(peak[.grip].y,peak[.rightShoulder].y+0.36)
    XCTAssertGreaterThan(peak[.strings].y,peak[.grip].y)
    XCTAssertGreaterThan(peak.smile.x,0.85)
  }

  func testServeShowsTrophyThenTucksTossArmAndKeepsImpact() throws {
    var game = TrainingFeed.serve(.wide,surface:.hard)
    game.requestServe(0)
    var motion = CourtPerformance(game:game)
    for _ in 0..<900 where game.contactSerial == 0 {
      game.swingAtTestToss(0)
      game.step(PointReplay.tick,random:{ 0.99 })
      motion.update(game:game,dt:PointReplay.tick)
    }
    let clip = motion.replay
    let strike = try XCTUnwrap(clip.strikes.last)
    let trophy = try XCTUnwrap(clip.frame(at:strike.time-0.30)).near
    let hit = try XCTUnwrap(clip.frame(at:strike.time)).near
    XCTAssertGreaterThan(trophy[.leftShoulder].y,trophy[.rightShoulder].y+0.09)
    XCTAssertGreaterThan(trophy[.leftHand].y, trophy[.head].y)
    XCTAssertLessThan(hit[.leftHand].y,hit[.head].y)
    XCTAssertEqual(simd_distance(hit[.strings],strike.point),0,accuracy:0.0001)
  }

  func testReplayMarksEachGroundContactAndSkipsNetImpacts() throws {
    for surface in CourtSurface.allCases {
      for fault in [nil, "wide", "net"] as [String?] {
        var game = PracticeEngine(settings:.init(local:true,surface:surface))
        game.phase = .live
        var motion = CourtPerformance(game:game)
        game.launch(1,aim:Vec(x:0.1,y:19),kind:.cross,fault:fault)
        let original = try XCTUnwrap(game.flight)
        motion.update(game:game,dt:PointReplay.tick)
        for _ in 0..<720 where game.needsSimulation {
          game.step(PointReplay.tick,random:{0.99}); motion.update(game:game,dt:PointReplay.tick)
        }
        let clip = motion.replay.finishingShot
        if fault == "net" { XCTAssertNil(clip.lastShotBounceTime); continue }
        XCTAssertEqual(clip.bounceTimes.count,fault == "wide" ? 2 : 1)
        if fault == "wide" {
          let last = try XCTUnwrap(clip.bounceTimes.last)
          XCTAssertEqual(clip.frame(at:last)?.bounce?.position,game.secondOutBounce)
        }
        let t = try XCTUnwrap(clip.lastShotBounceTime)
        let frame = try XCTUnwrap(clip.frame(at:t))
        XCTAssertEqual(frame.bounce?.position,original.landing)
        XCTAssertEqual(frame.bounce?.surface,surface)
        XCTAssertNil(clip.frame(at:t - PointReplay.tick)?.bounce)
        XCTAssertGreaterThan(t,try XCTUnwrap(clip.strikes.last).time)
      }
    }
  }

  func testPracticeRecordsPersistWithoutCountingAbandonedAttempts() throws {
    var record = TacticalPracticeRecord()
    for success in [true, true, false, true] { record.finish(success:success) }
    let restored = try JSONDecoder().decode(TacticalPracticeRecord.self,from:JSONEncoder().encode(record))
    XCTAssertEqual(restored.attempts,4)
    XCTAssertEqual(restored.successes,3)
    XCTAssertEqual(restored.bestStreak,2)
    XCTAssertEqual(restored.streak,1)
  }
}

extension CourtPresentationTests {
  func testStudioUsesActualContactsAndPreservesNaturalReach() throws {
    for stroke in StudioStroke.allCases {
      let clip = try XCTUnwrap(StrokeStudioClip(stroke),stroke.rawValue)
      let contact = try XCTUnwrap(clip.frame(clip.contactTime))
      XCTAssertGreaterThan(clip.duration,0.85,stroke.rawValue)
      XCTAssertEqual(simd_distance(contact.near[.strings],contact.ball),0,accuracy:0.001,stroke.rawValue)
      for t in stride(from:0.0,through:clip.duration,by:PointReplay.tick) {
        let f = try XCTUnwrap(clip.frame(t))
        for p in [f.near,f.far] {
          XCTAssertLessThanOrEqual(simd_distance(p[.rightShoulder],p[.grip]),0.681,stroke.rawValue)
          XCTAssertLessThanOrEqual(simd_distance(p[.leftShoulder],p[.leftHand]),0.681,stroke.rawValue)
          XCTAssertEqual(simd_distance(p[.strings],p[.grip]),0.49,accuracy:0.001,stroke.rawValue)
        }
      }
    }
  }
  func testRallySplitOpensTowardTheBallForEveryAvatar() {
    for model in AthleteModel.allCases {
      for side in 0...1 {
        let receiverY = side == 0 ? 22.6 : PracticeEngine.length-22.6
        let senderY = side == 0 ? 1.0 : PracticeEngine.length-1.0
        let bounceY = side == 0 ? 21.2 : PracticeEngine.length-21.2
        for direction in [-1.0,1.0] {
          var game = PracticeEngine(settings:.init(local:true,surface:.hard,allCourtTraining:false))
          game.playerModels = side == 0 ? [model,.man] : [.man,model]
          game.phase = .live
          game.players[side].pos = Vec(x:4.115,y:receiverY)
          game.players[1-side].pos = Vec(x:4.115,y:senderY)
          for slot in game.players.indices { game.players[slot].destination = game.players[slot].pos }
          game.launch(1-side,aim:Vec(x:4.115+direction*2.5,y:bounceY),kind:.cross)
          var motion = AthleteMotion(model:model)
          let ready = motion.sample(game:game,side:side,hit:false,dt:0,reduceMotion:false)
          game.flight?.elapsed = 0.116
          game.time += 0.116
          let split = motion.sample(game:game,side:side,hit:false,dt:PointReplay.tick,reduceMotion:false)
          let centre = (split[.leftShoe].x+split[.rightShoe].x-ready[.leftShoe].x-ready[.rightShoe].x)*0.5
          XCTAssertGreaterThan(centre*Float(direction),0.013,model.displayName)
          let readyWidth = abs(ready[.rightShoe].x-ready[.leftShoe].x)
          let splitWidth = abs(split[.rightShoe].x-split[.leftShoe].x)
          XCTAssertGreaterThan(splitWidth,readyWidth+0.08,model.displayName)
        }
      }
    }
  }

  func testWideGroundstrokesIncludeSplitContactAndInwardRecovery() throws {
    for stroke in [StudioStroke.forehand,.backhand] {
      let clip = try XCTUnwrap(StrokeStudioClip(stroke,wideBall:true))
      let opening = try XCTUnwrap(clip.frame(0))
      let lifted = try XCTUnwrap(clip.frame(0.085))
      let impact = try XCTUnwrap(clip.frame(clip.contactTime))
      let recovered = try XCTUnwrap(clip.frame(clip.duration))
      func centre(_ frame: RallyFrame) -> Float {
        (frame.near[.leftHip].x+frame.near[.rightHip].x)*0.5
      }
      XCTAssertGreaterThan(min(lifted.near[.leftShoe].y,lifted.near[.rightShoe].y),
                           min(opening.near[.leftShoe].y,opening.near[.rightShoe].y)+0.035,stroke.rawValue)
      XCTAssertGreaterThan(abs(centre(impact)-centre(opening)),1.6,stroke.rawValue)
      XCTAssertEqual(simd_distance(impact.ball,impact.near[.strings]),0,accuracy:0.002,stroke.rawValue)
      XCTAssertLessThan(abs(centre(recovered)-4.115),abs(centre(impact)-4.115)-0.55,stroke.rawValue)
      if stroke == .backhand { XCTAssertGreaterThan(impact.near.supportGrip,0.9) }
      XCTAssertGreaterThan(recovered.near.supportGrip,0.80,stroke.rawValue)
      XCTAssertGreaterThan(recovered.near[.strings].y-recovered.near[.grip].y,0.24,stroke.rawValue)
    }
  }

  func testQuickStartShowsAnActualRunAndTwoDifferentShotDepths() throws {
    let run = try XCTUnwrap(StrokeStudioClip(.chase))
    let start = try XCTUnwrap(run.frame(0)).near, hit = try XCTUnwrap(run.frame(run.contactTime)).near
    let hips = (hit[.leftHip]+hit[.rightHip]-start[.leftHip]-start[.rightHip])*0.5
    XCTAssertGreaterThan(hips.x,3.5, "The running lesson should show several real lateral strides.")

    func opponentLanding(_ stroke: StudioStroke) throws -> Vec {
      let clip = try XCTUnwrap(StrokeStudioClip(stroke))
      let returnFlight = try XCTUnwrap(clip.recording.decisions[1]?.game.flight)
      XCTAssertEqual(returnFlight.hitter,0)
      return returnFlight.landing
    }
    let deep = try opponentLanding(.forehand), short = try opponentLanding(.backhand)
    XCTAssertGreaterThan(short.y-deep.y,2.0, "The quick-start diagonal and drive should teach visibly different depths.")
  }

  func testSetStanceAndServiceCoilInTheRecordedPose() throws {
    for stroke in [StudioStroke.serve,.forehand,.backhand,.volley] {
      let clip = try XCTUnwrap(StrokeStudioClip(stroke))
      let pose = try XCTUnwrap(clip.frame(clip.contactTime-0.30)).near
      let shoes = pose[.rightShoe]-pose[.leftShoe]
      let shoulders = pose[.rightShoulder]-pose[.leftShoulder]
      XCTAssertGreaterThan(hypot(shoes.x,shoes.z),simd_length(shoulders),stroke.rawValue)
      if stroke == .serve {
        let hips = pose[.rightHip]-pose[.leftHip]
        XCTAssertGreaterThan(shoes.z,0.20)
        XCTAssertGreaterThan(atan2(shoulders.z,shoulders.x),atan2(hips.z,hips.x)+0.30)
        XCTAssertGreaterThan(pose[.leftHand].y,pose[.head].y+0.10)
      }
    }
  }

  func testSmashTracksTheLobExtendsAndFollowsThrough() throws {
    var game = PracticeEngine(settings:.init(local:true))
    game.phase = .live
    game.launch(1,aim:Vec(x:3.8,y:21.6),kind:.lob)
    let target = try XCTUnwrap(BallContactWindow.overheadTarget(flight:try XCTUnwrap(game.flight),side:0))
    game.players[0].pos = target.point
    game.players[0].destination = target.point
    game.attacking[0] = true
    var motion = CourtPerformance(game:game)
    var contact: RecordedStrike?
    for _ in 0..<720 {
      game.step(PointReplay.tick,interactiveRally:true,random:{0.50})
      motion.update(game:game,dt:PointReplay.tick)
      if contact == nil && game.flight?.stroke == .overhead {
        contact = motion.replay.strikes.last(where:{ $0.hitter == 0 })
      }
      if let contact, motion.replay.duration > contact.time+0.36 { break }
    }
    let strike = try XCTUnwrap(contact)
    XCTAssertTrue(strike.jumpingSmash)
    XCTAssertTrue(motion.replay.winningShot(for:0).strikes.last?.jumpingSmash == true)
    let trophy = try XCTUnwrap(motion.replay.frame(at:strike.time-0.30)).near
    let impact = try XCTUnwrap(motion.replay.frame(at:strike.time)).near
    let finish = try XCTUnwrap(motion.replay.frame(at:strike.time+0.20)).near
    XCTAssertGreaterThan(trophy[.leftHand].y,trophy[.leftShoulder].y+0.25)
    XCTAssertGreaterThan(trophy[.rightShoulder].z,trophy[.leftShoulder].z+0.22)
    XCTAssertEqual(simd_distance(impact[.strings],strike.point),0,accuracy:0.001)
    XCTAssertGreaterThan(impact[.grip].y,impact[.head].y)
    XCTAssertGreaterThan(min(impact[.leftShoe].y,impact[.rightShoe].y),0.13)
    XCTAssertLessThan(finish[.grip].x,finish[.rightShoulder].x)
    XCTAssertLessThan(finish[.strings].y,finish[.head].y)
    XCTAssertNil(motion.replay.additionalSmash(for:0))

    game.launch(1,aim:Vec(x:5,y:21),kind:.line)
    motion.update(game:game,dt:PointReplay.tick)
    let highlight = try XCTUnwrap(motion.replay.additionalSmash(for:1))
    let smash = try XCTUnwrap(highlight.strikes.last)
    let airborne = try XCTUnwrap(highlight.frame(at:smash.time)).near
    XCTAssertGreaterThan(min(airborne[.leftShoe].y,airborne[.rightShoe].y),0.20)
    XCTAssertEqual(simd_distance(airborne[.strings],smash.point),0,accuracy:0.001)
    XCTAssertEqual(motion.replay.winningShot(for:1).strikes.last?.hitter,1)
  }

  func testServeDropsTheHeadOfTheRacketThenExtendsThroughTheToss() throws {
    let clip = try XCTUnwrap(StrokeStudioClip(.serve))
    func pose(_ relative: Double) throws -> AthletePose { try XCTUnwrap(clip.frame(clip.contactTime+relative)).near }
    let loaded = try pose(-0.30), dropped = try pose(-0.145), hit = try pose(0), finish = try pose(0.17)
    XCTAssertGreaterThan(loaded[.strings].y,loaded[.grip].y+0.24)
    XCTAssertLessThan(dropped[.strings].y,dropped[.grip].y-0.25)
    XCTAssertGreaterThan(hit[.strings].y,hit[.grip].y+0.35)
    let elbow = hit[.rightElbow]
    let angle = acos(simd_dot(simd_normalize(hit[.rightShoulder]-elbow),simd_normalize(hit[.grip]-elbow)))
    XCTAssertGreaterThan(angle,145*Float.pi/180)
    XCTAssertGreaterThan(hit[.leftShoe].y,0.13)
    XCTAssertLessThan(hit[.leftShoe].y,0.30)
    XCTAssertGreaterThan(finish[.rightShoe].y,finish[.leftShoe].y+0.10)
    func rearToeHeading(_ pose: AthletePose) -> Float {
      let hips = pose[.rightHip] - pose[.leftHip]
      return pose.soleHeading?.y ?? (0.27 * atan2(-hips.z, hips.x) + pose.shoeYaw.y)
    }
    XCTAssertLessThan(rearToeHeading(loaded), -1.1)
    XCTAssertLessThan(abs(rearToeHeading(finish)), 0.18)
    XCTAssertGreaterThan(hit[.rightHip].y - loaded[.rightHip].y, 0.23)
    XCTAssertGreaterThan(hit[.head].y - loaded[.head].y, 0.25)
    var lastHeading = rearToeHeading(loaded)
    for t in stride(from: -0.28, through: 0.15, by: 1.0/60) {
      let heading = rearToeHeading(try pose(t))
      XCTAssertGreaterThanOrEqual(heading, lastHeading - 0.005)
      XCTAssertLessThan(heading - lastHeading, 0.14)
      lastHeading = heading
    }
    for kind: CapturedStroke.Kind in [.serve,.smash,.forehand,.backhand,.volley] {
      let sample = try XCTUnwrap(CapturedStroke.sample(kind,at:-0.1))
      XCTAssertGreaterThan(simd_length(sample.elbow),0.04)
      XCTAssertTrue(sample.chestYaw.isFinite)
    }
  }

}

extension CourtPresentationTests {
  func testEightPlayableAvatarsKeepAllTournamentIdentities() throws {
    let women = AthleteModel.selectionOrder(women:true)
    let men = AthleteModel.selectionOrder(women:false)
    XCTAssertEqual(women,[.sara,.mara,.tessa,.bea])
    XCTAssertEqual(men,[.raul,.nico,.remy,.luca])
    let selectable = Set(women + men)
    let bots = Set(AthleteModel.allCases).subtracting(selectable)
    XCTAssertEqual(bots.count,15)
    // A 15-round draw exhausts each division's bag before repeating anyone.
    for player in selectable {
      let journey = SlamJourney(player:player,event:.australian,length:.medium)
      let rivals = Set(journey.rounds.map(\.opponent))
      XCTAssertTrue(bots.filter { $0.isWoman == player.isWoman }.isSubset(of:rivals))
      XCTAssertFalse(rivals.contains(player))
    }
    XCTAssertEqual(AthleteModel.playerSelection(nil),.raul)
    XCTAssertEqual(AthleteModel.playerSelection("unknown"),.raul)
    for model in AthleteModel.allCases {
      let local = AthleteModel.playerSelection(model.rawValue)
      XCTAssertEqual(model.isSelectable,selectable.contains(model))
      XCTAssertEqual(local,bots.contains(model) ? (model.isWoman ? .sara : .raul) : model)
      let data = try JSONEncoder().encode(model)
      XCTAssertEqual(try JSONDecoder().decode(AthleteModel.self,from:data),model)
    }
  }

  func testFrontWarmupKeepsTheRacketAttachedAndReturnsToReady() {
    for model in AthleteModel.allCases {
      let base = AthletePose.lockerBase(for:model)
      var previous = base
      var low: Float = 10, high: Float = -10, lift: Float = 0
      for frame in 0...420 {
        var pose = base
        pose.lockerWarmup(model:model,at:Double(frame)/60)
        XCTAssertEqual(pose.leftHanded,model.leftHanded)
        if frame == 0 {
          let side: Float = model.leftHanded ? -1 : 1
          XCTAssertGreaterThan(side*(pose[.strings].x-pose[.head].x),0.25)
        }
        let axis = pose[.strings]-pose[pose.racketHand]
        let edge = pose[.racketEdge]-pose[.strings]
        XCTAssertEqual(simd_length(axis),0.49,accuracy:0.0001)
        XCTAssertEqual(simd_length(edge),0.14,accuracy:0.0001)
        XCTAssertEqual(simd_dot(axis,edge),0,accuracy:0.0001)
        XCTAssertTrue(pose.racketOrientation(at:pose[pose.racketHand]).angle.isFinite)
        if frame > 0 {
          XCTAssertLessThan(simd_distance(previous[.strings],pose[.strings]),0.12,model.rawValue)
        }
        low = min(low,pose[.strings].x)
        high = max(high,pose[.strings].x)
        lift = max(lift,pose[.leftShoe].y)
        previous = pose
      }
      XCTAssertGreaterThan(high-low,1.0)
      XCTAssertGreaterThan(lift,0.09)
    }
  }
}

extension CourtPresentationTests {
  func testTourAgesAndBuildStayWithinAdultRosterLimits() throws {
    let tour = AthleteModel.allCases
    for roster in [tour.filter(\.isWoman),tour.filter { !$0.isWoman }] {
      XCTAssertEqual(roster.map(\.age).min(),18)
      XCTAssertGreaterThanOrEqual(roster.map(\.age).max() ?? 0,34)
    }
    XCTAssertEqual(tour.map(\.age).max(),36)
    for model in tour {
      XCTAssertTrue((0...1).contains(model.ageFraction))
      XCTAssertLessThan(abs(model.muscleProfile),0.04)
      let saved = try JSONEncoder().encode(model)
      XCTAssertEqual(try JSONDecoder().decode(AthleteModel.self,from:saved).age,model.age)
    }
    XCTAssertLessThan(AthleteModel.finn.muscleProfile,AthleteModel.ilan.muscleProfile)
  }

  func testWalkReachesChairAndStopsForTheUmpireWithSmoothNetClasp() {
    for models: [AthleteModel] in [[.sara,.raul],[.nico,.tessa],[.finn,.luca],[.bea,.sylvie]] {
      for leader in 0...1 {
        let scene = MatchHandshake(afterFinalPointAt:[Vec(x:1,y:22),Vec(x:7,y:1)],
          ball:.zero,venue:.harbor,startTime:0,firstSpeaker:leader,models:models)
        for side in 0...1 {
          func pose(_ t: Double) -> AthletePose {
            let f = scene.frame(at:t)
            return side == 0 ? f.near : f.far
          }
          for t in [scene.arrival-(side == leader ? 0.62 : 0.5), scene.arrival+1.62] {
            XCTAssertLessThan(simd_distance(pose(t-0.002)[.rightElbow],pose(t+0.002)[.rightElbow]),0.018)
          }
          let departure = scene.arrival+scene.greetingRange(.reply).upperBound+(side == leader ? 0 : 0.51)
          func center(_ t: Double) -> Float {
            let p = pose(t)
            return (p[.leftHip].x+p[.rightHip].x)*0.5
          }
          for t in stride(from:departure+0.6,through:departure+MatchHandshake.walkToChair-0.26,by:0.12) {
            XCTAssertGreaterThan(center(t+0.12)-center(t),0.025,"Stopped at \\(t) for \\(models[side])")
          }
          let stop = departure+MatchHandshake.walkToChair
          XCTAssertEqual(center(stop),10.26,accuracy:0.001)
          XCTAssertEqual(center(scene.duration),center(stop),accuracy:0.001)
        }
      }
    }
  }
}

extension CourtPresentationTests {
  func testPortraitAndWalkPilotCoverageAndFaceBoundaries() throws {
    let cast: [AthleteModel] = [.sara,.bea,.mara,.man,.nico,.raul,.tessa,.remy,.luca]
    XCTAssertEqual(AthleteModel.allCases.filter { TourPortrait($0) != nil }.count,cast.count)
    XCTAssertEqual(AthleteModel.allCases.filter { CeremonyStyle.profile($0) != nil }.count,cast.count)
    for model in cast {
      let portrait = try XCTUnwrap(TourPortrait(model))
      let style = try XCTUnwrap(CeremonyStyle.profile(model))
      XCTAssertTrue((1.05...1.45).contains(style.stride))
      let z: Float = model == .raul ? 0.109 : -0.14
      let brow = CourtPoint3D(0.041,model == .raul ? 1.734 : 1.692,z)
      XCTAssertGreaterThan(portrait.fitted(brow).y,brow.y)
      for point: CourtPoint3D in [[0,1.46,z],[0.09,1.65,z],[0.03,1.69,-z],[0,1.82,z]] {
        XCTAssertEqual(portrait.fitted(point),point)
      }
      for h in stride(from:1.52,through:1.79,by:0.003) {
        for x in stride(from:-0.08,through:0.08,by:0.004) {
          let p = CourtPoint3D(Float(x),Float(h),z)
          XCTAssertLessThan(simd_distance(p,portrait.fitted(p)),0.005)
        }
      }
    }
    let sara = try XCTUnwrap(TourPortrait(.sara))
    XCTAssertFalse(sara.includes("SaraLips"))
    XCTAssertEqual(sara.fitted([0.02,1.606,-0.14]),[0.02,1.606,-0.14])
  }

  func testRosterWalksKeepContactAndTurnWithoutCrossingEitherSide() {
    let cast: [AthleteModel] = [.sara,.bea,.mara,.man,.nico,.raul,.tessa,.remy,.luca]
    for side in 0...1 {
      var traces = Set<[CourtPoint3D]>()
      for model in cast {
        for leader in 0...1 {
          let scene = MatchHandshake(afterFinalPointAt:[Vec(x:3.4,y:24.6),Vec(x:1.6,y:-0.94)],
            ball:.zero,venue:.harbor,startTime:0,firstSpeaker:leader,models:[model,model])
          var trace = [CourtPoint3D]()
          var previous: AthletePose?
          var minGap: Float = 1, drift: Float = 0, maxStep: Float = 0
          for i in 0...Int(scene.duration*120) {
            let time = Double(i)/120, frame = scene.frame(at:time)
            let p = side == 0 ? frame.near : frame.far
            XCTAssertNotNil(p.eyeTarget)
            if leader == 0 && i%12 == 0 { trace.append(p[.leftShoe]) }
            minGap = min(minGap,simd_distance(p[.leftShoe],p[.rightShoe]))
            XCTAssertLessThanOrEqual(min(p[.leftShoe].y,p[.rightShoe].y),0.0601)
            if let previous {
              for foot in [BodyJoint.leftShoe,.rightShoe] {
                let d = simd_distance(previous[foot],p[foot])
                if max(previous[foot].y,p[foot].y) <= 0.060001 { drift = max(drift,d) }
                maxStep = max(d,maxStep)
              }
            }
            if (0.38...1.02).contains(time-scene.arrival) {
              XCTAssertLessThan(simd_distance(frame.near[.grip],frame.far[.grip]),0.0001)
            }
            previous = p
          }
          XCTAssertGreaterThan(minGap,0.12,model.rawValue)
          XCTAssertLessThan(drift,0.0002,model.rawValue)
          XCTAssertLessThan(maxStep,0.052,model.rawValue)
          if leader == 0 { traces.insert(trace) }
        }
      }
      XCTAssertEqual(traces.count,cast.count)
    }
  }
}
