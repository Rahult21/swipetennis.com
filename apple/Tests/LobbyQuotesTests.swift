import AVFoundation
import XCTest
@testable import TennisCore

final class LobbyQuotesTests: XCTestCase {
  func testLobbyMovesSurviveRelaunchesWithoutRepeatingAcrossRounds() throws {
    let suite = "LobbyMoves-" + UUID().uuidString
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    var last: LobbyMove?
    for _ in 0..<20 {
      var round = Set<LobbyMove>()
      for _ in LobbyMove.allCases {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let move = LobbyMove.next(in: defaults)
        XCTAssertNotEqual(move, last)
        round.insert(move)
        last = move
      }
      XCTAssertEqual(round, [.interview, .autograph, .racketTaps])
    }
  }

  func testEveryLobbyRecordingHasTimedMouthShapes() throws {
    let folder = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("SwipeTennis/Audio")
    XCTAssertEqual(LobbyPhonemes.lines.count,14)
    for voice in ["female","male"] {
      for n in 1...7 {
        let name = "lobby-\(voice)-\(n)"
        let file = try AVAudioFile(forReading:folder.appendingPathComponent(name+".wav"))
        let duration = Double(file.length)/file.processingFormat.sampleRate
        let track = try XCTUnwrap(LobbySpeechTrack(recording:name,duration:duration),name)
        XCTAssertNil(LobbySpeechTrack(recording:name,duration:duration+1))
        let frames = stride(from:0.0,to:duration,by:0.01).map { track.sample(at:$0,power:-12) }
        XCTAssertTrue(frames.contains { $0.jaw > 0.7 },name)
        XCTAssertTrue(frames.contains { $0.round > 0.5 },name)
        XCTAssertTrue(frames.contains { $0.jaw == 0 },name)
        XCTAssertTrue(frames.allSatisfy { (0...1).contains($0.jaw) && (0...1).contains($0.round) })
        XCTAssertEqual(track.sample(at:duration,power:-8).jaw,0)
      }
    }
  }

  func testClosuresAndVowelsHaveDifferentShapesAtEqualPower() throws {
    let track = try XCTUnwrap(LobbySpeechTrack(recording:"lobby-female-1",duration:6.54))
    // "I will ... controllable" — open AY, rounded W, closed B.
    XCTAssertGreaterThan(track.sample(at:0.06,power:-14).jaw,0.8)
    XCTAssertGreaterThan(track.sample(at:0.155,power:-14).round,0.9)
    XCTAssertEqual(track.sample(at:1.325,power:-14).jaw,0)
    XCTAssertEqual(track.sample(at:0.155,power:-65).round,0)
    let closed = LobbyExpression.sample(elapsed:7.2,mouth:track.sample(at:1.325,power:-14),afterLine:nil)
    XCTAssertTrue(closed.speaking)
    XCTAssertEqual(closed.jaw,0)
    XCTAssertEqual(closed.smile,0)
  }

  func testSpeechFollowsPowerAcrossActionLoopsAndSettlesOnce() {
    for t in [0.2,5.6,6.5,7.2,9.7] {
      let voiced = LobbyExpression.sample(elapsed:t,power:-16,afterLine:nil)
      let pause = LobbyExpression.sample(elapsed:t,power:-60,afterLine:nil)
      XCTAssertTrue(voiced.speaking)
      XCTAssertTrue(pause.speaking)
      XCTAssertGreaterThan(voiced.jaw,0.55)
      XCTAssertGreaterThan(voiced.round,0)
      XCTAssertEqual(pause.jaw,0)
      XCTAssertEqual(pause.smile,0)
    }
    let end = LobbyExpression.sample(elapsed:4,power:nil,afterLine:0.19)
    XCTAssertFalse(end.speaking)
    XCTAssertEqual(end.blink,1)
    XCTAssertEqual(end.jaw,0)
    let smile = LobbyExpression.sample(elapsed:5,power:nil,afterLine:0.95)
    XCTAssertEqual(smile.smile,1)
    XCTAssertEqual(smile.blink,0)
    XCTAssertEqual(LobbyExpression.sample(elapsed:9,power:nil,afterLine:4).smile,0)
  }

  func testIdleBlinksWithoutSpeech() {
    for t in [1.84,5.52,10.27,14.64] {
      let idle = LobbyExpression.sample(elapsed:t,power:nil,afterLine:nil)
      XCTAssertFalse(idle.speaking)
      XCTAssertEqual(idle.blink,1)
      XCTAssertEqual(idle.jaw,0)
      XCTAssertEqual(LobbyExpression.sample(elapsed:t+0.23,power:nil,afterLine:nil).blink,0)
    }
  }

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
