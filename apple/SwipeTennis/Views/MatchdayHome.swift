import SwiftUI

private enum MatchdayRoute: Identifiable {
  case warmup, court(SavedPracticeMatch)
  var id: String {
    switch self {
    case .warmup: "warmup"
    case .court(let match): match.id.uuidString
    }
  }
}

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
  @State private var music = false
  @AppStorage("sound") private var sound = true
  @AppStorage("courtVolume") private var volume = 0.3
  @State private var visible = false
  @State private var playingDaily = false
  @State private var route: MatchdayRoute?
  @State private var configuringMatch = false
  @State private var plannedMatch: SavedPracticeMatch?
  @State private var editingProfile = false
  private var owner: String { account.identity?.userID ?? DemoProgressArchive.guest }
  private var saved: SavedPracticeMatch? { slot.match(for: owner, displayName: account.profile?.displayName) }
  private let lime = Color(red: 0.84, green: 0.98, blue: 0.33)
  private let mint = Color(red: 0.61, green: 0.91, blue: 0.77)
  private let felt = Color(red: 0.035, green: 0.11, blue: 0.085)
  private var gain: Float {
    visible && phase == .active && route == nil && !configuringMatch && !playingDaily && cups.pendingInvite == nil && clubs.pendingInvitation == nil && music && sound
      ? Float(min(volume, 0.1)) : 0
  }

  var body: some View {
    GeometryReader { screen in
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack(spacing: 4) {
            Image(systemName: "tennisball.fill").foregroundStyle(lime)
            Text("SwipeTennis").font(.title3.bold().italic())
            Spacer()
            Button { music.toggle() } label: {
              icon(music && sound ? "speaker.wave.2" : "speaker.slash")
            }.accessibilityLabel("Lobby beat").accessibilityValue(music && sound ? "On" : "Off")
              .accessibilityIdentifier("lobbyBeat")
            NavigationLink { CoachLeaderboardView() } label: { icon("trophy") }.accessibilityLabel("Coachability leaderboard")
            NavigationLink { CoachAccountScreen() } label: { icon("person.crop.circle") }.accessibilityLabel("Apple account")
          }
          if account.profile == nil && !landscape { confirmProfile }
          if landscape {
            HStack(spacing: 18) {
              playerCourt(compact: true)
              VStack(alignment: .leading, spacing: 9) {
                accessibleTools
                play
              }.frame(width: min(330, screen.size.width * 0.42))
            }.frame(height: max(190, screen.size.height - 74))
          } else {
            VStack(spacing: 0) {
              playerCourt(compact: false)
                .frame(height: max(284, min(540, screen.size.height * 0.58)))
              accessibleTools.padding(.vertical, 6)
              play
            }.clipShape(RoundedRectangle(cornerRadius: 20))
          }
          if account.profile == nil && landscape { confirmProfile }
          heading("Competition")
          HStack(alignment: .top, spacing: 10) {
            SoloCareerLink()
            NavigationLink { CupHubView() } label: {
              MatchdayCompetitionCard(title: "Quick Cup", subtitle: "Play with friends", symbol: "trophy.fill")
            }.accessibilityIdentifier("quickCup")
          }
          VStack(alignment: .leading, spacing: 8) {
            DailyPressureSection { playingDaily = $0 }
          }.panel()
          heading("Learn & improve")
          VStack(alignment: .leading, spacing: 14) {
            ShotDemoLink()
            Divider()
            warmup
            Divider()
            CourtGuideCard()
            Divider()
            CoachRulesCard()
          }.panel()
          heading("Your progress")
          VStack(alignment: .leading, spacing: 14) {
            CoachLeaderboardCard()
            Divider()
            NavigationLink { HistoryView() } label: { Label("Journal", systemImage: "book.closed") }
            Divider()
            NavigationLink { MatchHub() } label: { Label("Score a match", systemImage: "list.number") }
          }.panel()
        }.padding(.horizontal, 16).padding(.bottom, 22)
          .frame(maxWidth: 850).frame(maxWidth: .infinity)
      }.coordinateSpace(name: "lobbyScroll")
    }
    .background(felt.ignoresSafeArea()).foregroundStyle(.white).tint(mint)
    .environment(\.colorScheme, .dark).buttonStyle(.plain)
    .toolbar(.hidden, for: .navigationBar)
    .toolbarBackground(felt, for: .tabBar).toolbarBackground(.visible, for: .tabBar)
    .toolbarColorScheme(.dark, for: .tabBar)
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
      if let plannedMatch { route = .court(plannedMatch) }
      plannedMatch = nil
    }) {
      MatchdayOpponentPicker(player: athlete) { difficulty, opponent in
        plannedMatch = .quickPlay(owner: owner, name: account.displayName, preferences: store.data.practice,
                                  difficulty: difficulty, player: athlete, opponent: opponent)
        configuringMatch = false
      }
    }
    .fullScreenCover(item: $route) { item in
      switch item {
      case .warmup: MatchdayWarmup { route = nil }
      case .court(let match): PracticeGameView(match: match, startImmediately: true)
      }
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
        if visible && phase == .active && courtOnscreen && route == nil && !configuringMatch && !playingDaily && cups.pendingInvite == nil && clubs.pendingInvitation == nil {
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

  @ViewBuilder private var accessibleTools: some View {
    HStack(spacing: 8) {
      NavigationLink { ClubsView() } label: { tool("Your Clubs", "person.3.fill") }
        .accessibilityIdentifier("yourClubs")
      outfits
    }
  }
  private func tool(_ title: String, _ symbol: String) -> some View {
    HStack(spacing: 5) {
      Image(systemName: symbol).foregroundStyle(lime)
      Text(title).lineLimit(1).minimumScaleFactor(0.8)
    }.font(.caption.bold()).padding(.horizontal, 9).frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
      .foregroundStyle(.white).background(felt.opacity(0.92), in: Capsule())
  }
  private var warmup: some View {
    Button { route = .warmup } label: { tool("Quick Start", "tennis.racket") }
      .accessibilityIdentifier("matchdayWarmup")
  }
  private var outfits: some View {
    NavigationLink { LockerRoom() } label: { tool("Avatars", "person.crop.rectangle") }
      .accessibilityLabel("Avatars").accessibilityIdentifier("playerOutfits")
  }
  private var play: some View {
    HStack(spacing: 5) {
      Button {
        if let saved { route = .court(saved) } else { configuringMatch = true }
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

  private func heading(_ text: String) -> some View {
    Text(text).font(.title3.bold()).accessibilityAddTraits(.isHeader)
  }
  private func icon(_ name: String) -> some View {
    Image(systemName: name).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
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

private extension View {
  func panel() -> some View {
    padding(14).frame(maxWidth: .infinity, alignment: .leading)
      .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 14))
  }
}

struct MatchdayCompetitionCard: View {
  let title: String, subtitle: String, symbol: String
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Image(systemName: symbol).foregroundStyle(.mint)
      Text(title).font(.headline)
      Text(subtitle).font(.caption).foregroundStyle(.secondary)
    }.frame(maxHeight: .infinity, alignment: .topLeading).panel()
  }
}
