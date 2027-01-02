import SwiftUI
import MessageUI

private func clubQuery(_ text: String) -> String {
  var query = URLComponents()
  query.queryItems = [URLQueryItem(name: "q", value: text)]
  return (query.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
}

private struct ClubAcknowledgement: Decodable { let ok: Bool }
private struct NewClub: Decodable { let id: String }

struct ClubsView: View {
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var clubs: ClubStore
  @State private var query = ""
  @State private var found: [ClubSummary] = []
  @State private var error: String?
  @State private var busy = false
  @State private var pasted = ""
  @State private var creating = false
  @State private var draw: String?

  var body: some View {
    CourtMenu(.list) {
      Section("Have an invitation?") {
        TextField("Paste the club link",text:$pasted).textInputAutocapitalization(.never).autocorrectionDisabled()
        if let url = URL(string:pasted.trimmingCharacters(in:.whitespacesAndNewlines)), let link = ClubInviteLink(url:url) {
          Button("Review invitation") {
            ClubInvitePilot.opened()
            pasted = ""
            clubs.pendingInvitation = link
          }
        }
      }
      if account.isSignedIn {
        ForEach(clubs.directory.fixtures ?? []) { item in
          if let club = clubs.directory.clubs.first(where:{ $0.id == item.clubID }) {
            CourtMenuLink { ClubView(id:club.id,name:club.name) } label: {
              let state = item.accepted == 1 ? "Confirmed" : item.proposer == account.owner ? "Proposed" : "Review time"
              VStack(alignment:.leading) {
                Label(club.name + " · " + state,systemImage:"calendar")
                Text(Date(timeIntervalSince1970:item.starts/1000),style:.relative).font(.caption)
                Text("Open Club Nights to review the fixture.").font(.caption)
              }
            }
          }
        }
        ForEach(clubs.directory.reminders ?? []) { reminder in
          if let club = clubs.directory.clubs.first(where:{ $0.id == reminder.clubID }) {
            CourtMenuLink { ClubView(id:club.id,name:club.name) } label: {
              Label(club.name + " · Club Night at " + Date(timeIntervalSince1970:reminder.starts/1000)
                .formatted(date:.omitted,time:.shortened),systemImage:"bell.fill")
            }
          }
        }
        if !clubs.directory.challenges.isEmpty {
          Section("Match invitations") {
            ForEach(clubs.directory.challenges) { challenge in
              Button { draw = challenge.code } label: { Label(challenge.challenger + " · " + challenge.clubName + " · " + challenge.title, systemImage: "tennis.racket") }
            }
          }
        }
        if let plans = clubs.directory.scheduled, !plans.isEmpty {
          Section("Play later · Local time") {
            ForEach(plans) { plan in PlanRow(plan:plan,draw:$draw) }
          }
        }
        if !clubs.directory.clubs.contains(where: { $0.adminID == account.identity?.userID }) {
          Button("Create a club",systemImage:"person.2.badge.plus") { creating = true }.accessibilityIdentifier("createClub")
        }
        if !clubs.directory.clubs.isEmpty {
          Section("Your Clubs") {
            ForEach(clubs.directory.clubs) { club in
              CourtMenuLink { ClubView(id: club.id, name: club.name) } label: {
                ClubNameRow(club: club)
              }
            }
          }
        }
        if !clubs.directory.invitations.isEmpty {
          Section("Invitations") {
            ForEach(clubs.directory.invitations) { club in
              ClubNameRow(club: club)
              HStack {
                Button("Accept") { invitation(club, accept: true) }
                Spacer()
                Button("Decline", role: .destructive) { invitation(club, accept: false) }
              }.buttonStyle(CourtMenuButtonStyle())
            }
          }
        }
        if let managed = clubs.directory.clubs.first(where: { $0.adminID == account.identity?.userID }) {
          Text("You manage " + managed.name + ". To create another club, transfer the admin role to an eligible member first.")
            .font(.caption).foregroundStyle(.secondary)
        }
        Section("Find public clubs") {
          TextField("Club name, city, state or country", text: $query)
            .submitLabel(.search).onSubmit(search).accessibilityIdentifier("clubSearch")
          Button("Search", systemImage: "magnifyingglass", action: search)
            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          ForEach(found) { club in
            if clubs.directory.clubs.contains(where: { $0.id == club.id }) {
              CourtMenuLink { ClubView(id: club.id, name: club.name) } label: { ClubNameRow(club: club) }
            } else {
              ClubNameRow(club: club)
              let pending = clubs.directory.requests.contains(club.id)
              Button(pending ? "Request pending" : "Request to join") {
                update("clubs/\(club.id)/request", [:])
              }.disabled(pending)
            }
          }
        }
      } else {
        Section {
          Text("Sign in with Apple to create or join clubs.")
          CourtMenuLink("Apple account") { CoachAccountScreen() }
        }
      }
      if let error { Text(error).foregroundStyle(.red) }
    }
    .disabled(busy)
    .navigationTitle("Clubs")
    .navigationDestination(isPresented:$creating) { CreateClubView() }
    .task(id: account.owner) {
      found = []
      while !Task.isCancelled {
        if !busy { await refresh() }
        do { try await Task.sleep(for: .seconds(20)) } catch { return }
      }
    }
    .refreshable { await refresh() }
    .sheet(isPresented: Binding(get: { draw != nil }, set: { if !$0 { draw = nil } }), onDismiss: {
      Task { await refresh() }
    }) {
      if let draw { ClubCupSheet(code: draw) }
    }
  }

  private func refresh() async {
    do { try await clubs.refresh(account); error = nil }
    catch { if !Task.isCancelled { self.error = error.localizedDescription } }
  }

  private func search() {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty, !busy else { return }
    let owner = account.owner
    busy = true
    Task {
      defer { busy = false }
      do {
        let results: [ClubSummary] = try await account.request("clubs/search?" + clubQuery(term), authenticated: true)
        guard account.owner == owner else { return }
        error = results.isEmpty ? "No public clubs match that search." : nil
        found = results
      } catch { self.error = error.localizedDescription }
    }
  }

  private func invitation(_ club: ClubSummary, accept: Bool) {
    update("clubs/\(club.id)/invitation", ["accept": accept])
  }

  private func update(_ path: String, _ fields: [String: Any]) {
    busy = true
    Task {
      defer { busy = false }
      do {
        let _: ClubAcknowledgement = try await account.clubWrite(path, fields)
        await refresh()
      } catch { self.error = error.localizedDescription }
    }
  }
}

private struct ClubNameRow: View {
  let club: ClubSummary
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Label(club.name, systemImage: club.visibility == "private" ? "lock.fill" : "person.3")
        .font(.headline)
      if !club.location.isEmpty { Text(club.location).font(.subheadline).foregroundStyle(.secondary) }
      if let activity = club.activity {
        Text("\(activity) completed in the last 30 days").font(.caption).foregroundStyle(.secondary)
      }
    }
  }
}

