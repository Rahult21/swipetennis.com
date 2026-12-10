import XCTest

@testable import TennisCore

final class PracticeDifficultyTests: XCTestCase {
  func testNamedOpponentDifficultyControlsGameplayAndSurvivesSaving() throws {
    XCTAssertEqual(Set(AvatarBotProfile.roster.map(\.avatar).filter { !$0.isWoman }),
                   Set(AthleteModel.allCases.filter { !$0.isWoman }))
    let women = AvatarBotProfile.roster.filter { $0.avatar.isWoman }
    XCTAssertEqual(Set(women.filter { $0.level == .easy }.map(\.avatar)), [.woman, .sylvie, .mara, .bea])
    XCTAssertEqual(Set(women.filter { $0.level == .medium }.map(\.avatar)), [.zuri, .etta, .faye, .lina])
    func settings(for avatar: AthleteModel) throws -> PracticeSettings {
      let profile = try XCTUnwrap(AvatarBotProfile.roster.first { $0.avatar == avatar })
      let player: AthleteModel = avatar.isWoman ? .man : .woman
      let match = SavedPracticeMatch.quickPlay(owner: "player", name: "Player", preferences: .init(),
                                               player: player, opponent: avatar, profile: profile)
      XCTAssertEqual(match.engine.playerModels, [player, avatar])
      let data = try JSONEncoder().encode(match.engine.settings)
      return try JSONDecoder().decode(PracticeSettings.self, from: data)
    }
    let paes = try settings(for: .midnightBlue)
    let emil = try settings(for: .emil)
    let raul = try settings(for: .raul)
    let theo = try settings(for: .man)
    XCTAssertEqual(paes.opponentName, "Paes")
    XCTAssertEqual(raul.botST, 8.5)
    XCTAssertEqual(raul.avatarBot, .raul)
    XCTAssertEqual(theo.opponentSpecialty, .serveAndVolley)
    XCTAssertGreaterThan(raul.opponentRunSpeed(), emil.opponentRunSpeed())
    XCTAssertGreaterThan(emil.opponentRunSpeed(), paes.opponentRunSpeed())
    XCTAssertLessThan(raul.botReaction, emil.botReaction)
    XCTAssertLessThan(emil.botReaction, paes.botReaction)
    XCTAssertLessThan(raul.backhandError(pressured: true), emil.backhandError(pressured: true))
    XCTAssertLessThan(emil.backhandError(pressured: true), paes.backhandError(pressured: true))
    XCTAssertGreaterThan(raul.botErrorInterval.lowerBound, emil.botErrorInterval.upperBound)
    XCTAssertGreaterThan(raul.botDropReturnGroup ?? 0, emil.botDropReturnGroup ?? 0)
    let asha = try settings(for: .woman)
    let etta = try settings(for: .etta)
    XCTAssertEqual(asha.botST, 3.0)
    XCTAssertEqual(etta.botST, 5.4)
    XCTAssertEqual(etta.opponentSpecialty, .serveAndVolley)
    XCTAssertLessThan(etta.botReaction, asha.botReaction)
    XCTAssertLessThan(etta.botErrorScale, asha.botErrorScale)
  }

  private func incomingBall(
    _ engine: inout PracticeEngine, receiver: Int = 1, x: Double = 2,
    balanced: Bool = true
  ) {
    let contact = Vec(x: x, y: receiver == 1 ? 1 : PracticeEngine.length - 1)
    engine.phase = .live
    engine.players[receiver].pos = contact
    engine.players[receiver].destination = contact
    engine.players[receiver].velocity = balanced ? .zero : Vec(x: 4, y: 0)
    engine.players[receiver].settled = balanced ? 0.25 : 0
    engine.ball = contact
    engine.flight = BallFlight(
      from: Vec(x: 4, y: receiver == 1 ? 23 : 1), landing: contact, contact: contact,
      duration: 2, hitter: 1 - receiver, fault: nil, explanation: "", loft: 1)
  }

