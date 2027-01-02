import XCTest
@testable import TennisCore

final class ShotDemoTests: XCTestCase {
  private func finish(_ engine: inout PracticeEngine, dt: Double = 1/120, learner: Bool = false) {
    let limit = engine.demo?.lesson.isFootwork == true ? 90.0 : 30.0
    for _ in 0..<Int(limit/dt) where engine.demo?.result == nil {
      if learner { engine.performDemoScript() }
      engine.step(dt)
    }
  }
  func testEveryDemonstrationShowsAValidShotAtAllFrameRatesOnBothSides() throws {
    for dt in [1.0/30, 1.0/60, 1.0/120] {
      for lesson in DemoLesson.allCases {
        for attempt in 0...1 {
          var engine = PracticeEngine(settings: .init())
          engine.beginShotDemo(lesson, attempt: attempt, demonstration: true)
          finish(&engine, dt: dt)
          let result = try XCTUnwrap(engine.demo?.result, "\(lesson) did not finish")
          XCTAssertTrue(result.success, "\(lesson) #\(attempt) at \(dt): \(result.message)")
          XCTAssertTrue(result.demonstration)
          XCTAssertEqual(engine.scoring.points, [0,0])
          XCTAssertTrue(engine.coach.records.isEmpty)
          XCTAssertTrue(engine.coach.events.isEmpty)
          XCTAssertFalse(engine.showsPointResult)
        }
      }
    }
  }
  func testActualInputsCanPassEveryLessonButDoingNothingCannotMasterAnAutomaticReturn() throws {
    for lesson in DemoLesson.allCases {
      var engine = PracticeEngine(settings: .init())
      engine.beginShotDemo(lesson, attempt: 0, demonstration: false)
      finish(&engine, learner: true)
      XCTAssertTrue(try XCTUnwrap(engine.demo?.result).success, lesson.rawValue)
      XCTAssertFalse(engine.demo!.result!.demonstration)
      var inactive = PracticeEngine(settings: .init())
      inactive.beginShotDemo(lesson, attempt: 0, demonstration: false)
      if lesson.placement != nil {
        for _ in 0..<100 { inactive.step(1/120) }
        inactive.setUpTestServe(0)
      } else if inactive.contactGuide(0) != nil { inactive.apply(.guidedMove(.receive), side: 0) }
      finish(&inactive)
      XCTAssertFalse(try XCTUnwrap(inactive.demo?.result).success, "Automatic \(lesson) must not pass")
    }
  }
  func testOnlyRealDistinctAttemptsCountAndFirstSuccessFinishes() throws {
    var progress = DemoProgress()
    let lesson = DemoLesson.crosscourt
    func result(_ success: Bool, demo: Bool = false) -> DemoOutcome {
      DemoOutcome(id: UUID(), success: success, message: "test", demonstration: demo)
    }
    progress.record(result(true, demo: true), lesson: lesson)
    XCTAssertEqual(progress.mastery(lesson).attempts, 0)
    let first = result(false)
    progress.record(first, lesson: lesson); progress.record(first, lesson: lesson)
    XCTAssertEqual(progress.mastery(lesson).attempts, 1)
    XCTAssertFalse(progress.mastery(lesson).isComplete)
    progress.record(result(true), lesson: lesson)
    XCTAssertFalse(progress.remaining.contains(lesson))
    progress.record(result(false), lesson: lesson)
    XCTAssertTrue(progress.mastery(lesson).isMastered)
    let restored = try JSONDecoder().decode(DemoProgress.self, from: JSONEncoder().encode(progress))
    XCTAssertEqual(restored, progress)
    XCTAssertEqual(restored.next, .rallyRecovery)
  }
  func testProgressIsAccountScopedAndGuestProgressIsClaimedOnlyOnce() throws {
    var archive = DemoProgressArchive()
    var guest = DemoProgress()
    guest.record(.init(id: UUID(), success: true, message: "", demonstration: false), lesson: .dropShot)
    archive.profiles[DemoProgressArchive.guest] = guest
    let one = DemoProgressArchive.profile(for: "one"), two = DemoProgressArchive.profile(for: "two")
    archive.claimGuest(for: one)
    archive = try JSONDecoder().decode(DemoProgressArchive.self, from: JSONEncoder().encode(archive))
    XCTAssertTrue(archive.profiles[one]!.mastery(.dropShot).isMastered)
    XCTAssertTrue(archive.profiles[DemoProgressArchive.guest]!.remaining.contains(.dropShot))
    archive.claimGuest(for: two)
    XCTAssertNil(archive.profiles[two])
    XCTAssertEqual(archive.guestClaimedBy, one)
  }

