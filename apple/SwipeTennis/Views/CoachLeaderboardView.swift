import AuthenticationServices
import SwiftUI

struct PlayerStatsView: View {
  private enum Scope: String, CaseIterable {
    case world, city, club
  }
  private enum Metric: String, CaseIterable {
    case rating, cp, wins

    var title: String {
      switch self {
      case .rating: "Top players"
      case .cp: "CP leaders"
      case .wins: "Most wins"
      }
    }

    var explanation: String {
      switch self {
      case .rating: "Finish two matches at each difficulty to establish your STR. A t marks a tentative rating."
      case .cp: "Total Coachability Points across synced practice points. Earn CP by following the coach’s cues."
      case .wins: "Wins against other players in ranked matches."
      }
    }
  }
  private struct Query: Equatable {
    let owner: String
    let scope: Scope
    let metric: Metric
    let club: String
    let location: String
  }
  private struct Board: Decodable {
    struct Entry: Decodable, Identifiable {
      let id, name: String
      let score: Double
      let rank: Int
      let own: Bool
      let tentative: Bool?
      let wins, matches: Int?
    }
    let entries: [Entry]
    let player: Entry?
  }

  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var clubs: ClubStore
  @State private var scope: Scope = .world
  @State private var metric: Metric = .rating
  @State private var clubID = ""
  @State private var result: (Query, Board)?
  @State private var failure: (Query, String)?

  private var location: String {
    guard let profile = account.profile, !profile.city.isEmpty else { return "" }
    return [profile.city, profile.state, profile.country].filter { !$0.isEmpty }.joined(separator: ", ")
  }
  private var query: Query {
    Query(owner: account.owner, scope: scope, metric: metric, club: scope == .club ? clubID : "",
      location: scope == .city ? location : "")
  }

