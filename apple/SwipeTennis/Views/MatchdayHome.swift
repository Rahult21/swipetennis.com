import SwiftUI

struct HomeView: View {
  let lobbyMove: LobbyMove
  @EnvironmentObject private var store: AppStore
  @ObservedObject private var media = LocalPlayerMedia.shared
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var slot: PracticeMatchSlot
  @EnvironmentObject private var cups: CupStore
  @EnvironmentObject private var clubs: ClubStore
  @Environment(\.scenePhase) private var phase
  @Environment(\.verticalSizeClass) private var heightClass
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("athleteModel") private var selection = AthleteModel.defaultSelection.rawValue
  private var athlete: AthleteModel { AthleteModel.playerSelection(selection) }
  private var landscape: Bool { heightClass == .compact }
  @AppStorage("lobbyMusic") private var music = true
  @AppStorage("sound") private var sound = true
  @AppStorage("courtVolume") private var volume = 0.3
  @State private var visible = false
  @State private var route: SavedPracticeMatch?
  @State private var configuringMatch = false
  @State private var plannedMatch: SavedPracticeMatch?
  @State private var editingProfile = false
  private var owner: String { account.identity?.userID ?? DemoProgressArchive.guest }
  private var saved: SavedPracticeMatch? { slot.match(for: owner, displayName: account.profile?.displayName) }
  private let lime = Color(red: 0.84, green: 0.98, blue: 0.33)
  private let mint = Color(red: 0.61, green: 0.91, blue: 0.77)
  private let felt = Color(red: 0.035, green: 0.11, blue: 0.085)
  private var showPlayer: Bool {
    visible && phase == .active && route == nil && !configuringMatch
      && cups.pendingInvite == nil && clubs.pendingInvitation == nil
  }
  @State private var presentedPlayer: LobbyAppearance?
  private var appearance: LobbyAppearance {
    LobbyAppearance(athlete:athlete,move:lobbyMove,face:media.face?.enabled == true ? media.face?.id : nil)
  }
  private var speaker: AthleteModel? {
    showPlayer && presentedPlayer == appearance && !editingProfile && sound && volume > 0 ? athlete : nil
  }
  private var gain: Float {
    showPlayer && music && sound
      ? Float(min(volume, 0.1)) : 0
  }

