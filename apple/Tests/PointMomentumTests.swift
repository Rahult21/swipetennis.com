import CoreGraphics
import XCTest
@testable import TennisCore

final class PointMomentumTests: XCTestCase {
  func testOneRandomAffirmationPerGameAfterTwoLossesAvoidsImmediateRepeats() {
    var momentum = PointMomentum()
    XCTAssertNil(momentum.finishPoint(winner: 1, game: 1, againstOpponent: true, random: { 0 }))
    let first = momentum.finishPoint(winner: 1, game: 1, againstOpponent: true, random: { 0 })
    XCTAssertEqual(first?.affirmation, TennisAffirmation.all[0])
    for _ in 0..<8 {
      XCTAssertNil(momentum.finishPoint(winner: 1, game: 1, againstOpponent: true, random: { 0.8 }))
    }
    _ = momentum.finishPoint(winner: 0, game: 1, againstOpponent: true, random: { 0 })
    _ = momentum.finishPoint(winner: 1, game: 1, againstOpponent: true, random: { 0 })
    XCTAssertNil(momentum.finishPoint(winner: 1, game: 1, againstOpponent: true, random: { 0.5 }))
    let next = momentum.finishPoint(winner: 1, game: 2, againstOpponent: true, random: { 0 })
    XCTAssertNotNil(next?.affirmation)
    XCTAssertNotEqual(next?.affirmation, first?.affirmation)
    XCTAssertNotEqual(next?.smile, first?.smile)
    XCTAssertNil(momentum.finishPoint(winner: 1, game: 2, againstOpponent: true, random: { 0.2 }))
  }

  func testRandomSelectionIncludesAllTwentySixAndWinBreaksLosingStreak() {
    var selected = Set<String>()
    for i in 0..<26 {
      var momentum = PointMomentum()
      _ = momentum.finishPoint(winner: 1, game: 0, againstOpponent: true, random: { 0 })
      _ = momentum.finishPoint(winner: 0, game: 0, againstOpponent: true, random: { 0 })
      XCTAssertNil(momentum.finishPoint(winner: 1, game: 0, againstOpponent: true, random: { 0 }))
      let reaction = momentum.finishPoint(winner: 1, game: 0, againstOpponent: true,
        random: { (Double(i) + 0.5) / 26 })
      selected.insert(reaction!.affirmation!.text)
    }
    XCTAssertEqual(selected.count, 26)
  }

  func testOpponentReactionRequiresAStreakAndWaitsTwoOrThreeCompletedGames() throws {
    for wait in [2, 3] {
      var momentum = PointMomentum()
      XCTAssertNil(momentum.finishPoint(winner: 0, game: 1, againstOpponent: true, random: { 0 }))
      XCTAssertNil(momentum.finishPoint(winner: 0, game: 1, againstOpponent: true, random: { 0.9 }))
      var rolls = [0.1, wait == 2 ? 0.1 : 0.9]
      XCTAssertEqual(momentum.finishPoint(winner: 0, game: 1, againstOpponent: true, random: { rolls.removeFirst() })?.frustration, 1)
      for game in 1...wait {
        for _ in 0..<6 { XCTAssertNil(momentum.finishPoint(winner: 0, game: game, againstOpponent: true, random: { 0 })) }
        momentum.completedOpponentGame()
        momentum = try JSONDecoder().decode(PointMomentum.self, from: JSONEncoder().encode(momentum))
      }
      _ = momentum.finishPoint(winner: 1, game: wait+1, againstOpponent: true, random: { 0 })
      XCTAssertNil(momentum.finishPoint(winner: 0, game: wait+1, againstOpponent: true, random: { 0 }))
      XCTAssertNil(momentum.finishPoint(winner: 0, game: wait+1, againstOpponent: false, random: { 0 }))
      XCTAssertNotNil(momentum.finishPoint(winner: 0, game: wait+1, againstOpponent: true, random: { 0 }))
    }
  }