  // Reproduce two distinct touches, including the preview landing that the
  // court passes through CupInput when a finger lifts.
  private func swipe(_ delta: Vec, in game: inout PracticeEngine) {
    let guide = game.swipeMovementGuide(0)
    let epoch = game.shotGestureEpoch(0)
    var touch = PracticeGesture(side: 0, intent: guide == nil ? .shot : .movement,
      movementEpoch: game.contactSerial, shotEpoch: epoch, allowsDrop: game.canDrawDrop(0),
      targetGuide: guide, movementOrigin: game.players[0].pos)
    let start = Vec(x: 4, y: 21)
    for i in 0...2 {
      let fraction = Double(i) / 2
      let screen = Vec(x: delta.x * fraction, y: delta.y * fraction)
      let court = Vec(x: start.x + screen.x / 25, y: start.y + screen.y / 25)
      guard let action = touch.update(at: court, screenPoint: screen, ended: i == 2,
        timestamp: fraction * 0.45, playerPosition: game.players[0].pos) else { continue }
      var input = CupInput(action, shotEpoch: epoch, movementEpoch: touch.movementEpoch,
        runPace: touch.runPace, shotDistance: touch.screenTravelled)
      input.displayedLanding = ShotDirection(action: action, side: 0, epoch: epoch, game: game, time: 0)?.landing
      input.apply(to: &game, side: 0)
    }
  }

  func testQuickStartTwoSwipesAllowBothSidesSlowReadersAndDifferentDiagonals() throws {
    for attempt in 0...1 {
      let sign = attempt == 1 ? 1.0 : -1.0
      for (dx, dy, wait) in [(65.0, 70.0, 0), (105, 48, 20), (26, 123, 30), (45, 50, 650)] {
        var game = PracticeEngine(settings: .init())
        game.beginShotDemo(.crosscourt, attempt: attempt, demonstration: false, quickStart: true)
        swipe(Vec(x: sign * 60, y: 0), in: &game)
        for _ in 0..<wait { game.step(1/120) }
        XCTAssertNil(game.demo?.result)
        swipe(Vec(x: -sign * dx, y: -dy), in: &game)
        finish(&game)
        let result = try XCTUnwrap(game.demo?.result)
        XCTAssertTrue(result.success, "side \(attempt), \(dx)/\(dy), \(wait) ticks: \(result.message)")
        XCTAssertLessThan((try XCTUnwrap(game.flight).landing.x - PracticeEngine.width / 2) * sign, 0)
      }
    }
  }

  func testQuickStartServeForehandAndBackhandCanBeCompleted() throws {
    for (lesson, attempt) in [(DemoLesson.serveWide, 0), (.crosscourt, 1), (.crosscourt, 0)] {
      var game = PracticeEngine(settings: .init())
      game.beginShotDemo(lesson, attempt: attempt, demonstration: false, quickStart: true)
      for _ in 0..<1200 where game.demo?.result == nil {
        game.performDemoScript()
        game.step(1/120, random: { 0.5 })
      }
      let outcome = try XCTUnwrap(game.demo?.result)
      XCTAssertFalse(outcome.demonstration)
      XCTAssertTrue(outcome.success, outcome.message)
    }
  }

