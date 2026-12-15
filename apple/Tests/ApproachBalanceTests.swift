import XCTest
import simd
@testable import TennisCore

final class ApproachBalanceTests: XCTestCase {
  // A diagonal run through the service line. At the receive mark the ball
  // appears centred, but the moving player can reach it a stride earlier.
  private func chase(_ model: AthleteModel, side: Int, backhand: Bool,
                     surface: CourtSurface = .hard, dt: Double = PointReplay.tick,
                     width: Double = 1, start: Double = 1, depth: Double = 15.5) throws {
    func court(_ x: Double, _ z: Double) -> Vec {
      side == 0 ? Vec(x:x,y:z) : Vec(x:PracticeEngine.width-x,y:PracticeEngine.length-z)
    }
    let wing = backhand != model.leftHanded ? -1.0 : 1.0
    let label = "\(model) end \(side) backhand \(backhand) \(surface) \(dt) \(depth)"
    var game = PracticeEngine(settings:.init(local:true,surface:surface,allCourtTraining:false))
    game.playerModels = [model,model]
    game.phase = .live
    game.players[side].pos = court(4.115-wing*start,22.5)
    game.players[1-side].pos = court(4.115,1)
    for i in 0...1 { game.players[i].destination = game.players[i].pos }
    game.launch(1-side,aim:court(4.115+wing*width,depth),kind:.cross)
    game.apply(.guidedMove(.receive),side:side)
    game.selectShotSwipe(Vec(x:0,y:-75),side:side)
    var performance = CourtPerformance(game:game), poses: [AthletePose] = []
    var impact: Int?
    for i in 0..<Int(3/dt) {
      game.step(dt,interactiveRally:true,random:{0.75})
      if performance.update(game:game,dt:dt), game.flight?.hitter == side {
        XCTAssertEqual(game.flight?.stroke,.groundstroke,label)
        impact = i
      }
      let f = try XCTUnwrap(performance.frame)
      poses.append(side == 0 ? f.near : f.far)
      if let impact, Double(i-impact)*dt >= 0.22 { break }
    }
    let hit = try XCTUnwrap(impact,label)
    let p = poses[hit]
    let strike = try XCTUnwrap(performance.replay.strikes.last)
    XCTAssertLessThan(simd_distance(p[.strings],strike.point),0.001,label)
    if width == 1 && start == 1 && depth == 15.5 {
      XCTAssertEqual(p.supportGrip,backhand ? 1 : 0,accuracy:0.06,label)
      let replay = try XCTUnwrap(performance.replay.frame(at:strike.time))
      let frame = side == 0 ? replay.near : replay.far
      XCTAssertLessThan(simd_distance(frame[.strings],strike.point),0.001,label)
    }
    let lead = try XCTUnwrap(p.plantedFoot,label)
    let shoe: BodyJoint = lead == 0 ? .leftShoe : .rightShoe
    for i in -Int(0.034/dt)...Int(0.05/dt) {
      let next = poses[hit+i], prev = poses[hit+i-1]
      let drift = next[shoe]-p[shoe]
      XCTAssertLessThan(hypot(drift.x,drift.z),0.02,label)
      XCTAssertLessThan(next[shoe].y-0.06-0.14*sin(next.heelPitch),0.012,label)
      let span = next[.leftShoe]-next[.rightShoe]
      XCTAssertTrue((0.44...0.87).contains(hypot(span.x,span.z)),label)
      let hips = (next[.leftHip]+next[.rightHip])*0.5
      let chest = (next[.leftShoulder]+next[.rightShoulder])*0.5
      XCTAssertTrue((0.45...0.53).contains(simd_distance(chest,hips)),label)
      XCTAssertLessThan(hypot(chest.x-hips.x,chest.z-hips.z),0.21,label)
      XCTAssertGreaterThan(hips.y,0.74,label)
      XCTAssertLessThan(simd_distance(next[.head],prev[.head]),Float(dt)*9.5,label)
      XCTAssertLessThan(abs(next.supportGrip-prev.supportGrip),0.2,label)
      XCTAssertLessThan(simd_distance(next[next.racketHand],prev[prev.racketHand]),Float(dt)*18,label)
    }
  }

  func testRunningApproachOnBothWingsAndEndsForEveryAvatar() throws {
    for model in AthleteModel.allCases {
      for side in 0...1 {
        for backhand in [false,true] {
          try chase(model,side:side,backhand:backhand)
        }
      }
    }
  }

  func testFinnAndOppositeHandOnWiderApproaches() throws {
    for model in [AthleteModel.finn,.sara,.raul] {
      for backhand in [false,true] {
        try chase(model,side:0,backhand:backhand,width:2.5,start:0)
        try chase(model,side:1,backhand:backhand,surface:.grass,dt:1/60,width:1,start:2,depth:16.5)
        try chase(model,side:0,backhand:backhand,surface:.clay,dt:1/30,width:1,start:1,depth:16.5)
      }
    }
  }
}
