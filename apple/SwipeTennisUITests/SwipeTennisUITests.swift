import XCTest

final class SwipeTennisUITests: XCTestCase {
  func testClubDoublesEntryAndLiveCourt() throws {
    let env = ProcessInfo.processInfo.environment
    guard let user = env["DOUBLES_USER"], let token = env["DOUBLES_TOKEN"] else {
      throw XCTSkip("Requires the local four-member doubles fixture.")
    }
    let app = XCUIApplication()
    app.launchEnvironment = ["SWIPETENNIS_LOCAL_TEST_URL":"http://127.0.0.1:8788/api/",
                             "SWIPETENNIS_LOCAL_TEST_USER":user,"SWIPETENNIS_LOCAL_TEST_TOKEN":token]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    app.buttons["yourClubs"].tap()
    let club = app.staticTexts["Doubles Test Club"].firstMatch
    XCTAssertTrue(club.waitForExistence(timeout:12))
    club.tap()
    let doubles = app.buttons["Doubles tournaments"].firstMatch
    for _ in 0..<5 where !doubles.isHittable { app.swipeUp() }
    doubles.tap()
    app.buttons["Create doubles tournament"].tap()
    app.textFields["Tournament name"].tap()
    app.textFields["Tournament name"].typeText("Club pairs")
    app.buttons.containing(NSPredicate(format:"label BEGINSWITH %@", "Partner")).firstMatch.tap()
    app.buttons["Bea"].firstMatch.tap()
    app.buttons["Create and invite partner"].tap()
    let start = app.buttons["Start doubles draw"]
    XCTAssertTrue(start.waitForExistence(timeout:12))
    XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:start)],timeout:15),.completed)
    start.tap()
    let play = app.buttons["Play doubles"]
    XCTAssertTrue(play.waitForExistence(timeout:8))
    play.tap()
    let score = app.staticTexts.containing(NSPredicate(format:"label BEGINSWITH %@", "Your team ")).firstMatch
    XCTAssertTrue(score.waitForExistence(timeout:24))
    app.buttons["Net"].tap()
    app.buttons["Baseline"].tap()
    let swing = app.coordinate(withNormalizedOffset:CGVector(dx:0.50,dy:0.62))
    swing.press(forDuration:0.07,thenDragTo:swing.withOffset(CGVector(dx:12,dy:-105)))
    let scored = app.staticTexts.matching(NSPredicate(format:"label MATCHES %@", "Your team ([1-9][0-9]* – [0-9]+|0 – [1-9][0-9]*)")).firstMatch
    XCTAssertTrue(scored.waitForExistence(timeout:15))
    app.buttons["Back"].tap()
    app.buttons["Concede match"].tap()
    app.buttons["Concede"].tap()
    let champions = app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@", "Champions ·")).firstMatch
    XCTAssertTrue(champions.waitForExistence(timeout:12))
  }

  func testDoublesNetAndBaselineViews() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    launchReady(app)
    let practice = app.buttons["lobbyPractice"]
    waitForHitTarget(practice)
    practice.tap()
    app.buttons["Doubles with bots"].tap()
    let feed = app.buttons["Feed ball"]
    XCTAssertTrue(feed.waitForExistence(timeout: 20))
    let rallyHits = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[1-9][0-9]* hits")).firstMatch
    app.buttons["Net"].tap()
    app.buttons["Lob"].tap()
    XCTAssertTrue(app.staticTexts["Partner chasing the lob"].exists)
    feed.tap()
    XCTAssertTrue(rallyHits.waitForExistence(timeout: 12))
    let net = XCTAttachment(screenshot: app.screenshot())
    net.name = "Net view after partner retrieves lob"
    net.lifetime = .keepAlways
    add(net)
    app.buttons["Baseline"].tap()
    XCTAssertTrue(feed.waitForExistence(timeout: 5))
    app.buttons["Crosscourt"].tap()
    XCTAssertTrue(app.staticTexts["Partner poaching · cover behind"].exists)
    feed.tap()
    XCTAssertTrue(rallyHits.waitForExistence(timeout: 12))
    let baseline = XCTAttachment(screenshot: app.screenshot())
    baseline.name = "Baseline view after partner poaches"
    baseline.lifetime = .keepAlways
    add(baseline)
    app.buttons["Done"].tap()
    XCTAssertTrue(app.buttons["Doubles with bots"].waitForExistence(timeout: 5))
  }

  private func launchReady(_ app: XCUIApplication) {
    if !app.launchArguments.contains("-completedQuickStartV1") {
      app.launchArguments += ["-completedQuickStartV1", "YES"]
    }
    app.launch()
  }

  private func openQuickStart(_ app: XCUIApplication) {
    app.buttons["lobbyPractice"].tap()
    let lesson = app.buttons["matchdayWarmup"]
    for _ in 0..<4 where !lesson.isHittable { app.swipeUp() }
    waitForHitTarget(lesson)
    lesson.tap()
  }

  private func startConfiguredMatch(_ app: XCUIApplication) {
    let play = app.buttons["matchdayQuickMatch"]
    XCTAssertTrue(play.waitForExistence(timeout: 20))
    for _ in 0..<4 where !play.isHittable { app.swipeDown() }
    play.tap()
    let start = app.buttons["startConfiguredMatch"]
    XCTAssertTrue(start.waitForExistence(timeout: 10))
    start.tap()
  }

  private func openPracticeSetup(_ app: XCUIApplication) {
    app.buttons["lobbyProfile"].tap()
    let setup = app.buttons["playPractice"]
    waitForHitTarget(setup)
    setup.tap()
  }

  private func chooseOpeningService(_ app: XCUIApplication, receive: Bool = true) {
    let call = app.buttons["coinHeads"]
    XCTAssertTrue(call.waitForExistence(timeout: 26))
    call.tap()
    let choice = app.buttons[receive ? "coinReceive" : "coinServe"]
    XCTAssertTrue(choice.waitForExistence(timeout: 10))
    choice.tap()
  }

  /// Finish a live point by returning playable balls until the highlight starts.
  private func playUntilHighlight(_ app: XCUIApplication, timeout: TimeInterval = 75) {
    let court = app.descendants(matching: .any)["livePracticeCourt"].firstMatch
    let end = Date().addingTimeInterval(timeout)
    while Date() < end && !app.buttons["Skip"].exists && !app.buttons["nextPracticePoint"].exists && !app.buttons["replayPracticePoint"].exists {
      if court.exists && court.value as? String == "Swipe to hit" {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.77))
        let finish = start.withOffset(CGVector(dx: -30, dy: -120))
        start.press(forDuration: 0.05, thenDragTo: finish)
      } else { RunLoop.current.run(until: Date().addingTimeInterval(0.15)) }
    }
  }

  func testMatchMusicSwitchIsIndependent() {
    let app = XCUIApplication()
    launchReady(app)
    let audio = app.buttons["lobbyAudio"]
    waitForHitTarget(audio)
    audio.tap()
    let lobby = app.switches["lobbyBeat"].firstMatch
    XCTAssertTrue(lobby.waitForExistence(timeout: 8))
    let previous = lobby.value as? String
    checkSwitch(app.switches["matchLaunchMusic"].firstMatch)
    XCTAssertEqual(lobby.value as? String, previous)
  }

  func testRemySleevelessArmAtCoinToss() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-sound","NO","-athleteModel","Remy","-kitShirt","Sleeveless",
                           "-kitColor","Midnight","-kitBottomColor","White"]
    launchReady(app)
    startConfiguredMatch(app)
    let tails = app.buttons["coinTails"]
    XCTAssertTrue(tails.waitForExistence(timeout:45))
    waitForHitTarget(tails)
    let view = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    view.name = "Remy sleeveless arm at the net"
    view.lifetime = .keepAlways
    add(view)
  }

  func testSkipToCourtAndChangeBothCloseCameraAngles() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["-sound","YES","-matchViewpoint","Player follow"]
    launchReady(app)
    startConfiguredMatch(app)
    for id in ["skipMatchIntro", "skipMatchToss"] {
      let skip = app.buttons[id]
      XCTAssertTrue(skip.waitForExistence(timeout: 15))
      skip.tap()
    }
    for angle in ["Close baseline", "Over the shoulder", "Player follow"] {
      let camera = app.buttons["matchCameraMenu"]
      XCTAssertTrue(camera.waitForExistence(timeout: 10))
      camera.tap()
      let option = app.buttons[angle]
      XCTAssertTrue(option.waitForExistence(timeout: 3))
      option.tap()
      XCTAssertEqual(camera.value as? String, angle)
    }
  }

  func testCallCoinAndChooseToServeOnTheMatchCourt() {
    let app = XCUIApplication()
    app.launchArguments = ["-sound","NO","-athleteModel","Bea"]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    startConfiguredMatch(app)
    let tails = app.buttons["coinTails"]
    let matchup = app.descendants(matching:.any)["introWins"].firstMatch
    let stats = app.descendants(matching:.any)["introStats"].firstMatch
    let skip = app.buttons["skipMatchIntro"]
    XCTAssertTrue(skip.waitForExistence(timeout:15))
    func capture(_ scene: String) {
      let aerial = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
      aerial.name = scene; aerial.lifetime = .keepAlways; add(aerial)
    }
    Thread.sleep(forTimeInterval:1.3)
    capture("Tournament grounds")
    XCTAssertTrue(stats.waitForExistence(timeout:9))
    XCTAssertFalse(matchup.exists)
    XCTAssertFalse(tails.exists)
    capture("Stadium approach")
    XCTAssertTrue(matchup.waitForExistence(timeout:12))
    XCTAssertFalse(stats.exists)
    capture("Centre court")
    XCTAssertTrue(matchup.waitForNonExistence(timeout:7))
    capture("Gallery and court")
    XCTAssertTrue(tails.waitForExistence(timeout:12))
    XCTAssertFalse(matchup.exists)
    waitForHitTarget(tails)
    XCTAssertTrue(app.staticTexts["coinTossQuestion"].exists)
    let opening = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    opening.name = "Players and umpire at the net"; opening.lifetime = .keepAlways; add(opening)
    tails.tap()
    capture("Umpire toss")
    let result = app.staticTexts["coinTossFace"]
    XCTAssertTrue(result.waitForExistence(timeout:8))
    let face = result.label
    XCTAssertTrue(["Heads","Tails"].contains(face))
    capture("Coin showing " + face)
    let choose = app.buttons["coinServe"]
    XCTAssertTrue(choose.waitForExistence(timeout:10))
    choose.tap()
    let welcome = app.staticTexts["matchOpeningReady"]
    XCTAssertTrue(welcome.waitForExistence(timeout:3))
    XCTAssertTrue(welcome.waitForNonExistence(timeout:10))
    XCTAssertTrue(app.buttons["Pause practice"].waitForExistence(timeout:15))
    XCTAssertFalse(tails.exists)
    let serve = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    serve.name = "Server at the baseline"; serve.lifetime = .keepAlways; add(serve)
  }

  private func startArena(_ name: String) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["-sound","YES"]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    openPracticeSetup(app)
    let arena = app.buttons["chooseArena"]
    for _ in 0..<5 where !arena.isHittable { app.swipeUp() }
    arena.tap()
    app.buttons[name].tap()
    let quick = app.buttons["quickGuestPlay"]
    let formTop = app.navigationBars.firstMatch.frame.maxY+18
    for _ in 0..<5 where !quick.isHittable || quick.frame.midY < formTop { app.swipeDown() }
    quick.tap()
    let start = app.buttons["startPractice"]
    XCTAssertTrue(start.waitForExistence(timeout:15))
    start.tap()
    return app
  }

  func testLobbyNewMatchThenResumeSavedMatch() {
    continueAfterFailure = false
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1", "YES", "-sound", "NO"]
    launchReady(app)
    startConfiguredMatch(app)
    let skip = app.buttons["skipMatchIntro"]
    if skip.waitForExistence(timeout: 12) { skip.tap() }
    let heads = app.buttons["coinHeads"]
    waitForHitTarget(heads, timeout: 26)
    heads.tap()
    let serve = app.buttons["coinServe"]
    waitForHitTarget(serve, timeout: 20)
    serve.tap()
    let pause = app.buttons["Pause practice"]
    waitForHitTarget(pause, timeout: 25)
    pause.tap()
    let save = app.buttons["saveAndLeave"]
    waitForHitTarget(save)
    save.tap()
    let resume = app.buttons["matchdayResume"]
    waitForHitTarget(resume, timeout: 20)
    resume.tap()
    waitForHitTarget(pause, timeout: 25)
    pause.tap()
    waitForHitTarget(save)
    XCTAssertEqual(app.state, .runningForeground)
  }

  func testSkipIntroReachesToss() {
    let app = XCUIApplication()
    app.launchArguments = ["-sound","YES"]
    launchReady(app)
    startConfiguredMatch(app)
    let skip = app.buttons["skipMatchIntro"]
    XCTAssertTrue(skip.waitForExistence(timeout:12))
    skip.tap()
    XCTAssertTrue(app.buttons["coinHeads"].waitForExistence(timeout:5))
    XCTAssertFalse(skip.exists)
  }

  func testClayFlyoverBeforeCoinToss() {
    let app = startArena("Copper Terraces · Clay")
    let title = app.staticTexts["Copper Terraces"]
    XCTAssertTrue(title.waitForExistence(timeout:12))
    XCTAssertTrue(app.staticTexts["CLAY COURT"].exists)
    let begin = Date()
    Thread.sleep(forTimeInterval:2)
    let aerial = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    aerial.name = "Clay grounds"; aerial.lifetime = .keepAlways; add(aerial)
    XCTAssertTrue(app.descendants(matching:.any)["introWins"].firstMatch.waitForExistence(timeout:13))
    Thread.sleep(forTimeInterval:1.3)
    let descent = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    descent.name = "Clay descent"; descent.lifetime = .keepAlways; add(descent)
    XCTAssertTrue(app.buttons["coinHeads"].waitForExistence(timeout:26))
    XCTAssertGreaterThan(Date().timeIntervalSince(begin),14)
    Thread.sleep(forTimeInterval:2)
    let toss = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    toss.name = "Clay toss"; toss.lifetime = .keepAlways; add(toss)
    XCTAssertFalse(title.exists)
  }

  func testHarborCoinTossWithTheWomanUmpire() {
    let app = startArena("Harbor Glass · Hard")
    let heads = app.buttons["coinHeads"]
    XCTAssertTrue(heads.waitForExistence(timeout:26))
    waitForHitTarget(heads)
    XCTAssertFalse(app.staticTexts["coinTossQuestion"].exists)
    let opening = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    opening.name = "Woman umpire at Harbor Glass"; opening.lifetime = .keepAlways; add(opening)
    heads.tap()
    let receive = app.buttons["coinReceive"]
    XCTAssertTrue(receive.waitForExistence(timeout:10))
    receive.tap()
    XCTAssertFalse(app.staticTexts["matchOpeningReady"].exists)
    XCTAssertTrue(heads.waitForNonExistence(timeout:10))
    XCTAssertTrue(app.buttons["Pause practice"].waitForExistence(timeout:15))
  }

  func testDefaultShowsScoreAndResumesWithoutPointRecap() {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES"]
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "ordinaryPoint"
    launchReady(app)
    app.buttons["matchdayResume"].tap()
    let score = app.descendants(matching:.any)["betweenPointScore"].firstMatch
    XCTAssertTrue(score.waitForExistence(timeout:35))
    let board = app.descendants(matching:.any)["pointScoreboard"].firstMatch
    XCTAssertTrue(board.exists)
    for row in ["Alex, 3 games, 15 points","Morgan, 2 games, 40 points"] {
      XCTAssertTrue(board.descendants(matching:.any).matching(NSPredicate(format:"label == %@",row)).firstMatch.exists)
    }
    let quote = app.staticTexts.containing(NSPredicate(format:"label BEGINSWITH %@", "Next point, fresh start.")).firstMatch
    XCTAssertTrue(quote.exists)
    XCTAssertLessThan(board.frame.maxY,quote.frame.minY)
    XCTAssertFalse(app.buttons["Skip"].exists)
    XCTAssertFalse(app.buttons["nextPracticePoint"].exists)
    let capture = XCTAttachment(screenshot:app.screenshot())
    capture.name = "Full score above quote between points"; capture.lifetime = .keepAlways; add(capture)
    let gone = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:score)
    XCTAssertEqual(XCTWaiter.wait(for:[gone],timeout:8),.completed)
    XCTAssertTrue(app.buttons["Pause practice"].waitForExistence(timeout:8))
  }

  func testOrdinaryPointShowsScoreThenResultWithoutReplayControl() {
    let app = XCUIApplication()
    app.launchArguments = ["-showPointResults","YES"]
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "ordinaryPoint"
    launchReady(app)
    app.buttons["matchdayResume"].tap()
    XCTAssertTrue(app.descendants(matching:.any)["betweenPointScore"].firstMatch.waitForExistence(timeout:10))
    XCTAssertTrue(app.buttons["nextPracticePoint"].waitForExistence(timeout:10))
    XCTAssertFalse(app.buttons["replayPracticePoint"].exists)
  }

  func testMatchWinningNetRallyReplaysWithScoreBeforeHandshake() {
    let app = XCUIApplication()
    app.launchArguments = ["-showPointResults","NO","-sound","YES"]
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "finalNetRally"
    launchReady(app)
    app.buttons["matchdayResume"].tap()
    let stage = app.staticTexts["playingHighlight"]
    XCTAssertTrue(stage.waitForExistence(timeout:35))
    XCTAssertTrue(app.descendants(matching:.any)["pointScoreboard"].firstMatch.exists)
    let handshake = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@", "At the net"),object:stage)
    XCTAssertEqual(XCTWaiter.wait(for:[handshake],timeout:12),.completed)
    let caption = app.descendants(matching:.any).matching(NSPredicate(
      format:"identifier IN %@", ["netGreetingFirst","netGreetingReply"])).firstMatch
    let showsCaption = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == true"),object:caption)
    showsCaption.isInverted = true
    XCTAssertEqual(XCTWaiter.wait(for:[showsCaption],timeout:8),.completed)
    XCTAssertTrue(app.buttons["nextPracticePoint"].waitForExistence(timeout:35))
  }

  func testFinishedQuickMatchReturnsToMainCourt() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "finalNetRally"
    launchReady(app)
    app.buttons["matchdayResume"].tap()
    let result = app.buttons["nextPracticePoint"]
    XCTAssertTrue(result.waitForExistence(timeout: 45))
    XCTAssertEqual(result.label, "Return to Court")
    XCTAssertTrue(app.staticTexts["Match coachability"].exists)
    result.tap()
    XCTAssertTrue(app.buttons["matchdayQuickMatch"].waitForExistence(timeout: 16))
    XCTAssertFalse(app.buttons["matchdayResume"].exists)
  }

  func testAutomaticHighlightFinishesAfterReturningToTheApp() {
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "finalNetRally"
    launchReady(app)
    app.buttons["matchdayResume"].tap()
    XCTAssertTrue(app.staticTexts["playingHighlight"].waitForExistence(timeout:35))
    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(app.buttons["nextPracticePoint"].waitForExistence(timeout:35))
    XCTAssertFalse(app.buttons["Skip"].exists)
  }

  func testMatchPointAutomaticallyWalksToTheNetBeforeShowingTheResult() throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-sound","NO"]
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "1"
    launchReady(app)
    let resume = app.buttons["matchdayResume"]
    XCTAssertTrue(resume.waitForExistence(timeout:20))
    resume.tap()
    let panel = app.staticTexts["playingHighlight"]
    let walk = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == true AND label == %@", "At the net"),object:panel)
    XCTAssertEqual(XCTWaiter.wait(for:[walk],timeout:75),.completed)
    let wide = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    wide.name = "Final walk from midcourt"; wide.lifetime = .keepAlways; add(wide)
    let greeting = app.descendants(matching:.any)["netGreetingFirst"].firstMatch
    XCTAssertTrue(greeting.waitForExistence(timeout:30))
    let clasp = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    clasp.name = "Handshake and parting words"; clasp.lifetime = .keepAlways; add(clasp)
    let reply = app.descendants(matching:.any)["netGreetingReply"].firstMatch
    XCTAssertTrue(reply.waitForExistence(timeout:6))
    let response = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    response.name = "Opponent replies at the net"; response.lifetime = .keepAlways; add(response)
    XCTAssertTrue(app.buttons["nextPracticePoint"].waitForExistence(timeout:25))
    XCTAssertFalse(panel.exists)
  }

  func testCalledCoinSurvivesSavingAndReopeningTheCourt() {
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    startConfiguredMatch(app)
    let heads = app.buttons["coinHeads"]
    XCTAssertTrue(heads.waitForExistence(timeout:26))
    heads.tap()
    XCTAssertTrue(app.buttons["coinReceive"].waitForExistence(timeout:12))
    app.buttons["Pause practice"].tap()
    assertPauseActions(in: app)
    app.buttons["saveAndLeave"].tap()
    app.terminate()
    launchReady(app)
    let resume = app.buttons["matchdayResume"]
    XCTAssertTrue(resume.waitForExistence(timeout:20))
    resume.tap()
    let serve = app.buttons["coinServe"]
    XCTAssertTrue(serve.waitForExistence(timeout:20))
    XCTAssertFalse(heads.exists)
    serve.tap()
    XCTAssertTrue(app.buttons["Pause practice"].waitForExistence(timeout:15))
  }

  func testFullCourtAndPauseInBothOrientations() {
    let app = XCUIApplication()
    app.launchArguments += ["-showPointResults", "YES"]
    defer { XCUIDevice.shared.orientation = .portrait }
    for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
      XCUIDevice.shared.orientation = orientation
      launchReady(app)
      startConfiguredMatch(app)
      chooseOpeningService(app)
      // Hold the player's service turn so the result sheet cannot cover the
      // court during the orientation, framing and pause assertions.
      let next = app.buttons["nextPracticePoint"]
      XCTAssertTrue(next.waitForExistence(timeout:90))
      if orientation == .landscapeLeft {
        XCTAssertFalse(app.descendants(matching: .any)["pointCoachSummary"].exists)
        app.buttons["pointCoachDetails"].tap()
        XCTAssertTrue(app.navigationBars["Point details"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
      }
      next.tap()
      let pause = app.buttons["Pause practice"]
      XCTAssertTrue(pause.waitForExistence(timeout: 18))
      let court = app.descendants(matching: .any)["livePracticeCourt"].firstMatch
      XCTAssertTrue(court.exists)
      XCTAssertFalse(app.descendants(matching: .any)["practiceScoreboard"].exists)
      let settled = expectation(for: NSPredicate(format: "value == %@", "On court"), evaluatedWith: court)
      XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 30), .completed)
      let screen = XCUIScreen.main.screenshot()
      let photo = XCTAttachment(screenshot: screen)
      photo.name = orientation == .portrait ? "Full court portrait" : "Full court landscape"
      photo.lifetime = .keepAlways; add(photo)
      XCTAssertEqual(court.frame.width, app.frame.width, accuracy: 4)
      XCTAssertEqual(court.frame.height, app.frame.height, accuracy: 4)
      XCTAssertTrue(pause.isHittable)
      pause.tap()
      assertPauseActions(in: app)
      app.buttons["startPractice"].tap()
      XCTAssertTrue(pause.waitForExistence(timeout: 8))
      app.terminate()
    }
  }

  private func assertPauseActions(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(app.navigationBars["Match paused"].waitForExistence(timeout: 8), file: file, line: line)
    let resume = app.buttons["startPractice"]
    let save = app.buttons["saveAndLeave"]
    let discard = app.buttons["discardMatch"]
    for (button, label) in [(resume, "Resume"), (save, "Save and Exit"), (discard, "Exit Without Saving")] {
      XCTAssertTrue(button.isHittable, label, file: file, line: line)
      XCTAssertEqual(button.label, label, file: file, line: line)
    }
    XCTAssertLessThan(resume.frame.minY, save.frame.minY, file: file, line: line)
    XCTAssertLessThan(save.frame.minY, discard.frame.minY, file: file, line: line)
  }

  private func waitForHitTarget(_ element: XCUIElement, timeout: TimeInterval = 12) {
    let available = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == true AND hittable == true"),object:element)
    XCTAssertEqual(XCTWaiter.wait(for:[available],timeout:timeout),.completed)
  }

  private func scrollToLockerRow(_ element: XCUIElement, in app: XCUIApplication, towardTop: Bool = false) {
    let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.39))
    let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.84))
    func visible() -> Bool {
      guard element.exists, element.isHittable else { return false }
      let center = element.frame.midY
      return center > app.navigationBars.firstMatch.frame.maxY + 10 && center < app.frame.maxY - 40
    }
    for _ in 0..<7 where !visible() {
      (towardTop ? upper : lower).press(forDuration: 0.06, thenDragTo: towardTop ? lower : upper)
    }
    XCTAssertTrue(visible(), element.debugDescription)
  }

  func testMaraMovesInFacePreview() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-athleteModel", "Mara", "-kitProp", "None"]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    let avatar = app.buttons["playerOutfits"]
    waitForHitTarget(avatar)
    avatar.tap()
    let preview = app.descendants(matching: .any)["kitPreview"].firstMatch
    let front = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@ AND label BEGINSWITH %@", "Front view", "Mara"), object: preview)
    XCTAssertEqual(XCTWaiter.wait(for: [front], timeout: 20), .completed)
    let face = app.buttons["Face"]
    if !face.isHittable { app.swipeUp() }
    face.tap()
    let rendered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@ AND label BEGINSWITH %@", "Face view", "Mara"), object: preview)
    XCTAssertEqual(XCTWaiter.wait(for: [rendered], timeout: 20), .completed)
    func hairPixels() throws -> [UInt8] {
      let frame = try XCTUnwrap(preview.screenshot().image.cgImage)
      let box = CGRect(x: CGFloat(frame.width)*0.15, y: 0,
                       width: CGFloat(frame.width)*0.71, height: CGFloat(frame.height)*0.62)
      let crown = try XCTUnwrap(frame.cropping(to: box))
      var values = [UInt8](repeating: 0,count: 96*64)
      values.withUnsafeMutableBytes { data in
        let ctx = CGContext(data: data.baseAddress,width:96,height:64,bitsPerComponent:8,bytesPerRow:96,
                            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
        ctx.draw(crown,in:CGRect(x:0,y:0,width:96,height:64))
      }
      return values
    }
    let first = try hairPixels()
    var differences = 0
    for _ in 0..<4 {
      RunLoop.current.run(until: Date().addingTimeInterval(0.55))
      let next = try hairPixels()
      differences = max(differences, zip(first,next).filter { abs(Int($0.0)-Int($0.1)) > 7 }.count)
    }
    XCTAssertGreaterThan(differences, 6, "Expected wind to move the rendered portrait in Avatar Face.")
    let portrait = XCTAttachment(screenshot: preview.screenshot())
    portrait.name = "Mara face in motion"
    portrait.lifetime = .keepAlways
    add(portrait)
  }

  #if ENABLE_PLAYER_CREATOR
  // Seed Photos with two copies of the bundled TourRaul portrait on a fresh simulator.
  // Opt in explicitly to keep this test out of personal photo libraries.
  func testCreatePlayerPhotoRoundTrip() throws {
    #if targetEnvironment(simulator)
    try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Create My Player QA")
    let app = XCUIApplication()
    app.launchArguments = ["-sound","NO"]
    launchReady(app)
    let avatars = app.buttons["playerOutfits"]
    waitForHitTarget(avatars,timeout:60)
    avatars.tap()
    let editor = app.buttons["customAvatarEditor"]
    waitForHitTarget(editor,timeout:60)
    editor.tap()
    let choose = app.buttons["choosePlayerPhoto"]
    waitForHitTarget(choose,timeout:60)
    func capture(_ title: String) {
      let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
      shot.name = title
      shot.lifetime = .keepAlways
      add(shot)
    }
    XCTAssertFalse(app.buttons["Male"].exists)
    XCTAssertFalse(app.buttons["Female"].exists)
    XCTAssertTrue(app.buttons["combinePlayerPhotos"].exists)
    capture("Create")
    func pick(_ x: CGFloat) {
      choose.tap()
      let photos = app.buttons["Photos"].firstMatch
      _ = photos.waitForExistence(timeout:10)
      Thread.sleep(forTimeInterval:3)
      // The remote Photos sheet sits above the app’s own collection view.
      app.coordinate(withNormalizedOffset:CGVector(dx:x,dy:0.402)).tap()
    }
    pick(0.84)  // simulator landscape
    XCTAssertTrue(app.staticTexts["faceError"].firstMatch.waitForExistence(timeout:12))
    waitForHitTarget(choose,timeout:60)
    pick(0.15)
    let save = app.buttons["saveCustomAvatar"]
    guard save.waitForExistence(timeout:60) else {
      capture("Fit failed")
      let error = app.staticTexts["faceError"].firstMatch
      XCTFail(error.exists ? error.label : "Player preview did not appear")
      return
    }
    Thread.sleep(forTimeInterval:3)
    capture("Preview")
    app.buttons["Female"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Female"].firstMatch.isSelected)
    Thread.sleep(forTimeInterval:2)
    capture("Custom alternate body")
    app.buttons["Male"].firstMatch.tap()
    app.buttons["Body"].firstMatch.tap()
    Thread.sleep(forTimeInterval:2)
    capture("Player")
    save.tap()
    waitForHitTarget(editor,timeout:60)
    app.terminate()
    launchReady(app)
    waitForHitTarget(avatars,timeout:60)
    avatars.tap()
    let selected = app.buttons["personalPlayer"]
    waitForHitTarget(selected,timeout:60)
    XCTAssertTrue(selected.isSelected)
    XCTAssertEqual(selected.label,"My Player")
    let stock = app.scrollViews["menRoster"].buttons["Man"]
    waitForHitTarget(stock,timeout:60)
    XCTAssertFalse(stock.isSelected)
    stock.tap()
    XCTAssertTrue(stock.isSelected)
    XCTAssertFalse(selected.isSelected)
    selected.tap()
    XCTAssertTrue(selected.isSelected)
    let active = app.switches["useCustomFace"].firstMatch
    scrollToLockerRow(active,in:app)
    XCTAssertTrue(active.exists)
    capture("Saved")
    app.terminate()
    checkAvatarLiveAndReplay(player:"Man",opponent:"Ellis")
    #endif
  }

  // Use two copies of the same fixture portrait as the first items in
  // the dedicated simulator. This exercises the ordered Photos selection.
  func testMultiplePhotosCreatePlayer() throws {
    #if targetEnvironment(simulator)
    try XCTSkipUnless(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] == "Create My Player QA")
    let app = XCUIApplication()
    app.launchArguments = ["-sound","NO"]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    for key in ["playerOutfits","customAvatarEditor","combinePlayerPhotos"] {
      let button = app.buttons[key]
      waitForHitTarget(button,timeout:60)
      button.tap()
    }
    let photos = app.buttons["Photos"].firstMatch
    _ = photos.waitForExistence(timeout:10)
    Thread.sleep(forTimeInterval:3)
    for x: CGFloat in [0.15,0.50] {
      app.coordinate(withNormalizedOffset:CGVector(dx:x,dy:0.402)).tap()
    }
    let addButton = app.buttons["Add"].firstMatch
    waitForHitTarget(addButton,timeout:30)
    addButton.tap()
    XCTAssertTrue(app.buttons["saveCustomAvatar"].waitForExistence(timeout:60))
    XCTAssertTrue(app.buttons["Female"].firstMatch.exists)
    XCTAssertFalse(app.staticTexts["faceError"].exists)
    Thread.sleep(forTimeInterval:2)
    let picture = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    picture.name = "Preview from two photos"
    picture.lifetime = .keepAlways
    add(picture)
    #endif
  }

  func testScanGuideShowsAllThreeTargetsWithoutCameraAccess() {
    let app = XCUIApplication()
    app.launchArguments = ["-sound","NO"]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    for key in ["playerOutfits","customAvatarEditor","faceScanGuide"] {
      let button = app.buttons[key]
      waitForHitTarget(button)
      button.tap()
    }
    for (title, instruction) in [("Front","Look straight ahead"), ("Left","Turn slightly to your left"),
                                  ("Right","Turn slightly to your right")] {
      let segment = app.segmentedControls.firstMatch.buttons[title]
      waitForHitTarget(segment)
      segment.tap()
      XCTAssertTrue(segment.isSelected)
      XCTAssertTrue(app.staticTexts[instruction].firstMatch.waitForExistence(timeout:5))
      let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
      shot.name = title
      shot.lifetime = .keepAlways
      add(shot)
    }
  }

  func testFaceScanStaysVisibleForFixedFaces() {
    XCUIDevice.shared.orientation = .portrait
    for model in ["Sara","Raul"] {
      let app = XCUIApplication()
      app.launchArguments = ["-athleteModel",model,"-sound","NO"]
      launchReady(app)
      let avatars = app.buttons["playerOutfits"]
      waitForHitTarget(avatars)
      avatars.tap()
      let editor = app.buttons["customAvatarEditor"]
      waitForHitTarget(editor)
      XCTAssertEqual(editor.label,"Create My Player")
      editor.tap()
      XCTAssertFalse(app.segmentedControls.firstMatch.exists)
      XCTAssertTrue(app.buttons["combinePlayerPhotos"].exists)
      XCTAssertTrue(app.buttons["choosePlayerPhoto"].exists)
      app.navigationBars["Create My Player"].buttons.element(boundBy:0).tap()
      waitForHitTarget(editor)
      XCTAssertTrue(app.buttons[model].isSelected)
      app.terminate()
    }
  }

  #endif

  func testProfileMediaAndAvatarControls() {
    let app = XCUIApplication()
    app.launchArguments = ["-athleteModel","Icon player"]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    let profile = app.buttons["lobbyProfile"]
    waitForHitTarget(profile)
    profile.tap()
    let pronunciation = app.descendants(matching: .any)["namePronunciation"].firstMatch
    waitForHitTarget(pronunciation)
    pronunciation.tap()
    let pronunciationPage = app.navigationBars["Name pronunciation"]
    XCTAssertTrue(pronunciationPage.waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["recordPronunciation"].isHittable)
    pronunciationPage.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.switches["matchScoreVoice"].firstMatch.exists)
    app.navigationBars["Settings"].buttons.element(boundBy: 0).tap()

    app.buttons["playerOutfits"].tap()
    XCTAssertTrue(app.scrollViews["womenRoster"].waitForExistence(timeout: 8))
    let fitter = app.descendants(matching: .any)["customAvatarEditor"].firstMatch
    #if ENABLE_PLAYER_CREATOR
    for _ in 0..<4 where !fitter.isHittable { app.swipeUp() }
    waitForHitTarget(fitter)
    fitter.tap()
    XCTAssertTrue(app.navigationBars["Create My Player"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["choosePlayerPhoto"].exists)
    XCTAssertTrue(app.buttons["takeSelfie"].exists)
    XCTAssertFalse(app.buttons["saveCustomAvatar"].exists)
    #if targetEnvironment(simulator)
    XCTAssertTrue(app.staticTexts["faceCaptureUnavailable"].waitForExistence(timeout:5))
    #else
    XCTAssertTrue(app.buttons["startFaceScan"].waitForExistence(timeout:5))
    #endif
    #else
    XCTAssertFalse(fitter.exists)
    XCTAssertFalse(app.buttons["Create My Player"].exists)
    XCTAssertTrue(app.scrollViews["menRoster"].exists)
    #endif
  }

  func testAvatarsOpensFromLobbyAndReopensAfterPreview() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES","-athleteModel","Raul","-sound","NO"]
    launchReady(app)
    let avatars = app.buttons["playerOutfits"]
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    for _ in 0..<2 {
      waitForHitTarget(avatars, timeout:20)
      avatars.tap()
      XCTAssertTrue(app.scrollViews["menRoster"].waitForExistence(timeout:10))
      XCTAssertTrue(preview.waitForExistence(timeout:10))
      let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Front view"),object:preview)
      XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:30),.completed)
      XCTAssertEqual(app.state, .runningForeground)
      app.navigationBars.buttons.element(boundBy:0).tap()
      XCTAssertTrue(preview.waitForNonExistence(timeout:10))
    }
    waitForHitTarget(avatars, timeout:15)
  }

  func testAvatarSelectionPortraitAndHomePersistence() {
    let app = XCUIApplication()
    launchReady(app)
    let avatar = app.buttons["playerOutfits"]
    XCTAssertTrue(avatar.waitForExistence(timeout:15))
    XCTAssertEqual(avatar.label,"Avatars")
    avatar.tap()
    let mara = app.buttons["Mara"]
    XCTAssertTrue(mara.waitForExistence(timeout:10))
    mara.tap()
    XCTAssertTrue(app.staticTexts["Chip-and-Charger"].exists || app.descendants(matching:.any)["avatarSpecialty"].firstMatch.label.contains("Chip-and-Charger"))
    let face = app.buttons["Face"]
    if !face.isHittable { app.swipeUp() }
    face.tap()
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    let rendered = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Face view"),object:preview)
    XCTAssertEqual(XCTWaiter.wait(for:[rendered],timeout:20),.completed)
    if let frame = preview.screenshot().image.cgImage {
      let center = CGRect(x:CGFloat(frame.width)*0.34,y:CGFloat(frame.height)*0.13,
                          width:CGFloat(frame.width)*0.32,height:CGFloat(frame.height)*0.72)
      let crop = frame.cropping(to:center)!
      var values = [UInt8](repeating:0,count:32*32)
      values.withUnsafeMutableBytes { bytes in
        let gray = CGContext(data:bytes.baseAddress,width:32,height:32,bitsPerComponent:8,bytesPerRow:32,
                             space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
        gray.draw(crop,in:CGRect(x:0,y:0,width:32,height:32))
      }
      XCTAssertGreaterThan(Int(values.max()!)-Int(values.min()!),40,"Face is missing from the portrait")
    } else { XCTFail("Missing Face preview") }
    let photo = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    photo.name = "Mara portrait"; photo.lifetime = .keepAlways; add(photo)
    app.navigationBars.buttons.element(boundBy:0).tap()
    let hero = app.descendants(matching:.any)["homeAthlete"].firstMatch
    XCTAssertTrue(hero.waitForExistence(timeout:15))
    XCTAssertEqual(hero.value as? String,"Mara")
    app.terminate()
    launchReady(app)
    XCTAssertTrue(hero.waitForExistence(timeout:15))
    XCTAssertEqual(hero.value as? String,"Mara")
    let home = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    home.name = "Autograph court"; home.lifetime = .keepAlways; add(home)
  }

  private func checkSwitch(_ toggle: XCUIElement) {
    XCTAssertTrue(toggle.exists)
    let original = (toggle.value as? String ?? "0")
    let control = toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
    control.tap()
    let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", original), object: toggle)
    XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
    control.tap()
  }

  func testCourtHasFourWorkingTopActionsAndTwoRowsOfShortcuts() {
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    waitForHitTarget(app.buttons["lobbyAudio"])
    XCTAssertFalse(app.tabBars.firstMatch.exists)
    XCTAssertTrue(app.descendants(matching: .any)["homeAthlete"].firstMatch.exists)
    let play = app.buttons["matchdayResume"].exists ? app.buttons["matchdayResume"] : app.buttons["matchdayQuickMatch"]
    XCTAssertTrue(play.isHittable)
    let first = ["yourClubs", "playerOutfits", "soloCareer"].map { app.buttons[$0] }
    let second = ["quickCup", "lobbyPractice", "lobbyJournal"].map { app.buttons[$0] }
    for row in [first, second] {
      for item in row { XCTAssertTrue(item.isHittable) }
      XCTAssertLessThan(row[0].frame.midX, row[1].frame.midX)
      XCTAssertLessThan(row[1].frame.midX, row[2].frame.midX)
      XCTAssertEqual(row[0].frame.midY, row[2].frame.midY, accuracy: 2)
    }
    XCTAssertLessThan(first[0].frame.midY, second[0].frame.midY)
    XCTAssertGreaterThan(play.frame.minY, second[2].frame.maxY)
    XCTAssertGreaterThan(play.frame.maxY, app.frame.minY+app.frame.height*0.90)
    let playArea = app.buttons["matchdayResume"].exists
      ? play.frame.union(app.buttons["matchdayQuickMatch"].frame) : play.frame
    XCTAssertGreaterThan(playArea.width, app.frame.width * 0.95)
    let layout = XCTAttachment(screenshot: app.screenshot())
    layout.name = "Court navigation"; layout.lifetime = .keepAlways; add(layout)

    for (id, title) in [("lobbyAudio","Audio"), ("lobbyTrophies","Trophies won"),
                        ("lobbyStats","Stats"), ("lobbyProfile","Settings"),
                        ("lobbyPractice","Practice"), ("lobbyJournal","Journal")] {
      let button = app.buttons[id]
      waitForHitTarget(button)
      button.tap()
      let page = app.navigationBars[title]
      XCTAssertTrue(page.waitForExistence(timeout: 10), id)
      XCTAssertFalse(app.tabBars.firstMatch.exists)
      if id == "lobbyAudio" {
        XCTAssertTrue(app.switches["courtSounds"].firstMatch.exists)
      } else if id == "lobbyStats" {
        let regions = app.segmentedControls["statsScope"]
        let metrics = app.segmentedControls["statsMetric"]
        for region in ["World", "City", "Club"] { XCTAssertTrue(regions.buttons[region].exists) }
        for metric in ["Top players", "CP leaders", "Most wins"] { XCTAssertTrue(metrics.buttons[metric].exists) }
        regions.buttons["City"].tap()
        XCTAssertTrue(regions.buttons["City"].isSelected)
        regions.buttons["World"].tap()
        metrics.buttons["CP leaders"].tap()
        XCTAssertTrue(app.buttons["CP records by point, game and set"].exists)
      } else if id == "lobbyProfile" {
        checkSwitch(app.switches["racketHaptics"].firstMatch)
      } else if id == "lobbyPractice" {
        XCTAssertTrue(app.buttons["matchdayWarmup"].exists)
        XCTAssertTrue(app.buttons["coachRules"].exists)
        XCTAssertTrue(app.staticTexts["Daily pressure challenge"].exists)
      } else if id == "lobbyJournal" {
        XCTAssertTrue(app.staticTexts["stRating"].exists)
        XCTAssertTrue(app.staticTexts["Highest points in a match"].exists)
      }
      page.buttons.element(boundBy:0).tap()
    }
  }

  func testServeDragSeparationAndForwardSwipeFromTheBaseline() {
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "empty"
    launchReady(app)
    startConfiguredMatch(app)
    chooseOpeningService(app, receive: false)
    let status = app.descendants(matching:.any)["serveControlStatus"].firstMatch
    func waitForStatus(_ label: String, timeout: Double = 10) {
      let state = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label == %@",label), object:status)
      XCTAssertEqual(XCTWaiter.wait(for:[state], timeout:timeout), .completed)
    }
    waitForStatus("Set the blue target", timeout: 16)
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.54,dy: 0.73))
    start.press(forDuration: 0.10, thenDragTo: start.withOffset(CGVector(dx: -24,dy: -40)))
    waitForStatus("Swipe forward to serve")
    start.press(forDuration: 0.10, thenDragTo: start.withOffset(CGVector(dx: 0,dy: -116)))
    // The animation is shorter than XCTest's idle check on a busy simulator.
    // Once the ball is served, the service prompt leaves the court altogether.
    let served = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: status)
    XCTAssertEqual(XCTWaiter.wait(for: [served], timeout: 10), .completed)
  }

  func testLobbyRotatesAllActionsAcrossColdLaunches() {
    let app = XCUIApplication()
    var moves: [String] = []
    // Five launches include a full round even when the first is mid-round.
    for _ in 0..<5 {
      launchReady(app)
      let hero = app.descendants(matching: .any)["homeAthlete"].firstMatch
      XCTAssertTrue(hero.waitForExistence(timeout: 25))
      let move = hero.label
      XCTAssertNotEqual(move, moves.last)
      moves.append(move)
      app.terminate()
    }
    XCTAssertEqual(Set(moves), [
      "Player signing a tennis ball",
      "Player tapping a tennis ball with a racket",
      "Player giving a courtside interview",
    ])
  }

  func testLobbyKeepsItsAnimationAcrossNavigationAndForegrounding() {
    let app = XCUIApplication()
    launchReady(app)
    let hero = app.descendants(matching: .any)["homeAthlete"].firstMatch
    XCTAssertTrue(hero.waitForExistence(timeout: 15))
    let animation = hero.label
    XCTAssertTrue([
      "Player signing a tennis ball",
      "Player tapping a tennis ball with a racket",
      "Player giving a courtside interview",
    ].contains(animation))

    let avatar = app.buttons["playerOutfits"]
    waitForHitTarget(avatar)
    avatar.tap()
    XCTAssertTrue(app.navigationBars["Avatar"].waitForExistence(timeout: 8))
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(hero.waitForExistence(timeout: 8))
    XCTAssertEqual(hero.label, animation)

    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(hero.waitForExistence(timeout: 8))
    XCTAssertEqual(hero.label, animation)
  }

  func testCourtSubmenusOpenAndReturnToTheLandingPage() {
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    for (shortcut, title) in [("lobbyPractice","Practice"), ("yourClubs","Clubs"),
                              ("playerOutfits","Avatar"), ("soloCareer","Chase the Four"),
                              ("quickCup","Quick Cup"), ("lobbyJournal","Journal"), ("lobbyAudio","Audio"),
                              ("lobbyTrophies","Trophies won"), ("lobbyStats","Stats"), ("lobbyProfile","Settings")] {
      let entry = app.buttons[shortcut]
      waitForHitTarget(entry)
      entry.tap()
      let bar = app.navigationBars[title]
      XCTAssertTrue(bar.waitForExistence(timeout:10), title)
      if shortcut == "lobbyPractice" || shortcut == "soloCareer" {
        let image = XCTAttachment(screenshot:app.screenshot())
        image.name = title
        image.lifetime = .keepAlways
        add(image)
      }
      if shortcut == "lobbyPractice" {
        app.buttons["guidedShotDemo"].tap()
        let academy = app.navigationBars["Tennis academy"]
        XCTAssertTrue(academy.waitForExistence(timeout:10))
        academy.buttons.element(boundBy:0).tap()
      }
      bar.buttons.element(boundBy:0).tap()
    }
  }

  func testMenusAndForegroundResumeKeepTheLaunchScreenDismissed() {
    let app = XCUIApplication()
    launchReady(app)
    let splash = app.descendants(matching: .any)["playerLoading"].firstMatch
    let avatar = app.buttons["playerOutfits"]
    waitForHitTarget(avatar)
    avatar.tap()
    XCTAssertTrue(app.navigationBars["Avatar"].waitForExistence(timeout: 8))
    XCTAssertFalse(splash.exists)
    app.navigationBars.buttons.element(boundBy: 0).tap()
    waitForHitTarget(avatar)
    app.buttons["lobbyProfile"].tap()
    let settings = app.navigationBars["Settings"]
    XCTAssertTrue(settings.waitForExistence(timeout: 8))
    XCTAssertFalse(splash.exists)
    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertTrue(settings.waitForExistence(timeout: 8))
    XCTAssertFalse(splash.exists)
  }

  func testMatchdayLandscapeWarmupAndReturn() {
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    launchReady(app)
    let warm = app.buttons["matchdayWarmup"]
    waitForHitTarget(app.buttons["matchdayQuickMatch"])
    let play = app.buttons["matchdayQuickMatch"]
    XCTAssertLessThan(app.buttons["lobbyJournal"].frame.maxY, play.frame.minY)
    XCTAssertGreaterThan(play.frame.maxY, app.frame.minY+app.frame.height*0.84)
    let home = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    home.name = "Matchday landscape"; home.lifetime = .keepAlways; add(home)
    openQuickStart(app)
    app.buttons["Pause Quick Start"].tap()
    let close = app.buttons["Close Quick Start"]
    XCTAssertTrue(close.waitForExistence(timeout: 12))
    close.tap()
    XCTAssertTrue(warm.waitForExistence(timeout: 12))
  }

  func testMatchdayWarmupQuickMatchAndResume() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-sound", "YES"]
    launchReady(app)
    let audio = app.buttons["lobbyAudio"]
    waitForHitTarget(audio)
    audio.tap()
    let music = app.switches["lobbyBeat"].firstMatch
    XCTAssertTrue(music.waitForExistence(timeout: 8))
    checkSwitch(music)
    checkSwitch(app.switches["matchLaunchMusic"].firstMatch)
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.buttons["matchdayQuickMatch"].isHittable)
    openQuickStart(app)
    let feed = app.staticTexts["warmupFeed"]
    XCTAssertTrue(feed.waitForExistence(timeout: 12))
    XCTAssertEqual(feed.label, "Place your serve")
    app.buttons["Pause Quick Start"].tap()
    XCTAssertFalse(app.buttons["warmupNext"].exists)
    app.buttons["Close Quick Start"].tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    startConfiguredMatch(app)
    chooseOpeningService(app, receive: false)
    let pauseMatch = app.buttons["Pause practice"]
    XCTAssertTrue(pauseMatch.waitForExistence(timeout: 15))
    XCTAssertFalse(app.buttons["startPractice"].exists)
    pauseMatch.tap()
    app.buttons["saveAndLeave"].tap()
    let resume = app.buttons["matchdayResume"]
    XCTAssertTrue(resume.waitForExistence(timeout: 12))
    for control in [resume,app.buttons["matchdayQuickMatch"]] { waitForHitTarget(control) }
    let returning = XCTAttachment(screenshot: app.screenshot())
    returning.name = "Matchday with saved match"; returning.lifetime = .keepAlways; add(returning)
    app.terminate(); launchReady(app)
    XCTAssertTrue(resume.waitForExistence(timeout: 12))
    resume.tap()
    XCTAssertTrue(pauseMatch.waitForExistence(timeout: 12))
    pauseMatch.tap()
    app.buttons["saveAndLeave"].tap()
    startConfiguredMatch(app)
    chooseOpeningService(app, receive: false)
    XCTAssertTrue(pauseMatch.waitForExistence(timeout: 12))
    XCTAssertFalse(app.buttons["startPractice"].exists)
    pauseMatch.tap()
    app.buttons["discardMatch"].tap()
    XCTAssertTrue(app.buttons["lobbyPractice"].waitForExistence(timeout: 12))
    XCTAssertFalse(resume.exists)
    let first = XCTAttachment(screenshot: app.screenshot())
    first.name = "Matchday first serve"; first.lifetime = .keepAlways; add(first)

  }

  func testTacticsPracticeModesReturnToSetup() {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1", "YES"]
    launchReady(app)
    openPracticeSetup(app)
    for mode in ["Serve + 1", "Net positioning"] {
      let modeButton = app.buttons[mode]
      for _ in 0..<3 where !modeButton.isHittable { app.swipeUp() }
      modeButton.tap()
      let play = app.buttons["startTacticalAttempt"]
      for _ in 0..<2 where !play.isHittable { app.swipeUp() }
      XCTAssertTrue(play.waitForExistence(timeout:5))
      play.tap()
      let done = app.buttons["Done"]
      XCTAssertTrue(done.waitForExistence(timeout:10))
      done.tap()
      XCTAssertTrue(app.navigationBars["Play & practice"].waitForExistence(timeout:8))
    }
  }

  func testCompletedNetAttemptsSurviveLeavingPractice() {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1", "YES"]
    launchReady(app)
    openPracticeSetup(app)
    let net = app.buttons["Net positioning"]
    for _ in 0..<4 where !net.isHittable { app.swipeUp() }
    net.tap()
    let play = app.buttons["startTacticalAttempt"]
    for _ in 0..<3 where !play.isHittable { app.swipeUp() }
    play.tap()
    let retry = app.buttons["Try again"]
    XCTAssertTrue(retry.waitForExistence(timeout:45))
    retry.tap()
    XCTAssertTrue(app.staticTexts["Last attempt"].waitForExistence(timeout:5))
    app.buttons["Done"].tap()
    net.tap()
    let attempts = app.descendants(matching:.any)["practiceCompletedAttempts"].firstMatch
    for _ in 0..<4 where !attempts.isHittable { app.swipeUp() }
    XCTAssertTrue(attempts.isHittable)
  }

  func testAllFourVenuesPlayThroughContactReview() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1", "YES"]
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    app.launchArguments += ["-showPointResults", "YES"]
    launchReady(app)
    openPracticeSetup(app)
    for venue in ["Linden Gardens · Grass", "Copper Terraces · Clay", "Harbor Glass · Hard", "Midnight Pier · Hard"] {
      let arena = app.buttons["chooseArena"]
      for _ in 0..<5 where !arena.isHittable { app.swipeUp() }
      arena.tap()
      app.buttons[venue].tap()
      let quick = app.buttons["quickGuestPlay"]
      let take = app.buttons["takeCourt"]
      // After dismissing the arena picker a partly clipped row can report hittable.
      // Keep its center below the navigation bar before sending the tap.
      let formTop = app.navigationBars.firstMatch.frame.maxY + 18
      for _ in 0..<5 where !quick.isHittable || quick.frame.midY < formTop { app.swipeDown() }
      if quick.isHittable { quick.tap() }
      else {
        for _ in 0..<6 where !take.isHittable { app.swipeUp() }
        XCTAssertTrue(take.isEnabled)
        take.tap()
      }
      let start = app.buttons["startPractice"]
      XCTAssertTrue(start.waitForExistence(timeout:15))
      start.tap()
      chooseOpeningService(app)
      playUntilHighlight(app)
      let result = app.buttons["nextPracticePoint"]
      XCTAssertTrue(result.waitForExistence(timeout:30))
      let replay = app.buttons["replayPracticePoint"]
      if replay.exists {
        replay.tap()
        let contact = app.buttons["freezeContact"]
        XCTAssertTrue(contact.waitForExistence(timeout:20))
        contact.tap()
        let camera = app.buttons["replayCameraOpponent"]
        camera.tap()
        let photo = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        photo.name = venue + " at contact"; photo.lifetime = .keepAlways; add(photo)
        XCTAssertTrue(app.buttons["Play replay"].exists)
        app.buttons["Done"].tap()
      } else {
        XCTAssertFalse(app.staticTexts["playingHighlight"].exists)
        XCTAssertTrue(app.staticTexts["resultScore"].exists)
      }
      app.buttons["nextPracticePoint"].tap()
      app.buttons["Pause practice"].tap()
      app.buttons["discardMatch"].tap()
      XCTAssertTrue(app.navigationBars["Play & practice"].waitForExistence(timeout:12))
    }
  }

  func testInsideCourtWinnerPlaysAndAllowsManualReview() throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-showPointResults","YES"]
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "insideWinner"
    launchReady(app)
    app.buttons["matchdayResume"].tap()
    let panel = app.staticTexts["playingHighlight"]
    XCTAssertTrue(panel.waitForExistence(timeout:35))
    XCTAssertTrue(app.descendants(matching:.any)["pointScoreboard"].firstMatch.exists)
    let result = app.buttons["nextPracticePoint"]
    XCTAssertTrue(result.waitForExistence(timeout:15))
    XCTAssertFalse(app.buttons["Skip"].exists)
    app.buttons["replayPracticePoint"].tap()
    let contact = app.buttons["freezeContact"]
    XCTAssertTrue(contact.waitForExistence(timeout:20))
    contact.tap()
    let speed = app.buttons["replaySpeed"]
    let time = app.staticTexts["replayTime"]
    let frozenTime = time.label
    XCTAssertEqual(speed.value as? String,"Half speed")
    speed.tap()
    XCTAssertEqual(speed.value as? String,"Quarter speed")
    XCTAssertEqual(time.label,frozenTime)
    let capture = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    capture.name = "Stroke replay at contact in portrait"; capture.lifetime = .keepAlways; add(capture)
    XCTAssertTrue(app.buttons["replayCameraStroke"].isSelected)
    XCUIDevice.shared.orientation = .landscapeLeft
    defer { XCUIDevice.shared.orientation = .portrait }
    let afterRotation = XCTNSPredicateExpectation(predicate:NSPredicate(format:"hittable == true"),object:contact)
    XCTAssertEqual(XCTWaiter.wait(for:[afterRotation],timeout:10),.completed)
    contact.tap()
    XCTAssertEqual(speed.value as? String,"Quarter speed")
    XCTAssertTrue(speed.isHittable)
    let wide = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    wide.name = "Stroke replay at contact in landscape"; wide.lifetime = .keepAlways; add(wide)
    app.buttons["Done"].tap()
    result.tap()
    XCTAssertFalse(app.buttons["replayPracticePoint"].exists)
  }

  func testMaraCanBeSelectedAndTakenIntoStrokeStudio() {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES"]
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    let player = app.buttons["Mara"]
    XCTAssertTrue(player.waitForExistence(timeout:10))
    XCTAssertEqual(player.label,"Mara")
    player.tap()
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@ AND label BEGINSWITH %@","Front view","Mara"),object:preview)
    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:25),.completed)
    let photo = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    photo.name = "Mara in locker room"
    photo.lifetime = .keepAlways
    add(photo)
    app.navigationBars.buttons.element(boundBy:0).tap()
    let avatar = app.buttons["playerOutfits"]
    waitForHitTarget(avatar)
    avatar.tap()
    XCTAssertTrue(player.isSelected)
    app.buttons["strokeStudio"].tap()
    let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
    let fitted = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","Ready"),object:court)
    XCTAssertEqual(XCTWaiter.wait(for:[fitted],timeout:35),.completed)
  }

  func testTourApparelDefaultFit() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    for name in playableWomen + playableMen {
      let bottom = ["Mara","Sara","Bea"].contains(name) ? "skort" : "shorts"
      app.launchArguments = ["-watchedQuickStartV1","YES","-athleteModel",name,"-sound","NO"]
      launchReady(app)
      let wardrobe = app.buttons["playerOutfits"]
      waitForHitTarget(wardrobe)
      wardrobe.tap()
      let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
      let ready = XCTNSPredicateExpectation(predicate:NSPredicate(
        format:"label BEGINSWITH %@ AND label CONTAINS %@ AND value == %@",name,bottom,"Front view"),object:preview)
      XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:30),.completed,name)
      let screenshot = XCTAttachment(screenshot:preview.screenshot())
      screenshot.name = "Tour apparel " + name
      screenshot.lifetime = .keepAlways
      add(screenshot)
      app.buttons["Kit"].tap()
      let detail = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","Kit view"),object:preview)
      XCTAssertEqual(XCTWaiter.wait(for:[detail],timeout:30),.completed,name)
      let closeUp = XCTAttachment(screenshot:preview.screenshot())
      closeUp.name = "Kit detail " + name
      closeUp.lifetime = .keepAlways
      add(closeUp)
      app.terminate()
    }
  }

  func testTourApparelThroughWarmupAndTurns() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    for name in playableWomen + playableMen {
      app.launchArguments = ["-watchedQuickStartV1","YES","-athleteModel",name,"-sound","NO"]
      launchReady(app)
      let wardrobe = app.buttons["playerOutfits"]
      waitForHitTarget(wardrobe)
      wardrobe.tap()
      let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
      for angle in ["Front","Side","Back"] {
        if angle != "Front" { app.segmentedControls.buttons[angle].tap() }
        let ready = XCTNSPredicateExpectation(predicate:NSPredicate(
          format:"label BEGINSWITH %@ AND value == %@",name,angle+" view"),object:preview)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:25),.completed,name)
        for frame in 0..<(angle == "Front" ? 4 : 1) {
          if angle == "Front" { Thread.sleep(forTimeInterval:0.56) }
          let photo = XCTAttachment(screenshot:preview.screenshot())
          photo.name = "Fit " + name + " " + angle + " " + String(frame)
          photo.lifetime = .keepAlways
          add(photo)
        }
      }
      app.terminate()
    }
  }

  private let playableWomen = ["Sara","Mara","Tessa","Bea"]
  private let playableMen = ["Raul","Nico","Remy","Luca"]

  func testLegacyBotSelectionsOpenThePlayableRoster() {
    XCUIDevice.shared.orientation = .portrait
    for (old, replacement) in [("MidnightBlue","Raul"),("Icon player","Sara")] {
      let app = XCUIApplication()
      app.launchArguments = ["-watchedQuickStartV1","YES","-athleteModel",old]
      launchReady(app)
      app.buttons["playerOutfits"].tap()
      let women = app.scrollViews["womenRoster"]
      let men = app.scrollViews["menRoster"]
      XCTAssertTrue(women.waitForExistence(timeout:10))
      XCTAssertTrue(men.waitForExistence(timeout:10))
      XCTAssertEqual(women.buttons.count,4)
      XCTAssertEqual(men.buttons.count,4)
      for name in playableWomen { XCTAssertTrue(women.buttons[name].exists,name) }
      for name in playableMen { XCTAssertTrue(men.buttons[name].exists,name) }
      for bot in ["Woman","Icon player","Etta","Zuri","Lina","Sylvie","Faye",
                  "Man","Ilan","Emil","Anton","Finn","Tomas","Ellis","MidnightBlue"] {
        XCTAssertFalse(women.buttons[bot].exists || men.buttons[bot].exists,bot)
      }
      XCTAssertTrue(app.buttons[replacement].isSelected)
      let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
      let rendered = XCTNSPredicateExpectation(
        predicate:NSPredicate(format:"label BEGINSWITH %@ AND value == %@",replacement,"Front view"),object:preview)
      XCTAssertEqual(XCTWaiter.wait(for:[rendered],timeout:30),.completed)
      app.terminate()
    }
  }

  func testSportsCastLockerPortraits() { captureRoster(faces:false) }
  func testCareerHeadshots() { captureRoster(faces:true) }

  private func captureRoster(faces: Bool) {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES","-kitSkort","YES","-kitShirt","Sleeveless",
                           "-kitBottomColor","Match shirt","-kitColor","Lagoon","-kitProp","None"]
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    if faces { app.buttons["Face"].tap() }
    let groups = [("womenRoster",playableWomen),("menRoster",playableMen)]
    for (row, names) in groups {
      let roster = app.scrollViews[row]
      XCTAssertTrue(roster.waitForExistence(timeout:10))
      for name in names {
        let choice = roster.buttons[name]
        XCTAssertTrue(choice.waitForExistence(timeout:5), name)
        // A sliver of a button is hittable to XCUI even behind the scroll
        // mask. Move the centre of its label into view before selecting it.
        for _ in 0..<5 {
          let area = roster.frame.insetBy(dx:16,dy:0)
          let x = choice.frame.midX
          if area.minX...area.maxX ~= x && choice.isHittable { break }
          let start = x < area.minX ? 0.27 : 0.73
          let from = roster.coordinate(withNormalizedOffset:CGVector(dx:start,dy:0.5))
          let to = roster.coordinate(withNormalizedOffset:CGVector(dx:1-start,dy:0.5))
          from.press(forDuration:0.12,thenDragTo:to,withVelocity:.slow,thenHoldForDuration:0.15)
        }
        choice.tap()
        XCTAssertTrue(choice.isSelected, name)
        let label = name
        let ready = XCTNSPredicateExpectation(
          predicate:NSPredicate(format:"label BEGINSWITH %@ AND value == %@", label, faces ? "Face view" : "Front view"),object:preview)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:20),.completed,label)
        let image: XCTAttachment
        if faces {
          // Export the locker camera's square view at 3× for career cards.
          let source = preview.screenshot().image
          let size = CGSize(width:216,height:216)
          let format = UIGraphicsImageRendererFormat()
          format.scale = 1
          format.opaque = true
          let photo = UIGraphicsImageRenderer(size:size,format:format).jpegData(withCompressionQuality:0.92) { context in
            context.cgContext.interpolationQuality = .high
            let side = size.width * source.size.width / source.size.height
            source.draw(in:CGRect(x:(size.width-side)/2,y:0,width:side,height:size.height))
          }
          image = XCTAttachment(data:photo,uniformTypeIdentifier:"public.jpeg")
          image.name = "Headshot " + label
        } else {
          image = XCTAttachment(screenshot:preview.screenshot())
          image.name = "Roster " + label
        }
        image.lifetime = .keepAlways
        add(image)
      }
    }
  }

  func testFrontWarmupsInSelectionOrder() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-sound","NO","-athleteModel","Sara"]
    launchReady(app)
    let avatars = app.buttons["playerOutfits"]
    waitForHitTarget(avatars)
    avatars.tap()
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    for (group,first,second) in [("womenRoster","Sara","Mara"),("menRoster","Raul","Nico")] {
      let row = app.scrollViews[group]
      XCTAssertTrue(row.waitForExistence(timeout:10))
      XCTAssertLessThan(row.buttons[first].frame.midX,row.buttons[second].frame.midX)
      for name in [first,second] {
        let choice = row.buttons[name]
        choice.tap()
        let ready = XCTNSPredicateExpectation(predicate:NSPredicate(
          format:"label BEGINSWITH %@ AND value == %@",name,"Front view"),object:preview)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:25),.completed)
        for i in 0..<3 {
          Thread.sleep(forTimeInterval:0.62)
          let photo = XCTAttachment(screenshot:i == 0 ? XCUIScreen.main.screenshot() : preview.screenshot())
          photo.name = "\(name) warmup \(i)"
          photo.lifetime = .keepAlways
          add(photo)
        }
      }
    }
  }

  func testSaraInTheWomensLocker() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES"]
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    let choices = app.scrollViews["womenRoster"]
    XCTAssertTrue(choices.waitForExistence(timeout:8))
    let player = choices.buttons["Sara"]
    for _ in 0..<5 where !player.isHittable { choices.swipeLeft() }
    XCTAssertTrue(player.isHittable)
    player.tap()
    XCTAssertTrue(player.isSelected)
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    let rendered = XCTNSPredicateExpectation(
      predicate:NSPredicate(format:"label BEGINSWITH %@ AND value == %@","Sara","Front view"),object:preview)
    XCTAssertEqual(XCTWaiter.wait(for:[rendered],timeout:30),.completed)
    // The first snapshot callback can precede presentation of the ARView.
    let presented = expectation(description:"Locker preview presented")
    DispatchQueue.main.asyncAfter(deadline:.now()+2) { presented.fulfill() }
    wait(for:[presented],timeout:5)
    let screenshot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    screenshot.name = "Sara in the locker"
    screenshot.lifetime = .keepAlways
    add(screenshot)
    app.buttons["Face"].tap()
    let face = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","Face view"),object:preview)
    XCTAssertEqual(XCTWaiter.wait(for:[face],timeout:30),.completed)
    let portrait = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    portrait.name = "Sara close-up"
    portrait.lifetime = .keepAlways
    add(portrait)
    app.buttons["strokeStudio"].tap()
    let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
    let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Ready"),object:court)
    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:35),.completed)
    app.buttons["Contact"].tap()
    XCTAssertTrue(app.buttons["Share pose"].waitForExistence(timeout:15))
    let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    shot.name = "Sara at contact"
    shot.lifetime = .keepAlways
    add(shot)
    app.buttons["Run"].tap()
    app.buttons["Contact"].tap()
    let running = expectation(description:"Run pose presented")
    DispatchQueue.main.asyncAfter(deadline:.now()+1) { running.fulfill() }
    wait(for:[running],timeout:4)
    let run = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    run.name = "Sara running"
    run.lifetime = .keepAlways
    add(run)
  }

  func testCourtAfterSelectingRemyAndRaul() {
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_LOBBY_MOVE"] = "interview"
    launchReady(app)
    for name in ["Remy","Raul"] {
      let avatars = app.buttons["playerOutfits"]
      waitForHitTarget(avatars)
      avatars.tap()
      let men = app.scrollViews["menRoster"]
      XCTAssertTrue(men.waitForExistence(timeout:8))
      let choice = men.buttons[name]
      for _ in 0..<5 where !choice.isHittable { men.swipeLeft() }
      choice.tap()
      XCTAssertTrue(choice.isSelected)
      app.navigationBars.buttons.element(boundBy:0).tap()
      let player = app.descendants(matching:.any)["homeAthlete"].firstMatch
      let selected = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",name),object:player)
      XCTAssertEqual(XCTWaiter.wait(for:[selected],timeout:15),.completed)
      let shown = expectation(description:"Court portrait presented")
      DispatchQueue.main.asyncAfter(deadline:.now()+2) { shown.fulfill() }
      wait(for:[shown],timeout:5)
      captureCareer(name+" selected on Court",app)
    }
  }

  func testRaulInTheMensLocker() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES"]
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    let choices = app.scrollViews["menRoster"]
    XCTAssertTrue(choices.waitForExistence(timeout:8))
    let player = choices.buttons["Raul"]
    for _ in 0..<5 where !player.isHittable { choices.swipeLeft() }
    XCTAssertTrue(player.isHittable)
    player.tap()
    XCTAssertTrue(player.isSelected)
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    let rendered = XCTNSPredicateExpectation(
      predicate:NSPredicate(format:"label BEGINSWITH %@ AND value == %@","Raul","Front view"),object:preview)
    XCTAssertEqual(XCTWaiter.wait(for:[rendered],timeout:30),.completed)
    // The first snapshot callback can precede presentation of the ARView.
    let presented = expectation(description:"Locker preview presented")
    DispatchQueue.main.asyncAfter(deadline:.now()+2) { presented.fulfill() }
    wait(for:[presented],timeout:5)
    let screenshot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    screenshot.name = "Raul in the locker"
    screenshot.lifetime = .keepAlways
    add(screenshot)
    app.buttons["Face"].tap()
    let face = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","Face view"),object:preview)
    XCTAssertEqual(XCTWaiter.wait(for:[face],timeout:30),.completed)
    let portrait = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    portrait.name = "Raul close-up"
    portrait.lifetime = .keepAlways
    add(portrait)
    app.buttons["strokeStudio"].tap()
    let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
    let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Ready"),object:court)
    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:35),.completed)
    app.buttons["Contact"].tap()
    XCTAssertTrue(app.buttons["Share pose"].waitForExistence(timeout:15))
    let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    shot.name = "Raul at contact"
    shot.lifetime = .keepAlways
    add(shot)
    app.buttons["Run"].tap()
    app.buttons["Contact"].tap()
    let running = expectation(description:"Run pose presented")
    DispatchQueue.main.asyncAfter(deadline:.now()+1) { running.fulfill() }
    wait(for:[running],timeout:4)
    let run = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    run.name = "Raul running"
    run.lifetime = .keepAlways
    add(run)
  }

  func testTourRosterAndEquipmentPersistIntoTheLockerPreview() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES"]
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    for name in ["Sara","Mara","Raul","Nico"] {
      let button = app.buttons[name]
      XCTAssertTrue(button.waitForExistence(timeout:8))
      button.tap()
      XCTAssertTrue(button.isSelected)
      let fitted = XCTNSPredicateExpectation(
        predicate:NSPredicate(format:"label BEGINSWITH %@ AND value == %@",name,"Front view"),object:preview)
      XCTAssertEqual(XCTWaiter.wait(for:[fitted],timeout:30),.completed,preview.debugDescription)
    }
    let choices = [
      ("kitOutfit",["Saltline Club","Cay Current","Clay Finch","Iris Relay","Vesper Court"]),
      ("kitRacket",["Nightjar 98","Cayline 100","Redwing Tour","Iris Orbit","Glacier Six"]),
      ("kitShoes",["Chalkstep One","Emberstride","Tidecourt","Lilac Sprint","Midnight Rally"])
    ]
    for (identifier,names) in choices {
      let picker = app.buttons[identifier]
      scrollToLockerRow(picker, in: app)
      picker.tap()
      for name in names { XCTAssertTrue(app.buttons[name].exists,name) }
      app.buttons[names.last!].tap()
    }
    app.navigationBars.buttons.element(boundBy:0).tap()
    let avatar = app.buttons["playerOutfits"]
    waitForHitTarget(avatar)
    avatar.tap()
    let savedKit = app.buttons["savedManAvatar"]
    waitForHitTarget(savedKit)
    XCTAssertTrue(savedKit.isSelected)
    for (_,names) in choices { XCTAssertTrue(preview.label.contains(names.last!)) }
  }

  func testTourPlayersAtTheEndOfBothRowsLoadAndPersist() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES"]
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    XCTAssertFalse(app.descendants(matching:.any)["avatarBackground"].exists)
    XCTAssertFalse(app.staticTexts["Background"].exists)
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    for (row,avatar) in [("womenRoster","Bea"),("menRoster","Luca")] {
      let choices = app.scrollViews[row]
      XCTAssertTrue(choices.waitForExistence(timeout:8))
      let button = choices.buttons[avatar]
      for _ in 0..<5 where !button.isHittable { choices.swipeLeft() }
      XCTAssertTrue(button.isHittable)
      button.tap()
      let fitted = XCTNSPredicateExpectation(
        predicate:NSPredicate(format:"label BEGINSWITH %@ AND value == %@",avatar,"Front view"),object:preview)
      XCTAssertEqual(XCTWaiter.wait(for:[fitted],timeout:20),.completed)
    }
    app.navigationBars.buttons.element(boundBy:0).tap()
    let avatar = app.buttons["playerOutfits"]
    waitForHitTarget(avatar)
    avatar.tap()
    let roster = app.scrollViews["menRoster"]
    let selected = roster.buttons["Luca"]
    for _ in 0..<5 where !selected.isHittable { roster.swipeLeft() }
    waitForHitTarget(selected)
    XCTAssertTrue(selected.isSelected)
  }

  func testLockerRoomChangesKitAndKeepsItWhenReopened() {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1", "YES"]
    launchReady(app)
    let locker = app.buttons["playerOutfits"]
    XCTAssertTrue(locker.waitForExistence(timeout: 10))
    locker.tap()
    let woman = app.buttons["Mara"]
    let man = app.buttons["Nico"]
    XCTAssertTrue(woman.waitForExistence(timeout: 8))
    man.tap()
    woman.tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    locker.tap()
    XCTAssertTrue(woman.isSelected)
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    XCTAssertTrue(preview.waitForExistence(timeout:8))
    let side = app.buttons["Side"]
    side.tap()
    XCTAssertTrue(side.isSelected)
    let sideReady = NSPredicate(format:"value == %@", "Side view")
    expectation(for:sideReady,evaluatedWith:preview)
    waitForExpectations(timeout:18)
    app.segmentedControls.buttons["Back"].tap()
    XCTAssertTrue(app.segmentedControls.buttons["Back"].isSelected)
    app.segmentedControls.buttons["Front"].tap()
    let skin = app.buttons["kitSkinTone"]
    for _ in 0..<4 where !skin.isHittable {
      app.coordinate(withNormalizedOffset:CGVector(dx:0.16,dy:0.83)).press(forDuration:0.05,
        thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.16,dy:0.34)))
    }
    skin.tap()
    let choices = ["Porcelain", "Espresso"]
    let tone = choices.first { !preview.label.contains($0) }!
    app.buttons[tone].tap()
    XCTAssertTrue(preview.label.contains(tone))
    let bottoms = app.buttons["kitBottoms"]
    if !bottoms.isHittable { app.swipeUp() }
    bottoms.tap()
    app.buttons["Skort"].tap()
    for _ in 0..<3 where !preview.isHittable { app.swipeDown() }
    XCTAssertTrue(preview.label.contains("skort"))
    let front = NSPredicate(format:"value == %@", "Front view")
    expectation(for:front,evaluatedWith:preview)
    waitForExpectations(timeout:18)
    let photo = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    photo.name = "Player-kit"
    photo.lifetime = .keepAlways
    add(photo)
  }

  func testBottomsFollowTheSelectedRosterAndRememberWomensChoice() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    let woman = app.buttons["Mara"], man = app.buttons["Nico"]
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    let bottoms = app.buttons["kitBottoms"]
    func select(_ avatar: XCUIElement, name: String, bottom: String? = nil) {
      scrollToLockerRow(avatar, in: app, towardTop: true)
      avatar.tap()
      let label = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
        preview.exists && preview.label.hasPrefix(name + ",") &&
          (bottom.map { preview.label.contains(", " + $0 + ",") } ?? true)
      }, object: nil)
      XCTAssertEqual(XCTWaiter.wait(for: [label], timeout: 12), .completed)
    }
    select(woman, name: "Mara")
    for choice in ["Skort","Shorts"] {
      scrollToLockerRow(bottoms, in: app)
      bottoms.tap()
      app.buttons[choice].tap()
      select(man, name: "Nico", bottom: "shorts")
      select(woman, name: "Mara", bottom: choice.lowercased())
    }
  }

  func testRaulGroundstrokesThroughContact() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES","-athleteModel","Raul"]
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    let player = app.scrollViews["menRoster"].buttons["Raul"]
    XCTAssertTrue(player.waitForExistence(timeout:12))
    XCTAssertTrue(player.isSelected)
    app.buttons["strokeStudio"].tap()
    let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
    func waitForFrame(_ key: String) {
      let frame = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",key),object:court)
      XCTAssertEqual(XCTWaiter.wait(for:[frame],timeout:30),.completed,key)
    }
    waitForFrame("Ready")
    for stroke in ["Forehand","Backhand"] {
      app.buttons[stroke].tap()
      for angle in ["Front","Back"] {
        app.buttons[angle].tap()
        for phase in ["Load","Contact","Finish"] {
          app.buttons[phase].tap()
          let key = [stroke,angle,phase].joined(separator:"-")
          waitForFrame(key)
          let image = XCTAttachment(screenshot:court.screenshot())
          image.name = key
          image.lifetime = .keepAlways
          add(image)
        }
      }
    }
  }

  func testMensAvatarLiveAndReplay() {
    checkAvatarLiveAndReplay(player:"Finn",opponent:"Ellis")
  }

  func testWomensAvatarLiveAndReplay() {
    checkAvatarLiveAndReplay(player:"Tessa",opponent:"Lina")
  }

  private func checkAvatarLiveAndReplay(player: String, opponent: String) {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-sound","NO","-showPointResults","YES"]
    app.launchEnvironment["SWIPETENNIS_TEST_AVATAR_RALLY"] = player
    launchReady(app)

    func capture(_ name: String) {
      let image = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
      image.name = name; image.lifetime = .keepAlways; add(image)
    }

    let start = app.buttons["startAvatarRally"]
    XCTAssertTrue(start.waitForExistence(timeout:15))
    start.tap()
    let court = app.descendants(matching:.any)["livePracticeCourt"].firstMatch
    XCTAssertTrue(court.waitForExistence(timeout:15))
    capture("\(player) and \(opponent) in live play")
    playUntilHighlight(app, timeout:35)
    let skip = app.buttons["Skip"]
    if skip.isHittable { skip.tap() }
    let replay = app.buttons["replayPracticePoint"]
    XCTAssertTrue(replay.waitForExistence(timeout:35))
    replay.tap()
    let freeze = app.buttons["freezeContact"]
    XCTAssertTrue(freeze.waitForExistence(timeout:15))
    freeze.tap()
    XCTAssertTrue(app.buttons["Play replay"].exists)
    capture("\(player) at replay contact")
    let loop = app.buttons["loopContact"]
    loop.tap()
    XCTAssertTrue(loop.isSelected)
    XCTAssertTrue(app.buttons["Pause replay"].exists)
    capture("\(player) during contact loop")
  }

  func testMensShortsThroughRunAndPlant() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES","-kitBottomColor","White","-kitShirt","Polo"]
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    for name in playableMen {
      let player = app.scrollViews["menRoster"].buttons[name]
      XCTAssertTrue(player.waitForExistence(timeout:10))
      player.tap()
      XCTAssertTrue(player.isSelected)
      app.buttons["strokeStudio"].tap()
      let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
      func rendered(_ key:String) {
        let frame = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",key),object:court)
        XCTAssertEqual(XCTWaiter.wait(for:[frame],timeout:30),.completed,key)
      }
      rendered("Ready")
      for (stroke,angle,phase) in [("Run","Front","Load"),("Run","Back","Contact"),
                                   ("Forehand","Back","Load"),("Backhand","Front","Contact"),("Volley","Side","Contact")] {
        app.buttons[stroke].tap()
        app.buttons[angle].tap()
        app.buttons[phase].tap()
        rendered([stroke,angle,phase].joined(separator:"-"))
        let picture = XCTAttachment(screenshot:court.screenshot())
        picture.name = [name,stroke,angle,phase].joined(separator:" ")
        picture.lifetime = .keepAlways
        add(picture)
      }
      app.navigationBars.buttons.element(boundBy:0).tap()
    }
  }

  func testNamedAvatarsUseSeparateSlotsAndCanBeDeleted() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    let preview = app.descendants(matching:.any)["kitPreview"].firstMatch
    let nameAvatar = app.buttons["nameSavedAvatar"]
    for (base,name,slot,row) in [("Tessa","Sky Rally","savedWomanAvatar","womenRoster"),
                                 ("Nico","River Court","savedManAvatar","menRoster")] {
      let roster = app.scrollViews[row]
      scrollToLockerRow(roster,in:app,towardTop:true)
      let player = roster.buttons[base]
      for _ in 0..<5 where !player.isHittable { roster.swipeRight() }
      waitForHitTarget(player)
      player.tap()
      scrollToLockerRow(nameAvatar,in:app)
      nameAvatar.tap()
      let field = app.alerts.textFields["Avatar name"]
      XCTAssertTrue(field.waitForExistence(timeout:8))
      field.tap()
      field.typeText(name)
      app.alerts.buttons["Save"].tap()
      let saved = app.buttons[slot]
      scrollToLockerRow(saved,in:app,towardTop:true)
      XCTAssertEqual(saved.label,name)
      let first = roster.buttons[row == "womenRoster" ? "Sara" : "Raul"]
      XCTAssertFalse(roster.buttons[slot].exists)
      XCTAssertEqual(roster.buttons.count,4)
      scrollToLockerRow(first,in:app,towardTop:true)
      first.tap()
      scrollToLockerRow(saved,in:app)
      XCTAssertFalse(saved.isSelected)
      saved.tap()
      XCTAssertTrue(saved.isSelected)
      XCTAssertTrue(preview.label.hasPrefix(name))
    }
    let remove = app.buttons["deleteManAvatar"]
    scrollToLockerRow(remove,in:app,towardTop:true)
    remove.tap()
    let confirmation = app.alerts["Delete saved avatar?"]
    XCTAssertTrue(confirmation.waitForExistence(timeout:8))
    confirmation.buttons["Cancel"].tap()
    XCTAssertTrue(app.buttons["savedManAvatar"].exists)
    remove.tap()
    confirmation.buttons["Delete River Court"].tap()
    XCTAssertFalse(app.buttons["savedManAvatar"].exists)
    XCTAssertTrue(app.buttons["savedWomanAvatar"].exists)
  }

  func testStudioCanRepeatServeAndFreezeTheLanding() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES","-athleteModel","Luca","-kitColor","Chalk",
                           "-kitShirt","Polo","-kitBottomColor","White","-kitProp","None","-kitSkin","Honey","-kitSkort","NO"]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    app.buttons["strokeStudio"].tap()
    let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
    let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Ready"),object:court)
    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:35),.completed)
    let loop = app.buttons["studioRepeat"]
    loop.tap()
    XCTAssertTrue(loop.isSelected)
    XCTContext.runActivity(named:"Watch three complete service motions") { _ in
      let recording = expectation(description:"Playback crosses three loop boundaries")
      DispatchQueue.main.asyncAfter(deadline:.now()+10.2) { recording.fulfill() }
      wait(for:[recording],timeout:13)
      XCTAssertTrue(app.buttons["Pause stroke"].exists)
    }
    app.buttons["Finish"].tap()
    XCTAssertTrue(app.buttons["Play stroke"].exists)
    app.buttons["Contact"].tap()
    XCTAssertTrue(app.buttons["Share pose"].waitForExistence(timeout:15))
    let serve = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
    serve.name = "Match whites at contact"; serve.lifetime = .keepAlways; add(serve)
    let export = app.buttons["exportStudioMovie"]
    for _ in 0..<2 where !export.isHittable { app.swipeUp() }
    export.tap()
    XCTAssertTrue(app.buttons["shareStudioMovie"].waitForExistence(timeout:120))
    let movie = app.buttons["shareStudioMovie"]
    XCTAssertTrue(movie.isEnabled)
    // Switching stroke invalidates the exported movie from the previous selection.
    for shot in ["Run","Forehand","Backhand"] {
      let choice = app.buttons[shot]
      if !choice.isHittable { app.swipeDown() }
      choice.tap()
      XCTAssertFalse(movie.exists)
      if !export.isHittable { app.swipeUp() }
      export.tap()
      XCTAssertTrue(movie.waitForExistence(timeout:120),shot)
    }
  }

  func testWideBallStudioExportsBothCameraViews() throws {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-athleteModel","Raul"]
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    waitForHitTarget(app.buttons["strokeStudio"])
    app.buttons["strokeStudio"].tap()
    let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
    let export = app.buttons["exportStudioMovie"]
    let share = app.buttons["shareStudioMovie"]
    let wideBall = app.switches["studioWideBall"]
    let courtCamera = app.switches["studioCourtCamera"]
    let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Ready"),object:court)
    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:30),.completed)
    for stroke in ["Forehand","Backhand"] {
      if !app.buttons[stroke].isHittable { app.swipeDown() }
      app.buttons[stroke].tap()
      if wideBall.value as? String == "0" { wideBall.tap() }
      for angle in ["Back","Court"] {
        scrollToLockerRow(courtCamera,in:app)
        if (courtCamera.value as? String == "1") != (angle == "Court") { courtCamera.tap() }
        let contact = app.buttons["Contact"]
        scrollToLockerRow(contact,in:app,towardTop:true)
        contact.tap()
        let displayed = XCTNSPredicateExpectation(
          predicate:NSPredicate(format:"value == %@",stroke+"-"+angle+"-Contact"),object:court)
        XCTAssertEqual(XCTWaiter.wait(for:[displayed],timeout:24),.completed)
        let frame = XCTAttachment(screenshot:court.screenshot())
        frame.name = stroke+" "+angle+" at contact"
        frame.lifetime = .keepAlways
        add(frame)
        scrollToLockerRow(export,in:app)
        export.tap()
        XCTAssertTrue(share.waitForExistence(timeout:155),"Missing \(stroke) \(angle) movie.")
      }
    }
  }

  func testStrokeStudioShowsBothAthletesAtContactAndFinish() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES"]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    func capture(_ name: String) {
      let photo = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
      photo.name = name; photo.lifetime = .keepAlways; add(photo)
    }
    for model in ["Raul","Sara"] {
      let athlete = app.buttons[model]
      if !athlete.isHittable { app.swipeUp() }
      athlete.tap()
      let studio = app.buttons["strokeStudio"]
      if !studio.isHittable { app.swipeDown() }
      studio.tap()
      let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
      XCTAssertTrue(court.waitForExistence(timeout:12))
      let rendered = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Ready"),object:court)
      XCTAssertEqual(XCTWaiter.wait(for:[rendered],timeout:30),.completed)
      func waitForFrame(_ key: String) {
        let drawn = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",key),object:court)
        XCTAssertEqual(XCTWaiter.wait(for:[drawn],timeout:20),.completed,key)
        XCTAssertTrue(app.buttons["Share pose"].exists)
        // Check the displayed Metal surface, not just the offscreen snapshot.
        let image = court.screenshot().image.cgImage!
        var rgb = [UInt8](repeating:0,count:24*24*4)
        let nonSky = rgb.withUnsafeMutableBytes { bytes -> Int in
          guard let buffer = CGContext(data:bytes.baseAddress,width:24,height:24,bitsPerComponent:8,bytesPerRow:96,
              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0 }
          buffer.draw(image,in:CGRect(x:0,y:0,width:24,height:24))
          let pixels = bytes.bindMemory(to:UInt8.self)
          return stride(from:0,to:pixels.count,by:4).filter { pixels[$0]<125 && pixels[$0+1]<165 }.count
        }
        XCTAssertGreaterThan(nonSky,40,"The actual court must be visible "+key)
      }
      app.buttons["Contact"].tap()
      waitForFrame("Serve-Back-Contact")
      capture(model+" serve at contact")
      app.buttons["Side"].tap()
      app.buttons["Load"].tap()
      waitForFrame("Serve-Side-Load")
      capture(model+" trophy from side")
      for stroke in ["Forehand","Backhand","Volley"] {
        app.buttons[stroke].tap()
        app.buttons["Contact"].tap()
        XCTAssertTrue(app.buttons["Play stroke"].exists)
        app.buttons["Finish"].tap()
        waitForFrame(stroke+"-Side-Finish")
        capture(model+" "+stroke+" finish")
      }
      app.navigationBars.buttons.element(boundBy:0).tap()
    }
  }

  func testRepeatingServePresentsDistinctAthletePoses() throws {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES"]
    XCUIDevice.shared.orientation = .portrait
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    app.buttons["strokeStudio"].tap()
    let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
    let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Ready"),object:court)
    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:30),.completed)
    app.buttons["studioRepeat"].tap()
    var previous = [UInt8](), changes = 0
    let deadline = Date.now.addingTimeInterval(6)
    while Date.now < deadline && changes < 5 {
      let frame = try XCTUnwrap(court.screenshot().image.cgImage)
      // In the behind-server view this crop contains the legs, shirt and racket.
      // Excluding the timeline prevents the slider alone from passing the test.
      let crop = try XCTUnwrap(frame.cropping(to:CGRect(x:Double(frame.width)*0.23,y:Double(frame.height)*0.24,
        width:Double(frame.width)*0.54,height:Double(frame.height)*0.65)))
      var pixels = [UInt8](repeating:0,count:32*40*4)
      pixels.withUnsafeMutableBytes { buffer in
        let context = CGContext(data:buffer.baseAddress,width:32,height:40,bitsPerComponent:8,bytesPerRow:128,
          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.draw(crop,in:CGRect(x:0,y:0,width:32,height:40))
      }
      if !previous.isEmpty {
        let changedPixels = stride(from:1,to:pixels.count,by:4).filter { abs(Int(pixels[$0])-Int(previous[$0])) > 18 }
        if changedPixels.count >= 12 { changes += 1 }
      }
      previous = pixels
      Thread.sleep(forTimeInterval:0.14)
    }
    XCTAssertGreaterThanOrEqual(changes,5,"The visible athlete should change pose through the service loop.")
  }

  func testLandscapeStrokeStudioFitsAthleteAndContactControls() {
    let app = XCUIApplication()
    app.launchArguments = ["-watchedQuickStartV1","YES"]
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    launchReady(app)
    app.buttons["playerOutfits"].tap()
    app.buttons["strokeStudio"].tap()
    let court = app.descendants(matching:.any)["motionStudioCourt"].firstMatch
    let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "Ready"),object:court)
    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:30),.completed)
    XCUIDevice.shared.orientation = .landscapeLeft
    let control = app.buttons["Contact"]
    let rotated = XCTNSPredicateExpectation(predicate:NSPredicate(format:"hittable == true"),object:control)
    XCTAssertEqual(XCTWaiter.wait(for:[rotated],timeout:10),.completed)
    XCTAssertGreaterThan(control.frame.minX,court.frame.maxX)
    XCTAssertFalse(app.tabBars.firstMatch.exists)
    app.buttons["Side"].tap()
    for phase in ["Load", "Contact", "Finish"] {
      app.buttons[phase].tap()
      let displayed = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "value == %@", "Serve-Side-" + phase), object: court)
      XCTAssertEqual(XCTWaiter.wait(for: [displayed], timeout: 20), .completed)
      XCTAssertTrue(app.buttons["Share pose"].exists)
      let image = XCTAttachment(screenshot: court.screenshot())
      image.name = "Landscape serve " + phase
      image.lifetime = .keepAlways
      add(image)
    }
  }

  // RealityKit can finish its first drawable after the containing sheet is hittable.
  // Sample the figure and the metal separately, excluding the header and caption.
  private func waitForStage(_ name: String, in app: XCUIApplication) {
    let stage = app.descendants(matching:.any)[name].firstMatch
    let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == 'Ready'"),object:stage)
    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:20),.completed)
    // The Metal scene can finish before the simulator composites its
    // transparent layer. Check detail over the court, below the crowd.
    let frame = stage.frame
    let screen = app.frame
    let areas = name == "championPresentation"
      ? [CGRect(x:0.19,y:0.59,width:0.25,height:0.29),
         CGRect(x:0.54,y:0.67,width:0.37,height:0.23)]
      : [CGRect(x:0.25,y:0.72,width:0.50,height:0.21)]
    waitForRender(app,in:areas.map { area in
      CGRect(x:(frame.minX + area.minX*frame.width)/screen.width,
             y:(frame.minY + area.minY*frame.height)/screen.height,
             width:area.width*frame.width/screen.width,height:area.height*frame.height/screen.height)
    })
  }

  private func waitForRender(_ app: XCUIApplication, in areas: [CGRect]) {
    let ready = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in
      guard let image = app.screenshot().image.cgImage else { return false }
      return areas.allSatisfy { area in
        let rect = area.applying(.init(scaleX:CGFloat(image.width),y:CGFloat(image.height)))
        guard let crop = image.cropping(to:rect) else { return false }
        var pixels = [UInt8](repeating:0,count:64*64)
        pixels.withUnsafeMutableBytes { bytes in
          let context = CGContext(data:bytes.baseAddress,width:64,height:64,bitsPerComponent:8,bytesPerRow:64,
                                  space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
          context.interpolationQuality = .high
          context.draw(crop,in:CGRect(x:0,y:0,width:64,height:64))
        }
        let edges = (1..<pixels.count).filter { i in
          i % 64 != 0 && abs(Int(pixels[i])-Int(pixels[i-1])) > 18
        }
        return edges.count > 85
      }
    },object:app)
    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:18),.completed)
  }

  private func captureCareer(_ name: String, _ app: XCUIApplication) {
    let shot = XCTAttachment(screenshot:app.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  func testSlamLengthWithAccessibilityText() {
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_CAREER"] = UUID().uuidString
    app.launchArguments = ["-athleteModel","Raul","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityM"]
    launchReady(app)
    waitForHitTarget(app.buttons["soloCareer"])
    app.buttons["soloCareer"].tap()
    let picker = app.buttons["journeyLength"]
    XCTAssertTrue(picker.waitForExistence(timeout:12))
    for _ in 0..<3 where !picker.isHittable { app.swipeUp() }
    picker.tap()
    let long = app.buttons["Long · 20 matches"]
    waitForHitTarget(long)
    captureCareer("Larger journey menu",app)
    long.tap()
    let start = app.buttons["startJourney"]
    for _ in 0..<3 where !start.isHittable { app.swipeUp() }
    waitForHitTarget(start)
    start.tap()
    let progress = app.staticTexts.containing(NSPredicate(format:"label CONTAINS '0 of 20'")).firstMatch
    XCTAssertTrue(progress.waitForExistence(timeout:12))
    captureCareer("Larger draw",app)
  }

  func testExpressSkipSurvivesRelaunch() throws {
    #if targetEnvironment(simulator)
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_CAREER"] = UUID().uuidString
    func tap(_ button: XCUIElement) {
      XCTAssertTrue(button.waitForExistence(timeout:12))
      for _ in 0..<4 where !button.isHittable { app.swipeUp() }
      waitForHitTarget(button)
      button.tap()
    }
    func openTour() {
      launchReady(app)
      tap(app.buttons["soloCareer"])
      tap(app.buttons["proTour"])
    }
    openTour()
    tap(app.buttons["Express · 9 stops"])
    tap(app.buttons["enterProTour"])
    tap(app.buttons["skipTourStop"])
    tap(app.buttons["Skip this event"])
    XCTAssertTrue(app.staticTexts["STOP 2 OF 9"].waitForExistence(timeout:10))
    app.terminate()
    openTour()
    XCTAssertTrue(app.staticTexts["STOP 2 OF 9"].waitForExistence(timeout:10))
    XCTAssertTrue(app.staticTexts["Melbourne Major"].firstMatch.exists)
    #else
    throw XCTSkip("Uses an isolated simulator career save.")
    #endif
  }

  func testTourDrawSurvivesReturningFromTheCourt() {
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_CAREER"] = UUID().uuidString
    app.launchArguments += ["-athleteModel","Raul"]
    launchReady(app)
    for identifier in ["soloCareer","proTour","enterProTour","playTour"] {
      let control = app.buttons[identifier]
      XCTAssertTrue(control.waitForExistence(timeout:12))
      if !control.isHittable { app.swipeUp() }
      waitForHitTarget(control)
      control.tap()
    }
    waitForHitTarget(app.buttons["startPractice"])
    XCTAssertTrue(app.staticTexts.containing(NSPredicate(format:"label CONTAINS 'First to 7'")).firstMatch.exists)
    let leave = app.buttons["returnToDraw"].exists ? app.buttons["returnToDraw"] : app.buttons["saveAndLeave"]
    waitForHitTarget(leave)
    leave.tap()
    waitForHitTarget(app.buttons["playTour"])
    XCTAssertEqual(app.buttons["playTour"].label,"Resume match")
  }

  func testGrandSlamDrawResumeAndAbandon() {
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_CAREER"] = UUID().uuidString
    app.launchArguments += ["-athleteModel","Raul"]
    app.launchArguments += ["-showPointResults", "YES"]
    launchReady(app)
    let career = app.buttons["soloCareer"]
    waitForHitTarget(career)
    career.tap()
    let start = app.buttons["startJourney"]
    waitForHitTarget(start)
    waitForStage("invitedAthlete",in:app)
    captureCareer("Raul invitation",app)
    app.buttons["Medium · 15"].tap()
    start.tap()
    let play = app.buttons["playSlam"]
    waitForHitTarget(play)
    captureCareer("Draw",app)
    XCTAssertTrue(app.staticTexts.containing(NSPredicate(format:"label CONTAINS '0 of 15'")).firstMatch.exists)
    play.tap()
    let begin = app.buttons["startPractice"]
    waitForHitTarget(begin)
    begin.tap()
    chooseOpeningService(app)
    let next = app.buttons["nextPracticePoint"]
    XCTAssertTrue(next.waitForExistence(timeout:40))
    let score = app.staticTexts["resultScore"].label
    app.terminate()
    launchReady(app)
    waitForHitTarget(career)
    career.tap()
    waitForHitTarget(play)
    XCTAssertTrue(play.label.contains("Resume"))
    play.tap()
    XCTAssertTrue(next.waitForExistence(timeout:15))
    XCTAssertEqual(app.staticTexts["resultScore"].label,score)
    app.terminate()
    launchReady(app)
    waitForHitTarget(career)
    career.tap()
    let abandon = app.buttons["abandonJourney"]
    for _ in 0..<8 where !abandon.isHittable { app.swipeUp() }
    waitForHitTarget(abandon)
    abandon.tap()
    app.buttons["End journey"].tap()
    XCTAssertTrue(start.waitForExistence(timeout:8))
  }

  func testChooseWomensParisDrawAndScout() {
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_CAREER"] = UUID().uuidString
    app.launchArguments = ["-athleteModel","Raul"]
    launchReady(app)
    let career = app.buttons["soloCareer"]
    waitForHitTarget(career)
    career.tap()
    let avatar = app.buttons["slamAvatar"]
    waitForHitTarget(avatar)
    avatar.tap()
    let sara = app.buttons["Sara"]
    waitForHitTarget(sara)
    captureCareer("Choose a player",app)
    sara.tap()
    app.buttons["slamEvent"].tap()
    app.buttons["Paris Major"].tap()
    app.buttons["Long · 20"].tap()
    waitForStage("invitedAthlete",in:app)
    captureCareer("Paris invitation",app)
    app.buttons["startJourney"].tap()
    let play = app.buttons["playSlam"]
    waitForHitTarget(play)
    XCTAssertTrue(app.staticTexts.containing(NSPredicate(format:"label CONTAINS '0 of 20' AND label CONTAINS 'Women'")).firstMatch.exists)
    app.buttons["Scout your opponent"].tap()
    let drill = app.buttons["slamDrill"]
    XCTAssertTrue(drill.waitForExistence(timeout:5))
    XCTAssertFalse(app.buttons["startPractice"].exists)
    captureCareer("Paris scouting",app)
    play.tap()
    waitForHitTarget(app.buttons["startPractice"])
    XCTAssertTrue(app.staticTexts["Sara"].exists)
    XCTAssertTrue(app.staticTexts.containing(NSPredicate(format:"label CONTAINS 'Paris Major'")).firstMatch.exists)
    captureCareer("Paris match",app)
    let back = app.buttons["returnToDraw"]
    if !back.isHittable { app.swipeUp() }
    back.tap()
    waitForHitTarget(play)
    XCTAssertTrue(play.label.contains("Resume"))
  }

  func testAntonsWritingWristStaysVisibleOnCourt() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments = ["-kitBottomColor","White"]
    app.launchEnvironment["SWIPETENNIS_TEST_LOBBY_MODEL"] = "Anton"
    app.launchEnvironment["SWIPETENNIS_TEST_LOBBY_MOVE"] = "autograph"

    let samples = [
      ("3.25","Lowering the marker",CGRect(x:0.363,y:0.455,width:0.013,height:0.010)),
      ("6.1","Resting after the toss",CGRect(x:0.323,y:0.457,width:0.016,height:0.010)),
    ]
    for (time,phase,wrist) in samples {
      app.launchEnvironment["SWIPETENNIS_TEST_AUTOGRAPH_TIME"] = time
      launchReady(app)
      let hero = app.descendants(matching:.any)["homeAthlete"].firstMatch
      XCTAssertTrue(hero.waitForExistence(timeout:15))
      XCTAssertEqual(hero.label,"Player signing a tennis ball")
      // The writing wrist lies directly below the white wristband. When
      // it intersects the white shorts, this patch contains no skin.
      let visible = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in
        guard let frame = app.screenshot().image.cgImage,
              let crop = frame.cropping(to:CGRect(x:wrist.minX*CGFloat(frame.width),
                                                  y:wrist.minY*CGFloat(frame.height),
                                                  width:wrist.width*CGFloat(frame.width),
                                                  height:wrist.height*CGFloat(frame.height)))
        else { return false }
        let size = 32
        var rgba = [UInt8](repeating:0,count:size*size*4)
        return rgba.withUnsafeMutableBytes { bytes in
          guard let rgb = CGColorSpace(name:CGColorSpace.sRGB),
                let bitmap = CGContext(data:bytes.baseAddress,width:size,height:size,
                                       bitsPerComponent:8,bytesPerRow:size*4,space:rgb,
                                       bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
          bitmap.draw(crop,in:CGRect(x:0,y:0,width:size,height:size))
          var skin = 0
          for i in stride(from:0,to:bytes.count,by:4) {
            let r = Int(bytes[i]), g = Int(bytes[i+1]), b = Int(bytes[i+2])
            if r > 110 && (22...105).contains(r-g) && r-b > 42 && g-b > 10 { skin += 1 }
          }
          return skin > size*size/6
        }
      },object:app)
      XCTAssertEqual(XCTWaiter.wait(for:[visible],timeout:15),.completed,phase)
      captureCareer("Anton · " + phase,app)
      app.terminate()
    }
  }

  func testLobbyTourTailoring() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    for player in playableWomen + playableMen {
      app.launchArguments = ["-athleteModel",player,"-sound","NO"]
      app.launchEnvironment["SWIPETENNIS_TEST_LOBBY_MOVE"] = "autograph"
      for (phase,time) in [("Signing","1.6"),("Standing","6.1")] {
        app.launchEnvironment["SWIPETENNIS_TEST_AUTOGRAPH_TIME"] = time
        launchReady(app)
        let hero = app.descendants(matching:.any)["homeAthlete"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout:15),player)
        waitForHitTarget(app.buttons["soloCareer"])
        XCTAssertEqual(hero.label,"Player signing a tennis ball")
        let image = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        image.name = "Lobby " + player + " " + phase
        image.lifetime = .keepAlways
        add(image)
        app.terminate()
      }
    }
  }

  func testLobbyLidContactAndSmile() {
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    for player in playableWomen + playableMen {
      app.launchArguments = ["-athleteModel",player,"-sound","NO"]
      app.launchEnvironment["SWIPETENNIS_TEST_LOBBY_MOVE"] = "autograph"
      app.launchEnvironment["SWIPETENNIS_TEST_LOBBY_TIME"] = "6.1"
      for phase in ["blink","smile"] {
        app.launchEnvironment["SWIPETENNIS_TEST_FACE"] = phase
        launchReady(app)
        let hero = app.descendants(matching:.any)["homeAthlete"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout:15))
        waitForHitTarget(app.buttons["soloCareer"])
        Thread.sleep(forTimeInterval:1.4)
        let frame = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        frame.name = "Face " + player + " " + phase
        frame.lifetime = .keepAlways
        add(frame)
        app.terminate()
      }
    }
  }

  func testLobbyVoiceAndRecovery() {
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    for (player,move) in [("Luca","autograph"),("Nico","racketTaps"),("Remy","interview"),
                          ("Tessa","autograph"),("Raul","racketTaps"),("Sara","interview")] {
      app.launchArguments = ["-athleteModel",player,"-sound","YES","-courtVolume","0.3","-lobbyMusic","NO"]
      app.launchEnvironment["SWIPETENNIS_TEST_LOBBY_MOVE"] = move
      app.launchEnvironment["SWIPETENNIS_TEST_VOICE"] = "YES"
      launchReady(app)
      let hero = app.descendants(matching:.any)["homeAthlete"].firstMatch
      XCTAssertTrue(hero.waitForExistence(timeout:15))
      let start = Date()
      var index = 0
      repeat {
        let frame = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        frame.name = "Voice " + player + " " + String(format:"%03d",index)
        frame.lifetime = .keepAlways
        add(frame)
        index += 1
        Thread.sleep(forTimeInterval:0.12)
      } while Date().timeIntervalSince(start) < 14
      app.terminate()
    }
  }

  func testSaraLobbyGestures() {
    let app = XCUIApplication()
    for (move,label) in [("autograph","Player signing a tennis ball"),
                         ("racketTaps","Player tapping a tennis ball with a racket"),
                         ("interview","Player giving a courtside interview")] {
      app.launchArguments = ["-athleteModel","Sara"]
      app.launchEnvironment["SWIPETENNIS_TEST_LOBBY_MOVE"] = move
      launchReady(app)
      let hero = app.descendants(matching:.any)["homeAthlete"].firstMatch
      XCTAssertTrue(hero.waitForExistence(timeout:15))
      XCTAssertEqual(hero.label,label)
      for phase in ["Action","Recovery"] {
        let presented = expectation(description:"Sara \(move) \(phase)")
        DispatchQueue.main.asyncAfter(deadline:.now()+(phase == "Action" ? 1.6 : 3.4)) { presented.fulfill() }
        wait(for:[presented],timeout:8)
        XCTAssertEqual(hero.label,label)
        captureCareer("Sara \(move) \(phase)",app)
      }
      app.terminate()
    }
  }

  func testLobbyPropGrips() {
    let app = XCUIApplication()
    for player in ["Raul","Sara","Remy"] {
      for move in ["interview","racketTaps"] {
        app.launchArguments = ["-athleteModel",player]
        app.launchEnvironment["SWIPETENNIS_TEST_LOBBY_MOVE"] = move
        launchReady(app)
        waitForHitTarget(app.buttons["soloCareer"])
        let pose = expectation(description:"Prop at full reach")
        DispatchQueue.main.asyncAfter(deadline:.now()+1.6) { pose.fulfill() }
        wait(for:[pose],timeout:5)
        captureCareer(player + " " + move,app)
        app.terminate()
      }
    }
  }

  func testTitlePointToPermanentTrophy() {
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_CAREER"] = UUID().uuidString
    app.launchEnvironment["SWIPETENNIS_TEST_TITLE"] = "London Major"
    app.launchEnvironment["SWIPETENNIS_TEST_SLAM_POINT"] = "1"
    app.launchArguments = ["-athleteModel","Sara"]
    launchReady(app)
    let career = app.buttons["soloCareer"]
    waitForHitTarget(career)
    career.tap()
    let play = app.buttons["playSlam"]
    waitForHitTarget(play)
    play.tap()
    let recap = app.buttons["nextPracticePoint"]
    XCTAssertTrue(recap.waitForExistence(timeout:90))
    recap.tap()
    let done = app.buttons["closeCeremony"]
    waitForHitTarget(done)
    done.tap()
    let finish = app.buttons["abandonJourney"]
    for _ in 0..<8 where !finish.isHittable { app.swipeUp() }
    waitForHitTarget(finish)
    finish.tap()
    app.buttons["End journey"].tap()
    XCTAssertTrue(app.buttons["startJourney"].waitForExistence(timeout:8))
    app.terminate()
    app.launchEnvironment.removeValue(forKey:"SWIPETENNIS_TEST_TITLE")
    launchReady(app)
    waitForHitTarget(career)
    career.tap()
    let cabinet = app.buttons["slamCabinet"]
    scrollToLockerRow(cabinet,in:app)
    cabinet.tap()
    let trophy = app.buttons.containing(NSPredicate(format:"label CONTAINS 'London Major' AND label CONTAINS 'Champion'")).firstMatch
    waitForHitTarget(trophy)
    waitForRender(app,in:[CGRect(x:0.119,y:0.229,width:0.117,height:0.055)])
    captureCareer("Trophy cabinet",app)
    trophy.tap()
    waitForHitTarget(done)
    done.tap()
  }

  func testSlamTrophyCeremonies() {
    let app = XCUIApplication()
    for (player,event) in [("Raul","Melbourne Major"),("Sara","London Major"),("Mara","Paris Major"),("Nico","New York Major")] {
      app.launchEnvironment["SWIPETENNIS_TEST_CAREER"] = UUID().uuidString
      app.launchEnvironment["SWIPETENNIS_TEST_TITLE"] = event
      app.launchArguments = ["-athleteModel",player]
      launchReady(app)
      let career = app.buttons["soloCareer"]
      waitForHitTarget(career)
      captureCareer(player + " lobby",app)
      career.tap()
      let show = app.buttons["showCeremony"]
      waitForHitTarget(show)
      show.tap()
      let done = app.buttons["closeCeremony"]
      waitForHitTarget(done)
      XCTAssertTrue(app.staticTexts["Champion"].exists)
      XCTAssertTrue(app.staticTexts.containing(NSPredicate(format:"label CONTAINS 'vs bots'")).firstMatch.exists)
      waitForStage("championPresentation",in:app)
      captureCareer(event + " ceremony",app)
      done.tap()
      app.terminate()
    }
  }

  func testCareerResumesAtSavedPointAfterQuickPlay() throws {
    let app = XCUIApplication()
    app.launchArguments += ["-watchedQuickStartV1", "YES"]
    app.launchArguments += ["-showPointResults", "YES"]
    launchReady(app)
    let career = app.buttons["soloCareer"]
    XCTAssertTrue(career.waitForExistence(timeout: 10))
    career.tap()
    let chapterLink = app.buttons["clubChapter"]
    scrollToLockerRow(chapterLink,in:app)
    chapterLink.tap()
    let play = app.buttons["playCareerGame"]
    guard play.waitForExistence(timeout: 5) else { throw XCTSkip("The club chapter is already complete on this simulator.") }
    play.tap()
    let start = app.buttons["startPractice"]
    if start.waitForExistence(timeout: 3) { start.tap(); chooseOpeningService(app) }
    let next = app.buttons["nextPracticePoint"]
    XCTAssertTrue(next.waitForExistence(timeout: 35))
    let savedScore = app.staticTexts["resultScore"].label
    XCTAssertFalse(savedScore.isEmpty)
    app.terminate()
    launchReady(app)
    openPracticeSetup(app)
    let quick = app.buttons["quickGuestPlay"]
    if quick.exists { quick.tap() } else { app.buttons["takeCourt"].tap() }
    XCTAssertTrue(start.waitForExistence(timeout: 8))
    start.tap()
    chooseOpeningService(app)
    XCTAssertTrue(next.waitForExistence(timeout: 35))
    app.terminate()
    launchReady(app)
    career.tap()
    scrollToLockerRow(chapterLink,in:app)
    chapterLink.tap()
    XCTAssertTrue(play.label.contains("Resume game"))
    play.tap()
    XCTAssertTrue(next.waitForExistence(timeout: 10))
    XCTAssertEqual(app.staticTexts["resultScore"].label, savedScore)
  }

  func testQuickStartCrosscourtAndThreeTryLimit() {
    let app = XCUIApplication()
    app.launchArguments = ["-completedQuickStartV1", "NO"]
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    let play = app.buttons["warmupPlay"]
    let next = app.buttons["warmupNext"]
    let retry = app.buttons["warmupRetry"]
    func stroke(_ x: CGFloat, _ y: CGFloat) {
      let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
      start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: x, dy: y)))
    }
    XCTAssertTrue(play.waitForExistence(timeout: 20))
    play.tap()
    XCTAssertTrue(app.staticTexts["serveControlStatus"].waitForExistence(timeout: 8))
    app.buttons["Pause Quick Start"].tap()
    app.buttons["Skip this shot"].tap()
    XCTAssertTrue(play.waitForExistence(timeout: 8))
    play.tap()
    XCTAssertTrue(app.staticTexts["warmupCue"].waitForExistence(timeout: 8))
    stroke(80, 0)
    // Read the cue at a beginner's pace, then make a wide diagonal.
    let prompt = app.staticTexts["warmupCue"]
    let cue = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS 'up and left'"), object: prompt)
    XCTAssertEqual(XCTWaiter.wait(for: [cue], timeout: 6), .completed)
    stroke(-114, -50)
    XCTAssertTrue(next.waitForExistence(timeout: 15))
    XCTAssertTrue(app.staticTexts["Nice shot!"].exists)
    XCTAssertFalse(retry.exists)
    next.tap()
    XCTAssertTrue(play.waitForExistence(timeout: 8))
    play.tap()
    for attempt in 1...3 {
      XCTAssertTrue(prompt.waitForExistence(timeout: 8))
      stroke(-75, 0)
      stroke(-70, -80) // Deliberately stay on the wrong side.
      if attempt < 3 {
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        retry.tap()
      }
    }
    XCTAssertTrue(next.waitForExistence(timeout: 15))
    XCTAssertFalse(retry.exists)
    XCTAssertTrue(app.staticTexts["Let’s keep going."].exists)
    next.tap()
    XCTAssertTrue(app.buttons["lobbyPractice"].waitForExistence(timeout: 20))
  }

  func testFirstLaunchRequiresQuickStart() {
    let app = XCUIApplication()
    app.launchArguments = ["-completedQuickStartV1", "NO"]
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    app.launch()
    let lesson = app.staticTexts["warmupFeed"]
    XCTAssertTrue(lesson.waitForExistence(timeout: 15))
    XCTAssertEqual(lesson.label, "Place your serve")
    app.buttons["Pause Quick Start"].tap()
    XCTAssertTrue(app.buttons["Resume Quick Start"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.buttons["Close Quick Start"].exists)
    XCTAssertFalse(app.buttons["warmupNext"].exists)
    XCTAssertFalse(app.buttons["yourClubs"].exists)
    XCTAssertFalse(app.buttons["lobbyProfile"].exists)
    XCUIDevice.shared.orientation = .landscapeLeft
    app.buttons["Resume Quick Start"].tap()
    XCTAssertTrue(lesson.waitForExistence(timeout: 10))
  }

  func testLandingMenuAndRatedMaleOpponent() {
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "empty"
    app.launchArguments += ["-athleteModel", "Luca"]
    launchReady(app)
    let clubs = app.buttons["yourClubs"]
    let avatar = app.buttons["playerOutfits"]
    let lesson = app.buttons["matchdayWarmup"]
    XCTAssertTrue(clubs.waitForExistence(timeout: 20))
    XCTAssertEqual(clubs.frame.midY, avatar.frame.midY, accuracy: 2)
    XCTAssertLessThan(clubs.frame.maxX, avatar.frame.minX)
    let career = app.buttons["soloCareer"]
    XCTAssertEqual(avatar.frame.midY,career.frame.midY,accuracy:2)
    XCTAssertLessThan(avatar.frame.maxX,career.frame.minX)
    XCTAssertFalse(app.buttons["matchdayFilm"].exists)
    XCTAssertFalse(app.buttons["playPractice"].exists)
    app.buttons["lobbyPractice"].tap()
    waitForHitTarget(lesson)
    let guide = app.descendants(matching:.any)["howToPlay"].firstMatch
    XCTAssertTrue(guide.waitForExistence(timeout:8))
    XCTAssertLessThan(lesson.frame.midY,guide.frame.midY)
    app.navigationBars["Practice"].buttons.element(boundBy:0).tap()
    app.buttons["matchdayQuickMatch"].tap()
    let difficulty = app.buttons["matchDifficulty"]
    XCTAssertTrue(difficulty.waitForExistence(timeout: 10))
    difficulty.tap()
    app.buttons["Hard"].tap()
    let opponent = app.buttons["matchAvatar"]
    XCTAssertTrue(opponent.waitForExistence(timeout: 10))
    opponent.tap()
    XCTAssertFalse(app.buttons["Emil"].exists)
    app.buttons["Raul"].tap()
    XCTAssertEqual(app.descendants(matching: .any)["matchOpponent"].firstMatch.value as? String, "Raul")
    XCTAssertTrue(app.descendants(matching: .any)["matchOpponentSTR"].firstMatch.exists)
    app.buttons["startConfiguredMatch"].tap()
    XCTAssertTrue(app.buttons["coinHeads"].waitForExistence(timeout: 26))
  }

  func testRatedWomensOpponentFollowsSelectedTier() {
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "empty"
    app.launchArguments += ["-athleteModel", "Sara"]
    launchReady(app)
    app.buttons["matchdayQuickMatch"].tap()

    let selected = app.descendants(matching: .any)["matchOpponent"].firstMatch
    XCTAssertTrue(selected.waitForExistence(timeout: 10))
    XCTAssertEqual(selected.value as? String, "Asha")
    XCTAssertTrue(app.descendants(matching: .any)["matchOpponentSTR"].firstMatch.exists)

    app.buttons["matchDifficulty"].tap()
    app.buttons["Medium"].tap()
    app.buttons["matchAvatar"].tap()
    XCTAssertFalse(app.buttons["Asha"].exists)
    app.buttons["Etta"].tap()
    XCTAssertEqual(selected.value as? String, "Etta")
    app.buttons["startConfiguredMatch"].tap()
    XCTAssertTrue(app.buttons["coinHeads"].waitForExistence(timeout: 26))
  }

  func testRotationAndWinningShotReplay() throws {
    let app = XCUIApplication()
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "empty"
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    launchReady(app)
    openPracticeSetup(app)
    let quick = app.buttons["quickGuestPlay"]
    guard quick.waitForExistence(timeout:5) else { throw XCTSkip("This simulator profile already mastered the academy.") }
    quick.tap()
    let start = app.buttons["startPractice"]
    XCTAssertTrue(start.waitForExistence(timeout:8))
    func capture(_ name: String) {
      let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
      attachment.name = name
      attachment.lifetime = .keepAlways
      add(attachment)
    }
    capture("Portrait-ready")
    XCUIDevice.shared.orientation = .landscapeLeft
    capture("Landscape-ready")
    start.tap()
    chooseOpeningService(app)
    let playing = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:start)
    XCTAssertEqual(XCTWaiter.wait(for:[playing],timeout:10),.completed)
    capture("Landscape-rally")
    playUntilHighlight(app)
    // Exercise the same completed seven-return point on every run. Opening
    // rallies may now correctly go straight to the score.
    app.terminate()
    XCUIDevice.shared.orientation = .portrait
    app.launchArguments = ["-watchedQuickStartV1","YES","-showPointResults","YES"]
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "savedLongRally"
    launchReady(app)
    app.buttons["matchdayResume"].tap()
    let skip = app.buttons["Skip"]
    XCTAssertTrue(skip.waitForExistence(timeout: 35))
    XCTAssertTrue(app.staticTexts["playingHighlight"].waitForExistence(timeout: 10))
    capture("Winning-shot")
    if skip.exists && skip.isHittable { skip.tap() }
    XCUIDevice.shared.orientation = .portrait
    // Review the completed point from the result card.
    let replay = app.buttons["replayPracticePoint"]
    XCTAssertTrue(replay.waitForExistence(timeout:30))
    replay.tap()
    XCTAssertTrue(app.buttons["replayCameraNeutral"].waitForExistence(timeout:15))
    app.buttons["replayCameraNeutral"].tap()
    app.buttons["freezeContact"].tap()
    XCTAssertTrue(app.buttons["Play replay"].exists)
    let atContact = app.staticTexts["replayTime"].label
    if app.buttons["freezeBounce"].exists {
      app.buttons["freezeBounce"].tap()
      XCTAssertNotEqual(app.staticTexts["replayTime"].label,atContact)
    }
    let loop = app.buttons["loopContact"]
    loop.tap()
    XCTAssertTrue(loop.isSelected)
    XCTAssertTrue(app.buttons["Pause replay"].exists)
    app.buttons["freezeContact"].tap()
    XCTAssertFalse(loop.isSelected)
    XCTAssertTrue(app.buttons["Share highlight"].exists)
    app.buttons["Replay the decision"].tap()
    XCTAssertTrue(app.staticTexts["At your opponent’s contact"].waitForExistence(timeout:5))
    app.buttons["Frozen 3D view"].tap()
    app.buttons["Done"].firstMatch.tap()
    XCTAssertTrue(app.buttons["replayCameraNeutral"].waitForExistence(timeout:5))
    app.buttons["Done"].tap()
    XCTAssertTrue(replay.waitForExistence(timeout:8))
    let retry = app.buttons["Retry this ball"]
    if retry.exists {
      let saved = app.staticTexts["resultScore"].label
      retry.tap()
      app.buttons["startTacticalAttempt"].tap()
      app.buttons["Done"].tap()
      XCTAssertTrue(replay.waitForExistence(timeout:8))
      XCTAssertEqual(app.staticTexts["resultScore"].label,saved)
    }
  }
  func testConfirmedProfileCanBeRenamedAndRestoredOnTheScoreboard() throws {
    let env = ProcessInfo.processInfo.environment
    guard let user = env["PROFILE_TEST_USER"], let token = env["PROFILE_TEST_TOKEN"] else {
      throw XCTSkip("Requires a local account with an empty profile.")
    }
    let app = XCUIApplication()
    app.launchEnvironment = ["SWIPETENNIS_LOCAL_TEST_URL": "http://127.0.0.1:8788/api/",
      "SWIPETENNIS_LOCAL_TEST_USER": user, "SWIPETENNIS_LOCAL_TEST_TOKEN": token]
    launchReady(app)
    let settings = app.buttons["lobbyProfile"]
    waitForHitTarget(settings)
    settings.tap()
    let edit = app.buttons["editPlayerProfile"].firstMatch
    waitForHitTarget(edit)
    edit.tap()
    let save = app.buttons["savePlayerProfile"]
    let first = app.textFields["profileFirstName"], last = app.textFields["profileLastName"]
    XCTAssertTrue(first.waitForExistence(timeout: 10))
    XCTAssertTrue(save.exists)
    XCTAssertFalse(save.isEnabled)
    XCTAssertTrue(app.textFields["City"].exists)
    XCTAssertTrue(app.textFields["State or region"].exists)
    XCTAssertTrue(app.textFields["Country"].exists)
    first.tap(); first.typeText("River")
    save.tap()
    let layout = app.descendants(matching:.any)["homeAthlete"].firstMatch
    let containsName = { (name: String) in
      XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", name), object: layout)
    }
    let current = app.descendants(matching: .any)["settingsPlayerName"].firstMatch
    XCTAssertTrue(current.waitForExistence(timeout: 10))
    XCTAssertEqual(current.value as? String, "River")
    edit.tap()
    XCTAssertTrue(last.waitForExistence(timeout: 8))
    last.tap(); last.typeText("Park")
    app.buttons["savePlayerProfile"].tap()
    let saved = app.descendants(matching: .any)["settingsPlayerName"].firstMatch
    XCTAssertTrue(saved.waitForExistence(timeout: 10))
    XCTAssertEqual(saved.value as? String, "River Park")
    app.terminate()
    app.launchEnvironment["SWIPETENNIS_TEST_MATCH_POINT"] = "ordinaryPoint"
    app.launchArguments += ["-showPointResults", "NO"]
    launchReady(app)
    XCTAssertEqual(XCTWaiter.wait(for: [containsName("River Park")], timeout: 12), .completed)
    app.buttons["lobbyJournal"].tap()
    app.buttons["journalScore"].tap()
    app.buttons["startMatch"].tap()
    XCTAssertTrue(app.staticTexts["River Park"].firstMatch.waitForExistence(timeout: 8))
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["matchdayResume"].tap()
    let board = app.descendants(matching: .any)["pointScoreboard"].firstMatch
    XCTAssertTrue(board.waitForExistence(timeout: 35))
    XCTAssertTrue(board.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "River Park, 3 games, 15 points")).firstMatch.exists)
    XCTAssertTrue(board.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Morgan, 2 games, 40 points")).firstMatch.exists)
  }

  func testClubInvitationLinkPreviewsDeclinesAndJoins() throws {
    let env = ProcessInfo.processInfo.environment
    guard let user = env["INVITE_TEST_USER"], let token = env["INVITE_TEST_TOKEN"],
      let accept = env["INVITE_TEST_ACCEPT"], let decline = env["INVITE_TEST_DECLINE"] else {
      throw XCTSkip("Requires a local Worker invitation fixture.")
    }
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    app.launchEnvironment = ["SWIPETENNIS_LOCAL_TEST_URL": "http://127.0.0.1:8788/api/",
      "SWIPETENNIS_LOCAL_TEST_USER": user, "SWIPETENNIS_LOCAL_TEST_TOKEN": token]
    launchReady(app)
    let acceptButton = app.buttons["acceptClubLink"]
    let declineButton = app.buttons["declineClubLink"]
    let close = app.buttons["Close"].firstMatch
    app.open(URL(string: "swipetennis://club/invite/\(decline)")!)
    XCTAssertTrue(declineButton.waitForExistence(timeout: 12))
    XCTAssertTrue(app.staticTexts["Family Rally"].firstMatch.exists)
    XCTAssertTrue(app.staticTexts["Club admin"].firstMatch.exists)
    XCTAssertTrue(app.staticTexts["Members"].firstMatch.exists)
    declineButton.tap()
    XCTAssertTrue(app.staticTexts["Invitation declined"].waitForExistence(timeout: 8))
    close.tap()
    app.open(URL(string: "swipetennis://club/invite/\(accept)")!)
    XCTAssertTrue(acceptButton.waitForExistence(timeout: 12))
    acceptButton.tap()
    XCTAssertTrue(app.staticTexts["You joined the club"].waitForExistence(timeout: 8))
    close.tap()

    let clubs = app.buttons["yourClubs"]
    waitForHitTarget(clubs)
    clubs.tap()
    let family = app.staticTexts["Family Rally"].firstMatch
    let older = app.staticTexts["Practice Courts"].firstMatch
    XCTAssertTrue(family.waitForExistence(timeout: 10))
    XCTAssertTrue(older.exists)
    XCTAssertLessThan(family.frame.minY, older.frame.minY)
  }

  func testClubNightAndAdminAccess() throws {
    let env = ProcessInfo.processInfo.environment
    guard let user = env["CLUB_TEST_USER"], let token = env["CLUB_TEST_TOKEN"],
          let title = env["CLUB_TEST_NAME"], let role = env["CLUB_TEST_ROLE"] else {
      throw XCTSkip("Requires a local admin or member fixture.")
    }
    let app = XCUIApplication()
    app.launchEnvironment = ["SWIPETENNIS_LOCAL_TEST_URL":"http://127.0.0.1:8788/api/",
      "SWIPETENNIS_LOCAL_TEST_USER":user,"SWIPETENNIS_LOCAL_TEST_TOKEN":token]
    launchReady(app)
    app.buttons["yourClubs"].tap()
    let club = app.staticTexts[title].firstMatch
    XCTAssertTrue(club.waitForExistence(timeout:10))
    club.tap()
    let nights = app.buttons["clubNights"]
    XCTAssertTrue(nights.waitForExistence(timeout:10))
    let settings = app.buttons["manageClub"]
    if role == "admin" {
      XCTAssertTrue(settings.exists)
      settings.tap()
      XCTAssertTrue(app.buttons["saveClubSettings"].waitForExistence(timeout:8))
      app.buttons["Close"].firstMatch.tap()
    } else {
      XCTAssertFalse(settings.exists)
    }
    nights.tap()
    XCTAssertTrue(app.staticTexts["Weekly meetup"].firstMatch.waitForExistence(timeout:10))
  }

  func testPrivateClubNeedsOnlyAName() throws {
    let env = ProcessInfo.processInfo.environment
    guard let user = env["CLUB_NEW_USER"], let token = env["CLUB_NEW_TOKEN"] else {
      throw XCTSkip("Requires a local non-admin account.")
    }
    let app = XCUIApplication()
    app.launchEnvironment = ["SWIPETENNIS_LOCAL_TEST_URL":"http://127.0.0.1:8788/api/",
      "SWIPETENNIS_LOCAL_TEST_USER":user,"SWIPETENNIS_LOCAL_TEST_TOKEN":token]
    launchReady(app)
    app.buttons["yourClubs"].tap()
    XCTAssertTrue(app.buttons["createClub"].waitForExistence(timeout:10))
    app.buttons["createClub"].tap()
    let name = app.textFields["clubName"]
    XCTAssertTrue(name.waitForExistence(timeout:5))
    XCTAssertFalse(app.buttons["Create club"].isEnabled)
    name.tap()
    name.typeText("Weekend Rally")
    XCTAssertTrue(app.buttons["Create club"].isEnabled)
    app.buttons["Public"].tap()
    XCTAssertFalse(app.buttons["Create club"].isEnabled)
  }

  func testYourClubsAppearsFirstAndSortsMatches() throws {
    let env = ProcessInfo.processInfo.environment
    guard let user = env["CLUB_TEST_USER"], let token = env["CLUB_TEST_TOKEN"] else {
      throw XCTSkip("Requires a local Worker clubs fixture.")
    }
    let app = XCUIApplication()
    XCUIDevice.shared.orientation = .portrait
    app.launchEnvironment = ["SWIPETENNIS_LOCAL_TEST_URL": "http://127.0.0.1:8788/api/",
      "SWIPETENNIS_LOCAL_TEST_USER": user, "SWIPETENNIS_LOCAL_TEST_TOKEN": token]
    launchReady(app)
    let clubs = app.buttons["yourClubs"]
    XCTAssertTrue(clubs.waitForExistence(timeout: 15))
    XCTAssertLessThan(clubs.frame.minY, app.buttons["lobbyPractice"].frame.minY)
    clubs.tap()
    let first = app.staticTexts["Flight Club"].firstMatch
    let second = app.staticTexts["Quiet Courts"].firstMatch
    XCTAssertTrue(first.waitForExistence(timeout: 10))
    XCTAssertTrue(second.exists)
    XCTAssertLessThan(first.frame.minY, second.frame.minY)
    first.tap()
    let stats = app.buttons["Player Stats"].firstMatch
    XCTAssertTrue(stats.waitForExistence(timeout: 10))
    stats.tap()
    XCTAssertTrue(app.staticTexts["Top 10 by wins"].firstMatch.waitForExistence(timeout: 10))
    let ongoing = app.staticTexts["River vs Casey · AI"].firstMatch
    let newest = app.staticTexts["River vs Jules · AI"].firstMatch
    let oldest = app.staticTexts["Alex · AI vs Casey · AI"].firstMatch
    for _ in 0..<7 {
      if ongoing.isHittable && oldest.isHittable { break }
      app.swipeUp()
    }
    XCTAssertTrue(ongoing.exists && newest.exists && oldest.exists)
    XCTAssertLessThan(ongoing.frame.minY, newest.frame.minY)
    XCTAssertLessThan(newest.frame.minY, oldest.frame.minY)
  }

  func testTournamentPointReplay() throws {
    let env = ProcessInfo.processInfo.environment
    guard let token = env["TOUR_TEST_TOKEN"], let user = env["TOUR_TEST_USER"] else {
      throw XCTSkip("Requires a local Worker cup fixture.")
    }
    let app = XCUIApplication()
    app.launchArguments += ["-watchedQuickStartV1", "YES"]
    app.launchEnvironment = ["SWIPETENNIS_LOCAL_TEST_URL":"http://127.0.0.1:8788/api/",
      "SWIPETENNIS_LOCAL_TEST_USER":user,"SWIPETENNIS_LOCAL_TEST_TOKEN":token]
    app.launchArguments += ["-showPointResults", "YES"]
    launchReady(app)
    app.buttons["quickCup"].tap()
    let draw = app.buttons.containing(.staticText,identifier:env["TOUR_TEST_TITLE"] ?? "Replay test").firstMatch
    for _ in 0..<6 where !draw.isHittable { app.swipeUp() }
    XCTAssertTrue(draw.isHittable)
    draw.tap()
    let play = app.buttons["playCupMatch"]
    for _ in 0..<5 where !play.isHittable { app.swipeUp() }
    play.tap()
    let ready = app.buttons["I'm ready to play"]
    XCTAssertTrue(ready.waitForExistence(timeout:12)); ready.tap()
    if env["TOUR_TEST_GUEST"] == "1" {
      let receive = app.buttons["coinReceive"]
      XCTAssertTrue(receive.waitForExistence(timeout:18))
      XCTAssertFalse(app.buttons["coinHeads"].exists)
      receive.tap()
    } else { chooseOpeningService(app) }
    let automatic = app.buttons["Skip"]
    let next = app.buttons["Next point"]
    let first = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in automatic.exists || next.exists },object:nil)
    XCTAssertEqual(XCTWaiter.wait(for:[first],timeout:50),.completed)
    let replay = app.buttons["replayCupPoint"]
    if !automatic.exists && !replay.exists {
      XCTAssertTrue(next.isEnabled)
      return
    }
    let accessible = XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == true AND hittable == true"),object:replay)
    XCTAssertEqual(XCTWaiter.wait(for:[accessible],timeout:30),.completed)
    replay.tap()
    XCTAssertTrue(app.buttons["replayCameraNeutral"].waitForExistence(timeout:15))
    app.buttons["replayCameraNeutral"].tap()
    app.buttons["Done"].tap()
    XCTAssertTrue(app.buttons["Next point"].isEnabled)
    XCTAssertTrue(replay.exists)
  }
  /// The local API fixture can hold POST /points open through the next service turn.
  func testSignedInPlayerCanStartTheNextServiceTurnDuringScoreUpload() throws {
    let environment = ProcessInfo.processInfo.environment
    guard let token = environment["PACE_TEST_TOKEN"], let owner = environment["PACE_TEST_USER"] else {
      throw XCTSkip("Requires a signed-in local score-upload fixture.")
    }
    let app = XCUIApplication()
    app.launchEnvironment = ["SWIPETENNIS_LOCAL_TEST_URL":"http://127.0.0.1:8788/api/",
      "SWIPETENNIS_LOCAL_TEST_USER":owner,"SWIPETENNIS_LOCAL_TEST_TOKEN":token]
    app.launchArguments += ["-showPointResults", "YES"]
    launchReady(app)
    startConfiguredMatch(app)
    chooseOpeningService(app)
    let next = app.buttons["nextPracticePoint"]
    XCTAssertTrue(next.waitForExistence(timeout:85))
    next.tap()
    let speed = app.sliders["serveGaugeSpeed"]
    XCTAssertTrue(speed.waitForExistence(timeout:20))
    app.buttons["Pause practice"].tap()
    XCTAssertTrue(app.navigationBars["Match paused"].waitForExistence(timeout:10))
  }
  func testPracticeFlow() {
    let app = XCUIApplication()
    app.launchArguments += ["-watchedQuickStartV1", "YES"]
    launchReady(app)
    openPracticeSetup(app)
    app.swipeUp()
    app.swipeUp()
    let court = app.buttons["takeCourt"]
    XCTAssertTrue(court.waitForExistence(timeout: 5))
    if !court.isEnabled {
      // New players must learn the required skills before match play is available.
      app.swipeDown()
      app.swipeDown()
      let demo = app.buttons["unlockCourtDemo"]
      XCTAssertTrue(demo.waitForExistence(timeout: 5))
      demo.tap()
      let next = app.buttons["continueShotDemo"]
      for _ in 0..<5 where !next.isHittable { app.swipeUp() }
      XCTAssertTrue(next.isHittable)
      next.tap()
      XCTAssertTrue(app.buttons["tryDemoShot"].waitForExistence(timeout: 5))
      app.buttons["Done"].tap()
      return
    }
    court.tap()
    let start = app.buttons["startPractice"]
    XCTAssertTrue(start.waitForExistence(timeout: 5))
    start.tap()
    chooseOpeningService(app, receive: false)
    let pause = app.buttons["Pause practice"]
    XCTAssertTrue(pause.waitForExistence(timeout: 5))
    pause.tap()
    XCTAssertTrue(app.staticTexts["Match paused"].waitForExistence(timeout: 3))
    app.buttons["startPractice"].tap()
    pause.tap()
    XCTAssertTrue(app.buttons["saveAndLeave"].waitForExistence(timeout: 3))
    app.buttons["saveAndLeave"].tap()
    XCTAssertTrue(app.buttons["resumeSavedMatch"].waitForExistence(timeout: 5))
    app.buttons["resumeSavedMatch"].tap()
    let pauseMatch = app.buttons["Pause practice"]
    XCTAssertTrue(pauseMatch.waitForExistence(timeout: 5))
    pauseMatch.tap()
    app.buttons["discardMatch"].tap()
    XCTAssertTrue(app.buttons["takeCourt"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["resumeSavedMatch"].exists)
  }
  func testManualMatchAndRelaunch() {
    let app = XCUIApplication()
    app.launchArguments += ["-watchedQuickStartV1", "YES"]
    launchReady(app)
    app.buttons["lobbyJournal"].tap()
    app.buttons["journalScore"].tap()
    let one = app.textFields["playerOne"]
    if !one.waitForExistence(timeout:5) {
      let end = app.buttons["End this match"]
      for _ in 0..<6 where !end.isHittable { app.swipeUp() }
      XCTAssertTrue(end.isHittable)
      end.tap()
      app.buttons["Save & close match"].tap()
    }
    XCTAssertTrue(one.waitForExistence(timeout: 5))
    one.tap()
    one.typeText("Alex")
    let two = app.textFields["playerTwo"]
    two.tap()
    two.typeText("Sam")
    app.swipeUp()
    let start = app.buttons["startMatch"]
    XCTAssertTrue(start.waitForExistence(timeout: 5))
    start.tap()
    app.segmentedControls.buttons["Manual"].tap()
    app.buttons["Ace"].tap()
    XCTAssertTrue(app.staticTexts["15"].exists)
    app.terminate()
    launchReady(app)
    app.buttons["lobbyJournal"].tap()
    app.buttons["journalScore"].tap()
    XCTAssertTrue(app.staticTexts["15"].waitForExistence(timeout: 5))
    app.swipeUp()
    app.buttons["Undo"].tap()
  }
}

