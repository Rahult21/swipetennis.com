import XCTest
@testable import TennisCore

final class LobbyQuotesTests: XCTestCase {
  func testRosterAndConsecutiveQuotes() {
    var quotes = LobbyQuotes()
    var previous: String?
    for _ in 1...50 {
      for athlete in AthleteModel.allCases {
        let role = athlete.isWoman ? "female" : "male"
        let name = quotes.next(for: athlete)
        XCTAssertTrue((1...7).map { "lobby-\(role)-\($0)" }.contains(name))
        let number = String(name.suffix(1))
        XCTAssertNotEqual(number, previous)
        previous = number
      }
    }
  }
}
