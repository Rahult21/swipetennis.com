import SpriteKit
import SwiftUI

struct PracticeSetupView: View {
  @EnvironmentObject var store: AppStore
  @EnvironmentObject var account: CoachAccountStore
  @EnvironmentObject private var demos: ShotDemoStore
  @State private var training: TrainingExercise?
  @State private var settings = PracticeSettings()
  @State private var botProfiles: [CupBotProfile] = []
  private var selectedBot: CupBotProfile? {
    botProfiles.first { $0.level == CupLevel(settings.difficulty) && BotStyle(cupKey: $0.style) == settings.style }
  }
  @EnvironmentObject private var slot: PracticeMatchSlot
  @State private var presentedMatch: SavedPracticeMatch?
  private var savedMatch: SavedPracticeMatch? { slot.match(for: account.owner, displayName: account.profile?.displayName) }

  @State private var showGuide = false
  var body: some View {
    CourtMenu(.form) {
      if let savedMatch {
        Section {
          Button { presentedMatch = savedMatch } label: {
            Label {
              VStack(alignment: .leading, spacing: 4) {
                Text("Resume match").font(.headline)
                Text(resumeScore(savedMatch.engine)).font(.subheadline).foregroundStyle(.secondary)
              }
            } icon: { Image(systemName: "play.circle.fill") }
          }.accessibilityIdentifier("resumeSavedMatch")
        } footer: { Text("Starting a new match replaces this save.") }
      } else if let error = slot.loadError {
        Section { Text(error).foregroundStyle(.secondary) }
      }
      if !demos.progress.unlocksCourt {
        Section {
          Button("Quick play") {
            presentedMatch = .quickPlay(owner: account.identity?.userID ?? DemoProgressArchive.guest,
              name: account.displayName, preferences: settings)
          }.accessibilityIdentifier("quickGuestPlay")
        } footer: { Text("Play a seven-point tiebreak right away. Starting replaces the saved match on this device.") }
        Section {
          Label("Finish the first five skills", systemImage: "lock.fill").font(.headline)
          Text("\(demos.progress.requiredCompletedCount)/5 complete. Complete the academy foundations to unlock custom match setup.")
            .font(.subheadline).foregroundStyle(.secondary)
          CourtMenuLink { ShotDemoHub() } label: {
            Label("Continue guided demo", systemImage: "figure.tennis")
          }.accessibilityIdentifier("unlockCourtDemo")
        }
      }
      Section("Tactics practice") {
        Button("Serve + 1", systemImage: "scope") { training = .servePlusOne }
        Button("Net positioning", systemImage: "figure.tennis") { training = .net }
      }
      Section {
        Picker("Play against", selection: $settings.local) {
          Text("Opponent").tag(false)
          Text("Local two-player").tag(true)
        }
        if !settings.local {
          Picker("Difficulty", selection: $settings.difficulty) {
            ForEach(Difficulty.allCases, id: \.self) { Text($0.title).tag($0) }
          }.pickerStyle(.segmented)
          Picker("Playing style", selection: $settings.style) {
            ForEach(BotStyle.allCases, id: \.self) { style in
              Label(style.rawValue, systemImage: style.symbol).tag(style)
            }
          }.pickerStyle(.navigationLink)
          let rating = selectedBot?.rating ?? CupLevel(settings.difficulty).startingBotSTR
          LabeledContent("Opponent STR", value: rating.formatted(.number.precision(.fractionLength(1...2))))
        }
      } header: { Text("Opponent") } footer: {
        Text(settings.local ? "Local two-player results stay off the public leaderboard."
          : "All difficulty levels count toward your Coachability personal bests. Playing style changes your opponent’s tactics.")
      }
      Section {
        Picker("Arena", selection: Binding(get: { settings.matchVenue }, set: { venue in
          settings.venue = venue; settings.surface = venue.surface
        })) {
          ForEach(TennisVenue.allCases, id: \.self) { Text("\($0.rawValue) · \($0.surface.rawValue)").tag($0) }
        }.accessibilityIdentifier("chooseArena")
        CourtMenuLink("Avatar") { LockerRoom() }
        if !settings.local { Toggle("All-court training", isOn: $settings.allCourtTraining) }
      } header: { Text("Court") } footer: {
        Text("Swipe forward after your shot and before the far bounce to approach the net.")
      }
      Section {
        Picker("Scoring", selection: $settings.scoring) {
          ForEach(PracticeScoring.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.accessibilityIdentifier("practiceScoring")
        LabeledContent("You", value: account.displayName)
          .accessibilityIdentifier("practicePlayerName")
        TextField("Opponent name (optional)", text: $settings.opponentName).textContentType(.name)
          .accessibilityIdentifier("practiceOpponentName")
      } header: { Text("Match") } footer: { Text(settings.scoring.detail) }
      Section {
        Button { showGuide = true } label: { Label("How to play", systemImage: "hand.draw") }
      } footer: { Text("Tap your half or make a small swipe to run to yellow, then swipe again to aim your return. A longer flick hits deeper and harder. After contact, tap or swipe to your reset spot. White marks the baseline opposite the predicted contact, within three feet of center. Choose a spot near the net to follow your shot in.") }
    }.navigationTitle("Play & practice")
      .fullScreenCover(item:$training) { TrainingCourtView($0,surface:settings.surface) }
      .safeAreaInset(edge: .bottom) {
        Button { takeCourt(using: settings) } label: {
          Label(savedMatch == nil ? "Take the court" : "Start new match", systemImage: demos.progress.unlocksCourt ? "play.fill" : "lock.fill").frame(maxWidth: .infinity)
        }.buttonStyle(.borderedProminent).controlSize(.large)
          .disabled(!demos.progress.unlocksCourt)
          .accessibilityHint(demos.progress.unlocksCourt ? "Start with your selected settings" : "Finish the first five guided-demo skills to unlock")
          .accessibilityIdentifier("takeCourt").padding(.horizontal, 20).padding(.vertical, 10)
          .background(.bar)
      }
      .onAppear {
        settings = store.data.practice
        settings.playerName = account.displayName
      }
      .task { if let profiles: [CupBotProfile] = try? await account.request("cups/bots", authenticated: false) { botProfiles = profiles } }
      .onChange(of: account.displayName) { _, name in settings.playerName = name }
      .onChange(of: demos.progress.unlocksCourt) { _, unlocked in if !unlocked { presentedMatch = nil } }
      .sensoryFeedback(.selection, trigger: settings.difficulty)
      .fullScreenCover(item: $presentedMatch) { match in
        PracticeGameView(match: match)
      }
      .sheet(isPresented: $showGuide) { CourtGuideView() }

  }
  private func resumeScore(_ engine: PracticeEngine) -> String {
    let score = engine.scoring
    if score.format == .tiebreak { return engine.scoreSummary }
    return "Games \(score.games[0])–\(score.games[1]) · Points \(score.pointLabel(0))–\(score.pointLabel(1))"
  }
  private func openNewMatch() {
    let owner = account.identity?.userID ?? DemoProgressArchive.guest
    var matchSettings = settings
    if !matchSettings.local {
      switch matchSettings.style {
      case .baseline: matchSettings.opponentSpecialty = .counterpuncher
      case .aggressive: matchSettings.opponentSpecialty = .aggressiveBaseliner
      case .volley: matchSettings.opponentSpecialty = .serveAndVolley
      case .allcourt: matchSettings.opponentSpecialty = .allCourt
      case .retriever: matchSettings.opponentSpecialty = .grinder
      }
      matchSettings.botST = selectedBot?.rating
      matchSettings.botCapabilities = selectedBot?.capabilities
    }
    var engine = PracticeEngine(settings: matchSettings)
    if !matchSettings.local, let opponent = matchSettings.opponentSpecialty?.singlesOpponent(for: .selected) {
      engine.playerModels = [.selected, opponent]
    }
    presentedMatch = SavedPracticeMatch(owner: owner, engine: engine)
  }
  private func takeCourt(using selected: PracticeSettings) {
    demos.activate(userID: account.identity?.userID)
    guard demos.progress.unlocksCourt else { return }
    settings = selected
    settings.playerName = account.displayName
    store.data.practice = settings
    store.save()
    openNewMatch()
  }
}
struct PracticeGameView: View {
  @EnvironmentObject private var journal: AppStore
  @AppStorage("showPointResults") private var showPointResults = false
  @EnvironmentObject var account: CoachAccountStore
  @Environment(\.dismiss) var dismiss
  @Environment(\.scenePhase) var scenePhase
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @StateObject private var session: PracticeSession
  @State private var showPointDetails = false
  @State private var training: TrainingExercise?
  @State private var replayReview: ReplayReview?
  @State private var shownHighlight: UUID?
  @State private var pendingHighlight: UUID?
  private var hasPresentation: Bool { game.phase == .finished || game.flight != nil || session.scene.performance.replay.canPlay }
  @State private var finishedBreak: UUID?
  private var offersReplay: Bool { hasPresentation && game.qualifiesForReplay(viewer:0) }
  private var showsBreak: Bool {
    game.phase == .point && !offersReplay && (finishedBreak != game.feedback.id || !game.showsPointResult)
  }
  private var highlightFinished: Bool { !offersReplay || shownHighlight == game.feedback.id }
  @EnvironmentObject private var career: SoloCareerStore
  @EnvironmentObject private var slot: PracticeMatchSlot
  @State private var leaving = false
  @State private var saveError: String?
  let owner: String
  let startImmediately: Bool
  let exhibition: Bool
  init(match: SavedPracticeMatch, startImmediately: Bool = false, exhibition: Bool = false) {
    self.exhibition = exhibition
    self.startImmediately = startImmediately
    owner = match.owner
    _session = StateObject(wrappedValue: PracticeSession(engine: match.engine))
  }
  var game: PracticeEngine { session.snapshot }
  private var movementControls: some View {
    LiveCourt(scene:session.scene,paused:session.paused || replayReview != nil,reviewing:replayReview != nil)
      .accessibilityValue(game.presentsNetOvation && game.isResolvingPoint ? "Stadium celebration" : session.scene.isIntroducingCourt ? "Court entrance" : game.promptsReturnSwipe ? "Swipe to hit" : "On court")
      .accessibilityLabel("Practice court. \(game.isResolvingPoint ? game.pointResolution?.reaction?.affirmation?.text ?? game.feedback.title : game.feedback.title)")
      .accessibilityAction(named: "Show point result") { session.scene.dismissAffirmation() }
      .accessibilityAction(named: "Move to contact") {
        session.scene.engine.tapCourt(0, at: session.scene.engine.intercept(0))
      }
      .accessibilityAction(named: "Recover") { session.scene.engine.recover(0) }
      .accessibilityAction(named: "Approach the net") { session.scene.engine.followShot(0) }
      .accessibilityAction(named: "Split step") { session.scene.engine.beginSplit(0) }
      .accessibilityAction(named: "Set blue target") {
        session.scene.engine.requestServe(session.scene.engine.scoring.server)
        session.snapshot = session.scene.engine
      }
      .accessibilityAction(named: "Swing toward blue") {
        let server = game.scoring.server
        session.scene.engine.swingServe(Vec(x: 0, y: 82), side: server, tossID: game.servePreparation?.tossID)
      }
      .accessibilityAction(named: "Serve wide") { session.scene.engine.chooseServe(.wide, side: 0) }
      .accessibilityAction(named: "Serve center") { session.scene.engine.chooseServe(.center, side: 0) }
      .accessibilityAction(named: "Serve body") { session.scene.engine.chooseServe(.body, side: 0) }
  }
  private var courtView: some View {
    movementControls.accessibilityIdentifier("livePracticeCourt")
      .accessibilityAction(named: "Down the line") { session.scene.engine.selectShotSwipe(Vec(x: 0, y: -40), side: 0) }
      .accessibilityAction(named: "Crosscourt") {
        session.scene.engine.selectShotSwipe(Vec(x: game.players[0].pos.x < PracticeEngine.width / 2 ? 35 : -35, y: -35), side: 0)
      }
      .accessibilityAction(named: "Short angle") {
        session.scene.engine.selectShotSwipe(Vec(x: game.players[0].pos.x < PracticeEngine.width / 2 ? 40 : -40, y: 0), side: 0)
      }
      .accessibilityAction(named: "Lob") { session.scene.engine.selectShotSwipe(Vec(x: 0, y: 40), side: 0) }
      .accessibilityAction(named: "Drop shot") {
        if session.scene.engine.canChooseShot(0) { session.scene.engine.choose(0, .drop) }
      }
      .accessibilityAction(named: "Crosscourt slice") {
        if session.scene.engine.canChooseShot(0) { session.scene.engine.choose(0, .slice) }
      }
  }
  var body: some View {
    ZStack {
      // Mount the live renderer with the match. Creating it beneath the
      // setup sheet can leave its drawable presenting stale aerial frames.
      if !startImmediately && game.phase == .ready && game.matchToss == nil {
        Color.clear.courtMenuSurface().ignoresSafeArea()
      } else {
        courtView.ignoresSafeArea()
      }
      if replayReview == nil {
        if !session.paused && !session.scene.isIntroducingCourt && game.humanServing {
          ServeControlStatus(game: game)
            .padding(.leading, 9).padding(.top, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        if !session.paused, !session.scene.isIntroducingCourt, game.humanServing,
           let serve = game.displayedServeGauges, serve.canTune {
          GeometryReader { geometry in
            // The outer thirds leave room for the athlete and racket on both service sides.
            let width = min(144, geometry.size.width * 0.34)
            HStack(spacing: 0) {
              ServeGauge(title: "Speed", level: serve.profile.speed, tint: TennisTheme.lime,
                editable: true) { setServe(speed: $0, side: serve.server) }
                .frame(width: width)
              Spacer(minLength: 0)
              ServeGauge(title: "Spin", level: serve.profile.spin, tint: .mint,
                editable: true) { setServe(spin: $0, side: serve.server) }
                .frame(width: width)
            }
            .environment(\.layoutDirection, .leftToRight)
            .padding(.horizontal, 12)
            .padding(serve.server == 0 ? .bottom : .top, serve.server == 0 ? 2 : 44)
            .rotationEffect(.degrees(serve.server == 1 && game.settings.local ? 180 : 0))
            .frame(maxHeight: .infinity, alignment: serve.server == 0 ? .bottom : .top)
          }
        }
        if let power = game.inventory.held, !game.settings.tournament, game.phase.isPlaying && !session.paused {
          Button {
            session.scene.engine.usePower()
            session.scene.publish?(session.scene.engine)
          } label: {
            Image(systemName: game.inventory.armed == true ? "checkmark" : power.symbol)
              .font(.system(size: 14, weight: .bold))
              .foregroundStyle(Color.black)
              .frame(width: 30, height: 30)
              .background(Color.mint, in: Circle())
              .overlay(Circle().stroke(.white.opacity(0.85), lineWidth: 1))
              .frame(width: 44, height: 44).contentShape(Rectangle())
          }
          .buttonStyle(.plain).disabled(!game.canUsePower)
          .accessibilityLabel(power.rawValue).accessibilityValue(game.inventory.armed == true ? "Armed" : "Ready")
          .accessibilityHint(power.hint).accessibilityIdentifier("courtPower")
          .padding(.trailing, 2).padding(.bottom, game.displayedServeGauges?.server == 0 ? 35 : 1)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        if showPointResults, let event = game.coach.events.last, event.success, game.phase.isPlaying && !session.paused {
          LiveCoachAward(event: event, recent: game.time - game.coach.lastEventAt < 1.5)
            .id(event.id)
        }
        if !session.paused && (game.phase != .ready || game.openingToss != nil) && !game.showsPointResult {
          VStack(spacing: 0) {
            Button { session.pause() } label: { CourtControlIcon(symbol: "pause.fill") }
              .buttonStyle(.plain).accessibilityLabel("Pause practice")
            if game.phase.isPlaying { MatchCameraMenu(scene: session.scene) }
          }
            .padding(.trailing, 6).padding(.top, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.black.ignoresSafeArea()).statusBarHidden(true)
      .accessibilityHidden(game.showsPointResult && !session.paused)
      .overlay(alignment: .bottom) {
        if let toss = game.openingToss, !session.paused {
          MatchTossPanel(game:game,toss:toss,intro:session.scene.introduction,
                         wins:journal.wins(for:game),viewer:nil,announce:session.scene.announceToss,finish:advance,skip: {
            session.scene.engine.skipOpeningToss()
            advance()
          }) { face in
            session.scene.engine.callCoin(face, side: 0)
            session.snapshot = session.scene.engine
            checkpoint()
          } choose: { serve in
            guard let side = game.openingChooser else { return }
            session.scene.engine.chooseOpeningServe(serve, side: side)
            session.snapshot = session.scene.engine
            checkpoint()
          }
        }
      }
      .overlay {
        if replayReview == nil && !session.paused && showsBreak {
          BetweenPointScore(game:game, active:scenePhase == .active, scene:session.scene) {
            finishedBreak = game.feedback.id
          }
        } else if replayReview == nil && game.showsPointResult && !session.paused && highlightFinished {
          if !showPointResults && game.phase == .point {
            Color.clear.task(id:scenePhase) {
              guard scenePhase == .active else { return }
              advance()
            }
          } else {
            PointResultOverlay(game: game, onContinue: advance, onDetails: { showPointDetails = true },
              onRetry: retrySeed == nil || game.coach.records.last?.winner != 1 || game.settings.local ? nil : { training = .retry },
              contact: session.scene.performance.replay.heights[0]?.label, quickMatch: startImmediately,
              onReplay: offersReplay ? {
                replayReview = ReplayReview(clip:session.scene.performance.replay,game:game,stadium:session.scene.stadium)
              } : nil)
          }
        }
      }
      .onChange(of: game.showsPointResult, initial:true) { _, visible in
        if visible && offersReplay && shownHighlight != game.feedback.id && replayReview == nil {
          pendingHighlight = game.feedback.id
          replayReview = ReplayReview(clip:session.scene.performance.replay,game:game,automatic:true,stadium:session.scene.stadium)
        }
      }
      .fullScreenCover(item:$training) { mode in
        if let seed = retrySeed { TrainingCourtView(mode,surface:game.settings.surface,original:seed,comparison:game.feedback.title + " " + game.feedback.reason) }
      }
      .overlay {
        if let active = replayReview {
          PointReplayView(review:active) {
            session.scene.returnFromReplay()
            if let pendingHighlight { shownHighlight = pendingHighlight; self.pendingHighlight = nil }
            replayReview = nil
          }.id(active.id)
        }
      }
      .sheet(isPresented: $showPointDetails) {
        NavigationStack {
          CourtMenu(.list) {
            Section("Coachability \(game.coach.pointScore >= 0 ? "+" : "")\(game.coach.pointScore) CP") {
              CoachPointBreakdown(events: game.coach.events)
            }
          }.navigationTitle("Point details").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showPointDetails = false } } }
        }.presentationDragIndicator(.visible)
      }
      .onAppear {
        session.scene.announcesScores = true
        session.restoreInventory(owner: owner)
        if session.scene.engine.settings.rallyRatings == nil {
          session.scene.engine.settings.rallyRatings = RallyRatings(near: account.identity?.stRating?.points)
        }
        if startImmediately && game.phase == .ready { advance() }
        if game.phase.isPlaying && !session.paused { session.scene.configureMotion() }
        if game.settings.slamRound == nil && (account.profile != nil || account.isSignedIn || session.scene.engine.settings.playerName.isEmpty) {
          session.scene.engine.settings.playerName = account.displayName
          session.scene.engine.settings.scoreboardFirstName = account.profile?.firstName
        }
        session.snapshot = session.scene.engine
        session.scene.reduceMotion = reduceMotion
        UIApplication.shared.isIdleTimerDisabled = true
      }
      .onDisappear {
        if training == nil { session.pause() }
        UIApplication.shared.isIdleTimerDisabled = false
      }
      .onChange(of: scenePhase) { _, phase in
        if phase != .active {
          // The replay already pauses the live court and handles its own foreground return.
          if replayReview == nil { session.pause() }
          checkpoint()
          UIApplication.shared.isIdleTimerDisabled = false
        } else {
          UIApplication.shared.isIdleTimerDisabled = true
        }
      }
      .onChange(of: reduceMotion) { _, value in session.scene.reduceMotion = value }
      .onChange(of: game.coach.records.last?.id) { _, id in
        if id != nil {
          if !exhibition, game.settings.slamRound == nil, game.settings.pressureDay == nil, !game.settings.local, let point = game.coach.records.last { account.enqueue([point], owner: owner) }
          checkpoint(duringPlay:true)
        }
      }
      .onChange(of: game.scoring.winner, initial: true) { _, winner in
        if let day = game.settings.pressureDay, let winner {
          DailyRival.record(day:day, won:winner == 0, owner:owner)
        }
        if winner != nil { checkpoint(duringPlay: true) }
      }
      .onChange(of: session.paused) { _, paused in
        if paused && game.settings.isCareer && saveError == nil { checkpoint() }
      }
      .onChange(of: game.inventory) { _, _ in checkpoint(duringPlay:true) }
      .sheet(isPresented: Binding(
        get: { (game.phase == .ready && ((game.openingToss == nil && !startImmediately) || saveError != nil)) || session.paused },
        set: { shown in if !shown && session.paused && !leaving { session.resume() } }
      )) {
        PracticeSessionSheet(session: session, saveError: saveError, onStart: advance,
          onSave: { leave(saving: true) }, onDiscard: { leave(saving: false) })
          .disabled(leaving)
          .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
          .interactiveDismissDisabled(leaving || !session.paused || (game.phase == .ready && game.openingToss == nil))
      }
  }
  private var retrySeed: PracticeEngine? {
    let recording = session.scene.performance.replay
    if game.flight?.serve == true && game.flight?.hitter == 0 { return recording.serviceRetry }
    return recording.decisions[0]?.game ?? recording.serviceRetry
  }
  private func setServe(speed: ServeLevel? = nil, spin: ServeLevel? = nil, side: Int) {
    session.scene.engine.adjustServe(speed: speed, spin: spin, side: side)
    session.snapshot = session.scene.engine
  }
  private func advance() {
    do {
      if game.phase == .finished && (startImmediately || game.settings.isCareer) {
        try persistCheckpoint(duringPlay: false)
        leaving = true
        session.scene.discardReplay()
        dismiss()
        return
      }
      try session.start(save: saveMatch)
      saveError = nil
    } catch { showSaveError(error) }
  }
  private func saveMatch(_ engine: PracticeEngine) throws {
    guard !exhibition else { return }
    if engine.settings.isCareer { try career.checkpoint(engine, owner: owner) }
    else if engine.settings.pressureDay == nil { try slot.save(engine, owner: owner) }
  }
  private func checkpoint(duringPlay: Bool = false) {
    do { try persistCheckpoint(duringPlay:duringPlay) }
    catch { showSaveError(error) }
  }
  private func persistCheckpoint(duringPlay: Bool) throws {
    guard !exhibition else { return }
    guard !leaving else { return }
    let engine = session.scene.engine
    if engine.scoring.winner != nil, try journal.recordPractice(engine, owner: owner) {
      Task {
        try? await journal.syncSTRMatches(account)
        await account.refreshRanking()
      }
    }
    let backgroundFailure: ((Error) -> Void)? = duringPlay && engine.phase != .finished ? showSaveError : nil
    if engine.settings.isCareer {
      try career.checkpoint(engine, owner: owner, onBackgroundFailure:backgroundFailure)
      return
    }
    guard slot.match(for: owner)?.id == engine.coach.sessionID else { return }
    if engine.phase == .finished { try slot.discard(engine.coach.sessionID, owner: owner) }
    else { try slot.save(engine, owner: owner, onBackgroundFailure:backgroundFailure) }
  }
  private func showSaveError(_ error: Error) {
    saveError = "Match storage is unavailable. \(error.localizedDescription)"
    session.pause()
  }
  private func leave(saving: Bool) {
    guard !leaving else { return }
    let engine = session.scene.engine
    do {
      if exhibition || saving || engine.settings.slamRound != nil {
        try saveMatch(engine)
      } else if engine.settings.isCareer {
        try career.discard(engine.coach.sessionID, owner: owner)
      } else {
        try slot.discard(engine.coach.sessionID, owner: owner)
      }
      leaving = true
      replayReview = nil
      session.scene.discardReplay()
      dismiss()
    } catch { showSaveError(error) }
  }
}

struct ServeGauge: View {
  let title: String
  let level: ServeLevel
  let tint: Color
  let editable: Bool
  let select: (ServeLevel) -> Void

  @ScaledMetric(relativeTo: .caption) private var labelWidth: CGFloat = 34

  var body: some View {
    GeometryReader { area in
      let labelSpace = min(labelWidth, area.size.width * 0.4)
      let start = labelSpace + 6
      let span = max(1, area.size.width - start - 6)
      ZStack(alignment: .leading) {
        Text(title)
          .font(.caption.weight(.semibold)).foregroundStyle(.white)
          .lineLimit(1).minimumScaleFactor(0.75)
          .frame(width: labelSpace, alignment: .leading)
        Canvas { context, size in
          let y = size.height / 2
          let marker = start + span * CGFloat(level.rawValue) / 2
          var track = Path()
          track.move(to: CGPoint(x: start, y: y))
          track.addLine(to: CGPoint(x: start + span, y: y))
          context.stroke(track, with: .color(.white.opacity(0.65)), lineWidth: 1.5)
          var ticks = Path()
          for stop in ServeLevel.allCases {
            let x = start + span * CGFloat(stop.rawValue) / 2
            ticks.move(to: CGPoint(x: x, y: y - 3))
            ticks.addLine(to: CGPoint(x: x, y: y + 3))
          }
          context.stroke(ticks, with: .color(.white.opacity(0.8)), lineWidth: 1)
          var needle = Path()
          needle.move(to: CGPoint(x: marker - 3, y: y - 6))
          needle.addLine(to: CGPoint(x: marker + 3, y: y - 6))
          needle.addLine(to: CGPoint(x: marker, y: y + 5))
          needle.closeSubpath()
          context.fill(needle, with: .color(tint))
        }
      }
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0).onChanged { touch in
        guard editable else { return }
        // Touching the label starts calibration without moving the needle.
        if touch.location.x < labelSpace { select(level); return }
        let fraction = min(1, max(0, (touch.location.x - start) / span))
        if let value = ServeLevel(rawValue: Int((fraction * 2).rounded())) { select(value) }
      })
    }.frame(height: 44)
    .accessibilityRepresentation {
      Slider(value: Binding(get: { Double(level.rawValue) }, set: { raw in
        if editable, let value = ServeLevel(rawValue: Int(raw.rounded())) { select(value) }
      }), in: 0...2, step: 1) { Text(title) }
        .accessibilityValue(level.label)
        .accessibilityIdentifier("serveGauge" + title)
        .disabled(!editable)
    }
  }
}

struct PracticeSessionSheet: View {
  @ObservedObject var session: PracticeSession
  let saveError: String?
  let onStart: () -> Void
  let onSave: () -> Void
  let onDiscard: () -> Void
  @State private var showGuide = false
  var game: PracticeEngine { session.snapshot }
  private var beforeOpening: Bool { game.phase == .ready && game.openingToss == nil }
  private var canSave: Bool { !beforeOpening && game.settings.pressureDay == nil && game.phase != .finished }
  private var title: String {
    beforeOpening ? (game.settings.slamRound ?? game.settings.clubEncounter?.title ?? "Ready to play") : "Match paused"
  }
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 10) {
            if let eventTitle = game.settings.eventTitle, let round = game.settings.slamRound {
              Text(eventTitle + " · " + (beforeOpening ? game.settings.venueLabel : round))
                .font(.headline).foregroundStyle(.white)
            }
            Label("\(game.settings.surface.rawValue) court · \(game.settings.isCareer ? "First to \(game.settings.careerTarget) · Win by two" : game.scoring.format == .tennis ? "One set" : "Tiebreak")",
              systemImage: "tennisball").font(.subheadline.weight(.semibold)).foregroundStyle(TennisTheme.lime)
            ForEach(0..<2) { side in
              HStack {
                Text(game.scoreboardName(side)).font(.title3.weight(.semibold))
                if game.openingToss == nil && game.scoring.server == side {
                  Image(systemName: "tennisball.fill").font(.caption).foregroundStyle(TennisTheme.lime)
                    .accessibilityLabel("Serving")
                }
                Spacer()
                if game.phase != .ready || game.settings.isCareer {
                  Text(game.scoring.format == .tennis ? "\(game.scoring.games[side])   \(game.scoring.pointLabel(side))" : game.scoring.pointLabel(side))
                    .font(.title3.monospacedDigit()).accessibilityLabel(game.scoring.format == .tennis
                      ? "\(game.scoring.games[side]) games, \(game.scoring.pointLabel(side)) points" : "\(game.scoring.points[side]) points")
                }
              }.foregroundStyle(.white)
            }
          }
          .padding(16).background {
            let shape = RoundedRectangle(cornerRadius:18)
            if let event = game.settings.slamEvent { shape.fill(event.backdrop) }
            else { shape.fill(Color(red:0.08,green:0.23,blue:0.19)) }
          }
          if beforeOpening, game.settings.slamRound != nil, let rating = game.settings.botST {
            Label(game.athleteModel(1).specialty + " · " + STRating.label(rating,tentative:false),
                  systemImage:"figure.tennis").font(.subheadline)
          }
          if let encounter = game.settings.clubEncounter, beforeOpening {
            Label(encounter.cue, systemImage: "figure.tennis").font(.subheadline)
            if encounter == .debut && game.phase == .ready {
              Text("Your player runs to the ball. Swipe diagonally for a crosscourt return.")
                .font(.subheadline).foregroundStyle(.secondary)
            }
          }
          if let saveError { Label(saveError, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
          Button {
            if beforeOpening { onStart() } else { session.resume() }
          } label: {
            Text(beforeOpening ? (saveError == nil ? "Start match" : "Retry save") : "Resume")
              .font(.headline).frame(maxWidth: .infinity, minHeight: 32)
          }.buttonStyle(.borderedProminent).controlSize(.large).tint(Color(red: 0.10,green: 0.38,blue: 0.29))
            .accessibilityIdentifier("startPractice")
          if canSave {
            Button(action: onSave) {
              Text("Save and Exit").frame(maxWidth: .infinity, minHeight: 32)
            }.buttonStyle(.bordered).controlSize(.large).accessibilityIdentifier("saveAndLeave")
          }
          if game.settings.slamRound != nil && !canSave {
            Button("Return to draw", action:onSave).accessibilityIdentifier("returnToDraw")
          } else if game.settings.slamRound == nil {
            Button(role: .destructive, action: onDiscard) {
              Text(beforeOpening ? "Leave court" : "Exit Without Saving")
                .frame(maxWidth: .infinity, minHeight: 44)
            }.accessibilityIdentifier("discardMatch")
          }
          if beforeOpening {
            Button("How to play", systemImage: "questionmark.circle") { showGuide = true }
              .font(.subheadline.weight(.medium)).buttonStyle(.borderless)
          } else if session.paused && game.phase != .ready {
            PausedCourtCoach(game: game, miss: session.coachMiss)
          }
        }.padding(.horizontal,20).padding(.vertical,10)
      }.courtMenuSurface().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showGuide) { CourtGuideView() }
    }
  }
}

