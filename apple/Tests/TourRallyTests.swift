import XCTest
import simd
@testable import TennisCore

final class TourRallyTests: XCTestCase {
  func testNoScriptedDiveOrChangedLandingAcrossSixRalliesAndRestore() throws {
    var game = PracticeEngine(settings:.init(difficulty:.medium,style:.allcourt,allCourtTraining:false))
    for _ in 1...6 {
      game.start()
      game.phase = .live
      game.serveLanding = nil
      game.players[0].pos = Vec(x:4.1,y:23.1)
      game.players[1].pos = Vec(x:4.1,y:0.7)
      for side in 0...1 { game.players[side].destination = game.players[side].pos }
      let aim = Vec(x:6.9,y:21.1)
      game.launch(1,aim:aim,kind:.cross)
      game = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
      XCTAssertNil(game.flight?.rallyDive)
      XCTAssertEqual(game.flight?.landing,aim)
      game.end(1,reason:"Point.",tip:"",random:{0.77})
    }
  }

  func testFullStretchContactWorksOnEitherSideAndEachSurface() throws {
    for surface in CourtSurface.allCases {
      for receiver in 0...1 {
        for hand: AthleteModel in [.bea,.nico] {
          var game = PracticeEngine(settings:.init(local:true,surface:surface,allCourtTraining:false))
          game.playerModels = [hand,hand]
          game.phase = .live
          func court(_ x:Double,_ z:Double) -> Vec {
            receiver == 0 ? Vec(x:x,y:z) : Vec(x:PracticeEngine.width-x,y:PracticeEngine.length-z)
          }
          game.players[receiver].pos = court(4.1,PracticeEngine.net+2.15)
          game.players[1-receiver].pos = court(3.4,0.65)
          for side in 0...1 { game.players[side].destination = game.players[side].pos }
          let aim = court(6.95,13.4)
          game.launch(1-receiver,aim:aim,kind:.cross)
          XCTAssertEqual(game.flight?.landing,aim,"Cup retains the human opponent's shot.")
          game = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
          let plan = try XCTUnwrap(game.flight?.rallyDive)
          XCTAssertTrue(BallContactWindow.atNet(plan.takeoff,side:receiver))
          XCTAssertTrue(BallContactWindow.atNet(plan.landing,side:receiver))
          let target = try XCTUnwrap(game.flight).worldBall(at:plan.progress)
          var perf = CourtPerformance(game:game)
          var reached = false, previous = game.players[receiver].pos
          let impact = game.time + (try XCTUnwrap(game.flight)).time(at:plan.progress)
          var previousHip: SIMD3<Float>?
          for tick in 0..<400 {
            game.step(PointReplay.tick,interactiveRally:true,random:{0.81})
            perf.update(game:game,dt:PointReplay.tick)
            XCTAssertLessThanOrEqual(previous.distance(to:game.players[receiver].pos),
                                     MatchPace.run.upperBound*PointReplay.tick+0.000001)
            previous = game.players[receiver].pos
            if tick.isMultiple(of:3), game.time >= impact-0.43, game.time < impact, let frame = perf.frame {
              let pose = receiver == 0 ? frame.near : frame.far
              let hip = (pose[.leftHip]+pose[.rightHip])*0.5
              if let previousHip {
                // Swapping a groundstroke stance for a dive mid-run used to
                // pitch the pelvis forward at over six metres per second.
                XCTAssertLessThan(simd_distance(hip,previousHip),Float(5*3*PointReplay.tick))
              }
              previousHip = hip
            }
            if !reached, game.flight?.hitter == receiver {
              XCTAssertEqual(game.flight?.contactQuality,.diving)
              XCTAssertLessThan(simd_distance(try XCTUnwrap(game.flight?.strikeOrigin),target),0.001)
              let frame = try XCTUnwrap(perf.frame)
              let pose = receiver == 0 ? frame.near : frame.far
              XCTAssertLessThan(simd_distance(pose[.strings],target),0.012)
              let effort = try XCTUnwrap(game.players[receiver].netEffort)
              XCTAssertGreaterThan(effort.recovery,1.1)
              reached = true
            }
            if reached && game.players[receiver].netEffort == nil { break }
          }
          XCTAssertTrue(reached)
          // After the slide, a human who has issued no reset stays at the
          // end of the slide; the original landing mark cannot pull them back.
          XCTAssertLessThan(game.players[receiver].pos.distance(to:game.players[receiver].destination),0.025)
        }
      }
    }
  }