  var body: some View {
    GeometryReader { screen in
      Group {
        if textSize.isAccessibilitySize {
          ScrollView {
            portraitCourt(width: min(850, screen.size.width), artworkHeight: max(260, screen.size.height * 0.55))
              .frame(minHeight: screen.size.height)
          }
        } else if landscape {
          VStack(spacing: 0) {
            lobbyHeader
            HStack(alignment: .bottom, spacing: 0) {
              playerCourt
              let controlsWidth = min(420, min(850, screen.size.width) * 0.53)
              matchControls(width: controlsWidth).frame(width: controlsWidth)
            }
          }
        } else {
          portraitCourt(width: min(850, screen.size.width))
        }
      }
      .frame(maxWidth: 850)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .background { courtBackdrop }
    .background(felt.ignoresSafeArea()).foregroundStyle(.white).tint(mint)
    .environment(\.colorScheme, .dark).buttonStyle(.plain)
    .toolbar(.hidden, for: .navigationBar)
    .task(id: account.owner) {
      while !Task.isCancelled {
        if visible || clubs.directory.clubs.isEmpty { try? await clubs.refresh(account) }
        do { try await Task.sleep(for: .seconds(20)) } catch { return }
      }
    }
    .onAppear { visible = true }
    .onDisappear {
      visible = false
      Immersion.shared.stopLobbyVoice()
      Immersion.shared.setLobbyGain(0)
    }
    .task(id: speaker) {
      Immersion.shared.stopLobbyVoice()
      guard let speaker else { return }
      // Let the player settle into view and the interview microphone rise.
      do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
      guard !Task.isCancelled, self.speaker == speaker else { return }
      Immersion.shared.playLobbyVoice(for: speaker)
    }
    .onChange(of: volume) { _, value in Immersion.shared.setLobbyVoiceVolume(Float(value)) }
    .onChange(of: gain, initial: true) { _, gain in Immersion.shared.setLobbyGain(gain) }
    .sheet(isPresented: $editingProfile) {
      NavigationStack {
        PlayerProfileEditor().id(account.owner)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) {
              Button("Cancel") { editingProfile = false }
            }
          }
      }
    }
    .sheet(isPresented: $configuringMatch, onDismiss: {
      if let plannedMatch { route = plannedMatch }
      plannedMatch = nil
    }) {
      MatchdayOpponentPicker(player: athlete) { difficulty, opponent, profile in
        let tunedProfile = profile?.applyingUpsetLosses(store.avatarUpsetLosses(opponent, owner: owner))
        plannedMatch = .quickPlay(owner: owner, name: account.displayName, preferences: store.data.practice,
                                  difficulty: difficulty, player: athlete, opponent: opponent, profile: tunedProfile,
                                  playerRating: account.identity?.stRating)
        configuringMatch = false
      }
    }
    .fullScreenCover(item: $route) { match in
      PracticeGameView(match: match, startImmediately: true)
    }
  }

  private func portraitCourt(width: CGFloat, artworkHeight: CGFloat? = nil) -> some View {
    VStack(spacing: 0) {
      lobbyHeader
      playerCourt.frame(height: artworkHeight)
      matchControls(width: width)
    }
  }

  private var lobbyHeader: some View {
    VStack(alignment: .leading, spacing: 0) {
      header
      if account.profile == nil {
        Button { editingProfile = true } label: {
          Label("Confirm your player profile", systemImage: "person.text.rectangle")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(.black.opacity(0.52), in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("editPlayerProfile")
      }
    }.padding(.horizontal, 16)
  }

  private var courtBackdrop: some View {
    GeometryReader { screen in
      Image("MatchdayClay").resizable().scaledToFill()
        .frame(width: screen.size.width, height: screen.size.height).clipped()
        .overlay {
          LinearGradient(stops: [
            .init(color: felt.opacity(0.96), location: 0),
            .init(color: felt.opacity(0.68), location: 0.09),
            .init(color: .clear, location: 0.26),
            .init(color: .clear, location: 0.65),
            .init(color: felt.opacity(0.28), location: 1),
          ], startPoint: .top, endPoint: .bottom)
        }
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private struct LobbyAppearance: Hashable {
    let athlete: AthleteModel
    let move: LobbyMove
    let face: UUID?
  }

  // Keep bot portrait fixtures available without making them local selections.
  private var lobbyModel: AthleteModel {
    #if targetEnvironment(simulator)
    if let raw = ProcessInfo.processInfo.environment["SWIPETENNIS_TEST_LOBBY_MODEL"],
       let fixture = AthleteModel(rawValue:raw) { return fixture }
    #endif
    return athlete
  }

  private var playerCourt: some View {
    GeometryReader { stage in
      if showPlayer {
        let current = appearance
        // Extend the noninteractive layer only. Controls keep their
        // original layout and hit targets in front of the player.
        let extend = athlete == .raul && current.face == nil && lobbyMove != .racketTaps && !landscape
        let scale: Float = extend ? RaulLobbyMotion.portraitScale : 1
        MatchdayPlayer(model: lobbyModel, move: lobbyMove, reduceMotion: reduceMotion,
                       homeLobby: true, heightScale: scale) {
          presentedPlayer = current
        }
        .frame(width: stage.size.width, height: stage.size.height * CGFloat(scale))
        .id(current)
        .onDisappear { if presentedPlayer == current { presentedPlayer = nil } }
      }
    }
    .allowsHitTesting(false)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(lobbyMove.accessibilityLabel)
    .accessibilityValue(account.profile?.displayName ?? athlete.displayName)
    .accessibilityIdentifier("homeAthlete")
  }

  private func matchControls(width: CGFloat) -> some View {
    let playWidth = max(0, min((width - 32) * 1.3, width - 8))
    return VStack(spacing: 9) {
      NextClubMatch().padding(.horizontal,16)
      shortcuts.padding(.horizontal, 16)
      play.frame(width: playWidth)
        .clipShape(RoundedRectangle(cornerRadius: 15))
    }
    .padding(.bottom, 6)
  }

  private var header: some View {
    HStack(spacing: 3) {
      Image(systemName: "tennisball.fill").foregroundStyle(lime)
        .accessibilityHidden(true)
      Text("SwipeTennis").font(.title3.bold().italic()).lineLimit(1).minimumScaleFactor(0.65)
      Spacer(minLength: 0)
      NavigationLink { CourtAudioSettings() } label: { icon("speaker.wave.2") }
        .accessibilityLabel("Audio").accessibilityIdentifier("lobbyAudio")
      NavigationLink { TourCareerView(trophiesOnly: true) } label: { icon("trophy") }
        .accessibilityLabel("Trophies won").accessibilityIdentifier("lobbyTrophies")
      NavigationLink { PlayerStatsView() } label: { icon("chart.bar.xaxis") }
        .accessibilityLabel("Stats").accessibilityIdentifier("lobbyStats")
      NavigationLink { SettingsView() } label: { icon("person.crop.circle") }
        .accessibilityLabel("Profile").accessibilityIdentifier("lobbyProfile")
    }
  }

  private var shortcuts: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
      let waiting = clubs.directory.fixtures?.filter { $0.accepted == 0 && $0.proposer != account.owner }.count ?? 0
      let pending = waiting + (clubs.directory.reminders?.count ?? 0) + clubs.directory.challenges.count + clubs.directory.invitations.count
        + (clubs.directory.scheduled?.filter { $0.needsReply || $0.ready }.count ?? 0)
      NavigationLink { ClubsView() } label: {
        LobbyShortcut(pending == 0 ? "My Clubs" : "My Clubs (\(pending))",
                      symbol: pending == 0 ? "person.3.fill" : "bell.badge.fill", alignment: .leading)
      }
        .accessibilityIdentifier("yourClubs")
      NavigationLink { LockerRoom() } label: { LobbyShortcut("Avatars", symbol: "person.crop.rectangle") }
        .accessibilityIdentifier("playerOutfits")
      SoloCareerLink()
      NavigationLink { CupHubView() } label: { LobbyShortcut("Play Online", symbol: "trophy.fill", alignment: .leading) }
        .accessibilityIdentifier("quickCup")
      NavigationLink { MatchdayPracticeView() } label: { LobbyShortcut("Practice", symbol: "tennis.racket") }
        .accessibilityIdentifier("lobbyPractice")
      NavigationLink { HistoryView() } label: { LobbyShortcut("Journal", symbol: "book.closed") }
        .accessibilityIdentifier("lobbyJournal")
    }
  }

  private var play: some View {
    HStack(spacing: 5) {
      Button {
        if let saved { route = saved } else { configuringMatch = true }
      } label: {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(saved == nil ? "Play match" : "Resume match").font(.title2.bold().italic())
            Text(saved?.engine.scoreSummary ?? "Seven-point tiebreak").font(.caption.weight(.medium))
          }
          Spacer()
          Image(systemName: "arrow.right").font(.headline)
            .frame(width: 45, height: 34)
            .background(felt, in: Capsule()).foregroundStyle(lime)
        }.padding(.horizontal, 15).padding(.vertical, 8).contentShape(Rectangle())
      }.accessibilityIdentifier(saved == nil ? "matchdayQuickMatch" : "matchdayResume")
      if saved != nil {
        Button { configuringMatch = true } label: {
          Text("New match").font(.subheadline.bold()).padding(.horizontal, 8).frame(minHeight: 44)
        }.accessibilityIdentifier("matchdayQuickMatch")
      }
    }.foregroundStyle(felt).background(lime)
  }

  private func icon(_ name: String) -> some View {
    Image(systemName: name).font(.body.weight(.medium))
      .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
      .foregroundStyle(mint)
  }
}

