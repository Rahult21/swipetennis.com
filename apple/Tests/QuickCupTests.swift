import XCTest
@testable import TennisCore

final class QuickCupTests: XCTestCase {
  func testFullCupSwipeTowardYellowQueuesTheReturn() throws {
    let feet = Vec(x: 3, y: 22)
    let yellow = Vec(x: 3, y: 19)
    let guide = MovementGuide(kind: .receive, from: feet, to: yellow)
    for length in [12.0, 55.0] {
      var gesture = PracticeGesture(side: 0, intent: .rally, movementEpoch: 4, shotEpoch: 4,
        targetGuide: guide, movementOrigin: feet, isLiveCup: true)
      XCTAssertNil(gesture.update(at: feet, screenPoint: .zero, timestamp: 0))
      let action = try XCTUnwrap(gesture.update(at: yellow, screenPoint: Vec(x: 0, y: -length),
        ended: true, timestamp: 0.12))
      XCTAssertEqual(action, length < 24 ? .guidedMove(.receive) : .shotSwipe(Vec(x: 0, y: -length)))
    }
  }

  func testLiveCupLateBodyBallsApproachesAndServeReturnsBlockShortOnEitherEnd() throws {
    for receiver in 0...1 {
      for (depth, serve) in [(22.0, false), (16.0, false), (18.0, true)] {
        let sign = receiver == 0 ? 1.0 : -1.0
        let bounce = receiver == 0 ? depth : PracticeEngine.length - depth
        var game = PracticeEngine(settings: .init(local: true, scoring: .tiebreak))
        game.settings.tournament = true
        game.phase = .live
        var flight = BallFlight(from: Vec(x: 3, y: receiver == 0 ? 1 : 22.77),
          landing: Vec(x: 3, y: bounce), contact: Vec(x: 3, y: bounce + 2 * sign),
          duration: 2.2, hitter: 1 - receiver, fault: nil, explanation: "", loft: 1)
        flight.serve = serve
        flight.expectedContactTime = flight.time(at: 0.9)
        flight.elapsed = flight.time(at: 0.93)
        game.flight = flight
        game.ball = flight.position
        game.players[receiver].pos = flight.position
        game.players[receiver].destination = flight.position

        CupInput(kind: "swipe", point: Vec(x: 10, y: -60), shotEpoch: -1).apply(to: &game, side: receiver)
        XCTAssertNil(game.flight?.swipeFinishedAt)
        CupInput(kind: "swipe", point: Vec(x: 10, y: -60), shotEpoch: game.contactSerial)
          .apply(to: &game, side: receiver)
        game.step(PointReplay.tick, interactiveRally: true, random: { 0 })
        let reply = try XCTUnwrap(game.flight)
        XCTAssertEqual(reply.hitter, receiver, "receiver \(receiver), depth \(depth), serve \(serve)")
        XCTAssertNil(reply.fault)
        XCTAssertEqual(game.feedback.title, "Late contact. Short reply.")
        XCTAssertTrue(PracticeEngine.isShortBall(reply, receiving: 1 - receiver))
      }
    }
  }

  func testGuestSwipeTimingCompensationIsBoundToTheCurrentFlight() throws {
    var game = PracticeEngine(settings: .init(local: true, scoring: .tiebreak))
    game.settings.tournament = true
    game.phase = .live
    game.launch(0, aim: Vec(x: 3, y: 2), kind: .cross)
    let elapsed = try XCTUnwrap(game.flight).time(at: 0.8) + 0.08
    game.flight?.elapsed = elapsed
    var input = CupInput(kind: "swipe", point: Vec(x: 10, y: -60), shotEpoch: game.contactSerial - 1)
    input.seenFlightElapsed = 0
    input.apply(to: &game, side: 1)
    XCTAssertNil(game.flight?.swipeFinishedAt)

    input.shotEpoch = game.contactSerial
    input.apply(to: &game, side: 1)
    XCTAssertEqual(try XCTUnwrap(game.flight?.swipeFinishedAt), elapsed - 0.12, accuracy: 0.000001)
  }

