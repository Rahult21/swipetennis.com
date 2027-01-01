import SwiftUI

@main struct SwipeTennisApp: App {
  @UIApplicationDelegateAdaptor(ClubAlertDelegate.self) private var alerts
  @Environment(\.scenePhase) private var scenePhase
  @State private var isLaunching = true
  // SwiftUI can recreate the App value. Draw just once per launch.
  @State private var lobbyMove = SwipeTennisApp.openingMove
  private static let openingMove = nextLobbyMove()
  private static func nextLobbyMove() -> LobbyMove {
    #if DEBUG
    if RaulCapture.runID != nil { return .racketTaps }
    #endif
    #if targetEnvironment(simulator)
    switch ProcessInfo.processInfo.environment["SWIPETENNIS_TEST_LOBBY_MOVE"] {
    case "autograph": return .autograph
    case "interview": return .interview
    case "racketTaps": return .racketTaps
    default: break
    }
    #endif
    return LobbyMove.next()
  }
  @AppStorage("completedQuickStartV1") private var completedQuickStart = false
  @StateObject private var store = AppStore()
  @StateObject private var coachAccount = CoachAccountStore()
  @StateObject private var demos = ShotDemoStore()
  @StateObject private var cloud = CareerCloud()
  @StateObject private var career = makeCareer()
  @MainActor private static func makeCareer() -> SoloCareerStore {
    #if targetEnvironment(simulator)
    let environment = ProcessInfo.processInfo.environment
    if let key = environment["SWIPETENNIS_TEST_CAREER"], let session = UUID(uuidString:key) {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(session.uuidString)
      let store = SoloCareerStore(file:url)
      let owner = CupAPI.localTestIdentity?.userID ?? DemoProgressArchive.guest
      if let value = environment["SWIPETENNIS_TEST_TITLE"], let event = GrandSlam.allCases.first(where: { $0.title == value || $0.rawValue == value }),
         store.progress(for:owner).slam == nil {
        do {
          try store.startSlam(owner:owner,player:.selected,event:event,length:.short)
          if let journey = store.progress(for:owner).slam {
            for round in journey.rounds {
              guard var game = try store.enterSlam(owner:owner,id:journey.id,round:round.id)?.engine else { break }
              if round.id == journey.rounds.count - 1, environment["SWIPETENNIS_TEST_SLAM_POINT"] == "1" {
                // Resume on the opponent’s last, long ball. The real engine resolves the title.
                for _ in 0..<9 { game.scoring.award(0) }
                game.phase = .live
                game.launch(1,aim:game.players[0].pos,kind:.cross,fault:"long")
                try store.checkpoint(game,owner:owner)
                break
              }
              for _ in 0..<10 { game.scoring.award(0) }
              game.phase = .finished
              try store.checkpoint(game,owner:owner)
            }
          }
        } catch { assertionFailure(error.localizedDescription) }
      }
      return store
    }
    #endif
    return SoloCareerStore()
  }
  @StateObject private var practiceSlot = makePracticeSlot()
  @StateObject private var cups = CupStore()
  @StateObject private var clubs = ClubStore()
  init() { CourtVisualAids.register() }
  @MainActor private static func makePracticeSlot() -> PracticeMatchSlot {
    #if targetEnvironment(simulator)
    let fixture = ProcessInfo.processInfo.environment["SWIPETENNIS_TEST_MATCH_POINT"]
    if ["1","netRally","finalNetRally","ordinaryPoint","savedLongRally","insideWinner","empty"].contains(fixture ?? "") {
      // Each UI fixture has a private match slot and uses the normal presentation clocks.
      let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      let slot = PracticeMatchSlot(file:file)
      if fixture == "empty" { return slot }
      let format: PracticeScoring = fixture == "ordinaryPoint" ? .tennis : .tiebreak
      var game = PracticeEngine(settings:.init(scoring:format,playerName:"Alex",opponentName:"Morgan"))
      game.scoring = PracticeScore(format:format,firstServer:0)
      if fixture == "ordinaryPoint" {
        for side in [0,0,0,1,1] { for _ in 0..<4 { game.scoring.award(side) } }
        for side in [0,1,1] { game.scoring.award(side) }
        game.phase = .live
        game.launch(1,aim:Vec(x:4,y:22),kind:.line)
        game.end(1,reason:"Unreturned ball.",tip:"")
        game.pointResolution = PointResolution(impact:nil,reaction:PointReaction(affirmation:TennisAffirmation.all[0]))
      } else if fixture == "insideWinner" {
        game.playerModels = [.sara,.raul]
        game.phase = .live
        game.players[0].pos = Vec(x:3.9,y:PracticeEngine.net+1.8)
        game.launch(0,aim:Vec(x:7.3,y:3.6),kind:.line,stroke:.overhead)
        game.end(0,reason:"Overhead winner.",tip:"")
      } else if fixture == "savedLongRally" {
        game.phase = .live
        game.launch(0,aim:Vec(x:3,y:4),kind:.line,serve:true)
        for i in 0..<7 {
          let arrival = game.flight?.time(at:0.92) ?? 0
          game.flight?.elapsed = arrival
          game.launch(1-i%2,aim:Vec(x:4,y:i%2 == 0 ? 22 : 2),kind:.cross)
        }
        game.end(1,reason:"Unreturned ball.",tip:"")
      } else if fixture == "netRally" || fixture == "finalNetRally" {
        game.phase = .live
        if fixture == "finalNetRally" {
          for _ in 0..<6 { game.scoring.award(1) }
          game.players[1].pos = Vec(x:4,y:PracticeEngine.net-2)
          game.players[0].pos = Vec(x:0.3,y:PracticeEngine.length-1)
          for side in 0...1 { game.players[side].destination = game.players[side].pos }
          game.launch(1,aim:Vec(x:7.9,y:PracticeEngine.length-1),kind:.line,stroke:.overhead)
        } else {
          game.launch(1,aim:Vec(x:3.9,y:15.8),kind:.lob)
        }
        var exchange = NetExchange(random:{0.3})
        exchange.attacks = 2
        exchange.lobsReturned = exchange.lobQuota
        game.flight?.netExchange = exchange
        if fixture == "netRally", let flight = game.flight, let contact = BallContactWindow.overheadTarget(flight:flight,side:0) {
          game.players[0].pos = contact.point
          game.players[0].destination = contact.point
        }
      } else {
        // The handshake test needs a completed match from two baseline
        // positions. A fresh serve can randomly save this match point.
        for _ in 0..<6 { game.scoring.award(1) }
        game.phase = .live
        game.players[0].pos = Vec(x:0.30,y:PracticeEngine.length)
        game.players[1].pos = Vec(x:4.1,y:0.15)
        for side in 0...1 { game.players[side].destination = game.players[side].pos }
        game.launch(1,aim:Vec(x:7.95,y:PracticeEngine.length-0.55),kind:.line)
      }
      try? slot.save(game,owner:CupAPI.localTestIdentity?.userID ?? DemoProgressArchive.guest)
      return slot
    }
    #endif
    return PracticeMatchSlot()
  }
  #if DEBUG
  @State private var avatarRally = makeAvatarRally()
  @State private var startsAvatarRally = false

