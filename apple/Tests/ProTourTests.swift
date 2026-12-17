import XCTest
@testable import TennisCore

@MainActor final class ProTourTests: XCTestCase {
  private func saveURL() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    addTeardownBlock { try? FileManager.default.removeItem(at:url) }
    return url
  }

  private func play(_ season: inout ProTourSeason, winning: Bool) throws {
    let stop = try XCTUnwrap(season.current?.stop)
    var game = try XCTUnwrap(season.enter())
    XCTAssertTrue(game.settings.tourMatch)
    XCTAssertEqual(game.settings.soloEvent?.seasonID,season.id)
    XCTAssertEqual(game.settings.eventTitle,stop.title)
    XCTAssertEqual(game.settings.slamEvent,GrandSlam(rawValue:stop.id))
    XCTAssertEqual(game.settings.careerTarget,stop.target)
    let side = winning ? 0 : 1
    for _ in 1..<stop.target { game.scoring.award(0); game.scoring.award(1) }
    game.scoring.award(side)
    XCTAssertNil(game.scoring.winner)
    game.scoring.award(side)
    XCTAssertEqual(game.scoring.winner,side)
    XCTAssertTrue(season.checkpoint(game))
    XCTAssertFalse(season.checkpoint(game))
  }

  func testAllEntrantsHaveStableDrawsAndRealNextOpponents() async throws {
    for player in AthleteModel.allCases {
      var season = ProTourSeason(player:player,difficulty:.medium,seed:39)
      let same = ProTourSeason(player:player,difficulty:.medium,seed:39)
      XCTAssertEqual(season.field.count,10)
      XCTAssertTrue(season.field.allSatisfy { $0.id.isWoman == player.isWoman })
      XCTAssertEqual(season.randomState,same.randomState)
      XCTAssertEqual(season.current?.matches.map(\.score),same.current?.matches.map(\.score))
      XCTAssertEqual(season.scouting?.opponent,same.scouting?.opponent)
      for _ in 0..<8 where !season.complete {
        let next = season.nextOpponents
        try play(&season,winning:true)
        if !next.isEmpty { XCTAssertTrue(next.contains(try XCTUnwrap(season.scouting?.opponent))) }
      }
      XCTAssertTrue(season.complete)
      XCTAssertEqual(season.receipts.map(\.points),[250,2000])
      XCTAssertEqual(season.receipts.last?.total,2250)
      XCTAssertEqual(season.rank,1)
      XCTAssertNil(season.enter())
      for draw in season.draws {
        XCTAssertEqual(draw.matches.compactMap(\.winner).count,9)
        XCTAssertEqual(draw.matches[2].left,draw.seeds[0])
        XCTAssertEqual(draw.matches[5].left,draw.seeds[1])
      }
    }
  }

  func testQualifyingAndFirstRoundLossStillOpenNextDraw() async throws {
    for player in [AthleteModel.woman,.raul] {
      var season = ProTourSeason(player:player,difficulty:.easy,seed:11)
      XCTAssertEqual(season.pending?.stage,player == .woman ? .qualifying : .quarterfinal)
      try play(&season,winning:false)
      XCTAssertEqual(season.receipts.first?.points,player == .woman ? 0 : 25)
      XCTAssertEqual(season.receipts.first?.score,"6–8")
      XCTAssertEqual(season.current?.stop.id,"major_01")
      XCTAssertEqual(season.current?.seeds,season.standings.map(\.id))
      try play(&season,winning:false)
      XCTAssertTrue(season.complete)
      XCTAssertEqual(season.receipts.count,2)
      XCTAssertNil(season.pending)
    }
  }

  func testBestFinishOnlyAndNoCrossSeasonResult() async throws {
    var season = ProTourSeason(player:.raul,difficulty:.tough,seed:25)
    var other = ProTourSeason(player:.raul,difficulty:.tough,seed:25)
    let stale = try XCTUnwrap(other.enter())
    _ = season.enter()
    XCTAssertFalse(season.checkpoint(stale))
    for won in [true,true,false,true,false] { try play(&season,winning:won) }
    XCTAssertEqual(season.receipts.map(\.points),[150,600])
    XCTAssertEqual(season.receipts.last?.total,750)
    XCTAssertEqual(season.receipts.last?.after,season.rank)
    XCTAssertFalse(season.receipts.contains { $0.wonTitle })
  }

  func testRelaunchAtMatchPointAndAfterFinalPreservesSeparateCareers() async throws {
    let url = saveURL(), guest = DemoProgressArchive.guest
    let store = SoloCareerStore(file:url)
    try store.startSlam(owner:guest,player:.bea,event:.french,length:.short)
    let debut = try XCTUnwrap(store.enter(owner:guest))
    try store.startTour(owner:guest,player:.raul,difficulty:.easy)
    let id = try XCTUnwrap(store.progress(for:guest).tour?.id)
    var game = try XCTUnwrap(store.enterTour(owner:guest,id:id)?.engine)
    for _ in 0..<6 { game.scoring.award(0) }
    try store.claimGuest(for:"A")
    try store.checkpoint(game,owner:guest)
    let resumed = SoloCareerStore(file:url)
    XCTAssertNil(resumed.progress(for:guest).tour)
    XCTAssertNil(try resumed.enterTour(owner:"B",id:id))
    try resumed.startTour(owner:"A",player:.sara,difficulty:.medium)
    let saved = try XCTUnwrap(resumed.enterTour(owner:"A",id:id)?.engine)
    XCTAssertEqual(saved.coach.sessionID,game.coach.sessionID)
    XCTAssertEqual(saved.scoring.points,[6,0])
    XCTAssertEqual(saved.playerModels,game.playerModels)
    for index in 0..<6 {
      game = try XCTUnwrap(resumed.enterTour(owner:"A",id:id)?.engine)
      for _ in 0..<game.settings.careerTarget { game.scoring.award(0) }
      try resumed.checkpoint(game,owner:"A")
      let expected = try XCTUnwrap(resumed.progress(for:"A").tour)
      let reopen = SoloCareerStore(file:url)
      try reopen.checkpoint(game,owner:"A")
      let career = reopen.progress(for:"A")
      XCTAssertEqual(career.tour?.receipts.map(\.total),expected.receipts.map(\.total))
      XCTAssertEqual(career.tour?.scouting?.opponent,expected.scouting?.opponent)
      XCTAssertEqual(career.tour?.randomState,expected.randomState)
      XCTAssertEqual(career.tour?.played.count,index+1)
      XCTAssertEqual(career.active?.coach.sessionID,debut.engine.coach.sessionID)
      XCTAssertEqual(career.slam?.event,.french)
      XCTAssertNil(career.slamTrophies)
    }
    try resumed.startTour(owner:"A",player:.sara,difficulty:.medium)
    let next = SoloCareerStore(file:url).progress(for:"A")
    XCTAssertEqual(next.pastTours?.first?.receipts.map(\.total),[250,2250])
    XCTAssertNotEqual(next.tour?.id,id)
    XCTAssertEqual(next.tour?.receipts.count,0)
  }
  func testPilotAndExpressServerCompatibility() throws {
    let decoder = JSONDecoder()
    let old = try decoder.decode(TourJournalSupport.self,from:Data("{}".utf8))
    let pilot = try decoder.decode(TourJournalSupport.self,from:Data(#"{"tourJournal":true}"#.utf8))
    let express = TourJournalSupport(tourJournal:true,expressJournal:true)
    for stop in ProTourStop.express {
      XCTAssertFalse(old.accepts(stop.id))
      XCTAssertEqual(pilot.accepts(stop.id),ProTourStop.pilot.map(\.id).contains(stop.id))
      XCTAssertTrue(express.accepts(stop.id))
      XCTAssertEqual(GrandSlam.journalTitle(source:"Tour",event:.init(eventID:stop.id,mode:.tour,division:.men,seasonID:UUID())),stop.title)
    }
    XCTAssertFalse(express.accepts("unknown"))
  }

  func testExpressSweepAndFinalsKeepRaceFrozen() async throws {
    for player in [AthleteModel.sara,.raul] {
      var tour = ProTourSeason(player:player,difficulty:.medium,seed:21,express:true)
      XCTAssertEqual(tour.calendar.map(\.target),[7,10,7,10,7,10,7,10,10])
      XCTAssertEqual(tour.calendar.map(\.venue),[.harbor,.harbor,.mesa,.mesa,.lawn,.lawn,.night,.night,.night])
      for _ in 0..<32 where tour.receipts.count < 8 {
        let next = tour.nextOpponents
        let game = try XCTUnwrap(tour.enter())
        XCTAssertFalse(tour.canSkip)
        XCTAssertEqual(game.settings.matchVenue,tour.current?.stop.venue)
        try play(&tour,winning:true)
        if !next.isEmpty {
          XCTAssertTrue(next.contains(try XCTUnwrap(tour.scouting?.opponent)))
          XCTAssertFalse(tour.canSkip)
        }
        tour = try JSONDecoder().decode(ProTourSeason.self,from:JSONEncoder().encode(tour))
      }
      XCTAssertTrue(tour.sweep)
      XCTAssertEqual(tour.receipts.map(\.points),[250,2000,1000,2000,500,2000,1000,2000])
      let race = tour.standings
      XCTAssertEqual(tour.rank,1)
      XCTAssertEqual(tour.current?.seeds,Array(race.prefix(4).map(\.id)))
      XCTAssertEqual(tour.current?.matches.map(\.right),[race[3].id,race[2].id])
      XCTAssertFalse(tour.canSkip)
      try play(&tour,winning:true)
      try play(&tour,winning:true)
      XCTAssertTrue(tour.complete)
      XCTAssertEqual(tour.receipts.last?.total,10750)
      XCTAssertEqual(tour.receipts.last?.wonTitle,true)
      XCTAssertEqual(tour.standings.map(\.points),race.map(\.points))
      XCTAssertEqual(tour.standings.map(\.id),race.map(\.id))
      XCTAssertEqual(tour.standings.map(\.titles),race.map(\.titles))
    }
  }

  func testExpressSkipsReseedNineAndSimulateFinals() async throws {
    var tour = ProTourSeason(player:.woman,difficulty:.easy,seed:79,express:true)
    for stop in tour.calendar.dropLast() {
      let order = tour.standings.map(\.id).filter { $0 != tour.player }
      XCTAssertTrue(tour.skip(stopID:stop.id))
      XCTAssertFalse(tour.skip(stopID:stop.id))
      let draw = try XCTUnwrap(tour.draws.first { $0.stop.id == stop.id })
      XCTAssertEqual(draw.seeds,order)
      XCTAssertEqual(draw.matches.count,8)
      XCTAssertEqual(draw.matches.first?.left,order[7])
      XCTAssertEqual(draw.matches.first?.right,order[8])
      XCTAssertEqual(draw.matches[4].right,order[6])
      XCTAssertNil(draw.receipt?.opponent)
      XCTAssertEqual(draw.receipt?.points,0)
    }
    XCTAssertTrue(tour.complete)
    XCTAssertEqual(tour.receipts.last?.finish,"Outside the top four")
    XCTAssertEqual(tour.draws.last?.matches.compactMap(\.winner).count,3)
    XCTAssertTrue(tour.played.isEmpty)
    XCTAssertFalse(tour.sweep)
    XCTAssertNil(tour.enter())
    let next = ProTourSeason(player:.woman,difficulty:.easy,express:true,priorOrder:tour.standings.map(\.id))
    XCTAssertEqual(next.current?.seeds,tour.standings.map(\.id))
    XCTAssertTrue(next.field.allSatisfy { $0.points == 0 })
  }

  func testExpressAcrossRosterAndSaveReload() async throws {
    for (i,player) in AthleteModel.allCases.enumerated() {
      var tour = ProTourSeason(player:player,difficulty:.tough,seed:UInt64(i+1),express:true)
      for step in 0..<36 where !tour.complete {
        let stop = try XCTUnwrap(tour.current?.stop)
        if tour.canSkip && (step+i)%5 == 0 {
          XCTAssertTrue(tour.skip(stopID:stop.id))
        } else {
          let game = try XCTUnwrap(tour.enter())
          let copy = try JSONDecoder().decode(ProTourSeason.self,from:JSONEncoder().encode(tour))
          XCTAssertEqual(copy.active?.coach.sessionID,game.coach.sessionID)
          XCTAssertEqual(copy.scouting?.opponent,tour.scouting?.opponent)
          XCTAssertEqual(copy.randomState,tour.randomState)
          tour = copy
          try play(&tour,winning:(step+i)%3 != 0)
        }
      }
      XCTAssertTrue(tour.complete)
      XCTAssertEqual(Set(tour.receipts.map(\.id)).count,9)
      XCTAssertEqual(tour.receipts.last?.total,tour.receipts.reduce(0){ $0+$1.points })
      XCTAssertEqual(tour.draws.last?.seeds,Array(tour.standings.map(\.id).prefix(4)))
      XCTAssertTrue(tour.draws.flatMap(\.matches).allSatisfy { $0.winner != nil })
    }
  }

  func testPilotRelaunchAfterLossAndExpressOptIn() async throws {
    let url = saveURL()
    let store = SoloCareerStore(file:url)
    try store.startTour(owner:"A",player:.woman,difficulty:.medium)
    let id = try XCTUnwrap(store.progress(for:"A").tour?.id)
    for _ in 0..<2 {
      var game = try XCTUnwrap(store.enterTour(owner:"A",id:id)?.engine)
      for _ in 0..<game.settings.careerTarget { game.scoring.award(1) }
      try store.checkpoint(game,owner:"A")
      let expected = try XCTUnwrap(store.progress(for:"A").tour)
      let resumed = try XCTUnwrap(SoloCareerStore(file:url).progress(for:"A").tour)
      XCTAssertEqual(resumed.receipts.map(\.score),expected.receipts.map(\.score))
      XCTAssertEqual(resumed.scouting?.opponent,expected.scouting?.opponent)
      XCTAssertEqual(resumed.standings.map(\.points),expected.standings.map(\.points))
      XCTAssertEqual(resumed.calendar.count,2)
      XCTAssertFalse(resumed.canSkip)
    }
    try store.startTour(owner:"A",player:.sara,difficulty:.easy,express:true)
    let newID = try XCTUnwrap(store.progress(for:"A").tour?.id)
    try store.skipTourStop(owner:"A",id:id,stopID:ProTourStop.coast.id)
    XCTAssertEqual(store.progress(for:"A").tour?.receipts.count,0)
    try store.skipTourStop(owner:"A",id:newID,stopID:ProTourStop.coast.id)
    let saved = SoloCareerStore(file:url).progress(for:"A")
    XCTAssertEqual(saved.tour?.current?.stop.id,"major_01")
    XCTAssertEqual(saved.pastTours?.first?.receipts.count,2)
    XCTAssertEqual(saved.tour?.calendar.count,9)
  }

  func testWalkoverAdvancesEveryRoundWithoutPhantomResults() async throws {
    for stage in ProTourSeason.Stage.allCases {
      var tour = ProTourSeason(player:.sara,difficulty:.medium,seed:49,express:true)
      while !tour.complete, let match = tour.pending {
        if match.stage == stage || tour.current?.stop.isFinals == true {
          let stop = try XCTUnwrap(tour.current?.stop)
          let count = tour.meetings.count
          let game = try XCTUnwrap(tour.enter())
          XCTAssertTrue(tour.withdraw(stopID:stop.id,matchID:match.id))
          XCTAssertFalse(tour.checkpoint(game))
          XCTAssertFalse(tour.withdraw(stopID:stop.id,matchID:match.id))
          let record = try XCTUnwrap(tour.receipts.first { $0.id == stop.id })
          XCTAssertEqual(record.finish,"Withdrew")
          XCTAssertEqual(record.points,0)
          XCTAssertFalse(record.wonTitle)
          XCTAssertEqual(tour.meetings.count,count)
          tour = try JSONDecoder().decode(ProTourSeason.self,from:JSONEncoder().encode(tour))
        } else { try play(&tour,winning:true) }
      }
      XCTAssertTrue(tour.complete)
      XCTAssertEqual(tour.receipts.count,9)
    }
  }

  func testCrossDeviceResumeConflictAndRecovery() async throws {
    let file = saveURL()
    let local = SoloCareerStore(file:file)
    let owner = "player1"
    try local.startTour(owner:owner,player:.sara,difficulty:.medium,express:true)
    let snapshot = try XCTUnwrap(local.snapshot(owner))
    let id = try XCTUnwrap(snapshot.tour?.id)
    let game = try XCTUnwrap(local.enterTour(owner:owner,id:id))
    let data = try CareerArchive.pack(local.progress(for:owner),owner:owner)
    let hash = CareerArchive.hash(data)
    XCTAssertThrowsError(try CareerArchive.unpack(data,checksum:hash,owner:"player2"))
    XCTAssertThrowsError(try CareerArchive.unpack(data,checksum:"abc",owner:owner))
    XCTAssertThrowsError(try CareerArchive.pack(snapshot,owner:DemoProgressArchive.guest))
    let restored = try CareerArchive.unpack(data,checksum:hash,owner:owner)
    XCTAssertThrowsError(try local.restore(restored,owner:owner,replacing:snapshot))
    let phone = SoloCareerStore(file:saveURL())
    try phone.restore(restored,owner:owner,replacing:nil)
    XCTAssertEqual(phone.progress(for:owner).tour?.active?.coach.sessionID,game.engine.coach.sessionID)
    try local.restore(snapshot,owner:owner,replacing:local.snapshot(owner))
    let reopened = SoloCareerStore(file:file)
    XCTAssertNil(reopened.progress(for:owner).tour?.active)
    XCTAssertEqual(try reopened.recovery(owner)?.tour?.active?.coach.sessionID,game.engine.coach.sessionID)
    try reopened.removeAccount(owner)
    XCTAssertNil(try reopened.recovery(owner))
    XCTAssertNil(SoloCareerStore(file:file).snapshot(owner))
  }
}
