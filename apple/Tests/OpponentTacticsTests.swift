import XCTest
@testable import TennisCore

final class OpponentTacticsTests: XCTestCase {
  private func randomSource() -> () -> Double {
    var seed: UInt64 = 73
    return { seed = seed &* 6364136223846793005 &+ 1442695040888963407
      return Double(seed >> 11) / 9007199254740992.0 }
  }
  private func incoming(_ level: Difficulty) -> PracticeEngine {
    var engine = PracticeEngine(settings: .init(difficulty: level))
    engine.phase = .live
    engine.players[0].pos = Vec(x: 2, y: 24)
    engine.players[1].pos = Vec(x: 6, y: 1)
    engine.players[1].destination = engine.players[1].pos
    engine.launch(0, aim: Vec(x: 6, y: 1), kind: .cross)
    engine.flight!.contact = engine.players[1].pos
    engine.ball = engine.players[1].pos
    return engine
  }
  func testSpecialtyOpponentSelectionAndSaveRoundTrip() throws {
    XCTAssertEqual(AthleteSpecialty.allCases.count, 10)
    for style in AthleteSpecialty.allCases {
      let roster = AthleteModel.allCases.filter { $0.playStyle == style }
      XCTAssertEqual(roster.count, style == .shotmaker ? 5 : 2)
      XCTAssertEqual(roster.filter(\.isWoman).count, style == .shotmaker ? 2 : 1)
      for player in AthleteModel.allCases {
        let opponent = try XCTUnwrap(style.singlesOpponent(for: player))
        XCTAssertEqual(opponent.playStyle, style)
        if !player.isWoman { XCTAssertFalse(opponent.isWoman) }
      }
    }
    let selected = SavedPracticeMatch.quickPlay(owner: "test", name: "Kai",
      preferences: .init(surface: .clay), difficulty: .tough, player: .man, opponent: .emil)
    let engine = try JSONDecoder().decode(SavedPracticeMatch.self, from: JSONEncoder().encode(selected)).engine
    XCTAssertEqual(engine.athleteModel(1), .emil)
    XCTAssertEqual(engine.settings.opponentSpecialty, .bigServer)
    XCTAssertEqual(engine.settings.opponentName, "Emil")
    XCTAssertEqual(engine.settings.difficulty, .tough)
    XCTAssertEqual(engine.settings.surface, .clay)
  }

  func testServeAndVolleyRushesAfterLandingAndUsesOneDifficultySpecificMissRoll() {
    for (level, chance) in [(Difficulty.easy, 0.50), (.medium, 0.30), (.tough, 0.10)] {
      var serve = PracticeEngine(settings: .init(difficulty: level, style: .volley))
      serve.settings.opponentSpecialty = .serveAndVolley
      serve.phase = .live
      serve.launch(1, aim: Vec(x: 2.1, y: 17), kind: .cross, serve: true, signaturePlay: true)
      XCTAssertTrue(serve.attacking[1])
      XCTAssertGreaterThan(serve.players[1].destination.y, PracticeEngine.net - 3)
      let away = serve.players[1].pos.y
      for _ in 0..<170 { serve.updateFootwork(1/120) }
      XCTAssertGreaterThan(serve.players[1].pos.y, away + 1.5)

      for (roll, miss) in [(chance - 0.001, true), (chance, false), (chance + 0.001, false)] {
        var game = incoming(level)
        game.settings.opponentSpecialty = .serveAndVolley
        game.players[1].pos.y = PracticeEngine.net - 2
        game.players[1].destination = game.players[1].pos
        game.flight?.opponentReplyPrepared = true
        game.ball = game.players[1].pos
        game.returnBall(1, volley: true, random: { roll })
        XCTAssertEqual(game.flight?.fault != nil, miss, level.title)
      }
    }
  }