struct LobbyShortcut<Icon: View>: View {
  @ScaledMetric(relativeTo: .caption) private var captionSize = 12.0
  private let title: String
  private let icon: Icon
  private let alignment: Alignment

  init(_ title: String, alignment: Alignment = .center, @ViewBuilder icon: () -> Icon) {
    self.title = title
    self.icon = icon()
    self.alignment = alignment
  }

  init(_ title: String, symbol: String, alignment: Alignment = .center) where Icon == Image {
    self.init(title, alignment: alignment) { Image(systemName: symbol) }
  }

  var body: some View {
    HStack(spacing: 5) {
      icon
        .foregroundStyle(Color(red: 0.84, green: 0.98, blue: 0.33))
        .accessibilityHidden(true)
      Text(title).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.75).layoutPriority(1)
    }
    .font(.system(size: captionSize * 1.3, weight: .bold))
    .shadow(color: .black.opacity(0.85), radius: 2, y: 1)
    .padding(.horizontal, 3)
    .frame(maxWidth: .infinity, minHeight: 44, alignment: alignment)
    .contentShape(Rectangle())
  }
}

private struct MatchdayPracticeView: View {
  @State private var quickStart = false
  @State private var doubles = false
  var body: some View {
    CourtMenu(.list) {
      Section {
        Button { quickStart = true } label: { Label("Quick Start", systemImage: "tennis.racket") }
          .accessibilityIdentifier("matchdayWarmup")
        Button { doubles = true } label: { Label("Doubles with bots", systemImage: "person.2.fill") }
        CourtGuideCard()
        CoachRulesCard()
        ShotDemoLink()
        CourtMenuLink { PracticeSetupView() } label: {
          Label("Practice setup", systemImage: "slider.horizontal.3")
        }.accessibilityIdentifier("playPractice")
      }
      DailyPressureSection()
    }
    .navigationTitle("Practice")
    .fullScreenCover(isPresented: $doubles) { DoublesPracticeView() }
    .fullScreenCover(isPresented: $quickStart) { MatchdayWarmup { quickStart = false } }
  }
}

