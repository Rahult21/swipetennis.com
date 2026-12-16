import XCTest
@testable import TennisCore

@MainActor final class SlamJourneyTests: XCTestCase {
  private func file() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    addTeardownBlock { try? FileManager.default.removeItem(at:url) }
    return url
  }

  func testBuild319UpgradeKeepsActiveDrawAndCabinetAcrossAllVenues() async throws {
    let legacy = ["Australian Open","Roland-Garros","Wimbledon","US Open"]
    let titles = ["Melbourne Major","Paris Major","London Major","New York Major"]
    for (i,event) in GrandSlam.allCases.enumerated() {
      let url = file()
      let player: AthleteModel = i.isMultiple(of:2) ? .sara : .raul
      let owner = "a"
      var career = SoloCareer()
      var journey = SlamJourney(player:player,event:event,length:.short)
      var game = try XCTUnwrap(journey.enter(0))
      game.scoring.award(0)
      game.settings.soloEvent = nil // No match context on disk in build 319.
      var json = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(journey)) as? [String:Any])
      json["active"] = try JSONSerialization.jsonObject(with:JSONEncoder().encode(game))
      json["event"] = legacy[i]
      let oldTrophy = SlamTrophy(id:UUID(),event:event,player:player,wonAt:Date(timeIntervalSince1970:100),
                                finalOpponent:game.athleteModel(1),score:"10–6")
      var award = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(oldTrophy)) as? [String:Any])
      award["event"] = legacy[i]
      var save = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(career)) as? [String:Any])
      save["slam"] = json
      save["slamTrophies"] = [award]
      let original = try JSONSerialization.data(withJSONObject:[owner:save])
      try original.write(to:url)
      let store = SoloCareerStore(file:url)
      XCTAssertNil(store.loadError)
      XCTAssertEqual(try Data(contentsOf:url),original)
      let active = try XCTUnwrap(store.enterSlam(owner:owner,id:journey.id,round:0)?.engine)
      XCTAssertEqual(active.scoring.points,[1,0])
      XCTAssertEqual(active.coach.sessionID,game.coach.sessionID)
      XCTAssertEqual(active.playerModels,game.playerModels)
      XCTAssertEqual(active.settings.soloEvent,.journey(event,player:player))
      XCTAssertEqual(active.settings.soloEvent?.eventID,"major_0\(i+1)")
      XCTAssertEqual(active.settings.matchVenue,event.venue)
      let upgraded = try String(contentsOf:url,encoding:.utf8)
      XCTAssertFalse(upgraded.contains(legacy[i]))
      XCTAssertTrue(upgraded.contains(event.rawValue))
      let restored = SoloCareerStore(file:url)
      career = restored.progress(for:owner)
      XCTAssertEqual(career.slam?.id,journey.id)
      XCTAssertEqual(career.slamTrophies?.count,1)
      let trophy = try XCTUnwrap(career.slamTrophies?.first)
      XCTAssertEqual(trophy.id,oldTrophy.id)
      XCTAssertEqual(trophy.wonAt,oldTrophy.wonAt)
      XCTAssertEqual(trophy.finalOpponent,oldTrophy.finalOpponent)
      XCTAssertEqual(trophy.score,oldTrophy.score)
      XCTAssertTrue(trophy.title.contains(titles[i]))
      XCTAssertEqual(GrandSlam.journalTitle(source:"Grand Slam",event:active.settings.soloEvent),titles[i])
      XCTAssertNil(restored.progress(for:"b").slam)
    }
  }

  func testExplicitIdentityPreventsSharedCourtAndCrossModeAwards() async throws {
    var draw = SlamJourney(player:.sara,event:.us,length:.short)
    var game = try XCTUnwrap(draw.enter(0))
    game.settings.venue = .harbor
    XCTAssertEqual(game.settings.slamEvent,.us)
    game.settings.soloEvent = .init(eventID:"warmup_01",mode:.tour,division:.women,seasonID:UUID())
    XCTAssertNil(game.settings.slamEvent)
    for _ in 0..<10 { game.scoring.award(0) }
    XCTAssertNil(draw.checkpoint(game))
    XCTAssertEqual(draw.wins,0)
    XCTAssertNotNil(draw.active)
    game.settings.soloEvent = .journey(.australian,player:.sara)
    XCTAssertNil(draw.checkpoint(game))
    XCTAssertEqual(draw.wins,0)
    XCTAssertEqual(GrandSlam.journalTitle(source:"Grand Slam"),"Major")
    XCTAssertEqual(GrandSlam.journalTitle(source:"Practice"),"Practice")
  }

  func testUnknownEventCannotOverwriteOriginalCareer() async throws {
    let url = file()
    let store = SoloCareerStore(file:url)
    try store.startSlam(owner:"guest",player:.sara,event:.us,length:.short)
    let broken = try String(contentsOf:url,encoding:.utf8).replacingOccurrences(of:"major_04",with:"future_05")
    try Data(broken.utf8).write(to:url)
    let restored = SoloCareerStore(file:url)
    XCTAssertNotNil(restored.loadError)
    XCTAssertThrowsError(try restored.startSlam(owner:"guest",player:.sara,event:.us,length:.short))
    XCTAssertEqual(try String(contentsOf:url,encoding:.utf8),broken)
  }

  func testAllPlayersSurfacesLengthsAndDraws() async throws {
    for player in AthleteModel.allCases {
      for event in GrandSlam.allCases {
        for length in SlamLength.allCases {
          let journey = SlamJourney(player:player,event:event,length:length)
          let rounds = journey.rounds
          XCTAssertEqual(rounds.count,length.rawValue)
          XCTAssertEqual(rounds.last?.title,"Final")
          XCTAssertEqual(rounds[rounds.count-10].title,"Qualifier 1")
          XCTAssertEqual(Set(rounds.suffix(10).map(\.opponent)).count,10)
          XCTAssertEqual(rounds.first?.difficulty,.easy)
          XCTAssertEqual(rounds.last?.difficulty,.tough)
          XCTAssertEqual(rounds.last?.rating,9.5)
          XCTAssertTrue(rounds.allSatisfy { $0.opponent != player && $0.opponent.isWoman == player.isWoman })
          for (a,b) in zip(rounds,rounds.dropFirst()) {
            XCTAssertNotEqual(a.opponent,b.opponent)
            XCTAssertLessThan(a.rating,b.rating)
            let first = a.game(player:player,event:event).settings
            let next = b.game(player:player,event:event).settings
            XCTAssertLessThan(next.botReaction,first.botReaction)
            XCTAssertLessThan(next.botErrorScale,first.botErrorScale)
            XCTAssertEqual(next.matchVenue,event.venue)
            XCTAssertEqual(next.slamEvent,event)
            XCTAssertEqual(next.surface,event.venue.surface)
            XCTAssertEqual(next.opponentSpecialty,b.opponent.playStyle)
          }
        }
      }
    }
  }

  func testCareerPlayerIsCosmeticAndIndependentOfBotSettings() async throws {
    let round = SlamRound(id:0,title:"Qualifier 1",opponent:.ilan,rating:3)
    let other = round.game(player:.raul,event:.us)
    for player in AthleteModel.allCases {
      let game = round.game(player:player,event:.us)
      XCTAssertEqual(game.athleteModel(0),player)
      XCTAssertEqual(game.athleteModel(1),.ilan)
      XCTAssertEqual(game.settings.botCapabilities,other.settings.botCapabilities)
      XCTAssertEqual(game.settings.style,other.settings.style)
      XCTAssertEqual(game.settings.botST,3)
      XCTAssertEqual(game.settings.opponentSpecialty,.shotmaker)
      XCTAssertEqual(game.scoring.points,[0,0])
      XCTAssertTrue(game.settings.tournament)
    }
  }

  func testHumanVolleyDoesNotInheritBotErrorRateOrAvatarSpecialty() async {
    for rating in [3.0, 5.4, 9.5] {
      let rival = SlamRound(id:0,title:"Qualifier 1",opponent:.etta,rating:rating)
      for player in AthleteModel.allCases {
        for roll in [0.19,0.21] {
          var game = rival.game(player:player,event:.australian)
          game.phase = .live
          game.launch(1,aim:game.players[0].pos,kind:.cross)
          game.returnBall(0,volley:true,timing:.slightlyLate,random:{roll})
          XCTAssertEqual(game.flight?.hitter,0)
          XCTAssertEqual(game.flight?.fault != nil,roll < 0.20)
        }
      }
    }
  }

  func testRematchCoachUsesActualMissedOpportunityAndKeepsSameRival() async throws {
    var run = SlamJourney(player:.etta,event:.french,length:.long)
    var game = try XCTUnwrap(run.enter(0))
    let opponent = game.athleteModel(1)
    game.coach.startPoint()
    game.coach.record(.shortBallApproach,opportunity:1,success:false,time:1.4)
    game.coach.finishPoint(award:.point,winner:1,format:.tiebreak,time:2)
    for _ in 0..<10 { game.scoring.award(1) }
    game.phase = .finished
    XCTAssertNil(run.checkpoint(game))
    XCTAssertEqual(run.rounds[0].drill,.approachVolley)
    XCTAssertEqual(run.rounds[0].focus?.missed,1)
    let retry = try XCTUnwrap(run.enter(0))
    XCTAssertEqual(retry.athleteModel(1),opponent)
    XCTAssertEqual(retry.settings.botCapabilities,game.settings.botCapabilities)
    XCTAssertNotEqual(retry.coach.sessionID,game.coach.sessionID)
  }

  func testReloadRetriesReplaysAndAwardExactlyOnceAcrossAllEvents() async throws {
    for event in GrandSlam.allCases {
      for length in SlamLength.allCases {
        let path = file()
        let player: AthleteModel = length == .short ? .raul : .sara
        var store = SoloCareerStore(file:path)
        let club = try XCTUnwrap(store.enter(owner:"a"))
        try store.startSlam(owner:"a",player:player,event:event,length:length)
        let initial = try XCTUnwrap(store.progress(for:"a").slam)
        let id = initial.id
        try store.startSlam(owner:"a",player:.finn,event:.french,length:.long)
        XCTAssertEqual(store.progress(for:"a").slam?.id,id)
        XCTAssertNil(try store.enterSlam(owner:"a",id:id,round:1))
        XCTAssertNil(try store.enterSlam(owner:"b",id:id,round:0))
        var loss = try XCTUnwrap(store.enterSlam(owner:"a",id:id,round:0)?.engine)
        loss.scoring.award(0)
        try store.checkpoint(loss,owner:"a")
        store = SoloCareerStore(file:path)
        let resumed = try XCTUnwrap(store.enterSlam(owner:"a",id:id,round:0))
        XCTAssertEqual(resumed.engine.scoring.points,[1,0])
        XCTAssertEqual(resumed.id,loss.coach.sessionID)
        for _ in 0..<10 { loss.scoring.award(1) }
        loss.phase = .finished
        try store.checkpoint(loss,owner:"a")
        XCTAssertEqual(store.progress(for:"a").slam?.wins,0)
        XCTAssertEqual(store.progress(for:"a").slam?.rounds[0].attempts,1)
        for round in initial.rounds {
          store = SoloCareerStore(file:path)
          var win = try XCTUnwrap(store.enterSlam(owner:"a",id:id,round:round.id)?.engine)
          XCTAssertEqual(win.athleteModel(1),round.opponent)
          XCTAssertNotEqual(win.coach.sessionID,loss.coach.sessionID)
          XCTAssertEqual(win.scoring.points,[0,0])
          try store.checkpoint(loss,owner:"a")
          for _ in 0..<9 { win.scoring.award(0) }
          XCTAssertNil(win.scoring.winner)
          win.scoring.award(0)
          win.phase = .finished
          try store.checkpoint(win,owner:"a")
          try store.checkpoint(win,owner:"a")
          XCTAssertEqual(store.progress(for:"a").slam?.wins,round.id+1)
          XCTAssertEqual(store.progress(for:"a").slamTrophies?.count ?? 0, round.id+1 == initial.rounds.count ? 1 : 0)
        }
        for winner in [1,0] {
          var replay = try XCTUnwrap(store.enterSlam(owner:"a",id:id,round:length.rawValue-1)?.engine)
          for _ in 0..<10 { replay.scoring.award(winner) }
          replay.phase = .finished
          try store.checkpoint(replay,owner:"a")
          XCTAssertEqual(store.progress(for:"a").slam?.complete,true)
        }
        try store.abandonSlam(owner:"a",id:id)
        try store.checkpoint(loss,owner:"a")
        let saved = SoloCareerStore(file:path).progress(for:"a")
        XCTAssertNil(saved.slam)
        XCTAssertEqual(saved.active?.coach.sessionID,club.id)
        XCTAssertEqual(saved.slamTrophies?.count,1)
        let trophy = try XCTUnwrap(saved.slamTrophies?.first)
        XCTAssertEqual(trophy.player,player)
        XCTAssertEqual(trophy.event,event)
        XCTAssertEqual(trophy.score,"10–0")
        XCTAssertTrue(trophy.inscription.contains("vs bots"))
      }
    }
  }

  func testBetterBotsCanRedirectMoreReliablyWithoutChangingTheHumansOdds() async {
    let chances = [ShotKind.cross,.line,.angle].map { CourtTactics.landingChance(kind:$0,redirects:false) }
    var previous = [Double](repeating:0,count:chances.count)
    for round in SlamJourney(player:.raul,event:.us,length:.long).rounds {
      let settings = round.game(player:.raul,event:.us).settings
      let current = chances.map { settings.placementChance($0,bot:true) }
      XCTAssertGreaterThan(current[0],current[1])
      XCTAssertGreaterThan(current[1],current[2])
      XCTAssertEqual(settings.placementChance(1,bot:true),1)
      XCTAssertEqual(chances.map { settings.placementChance($0,bot:false) },chances)
      for (new,old) in zip(current,previous) { XCTAssertGreaterThan(new,old) }
      previous = current
      var nonCareer = settings
      nonCareer.slamRound = nil
      XCTAssertEqual(chances.map { nonCareer.placementChance($0,bot:true) },chances)
    }
  }

  func testSlamRivalsLearnToVaryTheRallyAndKeepVolleysIntact() async throws {
    var game = SlamRound(id:0,title:"Final",opponent:.zuri,rating:9.5).game(player:.sara,event:.french)
    game.launch(0,aim:Vec(x:2,y:3.5),kind:.cross)
    let ball = try XCTUnwrap(game.flight)
    let usual = (Vec(x:6.1,y:21),ShotKind.cross)
    let contact = Vec(x:2,y:4)
    let opponent = Vec(x:2,y:24)
    func reply(_ settings: PracticeSettings, y: Double = 24, roll: Double) -> ShotKind {
      settings.slamReply(usual,incoming:ball,contact:contact,opponent:Vec(x:opponent.x,y:y),
                         volley:false,random:{ roll }).1
    }
    XCTAssertEqual(reply(game.settings,roll:0.99),.angle)
    XCTAssertEqual(reply(game.settings,y:14,roll:0.99),.lob)
    XCTAssertEqual(reply(game.settings,roll:0.3),.cross)
    var rolls = [0.98,0.20]
    let drop = game.settings.slamReply(usual,incoming:ball,contact:contact,opponent:opponent,
                                       volley:false,random:{ rolls.removeFirst() })
    XCTAssertEqual(drop.1,.drop)
    for volley in [true,false] {
      if !volley { game.settings.slamRound = nil }
      let original = game.settings.slamReply(usual,incoming:ball,contact:contact,opponent:opponent,
                                             volley:volley,random:{ XCTFail("Unexpected extra roll"); return 1 })
      XCTAssertEqual(original.0,usual.0)
      XCTAssertEqual(original.1,usual.1)
    }
  }

  func testPlayThroughAReloadDuringALiveRally() async throws {
    for event in GrandSlam.allCases {
      let url = file()
      var store = SoloCareerStore(file:url)
      try store.startSlam(owner:"guest",player:.raul,event:event,length:.short)
      let draw = try XCTUnwrap(store.progress(for:"guest").slam)
      var game = try XCTUnwrap(store.enterSlam(owner:"guest",id:draw.id,round:0)?.engine)
      var seed: UInt64 = 9226
      func roll() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 11) / 9007199254740992
      }
      var lastShot = -1
      var restored = false
      for _ in 0..<80000 {
        if game.phase == .finished { break }
        if !game.isResolvingPoint && (game.phase == .point || game.phase == .ready) {
          game.start(random:roll)
        }
        if game.phase == .serving && game.humanServing {
          game.requestServe(0)
          game.swingServe(Vec(x:0,y:82),side:0,tossID:game.servePreparation?.tossID)
        }
        if game.phase == .live, let ball = game.flight, ball.elapsed > 0.18 {
          if !restored && game.scoring.points.reduce(0,+) >= 3 {
            try store.checkpoint(game,owner:"guest")
            store = SoloCareerStore(file:url)
            let saved = try XCTUnwrap(store.enterSlam(owner:"guest",id:draw.id,round:0)?.engine)
            XCTAssertEqual(saved.scoring.points,game.scoring.points)
            XCTAssertEqual(saved.flight?.elapsed,ball.elapsed)
            XCTAssertEqual(saved.contactSerial,game.contactSerial)
            XCTAssertEqual(saved.playerModels,game.playerModels)
            restored = true
            game = saved
          }
          if lastShot != game.contactSerial {
            if ball.hitter == 1 && game.canChooseShot(0) {
              if let mark = game.contactGuide(0) { game.tapCourt(0,at:mark) }
              game.selectShotSwipe(Vec(x:game.players[0].pos.x < 4.115 ? 35 : -35,y:-45),side:0)
            } else if ball.hitter == 0 { game.recover(0) }
            lastShot = game.contactSerial
          }
        }
        game.step(1.0/60,interactiveRally:true,random:roll)
      }
      XCTAssertTrue(restored)
      XCTAssertEqual(game.phase,.finished)
      try store.checkpoint(game,owner:"guest")
      let result = try XCTUnwrap(SoloCareerStore(file:url).progress(for:"guest").slam)
      XCTAssertEqual(result.rounds[0].attempts,1)
      XCTAssertEqual(result.wins,game.scoring.winner == 0 ? 1 : 0)
      XCTAssertNil(result.active)
    }
  }

  func testTiebreakTargetSurvivesRestartAndDeuce() async throws {
    let journey = SlamJourney(player:.sara,event:.wimbledon,length:.short)
    let settings = journey.rounds[0].game(player:.sara,event:.wimbledon).settings
    var game = PracticeEngine(settings:settings)
    for _ in 0..<4 { game.scoring.award(0) }
    XCTAssertFalse(game.lateMatch)
    game.scoring.award(0)
    XCTAssertTrue(game.lateMatch)
    for _ in 0..<5 { game.scoring.award(1) }
    for _ in 0..<4 { game.scoring.award(0); game.scoring.award(1) }
    game.scoring.award(0)
    XCTAssertNil(game.scoring.winner)
    var resumed = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
    XCTAssertEqual(resumed.scoring.points,[10,9])
    XCTAssertEqual(resumed.settings.slamEvent,.wimbledon)
    resumed.scoring.award(0)
    XCTAssertEqual(resumed.scoring.winner,0)
    var practice = PracticeEngine(settings:.init(scoring:.tiebreak))
    for _ in 0..<7 { practice.scoring.award(0) }
    XCTAssertEqual(practice.scoring.winner,0)
    XCTAssertNil(practice.settings.slamEvent)
  }

  func testSecondJourneyKeepsPriorTitlesAndNeverOverwritesAnotherProfile() async throws {
    let path = file()
    let store = SoloCareerStore(file:path)
    try store.startSlam(owner:"b",player:.remy,event:.us,length:.long)
    let other = try XCTUnwrap(store.progress(for:"b").slam)
    for player in [AthleteModel.sara,.raul] {
      try store.startSlam(owner:"a",player:player,event:.australian,length:.short)
      let run = try XCTUnwrap(store.progress(for:"a").slam)
      for round in run.rounds {
        var game = try XCTUnwrap(store.enterSlam(owner:"a",id:run.id,round:round.id)?.engine)
        for _ in 0..<10 { game.scoring.award(0) }
        game.phase = .finished
        try store.checkpoint(game,owner:"a")
      }
      try store.abandonSlam(owner:"a",id:run.id)
    }
    let restored = SoloCareerStore(file:path)
    let titles = try XCTUnwrap(restored.progress(for:"a").slamTrophies)
    XCTAssertEqual(titles.map(\.player),[.raul,.sara])
    XCTAssertTrue(titles[0].title.contains("Men’s"))
    XCTAssertTrue(titles[1].title.contains("Women’s"))
    XCTAssertNotEqual(titles[0].id,titles[1].id)
    XCTAssertEqual(restored.progress(for:"b").slam?.id,other.id)
    XCTAssertNil(restored.progress(for:"b").slamTrophies)
  }

  func testAdoptionMidRallyAndStaleMatchAfterAbandonment() async throws {
    let url = file(), guest = DemoProgressArchive.guest
    let store = SoloCareerStore(file:url)
    try store.startSlam(owner:guest,player:.raul,event:.us,length:.long)
    let id = try XCTUnwrap(store.progress(for:guest).slam?.id)
    var game = try XCTUnwrap(store.enterSlam(owner:guest,id:id,round:0)?.engine)
    game.start()
    game.phase = .live
    game.launch(1,aim:Vec(x:2.4,y:21),kind:.cross)
    try store.claimGuest(for:"member")
    try store.checkpoint(game,owner:guest)
    let saved = try XCTUnwrap(SoloCareerStore(file:url).progress(for:"member").slam?.active)
    XCTAssertNotNil(saved.flight)
    XCTAssertEqual(saved.coach.sessionID,game.coach.sessionID)
    XCTAssertNil(store.progress(for:guest).slam)
    let practice = PracticeMatchSlot(file:file())
    try practice.save(game,owner:"member")
    XCTAssertNil(practice.saved)
    try store.abandonSlam(owner:"member",id:id)
    try store.startSlam(owner:"member",player:.sara,event:.french,length:.medium)
    try store.checkpoint(game,owner:"member")
    try store.abandonSlam(owner:"member",id:id)
    XCTAssertEqual(store.progress(for:"member").slam?.player,.sara)
    XCTAssertNil(store.progress(for:"member").slam?.active)
  }
}