  func testEveryAvatarMixesItsSpecialtyWithRallyBalls() throws {
    for avatar in AthleteModel.allCases {
      let style = avatar.playStyle
      var signatureCount = 0
      for sample in 0..<100 {
        var game = incoming(.tough)
        game.settings.opponentSpecialty = style
        game.settings.avatarBot = avatar
        game.players[1].settled = 0.3
        game.settings.style = style.baseStyle
        game.playerModels = [.sara, avatar]
        let roll = (Double(sample)+0.5)/100
        if style == .serveAndVolley || style == .bigServer {
          game.phase = .ready
          game.start(random: { roll })
          if style == .bigServer {
            if game.servePreparation?.profile.speed == .high { signatureCount += 1 }
          } else {
            game.servePreparation?.tossElapsed = ServePreparation.tossDuration
            var first = true
            game.stepServe(1/120) {
              defer { first = false }
              return first ? 0.99 : roll
            }
            XCTAssertEqual(game.flight?.serve,true)
            XCTAssertNil(game.flight?.fault)
            if game.attacking[1] {
              XCTAssertGreaterThan(game.players[1].destination.y, PracticeEngine.net-3)
              signatureCount += 1
            }
          }
          continue
        }
        game.flight?.opponentReplyPrepared = true
        if style == .chipAndCharger { game.flight?.serve = true }
        if style == .allCourt { game.flight?.landing.y = 6 }
        game.returnBall(1, volley:false, random: { roll })
        let reply = try XCTUnwrap(game.flight)
        if style == .chipAndCharger {
          XCTAssertEqual(game.attacking[1],reply.kind == .slice && reply.fault == nil)
        }
        if style == .allCourt { XCTAssertEqual(game.attacking[1],roll < 0.6 && reply.fault == nil) }
        let depth = PracticeEngine.length - reply.landing.y
        let signature: Bool
        switch style {
        case .counterpuncher: signature = reply.landing.x > PracticeEngine.width/2
        case .allCourt: signature = game.attacking[1]
        case .chipAndCharger: signature = reply.kind == .slice && game.attacking[1]
        case .pusher: signature = depth >= 4
        case .junkballer: signature = [.lob,.slice,.drop].contains(reply.kind)
        case .shotmaker: signature = reply.kind == .line || reply.kind == .angle
        case .aggressiveBaseliner: signature = depth < 1.5 && reply.landing.x > PracticeEngine.width/2
        case .grinder: signature = depth < 2.9
        case .bigServer, .serveAndVolley: continue
        }
        if signature { signatureCount += 1 }
      }
      XCTAssertEqual(signatureCount,60,avatar.rawValue)
    }
  }

  func testLobsVaryInsideBothServiceBoxesAndClearTheNetAtLowerHeight() throws {
    for side in 0...1 {
      var game = incoming(.medium)
      game.settings.local = true
      var targets: [Vec] = []
      for _ in 0..<2 {
        for roll in [0.01, 0.01, 0.27, 0.52, 0.78] {
          game.players[side].pos = Vec(x: 4.1, y: side == 0 ? 22 : 1.77)
          game.players[side].destination = game.players[side].pos
          game.players[side].kind = .lob
          game.players[side].swipeDepth = 1
          game.players[side].aim = PracticeEngine.preset(side, .lob, game.players[side].pos)
          game.flight = nil
          game.launch(1-side, aim: game.players[side].pos, kind: .cross)
          let bounce = game.flight!.time(at: 0.8)
          game.flight?.elapsed = bounce
          game.flight?.contact = game.players[side].pos
          game.returnBall(side, volley: false, random: { roll })
          let lob = try XCTUnwrap(game.flight)
          XCTAssertEqual(lob.kind, .lob)
          XCTAssertNil(lob.fault)
          let depth = side == 0 ? lob.landing.y : PracticeEngine.length - lob.landing.y
          XCTAssertTrue((ServeGeometry.serviceLine..<PracticeEngine.net).contains(depth))
          XCTAssertLessThan(abs(lob.landing.x - PracticeEngine.width / 2), 1.5)
          XCTAssertNotEqual(lob.landing, targets.last)
          targets.append(lob.landing)
          let heights = (0...80).map { lob.altitude(at: Double($0) / 100) }
          XCTAssertLessThan(heights.max()!, 3.5)
          let atNet = 0.8 * (PracticeEngine.net - lob.launchPosition.y) / (lob.landing.y - lob.launchPosition.y)
          XCTAssertGreaterThan(lob.altitude(at: atNet), 1.0)
        }
      }
      let unique = targets.enumerated().filter { index, point in !targets.prefix(index).contains(point) }
      XCTAssertEqual(unique.count, 5)
    }
  }