  func testQuickStartGradesAimingOverlapAndWaitsUntilTheDragEnds() throws {
    for (offset, passed) in [(0.70, true), (0.85, false)] {
      var game = PracticeEngine(settings: .init())
      game.beginShotDemo(.serveWide, attempt: 0, demonstration: false, quickStart: true)
      let goal = try XCTUnwrap(game.demo?.target)
      let aim = Vec(x: goal.x + offset, y: goal.y)
      XCTAssertEqual(ServeLessonTarget.accepts(blue: aim, mint: goal), passed)
      game.aimServe(at: aim, side: 0, finished: false)
      for _ in 0..<240 { game.step(1/120) }
      XCTAssertNil(game.servePreparation?.tossElapsed)
      game.aimServe(at: aim, side: 0)
      for _ in 0..<120 where game.servePreparation?.acceptsSwing != true { game.step(1/120) }
      game.swingAtTestToss(0, length: 115)
      finish(&game)
      XCTAssertEqual(try XCTUnwrap(game.demo?.result).success, passed)
    }
  }

  func testWrongGestureDirectionAndMissingFollowThroughCannotPass() throws {
    for lesson in [DemoLesson.crosscourt, .centerLob, .approachVolley] {
      var engine = PracticeEngine(settings: .init())
      engine.beginShotDemo(lesson, attempt: 0, demonstration: false)
      engine.apply(.guidedMove(.receive), side: 0)
      for _ in 0..<150 { engine.step(1/120) }
      // Crosscourt deliberately stays on the same side, the lob aims away from center,
      // and the approach selects the correct shot but never commands a second swipe.
      let wrong = lesson == .crosscourt ? Vec(x: -40, y: -40)
        : lesson == .centerLob ? Vec(x: 40, y: 50) : Vec(x: 0, y: -50)
      engine.selectShotSwipe(wrong, side: 0)
      finish(&engine)
      XCTAssertFalse(try XCTUnwrap(engine.demo?.result).success, lesson.rawValue)
    }
    var wrongShot = PracticeEngine(settings: .init())
    wrongShot.beginShotDemo(.crosscourt, attempt: 0, demonstration: false)
    wrongShot.apply(.guidedMove(.receive), side: 0)
    wrongShot.selectShotSwipe(Vec(x: 0, y: -50), side: 0)
    finish(&wrongShot)
    XCTAssertFalse(try XCTUnwrap(wrongShot.demo?.result).success)
  }

  func testWrongServePlacementFailsAndFirstReturnReallyTargetsServer() throws {
    var serve = PracticeEngine(settings: .init())
    serve.beginShotDemo(.serveWide, attempt: 0, demonstration: false)
    let wrongTarget = try XCTUnwrap(serve.demo?.initialBlue)
    serve.aimServe(at: Vec(x: wrongTarget.x + 0.2, y: wrongTarget.y + 0.2), side: 0)
    serve.setUpTestServe(0)
    finish(&serve)
    XCTAssertTrue(serve.demo?.serveAdjusted == true)
    XCTAssertFalse(try XCTUnwrap(serve.demo?.result).success)

    var returned = PracticeEngine(settings: .init())
    returned.beginShotDemo(.firstReturn, attempt: 0, demonstration: true)
    finish(&returned)
    XCTAssertEqual(try XCTUnwrap(returned.flight).landing.x, returned.players[1].pos.x, accuracy: 0.85)
  }

  func testAllMasteredLessonsAreOmittedAfterReload() throws {
    var progress = DemoProgress()
    for lesson in DemoLesson.allCases {
      progress.record(.init(id: UUID(), success: true, message: "", demonstration: false), lesson: lesson)
    }
    let restored = try JSONDecoder().decode(DemoProgress.self, from: JSONEncoder().encode(progress))
    XCTAssertTrue(restored.remaining.isEmpty)
    XCTAssertNil(restored.next)
  }