private struct CreateClubView: View {
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var clubs: ClubStore
  @State private var name = ""
  @State private var city = ""
  @State private var state = ""
  @State private var country = ""
  @State private var visibility = "private"
  @State private var created: NewClub?
  @State private var busy = false
  @State private var error: String?

  private var valid: Bool {
    (visibility == "private" ? [name] : [name,city,state,country]).allSatisfy {
      let length = $0.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
      return (1...60).contains(length)
    }
  }

  var body: some View {
    CourtMenu(.form) {
      if let created {
        Section("Club created") {
          Label(name,systemImage:"checkmark.circle.fill")
          if let summary = clubs.directory.clubs.first(where:{ $0.id == created.id }) {
            ClubInviteSharing(club:summary)
          }
          CourtMenuLink("Open club") { ClubView(id:created.id,name:name) }
        }
      } else {
        Section("Club name") {
          TextField("Club name",text:$name).accessibilityIdentifier("clubName")
        }
        Section {
          Picker("Visibility",selection:$visibility) {
            Text("Family & Friends").tag("private")
            Text("Public").tag("public")
          }.pickerStyle(.segmented)
        } footer: {
          Text(visibility == "private" ? "Private and invitation-only. Only a name is required." : "Anyone can find this club and request to join.")
        }
        if visibility == "public" { Section("Location") { locationFields } }
        else { DisclosureGroup("Location (optional)") { locationFields } }
        if let error { Text(error).foregroundStyle(.red) }
        Button("Create club") {
          let owner = account.owner
          busy = true
          Task {
            defer { busy = false }
            do {
              let result: NewClub = try await account.clubWrite("clubs", ["name": name, "city": city,
                "state": state, "country": country, "visibility": visibility])
              try? await clubs.refresh(account)
              guard account.owner == owner else { return }
              created = result
            } catch { self.error = error.localizedDescription }
          }
        }.disabled(!valid || busy)
      }
    }.disabled(busy).navigationTitle(created == nil ? "Create a club" : "Invite players")
  }

  @ViewBuilder private var locationFields: some View {
    TextField("City", text: $city).textContentType(.addressCity)
    TextField("State or region", text: $state).textContentType(.addressState)
    TextField("Country", text: $country).textContentType(.countryName)
  }
}

struct ClubView: View {
  let id, name: String
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var clubs: ClubStore
  @Environment(\.dismiss) private var dismiss
  @State private var detail: ClubDetails?
  @State private var liveCourt: CupCourt?
  @State private var matches = ClubHistory()
  @State private var tab = "Club"
  @State private var season = 0.0
  @State private var lastWeek = false
  @State private var query = ""
  @State private var found: [ClubPerson] = []
  @State private var error: String?
  @State private var busy = false
  @State private var transfer: ClubPerson?
  @State private var showAlerts = false
  @State private var manage = false
  @State private var deleted = false
  @State private var confirmLeave = false
  @State private var cupCode: String?
  @State private var tournament = false
  @State private var tournamentError: String?
  @State private var requestID = UUID()
  private var me: String? { account.identity?.userID }
  private var base: String { "clubs/" + id }

