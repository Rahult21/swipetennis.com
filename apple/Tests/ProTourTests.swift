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
    XCTAssertEqual(game.settings.slamEvent,stop.id == "major_01" ? .australian : nil)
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
}
