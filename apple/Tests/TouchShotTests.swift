import XCTest
import simd
@testable import TennisCore

final class TouchShotTests: XCTestCase {
  private func receiving() -> PracticeEngine {
    var engine = PracticeEngine(settings: .init())
    engine.phase = .live
    engine.launch(1, aim: Vec(x: 2, y: 22), kind: .cross)
    return engine
  }

  private func circle(clockwise: Bool = true, duration: Double = 0.5, armed: Bool = true) -> PracticeGestureAction? {
    var gesture = PracticeGesture(side: 0, allowsDrop: armed)
    var action: PracticeGestureAction?
    for i in 0...32 {
      let angle = Double(i) / 32 * 2 * .pi * (clockwise ? 1 : -1)
      let point = Vec(x: 100 + 30 * cos(angle), y: 200 + 30 * sin(angle))
      action = gesture.update(at: Vec(x: point.x / 30, y: point.y / 30 + 15),
        screenPoint: point, ended: i == 32, timestamp: Double(i) / 32 * duration)
      if i < 32 { XCTAssertNil(action) }
    }
    return action
  }

  func testQuickCircleBothDirectionsRequiresYellowAndCompletesBeforeContact() throws {
    XCTAssertEqual(circle(), .shot(.drop))
    XCTAssertEqual(circle(clockwise: false), .shot(.drop))
    XCTAssertNotEqual(circle(duration: 1.5), .shot(.drop))
    XCTAssertNotEqual(circle(armed: false), .shot(.drop))
    var engine = receiving()
    let epoch = engine.shotGestureEpoch(0)
    engine.selectTouchShot(.drop, side: 0, epoch: epoch)
    XCTAssertNotEqual(engine.players[0].kind, .drop)
    engine.apply(.guidedMove(.receive), side: 0)
    let destination = engine.players[0].destination
    XCTAssertTrue(engine.canDrawDrop(0))
    engine.apply(try XCTUnwrap(circle()), side: 0, shotEpoch: epoch)
    XCTAssertEqual(engine.players[0].kind, .drop)
    XCTAssertEqual(engine.players[0].destination, destination)
    XCTAssertFalse(engine.canDrawDrop(0))
    engine.players[0].pos = destination
    engine.ball = destination
    engine.returnBall(0, volley: false, random: { 0.99 })
    XCTAssertEqual(engine.flight?.kind, .drop)
    XCTAssertNil(engine.flight?.fault)
    XCTAssertEqual(engine.players[0].kind, .cross)
    engine.selectTouchShot(.slice, side: 0, epoch: epoch)
    XCTAssertEqual(engine.players[0].kind, .cross)
  }

  func testStraightIncompleteAndTinyCirclesAreNotDropShots() {
    XCTAssertFalse(QuickCircle.matches((0...20).map { Vec(x: Double($0) * 3, y: 0) }, duration: 0.4))
    for radius in [5.0, 30.0] {
      let points = (0...20).map { i in
        let angle = Double(i) / 20 * (radius == 5 ? 2 : 1) * Double.pi
        return Vec(x: radius * cos(angle), y: radius * sin(angle))
      }
      XCTAssertFalse(QuickCircle.matches(points, duration: 0.4))
    }
  }

  func testSliceStartsAtEitherActualNetPostAndEndsAtOppositeOwnBaseline() {
    for side in 0...1 {
      for left in [true, false] {
        let start = Vec(x: left ? -1.65 : 9.88, y: PracticeEngine.net)
        let end = Vec(x: left ? 8.23 : 0, y: side == 0 ? 23.77 : 0)
        var gesture = PracticeGesture(side: side, intent: .slice)
        XCTAssertNil(gesture.update(at: start))
        XCTAssertNil(gesture.update(at: Vec(x: 4, y: side == 0 ? 18 : 5)))
        XCTAssertEqual(gesture.update(at: end, ended: true), .shot(.slice))
        XCTAssertFalse(SlicePath.matches(from: Vec(x: 4, y: PracticeEngine.net), to: end, side: side))
        XCTAssertFalse(SlicePath.matches(from: start, to: Vec(x: start.x, y: end.y), side: side))
        XCTAssertFalse(SlicePath.matches(from: start, to: Vec(x: end.x, y: 23.77 - end.y), side: side))
      }
    }
  }