  func testRecoveryMirrorsTheOpponentAndKeepsBaselineSeparation() {
    let center = PracticeEngine.width / 2
    for side in 0...1 {
      for x in [-0.5, 0, 2, center, 6, PracticeEngine.width, 9] {
        for depth in [-2.5, 0.0, 1.0] {
          let opponent = Vec(x: x, y: side == 0 ? depth : PracticeEngine.length-depth)
          let destination = PracticeEngine.recovery(side, opponent)
          let outside = side == 0 ? destination.y > PracticeEngine.length : destination.y < 0
          XCTAssertEqual(outside, depth >= 0)
          XCTAssertLessThanOrEqual(abs(destination.x-center), 0.9144 + 0.000001)
          XCTAssertEqual(destination.distance(to:opponent), PracticeEngine.length + 4*0.3048, accuracy:0.000001)
          if x < center { XCTAssertGreaterThan(destination.x, center) }
          if x > center { XCTAssertLessThan(destination.x, center) }
          if x == center { XCTAssertEqual(destination.x, center) }
        }
      }
      let nearby = PracticeEngine.recovery(side, Vec(x: center + 0.3, y: 12))
      XCTAssertEqual(nearby.x, center - 0.3, accuracy: 0.000001)
      let wide = PracticeEngine.recovery(side, Vec(x: 0, y: 12))
      XCTAssertEqual(abs(wide.x-center), 0.9144, accuracy: 0.000001)
    }
  }

  func testRecoverControlUsesBaselineGuideLocation() {
    var engine = PracticeEngine(settings: PracticeSettings())
    incomingBall(&engine, x: 7)
    engine.recover(0)
    XCTAssertEqual(engine.players[0].destination, PracticeEngine.recovery(0, engine.players[1].pos))
    XCTAssertEqual(
      engine.players[0].destination.x, PracticeEngine.width / 2 - 0.9144, accuracy: 0.000001)
  }

  func testWhiteTracksOpponentUntilThePlayerCommitsToRecovery() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      let center = PracticeEngine.width/2
      func atDepth(_ depth: Double) -> Vec {
        Vec(x: center, y: side == 0 ? depth : PracticeEngine.length-depth)
      }
      game.players[1-side].pos = atDepth(0)
      game.launch(side, aim: atDepth(2), kind: .cross)
      for depth in [-3.5, -0.75, 0, 0.5, 2.77] {
        game.players[1-side].pos = atDepth(depth)
        game.players[1-side].destination = atDepth(depth)
        game.updateFootwork(1/120)
        let white = try XCTUnwrap(game.recoveryGuide(side))
        let expectedDepth = PracticeEngine.length + (depth < 0 ? min(-0.08, depth + 4*0.3048) : depth + 4*0.3048)
        XCTAssertEqual(white.y, atDepth(expectedDepth).y, accuracy: 0.000001)
        if side == 0 {
          game.updateCoachRecovery()
          XCTAssertEqual(game.coach.recovery?.white, white)
        }
      }
      let manual = atDepth(PracticeEngine.length-2)
      game.move(side,to:manual)
      game.updateFootwork(1/120)
      XCTAssertEqual(game.players[side].destination, manual)

