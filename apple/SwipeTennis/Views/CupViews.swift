import SwiftUI
import SpriteKit
import Charts

struct CupCourt: Identifiable {
  let cup: QuickCup
  let match: CupMatch
  let identity: CoachIdentity
  var watching = false
  var id: String { cup.code + match.id }

  @MainActor static func rankedAvatar(_ level: CupLevel, surface: CourtSurface, cups: CupStore,
                                     account: CoachAccountStore) async -> Self? {
    await cups.rankedAvatar(account, level: level, surface: surface)
    guard cups.error == nil, let cup = cups.selected, cup.rankedAvatar == true,
          let identity = account.identity, let match = cup.nextMatch(for: identity.userID) else { return nil }
    return Self(cup: cup, match: match, identity: identity)
  }
}

struct STRQualificationSection: View {
  let rating: STRating
  let play: (CupLevel) -> Void

  @AppStorage("athleteModel") private var selected = AthleteModel.defaultSelection.rawValue

  var body: some View {
    if rating.tentative {
      let progress = rating.avatarMatches ?? AvatarSTRProgress()
      Section {
        ForEach(CupLevel.allCases) { level in
          let remaining = progress.remaining(for: level)
          let opponents = AvatarBotProfile.suggestedOpponents(for: level,
            excluding: AthleteModel(rawValue: selected) ?? .defaultSelection)
          Button {
            play(level)
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text("Play \(level.title) avatar")
                if remaining > 0 {
                  Text("Practice with " + opponents.map(\.displayName).joined(separator: " or "))
                    .font(.caption).foregroundStyle(.secondary)
                }
              }
              Spacer()
              Text("\(AvatarSTRProgress.requiredPerLevel - remaining)/\(AvatarSTRProgress.requiredPerLevel)")
                .foregroundStyle(.secondary).monospacedDigit()
            }
          }.accessibilityIdentifier("rankedAvatar-\(level.rawValue)")
        }
      } header: { Text("Establish your STR") }
        footer: { Text("Finish two matches at each difficulty. Practice, Quick Cup, The Four Majors, and human matches count. Wins and losses both count.") }
    }
  }
}

struct CupHubView: View {
  @EnvironmentObject private var cups: CupStore
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var store: AppStore
  @State private var title = "Quick Cup"
  private var name: String { account.displayName }
  @State private var invite = ""
  @State private var level: CupLevel = .medium
  @State private var adaptive = true
  @State private var size = 4
  @State private var format: CupFormat = .elimination
  @State private var surface: CourtSurface = .hard
  @State private var court: CupCourt?
  @State private var leaving = false
  @State private var showingCreate = false
  var clubOnly = false

