import XCTest
import simd
@testable import TennisCore

final class DriveBalanceTests: XCTestCase {
  private func receive(_ side: Int, _ model: AthleteModel, _ width: Double) -> PracticeEngine {
    var settings = PracticeSettings(local:true,difficulty:.tough,surface:.hard,allCourtTraining:false)
    settings.rallyRatings = RallyRatings(near:8,far:8)
    var game = PracticeEngine(settings:settings)
    game.playerModels = [model,model]
    game.phase = .live
    let sign = side == 0 ? 1.0 : -1.0
    let baseline = side == 0 ? PracticeEngine.length : 0
    let centre = PracticeEngine.width/2
    game.players[side].pos = Vec(x:centre,y:baseline-3*sign)
    game.players[1-side].pos = Vec(x:centre,y:PracticeEngine.length-baseline)
    for i in 0...1 { game.players[i].destination = game.players[i].pos }
    let x = centre+width*sign*(model.leftHanded ? -1 : 1)
    game.launch(1-side,aim:Vec(x:x,y:baseline-sign),kind:.cross)
    game.flight?.setRallySpeed(mph:50,scale:settings.rallySpeedScale(for:1-side))
    return game
  }

  func testWideReturnsBrakeBeforeBounceTimedSwipesOnBothWings() throws {
    for model: AthleteModel in [.sara,.raul,.finn,.woman] {
      for side in 0...1 {
        for width in [-3.45,3.45] {
          for fps:Double in [30,60,120] {
            var game = receive(side,model,width)
            let shot = try XCTUnwrap(game.flight)
            let sign = side == 0 ? 1.0 : -1.0
            let serial = game.contactSerial
            let label = "\(model) \(side) \(width) \(fps)"
            for _ in 0..<Int(3*fps) where game.contactSerial == serial && game.phase == .live {
              if game.flight!.elapsed >= shot.time(at:0.8), game.players[side].swingStrength == nil {
                game.apply(.shotSwipe(Vec(x:24,y:-82)),side:side,shotEpoch:game.shotGestureEpoch(side))
              }
              let before = game.players[side].pos
              game.step(1/fps,interactiveRally:true,random:{0.99})
              XCTAssertLessThanOrEqual(before.distance(to:game.players[side].pos),MatchPace.run.upperBound/fps+0.00001)
            }
            let reply = try XCTUnwrap(game.flight)
            XCTAssertEqual(reply.hitter,side,label)
            let feet = game.players[side]
            XCTAssertLessThanOrEqual(feet.velocity.y*sign,0.0001,label)
            XCTAssertLessThan(abs(feet.velocity.x),0.12,label)
            XCTAssertGreaterThan((feet.pos.y-reply.launchPosition.y)*sign,0.10,label)
            XCTAssertGreaterThan(abs(feet.pos.x-reply.launchPosition.x),0.60,label)
            XCTAssertLessThanOrEqual(feet.pos.distance(to:reply.launchPosition),1.051,label)
          }
        }
      }
    }
  }

  func testEarlyChoiceBrakesOnTheSameReboundAndSurvivesSave() throws {
    for side in 0...1 {
      var game = receive(side,.sara,0.65)
      let original = try XCTUnwrap(game.flight)
      let dt = PointReplay.tick
      for _ in 0..<24 { game.step(dt,interactiveRally:true,random:{0.99}) }
      let reserved = try XCTUnwrap(game.flight?.driveSetup)
      game.selectShotSwipe(Vec(x:0,y:-80),side:side)
      let incoming = try XCTUnwrap(game.flight)
      let setup = try XCTUnwrap(incoming.driveSetup)
      let hit = incoming.courtPosition(at:setup.progress)
      XCTAssertLessThan(setup.progress,reserved.progress)
      XCTAssertEqual(game.contactGuide(side),setup.mark)
      XCTAssertEqual(game.players[side].aim?.x,hit.x)
      XCTAssertEqual(incoming.reboundPathEnd,original.reboundPathEnd)
      XCTAssertEqual(incoming.reboundDuration,original.reboundDuration)
      var copy = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
      for _ in 0..<260 where game.contactSerial == 1 {
        game.step(dt,interactiveRally:true,random:{0.99})
        copy.step(dt,interactiveRally:true,random:{0.99})
        if let lock = copy.committedRun(side) { XCTAssertEqual(lock,setup.mark) }
      }
      let outgoing = try XCTUnwrap(game.flight)
      XCTAssertEqual(outgoing.hitter,side)
      XCTAssertLessThan(outgoing.launchPosition.distance(to:hit),0.002)
      XCTAssertEqual(copy.flight?.launchPosition,outgoing.launchPosition)
      XCTAssertEqual(copy.players[side].pos,game.players[side].pos)
      XCTAssertEqual(copy.players[side].velocity,game.players[side].velocity)
      XCTAssertLessThan(game.players[side].velocity.y*(side == 0 ? 1 : -1),0)
    }
  }

