import SwiftUI

struct ClubRivalry: View {
  let clubID, left, right: String
  var canChallenge = true
  @EnvironmentObject private var account: CoachAccountStore
  @State private var series: ClubSeries?
  @State private var period = "all"
  @State private var error: String?
  @State private var loadingMore = false
  @State private var fetchID = UUID()

  var body: some View {
    CourtMenu(.list) {
      Picker("Record", selection: $period) {
        Text("All time").tag("all")
        Text("This season").tag("season")
      }.pickerStyle(.segmented)
      if let series {
        Section {
          VStack(spacing: 8) {
            Text(series.leftName + " vs " + series.rightName).font(.headline)
            Text(series.score).font(.system(size: 42, weight: .bold, design: .rounded)).monospacedDigit()
            Text(series.stakes).font(.subheadline)
          }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 6)
          if let last = series.games.first {
            HStack {
              Text("Last five").font(.caption)
              Spacer()
              ForEach(series.games.prefix(5)) { game in
                Text(game.won == 1 ? "W" : "L").font(.caption.bold()).padding(6)
                  .background((game.won == 1 ? Color.green : Color.secondary).opacity(0.25), in: Circle())
              }
            }.accessibilityLabel("Latest results for " + series.leftName)
            LabeledContent("Current streak", value: (last.won == 1 ? series.leftName : series.rightName) + " × \(series.streak)")
            LabeledContent("Points", value: "\(series.leftPoints)–\(series.rightPoints)")
            if let closest = series.closest { LabeledContent("Closest score", value: closest) }
          }
        } footer: {
          Text("Scores show \(series.leftName) first, newest match first. Only completed singles between people in this club count. Seasons start in January, April, July and October (UTC).")
        }
        if canChallenge, let me = account.identity?.userID, me == left || me == right {
          ClubChallengeActions(clubID: clubID, opponent: me == left ? right : left,
                               name: me == left ? series.rightName : series.leftName, afterPlay:{ Task { await load() } })
          PinRival(clubID: clubID, me: me, opponent: me == left ? right : left)
        }
        if series.matches > 0 {
          Section("Match history · \(series.matches)") {
            ForEach(series.games) { game in
              LabeledContent {
                Text(game.score).fontWeight(.semibold).monospacedDigit()
              } label: {
                Text(Date(timeIntervalSince1970:game.completedAt/1000).formatted(date:.abbreviated,time:.shortened))
                if let surface = game.surface { Text(surface.capitalized).font(.caption) }
              }
            }
            if series.more {
              Button("Older matches") { Task { await load(more:true) } }.disabled(loadingMore)
            }
          }
          ShareLink(item:series.shareText(season:period == "season")) {
            Label("Share score with initials", systemImage:"square.and.arrow.up")
          }
        }
      } else if error == nil { ProgressView("Loading club record…") }
      if let error {
        Text(error)
        Button("Try again") { Task { await load() } }
      }
    }
    .navigationTitle("Club head to head")
    .task(id: account.owner + period) { series = nil; await load() }
    .refreshable { await load() }
  }

  private func load(more: Bool = false) async {
    let token = UUID(), owner = account.owner, selection = period
    fetchID = token
    loadingMore = more
    error = nil
    defer { if token == fetchID { loadingMore = false } }
    do {
      let page = try await account.series(club:clubID,left:left,right:right,period:selection,
                                          offset:more ? series?.games.count ?? 0 : 0)
      guard token == fetchID, owner == account.owner, selection == period, !Task.isCancelled else { return }
      if more, var current = series, current.matches == page.matches {
        current.games += page.games
        current.more = page.more
        series = current
      } else if more { await load() }
      else { series = page }
    } catch { if token == fetchID && !Task.isCancelled { self.error = error.localizedDescription } }
  }
}

private struct PinRival: View {
  let opponent: String
  @AppStorage private var pinned: String
  init(clubID: String, me: String, opponent: String) {
    self.opponent = opponent
    _pinned = AppStorage(wrappedValue:"","pinnedRival.\(me).\(clubID)")
  }
  var body: some View {
    Button(pinned == opponent ? "Unpin rival" : "Pin rival to club home",
           systemImage:pinned == opponent ? "pin.slash" : "pin") {
      pinned = pinned == opponent ? "" : opponent
    }
  }
}

struct RivalryShortcut: View {
  let me: String
  let detail: ClubDetails
  @AppStorage private var pinned: String
  init(me: String, detail: ClubDetails) {
    self.me = me
    self.detail = detail
    _pinned = AppStorage(wrappedValue:"","pinnedRival.\(me).\(detail.club.id)")
  }
  private var rival: ClubPerson? {
    let others = detail.members.filter { $0.id != me }
    if let chosen = others.first(where: { $0.id == pinned }) { return chosen }
    for game in detail.history.matches {
      if let other = game.opponent(of:me), let player = others.first(where:{ $0.id == other }) { return player }
    }
    return others.first
  }

  var body: some View {
    if let rival {
      let pair = detail.board.head.first {
        ($0.leftID == me && $0.rightID == rival.id) || ($0.rightID == me && $0.leftID == rival.id)
      }
      Section(pinned == rival.id ? "Pinned rival" : "Head to head") {
        CourtMenuLink { ClubRivalry(clubID:detail.club.id,left:me,right:rival.id) } label: {
          HStack {
            Label(rival.name, systemImage:"tennis.racket")
            Spacer()
            if let pair {
              let wins = pair.leftID == me ? pair.leftWins : pair.matches - pair.leftWins
              Text("\(wins)–\(pair.matches - wins)").font(.headline).monospacedDigit()
            } else { Text("First meeting").font(.caption) }
          }
        }.accessibilityIdentifier("clubRivalry")
      }
    }
  }
}