private struct LiveCoachAward: View {
  let event: CoachEvent
  let recent: Bool
  @State private var expanded = false

  var body: some View {
    GeometryReader { area in
      let landscape = area.size.width > area.size.height
      if landscape || recent {
        HStack(spacing: 4) {
          if landscape {
            Button { expanded.toggle() } label: { CourtControlIcon(symbol: expanded ? "minus" : "plus") }
              .accessibilityLabel(expanded ? "Hide Coachability point" : "Show Coachability point")
              .buttonStyle(.plain)
          }
          if !landscape || expanded {
            Text("+2 CP · " + (landscape ? event.reason : event.rule.title))
              .font(.caption.weight(.semibold)).foregroundStyle(.white)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.horizontal, 12).padding(.vertical, 7)
              .background(TennisTheme.green.opacity(0.94), in: RoundedRectangle(cornerRadius: 14))
              .allowsHitTesting(false)
          }
        }
        .frame(maxWidth: min(420, area.size.width - 96))
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
      }
    }
  }
}

struct PointScoreboard: View {
  let score: PracticeScore
  let names: [String]
  var round: String? = nil

  var body: some View {
    Grid(alignment:.trailing, horizontalSpacing:16, verticalSpacing:3) {
      GridRow {
        Color.clear.gridCellUnsizedAxes([.horizontal,.vertical])
        if score.format == .tennis { Text("Games") }
        Text(round ?? (score.format == .tennis ? "Points" : "Tiebreak"))
      }.font(.subheadline.bold()).foregroundStyle(.white.opacity(0.85))
      ForEach(0..<2) { side in
        GridRow {
          Text(names[side]).gridColumnAlignment(.leading).lineLimit(1).minimumScaleFactor(0.65)
          if score.format == .tennis { Text(String(score.games[side])) }
          Text(score.pointLabel(side))
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(score.format == .tennis
          ? "\(names[side]), \(score.games[side]) games, \(score.pointLabel(side)) points"
          : "\(names[side]), \(score.points[side]) tiebreak points")
      }
    }.font(.title2.bold().monospacedDigit()).foregroundStyle(.white)
      .padding(.horizontal,16).padding(.vertical,8)
      .background(.black.opacity(0.82),in:RoundedRectangle(cornerRadius:14))
      .accessibilityElement(children:.contain).accessibilityIdentifier("pointScoreboard")
      .allowsHitTesting(false)
  }
}

struct BetweenPointScore: View {
  let game: PracticeEngine
  let active: Bool
  let scene: TennisScene
  let finished: () -> Void