      game.recover(side)
      let fixedDestination = game.players[side].destination
      for depth in [2.77, 4, 10, PracticeEngine.net, 2] {
        let opponent = atDepth(depth)
        game.players[1-side].pos = opponent
        game.players[1-side].destination = opponent
        game.updateFootwork(1/120)
        let white = try XCTUnwrap(game.recoveryGuide(side))
        XCTAssertEqual(white, fixedDestination)
        XCTAssertEqual(game.players[side].destination, fixedDestination)
      }
      let wideAtNet = Vec(x: 0, y: PracticeEngine.net)
      let wideRecovery = PracticeEngine.recovery(side, wideAtNet)
      XCTAssertEqual(wideRecovery.x, center + 0.9144, accuracy: 0.000001)
      XCTAssertEqual(wideRecovery.y, PracticeEngine.own(side,atDepth(2*PracticeEngine.net+10)).y, accuracy: 0.000001)
    }
  }

  func testWhiteRespectsTheAvailableDepthAndExactSeparationWhenPossible() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      let baseline = side == 0 ? PracticeEngine.length : 0
      let sign = side == 0 ? 1.0 : -1.0
      game.launch(side, aim: Vec(x: 2, y: PracticeEngine.net - sign * 3), kind: .cross)
      for depth in [-4.0, -1.6, 0.0, 2.0] {
        game.players[1-side].pos = Vec(x: 2, y: side == 0 ? depth : PracticeEngine.length - depth)
        game.players[1-side].velocity = Vec(x: 5, y: 0)
        let target = try XCTUnwrap(game.recoveryGuide(side))
        XCTAssertEqual(target.x, PracticeEngine.width / 2 + 0.9144, accuracy: 0.000001)
        let separation = target.distance(to: game.players[1-side].pos)
        XCTAssertEqual(separation, PracticeEngine.length + 4*0.3048, accuracy: 0.000001)
        XCTAssertEqual((target.y-baseline)*sign > 0, depth >= 0)
        game.recover(side)
        XCTAssertEqual(game.players[side].destination, target)
        game.move(side,to:game.players[side].pos)
      }
    }
  }

  func testWhiteUsesTheOpponentsLastHittingPositionOnBothEnds() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      let strike = Vec(x: 1, y: side == 0 ? -1.5 : PracticeEngine.length + 1.5)
      game.players[1-side].pos = strike
      game.launch(1-side, aim: game.players[side].pos, kind: .cross)
      game.players[1-side].pos.x = 7
      game.launch(side, aim: strike, kind: .cross)
      XCTAssertEqual(try XCTUnwrap(game.recoveryGuide(side)), PracticeEngine.recovery(side, strike))
      let redirected = Vec(x: 7, y: side == 0 ? 1.8 : PracticeEngine.length - 1.8)
      game.launch(side, aim: redirected, kind: .line)
      let white = try XCTUnwrap(game.recoveryGuide(side))
      XCTAssertLessThan(white.x, PracticeEngine.width/2)
      XCTAssertLessThan((white.y - (side == 0 ? PracticeEngine.length : 0)) * (side == 0 ? 1 : -1), 0)
    }
  }

  func testEasyAvatarSchedulesAtMostOneServeReturnErrorAndOneLapsePerEightRallyShots() throws {
    let profile = try XCTUnwrap(AvatarBotProfile.roster.first { $0.avatar == .remy })
    var settings = PracticeSettings(scoring: .tiebreak)
    profile.apply(to: &settings)
    var game = PracticeEngine(settings: settings)
    var errors: [Int] = []
    for shot in 1...32 {
      incomingBall(&game)
      game.returnBall(1, volley: false, random: { 0 })
      if game.flight?.fault != nil { errors.append(shot) }
    }
    XCTAssertEqual(errors, [8,16,24,32])
    var serveMisses = 0
    for _ in 1...14 {
      incomingBall(&game)
      game.flight?.serve = true
      game.returnBall(1, volley: false, random: { 0 })
      if game.flight?.fault != nil { serveMisses += 1 }
    }
    XCTAssertEqual(serveMisses, 1)
  }

  func testWellTimedAvatarDrivesReachTheOppositeEndAtEachDifficultyPace() throws {
    for (difficulty, seconds) in [(Difficulty.easy,1.4), (.medium,1.3), (.tough,1.2)] {
      var settings = PracticeSettings(difficulty: difficulty, surface: .hard)
      settings.avatarBot = .ellis
      var game = PracticeEngine(settings: settings)
      game.phase = .live
      game.launch(0, aim:Vec(x:4, y:2), kind:.cross)
      let incoming = try XCTUnwrap(game.flight)
      game.flight?.elapsed = incoming.time(at:1)
      game.ball = incoming.worldBall(at:1).courtPosition
      game.players[1].pos = incoming.contact
      game.players[1].settled = 0.25
      game.returnBall(1, volley:false, random:{ 0.99 })
      let drive = try XCTUnwrap(game.flight)
      let window = try XCTUnwrap(BallContactWindow.groundstroke(flight:drive,player:drive.contact))
      XCTAssertEqual(drive.time(at:window.entry), seconds, accuracy:0.055, difficulty.title)
    }
  }

  func testEasyAlwaysAimsCrosscourtAcrossAllStylesAndOpponentPositions() {
    for style in BotStyle.allCases {
      var engine = PracticeEngine(settings: PracticeSettings(difficulty: .easy, style: style))
      for botX in [1.0, 3, 5, 7] {
        for humanX in [1.0, 7] {
          incomingBall(&engine, x: botX)
          engine.players[0].pos.x = humanX
          engine.players[1].aim = Vec(x: botX, y: 23)  // A same-side aim must not override Easy.
          engine.players[1].kind = .line
          engine.returnBall(1, volley: false, random: { 0.99 })
          let flight = engine.flight!
          XCTAssertLessThan((flight.from.x - 4.115) * (flight.landing.x - 4.115), 0)
          XCTAssertLessThan(flight.loft, 2)  // Retriever still sends a crosscourt drive, not a lob.
        }
      }
    }
  }

  func testDifficultyLapseScheduleCarriesAcrossPointsIndependentlyOfPlacementRolls() {
    for difficulty in Difficulty.allCases {
      for roll in [0.0, 0.49, 0.999] {
        var engine = PracticeEngine(settings: .init(difficulty: difficulty))
        let range = difficulty.errorInterval
        let expected = range.lowerBound + Int(roll * Double(range.count))
        for attempt in 1...(expected * 3) {
          incomingBall(&engine)
          engine.prepareOpponentReply(random: { roll })
          XCTAssertEqual(engine.flight?.opponentError != nil, attempt.isMultiple(of: expected))
          engine.returnBall(1, volley: false, random: { 0.9 })
          XCTAssertEqual(engine.flight?.fault != nil, attempt.isMultiple(of: expected),
            "An accurate placement roll still respects a scheduled forced error")
          engine.phase = .point
          engine.startRally() // Points and opening serves do not reset or consume the interval.
        }
      }
    }
  }

  func testAllScheduledErrorsAndIntervalsAreRandomized() {
    var seed: UInt64 = 57
    func random() -> Double {
      seed = seed &* 6364136223846793005 &+ 1442695040888963407
      return Double(seed >> 11) / Double(UInt64.max >> 11)
    }
    for difficulty in Difficulty.allCases {
      var plan = OpponentErrors()
      var seen: Set<String> = []
      var intervals: Set<Int> = []
      var sinceError = 0
      for _ in 0..<3000 {
        sinceError += 1
        if let fault = plan.next(difficulty: difficulty, canMissByFootwork: true, random: random) {
          XCTAssertTrue(difficulty.errorInterval.contains(sinceError))
          intervals.insert(sinceError)
          seen.insert(fault.rawValue)
          sinceError = 0
        }
      }
      XCTAssertEqual(seen, Set(OpponentError.allCases.map(\.rawValue)))
      XCTAssertEqual(intervals, Set(difficulty.errorInterval))
    }
  }

  func testNetWideAndLongErrorsAwardExactlyOnePoint() {
    for (roll, fault) in [(0.0, "net"), (0.4, "wide"), (0.99, "long")] {
      var engine = PracticeEngine(settings: .init())
      for _ in 0..<3 {
        incomingBall(&engine)
        engine.returnBall(1, volley: false, random: { 0 })
      }
      incomingBall(&engine)
      engine.prepareOpponentReply(random: { roll })
      engine.returnBall(1, volley: false, random: { 0 })
      XCTAssertEqual(engine.flight?.fault, fault)
      XCTAssertEqual(engine.contactGuide(0) == nil, fault == "net")
      XCTAssertNil(engine.contactWindow(0))
      for _ in 0..<500 { engine.step(1 / 120, random: { 0 }) }
      XCTAssertEqual(engine.scoring.points, [1, 0])
      XCTAssertEqual(engine.phase, .point)
    }
  }

  func testMissedChaseKeepsARealGapAndHasNoFakeReturn() {
    var engine = PracticeEngine(settings: .init())
    for _ in 0..<3 {
      incomingBall(&engine)
      engine.returnBall(1, volley: false, random: { 0 })
    }
    incomingBall(&engine, x: 7)
    engine.players[1].pos = Vec(x: 1, y: 1)
    engine.players[1].destination = engine.players[1].pos
    let serial = engine.contactSerial
    engine.step(1 / 120, random: { 0.6 })
    XCTAssertEqual(engine.flight?.opponentError, .unreachable)
    XCTAssertNil(engine.contactWindow(1))
    XCTAssertNil(engine.flight?.fault)
    for _ in 0..<400 { engine.step(1 / 120, random: { 0.6 }) }
    XCTAssertGreaterThan(engine.players[1].pos.distance(to: engine.flight!.contact), 1.35)
    XCTAssertEqual(engine.contactSerial, serial)
    XCTAssertEqual(engine.scoring.points, [1, 0])
    XCTAssertEqual(engine.feedback.reason, "Opponent didn't reach the ball in time.")
  }

  func testRepeatedFramesOnlyCountOneReturnOpportunityAndApproachControlsFeed() {
    var engine = PracticeEngine(settings: .init())
    incomingBall(&engine)
    for _ in 0..<10 { engine.prepareOpponentReply(random: { 0 }) }
    XCTAssertEqual(engine.opponentErrors.remaining, 3)
    incomingBall(&engine)
    engine.flight!.trainingApproach = true
    engine.followShot(0)
    engine.returnBall(1, volley: false, random: { 0.99 })
    XCTAssertTrue(engine.flight!.trainingReply)
    XCTAssertNil(engine.flight!.fault)
    XCTAssertEqual(engine.opponentErrors.remaining, 3)
    incomingBall(&engine)
    engine.flight!.fault = "long"
    engine.prepareOpponentReply(random: { 0 })
    XCTAssertEqual(engine.opponentErrors.remaining, 3)
  }

  func testScheduledErrorsDoNotApplyToHumanOrLocalOpponent() {
    for (local, side) in [(false, 0), (true, 1)] {
      var engine = PracticeEngine(settings: PracticeSettings(local: local))
      for _ in 0..<8 {
        incomingBall(&engine, receiver: side)
        engine.returnBall(side, volley: false, random: { 0.99 })
        XCTAssertNil(engine.flight?.fault)
      }
    }
  }

}

