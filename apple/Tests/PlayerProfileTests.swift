import XCTest
@testable import TennisCore

final class PlayerProfileTests: XCTestCase {
  func testNamesPreserveSpellingAndOnlyRequireFirstName() {
    XCTAssertEqual(PlayerProfile(firstName: "  Zoë-Marie", lastName: "de la Cruz ").normalized?.displayName, "Zoë-Marie de la Cruz")
    XCTAssertEqual(PlayerProfile(firstName: "Mara", lastName: " ").normalized?.displayName, "Mara")
    XCTAssertEqual(PlayerProfile(firstName: "Mara", city: " Queens ").normalized?.city, "Queens")
    XCTAssertNil(PlayerProfile(firstName: "A\nB", lastName: "C").normalized)
  }

  func testRenamingUpdatesOnlyTheIdentifiedPlayerAndPreservesScore() {
    var game = TennisMatch(players: [TennisPlayer(name: "Kim Lee", ownerID: "account-a"), TennisPlayer(name: "Kim Lee")])
    game.advance(0)
    let id = game.id, points = game.points
    XCTAssertFalse(game.renamePlayer(owner: "account-b", to: "Alex Fox"))
    XCTAssertTrue(game.renamePlayer(owner: "account-a", to: "Alex Fox"))
    XCTAssertEqual(game.players.map(\.name), ["Alex Fox", "Kim Lee"])
    XCTAssertEqual(game.id, id)
    XCTAssertEqual(game.points, points)
  }
}