extension SwipeTennisUITests {
  func testJournalAffirmations() {
    let app = XCUIApplication()
    func capture(_ name: String) {
      let image = XCTAttachment(screenshot: app.screenshot())
      image.name = name
      image.lifetime = .keepAlways
      add(image)
    }
    launchReady(app)
    let journal = app.buttons["lobbyJournal"]
    XCTAssertTrue(journal.waitForExistence(timeout: 15))
    journal.tap()
    let open = app.buttons["journalAffirmations"]
    XCTAssertTrue(open.waitForExistence(timeout: 8))
    open.tap()
    let line = app.staticTexts["affirmationLine"]
    XCTAssertTrue(line.waitForExistence(timeout: 5))
    capture("Affirmation card")
    let first = line.label
    app.buttons["Next card"].tap()
    XCTAssertNotEqual(line.label, first)
    app.buttons["affirmationQuiz"].tap()
    for index in 0..<5 {
      let answer = app.buttons.matching(identifier: "affirmationAnswer").firstMatch
      XCTAssertTrue(answer.waitForExistence(timeout: 5))
      answer.tap()
      let next = app.buttons["affirmationContinue"]
      XCTAssertTrue(next.waitForExistence(timeout: 4))
      if !next.isHittable { app.swipeUp() }
      if index == 0 { capture("Quiz feedback") }
      next.tap()
    }
    XCTAssertTrue(app.staticTexts["Quiz results"].waitForExistence(timeout: 4))
    app.buttons["affirmationProgress"].tap()
    XCTAssertTrue(app.buttons["Back to cards"].waitForExistence(timeout: 4))
    capture("Mastery progress")
    app.buttons["Back to cards"].tap()
    let last = line.label
    app.buttons["Done"].tap()
    open.tap()
    XCTAssertTrue(line.waitForExistence(timeout: 4))
    XCTAssertNotEqual(line.label, last)
  }
}