  var body: some View {
    let current = query
    CourtMenu(.list) {
      Section {
        Picker("Standings region", selection: $scope) {
          ForEach(Scope.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
        }.pickerStyle(.segmented).accessibilityIdentifier("statsScope")
        if scope == .city, !location.isEmpty { Label(location, systemImage: "mappin") }
        if scope == .club, !clubs.directory.clubs.isEmpty {
          Picker("Club", selection: $clubID) {
            ForEach(clubs.directory.clubs) { Text($0.name).tag($0.id) }
          }
        }
        Picker("Statistic", selection: $metric) {
          ForEach(Metric.allCases, id: \.self) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented).accessibilityIdentifier("statsMetric")
      } footer: { Text(metric.explanation) }

      if scope != .world, !account.isSignedIn {
        Section {
          Text("Sign in to see your city and club standings.")
          CourtMenuLink("Apple account") { CoachAccountScreen() }
        }
      } else if scope == .city, location.isEmpty {
        Section {
          Text("Add your city to see how you rank nearby.")
          ProfileNameLink()
        }
      } else if failure?.0 == current, let message = failure?.1 {
        Section {
          Text(message).foregroundStyle(.secondary)
          Button("Try again") { Task { await reload(current) } }
        }
      } else if scope == .club, clubID.isEmpty, result?.0 == current {
        Section {
          Text("Join a club to see its standings.")
          CourtMenuLink("Your clubs") { ClubsView() }
        }
      } else if result?.0 == current, let board = result?.1 {
        if let player = board.player, !board.entries.contains(where: \.own) {
          Section("Your standing") { standing(player) }
        }
        Section("Top 10") {
          if board.entries.isEmpty {
            Text("No results yet").foregroundStyle(.secondary)
          }
          ForEach(board.entries) { standing($0) }
        }
      } else {
        Section { ProgressView("Loading standings") }
      }
      if metric == .cp {
        Section {
          CourtMenuLink("CP records by point, game and set") { CoachLeaderboardView() }
        }
      }
    }
    .navigationTitle("Stats").listStyle(.insetGrouped)
    .task(id: current) { await reload(current) }
    .refreshable { await reload(current) }
  }

  private func standing(_ player: Board.Entry) -> some View {
    HStack(spacing: 12) {
      Text("#\(player.rank)").font(.subheadline.bold()).monospacedDigit()
        .foregroundStyle(player.rank == 1 ? Color.orange : Color.secondary)
      VStack(alignment: .leading, spacing: 3) {
        Text(player.own ? "\(player.name) (You)" : player.name).fontWeight(.semibold)
        if let wins = player.wins, let matches = player.matches {
          Text("\(wins) wins · \(matches - wins) losses").font(.caption).foregroundStyle(.secondary)
        }
      }
      Spacer()
      Text(value(player)).font(.body.bold()).monospacedDigit()
    }.accessibilityElement(children: .combine)
  }

  private func value(_ player: Board.Entry) -> String {
    switch metric {
    case .rating:
      "STR \(player.score.formatted(.number.precision(.fractionLength(1...2))))\(player.tentative == true ? "t" : "")"
    case .cp: "\(Int(player.score)) CP"
    case .wins: Int(player.score).formatted()
    }
  }

  private func reload(_ current: Query) async {
    guard current.scope == .world || account.isSignedIn,
          current.scope != .city || !current.location.isEmpty else { return }
    failure = nil
    do {
      if current.scope == .club {
        try await clubs.refresh(account)
        guard current == query, !Task.isCancelled else { return }
        if !clubs.directory.clubs.contains(where: { $0.id == current.club }) {
          if let first = clubs.directory.clubs.first { clubID = first.id }
          else if clubID.isEmpty { result = (current, Board(entries: [], player: nil)) }
          else { clubID = "" }
          return
        }
      }
      var url = URLComponents()
      url.path = "stats"
      url.queryItems = [URLQueryItem(name: "scope", value: current.scope.rawValue),
                        URLQueryItem(name: "metric", value: current.metric.rawValue)]
      if current.scope == .club { url.queryItems?.append(.init(name: "club", value: current.club)) }
      guard let path = url.string else { return }
      let board: Board = try await account.request(path, authenticated: account.isSignedIn)
      guard current == query, !Task.isCancelled else { return }
      result = (current, board)
    } catch {
      guard current == query, !Task.isCancelled else { return }
      failure = (current, error.localizedDescription)
    }
  }
}

struct CoachLeaderboardCard: View {
  @EnvironmentObject var account: CoachAccountStore
  @State private var metric: CoachMetric = .point
  @State private var isExpanded: Bool
  init(expanded: Bool = false) { _isExpanded = State(initialValue: expanded) }
  var body: some View {
    DisclosureGroup(isExpanded: $isExpanded) {
      Picker("Leaderboard category", selection: $metric) {
        ForEach(CoachMetric.allCases) { Text($0.title).tag($0) }
      }.pickerStyle(.segmented)
      CoachStandings(metric: metric)
      CourtMenuLink("View leaderboard and account") { CoachLeaderboardView() }
    } label: {
      Label("Coachability Top 10", systemImage: "trophy").courtMenuLinkLabel()
    }.accessibilityIdentifier("coachLeaderboard")
      .task(id: metric) { await account.loadBoard(metric) }
  }
}

struct CoachStandings: View {
  @EnvironmentObject var account: CoachAccountStore
  let metric: CoachMetric
  var board: CoachLeaderboard { account.boards[metric] ?? .example(metric) }
  var body: some View {
    if board.isDemo {
      Label("Example standings", systemImage: "sparkles")
        .font(.subheadline).foregroundStyle(.secondary)
    }
    if board.entries.isEmpty {
      ContentUnavailableView("No records yet", systemImage: "trophy",
        description: Text("Complete a \(metric.rawValue) to set the first record."))
    }
    ForEach(Array(board.entries.enumerated()), id: \.element.id) { rank, entry in
      HStack(spacing: 12) {
        if rank < 3 {
          Image(systemName: "trophy.fill").frame(width: 26)
            .foregroundStyle([Color.orange, Color.gray, Color.brown][rank])
            .accessibilityLabel(["Gold", "Silver", "Bronze"][rank])
        } else {
          Text("\(rank + 1)").monospacedDigit().frame(width: 26).foregroundStyle(.secondary)
        }
        Text(entry.id == account.identity?.userID ? account.profile?.displayName ?? entry.displayName ?? entry.emailMask : entry.displayName ?? entry.emailMask).font(.body)
        Spacer()
        Text("\(entry.score) CP").font(.body.weight(.semibold)).monospacedDigit()
      }.padding(.vertical, 3).accessibilityElement(children: .combine)
    }
    if let message = account.boardError { Text(message).font(.caption).foregroundStyle(.secondary) }
  }
}

struct CoachLeaderboardView: View {
  @EnvironmentObject var account: CoachAccountStore
  @State private var metric: CoachMetric = .point
  var body: some View {
    CourtMenu(.list) {
      Section {
        Picker("Leaderboard category", selection: $metric) {
          ForEach(CoachMetric.allCases) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented)
      } footer: { Text("Personal bests against any opponent difficulty. +2 for a followed rule, −1 for a missed opportunity.") }
      Section("Top 10 · \(metric.title)") { CoachStandings(metric: metric) }
      Section { CoachRulesCard() }
      Section { CourtMenuLink { CoachAccountScreen() } label: { Label("Apple account", systemImage: "person.crop.circle") } }
    }.listStyle(.insetGrouped).navigationTitle("Coachability")
      .task(id: metric) { await account.loadBoard(metric) }
      .refreshable { await account.loadBoard(metric) }
  }
}

struct CoachRulesCard: View {
  @State private var isExpanded = false
  var body: some View {
    DisclosureGroup(isExpanded: $isExpanded) {
      Text("+2 when you follow a rule. −1 for a missed opportunity. Several rules can score in one tennis point.")
        .font(.subheadline).foregroundStyle(.secondary)
      ForEach(CoachRule.allCases) { rule in
        VStack(alignment: .leading, spacing: 6) {
          Label(rule.title, systemImage: "\(rule.rawValue).circle").font(.headline)
          Text(rule.instruction).font(.subheadline).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 4).accessibilityElement(children: .combine)
      }
      Text("Rules 1–6 can score again on new opportunities. Recovery and split is scored once per point. Local two-player results stay off the public leaderboard.")
        .font(.caption).foregroundStyle(.secondary)
    } label: {
      Label("How to earn Coachability Points", systemImage: "checkmark.seal")
        .fixedSize(horizontal: false, vertical: true).courtMenuLinkLabel()
    }.accessibilityIdentifier("coachRules")
  }
}

struct CoachAccountScreen: View {
  var body: some View {
    CourtMenu(.form) { Section { CoachAccountView() } }
      .navigationTitle("Apple account").navigationBarTitleDisplayMode(.inline)
  }
}

/// Native form rows, shared by Settings and the account sheet.
struct CoachAccountView: View {
  @EnvironmentObject private var career: SoloCareerStore
  @EnvironmentObject private var cloud: CareerCloud
  @EnvironmentObject var account: CoachAccountStore
  @Environment(\.colorScheme) private var colorScheme
  @State private var confirmDelete = false
  var body: some View {
    Group {
      if let identity = account.identity {
        Label(account.displayName, systemImage: "person.crop.circle.badge.checkmark").font(.headline)
        STRankingSummary(rating: identity.stRating ?? STRating())
        Text(account.pendingCount == 0 ? "Your completed points are ready to sync with your personal bests."
          : "\(account.pendingCount) completed points waiting to sync.").font(.subheadline).foregroundStyle(.secondary)
        ProfileNameLink()
        Button("Sync results", systemImage: "arrow.triangle.2.circlepath") { Task { await account.sync() } }
        Button("Sign out") { Task { await account.signOut() } }
        Button("Delete account and results", role: .destructive) { confirmDelete = true }
      } else {
        Label("Save your progress", systemImage: "person.crop.circle").font(.headline)
        Text("Sign in with Apple to play and save your Coachability records. Hide My Email works too.")
          .font(.subheadline).foregroundStyle(.secondary)
        SignInWithAppleButton(.signIn, onRequest: account.configure) { result in
          Task { await account.complete(result) }
        }.signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black).frame(height: 48)
          .disabled(account.challenge == nil || account.busy)
        if account.challenge == nil && !account.busy {
          Button("Prepare sign-in") { Task { await account.prepareSignIn() } }
        }
      }
      if account.busy { ProgressView("Updating account") }
      if let message = account.error { Text(message).font(.subheadline).foregroundStyle(.red) }
    }.task { if !account.isSignedIn { await account.prepareSignIn() } }
      .alert("Delete your account and all Coachability results?", isPresented: $confirmDelete) {
        Button("Delete", role: .destructive) { Task { await account.deleteAccount(career:career,cloud:cloud) } }
        Button("Cancel", role: .cancel) {}
      } message: { Text("This removes your cloud records and signs you out. This cannot be undone.") }
  }
}