struct ClubChallengeActions: View {
  let clubID, opponent, name: String
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var clubs: ClubStore
  @State private var surface = "hard"
  @State private var later = false
  @State private var date = Date.now.addingTimeInterval(3600)
  @State private var code: String?
  @State private var requestID = UUID()
  @State private var busy = false
  @State private var error: String?
  @State private var sent = false
  var afterPlay: (() -> Void)?

  var body: some View {
    Section {
      Picker("Court",selection:$surface) {
        Text("Hard").tag("hard")
        Text("Clay").tag("clay")
        Text("Grass").tag("grass")
      }.pickerStyle(.segmented)
      Button("Play now",systemImage:"tennis.racket") { send(now:true) }
        .accessibilityIdentifier("clubPlayNow")
      if sent {
        Label("Time proposed · Follow up in My Clubs",systemImage:"checkmark.circle")
      } else {
        DisclosureGroup("Play later",isExpanded:$later) {
          DatePicker("Local time",selection:$date,in:Date.now...)
          Button("Propose time") { send(now:false) }
        }
      }
      if let error { Text(error).foregroundStyle(.red) }
    } header: { Text("Challenge " + name) }
      footer: { Text("First to 7 · Win by 2") }
      .disabled(busy)
      .sheet(isPresented:Binding(get:{ code != nil },set:{ if !$0 { code = nil } }),onDismiss:afterPlay) {
        if let code { ClubCupSheet(code:code) }
      }
  }

  private func send(now: Bool) {
    guard !busy, let owner = account.identity?.userID else { return }
    busy = true
    error = nil
    Task {
      defer { busy = false }
      do {
        var fields: [String:Any] = ["opponent":opponent,"surface":surface]
        if now {
          fields["avatar"] = AthleteModel.selected.rawValue
          fields["requestID"] = requestID.uuidString
          let cup: QuickCup = try await account.clubWrite("clubs/\(clubID)/draw",fields)
          guard owner == account.identity?.userID else { return }
          requestID = UUID()
          ClubInvitePilot.record(.challenged,clubID:clubID,code:cup.code)
          code = cup.code
        } else {
          fields["action"] = "propose"
          fields["startsAt"] = Int64(date.timeIntervalSince1970 * 1000)
          let _: PlanReply = try await account.clubWrite("clubs/\(clubID)/schedule",fields)
          guard owner == account.identity?.userID else { return }
          sent = true
        }
        try? await clubs.refresh(account)
      } catch { self.error = error.localizedDescription }
    }
  }
}

private struct PlanReply: Decodable { let code: String? }

struct PlanRow: View {
  let plan: ClubPlan
  @Binding var draw: String?
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var clubs: ClubStore
  @State private var date = Date.now.addingTimeInterval(3600)
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    VStack(alignment:.leading,spacing:8) {
      Text(plan.opponentName + " · " + plan.clubName).font(.headline)
      Text(plan.date.formatted(date:.abbreviated,time:.shortened) + " · " + plan.surface.capitalized)
      if plan.accepted == 1 {
        if plan.ready { Button("Open court") { respond("open") } }
        else { Text("Confirmed · Opens 10 minutes before play").font(.caption) }
      } else if plan.needsReply {
        Button("Accept time") { respond("accept") }
        DisclosureGroup("Suggest a different time") {
          DatePicker("Local time",selection:$date,in:Date.now...)
          Button("Send new time") { respond("counter") }
        }
      } else { Text("Waiting for a reply").font(.caption) }
      Button(plan.needsReply ? "Decline" : "Cancel match",role:.destructive) { respond("cancel") }
      if let error { Text(error).foregroundStyle(.red) }
    }.buttonStyle(.borderless).disabled(busy)
  }

  private func respond(_ action: String) {
    guard !busy else { return }
    let owner = account.owner
    busy = true
    Task {
      defer { busy = false }
      do {
        let fields: [String:Any] = ["action":action,"id":plan.id,"surface":plan.surface,
          "startsAt":Int64(date.timeIntervalSince1970 * 1000),"avatar":AthleteModel.selected.rawValue]
        let reply: PlanReply = try await account.clubWrite("clubs/\(plan.clubID)/schedule",fields)
        guard account.owner == owner else { return }
        if let code = reply.code { draw = code }
        error = nil
      } catch { self.error = error.localizedDescription }
      try? await clubs.refresh(account)
    }
  }
}

struct ClubResultRecord: View {
  let clubID, left, right, matchKey: String
  @EnvironmentObject private var account: CoachAccountStore
  @State private var record: ClubSeries?
  @State private var retry = 0
  @State private var delayed = false
  @State private var details = false
  var body: some View {
    Group {
      if let record {
        Button("Club H2H · " + record.score + "  ›") { details = true }.font(.headline)
        Text(record.stakes).font(.caption)
      } else if delayed {
        Button("Refresh club record") { retry += 1 }
      } else { Text("Updating club record…").font(.caption) }
    }
    .sheet(isPresented:$details) {
      NavigationStack {
        ClubRivalry(clubID:clubID,left:left,right:right,canChallenge:false)
          .toolbar { Button("Done") { details = false } }
      }
    }
    .task(id:retry) {
      delayed = false
      for wait in [0,1,2,4] {
        do {
          try await Task.sleep(for:.seconds(wait))
          let result = try await account.series(club:clubID,left:left,right:right)
          guard !Task.isCancelled else { return }
          if result.games.contains(where:{ $0.id == matchKey }) { record = result; return }
        } catch { if Task.isCancelled { return } }
      }
      delayed = true
    }
  }
}