  var body: some View {
    CourtMenu(.list) {
      if let cup = cups.selected {
        cupDetail(cup)
      } else {
        Section {
          VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "trophy.fill").font(.largeTitle).foregroundStyle(TennisTheme.accent)
            Text("Play a tournament").font(.title2.bold())
            Text("Invite your friends. AI opponents fill the open spots when you start. Advance through the draw to take the cup.")
              .foregroundStyle(.secondary)
          }.padding(.vertical, 8)
        }.listRowBackground(Color.clear)
        if account.isSignedIn {
          Section {
            LabeledContent("Court name", value: name)
            ProfileNameLink()
            Label("Player emblem",systemImage:UserDefaults.standard.string(forKey:"tour.emblem." + (account.identity?.userID ?? "guest")) ?? "tennisball.fill").labelStyle(.iconOnly)
            STRankingSummary(rating: account.identity?.stRating ?? STRating())
          } header: { Text("Your player") } footer: { Text("Your court name is visible to the friends in your cup.") }
          Section {
            TextField("Invite code or link", text: $invite).textInputAutocapitalization(.characters)
              .autocorrectionDisabled().accessibilityIdentifier("cupInviteCode")
            Button("Join a friend's cup") {
              Task { await cups.join(account, text: invite, name: name) }
            }.disabled(cups.busy || QuickCup.inviteCode(from: invite) == nil)
              .accessibilityIdentifier("joinCup")
          } header: { Text("Got an invite?") }
          let rating = account.identity?.stRating ?? STRating()
          if rating.tentative {
            STRQualificationSection(rating: rating, play: playRankedAvatar).disabled(cups.busy)
          } else {
            Section {
              Menu("Play ranked avatar") {
                ForEach(CupLevel.allCases) { level in
                  Button(level.title) { playRankedAvatar(level) }
                }
              }.disabled(cups.busy)
            }
          }
          Section("Tour") {
            Button("Find an STR opponent") { Task { await cups.find(account,weekly:false,name:name) } }
            Button("Enter this week’s Open") { Task { await cups.find(account,weekly:true,name:name) } }
            CourtMenuLink("Online Record and trophies") { TourCareerView() }
          }.disabled(cups.busy)
          Section {
            DisclosureGroup(isExpanded: $showingCreate) {
              TextField("Cup name", text: $title).onChange(of: title) { _, value in title = String(value.prefix(24)) }
              Picker("Draw size", selection: $size) { Text("4 players").tag(4); Text("8 players").tag(8) }
              if size == 4 { CupFormatPicker(format: $format) }
              Picker("Surface", selection: $surface) {
                ForEach(CourtSurface.allCases, id: \.self) { Text($0.rawValue).tag($0) }
              }
              Toggle("Match AI difficulty to entrants’ STR", isOn: $adaptive)
              if !adaptive {
                Picker("AI difficulty", selection: $level) {
                  ForEach(CupLevel.allCases) { Text($0.title).tag($0) }
                }
              }
              Button("Create cup") {
                Task { await cups.create(account, title: title, name: name, level: level, surface: surface,
                                         size: size, format: format, adaptive: adaptive) }
              }.disabled(cups.busy).accessibilityIdentifier("createCup")
            } label: { Text("Create a cup").courtMenuLinkLabel() }
          }
          if !cups.cups.isEmpty {
            Section("Your cups") {
              ForEach(cups.cups) { cup in
                Button { cups.selectedCode = cup.code } label: {
                  HStack {
                    Image(systemName: cup.status == "complete" ? "trophy.fill" : "tennisball")
                    VStack(alignment: .leading, spacing: 4) {
                      Text(cup.title).font(.headline)
                      Text("\(cup.division ?? cup.level.title) · \(cup.status.capitalized)").font(.subheadline).foregroundStyle(.secondary)
                    }
                  }.padding(.vertical, 4)
                }
              }
            }
          }
        } else {
          Section {
            CourtMenuLink { CoachAccountScreen() } label: { Label("Sign in with Apple", systemImage: "person.crop.circle") }
          } footer: { Text("Sign in to create or join a cup. Your invite will stay here while you sign in.") }
          if !invite.isEmpty { Section("Your invite") { Text(invite).textSelection(.enabled) } }
        }
        Section {
          Text("First to seven points, win by two. Standard tennis, with no match powers. Cups have their own trophies and do not affect Coachability standings.")
          Text("Ranked human matches carry the most STR weight. Completed AI matches can make a small adjustment. Yellow appears from the incoming ball's path after your human opponent makes contact; swipe toward it to receive. After your shot, tap or swipe to your reset spot. White suggests diagonal coverage.")
          Text("Play together while the cup is open. Join or reconnect within 60 seconds of your opponent entering the court. Tournaments close after 24 hours without activity.")
        }.font(.subheadline).foregroundStyle(.secondary)
      }
      if let error = cups.error {
        Section { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red).accessibilityIdentifier("cupError") }
      }
      if cups.busy { Section { ProgressView("Updating cup…") } }
    }
    .navigationTitle(cups.selected?.title ?? "Quick Cup")
    .listStyle(.insetGrouped)
    .toolbar {
      if cups.selected != nil && !clubOnly {
        ToolbarItem(placement: .topBarTrailing) { Button("All cups") { cups.selectedCode = nil } }
      }
    }
    .onAppear {
      level = CupLevel(store.data.practice.difficulty)
      if !clubOnly && cups.selected?.clubID != nil { cups.selectedCode = nil }
      if let code = cups.pendingInvite { invite = code; cups.selectedCode = nil }
    }
    .onChange(of: cups.pendingInvite) { _, code in if let code { invite = code; cups.selectedCode = nil } }
    .task(id: account.identity?.userID) {
      await account.refreshRanking()
      while !Task.isCancelled {
        if court == nil {
          if clubOnly, let code = cups.selectedCode { _ = await cups.openDraw(account, code: code, select: false) }
          else { await cups.refresh(account) }
        }
        do { try await Task.sleep(for: .seconds(3)) } catch { return }
      }
    }
    .refreshable { await cups.refresh(account) }
    .fullScreenCover(item: $court, onDismiss: { Task { await cups.refresh(account); await account.refreshRanking() } }) { context in
      if context.watching {
        ClubSpectatorView(cup: context.cup, match: context.match, identity: context.identity, onCup: cups.update)
      } else {
        CupMatchView(cup: context.cup, match: context.match, identity: context.identity, onCup: cups.update) {
          await cups.rematch(account, cup: context.cup, match: context.match)
          return cups.error
        }
      }
    }
    .confirmationDialog("Leave this cup?", isPresented: $leaving, titleVisibility: .visible) {
      if let cup = cups.selected {
        Button(cup.isLobby && cup.hostID == account.identity?.userID ? "Cancel cup" : "Leave cup", role: .destructive) {
          Task { await cups.action("leave", cup: cup, account: account) }
        }
      }
    } message: { Text("Leaving an active match gives your opponent the win. If you are hosting a lobby, leaving cancels the cup.") }
  }

  private func playRankedAvatar(_ level: CupLevel) {
    Task { court = await CupCourt.rankedAvatar(level, surface: store.data.practice.surface, cups: cups, account: account) }
  }

  @ViewBuilder private func cupDetail(_ cup: QuickCup) -> some View {
    Section {
      HStack {
        Label(cup.division ?? cup.level.title, systemImage: "figure.tennis")
        Spacer()
        Text("\(cup.surface.capitalized) court").foregroundStyle(.secondary)
      }
      if cup.clubID != nil && cup.capacity >= 4 {
        let humans = cup.participants.filter { !$0.isBot }.count
        let bots = max(0,cup.capacity - humans)
        Text("\(humans) human · \(bots) AI" + (cup.isLobby && bots > 0 ? " if started now" : ""))
          .font(.subheadline)
      }
      if cup.capacity == 4 { Text((cup.format ?? .elimination).title).font(.headline) }
      Text("First to 7 · Win by 2 · No powers").font(.subheadline).foregroundStyle(.secondary)
    }
    if cup.isLobby {
      if cup.clubID == nil { Section("Invite your friends") {
        LabeledContent("Cup code", value: cup.code).font(.headline).textSelection(.enabled)
        ShareLink(item: cup.inviteURL, subject: Text("Join my SwipeTennis cup"),
          message: Text("Join \(cup.title) with code \(cup.code).")) {
          Label("Share invite", systemImage: "square.and.arrow.up")
        }.accessibilityIdentifier("shareCupInvite")
        Text("Friends open the link in SwipeTennis on iPhone or iPad, then tap Ready. You can also share the code.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      } else { Text(cup.capacity == 2 ? "Accept challenges in My Clubs." : "Members can join this draw from the club’s tournament list.") }
      Section("The draw · \(cup.participants.count)/\(cup.capacity) players") {
        ForEach(cup.participants) { player in
          HStack {
            VStack(alignment: .leading, spacing: 3) {
              Label(player.name, systemImage: "person.fill")
              Text((player.stRating ?? STRating()).label).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(player.ready ? "Ready" : "Not ready").font(.subheadline)
              .foregroundStyle(player.ready ? TennisTheme.accent : .secondary)
          }
        }
        ForEach(0..<max(0,cup.capacity - cup.participants.count), id: \.self) { _ in
          Label("Open spot", systemImage: "person.badge.plus")
            .foregroundStyle(.secondary)
        }
      }
      if let me = cup.player(account.identity?.userID) {
        Section {
          Button(me.ready ? "Mark me not ready" : "I'm ready") {
            Task { await cups.action("ready", cup: cup, account: account, ready: !me.ready) }
          }.disabled(cups.busy).accessibilityIdentifier("cupReady")
          if cup.capacity == 2 { Text("Waiting for your opponent until " + Date(timeIntervalSince1970:cup.expiresAt/1000).formatted(date:.omitted,time:.shortened) + ".") } else if cup.hostID == me.id {
            Button("Start cup\(cup.participants.count < cup.capacity ? " with \(cup.capacity - cup.participants.count) AI" : "")") {
              Task { await cups.action("start", cup: cup, account: account) }
            }.disabled(cups.busy || cup.participants.contains { !$0.ready } || (cup.clubID != nil && cup.participants.count < 2))
              .font(.headline).accessibilityIdentifier("startCup")
          } else { Text("The host starts once everyone is ready.").foregroundStyle(.secondary) }
        } footer: { Text("The draw locks when play starts.") }
      } else if cup.clubID != nil && cup.capacity == 2 {
        Button("Accept challenge") {
          Task { await cups.join(account,text:cup.code,name:account.displayName) }
        }.disabled(cups.busy)
      }
    } else {
      if cup.rankedAvatar != true, let champion = cup.player(cup.championID) {
        Section {
          VStack(spacing: 8) {
            CupSilverware(code:cup.code).frame(width:94,height:100)
            Text("CUP " + cup.code).font(.caption.monospaced().bold())
            Text(champion.id == account.identity?.userID ? "You won the cup!" : "\(champion.name) wins the cup!")
              .font(.title2.bold()).multilineTextAlignment(.center)
            Text(champion.isBot ? "AI champion · Try another cup" : "Cup champion").foregroundStyle(.secondary)
          }.frame(maxWidth: .infinity).padding(.vertical, 12)
          if let placement = cup.podium?.compactMap({ cup.player($0) }), placement.count == 4 {
            podium(placement, in: cup)
          }
        }
      } else if ["expired", "cancelled", "abandoned"].contains(cup.status) {
        Section { Label(cup.closureMessage, systemImage: cup.status == "abandoned" ? "cloud.rain" : "clock.badge.xmark") }
      }
      if cup.format == .roundRobin {
        league(cup)
      } else {
        ForEach(["quarter-", "semi-"], id: \.self) { prefix in
          let round = cup.matches.filter { $0.id.hasPrefix(prefix) }
          if !round.isEmpty {
            Section(prefix == "quarter-" ? "Quarterfinals" : "Semifinals") { ForEach(round) { bracketMatch($0, cup: cup) } }
          }
        }
      }
      Section(cup.rankedAvatar == true ? "Match result" : cup.format == nil ? "Final" : "Medal matches") {
        if let final = cup.matches.first(where: { $0.id == "final" }) {
          bracketMatch(final, cup: cup)
          if let bronze = cup.matches.first(where: { $0.id == "bronze" }) { bracketMatch(bronze, cup: cup) }
        } else {
          Text(cup.format == .roundRobin ? "The standings set the medal matches after Round 3." : "The semifinal winners meet in the final.")
            .foregroundStyle(.secondary)
        }
      }
      if let identity = account.identity, let next = cup.nextMatch(for: identity.userID) {
        Section {
          Button { court = CupCourt(cup: cup, match: next, identity: identity) } label: {
            Label(cup.rankedAvatar == true ? "Play avatar" : "Play \(next.title.lowercased())", systemImage: "play.fill").font(.headline)
          }.accessibilityIdentifier("playCupMatch")
        } footer: {
          if cup.rankedAvatar != true { Text("Enter the court together. A missing player has 60 seconds to join or reconnect.") }
        }
      } else if cup.status == "playing" {
        Section {
          Text(cup.format != nil ? "Waiting for the other matches to finish. The draw updates automatically." : cup.matches.contains(where: { $0.complete && $0.playerIDs.contains(account.identity?.userID ?? "") && $0.winnerID != account.identity?.userID })
            ? "Your run ends here. Follow the draw to see who takes the trophy."
            : "Waiting for the other semifinal to finish. The draw updates automatically.")
            .foregroundStyle(.secondary)
        }
      }
    }
    if !cup.isClosed && cup.player(account.identity?.userID) != nil {
      Section { Button("Leave cup", role: .destructive) { leaving = true } }
    }
  }
  private func league(_ cup: QuickCup) -> some View {
    Group {
      if let rows = cup.standings {
        Section {
          ForEach(Array(rows.enumerated()), id: \.element.id) { offset, row in
            if let player = cup.player(row.id) {
              LabeledContent("\(offset + 1). \(player.name)", value: "\(row.wins)–\(row.losses)")
            }
          }
        } header: { Text("Round-robin standings") }
        footer: { Text("Ties use head-to-head for two players, then point differential and points won.") }
      }
      ForEach(1...3, id: \.self) { round in
        let games = cup.matches.filter { $0.id.hasPrefix("round-\(round)-") }
        if !games.isEmpty { Section("Round \(round)") { ForEach(games) { bracketMatch($0, cup: cup) } } }
      }
    }
  }

  private func podium(_ placement: [CupPlayer], in cup: QuickCup) -> some View {
    let defaults: [AthleteModel] = [.woman, .man, .mara, .ilan]
    let models = placement.enumerated().map { i, player in cup.avatar(for: player) ?? defaults[i] }
    return CupPodiumView(names: placement.map(\.name), models: models)
      .accessibilityIdentifier("cupPodium")
  }

  private func bracketMatch(_ match: CupMatch, cup: QuickCup) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(match.title).font(.subheadline).foregroundStyle(.secondary)
      ForEach(Array(match.playerIDs.enumerated()), id: \.element) { index, id in
        HStack {
          if let player = cup.player(id) {
            Image(systemName: player.isBot ? "cpu" : "person.fill").foregroundStyle(TennisTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
              Text(player.name).fontWeight(match.winnerID == id ? .bold : .regular)
              if player.isBot { Text(player.botLabel(defaultLevel: cup.level) + " · " + player.botStyle.rawValue).font(.caption).foregroundStyle(.secondary) }
              else {
                Text(match.ratingChanges?.first(where: { $0.userID == id })?.summary ?? (player.stRating ?? STRating()).label)
                  .font(.caption).foregroundStyle(.secondary)
              }
            }
          }
          Spacer()
          if match.winnerID == id { Image(systemName: "checkmark.circle.fill").foregroundStyle(TennisTheme.accent) }
          Text(match.score.indices.contains(index) ? "\(match.score[index])" : "–").monospacedDigit()
        }
      }
      if cup.allowsRematches, match.reason == "played", match.complete, match.playerIDs.contains(account.identity?.userID ?? ""), match.playerIDs.allSatisfy({ cup.player($0)?.isBot == false }) {
        Button(match.rematchRequestedBy.map { $0 == account.identity?.userID ? "Open rematch" : "Accept rematch" } ?? "Rematch") { Task { await cups.rematch(account,cup:cup,match:match) } }.disabled(cups.busy)
      }
      if let reason = match.reason, reason != "played" {
        Text(reason == "simulated" ? "AI match simulated" : "Won by \(reason)").font(.caption).foregroundStyle(.secondary)
      } else if match.status == "live" {
        if cup.clubID != nil, cup.capacity > 2, let identity = account.identity, !match.playerIDs.contains(identity.userID) {
          Button("Watch Live", systemImage: "play.rectangle") {
            court = CupCourt(cup: cup, match: match, identity: identity, watching: true)
          }.accessibilityIdentifier("watchClubMatch-\(match.id)")
        } else { Text("On court").font(.caption).foregroundStyle(TennisTheme.accent) }
      }
    }.padding(.vertical, 5)
  }
}

struct CupFormatPicker: View {
  @Binding var format: CupFormat

  var body: some View {
    Picker("Tournament format", selection: $format) {
      ForEach(CupFormat.allCases, id: \.self) { Text($0.title).tag($0) }
    }.accessibilityIdentifier("cupFormat")
    Text(format.explanation).font(.footnote).foregroundStyle(.secondary)
  }
}

struct CupMatchView: View {
  @EnvironmentObject private var account: CoachAccountStore
  @State private var clubWins: [Int]?
  @State private var rankedWins: [Int]?
  private let drawWins: [Int]
  private let introCup: QuickCup
  private let introIDs: [String]
  private let opponentID: String?
  @AppStorage("showPointResults") private var showPointResults = true
  @StateObject private var session: CupMatchSession
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var showCourtMenu = false
  @State private var leaving = false
  @State private var review: ReplayReview?
  @State private var shownHighlight: UUID?
  @State private var pendingHighlight: UUID?
  private var hasPresentation: Bool {
    if session.result != nil { return game.phase == .finished }
    return game.phase == .finished || game.flight != nil || session.scene.performance.replay.canPlay
  }
  @State private var finishedBreak: UUID?
  private var offersReplay: Bool { hasPresentation && game.qualifiesForReplay(viewer:session.side) }
  private var showsBreak: Bool {
    game.phase == .point && !offersReplay && (finishedBreak != game.feedback.id || !game.showsPointResult)
  }
  private var highlightFinished: Bool { !offersReplay || shownHighlight == game.feedback.id }
  let title: String
  let requestRematch: (() async -> String?)?
  @State private var rematching = false
  @State private var rematchError: String?
  init(cup: QuickCup, match: CupMatch, identity: CoachIdentity, onCup: @escaping (QuickCup) -> Void,
       onRematch: (() async -> String?)? = nil) {
    let ids = match.playerIDs
    introCup = cup
    introIDs = ids
    opponentID = ids.first { $0 != identity.userID && cup.player($0)?.isBot == false }
    drawWins = cup.matches.reduce(into:[0,0]) { wins, past in
      guard past.complete, past.id != match.id, Set(past.playerIDs) == Set(ids),
            let winner = past.winnerID, let side = ids.firstIndex(of:winner) else { return }
      wins[side] += 1
    }
    title = match.title
    requestRematch = cup.allowsRematches && match.playerIDs.allSatisfy { cup.player($0)?.isBot == false } ? onRematch : nil
    _session = StateObject(wrappedValue: CupMatchSession(cup: cup, match: match, identity: identity, onCup: onCup))
  }
  private var game: PracticeEngine { session.game }
  private var returnToDraw: Bool {
    // Give both players time to read their coaching and choose a rematch.
    session.result != nil && session.result?.reason != "played" && highlightFinished
      && review == nil && !rematching && scenePhase == .active
  }
  var body: some View {
    courtContent.statusBarHidden(true)
    .task(id:opponentID) {
      if let club = introCup.clubID, opponentID != nil, introIDs.count == 2 {
        if let series = try? await account.series(club:club,left:introIDs[0],right:introIDs[1]) {
          clubWins = [series.leftWins,series.rightWins]
        }
        return
      }
      guard let opponentID, let career: TourCareer = try? await account.request("career",authenticated:true) else { return }
      let rival = career.rivals.first { $0.id == opponentID }
      let totals = [rival?.wins ?? 0,rival?.losses ?? 0]
      rankedWins = session.side == 0 ? totals : Array(totals.reversed())
    }
    .task(id: returnToDraw) {
      guard returnToDraw else { return }
      do { try await Task.sleep(for: .seconds(6)) } catch { return }
      if !Task.isCancelled && returnToDraw { dismiss() }
    }
    .onChange(of: showCourtMenu) { _, _ in session.scene.resetClock() }
    .onChange(of: session.result?.id) { _, result in if result != nil { showCourtMenu = false } }
    .accessibilityHidden(review != nil)
    .onChange(of:game.showsPointResult || (game.phase == .finished && session.result != nil), initial:true) { _, visible in
      if visible && offersReplay && shownHighlight != game.feedback.id && review == nil {
        pendingHighlight = game.feedback.id
        review = ReplayReview(clip:session.scene.performance.replay,game:game,side:session.side,automatic:true,stadium:session.scene.stadium)
      }
    }
    .overlay {
      if let active = review {
        PointReplayView(review:active) {
          session.scene.returnFromReplay()
          if let pendingHighlight { shownHighlight = pendingHighlight; self.pendingHighlight = nil }
          review = nil
        }.id(active.id)
      }
    }
    .background(TennisTheme.green).tint(TennisTheme.accent)
    .onAppear { session.scene.reduceMotion = reduceMotion; session.connect(); UIApplication.shared.isIdleTimerDisabled = true }
    .onDisappear { session.close(); UIApplication.shared.isIdleTimerDisabled = false }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        session.resume()
        UIApplication.shared.isIdleTimerDisabled = true
      } else if phase == .background {
        session.suspend()
        UIApplication.shared.isIdleTimerDisabled = false
      }
    }
    .onChange(of: reduceMotion) { _, value in session.scene.reduceMotion = value }
    .confirmationDialog("Leave this match?", isPresented: $leaving, titleVisibility: .visible) {
      Button("Forfeit match", role: .destructive) { session.forfeit() }
      Button("Return to draw") { dismiss() }
    } message: { Text("Forfeiting gives your opponent the win. If you leave the court, you have 60 seconds to reconnect.") }
  }
  private var courtContent: some View {
    ZStack {
      LiveCourt(scene: session.scene, paused: showCourtMenu && !game.settings.local, reviewing:review != nil).ignoresSafeArea()
        .accessibilityLabel("Tournament court. \(game.scoreSummary)")
        .accessibilityAction(named: "Move to contact") { session.input(CupInput(kind: "receive")) }
        .accessibilityAction(named: "Recover") { session.input(CupInput(kind: "recover")) }
        .accessibilityAction(named: "Split step") { session.input(CupInput(kind: "split")) }
        .accessibilityAction(named: "Set blue target") { session.input(CupInput(kind: "serve")) }
        .accessibilityAction(named: "Swing toward blue") {
          var swing = CupInput(kind: "serveSwing", point: Vec(x: 0, y: 82))
          swing.tossID = game.servePreparation?.tossID
          session.input(swing)
        }
        .accessibilityAction(named: "Crosscourt") { session.input(CupInput(kind: "shot", shot: .cross)) }
        .accessibilityAction(named: "Down the line") { session.input(CupInput(kind: "shot", shot: .line)) }
        .accessibilityAction(named: "Lob") { session.input(CupInput(kind: "shot", shot: .lob)) }
        .accessibilityAction(named: "Approach the net") { session.input(CupInput(kind: "approach")) }
      if review == nil {
        if let message = session.spectatorBoard {
          ClubCheerSign(session:session,message:message,top:54)
        }
        if let result = session.result, highlightFinished {
          resultCard {
            Image(systemName: result.winnerID == gamePlayerID ? "trophy.fill" : "tennisball").font(.largeTitle)
            Text(result.winnerID == gamePlayerID ? "You win!" : "Match complete").font(.title2.bold())
            Text("\(result.score[session.side])–\(result.score[1 - session.side])\(result.reason == "disconnect" ? " · Disconnection" : result.reason == "forfeit" ? " · Forfeit" : "")")
            if result.reason == "played", let club = introCup.clubID, let me = gamePlayerID, let opponentID {
              ClubResultRecord(clubID:club,left:me,right:opponentID,matchKey:introCup.code + ":" + session.matchID)
            }
            if let change = result.ratingChanges?.first(where: { $0.userID == gamePlayerID }) {
              Text(change.summary).font(.headline)
            } else if !game.settings.local { Text("AI match · STR unchanged").font(.subheadline) }
            if result.reason == "played", let coach = session.side == 0 ? game.coach : game.guestCoach {
              MatchCoachRecap(stats: coach.matchStats, onLightBackground: true)
            }
            replayButton
            if result.reason == "played", let requestRematch {
              Button("Rematch") {
                rematching = true
                Task {
                  defer { rematching = false }
                  rematchError = await requestRematch()
                  if rematchError == nil { dismiss() }
                }
              }.disabled(rematching).buttonStyle(.bordered)
              if let rematchError { Text(rematchError).font(.caption) }
            }
            Button("Return to draw") { dismiss() }.buttonStyle(.borderedProminent)
          }
        } else if !session.ready {
          courtCard {
            ProgressView().tint(TennisTheme.accent)
            Text(session.connection).font(.headline)
            if let deadline = session.reconnectDeadline {
              Text("Join or reconnect by \(deadline.formatted(date: .omitted, time: .standard)).")
            } else { Text("The rally starts when both players are connected.") }
            if session.error != nil { Button("Return to draw") { dismiss() }.buttonStyle(.bordered) }
          }
        } else if let toss = game.openingToss {
          MatchTossPanel(game:game,toss:toss,intro:session.scene.introduction,wins:clubWins ?? rankedWins ?? drawWins,
                         recordTitle:clubWins != nil ? "CLUB HEAD TO HEAD" : rankedWins == nil ? "CUP HEAD TO HEAD" : "RANKED HEAD TO HEAD",
                         introCup: introCup, introIDs: introIDs, viewer:session.side,announce:session.scene.announceToss,
                         skip: { session.input(CupInput(kind: "skipToss")) }) { face in
            session.input(CupInput(kind: face == .heads ? "callHeads" : "callTails"))
          } choose: { serve in
            session.input(CupInput(kind: serve ? "openServe" : "openReceive"))
          }.frame(maxHeight: .infinity, alignment: .bottom)
        } else if showsBreak {
          BetweenPointScore(game:game, active:!showCourtMenu && scenePhase == .active, scene:session.scene) {
            finishedBreak = game.feedback.id
          }
        } else if game.showsPointResult && game.phase == .point && !showPointResults && highlightFinished {
          PointScoreboard(score:game.scoring,names:[game.name(0), game.name(1)])
            .task(id: !showCourtMenu && scenePhase == .active && !session.waitingForNext) {
              guard !showCourtMenu, scenePhase == .active, !session.waitingForNext else { return }
              guard !Task.isCancelled, session.scene.engine.phase == .point else { return }
              session.next()
            }
        } else if game.phase == .ready || (game.showsPointResult && highlightFinished) {
          courtCard {
            Text(game.phase == .ready ? "Ready for the \(title.lowercased())?" : game.feedback.title).font(.title3.bold())
            if game.phase != .ready { Text(game.feedback.reason).font(.subheadline) }
            if game.phase == .ready, let rating = game.settings.botST {
              Text(game.name(1) + " · STR " + rating.formatted(.number.precision(.fractionLength(1...2))))
                .font(.subheadline)
            }
            Text(game.phase == .ready
              ? (game.isLiveCup ? "A short swipe toward yellow starts the run. A full swipe plays the shot. Tap or swipe toward white to recover."
                                : "Swipe toward yellow to receive. Tap or swipe toward white to recover. Use a fresh swipe from your moving player to choose a shot.")
              : game.scoreSummary)
              .font(.subheadline).foregroundStyle(.secondary)
            if game.phase == .point && game.showsPointResult {
              Toggle("Show point results", isOn:$showPointResults)
              replayButton
            }
            Button(session.waitingForNext ? "Waiting for opponent…" : game.phase == .ready ? "I'm ready to play" : "Next point") { session.next() }
              .buttonStyle(.borderedProminent).disabled(session.waitingForNext || game.phase == .finished)
          }
        }
        if session.ready && session.result == nil && !showCourtMenu,
           game.humanServing && game.scoring.server == session.side {
          ServeControlStatus(game: game)
            .padding(.leading, 9).padding(.top, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        if session.ready && session.result == nil && !showCourtMenu,
           game.phase == .serving && game.scoring.server == session.side, let serve = game.servePreparation, serve.canTune {
          HStack {
            ServeGauge(title: "Speed", level: serve.profile.speed, tint: TennisTheme.lime, editable: true) {
              session.input(CupInput(kind: "serveTune", speed: $0))
            }.frame(maxWidth: 130)
            Spacer(minLength: 40)
            ServeGauge(title: "Spin", level: serve.profile.spin, tint: .mint, editable: true) {
              session.input(CupInput(kind: "serveTune", spin: $0))
            }.frame(maxWidth: 130)
          }.padding(.horizontal, 12).frame(maxHeight: .infinity, alignment: .bottom)
        }
        if !showCourtMenu && session.result == nil {
          VStack(spacing: 0) {
            Button { showCourtMenu = true } label: { CourtControlIcon(symbol: game.settings.local ? "ellipsis" : "pause.fill") }
              .buttonStyle(.plain).accessibilityLabel(game.settings.local ? "Cup match menu" : "Pause cup match")
            if game.phase.isPlaying { MatchCameraMenu(scene: session.scene) }
          }
            .padding(.top, 2).padding(.trailing, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        if showCourtMenu {
          Color.black.opacity(0.32).ignoresSafeArea().onTapGesture { showCourtMenu = false }
          courtCard {
            Text(title).font(.headline)
            Text(game.scoreSummary).font(.title3.bold()).monospacedDigit()
            Text(game.settings.local ? "Live match · " + session.connection : "Match paused").font(.caption)
            Button(game.settings.local ? "Return to court" : "Resume match") { showCourtMenu = false }
              .buttonStyle(.borderedProminent)
            Button("Leave cup match") { leaving = true }
          }.accessibilityAddTraits(.isModal)
        }
        if let error = session.error, session.ready {
          Text(error).font(.caption).padding(8).background(.regularMaterial, in: Capsule())
            .frame(maxHeight: .infinity, alignment: .bottom).allowsHitTesting(false)
        }
      }
      if let notice = session.networkNotice {
        Text(notice).font(.callout.bold()).padding(10).background(.regularMaterial, in: Capsule())
          .padding(.top, 70).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false).zIndex(2)
      }
    }
  }
  @ViewBuilder private var replayButton: some View {
    if !session.waitingForNext && offersReplay {
      Button("Replay point") {
        review = ReplayReview(clip:session.scene.performance.replay,game:game,side:session.side,stadium:session.scene.stadium)
      }.accessibilityIdentifier("replayCupPoint")
    }
  }
  private var gamePlayerID: String? { session.result?.playerIDs[session.side] }
  private func resultCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    ViewThatFits(in: .vertical) {
      courtCard(content: content).fixedSize(horizontal: false, vertical: true)
      ScrollView { courtCard(content: content) }
    }
  }

  private func courtCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(spacing: 16, content: content).multilineTextAlignment(.center)
      .padding(24).frame(maxWidth: 340)
      .background(TennisTheme.cream, in: RoundedRectangle(cornerRadius: 22))
      .foregroundStyle(TennisTheme.ink).padding(20)
  }
}