struct STRankingSummary: View {
  let rating: STRating
  @State private var showingInformation = false

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 4) {
        Text(rating.label).font(.title2.bold()).accessibilityIdentifier("stRating")
        Button { showingInformation = true } label: {
          Image(systemName: "info.circle").frame(width: 44, height: 44)
        }
        .buttonStyle(CourtMenuButtonStyle())
        .accessibilityLabel("About Swipe Tennis Ranking")
        .accessibilityIdentifier("strInformation")
      }
      Text("\(rating.wins) wins · \(rating.humanMatches - rating.wins) losses against online human players")
        .font(.subheadline)
      if rating.tentative {
        let progress = rating.avatarMatches ?? AvatarSTRProgress()
        Text(progress.remaining == 1 ? "1 match to establish STR" : "\(progress.remaining) matches to establish STR")
          .font(.subheadline.weight(.semibold))
          .accessibilityIdentifier("strMatchesRemaining")
      } else {
        Text("Established Swipe Tennis Ranking")
          .font(.caption).foregroundStyle(.secondary)
      }
      if rating.beatHardBot == true {
        Label("Beat a Hard bot", systemImage: "checkmark.seal").font(.caption)
      }
    }.padding(.vertical, 4)
      .sheet(isPresented: $showingInformation) { STRankingHelp() }
  }
}