  func testShortBallAndGoldUseBounceDepthOnBothCourtEnds() {
    for side in 0...1 {
      for depth in [4.99, 5.0, 5.01, 8] {
        var engine = incoming(.easy)
        engine.launch(1-side, aim: Vec(x: 3, y: side == 0 ? 23.77-depth : depth), kind: .cross)
        engine.players[side].pos.y = side == 0 ? 14 : 9 // Near-net intercept cannot redefine a deep ball.
        XCTAssertEqual(engine.showsGoldenContact(side), depth >= 5)
        if side == 0 { XCTAssertEqual(engine.coach.receiving?.shortBall, depth >= 5) }
        engine.flight!.serve = true
        XCTAssertFalse(engine.showsGoldenContact(side))
        engine.flight!.serve = false; engine.flight!.fault = "net"
        XCTAssertFalse(engine.showsGoldenContact(side))
      }
    }
  }
  func testBaselineShortBallsHaveRequestedAveragesAndNonRepeatingIntervals() {
    for level in Difficulty.allCases {
      let random = randomSource()
      var shorts = 0, clean = 0, since = 0
      var intervals = Set<Int>()
      var engine = incoming(level)
      for _ in 0..<6000 {
        engine.phase = .live
        engine.launch(0, aim: Vec(x: 6, y: 1), kind: .cross)
        engine.flight!.contact = engine.players[1].pos
        engine.returnBall(1, volley: false, random: random)
        guard engine.flight?.fault == nil else { continue }
        clean += 1; since += 1
        if engine.showsGoldenContact(0) {
          shorts += 1; intervals.insert(since); since = 0
          XCTAssertGreaterThanOrEqual(23.77-engine.flight!.landing.y, 5)
        }
      }
      XCTAssertEqual(Double(shorts)/Double(clean), level.shortBallChance, accuracy: 0.025)
      XCTAssertGreaterThan(intervals.count, 5)
    }
  }
  func testApproachReplyRatesAreRandomAndScaleWithDifficulty() {
    for level in Difficulty.allCases {
      let random = randomSource()
      var counts: [ApproachReply: Int] = [:]
      for _ in 0..<15000 { counts[level.approachReply(random: random), default: 0] += 1 }
      let challenge = Double((counts[.lob] ?? 0) + (counts[.passing] ?? 0))/15000
      let misses = Double(counts[.miss] ?? 0)/15000
      XCTAssertEqual(challenge, level == .easy ? 0 : level == .medium ? 0.5 : 0.75, accuracy: 0.02)
      XCTAssertEqual(misses, level == .easy ? 1/3 : level == .medium ? 0.15 : 0.05, accuracy: 0.02)
      if level != .easy { XCTAssertGreaterThan(counts[.lob] ?? 0, 0); XCTAssertGreaterThan(counts[.passing] ?? 0, 0) }
    }
  }
  func testApproachOverridesOldErrorOnceAndProducesActualLobPassOrSoftFeed() {
    for (level, roll, reply) in [(Difficulty.easy, 0.8, ApproachReply.volley),
      (.medium, 0.6, .lob), (.tough, 0.9, .passing)] {
      var engine = incoming(level)
      engine.flight!.opponentReplyPrepared = true
      engine.flight!.opponentError = .unreachable
      engine.flight!.missedChaseTarget = Vec(x: 4, y: 1)
      engine.followShot(0)
      engine.prepareOpponentReply(random: { roll })
      XCTAssertEqual(engine.flight?.approachReply, reply)
      XCTAssertNil(engine.flight?.opponentError)
      XCTAssertNil(engine.flight?.missedChaseTarget)
      for _ in 0..<10 { engine.prepareOpponentReply(random: { 0 }) }
      XCTAssertEqual(engine.flight?.approachReply, reply)
      engine.returnBall(1, volley: false, random: { 0.5 })
      XCTAssertNil(engine.flight?.fault)
      XCTAssertEqual(engine.flight?.hitter, 1)
      if reply == .volley { XCTAssertTrue((64...81).contains(engine.flight!.launchSpeedKPH)); XCTAssertLessThan(engine.flight!.loft, 1) }
      if reply == .lob {
        XCTAssertEqual(engine.flight?.kind, .lob)
        XCTAssertGreaterThan(engine.flight!.landing.y, PracticeEngine.net)
        XCTAssertLessThan(engine.flight!.landing.y, PracticeEngine.length - ServeGeometry.serviceLine)
      }
      if reply == .passing { XCTAssertGreaterThan(engine.flight!.landing.x, 7); XCTAssertLessThan(engine.flight!.loft, 1) }
    }
  }
  func testPressureMissTypesRemainVariedAndCannotBeRerolledEachFrame() {
    var errors = Set<OpponentError>()
    for roll in [0.01, 0.3, 0.6, 0.95] {
      var engine = incoming(.easy)
      engine.players[1].pos = Vec(x: 1, y: 1)
      engine.followShot(0)
      var draws = 0
      engine.prepareOpponentReply(random: { draws += 1; return draws == 1 ? 0.1 : roll })
      errors.insert(engine.flight!.opponentError!)
      for _ in 0..<20 { engine.prepareOpponentReply(random: { XCTFail("Reply rerolled"); return 0.9 }) }
      if engine.flight?.opponentError == .unreachable { XCTAssertNotNil(engine.flight?.missedChaseTarget) }
    }
    XCTAssertEqual(errors, Set(OpponentError.allCases))
  }
  func testPointReasonsExplainEveryAwardAndKeepRecoveryFailureSpecific() throws {
    for rule in CoachRule.allCases {
      for success in [true,false] {
        let event = CoachEvent(rule: rule, opportunity: 1, success: success)
        XCTAssertFalse(event.reason.isEmpty)
        XCTAssertEqual(event.points, success ? 2 : -1)
      }
    }
    var coach = Coachability()
    coach.recovery = CoachRecovery(white: .zero, from: .zero, reachedWhite: true, receivedReply: true)
    coach.finishPoint(award: .point, winner: 1, format: .tennis, time: 1)
    XCTAssertTrue(try XCTUnwrap(coach.events.last).reason.contains("missed the split at the far bounce"))
    let restored = try JSONDecoder().decode(CoachPointRecord.self, from: JSONEncoder().encode(coach.records[0]))
    XCTAssertEqual(restored.events[0].reason, coach.events[0].reason)
  }
}