  var body: some View {
    CourtMenu(.list) {
      Picker("Club tab", selection: $tab) {
        Text("Club").tag("Club")
        Text("Player Stats").tag("Player Stats")
      }.pickerStyle(.segmented)
      if let detail {
        if tab == "Club" { overview(detail) }
        if tab == "Player Stats" { stats(detail) }
      } else if error == nil { ProgressView() }
      if let error { Text(error).foregroundStyle(.red) }
    }
    .disabled(busy)
    .navigationTitle(detail?.club.name ?? name)
    .toolbar {
      Button("Club alerts", systemImage: "bell") { showAlerts = true }
        .accessibilityIdentifier("clubAlerts")
    }
    .sheet(isPresented:$manage,onDismiss:{
      if deleted { dismiss() }
      Task { try? await clubs.refresh(account); if !deleted { await load() } }
    }) {
      if let detail, detail.club.adminID == me {
        ClubAdminView(detail:detail) { removed in deleted = removed; manage = false }
      } else { Text("Administration has changed.") }
    }
    .sheet(isPresented: $showAlerts) { ClubAlertSettings(id: id, name: name) }
    .task(id: account.owner) {
      while !Task.isCancelled {
        if cupCode == nil && liveCourt == nil && !busy { await load() }
        do { try await Task.sleep(for: .seconds(15)) } catch { return }
      }
    }
    .onChange(of:tab) { if tab == "Club" && season != 0 { season = 0 } }
    .onChange(of: season) { Task { await load() } }
    .onChange(of: lastWeek) { Task { await load() } }
    .refreshable { await load() }
    .confirmationDialog("Transfer club administration?", isPresented: Binding(get: { transfer != nil },
      set: { if !$0 { transfer = nil } }), presenting: transfer) { player in
      Button("Transfer to " + player.name, role: .destructive) { update("transfer", ["player": player.id]) }
    } message: { _ in Text("You’ll remain a club member.") }
    .confirmationDialog("Leave this club?", isPresented: $confirmLeave) {
      Button("Leave club", role: .destructive) { update("leave", [:]) }
    }
    .fullScreenCover(item: $liveCourt, onDismiss: { Task { await load() } }) { context in
      ClubSpectatorView(cup: context.cup, match: context.match, identity: context.identity, onCup: { _ in })
    }
    .sheet(isPresented: $tournament) {
      NavigationStack { ClubTournamentForm(error: $tournamentError) { fields in await openDraw(fields) } }
    }
    .sheet(isPresented: Binding(get: { cupCode != nil }, set: { if !$0 { cupCode = nil } }), onDismiss: {
      Task { await load(); try? await clubs.refresh(account) }
    }) {
      if let cupCode { ClubCupSheet(code: cupCode) }
    }
  }