  func testSpecialShotGestureSizeControlsCarryAndGuideLength() throws {
    for kind in [ShotKind.drop, .slice] {
      var previous = 0.0
      for length in [16.0, 82, 148] {
        var game = receiving()
        game.apply(.guidedMove(.receive), side: 0)
        let epoch = game.shotGestureEpoch(0)
        let cue = try XCTUnwrap(ShotDirection(action: .shot(kind), side: 0, epoch: epoch,
          game: game, time: 0, gestureDistance: length))
        let packet = CupInput(.shot(kind), shotEpoch: epoch, movementEpoch: nil, shotDistance: length)
        try JSONDecoder().decode(CupInput.self, from: JSONEncoder().encode(packet)).apply(to: &game, side: 0)
        let target = try XCTUnwrap(game.players[0].aim)
        XCTAssertEqual(cue.startPoint(in: game).distance(to: cue.landing), 5 + 10 * (length - 16) / 132, accuracy: 0.001)
        game.players[0].pos = game.players[0].destination
        game.returnBall(0, volley: false, random: { 0.99 })
        let bounce = try XCTUnwrap(game.flight).landing
        XCTAssertEqual(bounce, target)
        XCTAssertEqual(bounce, cue.landing)
        let carry = PracticeEngine.net - bounce.y
        XCTAssertGreaterThan(carry, previous)
        if kind == .drop { XCTAssertLessThan(carry, 2.5) }
        previous = carry
      }
    }
  }

  func testDropIsShortWithLowSecondBounceAndSliceIsSlower() throws {
    for side in 0...1 {
      var engine = PracticeEngine(settings: .init(local: true))
      engine.phase = .live
      let position = engine.players[side].pos
      engine.launch(side, aim: PracticeEngine.preset(side, .drop, position), kind: .drop)
      var drop = try XCTUnwrap(engine.flight)
      XCTAssertEqual(abs(drop.landing.y - PracticeEngine.net), 1.6, accuracy: 0.00001)
      XCTAssertNil(BallContactWindow.overheadTarget(flight: drop, side: 1 - side))
      drop.elapsed = drop.time(at:0.9)
      XCTAssertEqual(drop.height, 0.28, accuracy: 0.00001)
      drop.elapsed = drop.time(at:1)
      XCTAssertEqual(drop.height, 0, accuracy: 0.00001)
      let aim = PracticeEngine.preset(side, .cross, position)
      engine.launch(side, aim: aim, kind: .cross)
      let drive = try XCTUnwrap(engine.flight)
      engine.launch(side, aim: aim, kind: .slice)
      XCTAssertGreaterThan(engine.flight!.duration, drive.duration)
      XCTAssertLessThan(engine.flight!.loft, drive.loft)
      XCTAssertEqual(engine.flight?.stroke, .slice)
    }
  }