/// Eight enamel facets encode the cup code in order, so a recurring name
/// keeps a distinct set of colors in the cabinet and on the podium.
private struct CupSilverware: View {
  let code: String
  var body: some View {
    Canvas { context,size in
      let scale = min(size.width/100,size.height/110)
      context.translateBy(x:(size.width-100*scale)/2,y:(size.height-110*scale)/2)
      context.scaleBy(x:scale,y:scale)
      let metal = GraphicsContext.Shading.linearGradient(
        Gradient(colors:[.orange,.yellow,.white,.yellow,.orange,.yellow]),
        startPoint:CGPoint(x:10,y:0),endPoint:CGPoint(x:90,y:0))
      func panel(_ vertices: [CGPoint], _ material: GraphicsContext.Shading) {
        var path = Path()
        path.addLines(vertices)
        path.closeSubpath()
        context.fill(path,with:material)
      }
      let letters = Array(code.uppercased().utf8)
      let slant = CGFloat(letters.reduce(0) { $0 + Int($1) } % 13) - 6
      for side: CGFloat in [-1,1] {
        panel([.init(x:50,y:96),.init(x:50+45*side,y:19+side*slant),
               .init(x:50+32*side,y:61),.init(x:50+8*side,y:96)],metal)
      }
      panel([.init(x:12,y:12),.init(x:88,y:12),.init(x:55,y:81),.init(x:45,y:81)],metal)
      for (i,letter) in letters.enumerated() {
        let x = 16+CGFloat(i)*68/CGFloat(letters.count)
        let end = x+68/CGFloat(letters.count)-0.7
        let hue = (Double(letter)*0.61803398875).truncatingRemainder(dividingBy:1)
        let tint = Color(hue:hue,saturation:0.78,brightness:1)
        let enamel = GraphicsContext.Shading.linearGradient(
          Gradient(colors:[tint,.white,tint,tint.opacity(0.66)]),
          startPoint:CGPoint(x:x,y:2),endPoint:CGPoint(x:50,y:72))
        panel([.init(x:x,y:15),.init(x:end,y:15),.init(x:50+(end-50)*0.18,y:71),
               .init(x:50+(x-50)*0.18,y:71)],enamel)
      }
      context.fill(Path(ellipseIn:CGRect(x:41,y:72,width:18,height:18)),with:metal)
      context.fill(Path(roundedRect:CGRect(x:23,y:92,width:54,height:10),cornerRadius:4),with:metal)
      context.fill(Path(roundedRect:CGRect(x:18,y:102,width:64,height:5),cornerRadius:2),with:.color(.gray))
    }.accessibilityHidden(true)
  }
}

