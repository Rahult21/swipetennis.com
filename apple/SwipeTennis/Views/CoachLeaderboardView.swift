import AuthenticationServices
import SwiftUI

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
        Button("Delete", role: .destructive) { Task { await account.deleteAccount() } }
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
      Text("\(rating.wins) wins · \(rating.humanMatches - rating.wins) losses against human players")
        .font(.subheadline)
      if rating.tentative, let opponents = rating.verifiedOpponents {
        Text("Tentative · \(min(rating.humanMatches, STRating.tentativeMatchCount))/\(STRating.tentativeMatchCount) ranked matches · \(min(opponents, STRating.minimumOpponents))/\(STRating.minimumOpponents) experienced opponents")
          .font(.caption).foregroundStyle(.secondary)
      } else {
        Text(rating.tentative ? "Tentative Swipe Tennis Ranking" : "Established Swipe Tennis Ranking")
          .font(.caption).foregroundStyle(.secondary)
      }
      if rating.beatHardBot == true {
        Label("Beat a Hard bot", systemImage: "checkmark.seal").font(.caption)
      }
    }.padding(.vertical, 4)
      .sheet(isPresented: $showingInformation) {
        NavigationStack {
          CourtMenu(.list) {
            Section("How STR is calculated") {
              Text("Swipe Tennis Ranking runs from 1 to 10. Everyone starts at 4t.")
              Text("After a ranked match, STR compares your share of the points won with the share expected from the difference between your two ratings. Beating that expectation raises your rating. Falling short lowers it.")
              Text("Ranked human results count most. Longer tiebreaks carry more weight, and new results can move your rating faster after time away. Time away by itself leaves your rating steady.")
            }
            Section("Practice matches") {
              Text("Completed online bot matches can move STR a little. Easy counts least and Hard counts most. Repeated matches at the same difficulty count less.")
            }
            Section("What t means") {
              Text("Your STR is tentative until you finish five ranked human matches and face three different opponents who have each played at least three ranked human matches.")
            }
          }
          .navigationTitle("Swipe Tennis Ranking")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingInformation = false } } }
        }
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