  func testAffirmationWaitsForItsReadingTimeBeforeResultAtEveryFrameRate() throws {
    for (dt, quote) in [1.0 / 30, 1.0 / 60, 1.0 / 120].flatMap({ dt in
      [0, 15, 21].map { (dt, $0) }
    }) {
      var engine = PracticeEngine(settings: .init())
      engine.phase = .live
      engine.end(1, reason: "Miss", tip: "", random: { 0 })
      engine.start()
      engine.phase = .live
      engine.end(1, reason: "Miss", tip: "", random: { (Double(quote) + 0.5) / 26 })
      XCTAssertNotNil(engine.pointResolution?.reaction?.affirmation)
      let duration = try XCTUnwrap(engine.pointResolution).duration
      XCTAssertEqual(duration, TennisAffirmation.all[quote].readingDuration)
      let time = engine.time
      while engine.time - time < duration - dt - 0.000001 {
        engine.step(dt)
        XCTAssertFalse(engine.showsPointResult)
      }
      while engine.isResolvingPoint { engine.step(dt) }
      XCTAssertEqual(engine.time - time, duration, accuracy: dt + 0.000001)
      XCTAssertTrue(engine.showsPointResult)
      XCTAssertEqual(engine.scoring.points, [0, 2])
      engine.start()
      engine.phase = .live
      engine.end(1, reason: "Miss", tip: "", random: { 0.9 })
      XCTAssertNil(engine.pointResolution?.reaction?.affirmation)
      XCTAssertEqual(engine.pointResolution?.duration, 0.75)
    }
  }

  func testReadingTimeIsLongerForLongQuotesAndNeverExceedsEightSeconds() {
    XCTAssertEqual(TennisAffirmation.all[0].readingDuration, 4)
    XCTAssertEqual(TennisAffirmation.all[21].readingDuration, 8)
    XCTAssertTrue(TennisAffirmation.all.allSatisfy { (4...8).contains($0.readingDuration) })
    let enormous = TennisAffirmation(text: String(repeating: "Keep going. ", count: 100))
    XCTAssertEqual(enormous.readingDuration, 8)
    XCTAssertEqual(PointReaction(frustration: 2).duration, 2)
    XCTAssertEqual(PointResolution(impact: nil).duration, 0.75)
  }

  func testSmileSelectionVariesIndependentlyFromQuoteAndStaysWithReaction() throws {
    var selected = Set<String>()
    for i in PointReaction.smiles.indices {
      var momentum = PointMomentum()
      _ = momentum.finishPoint(winner: 1, game: 1, againstOpponent: true, random: { 0 })
      var rolls = [0.0, (Double(i) + 0.5) / Double(PointReaction.smiles.count)]
      let reaction = try XCTUnwrap(momentum.finishPoint(winner: 1, game: 1, againstOpponent: true,
        random: { rolls.removeFirst() }))
      XCTAssertEqual(reaction.affirmation, TennisAffirmation.all[0])
      selected.insert(reaction.smile)
      var resolution = PointResolution(impact: nil, reaction: reaction)
      resolution.elapsed = 3
      XCTAssertEqual(resolution.reaction?.smile, reaction.smile)
    }
    XCTAssertEqual(selected, Set(PointReaction.smiles))
  }