  private static func makeAvatarRally() -> SavedPracticeMatch? {
    guard let name = ProcessInfo.processInfo.environment["SWIPETENNIS_TEST_AVATAR_RALLY"],
          let player = AthleteModel(rawValue:name) else { return nil }
    let opponent: AthleteModel = player.isWoman ? (player == .lina ? .tessa : .lina) : (player == .ellis ? .anton : .ellis)
    var game = PracticeEngine(settings:.init(difficulty:.easy,surface:.clay,scoring:.tiebreak,
                                             playerName:player.displayName,opponentName:opponent.displayName))
    game.playerModels = [player,opponent]
    var wardrobe = AvatarWardrobe.tour(player)
    wardrobe.outfit = nil
    wardrobe.shirt = .sleeveless
    wardrobe.color = .tide
    wardrobe.bottoms = .white
    game.avatarAppearance = .init(model:player,wardrobe:wardrobe)
    game.phase = .live
    game.rally = 8
    game.players[1].pos = Vec(x:5.7,y:1.8)
    game.players[1].destination = game.players[1].pos
    game.launch(1,aim:Vec(x:2.3,y:22.7),kind:.cross)
    if let ball = game.flight {
      game.players[0].pos = ball.contact
      game.players[0].destination = ball.contact
    }
    return SavedPracticeMatch(owner:"avatar-rally-ui-test",engine:game)
  }
  #endif

  @ViewBuilder private var courtHome: some View {
    #if DEBUG
    if let avatarRally {
      if startsAvatarRally {
        PracticeGameView(match:avatarRally)
      } else {
        Button("Start avatar rally") { startsAvatarRally = true }
          .accessibilityIdentifier("startAvatarRally")
      }
    } else {
      RootView(lobbyMove:lobbyMove)
    }
    #else
    RootView(lobbyMove:lobbyMove)
    #endif
  }

