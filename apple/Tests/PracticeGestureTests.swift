import XCTest

@testable import TennisCore

final class PracticeGestureTests: XCTestCase {
  func testAutomaticRecoveryCanBeBoostedAndRedirectedAfterBounceOnEitherEnd() throws {
    for side in 0...1 {
      let sign = side == 0 ? 1.0 : -1.0
      func spot(_ x: Double, _ depth: Double) -> Vec {
        Vec(x:x,y:side == 0 ? depth : PracticeEngine.length-depth)
      }
      var game = PracticeEngine(settings:.init(local:true,allCourtTraining:false))
      game.phase = .live
      game.players[side].pos = spot(1,22.5)
      game.players[side].destination = spot(0,22) // Unfinished run to the incoming ball.
      game.players[1-side].pos = spot(7,1)
      game.players[1-side].destination = spot(7,1)
      game.launch(side,aim:spot(7,2),kind:.cross)
      let epoch = game.contactSerial
      let feet = game.players[side].pos
      for _ in 0..<24 { game.step(1/120,interactiveRally:true,random:{0.9}) }
      let guidedTarget = try XCTUnwrap(game.recoveryGuide(side))
      XCTAssertEqual(game.players[side].destination,guidedTarget)
      XCTAssertLessThan(game.players[side].pos.distance(to:guidedTarget),feet.distance(to:guidedTarget))
      XCTAssertEqual(game.players[side].runPace,0.5)

      func gesture(in game: PracticeEngine, _ from: Vec, _ to: Vec, drag: Bool) throws -> CupInput {
        var input = PracticeGesture(side:side,intent:.reset,movementEpoch:epoch,
          targetGuide:game.swipeMovementGuide(side),movementOrigin:game.players[side].pos)
        XCTAssertNil(input.update(at:from,screenPoint:.zero,timestamp:0))
        let screen = drag ? Vec(x:32,y:10*sign) : .zero
        XCTAssertNil(input.update(at:to,screenPoint:screen,timestamp:0.08))
        let action = try XCTUnwrap(input.update(at:to,screenPoint:screen,ended:true,timestamp:0.12))
        return try JSONDecoder().decode(CupInput.self,from:JSONEncoder().encode(
          CupInput(action,shotEpoch:nil,movementEpoch:epoch)))
      }
      let white = try XCTUnwrap(game.recoveryGuide(side))
      let nudge = Vec(x:feet.x+0.12*(white.x-feet.x),y:feet.y+0.12*(white.y-feet.y))
      let flick = try gesture(in:game,feet,nudge,drag:true)
      flick.apply(to:&game,side:side)
      XCTAssertEqual(game.players[side].destination,white)
      var ringTap = PracticeGesture(side: side, intent: .reset, movementEpoch: epoch, startedOnMovementRing: .recover)
      XCTAssertNil(ringTap.update(at: feet, screenPoint: .zero, timestamp: 0))
      let tapAction = try XCTUnwrap(ringTap.update(at: feet, screenPoint: .zero, ended: true, timestamp: 0.12))
      XCTAssertEqual(tapAction, .guidedMove(.recover))
      game.apply(tapAction, side: side, movementEpoch: epoch)
      XCTAssertEqual(game.players[side].destination,white)
      XCTAssertEqual(game.players[side].runPace,1.2)
      game.players[1-side].pos = spot(0,4)
      game.updateFootwork(1/120)
      XCTAssertEqual(game.players[side].destination,white)
      XCTAssertNotEqual(game.recoveryGuide(side),white)
      let away = spot(0,18)
      let swipe = try gesture(in:game,feet,away,drag:true)
      swipe.apply(to:&game,side:side)
      XCTAssertEqual(game.players[side].destination,away)
      let routes = game.players.map(\.destination)
      game.flight?.bounceDestinations = routes
      let next = spot(7.9,25)
      let tap = try gesture(in:game,next,next,drag:false)
      tap.apply(to:&game,side:side)
      XCTAssertEqual(game.committedRun(side),next)
      for _ in 0..<12 { game.updateFootwork(1/120) }
      XCTAssertGreaterThan(game.players[side].pos.x,feet.x)
      XCTAssertEqual(game.players[side].destination,next)
      game.launch(1-side,aim:away,kind:.line)
      game.receiveAtGuide(side)
      let incoming = game.players[side].destination
      tap.apply(to:&game,side:side)
      XCTAssertEqual(game.players[side].destination,incoming)
    }
  }