  @ViewBuilder private func overview(_ detail: ClubDetails) -> some View {
    let live = detail.liveMatches ?? detail.history.matches.filter { $0.kind == "tournament" && $0.status == "live" && $0.ongoing }
    if !live.isEmpty {
      Section("Live now") {
        ForEach(live) { match in
          let playing = match.player0 == me || match.player1 == me
          Button {
            if playing { cupCode = match.code }
            else { Task { await watch(match) } }
          } label: {
            Label {
              VStack(alignment: .leading) {
                Text(match.vs)
                Text(match.title + (playing ? " · Open draw" : " · Watch & cheer"))
                  .font(.caption).foregroundStyle(.secondary)
              }
            } icon: { Image(systemName: playing ? "tennis.racket" : "play.rectangle") }
          }.accessibilityIdentifier("clubLive-" + match.id)
        }
      }
    }
    CourtMenuLink { ClubNightsView(detail:detail) } label: {
      Label("Club Nights",systemImage:"calendar.badge.clock")
    }.accessibilityIdentifier("clubNights")
    if let me { RivalryShortcut(me:me,detail:detail) }
    if let me, me == detail.club.adminID {
      Button("Manage club",systemImage:"gearshape") { manage = true }
        .accessibilityIdentifier("manageClub")
      Section("Invite friends") { ClubInviteSharing(club: detail.club).id(me) }
    }
    let current = detail.draws.filter { $0.kind == "tournament" && $0.status != "abandoned" }
    let today = current.filter { draw in
      guard let stamp = draw.startedAt ?? draw.createdAt else { return false }
      return Calendar.current.isDateInToday(Date(timeIntervalSince1970: stamp / 1000))
    }
    if !today.isEmpty {
      Section("Today’s tournaments") {
        ForEach(today) { draw in drawButton(draw) }
      }
    }
    Section(today.isEmpty ? "Current tournaments" : "Club tournaments") {
      ForEach(current.filter { draw in !today.contains { $0.id == draw.id } }) { draw in drawButton(draw) }
      CourtMenuLink { ClubDoublesView(clubID: id, members: detail.members) } label: {
        Label("Doubles tournaments", systemImage: "person.2.fill")
      }
      Button("Create tournament", systemImage: "trophy") { tournamentError = nil; tournament = true }
    }
    ClubNameRow(club: detail.club)
    let otherDraws = detail.draws.filter { $0.kind == "challenge" || $0.status == "abandoned" }
    if !otherDraws.isEmpty {
      Section("Club play") {
        ForEach(otherDraws) { draw in
          Button { cupCode = draw.code } label: {
            Label(draw.title + (draw.status == "abandoned" ? " · Abandoned due to rain" : ""),
              systemImage: draw.status == "abandoned" ? "cloud.rain" : "tennis.racket")
          }
        }
      }
    }
    Section("Members") {
      ForEach(detail.members) { player in
        CourtMenuLink {
          ClubMemberView(clubID:id, player: player, ownID: me, admin: detail.club.adminID == me,
            transfer: { transfer = player })
        } label: {
          HStack {
            Text(player.name)
            if player.id == detail.club.adminID { Text("Admin").font(.caption).foregroundStyle(.secondary) }
            Spacer()
            if let rank = player.rank { Text(STRating.label(rank, tentative: false)).font(.caption).foregroundStyle(.secondary) }
          }
        }
      }
      if let me { ShareLink(item: me) { Label("Share your player ID", systemImage: "square.and.arrow.up") } }
    }
    if me == detail.club.adminID {
      Section("Join requests") {
        if detail.requests.isEmpty { Text("No pending requests.").foregroundStyle(.secondary) }
        ForEach(detail.requests) { player in
          VStack(alignment: .leading) {
            Text(player.name)
            HStack {
              Button("Approve") { update("decision", ["player": player.id, "accept": true]) }
              Spacer()
              Button("Decline", role: .destructive) { update("decision", ["player": player.id, "accept": false]) }
            }.buttonStyle(CourtMenuButtonStyle())
          }
        }
      }
      Section("Invite players") {
        TextField("Player name or player ID", text: $query).submitLabel(.search).onSubmit(findPlayers)
        Button("Find players", systemImage: "magnifyingglass", action: findPlayers)
          .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        ForEach(found) { player in
          Button { update("invite", ["player": player.id]) } label: {
            VStack(alignment: .leading) {
              Label("Invite " + player.name, systemImage: "person.badge.plus")
              Text(player.id).font(.caption2).foregroundStyle(.secondary)
            }
          }
        }
      }
    } else {
      Button("Leave club", role: .destructive) { confirmLeave = true }
    }
  }

