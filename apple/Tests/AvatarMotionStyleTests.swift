import XCTest
import simd
@testable import TennisCore

final class AvatarMotionStyleTests: XCTestCase {
  func testLeftHandedTossFollowsFreePalmThroughReleaseOnBothEnds() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init(local:true))
      game.playerModels = [.nico,.mara]
      game.scoring = PracticeScore(format:.tiebreak,firstServer:side)
      game.start()
      let server = try XCTUnwrap(game.servePreparation).server
      let feet = game.players[server].pos
      for t: Float in [0,0.12,ServiceToss.release,0.62,1] {
        let ball = ServiceToss.ball(feet:feet,side:server,progress:t,explosive:false,leftHanded:true)
        let ordinary = ServiceToss.ball(feet:feet,side:server,progress:t,explosive:false)
        XCTAssertEqual(ball.x+ordinary.x,2*Float(feet.x),accuracy:0.0001)
        if t <= ServiceToss.release {
          XCTAssertLessThan(simd_distance(ball,ServiceToss.palm(feet:feet,side:server,progress:t,leftHanded:true)),0.0001)
        }
        if t == 1 {
          game.launch(server,aim:game.players[1-server].pos,kind:.line,serve:true)
          XCTAssertLessThan(simd_distance(ball,try XCTUnwrap(game.flight?.strikeOrigin)),0.0001)
        }
      }
      let copy = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
      XCTAssertEqual(copy.athleteModel(server),game.athleteModel(server))
      var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(game)) as? [String:Any])
      legacy.removeValue(forKey:"playerModels")
      let restored = try JSONDecoder().decode(PracticeEngine.self,from:JSONSerialization.data(withJSONObject:legacy))
      XCTAssertFalse(restored.athleteModel(server).leftHanded)
    }
  }

  func testLeftAndRightHandedContactsUseTheFittedPalmInSlowMotion() throws {
    for model in AthleteModel.allCases {
      var game=PracticeEngine(settings:.init(local:true,allCourtTraining:false))
      game.playerModels = [model,model]
      game.phase = .live
      for side in 0...1 {
        let z = side == 0 ? 22.5 : 1.27
        game.players[side].pos = Vec(x:4.1,y:z)
        game.players[side].destination = game.players[side].pos
      }
      game.launch(1,aim:Vec(x:3.55,y:21.5),kind:.cross)
      game.players[0].kind = .lob
      var performance=CourtPerformance(game:game)
      for _ in 0..<400 where performance.replay.strikes.isEmpty {
        game.step(PointReplay.tick,random:{0.8})
        performance.update(game:game,dt:PointReplay.tick)
      }
      let hit = try XCTUnwrap(performance.replay.strikes.first)
      XCTAssertEqual(hit.hitter,0)
      let pose = try XCTUnwrap(performance.replay.frame(at:hit.time)).near
      XCTAssertEqual(pose.racketHand,model.leftHanded ? .leftHand : .grip)
      XCTAssertLessThan(simd_distance(pose[.strings],hit.point),0.001)
      let palm = pose[pose.racketHand]+CourtPoint3D(0.02,-0.03,0.045)
      let face = pose.racketOrientation(at:palm)
      let ray = hit.point-palm
      XCTAssertEqual(simd_dot(ray,face.act([0,0,1])),0,accuracy:0.0001)
      let sample = try XCTUnwrap(performance.replay.frame(at:hit.time-0.5*PointReplay.tick)).near
      XCTAssertEqual(simd_distance(sample[.strings],sample[sample.racketHand]),0.49,accuracy:0.0002)
      XCTAssertEqual(performance.replay.playerModels,[model,model])
    }
  }

  func testLobRisesThroughContactAndHasShorterRushedFinish() {
    let hit = CourtPoint3D(-0.79,0.64,0.32)
    func sample(_ t: Float, rushed: Bool) -> CourtPoint3D {
      LobPath(time:t,wing:-1,strike:hit,ready:[0.16,1.29,0.43],rushed:rushed).strings
    }
    for rushed in [false,true] {
      XCTAssertLessThan(simd_distance(sample(0,rushed:rushed),hit),0.0001)
      let into = hit-sample(-0.004,rushed:rushed), out = sample(0.004,rushed:rushed)-hit
      XCTAssertGreaterThan(min(into.y,out.y),0.005)
      XCTAssertGreaterThan(simd_dot(simd_normalize(into),simd_normalize(out)),0.98)
    }
    XCTAssertGreaterThan(sample(0.19,rushed:false).y,sample(0.19,rushed:true).y+0.08)
  }
}