  func testGreenAutomaticallyRunsAtHalfSpeedAndAcceptsTapAndFlickOnEitherEnd() throws {
    for side in 0...1 {
      let sign = side == 0 ? 1.0 : -1.0
      let serviceDepth = PracticeEngine.net-ServeGeometry.serviceLine
      let feet = Vec(x:5.6,y:PracticeEngine.net+sign*(serviceDepth+1))
      var game = PracticeEngine(settings:.init(local:true))
      game.phase = .live
      game.players[side].pos = feet
      game.players[side].destination = feet
      game.launch(side,aim:Vec(x:4.1,y:PracticeEngine.net-sign*9),kind:.line)
      let guide = try XCTUnwrap(game.outgoingMovementGuide(side))
      XCTAssertEqual(guide.kind,.approach)
      let epoch = game.contactSerial
      for _ in 0..<20 { game.step(PointReplay.tick,interactiveRally:true,random:{0.8}) }
      XCTAssertTrue(game.followingApproach[side])
      let activeGuide = try XCTUnwrap(game.outgoingMovementGuide(side))
      XCTAssertEqual(activeGuide.kind,.approach)
      XCTAssertEqual(game.players[side].destination,activeGuide.to)
      XCTAssertLessThan(game.players[side].pos.distance(to:activeGuide.to),feet.distance(to:activeGuide.to))
      XCTAssertEqual(game.players[side].runPace,0.5)
      XCTAssertEqual(game.runningLimits(side,toward:guide.to,distance:3).speed,3.65*0.5,accuracy:0.001)

      let current = game.players[side].pos
      let direction = Vec(x:activeGuide.to.x-current.x,y:activeGuide.to.y-current.y)
      let end = Vec(x:current.x+0.25*direction.x,y:current.y+0.25*direction.y)
      var gesture = PracticeGesture(side:side,intent:.reset,movementEpoch:epoch,
        targetGuide:game.outgoingMovementGuide(side),movementOrigin:current,allowsApproach:true)
      XCTAssertNil(gesture.update(at:current,screenPoint:.zero,timestamp:1))
      let action = try XCTUnwrap(gesture.update(at:end,screenPoint:Vec(x:0,y:-30*sign),ended:true,timestamp:1.14))
      XCTAssertEqual(action,.guidedMove(.approach))
      game.apply(action,side:side,movementEpoch:epoch)
      XCTAssertEqual(game.players[side].runPace,1.2)
      XCTAssertEqual(game.runningLimits(side,toward:guide.to,distance:3).speed,3.65*1.2,accuracy:0.001)
      game.tapCourt(side,at:activeGuide.to)
      XCTAssertEqual(game.tactics[side].approaches,1)
      XCTAssertEqual(game.players[side].destination,activeGuide.to)

      game.flight?.bounceDestinations = game.players.map(\.destination)
      game.plantAssistedApproach(side)
      XCTAssertEqual(game.tactics[side].timedSplits,1)
      XCTAssertFalse(game.followingApproach[side])
      XCTAssertNil(game.outgoingMovementGuide(side))
      XCTAssertEqual(game.committedRun(side),current)
      game.startAssistedMovement(side)
      XCTAssertEqual(game.players[side].destination,current)
    }
  }

  func testLiveRightSideReturnCreatesForehandSpacingAndKeepsContact() throws {
    for (side,model) in [(0,AthleteModel.raul),(1,.raul),(0,.nico),(1,.nico)] {
      let hand = ((side == 0) != model.leftHanded) ? 1.0 : -1.0
      let end = side == 0 ? 1.0 : -1.0
      let x = 4.115+hand*2
      var game = PracticeEngine(settings:.init(local:true))
      game.playerModels = side == 0 ? [model,.sara] : [.sara,model]
      game.phase = .live
      game.players[side].pos = Vec(x:x+hand*0.47,y:PracticeEngine.net+end*11.4)
      game.players[side].destination = game.players[side].pos
      game.players[1-side].pos = Vec(x:x+hand*0.5,y:PracticeEngine.net-end*11.4)
      game.players[1-side].destination = game.players[1-side].pos
      game.launch(1-side,aim:Vec(x:x,y:PracticeEngine.net+end*9.6),kind:.line)
      let shot = try XCTUnwrap(game.flight)
      let guide = try XCTUnwrap(game.contactGuide(side))
      let stance = game.forehandFootworkTarget(side,incoming:shot,toward:guide)
      let contact = try XCTUnwrap(BallContactWindow.groundstroke(flight:shot,player:stance))
      XCTAssertGreaterThan((Double(shot.worldBall(at:contact.entry).x)-stance.x)*hand,0.16)
      var performance = CourtPerformance(game:game)
      game.step(PointReplay.tick,interactiveRally:true,random:{0.97})
      XCTAssertEqual(game.players[side].destination.x,stance.x,accuracy:0.05)
      for _ in 0..<480 where game.flight?.hitter != side && game.phase == .live {
        if let incoming = game.flight, let expected = incoming.expectedContactTime, expected-incoming.elapsed < 0.20,
           game.players[side].swingStrength == nil {
          game.selectShotSwipe(Vec(x:0,y:-50),side:side)
        }
        game.step(PointReplay.tick,interactiveRally:true,random:{0.97})
        performance.update(game:game,dt:PointReplay.tick)
      }
      let returnFlight = try XCTUnwrap(game.flight)
      XCTAssertEqual(returnFlight.hitter,side)
      XCTAssertEqual(returnFlight.stroke,.groundstroke)
      let frame = try XCTUnwrap(performance.frame)
      let pose = side == 0 ? frame.near : frame.far
      XCTAssertLessThan(pose.supportGrip,0.3,"Right-side drive should release the free hand")
    }
  }

  func testRallyFlickAndHeldDragWithSameDirectionHaveDifferentResults() throws {
    for side in 0...1 {
      let origin = Vec(x: 4, y: side == 0 ? 20 : 4)
      let direction = side == 0 ? -1.0 : 1.0
      let court = Vec(x: 0, y: direction * 2)
      let screen = Vec(x: 0, y: direction * 40)
      func touch(receiving: Bool) -> PracticeGesture {
        var g = PracticeGesture(side: side, intent: .rally, movementEpoch: 3,
          shotEpoch: receiving ? 3 : nil, movementOrigin: origin)
        XCTAssertNil(g.update(at: .zero, screenPoint: .zero, timestamp: 1))
        return g
      }
      var flick = touch(receiving: true)
      XCTAssertNil(flick.update(at: court, screenPoint: screen, timestamp: 1.08))
      XCTAssertEqual(flick.previewDelta?.y, -40)
      XCTAssertEqual(flick.update(at: court, screenPoint: screen, ended: true, timestamp: 1.09), .shotSwipe(Vec(x: 0, y: -40)))
      var outgoing = touch(receiving: false)
      XCTAssertNil(outgoing.update(at: court, screenPoint: screen, ended: true, timestamp: 1.09))
      for receiving in [true, false] {
        var drag = touch(receiving: receiving)
        XCTAssertNil(drag.update(at: court, screenPoint: screen, timestamp: 1.06))
        XCTAssertTrue(drag.needsHoldSample(at: 1.30))
        let target = Vec(x: 4, y: origin.y + direction * 1.4)
        XCTAssertEqual(drag.update(at: court, screenPoint: screen, timestamp: 1.30), .position(target))
        XCTAssertNil(drag.previewDelta)
        XCTAssertEqual(drag.runPace, 0.8 * (1 + (40 / 0.30 - 340) / 1050), accuracy: 0.001)
        let turn = drag.update(at: Vec(x: -1, y: court.y), screenPoint: Vec(x: -25, y: screen.y), timestamp: 1.45)
        XCTAssertEqual(turn, .position(Vec(x: 3.3, y: target.y)))
        XCTAssertNil(drag.update(at: Vec(x: -1, y: court.y), screenPoint: Vec(x: -25, y: screen.y), ended: true, timestamp: 1.48))
      }
      var fastOutgoing = touch(receiving: false)
      XCTAssertNil(fastOutgoing.update(at: court, screenPoint: Vec(x: 0, y: -140), ended: true, timestamp: 1.29))
      var bent = touch(receiving: true)
      XCTAssertNil(bent.update(at: court, screenPoint: Vec(x: 30, y: 0), timestamp: 1.04))
      XCTAssertEqual(bent.update(at: court, screenPoint: Vec(x: 30, y: -40), ended: true, timestamp: 1.11),
                     .position(Vec(x: origin.x, y: origin.y + direction*1.4)))
    }
  }