  private func drawButton(_ draw: ClubDraw) -> some View {
    Button { cupCode = draw.code } label: {
      VStack(alignment: .leading) {
        Label(draw.title, systemImage: "trophy")
        if let started = draw.startedAt, draw.status == "playing" {
          Text("In progress · Started " + Date(timeIntervalSince1970: started / 1000).formatted(date: .omitted, time: .shortened))
            .font(.caption).foregroundStyle(.secondary)
        } else {
          Text(draw.status == "playing" ? "In progress" : "Open for entry").font(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }

  @ViewBuilder private func stats(_ detail: ClubDetails) -> some View {
    let board = detail.board
    Picker("Standings period", selection: $season) {
      Text("All time").tag(0.0)
      ForEach(board.seasons, id: \.self) { start in Text(seasonLabel(start)).tag(start) }
    }
    Section("Top 10 by wins") {
      if board.wins.isEmpty { Text("Complete a human club match to start the standings.").foregroundStyle(.secondary) }
      ForEach(board.wins) { record in
        LabeledContent(record.name, value: record.record)
      }
    }
    Section {
      if board.ratio.isEmpty { Text("No players qualify yet.").foregroundStyle(.secondary) }
      ForEach(board.ratio) { record in
        LabeledContent {
          Text(record.percentage).monospacedDigit()
        } label: {
          Text(record.name)
          Text(record.record).font(.caption).foregroundStyle(.secondary)
        }
      }
    } header: { Text("Win–loss leaderboard") }
      footer: { Text("Ranked by win percentage. Play at least \(board.minimumMatches) human club matches in the selected period to qualify.") }
    Section("Head to head") {
      if board.head.isEmpty { Text("No completed head-to-head matches.").foregroundStyle(.secondary) }
      ForEach(board.head) { pair in
        if let left = detail.members.first(where: { $0.id == pair.leftID }),
          let right = detail.members.first(where: { $0.id == pair.rightID }) {
          CourtMenuLink { ClubRivalry(clubID:id,left:left.id,right:right.id) } label: {
            LabeledContent(left.name + " vs " + right.name, value: "\(pair.leftWins)–\(pair.matches - pair.leftWins)")
          }
        }
      }
    }
    Section("Weekly club recap") {
      Picker("Week", selection: $lastWeek) {
        Text("This week").tag(false)
        Text("Last week").tag(true)
      }
      if let player = board.recap.player {
        LabeledContent("Player of the Week", value: "\(player.name) · \(player.upsetWins) upset wins")
      }
      if let first = board.recap.firstWin {
        highlight("First club win · " + first.players[first.winner],first,detail)
      }
      if let tied = board.recap.tied { highlight("Drew level",tied,detail) }
      if let upset = board.recap.biggest {
        highlight("Biggest upset" + (upset.upset.map { " · STR +" + $0.formatted() } ?? ""),upset,detail)
      }
      if let close = board.recap.closest { highlight("Closest match",close,detail) }
      if board.recap.closest == nil { Text("No completed human club matches this week.").foregroundStyle(.secondary) }
    }
    Section("Match history") {
      if matches.matches.isEmpty { Text("Matches appear here after a draw starts.").foregroundStyle(.secondary) }
      ForEach(matches.matches) { match in
        VStack(alignment: .leading, spacing: 4) {
          Text(match.vs).font(.headline).accessibilityIdentifier("clubMatchRow")
          Text(match.title + " · " + CupMatch.title(for: match.matchID) + " · " + match.result).font(.subheadline).foregroundStyle(.secondary)
          if let date = match.completedAt {
            Text(Date(timeIntervalSince1970: date / 1000).formatted(date: .abbreviated, time: .shortened))
              .font(.caption).foregroundStyle(.secondary)
          }
          if (match.ongoing || match.drawStatus == "complete") && (match.player0 == me || match.player1 == me) {
            Button(match.ongoing ? "Open draw" : "Tournament results") { cupCode = match.code }
          }
          if let me, let other = match.opponent(of:me), detail.members.contains(where:{ $0.id == other }) {
            CourtMenuLink("Club head to head") { ClubRivalry(clubID:id,left:me,right:other) }
          }
          if match.allowsRematch, let opponent = match.opponent(of: me), detail.members.contains(where: { $0.id == opponent }) {
            Button("Rematch") { challenge(opponent) }
          }
        }
      }
      if matches.more { Button("More matches") { Task { await nextMatches() } } }
    }
  }

  @ViewBuilder private func highlight(_ title: String, _ match: ClubBoard.Recap.Match, _ detail: ClubDetails) -> some View {
    let row = VStack(alignment:.leading) {
      Text(title).font(.headline)
      Text(match.summary)
      if let stamp = match.completedAt {
        Text(Date(timeIntervalSince1970:stamp/1000).formatted(date:.abbreviated,time:.shortened)).font(.caption)
      }
    }
    if let ids = match.ids, ids.count == 2, ids.allSatisfy({ key in detail.members.contains { $0.id == key } }) {
      CourtMenuLink { ClubRivalry(clubID:id,left:ids[0],right:ids[1]) } label: { row }
    } else { row }
  }

  private func seasonLabel(_ start: Double) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let date = Date(timeIntervalSince1970: start / 1000)
    return "\(calendar.component(.year, from: date)) · Season \((calendar.component(.month, from: date) + 2) / 3)"
  }

  private func watch(_ row: ClubHistory.Match) async {
    guard let identity = account.identity else { return }
    do {
      let cup: QuickCup = try await account.request("cups/" + row.code, authenticated: true)
      guard let match = cup.matches.first(where: { $0.id == row.matchID && $0.status == "live" }),
            cup.status == "playing" else {
        error = "That match is no longer live."
        await load()
        return
      }
      liveCourt = CupCourt(cup: cup, match: match, identity: identity, watching: true)
    } catch { self.error = error.localizedDescription }
  }

  private func load() async {
    let owner = account.owner, selected = season, previous = lastWeek
    let query = "?week=\(previous ? "previous" : "current")" + (selected == 0 ? "" : "&season=\(Int64(selected))")
    do {
      let next: ClubDetails = try await account.request(base + query, authenticated: true)
      guard owner == account.owner, selected == season, previous == lastWeek, !Task.isCancelled else { return }
      error = nil
      detail = next
      if matches.matches.count <= 30 || Array(matches.matches.prefix(30)) != next.history.matches { matches = next.history }
    } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
  }

  private func nextMatches() async {
    let offset = matches.matches.count
    do {
      let page: ClubHistory = try await account.request(base + "/history?offset=\(offset)", authenticated: true)
      guard matches.matches.count == offset else { return }
      matches.matches.append(contentsOf: page.matches.filter { next in !matches.matches.contains(where: { $0.id == next.id }) })
      matches.more = page.more
    } catch { self.error = error.localizedDescription }
  }

  private func findPlayers() {
    busy = true
    Task {
      defer { busy = false }
      do {
        found = try await account.request(base + "/players?" + clubQuery(query), authenticated: true)
        error = found.isEmpty ? "No matching players outside the club." : nil
      } catch { self.error = error.localizedDescription }
    }
  }

  private func update(_ action: String, _ fields: [String: Any]) {
    busy = true
    Task {
      defer { busy = false }
      do {
        let _: ClubAcknowledgement = try await account.clubWrite(base + "/" + action, fields)
        error = nil
        if action == "invite", let player = fields["player"] as? String { found.removeAll { $0.id == player } }
        try? await clubs.refresh(account)
        if action == "leave" { dismiss() } else { await load() }
      } catch { self.error = error.localizedDescription }
    }
  }

  private func challenge(_ id: String) {
    Task { await openDraw(["opponent": id]) }
  }

  private func openDraw(_ fields: [String: Any]) async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    do {
      var payload = fields
      payload["requestID"] = requestID.uuidString
      let cup: QuickCup = try await account.clubWrite(base + "/draw", payload)
      if fields["opponent"] != nil { ClubInvitePilot.record(.challenged,clubID:id,code:cup.code) }
      requestID = UUID()
      error = nil
      if tournament {
        tournament = false
        // The next draw screen is opened from the club list after the
        // create sheet closes and the new lobby has been fetched.
      } else { cupCode = cup.code }
      await load()
    } catch {
      if tournament { tournamentError = error.localizedDescription } else { self.error = error.localizedDescription }
    }
  }
}

private struct ClubMemberView: View {
  let clubID: String
  let player: ClubPerson
  let ownID: String?
  let admin: Bool
  let transfer: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    CourtMenu(.list) {
      if let rank = player.rank { Label(STRating.label(rank, tentative: false), systemImage: "trophy") }
      if let ownID, player.id != ownID {
        CourtMenuLink("Club head to head") { ClubRivalry(clubID:clubID,left:ownID,right:player.id) }
        ClubChallengeActions(clubID:clubID,opponent:player.id,name:player.name)
        if admin && player.canAdmin == true {
          Button("Transfer admin role", role: .destructive) { dismiss(); transfer() }
        }
      }
    }.navigationTitle(player.name)
  }
}

struct ClubTournamentForm: View {
  init(error: Binding<String?>, familySize: Int? = nil, suggestedSurface: String = "hard",
       create: @escaping ([String:Any]) async -> Void) {
    _error = error
    _title = State(initialValue:familySize == nil ? "" : familySize == 4 ? "Family Cup" : "Club Night")
    _size = State(initialValue:(familySize ?? 4) > 4 ? 8 : 4)
    _format = State(initialValue:familySize == 4 ? .roundRobin : .elimination)
    _surface = State(initialValue:suggestedSurface)
    self.create = create
  }
  @Binding var error: String?
  @Environment(\.dismiss) private var dismiss
  @State private var title = ""
  @State private var size = 4
  @State private var format: CupFormat = .elimination
  @State private var surface = "hard"
  @State private var saving = false
  let create: ([String: Any]) async -> Void