  var body: some Scene {
    WindowGroup {
      #if DEBUG
      if let id = RaulCapture.runID {
        RaulCapture(id:id).ignoresSafeArea()
      } else {
        gameRoot
      }
      #else
      gameRoot
      #endif
    }
  }

  private var gameRoot: some View {
      Group {
        if isLaunching { Color.black.ignoresSafeArea() }
        else if completedQuickStart { courtHome }
        else { MatchdayWarmup(required: true) { completedQuickStart = true } }
      }
        .accessibilityHidden(isLaunching)
        .overlay {
          if isLaunching { AppLaunchScreen { isLaunching = false } }
        }
        .environmentObject(store).environmentObject(coachAccount).environmentObject(demos)
        .environmentObject(practiceSlot).environmentObject(cups).environmentObject(clubs).environmentObject(career).environmentObject(cloud)
        .task(id:"\(scenePhase == .active)-\(coachAccount.owner)-\(career.progress(for:coachAccount.owner).checkpointID?.uuidString ?? "")") {
          if scenePhase == .active { await cloud.automatic(coachAccount,career) }
        }
        .onChange(of: coachAccount.identity?.userID, initial: true) { _, id in
          cloud.select(coachAccount.owner)
          PilotLog.shared.connect(coachAccount)
          career.didChange = { PilotLog.shared.changed($0,$1,$2) }
          store.activate(userID: id, profile: coachAccount.profile)
          if id != nil {
            Task {
              try? await store.syncSTRMatches(coachAccount)
              await coachAccount.refreshRanking()
            }
          }
          demos.activate(userID: id)
          LocalPlayerMedia.shared.activate(coachAccount.owner)
        }
        .onChange(of: coachAccount.identity?.userID) { old, _ in
          if old != nil { ClubInvitePilot.cancel() }
          lobbyMove = Self.nextLobbyMove()
        }
        .onChange(of: coachAccount.profile) { _, profile in store.activate(userID: coachAccount.identity?.userID, profile: profile) }
        .onChange(of: coachAccount.identity?.userID, initial: true) { _, id in cups.reset(owner: id) }
        .onOpenURL { url in
          if let invite = ClubInviteLink(url: url) {
            ClubInvitePilot.opened()
            cups.pendingInvite = nil
            clubs.pendingInvitation = invite
          } else if let code = QuickCup.inviteCode(from: url.absoluteString) {
            clubs.pendingInvitation = nil
            cups.pendingInvite = code
          }
          else if url.scheme == "swipetennis" && url.host == "cups" {
            clubs.pendingInvitation = nil
            cups.pendingInvite = ""
          }
        }
        .task(id: "\(scenePhase == .active)-\(coachAccount.identity?.userID ?? "")") {
          guard scenePhase == .active, let owner = coachAccount.identity?.userID else { return }
          await PilotLog.shared.flush()
          await alerts.monitor(owner: owner, account: coachAccount, store: store)
        }
        .task { await coachAccount.restore() }.tint(TennisTheme.accent)
  }
}
struct RootView: View {
  let lobbyMove: LobbyMove
  @State private var dismissedStorageError = false
  @EnvironmentObject var store: AppStore
  @EnvironmentObject private var cups: CupStore
  @EnvironmentObject private var clubs: ClubStore
  private enum Invitation: Identifiable {
    case club(ClubInviteLink), cup(String)
    var id: String {
      switch self {
      case .club(let invite): "club/" + invite.token
      case .cup(let code): "cup/" + code
      }
    }
  }

  private var invitation: Binding<Invitation?> {
    Binding(get: {
      if let invite = clubs.pendingInvitation { return .club(invite) }
      return cups.pendingInvite.map(Invitation.cup)
    }, set: { selection in
      if selection == nil {
        clubs.pendingInvitation = nil
        cups.pendingInvite = nil
      }
    })
  }

