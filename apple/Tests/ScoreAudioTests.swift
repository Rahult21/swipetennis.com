import AVFoundation
import XCTest
@testable import TennisCore

final class ScoreAudioTests: XCTestCase {
  private func check(_ clips: [String], file: StaticString = #filePath, line: UInt = #line) {
    let audio = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("SwipeTennis/Audio")
    XCTAssertFalse(clips.isEmpty, file:file, line:line)
    for clip in Set(clips) {
      let directory = clip.hasPrefix("score-") ? audio.appendingPathComponent(ScoreAudio.numericClipsFolder) : audio
      XCTAssertTrue(FileManager.default.fileExists(atPath:directory.appendingPathComponent(clip+".wav").path),
                    "Missing \(clip)", file:file, line:line)
    }
  }

  func testCommonNumericScoresUseCompleteTakesAndFinishesUseTheMatchFormat() {
    for first in 0...12 {
      for second in 0...12 {
        let clip = "score-\(first)-\(second)"
        XCTAssertEqual(ScoreAudio.numericScore(first,second),[clip])
        check([clip])
      }
    }
    var tie = PracticeScore(format:.tiebreak,firstServer:0)
    for _ in 0..<7 { tie.award(0) }
    let score = CourtScoreCall(tie)
    XCTAssertEqual(score.finishCue,"umpire-match-tiebreak-end")
    check(score.finishCue.map { [$0] } ?? [])
    for oneGame in [false,true] {
      var game = PracticeScore(format:.tennis,oneGame:oneGame)
      for _ in 0..<(oneGame ? 4 : 24) { game.award(0) }
      let finish = CourtScoreCall(game).finishCue
      XCTAssertEqual(finish, oneGame ? "umpire-match-game" : "umpire-match-set")
      check(finish.map { [$0] } ?? [])
    }
  }

  func testOfficialDrawSurvivesReplayAndBothWomenUseFemaleCalls() throws {
    let audio = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("SwipeTennis/Audio")
    for (index,person) in MatchOfficial.Person.allCases.enumerated() {
      for (kit,uniform) in MatchOfficial.Uniform.allCases.enumerated() {
        let session = UUID(uuid:(UInt8(index),UInt8(kit),0,0,0,0,0,0,0,0,0,0,0,0,0,0))
        let choice = MatchOfficial(session:session)
        XCTAssertEqual(choice,MatchOfficial(session:session))
        XCTAssertEqual(choice.person,person)
        XCTAssertEqual(choice.uniform,uniform)
        XCTAssertEqual(choice.voice,person == .man ? .man : .woman)
        let intro = choice.welcome("match-open-3")
        if person == .man {
          XCTAssertEqual(intro,"match-open-3")
        } else {
          XCTAssertEqual(intro,"umpire-good-luck-both")
          let clip = try AVAudioFile(forReading:audio.appendingPathComponent(intro+".wav"))
          XCTAssertEqual(Double(clip.length)/clip.processingFormat.sampleRate,choice.welcomeDuration,accuracy:0.001)
          for cue: RefereeCall in [.tossQuestion,.heads,.tails,.out,.loveAll,.doubleFault,.networkRestart] {
            XCTAssertEqual(cue.recording(for:choice.voice),cue.rawValue)
          }
        }
      }
    }
  }

  func testUmpireAndHandshakeRecordingsMatchTheOnCourtSpeaker() {
    let app = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("SwipeTennis")
    let calls: [RefereeCall] = [.tossQuestion,.heads,.tails]
    for cue in calls {
      let woman = cue.recording(for:.woman)
      let man = cue.recording(for:.man)
      XCTAssertNotEqual(woman,man)
      let resources = [app.appendingPathComponent(woman+".wav"),app.appendingPathComponent("Audio/"+woman+".wav")]
      XCTAssertTrue(resources.contains { FileManager.default.fileExists(atPath:$0.path) })
      check([man])
    }
    for greeting in MatchHandshake.Greeting.allCases {
      let woman = greeting.recording(for:.sara), man = greeting.recording(for:.raul)
      XCTAssertNotEqual(woman,man)
      check([woman,man])
    }
  }

  func testMatchVoiceBankContainsBothPlayerVoicesAndMatchesTheTimeline() throws {
    let bank = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("SwipeTennis/Audio/MatchVoices")
    func file(_ name: String) throws -> AVAudioFile {
      let audio = try AVAudioFile(forReading:bank.appendingPathComponent(name+".wav"))
      XCTAssertEqual(audio.fileFormat.sampleRate,24_000)
      XCTAssertEqual(audio.fileFormat.channelCount,1)
      XCTAssertGreaterThan(audio.length,0)
      return audio
    }
    XCTAssertEqual(MatchVoiceLines.openingCount,10)
    var longest: AVAudioFramePosition = 0
    for number in 1...MatchVoiceLines.openingCount {
      longest = max(longest,try file("match-open-\(number)").length)
    }
    XCTAssertEqual(Double(longest)/24_000,MatchVoiceLines.openingDuration)
    _ = try file("match-open-love-all")
    for pool in [MatchVoiceLines.winner,MatchVoiceLines.reply] {
      XCTAssertEqual(Set(pool.map(\.words)).count,10)
      for line in pool {
        XCTAssertEqual(try file(line.recording(for:.sara)).length,Int64(line.femaleFrames))
        XCTAssertEqual(try file(line.recording(for:.raul)).length,Int64(line.maleFrames))
      }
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