  var body: some View {
    CourtMenu(.form) {
      TextField("Tournament name", text: $title)
      Picker("Entrants", selection: $size) {
        Text("4").tag(4)
        Text("8").tag(8)
      }
      if size == 4 { CupFormatPicker(format: $format) }
      Picker("Surface", selection: $surface) {
        Text("Hard").tag("hard")
        Text("Clay").tag("clay")
        Text("Grass").tag("grass")
      }
      Text("At least two club members must join and be ready. Bots fill the remaining spots when the host starts the draw.")
        .font(.footnote).foregroundStyle(.secondary)
      if let error { Text(error).foregroundStyle(.red) }
      Button("Create tournament") {
        saving = true
        Task {
          var fields: [String: Any] = ["title": title, "size": size, "surface": surface,
            "avatar": AthleteModel.selected.rawValue]
          if size == 4 { fields["format"] = format.rawValue }
          await create(fields)
          saving = false
        }
      }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
    }
    .navigationTitle("Club tournament")
    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
  }
}

struct ClubCupSheet: View {
  let code: String
  var autoJoin = true
  @EnvironmentObject private var cups: CupStore
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.dismiss) private var dismiss
  @State private var ready = false

  var body: some View {
    NavigationStack {
      Group {
        if ready { CupHubView(clubOnly: true) }
        else if let error = cups.error { ContentUnavailableView("Draw unavailable", systemImage: "tennis.racket", description: Text(error)) }
        else { ProgressView("Opening draw…") }
      }
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
      .task(id: code) {
        cups.error = nil
        if let cup = await cups.openDraw(account, code: code) {
          if autoJoin && cup.isLobby && cup.player(account.identity?.userID) == nil {
            await cups.join(account, text: code, name: account.displayName)
          }
          ready = cups.selected?.code == code && cups.error == nil
        }
      }
    }
  }
}

struct ClubInvitationView: View {
  let link: ClubInviteLink
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var clubs: ClubStore
  @Environment(\.dismiss) private var dismiss
  @State private var preview: ClubInvitationPreview?
  @State private var busy = false
  @State private var justJoined = false
  @State private var error: String?
  private var path: String { "club-invites/" + link.token }