  var body: some View {
    NavigationStack { HomeView(lobbyMove: lobbyMove) }
    .sheet(item: invitation) { selection in
      NavigationStack {
        switch selection {
        case .club(let invite): ClubInvitationView(link: invite)
        case .cup:
          CupHubView().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { cups.pendingInvite = nil } } }
        }
      }
    }
    .alert(
      "Saved data needs attention",
      isPresented: Binding(
        get: { store.storageError != nil && !dismissedStorageError },
        set: { if !$0 { dismissedStorageError = true } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(store.storageError ?? "")
    }
  }
}
struct SettingsView: View {
  @AppStorage("showPointResults") private var showPointResults = false
  @AppStorage("haptics") var haptics = true
  @AppStorage("voice") var voice = false
  @AppStorage("tilt") var tilt = false
  @AppStorage(CourtVisualAids.yellowKey) private var showHittingZone = true
  @AppStorage(CourtVisualAids.whiteKey) private var showRecovery = true
  @AppStorage(CourtVisualAids.blueKey) private var showServePosition = true
  @AppStorage("matchViewpoint") private var matchViewpoint = MatchViewpoint.baseline.rawValue
  @EnvironmentObject private var account: CoachAccountStore
  var body: some View {
    CourtMenu(.form) {
      Section("Player profile") {
        if let name = account.profile?.displayName {
          LabeledContent("Name", value: name).accessibilityElement(children: .ignore)
            .accessibilityLabel("Player name").accessibilityValue(name).accessibilityIdentifier("settingsPlayerName")
        }
        ProfileNameLink()
        CourtMenuLink("Name pronunciation") { NamePronunciationView() }
          .accessibilityIdentifier("namePronunciation")
        if let playerID = account.identity?.userID {
          ShareLink(item: playerID) { Label("Share player ID for club invitations", systemImage: "square.and.arrow.up") }
        }
      }
      Section("Play & practice") {
        CourtMenuLink { PracticeSetupView() } label: {
          Label("Practice setup", systemImage: "slider.horizontal.3")
        }.accessibilityIdentifier("playPractice")
      }
      Section("Feel the game") {
        Toggle("Haptics", isOn: $haptics).accessibilityIdentifier("racketHaptics")
        CourtAudioControls()
        Toggle("Spoken scores for manual scoring", isOn: $voice)
      }
      Section {
        Toggle("Tilt to move", isOn: $tilt).disabled(!Immersion.shared.motionAvailable)
        Toggle(isOn: $showPointResults) {
          Text("Show point results")
          Text("Turn on for live CP awards and a recap after each point. Match Coachability always appears at the end.")
        }
        Toggle("Yellow hitting zone", isOn: $showHittingZone)
        Toggle("White recovery position", isOn: $showRecovery)
        Toggle("Blue serve position", isOn: $showServePosition)
        Picker("Match camera",selection:$matchViewpoint) {
          ForEach(MatchViewpoint.allCases,id:\.self) { Text($0.rawValue).tag($0.rawValue) }
        }.accessibilityIdentifier("matchViewpoint")
      } header: {
        Text("Controls")
      } footer: {
        Text(
          "Hiding a guide keeps automatic footwork and touch controls active. Tilt is optional. Hold your phone comfortably when a rally starts to calibrate. Touch controls remain available. A connected controller uses its left stick to move and A/B/X/Y for crosscourt, line, angle, and lob."
        )
      }
      Section("Coachability account") {
        CoachAccountView()
      }
      Section("Made for the court") {
        Text(
          "Matches and reports are saved on this device. Sign in with Apple for practice and Coachability records. Completed results queue on this device if you go offline, then sync when you reconnect."
        )
        Text(
          "Reduce Motion and VoiceOver are respected. Hardware feedback is available on supported devices."
        )
      }
    }.navigationTitle("Settings")
  }
}


struct CourtAudioSettings: View {
  var body: some View {
    CourtMenu(.form) { Section("Sound") { CourtAudioControls() } }
      .navigationTitle("Audio").navigationBarTitleDisplayMode(.inline)
  }
}

private struct CourtAudioControls: View {
  @AppStorage("matchScoreVoice") private var matchScoreVoice = true
  @AppStorage("sound") private var sound = true
  @AppStorage("lobbyMusic") private var lobbyMusic = true
  @AppStorage(MatchFlyover.musicKey) private var matchLaunchMusic = true
  @AppStorage("courtVolume") private var volume = 0.3

  var body: some View {
    Toggle("Court sounds", isOn: $sound).accessibilityIdentifier("courtSounds")
    Toggle("Announce match scores", isOn: $matchScoreVoice).accessibilityIdentifier("matchScoreVoice")
    Toggle("Lobby music", isOn: $lobbyMusic).accessibilityIdentifier("lobbyBeat")
    Toggle("Match launch music", isOn: $matchLaunchMusic).accessibilityIdentifier("matchLaunchMusic")
    LabeledContent("Court volume", value: "\(Int((volume * 10).rounded())) / 10")
    Slider(value: $volume, in: 0...1, step: 0.1).accessibilityLabel("Court volume")
  }
}