  func testEveryOpponentChasesDropsWithRequestedRatioAndReturnsServiceBoxLob() throws {
    for difficulty in Difficulty.allCases {
      for style in BotStyle.allCases {
        var engine = PracticeEngine(settings: .init(difficulty: difficulty, style: style))
        let group = difficulty == .easy ? 3 : difficulty == .medium ? 4 : 5
        var reached = 0
        for _ in 0..<group * 2 {
          engine.phase = .live
          engine.pointResolution = nil
          engine.players[0].pos = Vec(x: 2, y: 22)
          engine.flight = nil
          engine.players[1].pos = Vec(x:2,y:6.5)
          engine.players[1].destination = engine.players[1].pos
          engine.players[1].velocity = .zero
          let start = engine.players[1].pos
          engine.launch(0, aim: PracticeEngine.preset(0, .drop, engine.players[0].pos), kind: .drop)
          let target = engine.flight!.contact
          for _ in 0..<1200 where engine.phase == .live && engine.flight?.hitter == 0 {
            engine.step(1 / 120, random: { 0.6 })
          }
          XCTAssertLessThan(engine.players[1].pos.distance(to: target), start.distance(to: target) - 0.5)
          if engine.flight?.hitter == 1 {
            reached += 1
            XCTAssertEqual(engine.flight?.kind, .lob)
            XCTAssertNil(engine.flight?.fault)
            XCTAssertGreaterThan(engine.flight!.landing.y, PracticeEngine.net)
            XCTAssertLessThan(engine.flight!.landing.y, PracticeEngine.length - ServeGeometry.serviceLine)
          } else {
            XCTAssertEqual(engine.phase, .point)
            XCTAssertEqual(engine.flight?.dropReachable, false, "Unexpected missed chase: \(difficulty)/\(style)")
          }
        }
        XCTAssertEqual(reached, (group - 1) * 2, "\(difficulty)/\(style)")
      }
    }
  }

  func testSlowSliceCanBeReturnedByEveryOpponent() {
    for difficulty in Difficulty.allCases {
      for style in BotStyle.allCases {
        var engine = PracticeEngine(settings: .init(difficulty: difficulty, style: style))
        engine.phase = .live
        engine.players[1].pos = Vec(x:4.5,y:1.0)
        engine.players[1].destination = engine.players[1].pos
        engine.launch(0, aim: Vec(x: 6.83, y: 1.8), kind: .slice)
        for _ in 0..<1200 where engine.phase == .live && engine.flight?.hitter == 0 {
          engine.step(1 / 120, random: { 0.6 })
        }
        XCTAssertEqual(engine.flight?.hitter, 1, "\(difficulty)/\(style)")
        XCTAssertNil(engine.flight?.fault)
      }
    }
  }

  func testTouchStrokeCarriesTheRacketThroughContactOnBothWings() {
    for slice in [false,true] {
      for compact in [false,true] {
        for wing: Float in [-1,1] {
          for height: Float in [0.45,1.0,1.52] {
            let strike = CourtPoint3D(0.63*wing,height,0.60)
            func sample(_ time: Float) -> TouchStrokePath {
              TouchStrokePath(time:time,slice:slice,wing:wing,strike:strike,
                             ready:[0.16,1.39,0.43],compact:compact)
            }
            let before = sample(-0.008), hit = sample(0), after = sample(0.008)
            XCTAssertLessThan(simd_distance(hit.strings,strike),0.0001)
            let incoming = hit.strings-before.strings, outgoing = after.strings-hit.strings
            XCTAssertGreaterThan(min(incoming.z,outgoing.z),0.009)
            XCTAssertGreaterThan(simd_dot(simd_normalize(incoming),simd_normalize(outgoing)),0.97)
            let extensionPose = sample(slice ? 0.155 : 0.085)
            XCTAssertGreaterThan(extensionPose.strings.z-hit.strings.z,compact ? 0.07 : 0.12)
            XCTAssertGreaterThan(simd_dot(hit.shaft,extensionPose.shaft),0.92)
            if slice {
              XCTAssertGreaterThan(before.strings.y,strike.y)
              XCTAssertLessThan(extensionPose.strings.y,strike.y-0.055)
            }
          }
        }
      }
    }
  }

