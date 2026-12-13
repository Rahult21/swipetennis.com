import XCTest
@testable import TennisCore

final class DoublesDrillTests: XCTestCase {
  private func stepToContact(_ drill: inout DoublesDrill) {
    let before = drill.contacts
    for _ in 0..<300 where drill.contacts == before && drill.winner == nil { drill.tick(1/60) }
  }

  func testPoachVacatesLaneAndHumanCanVolley() {
    var drill = DoublesDrill(role: .net, feed: .drive)
    drill.move(to: Vec(x: 1, y: 9))
    for _ in 0..<78 { drill.tick(1/60) }
    XCTAssertLessThan(drill.partnerTarget.x, 0)
    XCTAssertLessThan(drill.players[1].x, 0)
    drill.swing(across: -0.8, deep: 0.9)
    stepToContact(&drill)
    XCTAssertEqual(drill.hitter, 0)
    XCTAssertLessThan(drill.landing.x, 0)
    stepToContact(&drill)
    XCTAssertTrue([2,3].contains(drill.hitter))
  }

  func testDeepPartnerRetrievesLobAndUnclaimedDrive() {
    for feed in DoublesFeed.allCases {
      var drill = DoublesDrill(role: .net, feed: feed)
      stepToContact(&drill)
      XCTAssertEqual(drill.hitter, 1, feed.rawValue)
    }
  }

  func testBaselinePlayerCanChaseLobOrWatchPartnerPoach() {
    var drive = DoublesDrill(role: .baseline, feed: .drive)
    stepToContact(&drive)
    XCTAssertEqual(drive.hitter, 1)
    var lob = DoublesDrill(role: .baseline, feed: .lob)
    lob.move(to: lob.landing)
    for _ in 0..<178 { lob.tick(1/60) }
    XCTAssertGreaterThan(lob.partnerTarget.x, 0)
    lob.swing(across: 0.5, deep: 0.8)
    stepToContact(&lob)
    XCTAssertEqual(lob.hitter, 0)
  }

  func testMissedLobEndsRally() {
    var lob = DoublesDrill(role: .baseline, feed: .lob)
    stepToContact(&lob)
    XCTAssertEqual(lob.winner, 1)
    XCTAssertEqual(lob.contacts, 0)
  }
}
