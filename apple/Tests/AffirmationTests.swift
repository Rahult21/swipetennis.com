import XCTest
@testable import TennisCore

final class AffirmationTests: XCTestCase {
  func testCoverageAndQuestionQuality() {
    var progress = AffirmationProgress()
    let ids = Set(Affirmation.deck.map(\.id))
    XCTAssertEqual(ids.count, 15)
    var seen = Set<String>()
    for _ in 0..<3 {
      let quiz = progress.round()
      XCTAssertEqual(quiz.count, 5)
      for card in quiz {
        XCTAssertTrue(seen.insert(card.id).inserted)
        XCTAssertEqual(Set(card.alternatives).count, 3)
        XCTAssertTrue(card.alternatives.contains(card.answer))
        progress.record(card, correct: true)
      }
    }
    XCTAssertEqual(seen, ids)
    XCTAssertEqual(progress.mastered, 0)
  }

  func testMasteryReviewAndOwnerIsolation() throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var progress = AffirmationProgress()
    for _ in 0..<6 {
      for card in progress.round() { progress.record(card, correct: true) }
    }
    XCTAssertEqual(progress.mastered, 15)
    let card = Affirmation.deck[0]
    progress.record(card, correct: false)
    XCTAssertEqual(progress.mastered, 14)
    XCTAssertEqual(progress.round().first?.id, card.id)
    progress.lastCard = card.id
    progress.save("player", to: defaults)
    let saved = AffirmationProgress.load("player", from: defaults)
    XCTAssertEqual(saved.lastCard, card.id)
    XCTAssertEqual(saved.mastered, 14)
    XCTAssertEqual(saved[card].streak, 0)
    XCTAssertEqual(saved[card].attempts, 3)
    XCTAssertEqual(AffirmationProgress.load("guest", from: defaults).mastered, 0)
  }
}