  var body: some View {
    VStack(spacing:8) {
      PointScoreboard(score:game.scoring,names:game.scoreboardNames,round:game.settings.slamRound)
      if game.showsAffirmation, let reaction = game.pointResolution?.reaction, let quote = reaction.affirmation {
        VStack(spacing:3) {
          Text(reaction.displayText).font(.title3.italic())
          if let author = quote.author { Text(author).font(.subheadline) }
        }.multilineTextAlignment(.center).foregroundStyle(.white)
          .padding(10).background(.black.opacity(0.78),in:RoundedRectangle(cornerRadius:12))
      }
    }.padding(.horizontal,12).frame(maxWidth:440)
      .accessibilityElement(children:.contain).accessibilityIdentifier("betweenPointScore")
      .allowsHitTesting(false)
      .task(id:active) {
        guard active else { return }
        scene.beginPointWalk()
        do { try await Task.sleep(for:.seconds(PointResolution.readyDuration)) } catch { return }
        finished()
      }
      .id(game.feedback.id)
  }
}

struct PointResultOverlay: View {
  let game: PracticeEngine
  let onContinue: () -> Void
  let onDetails: () -> Void
  var onRetry: (() -> Void)? = nil
  var contact: String?
  var quickMatch = false
  var onReplay: (() -> Void)? = nil
  var body: some View {
    GeometryReader { geometry in
      ZStack {
        Color.black.opacity(0.42).ignoresSafeArea()
        ViewThatFits(in: .vertical) {
          card(compact: false, landscape: geometry.size.width > geometry.size.height)
          card(compact: true, landscape: geometry.size.width > geometry.size.height)
          // Only unusually large accessibility text needs a scroll fallback.
          ScrollView { card(compact: true, landscape: geometry.size.width > geometry.size.height) }
        }.frame(maxWidth: 460).padding(.horizontal, 16).padding(.vertical, 12)
          .frame(width: geometry.size.width, height: geometry.size.height)
      }
    }.accessibilityAddTraits(.isModal)
  }
  private func card(compact: Bool, landscape: Bool) -> some View {
    PointResultCard(game: game, compact: compact, landscape: landscape,
      onContinue: onContinue, onDetails: onDetails, onRetry:onRetry, contact:contact, quickMatch:quickMatch, onReplay: onReplay)
  }
}

private extension CoachRule {
  var matchStrength: String {
    switch self {
    case .shortBallApproach: "Followed short balls in"
    case .deepCenterLob: "Lobbed deep balls to center"
    case .firstServeBody: "Returned to the server’s feet"
    case .secondServeRise: "Took second serves early"
    case .wideServeCross: "Served wide, then hit crosscourt"
    case .changeDirectionApproach: "Changed direction and moved in"
    case .recoveryAndSplit: "Recovered and split all point"
    }
  }