  func testFootworkAttemptRequiresAllFourExchangesIncludingFinalRecovery() throws {
    for lesson in [DemoLesson.rallyRecovery, .recoverySplit] {
      var engine = PracticeEngine(settings: .init())
      engine.beginShotDemo(lesson, attempt: 0, demonstration: false)
      for _ in 0..<10_800 where engine.demo?.result == nil && engine.demo!.completedExchanges < 3 {
        engine.performDemoScript()
        engine.step(1/120)
        if engine.demo!.completedExchanges < 4 { XCTAssertNil(engine.demo?.result) }
      }
      XCTAssertEqual(engine.demo?.completedExchanges, 3)
      XCTAssertNil(engine.demo?.result)
      // Receive the fourth ball, but deliberately skip its recovery.
      for _ in 0..<1_800 where engine.demo?.result == nil {
        if engine.demo?.stage == .receive { engine.performDemoScript() }
        engine.step(1/120)
      }
      XCTAssertFalse(try XCTUnwrap(engine.demo?.result).success)
      XCTAssertEqual(engine.demo?.completedExchanges, 3)
      var progress = DemoProgress()
      progress.record(engine.demo!.result!, lesson: lesson)
      XCTAssertFalse(progress.mastery(lesson).isComplete)

      engine.beginShotDemo(lesson, attempt: 1, demonstration: false)
      finish(&engine, learner: true)
      XCTAssertEqual(engine.demo?.completedExchanges, 4)
      progress.record(try XCTUnwrap(engine.demo?.result), lesson: lesson)
      XCTAssertTrue(progress.mastery(lesson).isMastered)
    }
  }

  func testSplitRequiresANewTapAfterPhysicalRecoveryAndAcceptsAnyCourtLocation() throws {
    for splitAfterArrival in [false, true] {
      var engine = PracticeEngine(settings: .init())
      engine.beginShotDemo(.recoverySplit, attempt: 0, demonstration: false)
      for _ in 0..<10_800 where engine.demo?.result == nil {
        let run = try XCTUnwrap(engine.demo)
        if run.stage == .receive { engine.performDemoScript() }
        if run.stage == .rallyRecovery, !run.scriptTap {
          engine.apply(.guidedMove(.recover), side: 0)
          engine.demo?.scriptTap = true
          XCTAssertFalse(engine.demo!.splitAfterRecovery, "Swiping toward white cannot count as a split")
        }
        if splitAfterArrival, run.recoveredAt != nil, engine.inSplitWindow(0),
          !run.splitAfterRecovery {
          // An empty patch of court is a valid deliberate split tap.
          engine.tapCourt(0, at: Vec(x: 7.8, y: 18))
          XCTAssertTrue(engine.demo!.splitAfterRecovery)
        }
        engine.step(1/120)
      }
      XCTAssertEqual(try XCTUnwrap(engine.demo?.result).success, splitAfterArrival)
      XCTAssertEqual(engine.demo?.completedExchanges, splitAfterArrival ? 4 : 0)
    }
  }

  func testCourtUnlockRequiresTheSpecificFirstFiveSkillsAndSurvivesReload() throws {
    var progress = DemoProgress()
    func master(_ lesson: DemoLesson) {
      progress.record(.init(id: UUID(), success: true, message: "", demonstration: false), lesson: lesson)
    }
    XCTAssertEqual(Array(DemoLesson.allCases.prefix(5)), DemoLesson.courtEntrySkills)
    for lesson in [DemoLesson.centerLob, .dropShot, .slice, .overhead, .serveWide] { master(lesson) }
    XCTAssertFalse(progress.unlocksCourt, "Five optional skills cannot bypass the five required skills")
    XCTAssertEqual(progress.requiredCompletedCount, 0)
    for lesson in DemoLesson.courtEntrySkills.dropLast() { master(lesson) }
    XCTAssertFalse(progress.unlocksCourt)
    XCTAssertEqual(progress.requiredCompletedCount, 4)
    XCTAssertEqual(progress.next, .shortAngle)
    master(.shortAngle)
    let restored = try JSONDecoder().decode(DemoProgress.self, from: JSONEncoder().encode(progress))
    XCTAssertTrue(restored.unlocksCourt)
    XCTAssertEqual(restored.requiredCompletedCount, 5)
    XCTAssertTrue(restored.requiredRemaining.isEmpty)
    XCTAssertFalse(DemoProgress().unlocksCourt, "A different player's empty profile remains locked")
  }