  func testCupLateServeStaysPlayableAndUsesLowerPace() throws {
    for server in 0...1 {
      var game = PracticeEngine(settings: .init(local: true, scoring: .tiebreak))
      game.settings.tournament = true
      game.scoring.chooseOpeningServer(server)
      game.start(random: { 0.9 })
      game.requestServe(server)
      let tossID = try XCTUnwrap(game.servePreparation?.tossID)
      game.servePreparation?.tossElapsed = ServePreparation.tossDuration * 0.92
      var input = CupInput(kind: "serveSwing", point: Vec(x: 0, y: 85))
      input.tossID = UUID()
      input.apply(to: &game, side: server)
      XCTAssertNotEqual(game.servePreparation?.swingCommitted, true)
      input.tossID = tossID
      input.apply(to: &game, side: server)
      XCTAssertEqual(game.servePreparation?.lateSwing, true)
      for _ in 0..<20 where game.phase == .serving { game.step(PointReplay.tick, random: { 0.9 }) }
      XCTAssertEqual(game.phase, .live)
      XCTAssertEqual(game.flight?.serveProfile?.speed, .low)
      XCTAssertNil(game.flight?.fault)
    }
  }

  func testNetworkRestartKeepsTheScoreAndServerAndStartsWithFirstServe() {
    var game = PracticeEngine(settings: .init(local: true, scoring: .tiebreak))
    game.scoring.award(0)
    game.scoring.award(1)
    game.phase = .point
    game.start(random: { 0.5 })
    let server = game.scoring.server, oldContact = game.contactSerial
    let previousSide = game.scoring.serveFromRight
    game.servePreparation?.number = 2
    game.phase = .serveFault
    game.restartNetworkPoint()
    XCTAssertEqual(game.scoring.points, [1, 1])
    XCTAssertEqual(game.scoring.server, server)
    XCTAssertEqual(game.scoring.serveFromRight, previousSide)
    XCTAssertEqual(game.servePreparation?.number, 1)
    XCTAssertEqual(game.phase, .serving)
    XCTAssertGreaterThan(game.contactSerial, oldContact)
    XCTAssertNil(game.flight)
  }