  var matchTip: String {
    switch self {
    case .shortBallApproach: "Follow short balls to the net"
    case .deepCenterLob: "Lob deep balls up the middle"
    case .firstServeBody: "Aim first returns at the server"
    case .secondServeRise: "Step in on second serves"
    case .wideServeCross: "Serve wide, then go crosscourt"
    case .changeDirectionApproach: "Move in after changing direction"
    case .recoveryAndSplit: "Reach white, then tap to split"
    }
  }
}

struct MatchCoachRecap: View {
  let stats: CoachJournalStats
  var onLightBackground = false

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Match coachability").font(.headline)
        Spacer()
        Text("\(stats.matchPoints) CP")
          .font(.subheadline.bold().monospacedDigit())
      }
      if !stats.rules.isEmpty {
        Text("Successful plays out of all chances").font(.caption).opacity(0.8)
      }
      group("Keep it up", symbol: "checkmark.circle.fill", rows: stats.highlights)
      group("Try next match", symbol: "scope", rows: stats.practiceNext, focus: true)
      if stats.rules.isEmpty {
        Text("No coaching chances this match. Look for a short ball to follow in next time.")
          .font(.subheadline).fixedSize(horizontal: false, vertical: true)
      }
    }.multilineTextAlignment(.leading).accessibilityIdentifier("matchCoachRecap")
  }

  @ViewBuilder private func group(_ title: String, symbol: String, rows: [CoachJournalStats.RuleResult], focus: Bool = false) -> some View {
    if !rows.isEmpty {
      VStack(alignment: .leading, spacing: 5) {
        Label(title, systemImage: symbol).font(.subheadline.bold())
          .foregroundStyle(onLightBackground ? TennisTheme.ink : TennisTheme.lime)
        ForEach(rows) { row in
          HStack(alignment: .firstTextBaseline) {
            Text(focus ? row.rule.matchTip : row.rule.matchStrength)
              .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text("\(row.followed) of \(row.total)").monospacedDigit().bold()
              .fixedSize().accessibilityLabel("\(row.followed) of \(row.total) successful")
          }.font(.subheadline).accessibilityElement(children: .combine)
        }
      }
    }
  }
}

