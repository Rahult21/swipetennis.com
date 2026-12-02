import SwiftUI

struct HomeView: View {
  let lobbyMove: LobbyMove
  @EnvironmentObject private var store: AppStore
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var slot: PracticeMatchSlot
  @EnvironmentObject private var cups: CupStore
  @EnvironmentObject private var clubs: ClubStore
  @Environment(\.scenePhase) private var phase
  @Environment(\.verticalSizeClass) private var heightClass
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("athleteModel") private var selection = AthleteModel.woman.rawValue
  @State private var courtOnscreen = true
  private var athlete: AthleteModel { AthleteModel(rawValue: selection) ?? .woman }
  private var landscape: Bool { heightClass == .compact && !textSize.isAccessibilitySize }
  @AppStorage("lobbyMusic") private var music = false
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
  private var gain: Float {
    visible && phase == .active && route == nil && !configuringMatch && cups.pendingInvite == nil && clubs.pendingInvitation == nil && music && sound
      ? Float(min(volume, 0.1)) : 0
  }

  var body: some View {
    VStack(spacing: 0) {
      header.padding(.horizontal, 16).frame(maxWidth: 850).frame(maxWidth: .infinity)
        .background(felt)
      GeometryReader { screen in
        ScrollView {
          VStack(spacing: 12) {
            if landscape {
              HStack(spacing: 18) {
                playerCourt(compact: true)
                VStack(spacing: 10) { play; shortcuts }
                  .frame(width: min(360, screen.size.width * 0.46))
              }.frame(height: max(192, screen.size.height-20))
            } else {
              VStack(spacing: 0) {
                playerCourt(compact: false)
                  .frame(height: max(242, min(540, screen.size.height * 0.61)))
                play
              }.clipShape(RoundedRectangle(cornerRadius: 20))
              shortcuts
            }
            if account.profile == nil { confirmProfile }
          }
          .padding(.horizontal, 16).padding(.bottom, 16)
          .frame(maxWidth: 850).frame(maxWidth: .infinity)
        }.coordinateSpace(name: "lobbyScroll")
      }
    }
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
    .onDisappear { visible = false; Immersion.shared.setLobbyGain(0) }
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
      MatchdayOpponentPicker(player: athlete) { difficulty, opponent in
        plannedMatch = .quickPlay(owner: owner, name: account.displayName, preferences: store.data.practice,
                                  difficulty: difficulty, player: athlete, opponent: opponent)
        configuringMatch = false
      }
    }
    .fullScreenCover(item: $route) { match in
      PracticeGameView(match: match, startImmediately: true)
    }
  }

  private var confirmProfile: some View {
    Button { editingProfile = true } label: {
      tool("Confirm your player profile", "person.text.rectangle")
    }.accessibilityIdentifier("editPlayerProfile").zIndex(1)
  }

  private struct LobbyAppearance: Hashable {
    let athlete: AthleteModel
    let move: LobbyMove
  }

  private func playerCourt(compact: Bool) -> some View {
    GeometryReader { geo in
      ZStack {
        Image("MatchdayClay").resizable().scaledToFill()
          .frame(width: geo.size.width, height: geo.size.height).clipped()
        if visible && phase == .active && courtOnscreen && route == nil && !configuringMatch && cups.pendingInvite == nil && clubs.pendingInvitation == nil {
          MatchdayPlayer(model: athlete, move: lobbyMove, reduceMotion: reduceMotion, interviewVolume: gain > 0 ? Float(volume) : 0)
            .id(LobbyAppearance(athlete: athlete, move: lobbyMove))
            .allowsHitTesting(false)
        }
      }.frame(width: geo.size.width, height: geo.size.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lobbyMove.accessibilityLabel)
        .accessibilityValue(account.profile?.displayName ?? athlete.displayName)
        .accessibilityIdentifier("homeAthlete")
        .onChange(of: geo.frame(in: .named("lobbyScroll")).maxY > 0, initial: true) { _, value in courtOnscreen = value }
    }.clipShape(RoundedRectangle(cornerRadius: compact ? 16 : 0))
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
      NavigationLink { MatchHub() } label: { icon("list.number") }
        .accessibilityLabel("Score").accessibilityIdentifier("lobbyScore")
      NavigationLink { SettingsView() } label: { icon("person.crop.circle") }
        .accessibilityLabel("Profile").accessibilityIdentifier("lobbyProfile")
    }
  }

  private var shortcuts: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 7) {
      NavigationLink { ClubsView() } label: { LobbyShortcut("Your Clubs", symbol: "person.3.fill") }
        .accessibilityIdentifier("yourClubs")
      NavigationLink { LockerRoom() } label: { LobbyShortcut("Avatars", symbol: "person.crop.rectangle") }
        .accessibilityIdentifier("playerOutfits")
      SoloCareerLink()
      NavigationLink { CupHubView() } label: { LobbyShortcut("Quick Cup", symbol: "trophy.fill") }
        .accessibilityIdentifier("quickCup")
      NavigationLink { MatchdayPracticeView() } label: { LobbyShortcut("Practice", symbol: "tennis.racket") }
        .accessibilityIdentifier("lobbyPractice")
      NavigationLink { HistoryView() } label: { LobbyShortcut("Journal", symbol: "book.closed") }
        .accessibilityIdentifier("lobbyJournal")
    }
  }

  private func tool(_ title: String, _ symbol: String) -> some View {
    Label(title, systemImage: symbol).font(.caption.bold())
      .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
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
          Image(systemName: "arrow.right").font(.headline).padding(9).background(felt, in: Circle()).foregroundStyle(lime)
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

struct LobbyShortcut: View {
  let title: String
  let symbol: String
  init(_ title: String, symbol: String) {
    self.title = title
    self.symbol = symbol
  }
  var body: some View {
    VStack(spacing: 3) {
      Image(systemName: symbol).font(.body.weight(.medium))
        .foregroundStyle(Color(red: 0.84, green: 0.98, blue: 0.33))
        .accessibilityHidden(true)
      Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
    }
    .padding(.horizontal, 3).padding(.vertical, 6)
    .frame(maxWidth: .infinity, minHeight: 51)
    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    .contentShape(Rectangle())
  }
}

private struct MatchdayPracticeView: View {
  @State private var quickStart = false
  var body: some View {
    List {
      Section {
        Button { quickStart = true } label: { Label("Quick Start", systemImage: "tennis.racket") }
          .accessibilityIdentifier("matchdayWarmup")
        CourtGuideCard()
        CoachRulesCard()
        ShotDemoLink()
        NavigationLink { PracticeSetupView() } label: {
          Label("Practice setup", systemImage: "slider.horizontal.3")
        }.accessibilityIdentifier("playPractice")
      }
      DailyPressureSection()
    }
    .navigationTitle("Practice")
    .fullScreenCover(isPresented: $quickStart) { MatchdayWarmup { quickStart = false } }
  }
}

private struct MatchdayOpponentPicker: View {
  @Environment(\.dismiss) private var dismiss
  @State private var difficulty: Difficulty = .easy
  @State private var specialty: AthleteSpecialty = .allCourt
  let player: AthleteModel
  let start: (Difficulty, AthleteModel) -> Void

  var body: some View {
    NavigationStack {
      Form {
        Section("Opponent") {
          Picker("Difficulty", selection: $difficulty) {
            ForEach(Difficulty.allCases, id: \.self) { Text($0.title).tag($0) }
          }.accessibilityIdentifier("matchDifficulty")
          Picker("Specialty", selection: $specialty) {
            ForEach(AthleteSpecialty.allCases, id: \.self) { Text($0.title).tag($0) }
          }.accessibilityIdentifier("matchSpecialty")
          if let opponent = specialty.singlesOpponent(for: player) {
            LabeledContent("Avatar", value: opponent.displayName)
              .accessibilityElement(children: .ignore)
              .accessibilityLabel("Opponent avatar").accessibilityValue(opponent.displayName)
              .accessibilityIdentifier("matchOpponent")
            Text(specialty.detail).font(.footnote).foregroundStyle(.secondary)
            Button("Start match") { start(difficulty, opponent) }
              .accessibilityIdentifier("startConfiguredMatch")
          }
        }
      }
      .navigationTitle("Play match")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
      }
    }
  }
}