  func testExistingShotMasteryIsPreservedWhileNewFoundationsRemainRequired() throws {
    // Same schema as progress saved before the two movement lessons existed.
    let old = """
      {"lessons":{"crosscourt":{"streak":3,"attempts":3,"recentAttempts":[]},
      "downLine":{"streak":3,"attempts":3,"recentAttempts":[]},
      "shortAngle":{"streak":3,"attempts":3,"recentAttempts":[]}},"lastLesson":"shortAngle"}
      """
    let restored = try JSONDecoder().decode(DemoProgress.self, from: Data(old.utf8))
    XCTAssertEqual(restored.requiredCompletedCount, 3)
    XCTAssertEqual(restored.requiredRemaining, [.rallyRecovery, .recoverySplit])
    XCTAssertFalse(restored.unlocksCourt)
    XCTAssertEqual(restored.next, .rallyRecovery)
    XCTAssertFalse(restored.remaining.contains(.crosscourt))
  }

  func testPreviouslyEarnedMasteryAndPartialSuccessSurviveUpgrade() throws {
    let old = """
      {"lessons":{"crosscourt":{"streak":2,"attempts":2,"recentAttempts":[]},
      "downLine":{"streak":3,"attempts":3,"recentAttempts":[]},
      "shortAngle":{"streak":1,"attempts":1,"recentAttempts":[]}},"lastLesson":"crosscourt"}
      """
    let progress = try JSONDecoder().decode(DemoProgress.self, from: Data(old.utf8))
    for lesson in [DemoLesson.crosscourt, .downLine] {
      XCTAssertTrue(progress.mastery(lesson).isMastered)
      XCTAssertEqual(progress.mastery(lesson).attempts, lesson == .crosscourt ? 2 : 3)
      XCTAssertFalse(progress.remaining.contains(lesson))
    }
    XCTAssertTrue(progress.mastery(.shortAngle).isMastered)
    XCTAssertEqual(progress.requiredCompletedCount, 3)
  }

  func testLearningFlowAdvancesAfterOneSuccessSkipsCompletedAndIgnoresLateCallbacks() {
    var progress = DemoProgress()
    func succeed(_ lesson: DemoLesson) {
      progress.record(.init(id: UUID(), success: true, message: "", demonstration: false), lesson: lesson)
    }
    succeed(.slice)
    var flow = DemoLessonFlow(first: .rallyRecovery)
    var visited: [DemoLesson] = []
    for _ in DemoLesson.allCases {
      guard let lesson = flow.current else { break }
      visited.append(lesson)
      XCTAssertFalse(flow.advance(after: lesson, progress: progress))
      succeed(lesson)
      XCTAssertTrue(flow.advance(after: lesson, progress: progress))
      let next = flow.current
      // A Next tap and its outstanding automatic timer may both arrive.
      XCTAssertFalse(flow.advance(after: lesson, progress: progress))
      XCTAssertEqual(flow.current, next, "A stale callback must not skip or replace the new lesson")
    }
    XCTAssertEqual(visited, DemoLesson.allCases.filter { $0 != .slice })
    XCTAssertNil(flow.current)
    XCTAssertTrue(progress.unlocksCourt)
    XCTAssertTrue(progress.remaining.isEmpty)
  }

  private func miss() -> DemoOutcome {
    DemoOutcome(id: UUID(), success: false, message: "Miss", demonstration: false)
  }