/// A single-screen recap, with a bounded row per rule rather than a scrolling event log.
struct PointResultCard: View {
  @AppStorage("showPointResults") private var showPointResults = false
  let game: PracticeEngine
  var compact = false
  var landscape = false
  let onContinue: () -> Void
  let onDetails: () -> Void
  var onRetry: (() -> Void)? = nil
  var contact: String?
  var quickMatch = false
  var onReplay: (() -> Void)? = nil
  private var rows: [CoachPointSummary] { CoachPointSummary.rows(for: game.coach.events) }
  private var nextTitle: String {
    guard game.phase == .finished else { return game.scoring.lastAward == .game ? "Next game" : "Next point" }
    if game.settings.slamRound != nil { return "Return to draw" }
    if quickMatch { return "Return to Court" }
    return game.settings.isCareer ? "Career recap" : "Play again"
  }
  var body: some View {
    VStack(spacing: compact ? 10 : 14) {
      HStack(alignment: .top, spacing: 8) {
        VStack(alignment: .leading, spacing: 5) {
          Text(game.feedback.title)
            .font(.system(compact ? .title3 : .title2, design: .serif).weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
          if let power = game.powerEarnedThisPoint {
            Label("Power earned · \(power.rawValue)", systemImage: power.symbol)
              .font(.caption.bold()).foregroundStyle(.mint)
          }
          if game.phase != .finished {
            Text(game.feedback.reason).font(.caption).foregroundStyle(.white.opacity(0.85))
              .fixedSize(horizontal: false, vertical: true)
            Text(game.pointSplitSummary).font(.caption.weight(.semibold)).foregroundStyle(.mint)
              .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("pointSplitBonus")
          }
        }
        Spacer(minLength: 0)
        Button(action: onContinue) { Image(systemName: "xmark").frame(width: 44, height: 44) }
          .buttonStyle(.plain).accessibilityLabel(nextTitle).accessibilityIdentifier("closePointResult")
      }
      if game.phase != .finished {
        Toggle("Show point results", isOn: $showPointResults).font(.subheadline)
        if let note = game.changeoverNote { Label(note,systemImage:"binoculars.fill").font(.caption) }
        if let contact { Text("Last contact · " + contact).font(.caption.monospacedDigit()) }
        if let onRetry { Button("Retry this ball",systemImage:"arrow.uturn.backward",action:onRetry).font(.subheadline).buttonStyle(.bordered) }
      }
      VStack(spacing: 3) {
        Text(game.scoreSummary).font(.caption.weight(.semibold))
          .accessibilityIdentifier(game.scoring.format == .tiebreak ? "resultScore" : "resultGames")

        if game.scoring.format == .tennis && game.phase != .finished {
          Text("Points: \(game.scoreboardName(0)) \(game.scoring.pointLabel(0)) · \(game.name(1)) \(game.scoring.pointLabel(1))")
            .font(.caption).accessibilityIdentifier("resultScore")
        }
      }.monospacedDigit().foregroundStyle(TennisTheme.lime).multilineTextAlignment(.center)
      Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
      if game.phase == .finished {
        MatchCoachRecap(stats: game.coach.matchStats)
      } else {
        HStack {
          Text("Coachability").font(.subheadline.weight(.semibold))
          if landscape || !rows.isEmpty {
            Button(action: onDetails) {
              Image(systemName: landscape ? "plus.circle" : "info.circle").frame(width: 44, height: 44)
            }
            .buttonStyle(.plain).accessibilityLabel("All Coachability actions for this point")
            .accessibilityIdentifier("pointCoachDetails")
          }
          Spacer()
          Text("\(game.coach.pointScore >= 0 ? "+" : "")\(game.coach.pointScore) CP")
            .font(.headline.monospacedDigit()).foregroundStyle(TennisTheme.lime)
        }
        if !landscape {
          VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            if rows.isEmpty {
              Text("No CP opportunities this point.").font(.subheadline).foregroundStyle(.white.opacity(0.8))
            }
            ForEach(rows) { row in
              HStack(alignment: .top, spacing: 10) {
                Text(row.score).font((compact ? Font.caption : .subheadline).weight(.bold).monospacedDigit())
                  .foregroundStyle(row.misses == 0 ? TennisTheme.lime : row.successes == 0 ? Color(red: 1, green: 0.66, blue: 0.62) : .white)
                  .frame(width: 68, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 2) {
                  Text(row.reason).font(compact ? .caption : .subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                  if let tally = row.tally {
                    Text(tally).font(.caption2).foregroundStyle(.white.opacity(0.7))
                  }
                }
              }.accessibilityElement(children: .combine)
            }
          }.frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("pointCoachSummary")
        }
      }
      HStack(spacing: 10) {
        if let onReplay {
          Button(action: onReplay) {
            Label("Replay point", systemImage: "arrow.counterclockwise.circle.fill")
              .font(.headline).foregroundStyle(Color(red: 0.06,green: 0.16,blue: 0.27))
              .frame(maxWidth: .infinity,minHeight: 46)
              .background(Color(red: 0.55,green: 0.83,blue: 1), in: RoundedRectangle(cornerRadius: 14))
          }.buttonStyle(.plain).accessibilityHint("Watch this point at half speed from three angles.")
            .accessibilityIdentifier("replayPracticePoint")
        }
        Button(action: onContinue) {
          Text(nextTitle).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(Color(red: 0.1, green: 0.22, blue: 0.17))
            .background(TennisTheme.lime, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain).accessibilityIdentifier("nextPracticePoint")
      }
    }.foregroundStyle(.white).padding(compact ? 16 : 20)
      .background(Color(red: 0.09, green: 0.22, blue: 0.16), in: RoundedRectangle(cornerRadius: 24))
      .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(.white.opacity(0.14), lineWidth: 1) }
      .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
  }
}

struct CoachPointBreakdown: View {
  let events: [CoachEvent]
  var body: some View {
    if events.isEmpty {
      Text("No Coachability opportunities on this point.").font(.subheadline).foregroundStyle(.secondary)
    } else {
      ForEach(events) { event in
        HStack(alignment: .top, spacing: 12) {
          Text(event.success ? "+2" : "−1").font(.headline.monospacedDigit())
            .foregroundStyle(event.success ? TennisTheme.accent : .red).frame(width: 30)
          Text(event.reason).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 3).accessibilityElement(children: .combine)
      }.accessibilityIdentifier("pointCoachReasons")
    }
  }
}

private enum DailyRival {
  static let rivals: [TourRival] = [.casey, .morgan, .jules]
  static func index(_ day: Int) -> Int { (day + day / 3) % rivals.count }
  static func results(_ owner: String) -> [String:Bool] {
    UserDefaults.standard.dictionary(forKey:"pressure.results."+owner) as? [String:Bool] ?? [:]
  }
  static func record(day: Int, won: Bool, owner: String) {
    var saved = results(owner)
    guard saved[String(day)] == nil else { return }
    saved[String(day)] = won
    UserDefaults.standard.set(saved,forKey:"pressure.results."+owner)
  }
}
struct DailyPressureSection: View {
  var playingChanged: (Bool) -> Void = { _ in }
  @EnvironmentObject private var account: CoachAccountStore
  @State private var match: SavedPracticeMatch?
  @State private var results: [String:Bool] = [:]
  private var owner: String { account.identity?.userID ?? DemoProgressArchive.guest }
  var body: some View {
    TimelineView(.periodic(from:.now,by:60)) { time in
      let day = Int(time.date.timeIntervalSince1970 / 86400)
      let rival = DailyRival.index(day)
      let opponent = DailyRival.rivals[rival]
      let name = opponent.rawValue
      let past = results.compactMap { key, won -> (Int,Bool)? in
        guard let date = Int(key), date < day, DailyRival.index(date) == rival else { return nil }
        return (date,won)
      }.sorted { $0.0 > $1.0 }
      Section("Daily pressure challenge") {
        let start = ["5–6","6–5","6–6"][day % 3]
        Button {
          var settings = PracticeSettings(style:opponent.style,scoring:.tiebreak,opponentName:name)
          settings.pressureDay = day
          match = SavedPracticeMatch(owner:owner,engine:PracticeEngine(settings:settings))
        } label: {
          Label(results[String(day)] == nil ? "Play \(name) from \(start)" : "Play \(name) again from \(start)",systemImage:"tennisball.fill")
        }
        if let today = results[String(day)] { Text(today ? "Today’s challenge won" : "Today’s challenge lost") }
        if let last = past.first {
          Text(last.1 ? "\(name) returns for a rematch after your last win. You won \(past.filter { $0.1 }.count) of your \(past.count) past meetings." : "\(name) won your last meeting. Read the \(opponent.style.rawValue.lowercased()) pattern and turn the result around.").font(.caption)
        } else { Text("First meeting with \(name). \(opponent.style.detail)").font(.caption) }
      }
    }.task(id:owner) { results = DailyRival.results(owner) }
      .onChange(of: match?.id) { _, id in playingChanged(id != nil) }
      .fullScreenCover(item:$match,onDismiss:{ results = DailyRival.results(owner) }) { PracticeGameView(match:$0) }
  }
}

struct MatchTossPanel: View {
  let game: PracticeEngine
  let toss: MatchCoinToss
  @ObservedObject var intro: EntranceClock
  let wins: [Int]
  var recordTitle = "HEAD TO HEAD"
  var introCup: QuickCup? = nil
  var introIDs: [String] = []
  /// A nil viewer shares the device with both players.
  let viewer: Int?
  let announce: (CoinFace?) -> Void
  var finish: (() -> Void)? = nil
  let skip: () -> Void
  let call: (CoinFace) -> Void
  let choose: (Bool) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase
  @AppStorage("sound") private var sound = true
  @State private var revealed = false
  @State private var landed = false