  var body: some View {
    CourtMenu(.list) {
      if let preview {
        Section {
          ClubNameRow(club: preview.club)
          LabeledContent("Club admin", value: preview.adminName)
          LabeledContent("Members", value: preview.memberCount.formatted())
          if preview.status == .pending {
            LabeledContent("Expires", value: Date(timeIntervalSince1970: preview.expiresAt / 1000)
              .formatted(date: .abbreviated, time: .shortened))
            if preview.publicLink == true {
              Text("Anyone signed in with this link can join immediately.").font(.caption)
            }
          }
        }
        switch preview.status {
        case .pending:
          if account.isSignedIn {
            Section {
              Button(preview.publicLink == true ? "Join club" : preview.group == true ? "Request to join" : "Accept invitation", systemImage: "person.badge.plus") { decide(accept: true) }
                .accessibilityIdentifier("acceptClubLink")
              Button("Decline invitation", role: .destructive) { decide(accept: false) }
                .accessibilityIdentifier("declineClubLink")
            }.disabled(busy)
          } else {
            Section("Sign in to respond") { CoachAccountView() }
          }
        case .member:
          Section {
            Label(justJoined ? "You joined the club" : "You’re already a member", systemImage: "checkmark.circle")
            CourtMenuLink("Open club") { ClubView(id: preview.club.id, name: preview.club.name) }
          }
          if let inviter = preview.club.adminID, inviter != account.identity?.userID {
            ClubChallengeActions(clubID:preview.club.id,opponent:inviter,name:preview.adminName)
          }
        case .requested:
          Label("Request sent · Waiting for admin approval",systemImage:"clock")
        case .accepted:
          Label("Invitation already accepted", systemImage: "checkmark.circle")
        case .declined:
          Label("Invitation declined", systemImage: "xmark.circle")
        }
      } else if error == nil {
        ProgressView("Loading invitation…")
      }
      if let error {
        Text(error).foregroundStyle(.red)
        Button("Refresh invitation") { Task { await load() } }
      }
    }
    .navigationTitle("Club invitation")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
    .task(id: account.owner) {
      preview = nil
      justJoined = false
      await load()
    }
  }

  private func load() async {
    let owner = account.owner
    do {
      let result: ClubInvitationPreview = try await account.request(path, authenticated: account.isSignedIn)
      guard account.owner == owner, !Task.isCancelled else { return }
      if account.isSignedIn { ClubInvitePilot.record(.authenticated) }
      preview = result
      error = nil
    } catch {
      if account.owner == owner && !Task.isCancelled { PilotLog.shared.record("inviteFailed"); self.error = error.localizedDescription }
    }
  }

  private func decide(accept: Bool) {
    guard !busy, let owner = account.identity?.userID else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        let result: ClubInvitationPreview = try await account.clubWrite(path, ["accept": accept])
        guard account.identity?.userID == owner else { return }
        preview = result
        justJoined = accept && result.status == .member
        error = nil
        if justJoined {
          ClubInvitePilot.record(.joined,clubID:result.club.id)
          try? await clubs.refresh(account)
        } else { ClubInvitePilot.cancel() }
      } catch {
        if account.identity?.userID == owner { self.error = error.localizedDescription }
      }
    }
  }
}

private struct ClubInviteSharing: View {
  let club: ClubSummary
  @EnvironmentObject private var account: CoachAccountStore
  @State private var link: ClubInviteLink?
  @State private var composer: ClubInviteLink?
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    SharedClubLink(club: club, direct: true)
    Button("Text an invite", systemImage: "message") { createLink(forText: true) }
      .disabled(busy)
      .accessibilityIdentifier("textClubInvite")
      .sheet(item: $composer) { invite in
        let message = "Join " + club.name + " on SwipeTennis! Open your invitation: " + invite.shareURL.absoluteString
          + "\nNew to SwipeTennis? Install the app from the invitation page, then tap this same link to join."
        if MFMessageComposeViewController.canSendText() {
          ClubInviteMessage(bodyText: message) { result in
            composer = nil
            if result == .failed { error = "The message couldn’t be sent. Try again or share the link." }
            if result == .sent { link = nil }
          }
        } else {
          ClubInviteShareSheet(message: message)
        }
      }
    if let link {
      ShareLink(item: link.shareURL, subject: Text("Join " + club.name + " on SwipeTennis")) {
        Label("Send invite link", systemImage: "square.and.arrow.up")
      }.accessibilityIdentifier("sendClubInviteLink")
    }
    Button(link == nil ? "Create invite link" : "Create another invite link", systemImage: "link") {
      createLink(forText: false)
    }.disabled(busy).accessibilityIdentifier("createClubInviteLink")
    Text("One person per link · Expires in 24 hours. Share a fresh link for each player via Messages or WhatsApp.")
      .font(.caption).foregroundStyle(.secondary)
    SharedClubLink(club: club, direct: false)
    if let error { Text(error).foregroundStyle(.red) }
  }

  private func createLink(forText: Bool) {
    guard !busy, let owner = account.identity?.userID else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        struct CreatedLink: Decodable { let token: String }
        let result: CreatedLink = try await account.clubWrite("clubs/" + club.id + "/invite-link", [:])
        guard account.identity?.userID == owner else { return }
        link = ClubInviteLink(token: result.token)
        if forText { composer = link }
        error = link == nil ? "Could not create an invitation link. Try again." : nil
      } catch {
        if account.identity?.userID == owner { self.error = error.localizedDescription }
      }
    }
  }
}