struct STRankingHelp: View {
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      CourtMenu(.list) {
        Section("Establishing your STR") {
          Text("Swipe Tennis Ranking runs from 1 to 10. Everyone starts at 4t. The t means tentative.")
          Text("Finish two Easy, two Medium, and two Hard matches. Matches played in Practice, Quick Cup, and The Four Majors count, as do matches played against people. Wins and losses both count.")
        }
        Section("How results affect STR") {
          Text("STR uses your latest 30 eligible matches, or all eligible matches if you have fewer. Recent results carry more weight. Your qualification progress and career totals stay with you.")
          Text("STR compares your share of points with the expected share against that opponent. A close loss to a stronger player can help. An older result leaving the window can also move your rating.")
          Text("In rated four- and eight-player Cups, stronger opponents and later knockout rounds carry extra weight. Winning a trophy adds no STR bonus. Offline Pro Tour results count only in your tour career.")
          Text("Online human results carry the most weight. Practice has a limited effect, with Hard worth more than Medium or Easy. Repeated practice at the same level counts less.")
          Text("Longer ranked human tiebreaks carry more weight. New results can move your rating faster after a break. Time away by itself leaves your rating steady.")
        }
      }
      .navigationTitle("Swipe Tennis Ranking")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
  }
}

struct ProfileNameLink: View {
  @EnvironmentObject private var account: CoachAccountStore
  var body: some View {
    CourtMenuLink {
      PlayerProfileEditor().id(account.owner)
    } label: {
      Label(account.profile == nil ? "Confirm your player profile" : "Edit player profile", systemImage: "person.text.rectangle")
    }.accessibilityIdentifier("editPlayerProfile")
  }
}

struct PlayerProfileEditor: View {
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.dismiss) private var dismiss
  @State private var draft = PlayerProfile()
  @State private var saving = false
  @State private var error: String?

  var body: some View {
    CourtMenu(.form) {
      Section {
        TextField("First name", text: $draft.firstName).textContentType(.givenName).accessibilityIdentifier("profileFirstName")
        TextField("Last name", text: $draft.lastName).textContentType(.familyName).accessibilityIdentifier("profileLastName")
        TextField("City", text: $draft.city).textContentType(.addressCity)
        TextField("State or region", text: $draft.state).textContentType(.addressState)
        TextField("Country", text: $draft.country).textContentType(.countryName)
      } footer: {
        Text("Only your first name is required.")
        Text(account.isSignedIn ? "This name appears on scoreboards, leaderboards, and cup draws. Changing it keeps your stats with your account." : "This name appears on your scoreboards on this device. Sign in with Apple for account records.")
      }
      if let error { Text(error).foregroundStyle(.red) }
    }
    .navigationTitle("Player profile")
    .navigationBarTitleDisplayMode(.inline)
    .scrollDismissesKeyboard(.interactively)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") {
          saving = true
          Task {
            defer { saving = false }
            do { try await account.confirmName(draft); dismiss() }
            catch { self.error = error.localizedDescription }
          }
        }.disabled(draft.normalized == nil || saving).accessibilityIdentifier("savePlayerProfile")
      }
    }
      .onAppear { draft = account.profile ?? account.suggestedName }
      .onChange(of: account.owner) { _, _ in dismiss() }
  }
}
