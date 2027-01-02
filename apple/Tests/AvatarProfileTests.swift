import XCTest
import simd
@testable import TennisCore

final class AvatarProfileTests: XCTestCase {
  func testAllProfilesKeepTheirExistingCapabilitiesAndIDs() throws {
    for model in AthleteModel.allCases {
      let profile = model.avatar
      XCTAssertEqual(profile.model,model)
      XCTAssertEqual(profile.solver,model == .raul ? .ilan : model)
      XCTAssertEqual(profile.forward,model == .raul ? 1 : -1)
      XCTAssertEqual(profile.scale*180,Float(model.heightCM),accuracy:0.0001)
      XCTAssertEqual(model.usesFittedReplayPresentation,model.isWoman || model == .raul || model.usesTourPolish)
      XCTAssertEqual(model.usesMensCourtFit,!model.isWoman && model != .raul)
      XCTAssertEqual(model.usesRefinedCourtModel,model == .raul || model == .sara)
      XCTAssertEqual(model.needsDriveClearance,model.usesMensCourtFit || [.mara,.iconPlayer,.zuri,.lina,.tessa,.faye].contains(model))
      let look = AvatarWardrobe.tour(model)
      XCTAssertEqual(profile.shirt(look.shirt,personalFace:false),look.shirt)
      XCTAssertEqual(profile.wearsSkort(look.skort),model.isWoman && model != .tessa)
      let away = profile.opponentWardrobe(against:look.color)
      if model == .raul { XCTAssertEqual(away,look) }
      else { XCTAssertNotEqual(away.color,look.color); XCTAssertNil(away.outfit) }
      for finish in RacketFinish.allCases {
        XCTAssertEqual(profile.racket(finish).stringReach,model == .raul && finish == .classic ? 0.45 : 0.49)
        XCTAssertEqual(profile.racket(finish,handshake:true),.shared)
      }
    }
    XCTAssertEqual(AthleteModel.raul.avatar.shirt(.sleeveless,personalFace:true),.crew)
    XCTAssertTrue(AthleteModel.sara.avatar.wearsSkort(false))
    XCTAssertEqual(AthleteModel.sara.avatar.surface,.sara)
    XCTAssertEqual(AthleteModel.sara.avatar.skeleton,.tour)
    XCTAssertEqual(AthleteModel.sara.avatar.hair.gravity,0.08)
    XCTAssertEqual(AthleteModel.mara.avatar.hair.gravity,0.48)
    XCTAssertEqual(AthleteModel.sara.avatar.shadowFill(.espresso),0)
    XCTAssertEqual(AthleteModel.mara.avatar.shadowFill(.espresso),260)
  }

  func testNeutralMeshesCannotLeakBetweenPlayersOrFits() {
    var keys = Set<String>()
    for model in AthleteModel.allCases {
      for shirt in TennisKit.allCases {
        for wrap in [KitProp.plain,.band] {
          for personal in [false,true] {
            for speaking in [false,true] {
              let key = model.avatar.meshKey(shirt:shirt,headwear:wrap,personal:personal,portrait:!personal,speaking:speaking)
              XCTAssertTrue(keys.insert(key).inserted)
            }
          }
        }
      }
    }
  }

  func testNamedAnchorsAreOrderIndependentAndMeasuredOnlyOnce() throws {
    let names = AvatarSkeleton.Joint.allCases.reversed().map { "root/body/"+$0.rawValue }
    let points = names.map { _ in CourtPoint3D(1,2,3) }
    let rig = try XCTUnwrap(AvatarSkeleton(paths:names,points:points,scale:0.9,overrides:[.heelL:[0,0,1]]))
    XCTAssertEqual(rig.landmarks[try XCTUnwrap(rig.index[.heelL])],[0,0,1])
    XCTAssertEqual(rig.landmarks[try XCTUnwrap(rig.index[.heelR])],points[0]*0.9)
    XCTAssertNil(AvatarSkeleton(paths:Array(names.dropLast()),points:Array(points.dropLast()),scale:1))
    XCTAssertNil(AvatarSkeleton(paths:names+["root/head"],points:points+[.zero],scale:1))
    XCTAssertNil(AvatarSkeleton(paths:names,points:points,scale:1,overrides:[.head:[0,.nan,0]]))
  }

  func testRacketFitRespectsEitherHandAndPreservesTheStringTarget() {
    for left in [true,false] {
      var p = AthletePose()
      p.leftHanded = left
      p.contactWeight = 1
      p.supportGrip = 1
      p[.strings] = [0,0.49,0]
      p[.racketEdge] = [0.14,0.49,0]
      let fit = AvatarRacket.integrated.fitting(p)
      XCTAssertEqual(fit[.strings],p[.strings])
      XCTAssertEqual(fit[.leftHand],fit[.grip])
      XCTAssertEqual(simd_distance(fit[.strings],fit[fit.racketHand]),0.45,accuracy:0.00001)
      XCTAssertEqual(AvatarRacket.shared.fitting(p)[p.racketHand],p[p.racketHand])
      p.contactWeight = 0
      XCTAssertEqual(AvatarRacket.integrated.fitting(p)[p.racketHand],p[p.racketHand])
    }
  }