  func testCalibratedBotAndDailyPressureScoresSurviveRoundTrip() throws {
    var settings = PracticeSettings(scoring:.tiebreak)
    settings.botST = 4
    let atFour = settings.botReaction
    settings.botST = 8
    XCTAssertLessThan(settings.botReaction,atFour)
    for (day,score) in [[5,6],[6,5],[6,6]].enumerated() {
      settings.pressureDay = day
      let restored = try JSONDecoder().decode(PracticeSettings.self,from:JSONEncoder().encode(settings))
      let game = PracticeEngine(settings:restored)
      XCTAssertEqual(game.scoring.points,score)
      XCTAssertEqual(game.scoring.server,TieBreak.server(first:1,played:score.reduce(0,+)))
      XCTAssertEqual(restored.botST,8)
    }
  }
  func testSTRankingStartsTentativeAndDisplaysFractionalProgress() throws {
    XCTAssertEqual(STRating().label, "STR 4t")
    let rating = try JSONDecoder().decode(STRating.self, from: Data(#"{"points":4.4,"humanMatches":3,"wins":1,"tentative":false}"#.utf8))
    XCTAssertEqual(rating.label, "STR 4.4")
    XCTAssertEqual(rating.humanMatches - rating.wins, 2)
  }
  func testLegacyCachedProfilesAndReceiptLabels() throws {
    for count in 0...4 {
      let cached = Data("{\"points\":4,\"humanMatches\":\(count),\"wins\":0,\"tentative\":true}".utf8)
      let rating = try JSONDecoder().decode(STRating.self, from: cached)
      XCTAssertEqual(rating.tentative, count < 3)
      XCTAssertEqual(rating.label, count < 3 ? "STR 4t" : "STR 4")
    }
    let third = try JSONDecoder().decode(STRatingChange.self, from: Data(#"{"userID":"me","before":4.1,"after":4.2,"humanMatches":3,"beforeTentative":true,"tentative":false}"#.utf8))
    XCTAssertEqual(third.summary,"STR 4.1t → STR 4.2")
    let fourth = STRatingChange(userID:"me",before:4.2,after:4.3,humanMatches:4,tentative:false,beforeTentative:false)
    XCTAssertEqual(fourth.summary,"STR 4.2 → STR 4.3")
  }
  func testQualificationShowsRemainingMatchesAndRecognizesSavedNamedPractice() throws {
    var progress = AvatarSTRProgress(easy: 1, medium: 0, hard: 1)
    XCTAssertEqual(progress.remaining, 4)
    XCTAssertEqual(progress.remaining(for: .hard), 1)
    progress = AvatarSTRProgress(easy: 2, medium: 8, hard: 2)
    XCTAssertEqual(progress.remaining, 0)
    XCTAssertFalse(AvatarBotProfile.suggestedOpponents(for: .easy, excluding: .woman).contains(.woman))
    let match = try XCTUnwrap(PlayedSTRMatch.savedAvatar(id: UUID(), date: .now, name: "Asha",
                                                        model: .woman, score: "7–5", won: true))
    XCTAssertEqual(match.level, .easy)
    XCTAssertEqual(match.score, [7,5])
    XCTAssertNil(PlayedSTRMatch.savedAvatar(id: UUID(), date: .now, name: "Asha",
                                          model: .woman, score: "5–3", won: true))
    XCTAssertNil(PlayedSTRMatch.savedAvatar(id: UUID(), date: .now, name: "Opponent",
                                          model: .woman, score: "7–5", won: true))
  }

  func testAvatarQualificationOverridesLegacyHumanCounts() throws {
    let payload = Data(#"{"points":5.2,"humanMatches":0,"wins":0,"avatarMatches":{"easy":2,"medium":2,"hard":1}}"#.utf8)
    var rating = try JSONDecoder().decode(STRating.self, from: payload)
    XCTAssertEqual(rating.label, "STR 5.2t")
    rating.humanMatches = 30
    rating.verifiedOpponents = 8
    XCTAssertTrue(rating.tentative)
    rating.avatarMatches?.hard = 2
    XCTAssertEqual(rating.label, "STR 5.2")
  }

  func testWeightedSTRUsesOpponentVariety() {
    var rating = STRating(points:4.4, humanMatches:5, wins:3, verifiedOpponents:2)
    XCTAssertTrue(rating.tentative)
    rating.verifiedOpponents = 3
    XCTAssertFalse(rating.tentative)
    rating.humanMatches = 4
    XCTAssertTrue(rating.tentative)
  }

  func testBotCapabilitiesSurviveSnapshotsAndStayWithinCourtLimits() throws {
    var settings = PracticeSettings(difficulty:.tough, style:.retriever, scoring:.tiebreak)
    let baseReaction = settings.botReaction
    let basePace = settings.botPace
    let profile = BotCapabilities(revision:3, run:1.15, pace:1.15, reaction:0.75, error:0.65, risk:1.2)
    settings.botCapabilities = profile
    settings.botST = 3
    let restored = try JSONDecoder().decode(PracticeEngine.self, from:JSONEncoder().encode(PracticeEngine(settings:settings)))
    XCTAssertEqual(restored.settings.botCapabilities, profile)
    XCTAssertTrue(MatchPace.run.contains(restored.settings.opponentRunSpeed()))
    XCTAssertTrue(MatchPace.run.contains(restored.settings.opponentRunSpeed(chasingDrop:true)))
    XCTAssertLessThan(restored.settings.botReaction, baseReaction)
    XCTAssertGreaterThan(restored.settings.botPace, basePace)
    XCTAssertLessThan(restored.settings.botErrorScale, 1)
  }

  func testHumanCupGuideAppearsAfterContactForBothPlayersAndTracksIncomingPath() throws {
    for server in 0...1 {
      var settings = PracticeSettings(local: true)
      settings.tournament = true
      var game = PracticeEngine(settings: settings)
      game.scoring = PracticeScore(format: .tiebreak, firstServer: server)
      game.start()
      XCTAssertNil(game.serveReceiveTarget(1 - server))
      XCTAssertNil(game.contactGuide(1 - server))
      game.phase = .live
      game.launch(server, aim: Vec(x: 1, y: server == 0 ? 2 : 22), kind: .cross)
      let first = try XCTUnwrap(game.contactGuide(1 - server))
      XCTAssertEqual(first, game.intercept(1 - server))
      XCTAssertNil(game.contactGuide(server))
      game.launch(server, aim: Vec(x: 7, y: server == 0 ? 2 : 22), kind: .cross)
      let changed = try XCTUnwrap(game.contactGuide(1 - server))
      XCTAssertNotEqual(first.x, changed.x)
      CupInput(kind: "receive", movementEpoch: game.contactSerial).apply(to: &game, side: 1 - server)
      XCTAssertEqual(game.players[1 - server].destination, changed)
    }
  }
  func testShortSwipeCommandRoundTripsAndMovesOnlyTheAssignedHuman() throws {
    for side in 0...1 {
      var game = PracticeEngine(settings: .init(local: true))
      game.phase = .live
      game.launch(1 - side, aim: Vec(x: 1, y: side == 0 ? 22 : 2), kind: .cross)
      let target = try XCTUnwrap(game.contactGuide(side))
      let opponent = game.players[1 - side].destination
      let input = CupInput(.guidedMove(.receive), shotEpoch: game.shotGestureEpoch(side), movementEpoch: game.contactSerial)
      let received = try JSONDecoder().decode(CupInput.self, from: JSONEncoder().encode(input))
      received.apply(to: &game, side: side)
      XCTAssertEqual(game.players[side].destination, target)
      XCTAssertEqual(game.players[1 - side].destination, opponent)
      XCTAssertEqual(game.tactics[side].splitSteps, 0)
    }
  }
  func testInviteTraceKeepsOneClubAndOneMatchThroughReconnects() {
    var trace = ClubInviteTrace()
    XCTAssertFalse(trace.record(.joined,clubID:"a"))
    XCTAssertTrue(trace.record(.authenticated))
    XCTAssertTrue(trace.record(.joined,clubID:"a"))
    XCTAssertFalse(trace.record(.challenged,clubID:"b",code:"room"))
    XCTAssertTrue(trace.record(.challenged,clubID:"a",code:"room"))
    for stage in [ClubInviteTrace.Stage.ready,.firstPoint,.saved] {
      XCTAssertFalse(trace.record(stage,code:"other"))
      XCTAssertTrue(trace.record(stage,code:"room"))
      XCTAssertFalse(trace.record(stage,code:"room"))
    }
    XCTAssertNotEqual(trace.id,ClubInviteTrace().id)
  }

  func testInviteLinksAcceptOnlyOurHostAndUnambiguousCodes() {
    XCTAssertEqual(QuickCup.inviteCode(from: " abcdefgh "), "ABCDEFGH")
    XCTAssertEqual(QuickCup.inviteCode(from: "https://swipetennis.com/cup/ABCDEFGH"), "ABCDEFGH")
    XCTAssertEqual(QuickCup.inviteCode(from: "swipetennis://cup/ABCDEFGH"), "ABCDEFGH")
    for bad in ["https://evil.example/cup/ABCDEFGH", "https://swipetennis.com/other/ABCDEFGH", "ABCI1234", "abc", "https://swipetennis.com/cup/ABCDEFGH/extra"] {
      XCTAssertNil(QuickCup.inviteCode(from: bad))
    }
  }
  func testPerspectiveIsReversibleAndFarPlayerSwipesRemainPlayerRelative() {
    let original = Vec(x: 1.2, y: 21.4)
    let opposite = CupPerspective.court(original, side: 1)
    XCTAssertEqual(CupPerspective.court(opposite, side: 1).x, original.x, accuracy: 0.000001)
    XCTAssertEqual(CupPerspective.court(opposite, side: 1).y, original.y, accuracy: 0.000001)
    var gesture = PracticeGesture(side: 1, intent: .shot)
    _ = gesture.update(at: original, screenPoint: CupPerspective.screen(.zero, side: 1))
    let action = gesture.update(at: original, screenPoint: CupPerspective.screen(Vec(x: 0, y: -50), side: 1), ended: true)
    XCTAssertEqual(action, .shotSwipe(Vec(x: 0, y: -50)))
  }
  func testCupCommandsCannotControlBotsOrApplyNonfiniteCoordinates() {
    var engine = PracticeEngine(settings: .init())
    let before = engine.players[1].destination
    CupInput(kind: "move", point: Vec(x: 1, y: 1)).apply(to: &engine, side: 1)
    XCTAssertEqual(engine.players[1].destination, before)
    let human = engine.players[0].destination
    CupInput(kind: "move", point: Vec(x: .infinity, y: 1)).apply(to: &engine, side: 0)
    XCTAssertEqual(engine.players[0].destination, human)
  }
  func testCupUsesFixedLevelAndStandardTiebreakWithoutPowers() throws {
    let cup = try fixture()
    var engine = cup.engine(for: cup.matches[0])
    XCTAssertEqual(engine.settings.difficulty, .medium)
    XCTAssertTrue(engine.settings.tournament)
    XCTAssertFalse(engine.settings.local)
    XCTAssertFalse(engine.settings.allCourtTraining)
    XCTAssertEqual(engine.settings.style, .retriever)
    XCTAssertEqual(engine.scoring.format, .tiebreak)
    engine.start()
    engine.inventory.held = .ace
    XCTAssertFalse(engine.canUsePower)
    engine.usePower()
    XCTAssertNil(engine.queuedPower)
    let encoded = try JSONEncoder().encode(engine)
    XCTAssertTrue(try JSONDecoder().decode(PracticeEngine.self, from: encoded).settings.tournament)
  }
  func testOldPracticeSettingsStillDecodeWithoutTournamentFlag() throws {
    let data = Data(#"{"local":false,"difficulty":"Easy"}"#.utf8)
    XCTAssertFalse(try JSONDecoder().decode(PracticeSettings.self, from: data).tournament)
  }
  func testNextMatchBelongsToTheSignedInPlayer() throws {
    let cup = try fixture()
    XCTAssertEqual(cup.nextMatch(for: "me")?.id, "semi-1")
    XCTAssertNil(cup.nextMatch(for: "someone-else"))
  }
  func testNetworkCheckpointBoundsHistoryAndPreservesPointNumberAfterReconnect() {
    var coach = Coachability()
    for i in 0..<30 { coach.finishPoint(award: .point, winner: i % 2, format: .tiebreak, time: Double(i)) }
    var checkpoint = coach.cupSnapshot
    XCTAssertEqual(checkpoint.records.count, 1)
    XCTAssertEqual(checkpoint.records.last?.pointIndex, 30)
    checkpoint.finishPoint(award: .point, winner: 0, format: .tiebreak, time: 31)
    XCTAssertEqual(checkpoint.records.last?.pointIndex, 31)
    XCTAssertEqual(coach.records.count, 30)
  }
  private func fixture() throws -> QuickCup {
    try JSONDecoder().decode(QuickCup.self, from: Data(#"{"code":"ABCDEFGH","title":"Club Cup","hostID":"me","status":"playing","level":"medium","surface":"hard","createdAt":100,"expiresAt":86400100,"version":2,"participants":[{"id":"me","name":"Me","kind":"human","ready":true},{"id":"bot","name":"Alex · AI","kind":"bot","ready":true,"level":"medium","style":"retriever"}],"matches":[{"id":"semi-1","playerIDs":["me","bot"],"authorityID":"me","status":"waiting","score":[0,0]}]}"#.utf8))
  }
}

extension QuickCupTests {
  func testClubInvitationAcceptsOnlyTheTwoTrustedRoutes() throws {
    let token = String(repeating: "ab", count: 32)
    let link = try XCTUnwrap(ClubInviteLink(token: token))
    XCTAssertEqual(ClubInviteLink(url: link.shareURL), link)
    XCTAssertEqual(ClubInviteLink(url: URL(string: "swipetennis://club/invite/\(token)")!), link)
    for bad in ["https://example.com/club/invite/\(token)",
                "https://swipetennis.com/cup/\(token)", "http://swipetennis.com/club/invite/\(token)",
                "https://swipetennis.com/club/invite/\(token)/more",
                "https://swipetennis.com/club/invite/ABCDEFGH", "swipetennis://club/other/\(token)"] {
      XCTAssertNil(ClubInviteLink(url: URL(string: bad)!))
    }
  }
}

extension QuickCupTests {
  func testClubSeriesStakesAndPrivateShare() throws {
    let json = #"{"leftName":"Ari Lee","rightName":"Sam Kim","matches":9,"leftWins":5,"leftPoints":59,"rightPoints":54,"streak":2,"games":[{"code":"PRIVATE","matchID":"final","l":7,"r":5,"won":1,"completedAt":13}],"more":false}"#
    func series(_ matches: Int, _ left: Int) throws -> ClubSeries {
      let value = json.replacingOccurrences(of: "matches\":9", with: "matches\":\(matches)")
        .replacingOccurrences(of: "leftWins\":5", with: "leftWins\":\(left)")
      return try JSONDecoder().decode(ClubSeries.self, from: Data(value.utf8))
    }
    let value = try series(9,5)
    XCTAssertEqual(value.games.first?.id, "PRIVATE:final")
    XCTAssertNil(value.games.first?.surface)
    XCTAssertEqual(value.shareText(season:false),"SwipeTennis · Club H2H · All time\nAL  5–4  SK")
    XCTAssertTrue(value.stakes.contains("Sam Kim can tie it"))
    XCTAssertTrue(try series(9,4).stakes.contains("Ari Lee can tie it"))
    XCTAssertTrue(try series(10,5).stakes.contains("All square"))
    XCTAssertTrue(try series(0,0).stakes.contains("First meeting"))
  }
}

extension QuickCupTests {
  func testPartnershipsIgnoreRepeatFinalAndConcessionAndTrackSwappedPartner() {
    var book = ClubPartnerships()
    func add(_ event: String, _ seats: [String], _ reason: String? = "played") {
      book.add(event:event,match:"final",seats:seats,winner:0,reason:reason,score:[7,4])
    }
    add("old",["a","b","c","d"],nil)
    add("bye",["a","b","c","d"],"conceded")
    add("first",["a","b","c","d"])
    add("first",["a","b","c","d"])
    add("second",["b","a","c","d"])
    add("third",["a","c","b","d"])
    XCTAssertEqual(book.records.count,4)
    XCTAssertEqual(book.records.first?.id,["a","b"])
    XCTAssertEqual(book.records.first?.wins,2)
    XCTAssertEqual(book.records.first?.against,8)
    XCTAssertEqual(book.records.first { $0.id == ["a","c"] }?.wins,1)
    XCTAssertEqual(book.records.first { $0.id == ["c","d"] }?.losses,2)
  }
}