  func testManualSteeringReleasesMarkAndCannotCreateAHit() throws {
    var game = receive(0,.raul,2.1)
    game.step(PointReplay.tick,interactiveRally:true,random:{0.99})
    let mark = try XCTUnwrap(game.flight?.driveSetup?.mark)
    let away = Vec(x:mark.x > 4 ? 0 : 8,y:PracticeEngine.length)
    game.move(0,to:away)
    XCTAssertNil(game.flight?.driveSetup)
    XCTAssertEqual(game.players[0].destination,away)
    game.choose(0,.line)
    for _ in 0..<250 where !game.isResolvingPoint {
      game.step(PointReplay.tick,interactiveRally:true,random:{0.99})
    }
    XCTAssertTrue(game.isResolvingPoint)
    XCTAssertEqual(game.contactSerial,1)
  }

  func testBothWingsLoadStepAndFinishAcrossShoulderInReplay() throws {
    for model in AthleteModel.allCases {
      for side in 0...1 {
        for width in [-2.1,0.65] {
          var game = receive(side,model,width)
          game.selectShotSwipe(Vec(x:0,y:-75),side:side)
          var motion = CourtPerformance(game:game)
          for _ in 0..<300 {
            game.step(PointReplay.tick,interactiveRally:true,random:{0.99})
            motion.update(game:game,dt:PointReplay.tick)
            if let hit = motion.replay.strikes.last, hit.hitter == side,
               motion.replay.duration >= hit.time+0.30 { break }
          }
          let label = "\(model), side \(side), width \(width)"
          let replay = motion.replay
          let hit = try XCTUnwrap(replay.strikes.last,label)
          XCTAssertEqual(hit.hitter,side,label)
          XCTAssertEqual(hit.rallyDriveStance,width > 0 ? .forehand : .backhand,label)
          let sign: Float = side == 0 ? 1 : -1
          let right = (width > 0) != model.leftHanded
          let wing = right ? sign : -sign
          let lead: BodyJoint = right ? .leftShoe : .rightShoe
          let rear: BodyJoint = right ? .rightShoe : .leftShoe
          func pose(_ seconds: Double) throws -> AthletePose {
            let frame = try XCTUnwrap(replay.frame(at:hit.time+seconds))
            return side == 0 ? frame.near : frame.far
          }
          func hips(_ p: AthletePose) -> CourtPoint3D { (p[.leftHip]+p[.rightHip])*0.5 }
          func shoulders(_ p: AthletePose) -> CourtPoint3D { (p[.leftShoulder]+p[.rightShoulder])*0.5 }
          let loaded = try pose(-0.165), strike = try pose(0), finish = try pose(0.275)
          XCTAssertGreaterThan((loaded[lead].z-strike[lead].z)*sign,0.20,label)
          XCTAssertLessThan(simd_distance(loaded[rear],strike[rear]),0.025,label)
          XCTAssertGreaterThan((strike[rear].x-strike[lead].x)*wing,0.44,label)
          XCTAssertGreaterThan((strike[rear].z-strike[lead].z)*sign,0.24,label)
          let shift = hips(try pose(0.10))-hips(try pose(-0.115))
          XCTAssertGreaterThan(-shift.z*sign,0.08,label)
          XCTAssertLessThan(abs(shift.x),0.15,label)
          for t in [-0.041,0.027,0.079,0.103] {
            let p = try pose(t)
            XCTAssertLessThan(simd_distance(p[lead],strike[lead]),0.025,label)
            XCTAssertGreaterThan((hips(p).z-shoulders(p).z)*sign,0,label)
          }
          XCTAssertLessThan(simd_distance(strike[.strings],hit.point),0.002,label)
          XCTAssertGreaterThan((hit.point.x-hips(strike).x)*wing,0.69,label)
          XCTAssertGreaterThan((hips(strike).z-hit.point.z)*sign,0.20,label)
          XCTAssertGreaterThan((strike[strike.racketHand].x-hips(strike).x)*wing,0.27,label)
          XCTAssertGreaterThan(finish[finish.racketHand].y,shoulders(finish).y,label)
          XCTAssertGreaterThan((shoulders(finish).x-finish[finish.racketHand].x)*wing,0,label)
        }
      }
    }
  }
}