  func testShortApproachFlickAndFreshReturnSurviveAcrossContacts() throws {
    for side in 0...1 {
      let facing = side == 0 ? 1.0 : -1.0
      var game = PracticeEngine(settings: .init(local: true))
      let feet = Vec(x: 4, y: PracticeEngine.net + 6*facing)
      let swipeEnd = Vec(x: 4, y: feet.y - 0.24*facing)
      game.phase = .live
      game.players[side].pos = feet
      game.players[side].destination = feet
      game.launch(side, aim: Vec(x: 4, y: PracticeEngine.net-6*facing), kind: .cross)
      game.flight?.returnedShortBall = true
      XCTAssertTrue(game.offersSwipeApproach(side))
      let epoch = game.contactSerial
      var approach = PracticeGesture(side: side, intent: .reset, movementEpoch: epoch,
        movementOrigin: feet, allowsApproach: true)
      XCTAssertNil(approach.update(at: feet, screenPoint: .zero, timestamp: 1))
      let shortForward = Vec(x: 0, y: -7*facing)
      let follow = try XCTUnwrap(approach.update(at: swipeEnd, screenPoint: shortForward, ended: true, timestamp: 1.14))
      XCTAssertEqual(follow, .guidedMove(.approach))
      game.apply(follow, side: side, movementEpoch: epoch)
      XCTAssertTrue(game.followingApproach[side])

      var returnTouch = PracticeGesture(side: side, intent: .reset, movementEpoch: epoch, movementOrigin: feet)
      XCTAssertNil(returnTouch.update(at: feet, screenPoint: .zero, timestamp: 2))
      game.launch(1-side, aim: feet, kind: .line)
      game.receiveAtGuide(side)
      returnTouch.refreshReceivingIntent(in: game)
      let action = try XCTUnwrap(returnTouch.update(at: swipeEnd, screenPoint: shortForward,
        ended: true, timestamp: 2.14, playerPosition: feet))
      XCTAssertEqual(action, .shotSwipe(Vec(x: 0, y: -7)))
      let command = CupInput(action, shotEpoch: returnTouch.shotEpoch, movementEpoch: returnTouch.movementEpoch)
      command.apply(to: &game, side: side)
      XCTAssertEqual(game.players[side].swingStrength, 0)
      XCTAssertEqual(game.players[side].kind, .line)
      XCTAssertNotNil(game.flight?.swipeFinishedAt)
    }
  }

  func testSmallDirectionalSwipesHaveNoDeadAngles() throws {
    for degrees in stride(from: 0, to: 360, by: 5) {
      let angle = Double(degrees)*Double.pi/180
      let delta = Vec(x: 7*cos(angle), y: 7*sin(angle))
      XCTAssertNotNil(ShotSwipe.read(delta))
      for side in 0...1 {
        let facing = side == 0 ? 1.0 : -1.0
        var gesture = PracticeGesture(side: side, intent: .rally, shotEpoch: 2,
                                       movementOrigin: Vec(x: 4, y: 20))
        _ = gesture.update(at: .zero, screenPoint: .zero, timestamp: 1)
        XCTAssertEqual(gesture.update(at: delta, screenPoint: Vec(x: delta.x*facing, y: delta.y*facing),
                                      ended: true, timestamp: 1.13), .shotSwipe(delta))
      }
    }
  }

