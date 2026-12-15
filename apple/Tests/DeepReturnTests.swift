import XCTest
import simd
@testable import TennisCore

final class DeepReturnTests: XCTestCase {
  func testDeepReturnsBrakeAcrossBothBaselinesAndSurfaces() throws {
    for surface in CourtSurface.allCases {
      for delay in [nil,0.0,0.10,0.15] as [Double?] {
        var missed = 0, outside = 0, balanced = 0
        for side in 0...1 {
          for depth in [1.0,1.5,2.0] {
            for x in [0.6,2,4.115,6.23,7.63] {
              for fps in [30.0,60,120] {
                var settings = PracticeSettings(local:true,difficulty:.tough,surface:surface,allCourtTraining:false)
                settings.rallyRatings = RallyRatings(near:8,far:8)
                var game = PracticeEngine(settings:settings)
                game.phase = .live
                let sign = side == 0 ? 1.0 : -1.0
                let baseline = side == 0 ? PracticeEngine.length : 0
                game.players[side].pos = Vec(x:4.115,y:baseline-sign*3.0)
                game.players[1-side].pos = Vec(x:4.115,y:PracticeEngine.length-baseline)
                for i in 0...1 { game.players[i].destination = game.players[i].pos }
                game.launch(1-side,aim:Vec(x:x,y:baseline-sign*depth),kind:.cross)
                game.flight?.setRallySpeed(mph:50,scale:settings.rallySpeedScale(for:1-side))
                let incoming = try XCTUnwrap(game.flight)
                let release = delay.map { incoming.time(at:0.8)+$0 } ?? 0
                var swung = false
                for _ in 0..<300 {
                  if game.flight!.elapsed+0.000001 >= release && !swung {
                    game.apply(.shotSwipe(Vec(x:24,y:-82)),side:side,shotEpoch:game.shotGestureEpoch(side))
                    swung = true
                  }
                  game.step(1/fps,interactiveRally:true,random:{0.99})
                  if game.contactSerial != 1 || game.isResolvingPoint || game.phase != .live { break }
                }
                if game.flight?.hitter != side {
                  missed += 1
                  XCTAssertEqual(delay,0.15)
                  XCTAssertGreaterThan(abs(x-4.115),3)
                }
                else {
                  let reply = try XCTUnwrap(game.flight)
                  XCTAssertLessThanOrEqual(reply.launchPosition.distance(to:game.players[side].pos),1.051)
                  if (game.players[side].pos.y-baseline)*sign > 0.1 { outside += 1 }
                  let velocity = game.players[side].velocity
                  if delay == nil {
                    // A prepared return has time to arrest the diagonal,
                    // leave swing room and move forward through contact.
                    XCTAssertLessThan(velocity.y*sign,-0.05)
                    XCTAssertLessThan(abs(velocity.x),0.12)
                    XCTAssertGreaterThan((game.players[side].pos.y-reply.launchPosition.y)*sign,0.20)
                    XCTAssertGreaterThan(abs(game.players[side].pos.x-reply.launchPosition.x),0.60)
                  }
                  if velocity.y*sign <= 0.10 && abs(velocity.x) <= 0.20 { balanced += 1 }
                }
              }
            }
          }
        }
        if delay != nil { XCTAssertGreaterThan(outside,60) }
        XCTAssertGreaterThanOrEqual(balanced,48)
        XCTAssertLessThanOrEqual(missed,16)
      }
    }
  }

  func testRiseIsPlayableAwayFromGuideButNotBeyondRacketReach() throws {
    var settings = PracticeSettings(local:true,surface:.hard)
    settings.rallyRatings = RallyRatings()
    var game = PracticeEngine(settings:settings)
    game.phase = .live
    game.players[1].pos = Vec(x:4,y:0)
    game.players[0].pos = Vec(x:4,y:PracticeEngine.length)
    game.launch(1,aim:Vec(x:4,y:PracticeEngine.length-1),kind:.line)
    let original = try XCTUnwrap(game.flight)
    game.step(1/120,interactiveRally:true,random:{0.99})
    let ball = try XCTUnwrap(game.flight)
    XCTAssertEqual(ball.reboundPathEnd,original.reboundPathEnd)
    XCTAssertEqual(ball.reboundDuration,original.reboundDuration)
    XCTAssertGreaterThan(ball.contact.y,PracticeEngine.length+1)
    let feet = Vec(x:4.5,y:PracticeEngine.length)
    XCTAssertGreaterThan(feet.distance(to:ball.contact),PracticeEngine.contactRadius)
    let window = try XCTUnwrap(BallContactWindow.groundstroke(flight:ball,player:feet))
    XCTAssertGreaterThan(window.entry,0.8)
    XCTAssertLessThan(window.exit,1)
    XCTAssertNil(BallContactWindow.groundstroke(flight:ball,player:Vec(x:5.2,y:feet.y)))
    XCTAssertNil(BallContactWindow.groundstroke(flight:ball,player:Vec(x:4,y:ball.landing.y-1)))
    for _ in 0..<250 where !game.isResolvingPoint { game.step(1/120,interactiveRally:true,random:{0.99}) }
    XCTAssertTrue(game.isResolvingPoint)
    XCTAssertEqual(game.contactSerial,1)
  }

  func testStepIntoDeepBallOnBothEnds() throws {
    for side in 0...1 {
      var settings = PracticeSettings(local:side == 0,difficulty:.tough,surface:.hard)
      settings.rallyRatings = RallyRatings()
      var game = PracticeEngine(settings:settings)
      game.phase = .live
      let sign = side == 0 ? 1.0 : -1.0
      let baseline = side == 0 ? PracticeEngine.length : 0
      game.players[side].pos = Vec(x:4.115,y:baseline-sign*3)
      game.players[1-side].pos = Vec(x:4.115,y:PracticeEngine.length-baseline)
      for i in 0...1 { game.players[i].destination = game.players[i].pos }
      game.launch(1-side,aim:Vec(x:4.7,y:baseline-sign),kind:.line)
      game.flight?.setRallySpeed(mph:50)
      var motion = CourtPerformance(game:game)
      if side == 0 { game.apply(.shotSwipe(Vec(x:24,y:-82)),side:side,shotEpoch:game.shotGestureEpoch(side)) }
      for _ in 0..<300 where game.contactSerial == 1 && !game.isResolvingPoint {
        game.step(PointReplay.tick,interactiveRally:true,random:{0.99})
        motion.update(game:game,dt:PointReplay.tick)
      }
      XCTAssertEqual(game.flight?.hitter,side)
      XCTAssertLessThan(game.players[side].velocity.y*sign,-0.05)
      XCTAssertLessThan(abs(game.players[side].velocity.x),0.05)
      let frame = try XCTUnwrap(motion.frame)
      let pose = side == 0 ? frame.near : frame.far
      XCTAssertLessThan(simd_distance(pose[.strings],frame.ball),0.002)
    }
  }
}