private struct MatchdayOpponentPicker: View {
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var account: CoachAccountStore
  @State private var difficulty: Difficulty = .easy
  @State private var specialty: AthleteSpecialty = .allCourt
  @State private var men: Bool
  @State private var selected: AthleteModel?
  @State private var live: [AvatarBotProfile] = []
  let player: AthleteModel
  let start: (Difficulty, AthleteModel, AvatarBotProfile?) -> Void

  init(player: AthleteModel, start: @escaping (Difficulty, AthleteModel, AvatarBotProfile?) -> Void) {
    self.player = player
    self.start = start
    _men = State(initialValue: !player.isWoman)
  }

  private var candidates: [AvatarBotProfile] {
    AvatarBotProfile.profiles(using: live).filter {
      $0.level.difficulty == difficulty && $0.avatar.isWoman == !men && $0.avatar != player
    }
  }

  private var named: AvatarBotProfile? {
    candidates.first { $0.avatar == selected } ?? candidates.first
  }

  var body: some View {
    NavigationStack {
      CourtMenu(.form) {
        Section("Opponent") {
          Picker("Roster", selection: $men) {
            Text("Men").tag(true)
            Text("Women").tag(false)
          }
          Picker("Difficulty", selection: $difficulty) {
            ForEach(Difficulty.allCases, id: \.self) { Text($0.title).tag($0) }
          }.accessibilityIdentifier("matchDifficulty")
          if let named {
            Picker("Avatar", selection: Binding(get: { named.avatar }, set: { selected = $0 })) {
              ForEach(candidates, id: \.avatar) { Text($0.avatar.displayName).tag($0.avatar) }
            }.accessibilityIdentifier("matchAvatar")
            LabeledContent("Strength", value: named.label).accessibilityIdentifier("matchOpponentSTR")
            opponentDetails(named.avatar, profile: named)
          } else if !men {
            Picker("Specialty", selection: $specialty) {
              ForEach(AthleteSpecialty.allCases, id: \.self) { Text($0.title).tag($0) }
            }.accessibilityIdentifier("matchSpecialty")
            let women = AthleteModel.allCases.filter { $0.isWoman && $0.playStyle == specialty }
            if let opponent = women.first(where: { $0 != player }) ?? women.first {
              opponentDetails(opponent, profile: nil)
            }
          }
        }
      }
      .navigationTitle("Play match")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      }
      .task {
        if let profiles: [AvatarBotProfile] = try? await account.request("cups/avatars", authenticated: false) {
          live = profiles
        }
      }
    }
  }

  @ViewBuilder private func opponentDetails(_ opponent: AthleteModel, profile: AvatarBotProfile?) -> some View {
    LabeledContent("Opponent", value: opponent.displayName)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Opponent avatar").accessibilityValue(opponent.displayName)
      .accessibilityIdentifier("matchOpponent")
    LabeledContent("Age", value: String(opponent.age)).accessibilityIdentifier("matchOpponentAge")
    LabeledContent("Specialty", value: opponent.specialty)
    Text(opponent.playStyle.detail).font(.footnote).foregroundStyle(.secondary)
    Button("Start match") { start(difficulty, opponent, profile) }
      .accessibilityIdentifier("startConfiguredMatch")
  }
}