  func testEightFootBoundaryOnBothEnds() throws {
    for side in 0...1 {
      let sign = side == 0 ? 1.0 : -1.0
      for depth in [2.4375,2.4384,2.439,4.0,7.0] {
        var game = PracticeEngine(settings:.init(local:true,allCourtTraining:false))
        game.phase = .live
        let atNet = depth <= 2.4384
        let feet = Vec(x:4,y:PracticeEngine.net+sign*depth)
        game.players[side].pos = feet
        game.players[side].destination = feet
        game.players[1-side].pos = Vec(x:4,y:PracticeEngine.net-sign*11)
        let short = Vec(x:4,y:PracticeEngine.net+sign*3.0)
        game.launch(1-side,aim:short,kind:.cross)
        XCTAssertEqual(game.flight?.takeAfterBounce,!atNet)
        XCTAssertEqual(BallContactWindow.atNet(feet,side:side),atNet)
        game.selectShotSwipe(Vec(x:0,y:-90),side:side)
        let bounces = game.bounceSerial
        for _ in 0..<360 where game.phase == .live && game.flight?.hitter != side {
          game.step(1/120,interactiveRally:true,random:{0.99})
          XCTAssertNotEqual(game.players[side].netEffort?.stroke,.dive)
        }
        XCTAssertEqual(game.flight?.hitter,side,"depth \(depth)")
        XCTAssertEqual(game.flight?.stroke,atNet ? .volley : .groundstroke)
        XCTAssertEqual(game.bounceSerial-bounces,atNet ? 0 : 1)
        if !atNet {
          let position = game.players[side].pos
          let strike = try XCTUnwrap(game.flight).launchPosition
          XCTAssertGreaterThan(abs(position.x-strike.x),0.45)
          XCTAssertGreaterThan((position.y-strike.y)*sign,0.2)
          XCTAssertLessThanOrEqual(position.distance(to:strike),BallContactWindow.driveReach)
          for _ in 0..<25 { game.step(1/120,interactiveRally:true,random:{0.99}) }
          XCTAssertGreaterThan((position.y-game.players[side].pos.y)*sign,0.1)
          XCTAssertTrue(game.followingApproach[side])
          XCTAssertTrue(BallContactWindow.atNet(game.players[side].destination,side:side))
        }
      }
    }
  }

  func testFloorClearanceRetainsTheSolvedBoneLengths() {
    let chain = LimbGeometry(upper:0.432,lower:0.418)
    for side:Float in [-1,1] {
      let hip = SIMD3<Float>(0.10*side,0.18,0.03)
      let ankle = SIMD3<Float>(0.35*side,0.095,0.22)
      let joint = chain.hinge(from:hip,to:ankle,guide:hip+[0,-0.3,0],fallback:[side,0,-1])
      let k = LimbGeometry.clearingCourt(joint,from:hip,to:ankle,clearance:0.105,outward:[side,0,0])
      XCTAssertEqual(k.y,0.105,accuracy:0.0001)
      XCTAssertEqual(simd_distance(hip,k),chain.upper,accuracy:0.0001)
      XCTAssertEqual(simd_distance(ankle,k),chain.lower,accuracy:0.0001)
    }
  }

  func testRallyOvationStartsAtNineReturnsAndSurvivesSave() throws {
    for returns in [0,8,9,18] {
      var game = PracticeEngine(settings:.init())
      game.phase = .live
      game.launch(1,aim:Vec(x:4,y:18),kind:.cross)
      game.flight?.rallyReturns = returns
      game.end(1,reason:"Winner.",tip:"",random:{0.77})
      let restored = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
      XCTAssertEqual(restored.pointResolution?.longRally == true,returns>8)
      if returns>8 {
        XCTAssertEqual(restored.pointResolution?.highlightOvation,true)
        XCTAssertNil(restored.arenaOvationTime)
      }
    }
  }