extension PracticeDifficultyTests {
  func testAvatarUpsetsTaperAndRetainTheNamedProfile() throws {
    let tomas = try XCTUnwrap(AvatarBotProfile.roster.first { $0.avatar == .tomas })
    let first = tomas.applyingUpsetLosses(1)
    let second = tomas.applyingUpsetLosses(2)
    let capped = tomas.applyingUpsetLosses(1000)
    XCTAssertEqual(first.capabilities.error, 0.930, accuracy: 0.000001)
    XCTAssertEqual(second.capabilities.error, 0.903, accuracy: 0.000001)
    XCTAssertEqual(capped.capabilities.error, 0.840, accuracy: 0.000001)
    XCTAssertEqual(second.capabilities.run-first.capabilities.run,
                   (first.capabilities.run-tomas.capabilities.run)*0.90, accuracy: 0.000001)
    XCTAssertEqual(second.capabilities.risk, tomas.capabilities.risk)
    let established = STRating(points: 4, humanMatches: 5, verifiedOpponents: 3)
    let match = SavedPracticeMatch.quickPlay(owner: "test", name: "Player", preferences: .init(),
                                             opponent: .tomas, profile: second, playerRating: established)
    let decoded = try JSONDecoder().decode(PracticeSettings.self, from: JSONEncoder().encode(match.engine.settings))
    XCTAssertEqual(decoded.avatarMatchPlayerSTR, 4)
    XCTAssertEqual(decoded.botCapabilities, second.capabilities)
    XCTAssertEqual(decoded.style, match.engine.settings.style)
    let tentative = SavedPracticeMatch.quickPlay(owner: "test", name: "Player", preferences: .init(),
                                                 opponent: .tomas, profile: tomas, playerRating: STRating())
    XCTAssertNil(tentative.engine.settings.avatarMatchPlayerSTR)
  }