  func testEveryLessonAdvancesAfterThreeMissesWithoutAwardingMastery() throws {
    var progress = DemoProgress()
    var flow = DemoLessonFlow(first: .rallyRecovery)
    for lesson in DemoLesson.allCases {
      for n in 1...3 {
        let result = miss()
        XCTAssertTrue(progress.record(result, lesson: lesson))
        XCTAssertFalse(progress.record(result, lesson: lesson))
        progress = try JSONDecoder().decode(DemoProgress.self, from: JSONEncoder().encode(progress))
        XCTAssertEqual(progress.mastery(lesson).attempts, n)
        XCTAssertFalse(progress.mastery(lesson).isMastered)
        XCTAssertEqual(flow.advance(after: lesson, progress: progress), n == 3)
      }
      XCTAssertFalse(progress.record(miss(), lesson: lesson))
    }
    XCTAssertTrue(progress.unlocksCourt)
    XCTAssertNil(flow.current)
  }

  func testQuickStartCapSurvivesReplayAndRelaunchAndResetsForNextShot() throws {
    var progress = WarmupProgress()
    for step in WarmupFeed.allCases {
      XCTAssertEqual(progress.feed, step)
      for n in 1...3 {
        let watch = DemoOutcome(id: UUID(), success: true, message: "", demonstration: true)
        XCTAssertFalse(progress.record(watch, for: step))
        XCTAssertTrue(progress.record(miss(), for: step))
        progress = try JSONDecoder().decode(WarmupProgress.self, from: JSONEncoder().encode(progress))
        XCTAssertEqual(progress.tries.attempts, n)
        XCTAssertEqual(progress.tries.isComplete, n == 3)
      }
      XCTAssertFalse(progress.record(miss(), for: step))
      progress.advance()
      XCTAssertFalse(progress.record(miss(), for: step))
    }
  }

  func testBlueTracksTheDemoDragThenWaitsForTheSwingOnEveryServe() throws {
    for lesson in [DemoLesson.serveWide, .serveBody, .serveCenter] {
      var game = PracticeEngine(settings: .init())
      game.beginShotDemo(lesson, attempt: 0, demonstration: true, quickStart: true)
      let goal = try XCTUnwrap(game.demo?.target)
      let start = try XCTUnwrap(game.demo?.initialBlue)
      if lesson == .serveWide { XCTAssertGreaterThan(start.distance(to: goal), 2.8) }
      for _ in 0..<120 { game.step(1/120) }
      let midway = try XCTUnwrap(game.servePreparation)
      XCTAssertFalse(midway.pickedBlue)
      XCTAssertLessThan(midway.target.distance(to: goal), start.distance(to: goal))
      XCTAssertGreaterThan(midway.target.distance(to: goal), 0.01)
      XCTAssertEqual(midway.target, midway.destination)
      for _ in 0..<150 { game.step(1/120) }
      XCTAssertTrue(game.servePreparation?.pickedBlue == true)
      XCTAssertEqual(game.servePreparation?.target, goal)
      XCTAssertNil(game.servePreparation?.tossElapsed)
      finish(&game)
      XCTAssertTrue(try XCTUnwrap(game.demo?.result).success)
    }
  }

  func testQuickStartWaitsForMovementAndRejectsWrongSideOrStraightUp() throws {
    for x in [0.0, 50] {
      var game = PracticeEngine(settings: .init())
      game.beginShotDemo(.crosscourt, attempt: 1, demonstration: false, quickStart: true)
      for _ in 0..<800 { game.step(1/120) }
      XCTAssertEqual(game.flight?.elapsed, 0)
      swipe(Vec(x: 90, y: 0), in: &game)
      swipe(Vec(x: x, y: -70), in: &game)
      finish(&game)
      XCTAssertFalse(try XCTUnwrap(game.demo?.result).success)
    }
  }