private struct SharedClubLink: View {
  let club: ClubSummary
  let direct: Bool
  @EnvironmentObject private var account: CoachAccountStore
  @State private var link: ClubInviteLink?
  @State private var expires: Date?
  @State private var confirmCreate = false
  @State private var busy = false
  @State private var status = ""
  @State private var error: String?

  var body: some View {
    DisclosureGroup(direct ? "Public join link" : "Group invitation · Admin approval") {
      Text(direct
        ? "Anyone with the link can sign in and join immediately, even if this club is private. Expires in 24 hours."
        : "Up to 20 requests in 24 hours. Each player needs your approval.")
        .font(.caption)
      if let link, let expires {
        TimelineView(.explicit([Date(), expires])) { context in
          if context.date < expires {
            VStack(alignment: .leading) {
              ShareLink(item: link.shareURL, subject: Text("Join " + club.name + " on SwipeTennis")) {
                Label(direct ? "Share public link" : "Share group link", systemImage: "square.and.arrow.up")
              }
              Text("Expires " + expires.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
            }
          } else {
            Text("Link expired").font(.caption)
          }
        }
      }
      Button(direct ? "Create public link" : "Create new group link") { confirmCreate = true }
        .confirmationDialog("Creating a new link replaces the previous one of this type.", isPresented: $confirmCreate,
                            titleVisibility: .visible) {
          Button(direct ? "Create public link" : "Create group link") { update(revoke: false) }
        }
      Button(direct ? "Revoke current public link" : "Revoke current group link", role: .destructive) {
        update(revoke: true)
      }
      if !status.isEmpty { Text(status).font(.caption) }
      if let error { Text(error).foregroundStyle(.red) }
    }.disabled(busy)
  }

  private func update(revoke: Bool) {
    guard !busy, let owner = account.identity?.userID else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        struct Reply: Decodable { let token: String?; let expiresAt: Double? }
        let path = "clubs/" + club.id + (direct ? "/public-link" : "/group-link")
        let reply: Reply = try await account.clubWrite(path, ["revoke": revoke])
        guard account.identity?.userID == owner else { return }
        link = reply.token.flatMap { ClubInviteLink(token: $0) }
        expires = reply.expiresAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        status = revoke ? "Link revoked" : ""
        error = !revoke && (link == nil || expires == nil) ? "Could not create a link. Try again." : nil
      } catch {
        if account.identity?.userID == owner { self.error = error.localizedDescription }
      }
    }
  }
}

private struct ClubInviteMessage: UIViewControllerRepresentable {
  let bodyText: String
  let finish: (MessageComposeResult) -> Void

  final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
    let finish: (MessageComposeResult) -> Void
    init(_ finish: @escaping (MessageComposeResult) -> Void) { self.finish = finish }
    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
      finish(result)
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(finish) }
  func makeUIViewController(context: Context) -> MFMessageComposeViewController {
    let controller = MFMessageComposeViewController()
    controller.messageComposeDelegate = context.coordinator
    controller.body = bodyText
    return controller
  }
  func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}
}

private struct ClubInviteShareSheet: UIViewControllerRepresentable {
  let message: String
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [message], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct ClubAlertSettings: View {
  let id, name: String
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.dismiss) private var dismiss
  @State private var enabled: Set<String>?
  @State private var saving = false
  @State private var error: String?
  private let choices = [("challenge","Singles challenges for me"),("created","New tournaments"),("started","Tournament starts"),("live","Live matches")]
  struct Selection: Decodable { let enabled: Set<String> }

  var body: some View {
    NavigationStack {
      Form {
        Section(name) {
          if let enabled {
            ForEach(choices, id: \.0) { kind, label in
              Toggle(label, isOn: Binding(get: { enabled.contains(kind) }, set: { on in
                saving = true
                Task { await update(kind, on) }
              })).disabled(saving)
            }
          } else if error == nil { ProgressView() }
          if let error {
            Text(error).foregroundStyle(.red)
            Button("Reload") { Task { await load() } }
          }
        }
      }
      .navigationTitle("Club alerts")
      .toolbar { Button("Done") { dismiss() } }
      .task(id: account.owner) { await load() }
    }
  }

  private func load() async {
    do {
      let selection: Selection = try await account.request("clubs/" + id + "/alerts", authenticated: true)
      enabled = selection.enabled
      error = nil
    } catch { self.error = error.localizedDescription }
  }

  private func update(_ kind: String, _ on: Bool) async {
    defer { saving = false }
    do {
      let selection: Selection = try await account.clubWrite("clubs/" + id + "/alerts", ["kind":kind,"enabled":on])
      enabled = selection.enabled
      error = nil
      if on { await ClubAlertDelegate.requestDelivery() }
    } catch { self.error = error.localizedDescription }
  }
}