  #if DEBUG
  func testReviewSubjectsHaveBothCourtEndsWithoutEditingTheLocker() throws {
    let selected = AthleteModel.selected
    let saved = UserDefaults.standard.data(forKey:AvatarLockerState.key)
    for model in AthleteModel.selectionOrder(women:true)+AthleteModel.selectionOrder(women:false) {
      let pair = RaulBaseline.Pair(player:model)
      for stroke in RaulBaseline.strokes {
        let sample = try XCTUnwrap(RaulBaseline(stroke,pair:pair),"\(model) \(stroke)")
        XCTAssertEqual(sample.clip.recording.playerModels,pair.models)
        XCTAssertEqual(sample.clip.recording.avatarAppearance?.wardrobe,.tour(model))
        let pose = sample.frames[sample.contact].near
        XCTAssertEqual(pose.leftHanded,model.leftHanded)
        XCTAssertTrue(simd_length(pose[pose.racketHand]).isFinite)
      }
      let bot = try XCTUnwrap(RaulBaseline.opponentServe(pair:pair),model.rawValue)
      XCTAssertEqual(bot.recording.playerModels,pair.opponentModels)
      XCTAssertEqual(bot.recording.frames[bot.contact].far.leftHanded,model.leftHanded)
    }
    XCTAssertEqual(AthleteModel.selected,selected)
    XCTAssertEqual(UserDefaults.standard.data(forKey:AvatarLockerState.key),saved)
  }
  #endif
}

extension AvatarProfileTests {
  func testFittedLockerKeepsAnatomicalSidesThroughoutRacketRoll() {
    for model in AthleteModel.allCases where model.usesFittedStance {
      let base = AthletePose.lockerBase(for:model)
      let sign: Float = model.leftHanded ? -1 : 1
      for tick in 0...88 {
        var posed = base
        posed.poseForLocker(model:model,closeUp:true,time:Double(tick)*0.1)
        let midpoint = (posed[.leftHip]+posed[.rightHip])*0.5
        XCTAssertEqual(posed.leftHanded,model.leftHanded)
        XCTAssertLessThan(posed[.leftShoe].x,posed[.rightShoe].x)
        XCTAssertLessThan(posed[.leftKnee].x,posed[.rightKnee].x)
        XCTAssertGreaterThan(sign*(posed[posed.racketHand].x-midpoint.x),0.19,model.rawValue)
        XCTAssertLessThan(sign*(posed[model.leftHanded ? .grip : .leftHand].x-midpoint.x),-0.04)
        XCTAssertEqual(simd_distance(posed[.strings],posed[posed.racketHand]),0.49,accuracy:0.00001)
        XCTAssertLessThan(abs(posed[.rightShoulder].y-posed[.leftShoulder].y),0.007,model.rawValue)
        if tick == 50 {
          XCTAssertGreaterThan(sign*(posed.eyeTarget?.x ?? 0),0.1)
          XCTAssertLessThan(posed.eyeTarget?.y ?? 0,-0.2)
        }
      }
    }
  }

  func testCreatorAlwaysUsesSelectableSharedFaceMaps() {
    for female in [false,true] {
      for left in [false,true] {
        let model = AthleteModel.creatorBase(woman:female,leftHanded:left)
        XCTAssertTrue(model.isSelectable)
        XCTAssertTrue(model.usesFittedStance)
        XCTAssertEqual(model.avatar.surface,.tour)
        XCTAssertEqual(model.leftHanded,left)
        XCTAssertEqual(model.isWoman,female)
        XCTAssertEqual(AthleteModel.playerSelection(model.rawValue),model)
      }
    }
  }

  func testTournamentProfilesAndSavedCapabilities() throws {
    let cast = AthleteModel.allCases
    XCTAssertEqual(AvatarBotProfile.roster.count,cast.count)
    XCTAssertEqual(Set(AvatarBotProfile.roster.map(\.avatar)),Set(cast))
    var setup = PracticeSettings()
    setup.botST = 8.5
    for model in cast {
      let caps = setup.tournamentCapabilities(for:model)
      setup.botCapabilities = caps
      let saved = try JSONEncoder().encode(setup)
      XCTAssertEqual(try JSONDecoder().decode(PracticeSettings.self,from:saved).botCapabilities,caps)
      XCTAssertEqual(ProTourSeason.Entry(model).strength,AvatarBotProfile.roster.first { $0.avatar == model }?.target)
    }
    let raul = setup.tournamentCapabilities(for:.raul)
    let sara = setup.tournamentCapabilities(for:.sara)
    XCTAssertGreaterThan(raul.pace,sara.pace)
    XCTAssertGreaterThan(raul.risk,sara.risk)
    XCTAssertLessThan(sara.reaction,raul.reaction)
  }
}

extension AvatarProfileTests {
  func testSkinShaderPreservesVisorsAndOnlyBalancesStockTourFaces() {
    let sharedFaces: Set<AthleteModel> = [.mara,.tessa,.bea,.nico,.remy,.luca]
    for player in AthleteModel.allCases {
      for visor in [true,false] {
        for night in [true,false] {
          let profile = player.avatar
          let flags = profile.skinFlags(visor:visor,night:night,face:true)
          XCTAssertEqual(flags & 1 != 0,visor)
          XCTAssertEqual(flags & 2 != 0,player == .mara)
          XCTAssertEqual(flags & 4 != 0,sharedFaces.contains(player))
          let tour = player != .sara && player != .raul
          XCTAssertEqual(flags & 8 != 0,night && tour)
          XCTAssertEqual(flags & 16 != 0,tour)
          XCTAssertEqual(profile.skinFlags(visor:visor,night:night,face:false),visor ? 1 : 0)
        }
      }
    }
  }
}