  func testGuestMergeNeverReplacesEarnedMasteryWithAssistedCompletion() throws {
    let legacy = try JSONDecoder().decode(DemoMastery.self,
      from: Data("{\"streak\":2,\"attempts\":2,\"recentAttempts\":[]}".utf8))
    var partial = DemoProgress()
    for _ in 0..<3 { partial.record(miss(), lesson: .crosscourt) }
    var completed = DemoProgress()
    completed.lessons[DemoLesson.crosscourt.rawValue] = legacy
    for guestWasMastered in [false, true] {
      var archive = DemoProgressArchive()
      let owner = DemoProgressArchive.profile(for: "player")
      archive.profiles[DemoProgressArchive.guest] = guestWasMastered ? completed : partial
      archive.profiles[owner] = guestWasMastered ? partial : completed
      archive.claimGuest(for: owner)
      XCTAssertTrue(archive.profiles[owner]!.mastery(.crosscourt).isMastered)
    }
  }

  func testFirstSkillKeepsAllFourExchangesTwentyPercentFaster() throws {
    var engine = PracticeEngine(settings: .init())
    engine.beginShotDemo(.rallyRecovery, attempt: 0, demonstration: false)
    var seen = Set<Int>()
    for _ in 0..<7_200 where engine.demo?.result == nil {
      if seen.insert(engine.contactSerial).inserted {
        XCTAssertEqual(try XCTUnwrap(engine.flight).duration, 3.8 / 1.2, accuracy: 0.000001)
      }
      engine.performDemoScript()
      engine.step(1/120)
    }
    XCTAssertTrue(try XCTUnwrap(engine.demo?.result).success)
    XCTAssertEqual(seen.count, 8, "Four incoming balls and four outgoing returns must share the faster pace")
  }

  func testTrainingSpeedBuildsMonotonicallyToMatchTimingWithoutExceedingIt() {
    for match in [0.65, 0.95, 1.8, 2.65, 3.5] {
      for training in [3.2, 3.8] {
        var previous = Double.infinity
        for lesson in DemoLesson.allCases {
          let duration = DemoPace.duration(match: match, training: training, lesson: lesson)
          XCTAssertLessThanOrEqual(duration, previous + 0.000001)
          XCTAssertGreaterThanOrEqual(duration, match - 0.000001)
          if lesson == .rallyRecovery {
            XCTAssertEqual(duration, max(match, training / 1.2), accuracy: 0.000001)
          }
          previous = duration
        }
        XCTAssertEqual(previous, match, accuracy: 0.000001, "Last skill uses exact match timing")
      }
    }
  }

  func testServeReturnsUseProgressivePaceAndFinalServeKeepsActualMatchSpeed() throws {
    for lesson in [DemoLesson.firstReturn, .secondReturn, .serveWide, .serveCenter, .serveBody] {
      var engine = PracticeEngine(settings: .init())
      engine.beginShotDemo(lesson, attempt: 0, demonstration: false)
      if let target = engine.demo?.target {
        engine.aimServe(at: target, side: 0)
        engine.setUpTestServe(0)
      }
      for _ in 0..<1_200 where engine.phase == .serving { engine.step(1/120) }
      let flight = try XCTUnwrap(engine.flight)
      var match = PracticeEngine(settings: engine.settings)
      match.players[flight.hitter].pos = flight.from
      match.launch(flight.hitter, aim: flight.landing, kind: flight.kind,
        serve: flight.serve, serveNumber: flight.serveNumber, stroke: flight.stroke)
      let matchDuration = try XCTUnwrap(match.flight).duration
      let expected = lesson.isReturn
        ? DemoPace.duration(match: matchDuration, training: 3.2, lesson: lesson) : matchDuration
      XCTAssertEqual(flight.duration, expected, accuracy: 0.000001, lesson.rawValue)
      engine.step(1/120)
      XCTAssertEqual(engine.flight?.duration, flight.duration, "Pace must be applied only once per flight")
    }
  }
}
