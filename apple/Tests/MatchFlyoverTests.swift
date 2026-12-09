import XCTest
import AVFoundation
import simd
@testable import TennisCore

final class MatchFlyoverTests: XCTestCase {
  func testIntroTimingAndIndividualRecord() {
    XCTAssertFalse(MatchFlyover.showsHeadToHead(at: 0))
    XCTAssertFalse(MatchFlyover.showsHeadToHead(at: 8.99))
    XCTAssertTrue(MatchFlyover.showsHeadToHead(at: 9))
    XCTAssertTrue(MatchFlyover.showsHeadToHead(at: 14.99))
    let row = MatchFlyover.Record.ranked(STRating(humanMatches: 13, wins: 8))
    XCTAssertEqual(row.wins, 8)
    XCTAssertEqual(row.losses, 5)
  }

  func testGroundsAndCamera() {
    XCTAssertEqual(MatchFlyover.courts.count,20)
    for a in MatchFlyover.courts {
      let d = a - MatchFlyover.center
      XCTAssertTrue(abs(d.x) >= 31 || abs(d.z) >= 49)
      for b in MatchFlyover.courts where a != b {
        XCTAssertTrue(abs(a.x-b.x) >= 18.5 || abs(a.z-b.z) >= 36)
      }
    }
    XCTAssertEqual(MatchFlyover.duration,15)
    for aspect: Float in [0.43,0.75,1.7] {
      let end = MatchFlyover.camera(seconds:15,aspect:aspect,reduceMotion:false)
      XCTAssertEqual(end.target,MatchFlyover.center)
      XCTAssertGreaterThan(end.eye.y,30)
      let still = MatchFlyover.camera(seconds:0,aspect:aspect,reduceMotion:true)
      XCTAssertEqual(still.eye,MatchFlyover.camera(seconds:15,aspect:aspect,reduceMotion:true).eye)
      var last = MatchFlyover.camera(seconds:0,aspect:aspect,reduceMotion:false)
      for frame in 1...900 {
        let next = MatchFlyover.camera(seconds:Double(frame)/60,aspect:aspect,reduceMotion:false)
        XCTAssertLessThan(simd_distance(last.eye,next.eye),0.5)
        last = next
      }
    }
  }

  func testMatchMusicDefaultsOnAndIsIndependentOfLobby() throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: "lobbyMusic")
    XCTAssertTrue(MatchFlyover.musicEnabled(in: defaults))
    defaults.set(false, forKey: MatchFlyover.musicKey)
    defaults.set(true, forKey: "lobbyMusic")
    XCTAssertFalse(MatchFlyover.musicEnabled(in: defaults))
    defaults.set(true, forKey: MatchFlyover.musicKey)
    XCTAssertTrue(MatchFlyover.musicEnabled(in: defaults))
  }

  func testArenaFinishesBeforeCoinToss() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let url = root.appendingPathComponent("SwipeTennis/Audio/\(MatchFlyover.soundtrack).wav")
    let audio = try AVAudioFile(forReading: url)
    let seconds = Double(audio.length) / audio.fileFormat.sampleRate
    XCTAssertGreaterThan(seconds, MatchFlyover.duration - 0.5)
    XCTAssertLessThanOrEqual(seconds, MatchFlyover.duration)
  }
}