  var body: some View {
    if intro.pending(game) {
      MatchIntroduction(game:game,clock:intro,wins:wins,recordTitle:recordTitle, cup:introCup, ids:introIDs)
        .id(game.coach.sessionID)
    } else {
      tossContent
    }
  }

  private struct TossPlayback: Equatable {
    let face: CoinFace?
    let active: Bool
    let reduceMotion: Bool
  }

  private var tossContent: some View {
    VStack(spacing: 0) {
      if toss.server == nil || !sound { panel }
      Button {
        intro.stopToss()
        skip()
      } label: {
        Label("Skip", systemImage: "forward.end.fill").font(.subheadline.bold())
          .padding(.horizontal, 16).frame(minHeight: 44)
          .background(.black.opacity(0.72), in: Capsule())
      }
      .buttonStyle(.plain).foregroundStyle(.white).padding(.bottom, 6)
      .accessibilityHint(toss.server == nil ? "Randomly choose who serves first" : "Start the match")
      .accessibilityIdentifier("skipMatchToss")
    }
    .task(id: toss.server) {
      guard toss.server != nil, let finish else { return }
      do { try await Task.sleep(for:MatchCoinToss.welcomeDuration) } catch { return }
      finish()
    }
    .task(id: TossPlayback(face:toss.result,active:phase == .active && toss.server == nil,reduceMotion:reduceMotion)) {
      guard phase == .active, toss.server == nil else { intro.stopToss(); return }
      guard let face = toss.result else { announce(nil); return }
      let id = game.coach.sessionID
      if reduceMotion { intro.stopToss() }
      else {
        intro.startToss(id)
        let untilReveal = MatchCoinToss.revealTime - intro.tossSeconds(for:id)
        if untilReveal > 0 {
          do { try await Task.sleep(for:.seconds(untilReveal)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        intro.duckTossMusic()
      }
      revealed = true
      announce(face)
      if !reduceMotion {
        let remaining = MatchCoinToss.revealDuration - intro.tossSeconds(for:id)
        if remaining > 0 {
          do { try await Task.sleep(for:.seconds(remaining)) } catch { return }
        }
        guard !Task.isCancelled else { return }
        intro.stopToss()
      }
      landed = true
    }
    .onDisappear { intro.stopToss() }
  }

  private var panel: some View {
    VStack(spacing: 8) {
      Text("Chair umpire").font(.caption.weight(.semibold)).foregroundStyle(.mint)
      if toss.server != nil {
        Text("Ready to play").font(.headline).accessibilityIdentifier("matchOpeningReady")
      } else if let result = toss.result, let winner = toss.winner {
        if landed {
          Text(result.rawValue + ". " + (winner != game.openingChooser
            ? game.name(1) + " defers the choice." : game.name(winner) + " won the toss."))
            .font(.subheadline)
          if viewer == nil || viewer == game.openingChooser {
            Text("Serve or receive?").font(.headline)
            HStack {
              Button("Serve") { choose(true) }.accessibilityIdentifier("coinServe")
              Button("Receive") { choose(false) }.accessibilityIdentifier("coinReceive")
            }
          } else { Text("Waiting for the toss winner to choose.").font(.headline) }
        } else if revealed {
          Text(result.rawValue).font(.headline).accessibilityIdentifier("coinTossFace")
        } else {
          Text("Coin toss").font(.headline)
        }
      } else {
        if !sound {
          Text(game.name(0) == "You" ? "Heads or tails?" : "Heads or tails, " + game.name(0) + "?")
            .font(.headline).accessibilityIdentifier("coinTossQuestion")
        }
        if viewer == nil || viewer == 0 {
          HStack {
            Button("Heads") { call(.heads) }.accessibilityIdentifier("coinHeads")
            Button("Tails") { call(.tails) }.accessibilityIdentifier("coinTails")
          }
        } else { Text("Waiting for the call.").font(.subheadline) }
      }
    }
    .multilineTextAlignment(.center).buttonStyle(.borderedProminent).tint(TennisTheme.accent)
    .foregroundStyle(.white).padding(.horizontal, 18).padding(.vertical, 10)
    .background(.black.opacity(0.80), in: RoundedRectangle(cornerRadius: 15))
    .padding(.horizontal).padding(.bottom, 6)
  }
}
