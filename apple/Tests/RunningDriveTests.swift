import XCTest
import simd
@testable import TennisCore

final class RunningDriveTests: XCTestCase {
  struct Shot {
    let poses: [AthletePose]
    let hit: Int
    let strike: CourtPoint3D
    subscript(offset: Int) -> AthletePose { poses[hit+offset] }
  }

  // Exercise the interactive receiver and bounce lock, including the
  // last sprint step. A studio wide ball often stops well before impact.
  func chase(_ model: AthleteModel, backhand: Bool, side: Int = 0, start: Double = 2.15,
             width: Double = 2.6, surface: CourtSurface = .hard) throws -> Shot {
    func court(_ x: Double,_ z: Double) -> Vec {
      side == 0 ? Vec(x:x,y:z) : Vec(x:PracticeEngine.width-x,y:PracticeEngine.length-z)
    }
    let lane = backhand != model.leftHanded ? -1.0 : 1.0
    var game = PracticeEngine(settings:.init(local:true,surface:surface,allCourtTraining:false))
    game.playerModels = [model,model]
    game.phase = .live
    game.players[side].pos = court(4.115-lane*start,22.6)
    game.players[1-side].pos = court(4.115,1)
    for i in 0...1 { game.players[i].destination = game.players[i].pos }
    game.launch(1-side,aim:court(4.115+lane*width,21.5),kind:.cross)
    game.apply(.guidedMove(.receive),side:side)
    game.selectShotSwipe(Vec(x:0,y:-75),side:side)
    var performance = CourtPerformance(game:game), poses: [AthletePose] = []
    var impact: Int?
    for i in 0..<420 {
      if let impact, i == impact+18 { game.apply(.guidedMove(.recover),side:side) }
      game.step(PointReplay.tick,interactiveRally:true,random:{0.75})
      if performance.update(game:game,dt:PointReplay.tick), game.flight?.hitter == side {
        XCTAssertEqual(game.flight?.stroke,.groundstroke)
        impact = i
      }
      let frame = try XCTUnwrap(performance.frame)
      poses.append(side == 0 ? frame.near : frame.far)
      if let impact, i == impact+66 { break }
    }
    let hit = try XCTUnwrap(impact)
    let strike = try XCTUnwrap(performance.replay.strikes.last)
    let frame = try XCTUnwrap(performance.replay.frame(at:strike.time))
    XCTAssertLessThan(simd_distance((side == 0 ? frame.near : frame.far)[.strings],strike.point),0.001)
    return Shot(poses:poses,hit:hit,strike:strike.point)
  }

  func testRunningPlantOnBothWings() throws {
    for model in AthleteModel.allCases where !model.isWoman {
      for backhand in [false,true] {
        for (start,width) in [(2.15,2.6),(1.45,3.3)] {
          let shot = try chase(model,backhand:backhand,start:start,width:width)
          let label = "\(model) backhand \(backhand) start \(start)"
          let outside: BodyJoint = backhand != model.leftHanded ? .leftShoe : .rightShoe
          let hit = shot[0]
          XCTAssertLessThan(simd_distance(hit[.strings],shot.strike),0.001,label)
          let span = hit[.leftShoe]-hit[.rightShoe]
          XCTAssertTrue((0.48...0.85).contains(hypot(span.x,span.z)),label)
          for i in -4...6 {
            let p = shot[i]
            let drift = p[outside]-hit[outside]
            XCTAssertLessThan(hypot(drift.x,drift.z),0.02,label)
            XCTAssertLessThan(p[outside].y-0.06-0.14*sin(p.heelPitch),0.012,label)
          }
        }
      }
    }
  }
}

extension RunningDriveTests {
  func testCompactLoopLiftsThroughTheBallWithoutFoldingIntoTheLegs() throws {
    for model in [AthleteModel.man,.nico,.raul] {
      for backhand in [false,true] {
        for side in 0...1 {
          let shot = try chase(model,backhand:backhand,side:side)
          let label = "\(model) backhand \(backhand) end \(side)"
          let direction: Float = side == 0 ? 1 : -1
          let hit = shot[0]
          XCTAssertLessThan(simd_distance(hit[.strings],shot.strike),0.001,label)
          XCTAssertGreaterThan(shot[20][.strings].y-hit[.strings].y,0.40,label)
          XCTAssertGreaterThan((shot[-6][.strings].z-shot[6][.strings].z)*direction,0.10,label)
          for tick in -24...22 {
            let p = shot[tick]
            let hips = (p[.leftHip]+p[.rightHip])*0.5
            let shoulders = (p[.leftShoulder]+p[.rightShoulder])*0.5
            XCTAssertTrue((0.45...0.53).contains(simd_distance(hips,shoulders)),label)
            let hand = p[p.racketHand]
            XCTAssertGreaterThan(simd_distance(hips,hand),0.26,label)
            if backhand {
              XCTAssertGreaterThan(p.supportGrip,0.90,label)
              XCTAssertEqual(simd_distance(p[.grip],p[.leftHand]),0.095,accuracy:0.006,label)
            }
          }
        }
      }
    }
  }
}

extension RunningDriveTests {
  func testRecoveryKeepsSupportThroughTheFirstStep() throws {
    for model in AthleteModel.allCases where !model.isWoman {
      for backhand in [false,true] {
        let shot = try chase(model,backhand:backhand)
        let label = "\(model) backhand \(backhand)"
        let left = backhand != model.leftHanded
        let outside: BodyJoint = left ? .leftShoe : .rightShoe
        let inside: BodyJoint = left ? .rightShoe : .leftShoe
        let inward: Float = left ? 1 : -1
        var lift: Float = 0
        for tick in 18...38 {
          let p = shot[tick]
          lift = max(lift,p[inside].y-0.06-0.14*sin(p.heelPitch))
          let shift = p[outside]-shot[0][outside]
          XCTAssertLessThan(hypot(shift.x,shift.z),0.02,label)
          XCTAssertLessThan(p[outside].y-0.06-0.14*sin(p.heelPitch),0.012,label)
        }
        // On a diagonal retreat, crossing while the hips trail the feet
        // can pull the pelvis into a deep squat after a clean contact.
        for tick in 18...66 {
          let p = shot[tick]
          let belt = (p[.leftHip]+p[.rightHip])*0.5
          XCTAssertGreaterThan(belt.y,0.79,label)
        }
        XCTAssertGreaterThan(lift,0.04,label)
        XCTAssertGreaterThan((shot[40][inside].x-shot[18][inside].x)*inward,0.16,label)
      }
    }
  }
}