  func testAvatarBaselinesThroughSeededTiebreaksAndRallyReturns() throws {
    func returns(_ profile: AvatarBotProfile) -> Int {
      var game = PracticeEngine(settings: .init(surface: .hard, scoring: .tiebreak))
      profile.apply(to: &game.settings)
      game.playerModels = [.iconPlayer, profile.avatar]
      var rng = AvatarDryRunRandom(state: 1)
      var misses = 0
      for _ in 0..<4_000 {
        incomingBall(&game)
        game.prepareOpponentReply(random: { rng.next() })
        if game.flight?.opponentError != nil { misses += 1 }
      }
      return misses
    }

    let seedsPerSurface = ProcessInfo.processInfo.environment["SWIPETENNIS_AVATAR_DRY_RUN"] == "1" ? 8 : 2
    var points: [CupLevel: [Int]] = [:]
    var missCounts: [CupLevel: [Int]] = [:]
    for profile in AvatarBotProfile.roster {
      let lower = returns(profile)
      let stronger = returns(profile.applyingUpsetLosses(1))
      XCTAssertLessThan(stronger, lower, profile.avatar.displayName)
      missCounts[profile.level, default: []].append(lower)

      var result = [0, 0, 0]
      for surface in CourtSurface.allCases {
        for seed in 1...seedsPerSurface {
          var rng = AvatarDryRunRandom(state: UInt64(seed))
          var settings = PracticeSettings(surface: surface, allCourtTraining: false, scoring: .tiebreak)
          profile.apply(to: &settings)
          var game = PracticeEngine(settings: settings)
          game.playerModels = [.iconPlayer, profile.avatar]
          for _ in 0..<45_000 {
            if game.scoring.winner != nil { break }
            if game.phase == .ready || game.phase == .point { game.start(random: { rng.next() }) }
            if game.phase == .serving && game.humanServing {
              game.requestServe(0)
              game.swingAtTestToss(0)
            }
            if let flight = game.flight, game.phase == .live, !game.isResolvingPoint {
              if flight.hitter == 1 {
                game.move(0, to: flight.contact)
                game.choose(0, seed % 2 == 0 ? .line : .cross)
              } else {
                game.recover(0)
              }
            }
            game.step(1 / 60, random: { rng.next() })
          }
          guard let winner = game.scoring.winner else { XCTFail("Unfinished dry tiebreak"); continue }
          result[0] += game.scoring.points[1]
          result[1] += game.scoring.points.reduce(0, +)
          result[2] += winner
        }
      }
      print("Avatar dry run: \(profile.avatar.displayName), \(profile.level.rawValue), bot points \(result[0])/\(result[1]), bot wins \(result[2])/\(seedsPerSurface * CourtSurface.allCases.count), scheduled misses \(lower)/4000 → \(stronger)/4000")
      points[profile.level, default: [0,0,0]] = zip(points[profile.level, default: [0,0,0]], result).map(+)
    }
    let easyMisses = try XCTUnwrap(missCounts[.easy])
    let mediumMisses = try XCTUnwrap(missCounts[.medium])
    let hardMisses = try XCTUnwrap(missCounts[.hard])
    XCTAssertGreaterThan(easyMisses.min()!, mediumMisses.max()!)
    XCTAssertGreaterThan(mediumMisses.min()!, hardMisses.max()!)
    let shares = try CupLevel.allCases.map { level in
      let total = try XCTUnwrap(points[level])
      print("Avatar tier dry run: \(level.rawValue) \(total)")
      return Double(total[0]) / Double(total[1])
    }
    XCTAssertLessThan(shares[0], shares[1])
    XCTAssertLessThan(shares[1], shares[2])
  }
}

private struct AvatarDryRunRandom {
  var state: UInt64

  mutating func next() -> Double {
    state = state &* 6364136223846793005 &+ 1442695040888963407
    return Double(state >> 11) / 9_007_199_254_740_992
  }
}