private struct TourCareer: Decodable {
  struct Trophy: Decodable { let code, title, division: String; let size: Int; let wonAt: Double }
  struct Rival: Decodable, Identifiable { let id, name: String; let wins, losses: Int }
  struct Sample: Decodable { let time, rating: Double }
  struct Summary: Decodable { let matches, activeDays, seasonMatches, seasonWins: Int }
  let trophies: [Trophy], rivals: [Rival], trend: [Sample]
  let summary: Summary, season: String
}

struct TourCareerView: View {
  var trophiesOnly = false
  @EnvironmentObject private var solo: SoloCareerStore
  @State private var selectedTrophy: SlamTrophy?
  @EnvironmentObject private var account: CoachAccountStore
  @State private var career: TourCareer?
  @State private var error = ""
  @State private var emblem = "tennisball.fill"
  private var preference: String { "tour.emblem." + (account.identity?.userID ?? "guest") }
  var body: some View {
    CourtMenu(.list) {
      ProTourCabinet(career:solo.progress(for:account.owner))
      if let trophies = solo.progress(for:account.owner).slamTrophies, !trophies.isEmpty {
        Section(GrandSlam.series) {
          ForEach(trophies) { trophy in
            Button { selectedTrophy = trophy } label: {
              HStack(spacing:12) {
                CabinetSilverware(trophy:trophy).frame(width:56,height:66).allowsHitTesting(false).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:4) {
                  Text(trophy.title).font(.headline).foregroundStyle(.primary)
                  Text(AwardDesign.journey(trophy.event).rawValue).font(.subheadline.bold())
                  Text(trophy.editionLabel).font(.caption).fixedSize(horizontal:false,vertical:true)
                  Text(trophy.inscription).font(.caption).foregroundStyle(.secondary)
                  Text("\(trophy.player.displayName) · \(trophy.score) vs \(trophy.finalOpponent.displayName)").font(.caption)
                }
                Spacer(minLength:0)
                Image(systemName:"play.circle.fill").foregroundStyle(TennisTheme.lime).accessibilityHidden(true)
              }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.accessibilityHint("Replay the championship ceremony")
          }
        }
      }
      if !account.isSignedIn {
        ContentUnavailableView("Online cups", systemImage: "trophy",
          description: Text("Sign in and win a Quick Cup to add a trophy."))
        CourtMenuLink("Go to Quick Cup") { CupHubView() }
      } else if let c = career {
        if !trophiesOnly {
          Section(c.season) {
            Label("Season record  \(c.summary.seasonWins)–\(c.summary.seasonMatches - c.summary.seasonWins)", systemImage:emblem)
            Text("\(c.summary.matches) career human matches on \(c.summary.activeDays) match days")
            Picker("Player emblem",selection:$emblem) {
              Label("Tennis ball",systemImage:"tennisball.fill").tag("tennisball.fill")
              if c.summary.matches >= 3 { Label("Established",systemImage:"star.fill").tag("star.fill") }
              if !c.trophies.isEmpty { Label("Cup winner",systemImage:"trophy.fill").tag("trophy.fill") }
            }.onChange(of:emblem) { _, value in UserDefaults.standard.set(value,forKey:preference) }
            Text("Earn the star after three human matches and the trophy emblem with your first cup.").font(.caption)
          }
          Section("Last 30 eligible STR results") {
            if c.trend.count >= 2 {
              Chart(Array(c.trend.enumerated()),id:\.offset) { i, sample in
                LineMark(x:.value("Match",i+1),y:.value("STR",sample.rating))
                  .symbol(.circle)
              }.chartYScale(domain:1...10).frame(height:140).accessibilityLabel("STR over the last \(c.trend.count) ranked matches")
            }
            if c.trend.isEmpty { Text("Complete an eligible match to see your first result.") }
            ForEach(Array(c.trend.suffix(10).reversed().enumerated()),id:\.offset) { _, sample in
              LabeledContent(Date(timeIntervalSince1970:sample.time/1000).formatted(date:.abbreviated,time:.shortened),value:"STR " + sample.rating.formatted())
            }
          }
          Section("Head to head") {
            if c.rivals.isEmpty { Text("Your human opponents appear here after a ranked match.") }
            ForEach(c.rivals) { rival in LabeledContent(rival.name,value:"\(rival.wins) W · \(rival.losses) L") }
          }
        }
        Section("Trophy cabinet") {
          if c.trophies.isEmpty { Text("Win a cup to add your first trophy.") }
          ForEach(c.trophies,id:\.code) { trophy in
            HStack(spacing:12) {
              CupSilverware(code:trophy.code).frame(width:52,height:58)
              VStack(alignment:.leading,spacing:3) {
                Text(trophy.title).font(.headline)
                Text(AwardEdition.season(Date(timeIntervalSince1970:trophy.wonAt/1000)) + " · CUP " + trophy.code).font(.caption.bold()).textSelection(.enabled)
                Text("\(trophy.division) · \(trophy.size) players · " + Date(timeIntervalSince1970:trophy.wonAt/1000).formatted(date:.abbreviated,time:.omitted)).font(.caption)
              }.fixedSize(horizontal:false,vertical:true)
            }
          }
        }
        if !trophiesOnly {
          Section("Clubs") { CourtMenuLink("Clubs") { ClubsView() } }
        }
      } else if error.isEmpty { ProgressView() }
      if !error.isEmpty { Text(error); Button("Refresh") { Task { await reload() } } }
    }.fullScreenCover(item:$selectedTrophy) { SlamCelebration(trophy:$0) }
      .navigationTitle(trophiesOnly ? "Trophies won" : "Online Record").task(id:account.identity?.userID) {
      career = nil; error = ""; emblem = UserDefaults.standard.string(forKey:preference) ?? "tennisball.fill"
      do { try solo.claimGuest(for:account.owner) }
      catch { self.error = error.localizedDescription; return }
      await reload()
    }.refreshable { await reload() }
  }
  private func reload() async {
    guard let owner = account.identity?.userID else { return }
    do {
      let value: TourCareer = try await account.request("career",authenticated:true)
      guard account.identity?.userID == owner else { return }
      career = value; error = ""
    } catch {
      if account.identity?.userID == owner && !Task.isCancelled { self.error = error.localizedDescription }
    }
  }
}