  func testPlayedEightAndNineExchangePointsGetDifferentCrowdReactions() {
    for exchanges in [8,9,14] {
      var game = PracticeEngine(settings:.init(local:true,difficulty:.easy,surface:.grass,allCourtTraining:false))
      game.phase = .live
      game.players[0].pos = Vec(x:4.1,y:23.2)
      game.players[1].pos = Vec(x:4.1,y:0.6)
      for side in 0...1 { game.players[side].destination = game.players[side].pos }
      game.launch(1,aim:Vec(x:4,y:22.7),kind:.line)
      var previousContact = -1, played = 0
      for _ in 0..<12000 {
        guard game.phase == .live else { break }
        if let flight = game.flight, previousContact != game.contactSerial {
          previousContact = game.contactSerial
          played = flight.rallyReturns ?? 0
          let receiver = 1-flight.hitter
          if played < exchanges {
            game.apply(.guidedMove(.receive),side:receiver)
            let x = previousContact.isMultiple(of:2) ? 4.2 : 3.9
            let aim = Vec(x:x,y:receiver == 0 ? 1.6 : PracticeEngine.length-1.6)
            game.selectShotSwipe(Vec(x:0,y:-108),side:receiver,displayedLanding:aim)
            game.apply(.guidedMove(.recover),side:flight.hitter)
          } else {
            // Leave the last return alone and let the second bounce end the point.
            game.apply(.move(Vec(x:-2,y:receiver == 0 ? 26 : -2)),side:receiver)
          }
        }
        game.step(1/120,interactiveRally:true,random:{0.81})
      }
      XCTAssertEqual(played,exchanges)
      XCTAssertEqual(game.phase,.point)
      XCTAssertEqual(game.pointResolution?.longRally == true,exchanges > 8)
      if exchanges > 8 {
        XCTAssertEqual(game.pointResolution?.highlightOvation,true)
        XCTAssertLessThan(game.pointResolution!.duration,0.2)
      }
    }
  }

  func testLongNetPointCarriesTheCrowdThroughTheAudioTail() {
    var game = PracticeEngine(settings:.init())
    game.phase = .point
    var resolution = PointResolution(impact:nil,celebration:.saluteCrowd)
    resolution.longRally = true
    game.pointResolution = resolution
    game.stepPointResolution(WinnerCelebration.netOvationDuration)
    XCTAssertTrue(game.isResolvingPoint)
    XCTAssertEqual(game.arenaOvationTime ?? -1,3,accuracy:0.0001)
    game.stepPointResolution(PointResolution.rallyApplauseDuration-WinnerCelebration.netOvationDuration)
    XCTAssertFalse(game.isResolvingPoint)
    XCTAssertNil(game.arenaOvationTime)
  }

  func testGroundedBendTravelsAroundTheReachableArc() {
    var bend = LimbBend()
    let root = SIMD3<Float>(0,0.18,0), end = SIMD3<Float>(0.32,0.18,0)
    let centre = (root+end)*0.5
    var last: SIMD3<Float>?
    // A knee aimed almost straight beneath the hip–ankle line crosses
    // the sign boundary. Its skin must stay above the court on every frame.
    for i in 0..<36 {
      let t=Float(i)/35
      let angle = Float.pi*(0.95+t*0.10)
      let target = centre+SIMD3<Float>(0,cos(angle),sin(angle))*0.35
      let knee = bend.follow(target,shoulder:root,wrist:end,time:Double(i)/120,
                             floor:0.105,outward:[0,0,1],speed:8)
      XCTAssertGreaterThanOrEqual(knee.y,0.10499)
      XCTAssertEqual(simd_distance(knee,root),simd_distance(target,root),accuracy:0.00001)
      if let last { XCTAssertLessThan(simd_distance(knee,last),0.033) }
      last = knee
    }
  }

  func testTourRosterHeightsAndLegacyCupPayload() throws {
    let women = AthleteModel.allCases.filter(\.isWoman)
    let men = AthleteModel.allCases.filter { !$0.isWoman }
    for (roster,count,height) in [(women,11,173.0),(men,12,188.0)] {
      XCTAssertEqual(roster.count,count)
      XCTAssertEqual(Set(roster.map(\.specialty)).count,10)
      XCTAssertEqual(Double(roster.reduce(0) { $0+$1.heightCM })/Double(roster.count),height,accuracy:0.5)
    }
    XCTAssertEqual(Set(AthleteModel.allCases.map(\.meshName)).count,23)
    var game = PracticeEngine(settings:.init())
    game.playerModels = [.zuri,.midnightBlue]
    let data = try JSONEncoder().encode(game)
    var fields = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
    XCTAssertEqual(fields["playerModels"] as? [String],["Woman","Ilan"])
    XCTAssertEqual(try JSONDecoder().decode(PracticeEngine.self,from:data).playerModels,[.zuri,.midnightBlue])
    fields.removeValue(forKey:"tourModels")
    let legacy = try JSONSerialization.data(withJSONObject:fields)
    XCTAssertEqual(try JSONDecoder().decode(PracticeEngine.self,from:legacy).playerModels,[.woman,.ilan])
  }
}
