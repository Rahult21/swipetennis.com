import XCTest
@testable import TennisCore

final class ScoreAudioTests: XCTestCase {
  private func check(_ clips: [String], file: StaticString = #filePath, line: UInt = #line) {
    let audio = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("SwipeTennis/Audio")
    XCTAssertFalse(clips.isEmpty, file:file, line:line)
    for clip in Set(clips) {
      XCTAssertTrue(FileManager.default.fileExists(atPath:audio.appendingPathComponent(clip+".wav").path),
                    "Missing \(clip)", file:file, line:line)
    }
  }

  func testEveryOrdinaryScoreIsOneCompleteUmpirePhrase() {
    for server in 0...1 {
      for a in 0...3 {
        for b in 0...3 {
          var score = PracticeScore(format:.tennis,firstServer:server)
          for _ in 0..<a { score.award(0) }
          for _ in 0..<b { score.award(1) }
          let call = CourtScoreCall(score)
          let clips = ScoreAudio.score(call)
          XCTAssertEqual(clips.count,1)
          check(clips)
          check(call.words.flatMap(ScoreAudio.word))
          if call.deuce {
            XCTAssertEqual(clips,["umpire-deuce"])
            for side in 0...1 {
              var ad = score
              ad.award(side)
              let cues = ScoreAudio.score(CourtScoreCall(ad))
              XCTAssertEqual(cues,[side == server ? "umpire-advantage-server" : "umpire-advantage-receiver"])
              check(cues)
            }
          }
        }
      }
    }
  }

  func testExtendedScoresStayInTheSameVoiceBank() {
    var score = PracticeScore(format:.tiebreak,firstServer:0,tiebreakTarget:150)
    for _ in 1...120 {
      for side in 0...1 {
        score.award(side)
        check(ScoreAudio.score(CourtScoreCall(score)))
      }
    }
    XCTAssertEqual(ScoreAudio.score(CourtScoreCall(score)),["Count-one","Count-hundred","Count-20","umpire-all"])
    check(ScoreAudio.number(Int.max))
    var games = PracticeScore(format:.tennis)
    for _ in 0..<4 { games.award(1) }
    XCTAssertEqual(ScoreAudio.score(CourtScoreCall(games)),["umpire-games","umpire-one-love"])
  }

  func testManualScoringUsesTheSameCalls() {
    var match = TennisMatch(players:[.init(name:"A"),.init(name:"B")])
    for side in [0,1,0,0,1,1,0,1,1,1] {
      match.advance(side)
      check(ScoreAudio.manual(match))
    }
    match.tiebreak = TieBreak(isMatch:true,points:[23,23],firstServer:1)
    check(ScoreAudio.manual(match))
    match.winner = 1
    XCTAssertEqual(ScoreAudio.manual(match),["umpire-player-two","umpire-won-match"])
  }
}