  func testTappedVolleyAndSelectedSliceKeepContactInTheMatchReplay() throws {
    for slice in [false,true] {
      let (replay,hit) = try touchReplay(slice:slice)
      let pose = try XCTUnwrap(replay.frame(at:hit.time)).near
      XCTAssertLessThan(simd_distance(pose[.strings],hit.point),0.002)
      if slice {
        let chest = (pose[.rightShoulder]+pose[.leftShoulder])*0.5
        let across = simd_normalize(pose[.rightShoulder]-pose[.leftShoulder])
        let front = simd_normalize(simd_cross([0,1,0],across))
        XCTAssertGreaterThan(simd_dot(pose[.rightElbow]-chest,front),0.10)
        let axis = simd_normalize(pose[.strings]-pose[.grip])
        XCTAssertLessThan(simd_distance(pose[.leftHand],pose[.grip]+axis*0.095),0.035)
        XCTAssertGreaterThan(pose.supportGrip,0.65)
      }
      let axis = simd_normalize(pose[.strings]-pose[.grip])
      for dt in [-0.05, -0.025, 0.025, 0.05, 0.085] {
        let p = try XCTUnwrap(replay.frame(at:hit.time+dt)).near
        let shaft = simd_normalize(p[.strings]-p[.grip])
        XCTAssertGreaterThan(simd_dot(axis,shaft),0.96)
        // The near player hits toward decreasing Z. The strings advance
        // into the ball, and keep advancing after it leaves the racket.
        XCTAssertGreaterThan((hit.point.z-p[.strings].z)/Float(dt),0.65)
        if slice { XCTAssertLessThan((p[.strings].y-hit.point.y)/Float(dt),-0.20) }
        XCTAssertEqual(simd_distance(p[.strings],p[.grip]),0.49,accuracy:0.003)
      }
    }
  }

  func testSaraAndRaulKeepTheVolleyClearOfTheirFace() throws {
    for models: [AthleteModel] in [[.sara,.raul],[.raul,.sara]] {
      let (clip,hit) = try touchReplay(slice:false,models:models)
      XCTAssertGreaterThan(hit.point.y,1.5)
      for i in -50...24 {
        let p = try XCTUnwrap(clip.frame(at:hit.time+Double(i)*PointReplay.tick/2)).near
        let shaft = p[.strings]-p[.grip]
        let along = simd_dot(p[.head]-p[.grip],shaft)/simd_length_squared(shaft)
        let closest = p[.grip]+shaft*min(1,max(0,along))
        XCTAssertGreaterThan(simd_distance(closest,p[.head]),0.16)
        if i == 0 { XCTAssertLessThan(simd_distance(p[.strings],hit.point),0.001) }
      }
    }
  }

  private func touchReplay(slice: Bool, models: [AthleteModel]? = nil) throws -> (PointReplay,RecordedStrike) {
    var game = PracticeEngine(settings:.init(local:true,allCourtTraining:false))
    if let models { game.playerModels = models }
    game.phase = .live
    game.players[0].pos = Vec(x:4.115,y:slice ? 22.6 : 15.6)
    game.players[1].pos = Vec(x:4.115,y:1)
    for i in 0...1 { game.players[i].destination = game.players[i].pos }
    game.launch(1,aim:Vec(x:slice ? 3.535 : 4.795,
      y:slice ? 22.6-PracticeEngine.bounceSpacing+0.72 : 20.8),kind:.cross)
    if slice {
      game.selectTouchShot(.slice,side:0,epoch:game.shotGestureEpoch(0))
    } else {
      XCTAssertTrue(game.canTapNetShot(0))
      game.tapCourt(0,at:Vec(x:2,y:3))
    }
    var performance = CourtPerformance(game:game)
    var impact: RecordedStrike?
    for _ in 0..<600 {
      game.step(PointReplay.tick,random:{0.8})
      performance.update(game:game,dt:PointReplay.tick)
      if impact == nil, let strike = performance.replay.strikes.last(where:{$0.hitter == 0}) {
        XCTAssertEqual(game.flight?.stroke,slice ? .slice : .volley)
        impact = strike
      }
      if let impact, performance.replay.duration > impact.time+0.17 { break }
    }
    return (performance.replay,try XCTUnwrap(impact))
  }
}