  func testRallyDragUsesExchangeAndContactWindowOnBothPlayers() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      game.players[side].pos = Vec(x: 4, y: side == 0 ? 22 : 2)
      game.players[1-side].pos = Vec(x: 4, y: side == 0 ? 2 : 22)
      game.launch(side, aim: game.players[1-side].pos, kind: .line)
      let to = Vec(x: 4, y: side == 0 ? 19 : 5)
      let epoch = game.contactSerial
      let command = CupInput(.position(to), shotEpoch: nil, movementEpoch: epoch, runPace: 0.7)
      let encoded = try JSONEncoder().encode(command)
      try JSONDecoder().decode(CupInput.self, from: encoded).apply(to: &game, side: side)
      XCTAssertEqual(game.players[side].destination,to)
      XCTAssertFalse(game.followingApproach[side])
      XCTAssertEqual(game.players[side].runPace,0.75)
      game.launch(1-side, aim: game.players[side].pos, kind: .line)
      let adjust = Vec(x: 3, y: game.players[side].pos.y)
      game.apply(.position(adjust), side: side, movementEpoch: epoch)
      XCTAssertNotEqual(game.players[side].destination, adjust)
      game.apply(.position(adjust), side: side, movementEpoch: game.contactSerial)
      XCTAssertEqual(game.players[side].destination,game.contactGuide(side))
      XCTAssertFalse(game.followingApproach[side])
      XCTAssertNil(game.players[side].swingStrength)
      let f = try XCTUnwrap(game.flight)
      let entry = game.contactWindow(side)?.entry ?? 1
      game.flight?.elapsed = f.time(at: entry) - 0.1
      game.apply(.position(to), side: side, movementEpoch: game.contactSerial)
      XCTAssertEqual(game.players[side].destination,game.contactGuide(side))
      game.apply(.shotSwipe(Vec(x: 0, y: -90)), side: side, shotEpoch: game.shotGestureEpoch(side))
      XCTAssertNotNil(game.players[side].swingStrength)
    }
  }

  func testEightPointSwipeStartsFullGuideRunBeforeReleaseAndOnlyOnce() throws {
    for side in 0...1 {
      for kind in [MovementGuideKind.receive, .recover] {
        var engine = PracticeEngine(settings: .init(local: true))
        engine.phase = .live
        engine.players[side].pos = Vec(x: 7, y: side == 0 ? 22 : 2)
        engine.players[side].destination = engine.players[side].pos
        engine.launch(kind == .receive ? 1 - side : side,
          aim: Vec(x: 2, y: kind == .receive ? (side == 0 ? 22 : 2) : (side == 0 ? 2 : 22)), kind: .cross)
        let guide = try XCTUnwrap(engine.swipeMovementGuide(side))
        let path = Vec(x: guide.to.x - guide.from.x, y: guide.to.y - guide.from.y)
        let delta = Vec(x: path.x / path.length * 0.18, y: path.y / path.length * 0.18)
        let origin = Vec(x: 3, y: 20)
        let end = Vec(x: origin.x + delta.x, y: origin.y + delta.y)
        var gesture = PracticeGesture(side: side, movementEpoch: engine.contactSerial, targetGuide: guide)
        XCTAssertNil(gesture.update(at: origin, screenPoint: .zero))
        XCTAssertNil(gesture.update(at: end, screenPoint: Vec(x: 3, y: 0)))
        let action = try XCTUnwrap(gesture.update(at: end, screenPoint: Vec(x: 8, y: 0)))
        XCTAssertEqual(action, .guidedMove(kind))
        engine.apply(action, side: side, movementEpoch: gesture.movementEpoch)
        XCTAssertEqual(engine.players[side].destination, PracticeEngine.own(side, guide.to))
        XCTAssertEqual(engine.tactics[side].splitSteps, 0)
        XCTAssertNil(gesture.update(at: end, screenPoint: Vec(x: 30, y: 0)))
        XCTAssertNil(gesture.update(at: end, screenPoint: Vec(x: 30, y: 0), ended: true))
      }
    }
  }

  func testSmallTapStaysATapAndOppositeMovementSwipeStillGoesToYellow() {
    let guide = MovementGuide(kind: .receive, from: .zero, to: Vec(x: 4, y: 0))
    var tap = PracticeGesture(side: 0, targetGuide: guide)
    _ = tap.update(at: .zero, screenPoint: .zero)
    XCTAssertNil(tap.update(at: Vec(x: 0.1, y: 0), screenPoint: Vec(x: 3, y: 0)))
    XCTAssertEqual(tap.update(at: .zero, screenPoint: .zero, ended: true), .courtTap(.zero))
    var wrong = PracticeGesture(side: 0, targetGuide: guide)
    _ = wrong.update(at: .zero, screenPoint: .zero)
    XCTAssertEqual(wrong.update(at: Vec(x: -0.2, y: 0), screenPoint: Vec(x: -12, y: 0)),.guidedMove(.receive))
  }

  func testSlowDragNearYellowStaysLockedThroughFingerLift() {
    let feet = Vec(x: 2, y: 21)
    let guide = MovementGuide(kind: .receive, from: feet, to: Vec(x: 4, y: 21))
    var drag = PracticeGesture(side: 0, intent: .rally, targetGuide: guide, movementOrigin: feet)
    _ = drag.update(at: feet, screenPoint: .zero, timestamp: 0)
    XCTAssertEqual(drag.update(at: Vec(x: 3.4, y: 21), screenPoint: Vec(x: 18, y: 0),
                               timestamp: 0.2), .guidedMove(.receive))
    XCTAssertNil(drag.update(at: feet, screenPoint: .zero, ended: true, timestamp: 0.28))
  }

  func testTappingYellowReceivesAndTappingWhiteResets() {
    for side in 0...1 {
      var engine = PracticeEngine(settings: .init(local: true))
      engine.phase = .live
      engine.launch(1 - side, aim: Vec(x: 1, y: side == 0 ? 22 : 2), kind: .cross)
      let yellow = engine.contactGuide(side)!
      engine.tapCourt(side, at: yellow)
      XCTAssertEqual(engine.players[side].destination, yellow)
      engine.launch(side, aim: Vec(x: 2, y: side == 0 ? 2 : 22), kind: .cross)
      let white = engine.recoveryGuide(side)!
      engine.tapCourt(side, at:white)
      XCTAssertEqual(engine.players[side].destination,white)
    }
  }

  func testStartingRunOnPlayerLeavesFreshSwipeAvailableForShot() throws {
    var engine = PracticeEngine(settings: .init())
    engine.startRally()
    let guide = try XCTUnwrap(engine.swipeMovementGuide(0, onPlayer: true))
    engine.apply(.guidedMove(guide.kind), side: 0, movementEpoch: engine.contactSerial)
    XCTAssertNil(engine.swipeMovementGuide(0, onPlayer: true))
    XCTAssertTrue(engine.canDrawDrop(0))
    let destination = engine.players[0].destination
    engine.apply(.shotSwipe(Vec(x: 0, y: -40)), side: 0, shotEpoch: engine.shotGestureEpoch(0))
    XCTAssertEqual(engine.players[0].kind, .line)
    XCTAssertEqual(engine.players[0].destination, destination)
    engine.launch(0, aim: Vec(x: 2, y: 2), kind: .line)
    let afterContact = engine.players[0].destination
    engine.apply(.guidedMove(.receive), side: 0, movementEpoch: 0)
    XCTAssertEqual(engine.players[0].destination, afterContact)
  }

  func testVolleyAndOverheadLessonsUseTapWithoutMovingPlayer() throws {
    for lesson in [DemoLesson.approachVolley, .overhead] {
      var engine = PracticeEngine(settings: .init())
      engine.beginShotDemo(lesson, attempt: 0, demonstration: false)
      var tapped = false
      for _ in 0..<2400 where engine.demo?.result == nil {
        if engine.canTapNetShot(0) && !tapped {
          let destination = engine.players[0].destination
          let splits = engine.tactics[0].splitSteps
          engine.tapCourt(0, at: engine.players[0].pos)
          XCTAssertEqual(engine.players[0].destination, destination)
          XCTAssertEqual(engine.tactics[0].splitSteps, splits)
          XCTAssertEqual(engine.demo?.chosenShot, .line)
          engine.demo?.scriptShot = true
          tapped = true
        }
        engine.performDemoScript()
        engine.step(1 / 120)
      }
      XCTAssertTrue(tapped, lesson.rawValue)
      XCTAssertTrue(try XCTUnwrap(engine.demo?.result).success, lesson.rawValue)
    }
  }

  func testContinuousRunFollowsUpThenLeftBeforeLiftOnEitherEnd() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      let facing = side == 0 ? 1.0 : -1.0
      let origin = Vec(x: 4, y: side == 0 ? 22 : 2)
      game.players[side].pos = origin
      let epoch = game.contactSerial
      var drag = PracticeGesture(side: side, movementEpoch: epoch, movementOrigin: origin)
      _ = drag.update(at: .zero, timestamp: 0)
      let up = Vec(x: 0, y: -facing)
      let left = Vec(x: -facing, y: -facing)
      let first = try XCTUnwrap(drag.update(at: up, timestamp: 0.10))
      CupInput(first, shotEpoch: nil, movementEpoch: epoch).apply(to: &game, side: side)
      XCTAssertEqual(game.players[side].destination, Vec(x: origin.x, y: origin.y - 0.70 * facing))
      let turn = try XCTUnwrap(drag.update(at: left, timestamp: 0.18))
      CupInput(turn, shotEpoch: nil, movementEpoch: epoch).apply(to: &game, side: side)
      XCTAssertEqual(game.players[side].destination, Vec(x: origin.x - 0.70 * facing, y: origin.y - 0.70 * facing))
      XCTAssertNil(drag.update(at: left, ended: true, timestamp: 0.19))
    }
  }

  func testHeldGuidedRunIgnoresFingerReversal() {
    let origin = Vec(x: 4, y: 22)
    let guide = MovementGuide(kind: .receive, from: origin, to: Vec(x: 4, y: 18))
    var drag = PracticeGesture(side: 0, targetGuide: guide, movementOrigin: origin)
    _ = drag.update(at: .zero)
    XCTAssertEqual(drag.update(at: Vec(x: 0, y: -0.4)), .guidedMove(.receive))
    XCTAssertNil(drag.update(at: Vec(x: 0, y: -0.8)))
    XCTAssertNil(drag.update(at: Vec(x: -1, y: -0.8), playerPosition: Vec(x: 4, y: 19)))
  }

  func testShotDirectionTracksSelectedAimAndFadesOnOpponentContactOrTimeout() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      game.launch(1-side, aim: Vec(x: 2, y: side == 0 ? 22 : 2), kind: .cross)
      let epoch = game.shotGestureEpoch(side)
      let swipe = Vec(x: 42, y: -40)
      var cue = try XCTUnwrap(ShotDirection(action: .shotSwipe(swipe), side: side, epoch: epoch, game: game, time: 5))
      XCTAssertNil(ShotDirection(action: .courtTap(.zero), side: side, epoch: epoch, game: game, time: 5))
      XCTAssertNil(ShotDirection(action: .shotSwipe(swipe), side: side, epoch: nil, game: game, time: 5))
      game.selectShotSwipe(swipe, side: side)
      let aim = try XCTUnwrap(game.players[side].aim)
      XCTAssertEqual(cue.landing, aim)
      var timeout = cue
      XCTAssertEqual(timeout.opacity(at: 5.86, serial: game.contactSerial, hitter: 1-side), 0.5, accuracy: 0.001)
      XCTAssertEqual(timeout.opacity(at: 6, serial: game.contactSerial, hitter: 1-side), 0)
      XCTAssertEqual(cue.opacity(at: 5, serial: game.contactSerial, hitter: 1-side), 1)
      XCTAssertEqual(cue.opacity(at: 5.1, serial: game.contactSerial + 1, hitter: side), 1)
      _ = cue.opacity(at: 5.2, serial: game.contactSerial + 2, hitter: 1-side)
      XCTAssertEqual(cue.opacity(at: 5.25, serial: game.contactSerial + 2, hitter: 1-side), 0.5, accuracy: 0.001)
      XCTAssertEqual(cue.opacity(at: 5.31, serial: game.contactSerial + 2, hitter: 1-side), 0)
    }
  }

  func testShortMediumAndLongSwipesScaleTheLineAndActualBounceOnBothEnds() throws {
    for side in 0...1 {
      let incomingY = side == 0 ? 22.0 : 2.0
      var previousDepth = 0.0
      for (distance, metres, width) in [(16.0, 5.0, 3.0), (82.0, 10.0, 16.5), (148.0, 15.0, 30.0), (240.0, 15.0, 30.0)] {
        var game = PracticeEngine(settings: .init(local: true))
        game.phase = .live
        let player = Vec(x: 4.1, y: incomingY)
        game.players[side].pos = player
        game.players[side].destination = player
        game.launch(1-side, aim: player, kind: .cross)
        game.flight!.contact = player
        let delta = Vec(x: 0, y: -distance)
        let action = PracticeGestureAction.shotSwipe(delta)
        let epoch = game.shotGestureEpoch(side)
        let line = try XCTUnwrap(ShotDirection(action: action, side: side, epoch: epoch, game: game, time: 0))
        XCTAssertEqual(line.startPoint(in: game).distance(to: line.landing), metres, accuracy: 0.0001)
        XCTAssertEqual(line.lineWidth, width, accuracy: 0.0001)
        let lob = try XCTUnwrap(ShotDirection(action: .shotSwipe(Vec(x: 0, y: distance)), side: side,
          epoch: epoch, game: game, time: 0))
        XCTAssertFalse(lob.isForwardSwipe)
        XCTAssertEqual(lob.lineWidth, 3)
        var packet = CupInput(action, shotEpoch: epoch, movementEpoch: nil)
        packet.displayedLanding = line.landing
        game.players[side].pos.x += 0.4
        try JSONDecoder().decode(CupInput.self, from: JSONEncoder().encode(packet)).apply(to: &game, side: side)
        game.flight!.elapsed = game.flight!.time(at: 0.92)
        game.returnBall(side, volley: false, random: { 0 })
        let flight = try XCTUnwrap(game.flight)
        XCTAssertEqual(flight.hitter, side)
        XCTAssertNil(flight.fault)
        XCTAssertEqual(flight.courtPosition(at: 0.8), line.landing)
        let total = flight.launchPosition.distance(to: flight.landing)
        let tipProgress = 0.8 * max(0, 1 - metres / total)
        XCTAssertLessThan(flight.courtPosition(at: tipProgress).distance(to: line.startPoint(in: game)), 0.0001)
        let depth = abs(flight.landing.y - PracticeEngine.net)
        if distance <= 148 { XCTAssertGreaterThan(depth, previousDepth) }
        else { XCTAssertEqual(depth, previousDepth, accuracy: 0.0001) }
        previousDepth = depth
      }
    }
  }

  func testCrosscourtRibbonStaysOnTheBounceLineThroughTheOpponentReturn() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      let player = game.players[side].pos
      game.launch(1-side, aim: player, kind: .cross)
      game.flight!.elapsed = game.flight!.time(at: 0.9)
      game.flight!.contact = player
      let delta = Vec(x: 65, y: -78)
      var guide = try XCTUnwrap(ShotDirection(action: .shotSwipe(delta), side: side,
        epoch: game.shotGestureEpoch(side), game: game, time: 0))
      game.selectShotSwipe(delta, side: side)
      game.returnBall(side, volley: false, random: { 0 })
      let flight = try XCTUnwrap(game.flight)
      XCTAssertEqual(flight.courtPosition(at: 0.8), guide.landing)
      _ = guide.opacity(at: 0.2, serial: game.contactSerial, hitter: side, launchPosition: flight.launchPosition)
      let tail = guide.startPoint(in: game)
      let progress = 0.8 * (1 - guide.length / flight.launchPosition.distance(to: flight.landing))
      XCTAssertLessThan(tail.distance(to: flight.courtPosition(at: progress)), 0.0001)
      game.launch(1-side, aim: player, kind: .line)
      _ = guide.opacity(at: 0.4, serial: game.contactSerial, hitter: 1-side)
      XCTAssertEqual(guide.startPoint(in: game), tail)
    }
  }

  func testUnanchoredCourtSwipesResolveOnReleaseAtAnySpeed() {
    for side in 0...1 {
      for delta in [Vec(x: 0, y: -3), Vec(x: 3, y: 0), Vec(x: -2, y: 2)] {
        var gesture = PracticeGesture(side: side)
        let from = Vec(x: 4, y: side == 0 ? 22 : 2)
        let to = Vec(x: from.x + delta.x, y: from.y + delta.y)
        XCTAssertNil(gesture.update(at: from, timestamp: 1))
        XCTAssertNil(gesture.update(at: to, timestamp: 1.1))
        XCTAssertEqual(gesture.update(at: to, ended: true, timestamp: 1.2), .run(delta))
      }
    }
  }

  func testTapToleranceAndCancelledSwipeDoNotBecomeShots() {
    var gesture = PracticeGesture(side: 0)
    _ = gesture.update(at: Vec(x: 4, y: 22))
    XCTAssertEqual(gesture.update(at: Vec(x: 4.1, y: 22.1), ended: true),
      .courtTap(Vec(x: 4.1, y: 22.1)))
    gesture = PracticeGesture(side: 0)
    _ = gesture.update(at: Vec(x: 4, y: 22))
    _ = gesture.update(at: Vec(x: 4, y: 18))
    XCTAssertNil(gesture.update(at: Vec(x: 4, y: 22), ended: true))
  }

  func testPlayerSwipeRecognizesAllFourShotsAndBothLateralDirections() {
    XCTAssertEqual(ShotSwipe.read(Vec(x: 2, y: -40)), ShotSwipe(kind: .line, lateral: 0))
    XCTAssertEqual(ShotSwipe.read(Vec(x: 0, y: 40)), ShotSwipe(kind: .lob, lateral: 0))
    for direction in [-1.0, 1.0] {
      XCTAssertEqual(ShotSwipe.read(Vec(x: direction * 35, y: -35)),
        ShotSwipe(kind: .cross, lateral: Int(direction)))
      XCTAssertEqual(ShotSwipe.read(Vec(x: direction * 40, y: 4)),
        ShotSwipe(kind: .angle, lateral: Int(direction)))
    }
    XCTAssertEqual(ShotSwipe.read(Vec(x: 5, y: 7)), ShotSwipe(kind: .lob, lateral: 0))
    XCTAssertNil(ShotSwipe.read(Vec(x: 2, y: 3)))
  }

  func testShotSwipePreservesFootworkAndAimsInChosenDirectionForBothPlayers() {
    for side in 0...1 {
      for dx in [-35.0, 35.0] {
        var engine = PracticeEngine(settings: .init(local: true))
        engine.phase = .live
        engine.launch(1 - side, aim: Vec(x: 2, y: side == 0 ? 22 : 2), kind: .cross)
        let destination = Vec(x: 2, y: side == 0 ? 20 : 3)
        engine.move(side, to: destination)
        engine.selectShotSwipe(Vec(x: dx, y: -35), side: side)
        XCTAssertEqual(engine.players[side].destination, destination)
        XCTAssertEqual(engine.players[side].kind, .cross)
        let right = dx * (side == 0 ? 1 : -1) > 0
        XCTAssertEqual(engine.players[side].aim!.x > PracticeEngine.width / 2, right)
        engine.selectShotSwipe(Vec(x: 0, y: 40), side: side)
        XCTAssertEqual(engine.players[side].kind, .lob)
        XCTAssertEqual(engine.players[side].destination, destination)
      }
    }
  }

  func testLiveSwipePreviewMatchesCommittedAimAndDepthOnBothSides() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings: .init(local: true))
      game.launch(1-side, aim: Vec(x: 2, y: side == 0 ? 22 : 2), kind: .cross)
      game.phase = .live
      var previous: Vec?
      for distance in [24.0, 48, 72] {
        let delta = Vec(x: distance, y: -distance)
        let target = try XCTUnwrap(game.swipeLanding(delta, side: side))
        game.selectShotSwipe(delta, side: side)
        XCTAssertEqual(game.players[side].aim, target)
        if let previous {
          XCTAssertTrue(side == 0 ? target.x > previous.x : target.x < previous.x)
          XCTAssertTrue(side == 0 ? target.y < previous.y : target.y > previous.y)
        }
        previous = target
      }
    }
  }

  func testOlderSurfaceSavesSelectTheMatchingArena() throws {
    for surface in CourtSurface.allCases {
      let data = try JSONEncoder().encode(PracticeSettings(surface: surface))
      let saved = try JSONDecoder().decode(PracticeSettings.self, from: data)
      XCTAssertNil(saved.venue)
      XCTAssertEqual(saved.matchVenue.surface, surface)
    }
    var night = PracticeSettings(surface: .hard)
    night.venue = .night
    let saved = try JSONDecoder().decode(PracticeSettings.self, from: JSONEncoder().encode(night))
    XCTAssertEqual(saved.matchVenue, .night)
  }

  func testDirectionalRunningKeepsShotAndStaysOnOwnCourt() {
    for side in 0...1 {
      var engine = PracticeEngine(settings: .init(local: true))
      engine.phase = .live
      engine.players[side].pos = Vec(x: 4, y: side == 0 ? 20 : 4)
      engine.choose(side, .lob)
      let aim = engine.players[side].aim
      engine.swipeCourt(side, delta: Vec(x: 3, y: 0))
      XCTAssertGreaterThan(engine.players[side].destination.x, 4)
      XCTAssertEqual(engine.players[side].kind, .lob)
      XCTAssertEqual(engine.players[side].aim, aim)
      engine.swipeCourt(side, delta: Vec(x: -100, y: side == 0 ? -100 : 100))
      XCTAssertEqual(engine.players[side].destination, PracticeEngine.own(side, engine.players[side].destination))
    }
  }

  func testLiveSmallSwipeAndTapReleaseReceiveRunAndForwardFlickFollowsShot() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init(local:true))
      game.phase = .live
      let sign = side == 0 ? -1.0 : 1.0
      game.launch(1-side, aim:Vec(x:1,y:side == 0 ? 18 : 5.77), kind:.cross)
      let feet = game.players[side].pos
      let guide = try XCTUnwrap(game.swipeMovementGuide(side))
      var tapped = game
      tapped.apply(.courtTap(feet),side:side,movementEpoch:tapped.contactSerial)
      var nudge = PracticeGesture(side:side,intent:.rally,targetGuide:guide,movementOrigin:feet)
      _ = nudge.update(at:feet,screenPoint:.zero,timestamp:0)
      let input = try XCTUnwrap(nudge.update(at:Vec(x:feet.x+0.2,y:feet.y),screenPoint:Vec(x:9,y:0),ended:true,timestamp:0.16))
      XCTAssertEqual(input,.guidedMove(.receive))
      game.apply(input,side:side,movementEpoch:game.contactSerial)
      XCTAssertEqual(game.players[side].receiveFlight,tapped.players[side].receiveFlight)
      XCTAssertEqual(game.players[side].destination,tapped.players[side].destination)
      game.selectShotSwipe(Vec(x:0,y:-70),side:side)
      game.flight?.duration = 4
      for _ in 0..<600 where game.flight?.hitter != side && game.phase == .live {
        game.step(1/120,interactiveRally:true,random:{0.5})
      }
      XCTAssertEqual(game.flight?.hitter,side)
      XCTAssertNil(game.flight?.fault)
      let from = game.players[side].pos
      var approach = PracticeGesture(side:side,intent:.rally,movementOrigin:from,allowsApproach:game.offersSwipeApproach(side))
      _ = approach.update(at:from,screenPoint:.zero,timestamp:0)
      let forward = try XCTUnwrap(approach.update(at:Vec(x:from.x,y:from.y+sign),screenPoint:Vec(x:0,y:sign*24),ended:true,timestamp:0.08))
      game.apply(forward,side:side,movementEpoch:game.contactSerial)
      XCTAssertTrue(game.followingApproach[side])
      XCTAssertLessThan(abs(game.players[side].destination.y-PracticeEngine.net),abs(from.y-PracticeEngine.net))
    }
  }

  func testForwardResetSwipeAfterABaselineShotChoosesItsOwnSpot() {
    var engine = PracticeEngine(settings: .init(allCourtTraining: false))
    engine.phase = .live
    engine.launch(0, aim: Vec(x: 1.5, y: 2), kind: .cross)
    engine.swipeCourt(0, delta: Vec(x: 0, y: -3))
    XCTAssertFalse(engine.followingApproach[0])
    XCTAssertFalse(engine.attacking[0])
    XCTAssertEqual(engine.players[0].destination,Vec(x:engine.players[0].pos.x,y:engine.players[0].pos.y-3))
    XCTAssertEqual(engine.flight?.kind, .cross)
    XCTAssertFalse(engine.flight!.trainingApproach)
  }

  func testYellowAndWhiteSwipesSnapExactlyWithoutAutomaticSplit() {
    var engine = PracticeEngine(settings: .init())
    engine.startRally()
    let yellow = engine.contactGuide(0)!
    engine.swipeCourt(0, delta: Vec(x: yellow.x - engine.players[0].pos.x, y: yellow.y - engine.players[0].pos.y))
    XCTAssertEqual(engine.players[0].destination, PracticeEngine.own(0, yellow))
    XCTAssertEqual(engine.tactics[0].splitSteps, 0)
    engine.time += 0.3
    engine.launch(0, aim: Vec(x: 2, y: 2), kind: .line)
    engine.followShot(0)
    let white = engine.recoveryGuide(0)!
    engine.apply(.guidedMove(.recover), side: 0)
    XCTAssertEqual(engine.players[0].destination, white)
    XCTAssertFalse(engine.attacking[0])
    XCTAssertEqual(engine.tactics[0].splitSteps, 0)
  }

  func testReceiveTapsCommitTheRunAndRespectSplitCooldownAndAim() {
    var engine = PracticeEngine(settings: .init())
    engine.startRally()
    engine.choose(0, .line)
    let destination = engine.contactGuide(0)!
    let aim = engine.players[0].aim
    engine.tapCourt(0, at: Vec(x: 0, y: 14))
    XCTAssertNotNil(engine.splitProgress(0))
    XCTAssertEqual(engine.tactics[0].splitSteps, 1)
    for _ in 0..<5 { engine.tapCourt(0, at: Vec(x: 0, y: 14)) }
    XCTAssertEqual(engine.tactics[0].splitSteps, 1)
    engine.time += 0.3
    engine.selectShotSwipe(.zero, side: 0)
    XCTAssertEqual(engine.tactics[0].splitSteps, 2)
    XCTAssertEqual(engine.players[0].destination, destination)
    XCTAssertEqual(engine.players[0].aim, aim)
  }

  func testSplitTimingIsRewardedNearOpponentContactAndNeverAutomatic() {
    var engine = PracticeEngine(settings: .init())
    engine.phase = .live
    engine.launch(0, aim: Vec(x: 2, y: 2), kind: .cross, trainingApproach: true)
    engine.players[1].pos = engine.flight!.contact
    engine.players[1].destination = engine.players[1].pos
    let entry = engine.contactWindow(1)!.entry
    engine.flight!.elapsed = entry * engine.flight!.duration - 0.2
    XCTAssertEqual(engine.coachCue, .split(false))
    engine.beginSplit(0)
    XCTAssertTrue(engine.splitTimed[0])
    XCTAssertEqual(engine.tactics[0].timedSplits, 1)
    XCTAssertEqual(engine.coachCue, .split(true))
    var untouched = PracticeEngine(settings: .init())
    untouched.phase = .live
    untouched.attacking[0] = true
    untouched.launch(0, aim: Vec(x: 2, y: 2), kind: .cross, trainingApproach: true)
    untouched.players[1].pos = untouched.flight!.contact
    for _ in 0..<500 { untouched.step(1 / 120, random: { 0.5 }) }
    XCTAssertEqual(untouched.tactics[0].splitSteps, 0)
  }

  func testInactiveCourtIgnoresPlayInputs() {
    var engine = PracticeEngine(settings: .init())
    let player = engine.players[0]
    engine.tapCourt(0, at: .zero)
    engine.swipeCourt(0, delta: Vec(x: 0, y: -4))
    engine.selectShotSwipe(Vec(x: 0, y: -40), side: 0)
    XCTAssertEqual(engine.players[0].destination, player.destination)
    XCTAssertEqual(engine.players[0].kind, player.kind)
    XCTAssertEqual(engine.tactics[0].splitSteps, 0)
  }

  func testLineChosenWhileRunningUsesActualContactPosition() {
    var engine = PracticeEngine(settings: .init(allCourtTraining: false))
    engine.phase = .live
    engine.players[0].pos = Vec(x: 2, y: 24)
    engine.launch(1, aim: Vec(x: 6, y: 22.9), kind: .cross)
    engine.selectShotSwipe(Vec(x: 0, y: -40), side: 0)
    engine.players[0].pos = Vec(x: 6, y: 24)
    engine.flight = BallFlight(from: Vec(x: 2, y: 1), landing: Vec(x: 6, y: 22.9),
      contact: engine.players[0].pos, duration: 2, hitter: 1, fault: nil, explanation: "", loft: 1)
    engine.returnBall(0, volley: false, random: { 0.99 })
    XCTAssertEqual(engine.flight!.landing.x, 6, accuracy: 0.001)
    XCTAssertNil(engine.flight!.fault)
  }
}