  func testQuoteFitsInsideProjectedPlayerHalfWhenRotatedOrCropped() {
    let corners = [CGPoint(x: 40, y: 140), CGPoint(x: 160, y: 140),
                   CGPoint(x: 220, y: 20), CGPoint(x: -20, y: 20)]
    let viewport = CGRect(x: 0, y: 0, width: 200, height: 160)
    let rect = CourtQuoteLayout.area(corners: corners, viewport: viewport)
    XCTAssertEqual(rect.midX, 100, accuracy: 0.001)
    XCTAssertEqual(rect.midY, 80, accuracy: 0.001)
    XCTAssertTrue(viewport.contains(rect))
    XCTAssertLessThan(rect.maxX, 160 + (140 - rect.maxY) / 2)
    let reversed = CourtQuoteLayout.area(corners: corners.reversed(), viewport: viewport)
    XCTAssertEqual(reversed.midX, rect.midX, accuracy: 0.001)
    XCTAssertEqual(reversed.width, rect.width, accuracy: 0.001)
    XCTAssertEqual(reversed.midY, rect.midY, accuracy: 0.001)
    XCTAssertEqual(reversed.height, rect.height, accuracy: 0.001)
    let clipped = CGRect(x: 60, y: 35, width: 85, height: 50)
    let crop = CourtQuoteLayout.area(corners: corners, viewport: clipped)
    XCTAssertTrue(clipped.contains(crop))
    XCTAssertEqual(crop.midX, clipped.midX, accuracy: 0.001)
    XCTAssertEqual(crop.midY, clipped.midY, accuracy: 0.001)
  }

  func testWholeQuoteAndCreditFadeInHoldAndFadeOutTogether() {
    for quote in TennisAffirmation.all {
      let reaction = PointReaction(affirmation: quote, smile: "☺️")
      XCTAssertEqual(reaction.displayText, quote.text + "\u{00a0}☺️")
      XCTAssertEqual(reaction.quoteOpacity(at: 0), 0)
      XCTAssertEqual(reaction.quoteOpacity(at: 0.275), 0.5, accuracy: 0.00001)
      XCTAssertEqual(reaction.quoteOpacity(at: 0.55), 1)
      XCTAssertEqual(reaction.quoteOpacity(at: reaction.duration - 0.7), 1)
      XCTAssertEqual(reaction.quoteOpacity(at: reaction.duration - 0.325), 0.5, accuracy: 0.00001)
      XCTAssertEqual(reaction.quoteOpacity(at: reaction.duration), 0)
      XCTAssertEqual(reaction.quoteOpacity(at: 0, reduceMotion: true), 1)
    }
  }

  func testTapDuringFadeOrReadingImmediatelyShowsResultWithoutStartingAnotherPoint() throws {
    for elapsed in [0.2, 1.5, 4.0, 7.5] {
      var engine = PracticeEngine(settings: .init())
      engine.phase = .live
      engine.end(1, reason: "Miss", tip: "", random: { 0.8 })
      engine.start()
      engine.phase = .live
      engine.end(1, reason: "Miss", tip: "", random: { 0.82 })
      XCTAssertEqual(engine.pointResolution?.duration, 8)
      engine.pointResolution?.elapsed = elapsed
      let points = engine.scoring.points
      let records = engine.coach.records.map(\.id)
      XCTAssertTrue(engine.showsAffirmation)
      engine.tapCourt(0, at: Vec(x: 1, y: 14))
      XCTAssertTrue(engine.showsPointResult)
      XCTAssertFalse(engine.showsAffirmation)
      XCTAssertFalse(engine.needsSimulation)
      XCTAssertFalse(engine.dismissAffirmation())
      engine.tapCourt(0, at: Vec(x: 4, y: 24))
      XCTAssertEqual(engine.phase, .point)
      XCTAssertEqual(engine.scoring.points, points)
      XCTAssertEqual(engine.coach.records.map(\.id), records)
    }
  }

  func testAffirmationSkipDoesNotShortenOrdinaryFaultOrFrustrationDelay() {
    for reaction in [nil, PointReaction(frustration: 1)] {
      var engine = PracticeEngine(settings: .init())
      engine.phase = .point
      engine.pointResolution = PointResolution(impact: nil, reaction: reaction)
      XCTAssertFalse(engine.dismissAffirmation())
      engine.tapCourt(0, at: .zero)
      XCTAssertEqual(engine.pointResolution?.elapsed, 0)
      XCTAssertFalse(engine.showsPointResult)
    }
  }
}
