import Combine
import SwiftUI

struct HistoryView: View {
  @EnvironmentObject private var store: AppStore
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var cups: CupStore
  @State private var showAffirmations = false
  @State private var online: OnlineJournal?
  @State private var loadFailed = false
  @State private var rankedCourt: CupCourt?

  private struct OnlineJournal: Decodable {
    struct RankedMatch: Decodable {
      let id, opponent: String
      let playedAt, before, after: Double
      let ownScore, otherScore: Int
      let won: Bool
      var source: String?
      var displayScore: String?
      var eventID: String?
    }
    struct CoachabilityBests: Decodable {
      let highestPoint, highestMatch: Int?
    }
    let matches: [RankedMatch]
    let coachability: CoachabilityBests
  }

  private typealias Entry = MatchJournal.Entry

  private var pendingTourResults: Int {
    let synced = store.data.syncedSTRMatches ?? []
    return (store.data.practiceHistory ?? []).filter { $0.kind == "Tour" && !synced.contains($0.id) }.count
  }

  private var entries: [Entry] {
    let history = store.data.practiceHistory ?? []
    let synced = Dictionary(uniqueKeysWithValues: (online?.matches ?? []).map { ($0.id, $0) })
    let personal = history.map { match in
      let id = "practice:" + match.id.uuidString.lowercased()
      let change = match.kind == "Tour" ? nil : synced[id].map { $0.after - $0.before }
      return Entry(id:id, date:match.playedAt, opponent:match.opponent,
        score:match.score, kind:GrandSlam.journalTitle(source:match.kind,event:match.soloEvent), won:match.won, change:change, coaching:match.coaching)
    }
    let manual = store.data.history.compactMap { match -> Entry? in
      guard match.players.count == 2, let winner = match.winner else { return nil }
      let side = match.players.firstIndex { $0.ownerID == account.owner }
      guard side != nil || (account.identity == nil && match.players[0].ownerID == nil) else { return nil }
      let own = side ?? 0
      return Entry(id:"manual:"+match.id.uuidString, date:match.log.last?.date ?? match.createdAt,
        opponent:match.players[1-own].name, score:match.score, kind:"Recorded", won:own == winner, manual:match)
    }
    let personalIDs = Set(personal.map(\.id))
    let ranked = (online?.matches ?? []).filter { !personalIDs.contains($0.id) }.map { match in
      Entry(id:match.id, date:Date(timeIntervalSince1970:match.playedAt/1000), opponent:match.opponent,
        score:match.displayScore ?? "\(match.ownScore)–\(match.otherScore)", kind:match.source == "Tour"
          ? (ProTourStop.named(match.eventID)?.title ?? "Pro Tour")
          : GrandSlam.journalTitle(source:match.source ?? "Ranked"),
        won:match.won, change:match.source == "Tour" ? nil : match.after-match.before)
    }
    var result = personal + manual + ranked
    if let owner = account.identity?.userID {
      let saved = Set(ranked.map(\.id))
      for cup in cups.cups {
        for match in cup.matches where match.complete && match.playerIDs.count == 2 && match.score.count == 2 {
          let key = cup.code+":"+match.id
          guard !saved.contains(key), let side = match.playerIDs.firstIndex(of: owner),
                let opponent = cup.player(match.playerIDs[1-side]) else { continue }
          let change = match.ratingChanges?.first { $0.userID == owner }.map { $0.after-$0.before }
          let score = match.reason == "forfeit" || match.reason == "disconnect"
            ? "Forfeit" : "\(match.score[side])–\(match.score[1-side])"
          result.append(.init(id:key, date:Date(timeIntervalSince1970:(match.completedAt ?? cup.createdAt)/1000),
            opponent:opponent.name, score:score, kind:change == nil ? cup.title : "Ranked",
            won:match.winnerID == owner, change:change))
        }
      }
    }
    return result
  }

  private var coachingBests: OnlineJournal.CoachabilityBests {
    let local = (store.data.practiceHistory ?? []).compactMap(\.coaching)
    return .init(
      highestPoint: (local.compactMap(\.highestPoint) + [online?.coachability.highestPoint].compactMap { $0 }).max(),
      highestMatch: (local.compactMap(\.highestMatch) + [online?.coachability.highestMatch].compactMap { $0 }).max())
  }

  var body: some View {
    let journal = MatchJournal(entries: entries)
    let stats = journal.coaching
    let bests = coachingBests
    CourtMenu(.list) {
      Section {
        CourtMenuLink { MatchHub() } label: { Label("Score a match", systemImage: "list.number") }
          .accessibilityIdentifier("journalScore")
      }
      Section("Swipe Tennis Ranking") {
        STRankingSummary(rating: account.identity?.stRating ?? STRating())
        if !account.isSignedIn { Text("Sign in from Profile to save your ranked results.").font(.caption) }
      }
      if account.isSignedIn {
        STRQualificationSection(rating: account.identity?.stRating ?? STRating()) { level in
          Task { rankedCourt = await CupCourt.rankedAvatar(level, surface: store.data.practice.surface, cups: cups, account: account) }
        }.disabled(cups.busy)
      }
      if let error = cups.error, account.isSignedIn {
        Text(error).foregroundStyle(.secondary)
      }
      Section("Coachability bests") {
        LabeledContent("Highest points in a point", value: cp(bests.highestPoint))
        LabeledContent("Highest points in a match", value: cp(bests.highestMatch))
        CourtMenuLink("Coachability leaderboard") { CoachLeaderboardView() }
      }
      Section {
        if stats.rules.isEmpty { Text("Complete a coached practice match to see your percentages.").foregroundStyle(.secondary) }
        ForEach(stats.strongestFirst) { result in
          VStack(alignment: .leading, spacing: 4) {
            LabeledContent(result.rule.title, value: result.rate.formatted(.percent.precision(.fractionLength(0))))
            Text("\(result.followed) of \(result.total) opportunities").font(.caption).foregroundStyle(.secondary)
            if result.missed > 0 { Text(result.rule.missedCorrection).font(.caption).foregroundStyle(.secondary) }
          }
        }
      } header: { Text("Strengths and areas to improve") }
      footer: { if !stats.rules.isEmpty { Text("Based on coaching opportunities in your last \(MatchJournal.limit) matches.") } }

      Section("Match history") {
        if journal.entries.isEmpty { Text("Completed matches will appear here.").foregroundStyle(.secondary) }
        ForEach(journal.entries) { entry in
          if let match = entry.manual {
            CourtMenuLink { ReportView(match: match) } label: { row(entry) }
          } else if let me = account.identity?.userID,
                    let cup = cups.cups.first(where:{ entry.id.hasPrefix($0.code + ":") }),
                    let club = cup.clubID,
                    let match = cup.matches.first(where:{ entry.id == cup.code + ":" + $0.id }),
                    match.reason == "played", match.playerIDs.contains(me),
                    let other = match.playerIDs.first(where:{ $0 != me }), cup.player(other)?.isBot == false {
            CourtMenuLink { ClubRivalry(clubID:club,left:me,right:other) } label: {
              VStack(alignment:.leading) { row(entry); Text("Club head to head").font(.caption) }
            }
          } else { row(entry) }
        }
        if account.isSignedIn && pendingTourResults > 0 {
          Label("Pro Tour results saved on this phone and waiting to sync · \(pendingTourResults)",systemImage:"icloud.and.arrow.up")
            .font(.footnote).foregroundStyle(.secondary)
        }
        if loadFailed || (account.isSignedIn && pendingTourResults > 0) { Button("Refresh online results") { Task { await reload() } } }
      }
    }.navigationTitle("Journal").listStyle(.insetGrouped)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Affirmations") { showAffirmations = true }
            .buttonStyle(.plain).accessibilityIdentifier("journalAffirmations")
        }
      }
      .sheet(isPresented: $showAffirmations) {
        AffirmationView(owner: account.owner).id(account.owner)
      }
      .fullScreenCover(item: $rankedCourt, onDismiss: { Task { await reload() } }) { context in
        CupMatchView(cup: context.cup, match: context.match, identity: context.identity, onCup: cups.update)
      }
      .task(id:account.owner) {
        online = nil
        loadFailed = false
        await reload()
      }.refreshable { await reload() }
  }

  private func cp(_ score: Int?) -> String { score.map { "\($0) CP" } ?? "—" }

  private func row(_ entry: Entry) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text("vs. "+entry.opponent).font(.headline)
      HStack {
        Text((entry.won ? "Won " : "Lost ")+entry.score).monospacedDigit()
        Spacer()
        if let change = entry.change {
          Text("STR " + change.formatted(.number.sign(strategy: .always(includingZero: false)).precision(.fractionLength(2))))
            .foregroundStyle(change > 0 ? Color.green : change < 0 ? Color.orange : Color.secondary)
            .monospacedDigit()
        } else { Text("Unranked").foregroundStyle(.secondary) }
      }.font(.subheadline)
      Text(entry.date.formatted(date: .abbreviated, time: .omitted)+" · "+entry.kind)
        .font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical, 4).accessibilityElement(children: .combine)
  }

  private func reload() async {
    guard let owner = account.identity?.userID else { return }
    var syncFailed = false
    do { try await store.syncSTRMatches(account) }
    catch { syncFailed = true }
    await cups.refresh(account)
    async let ranking: Void = account.refreshRanking()
    do {
      let data: OnlineJournal = try await account.request("journal", authenticated: true)
      if account.identity?.userID == owner && !Task.isCancelled {
        online = data
        loadFailed = syncFailed
      }
    } catch {
      if account.identity?.userID == owner && !Task.isCancelled { loadFailed = true }
    }
    await ranking
  }
}
struct ReportView: View {
  @Environment(\.dismiss) var dismiss
  var match: TennisMatch
  var presented = false
  private let metrics = ["Points won", "Aces", "Winners", "First serve points won", "Second serve points won",
    "Forced errors", "Unforced errors", "Double faults"]
  var body: some View {
    CourtMenu(.list) {
      Section { Scoreboard(match: match) }
      Section {
        ForEach(metrics, id: \.self) { metric in
          HStack {
            Text("\(match.stats(0)[metric] ?? 0)").fontWeight(.semibold).frame(width: 35)
            Spacer()
            Text(metric).font(.subheadline).multilineTextAlignment(.center)
            Spacer()
            Text("\(match.stats(1)[metric] ?? 0)").fontWeight(.semibold).frame(width: 35)
          }.monospacedDigit().accessibilityElement(children: .combine)
        }
      } header: {
        HStack { Text(match.players[0].name); Spacer(); Text(match.players[1].name) }
      } footer: { Text("Serve statistics count points won on each serve attempt.") }
      Section("Winning positions") {
        ForEach(ShotPosition.allCases, id: \.self) { position in
          LabeledContent(position.rawValue, value: "\(match.log.filter { $0.position == position }.count)")
        }
      }
      Section {
        CourtMenuLink { ReplayView(match: match) } label: { Label("Replay match", systemImage: "play.fill") }
          .disabled(match.log.isEmpty)
      }
    }.listStyle(.insetGrouped).navigationTitle("Match report").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) { ShareLink(item: match.report) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share report") }
        if presented { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
      }
  }
}
struct ReplayView: View {
  @Environment(\.dismiss) var dismiss
  @Environment(\.scenePhase) var scenePhase
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  var match: TennisMatch
  var presented = false
  @State private var index = 0
  @State private var speed = 1.0
  @State private var progress = 0.0
  @State private var playing = false
  let clock = Timer.publish(every: 0.04, on: .main, in: .common).autoconnect()
  var entry: PointEntry? { match.log.indices.contains(index) ? match.log[index] : nil }
  var frame: TennisMatch {
    var m = TennisMatch(
      players: match.players, mode: match.mode, bestOfThree: match.bestOfThree,
      gamesPerSet: match.gamesPerSet, useSetTiebreak: match.useSetTiebreak,
      firstServer: match.firstServer, server: match.firstServer)
    for point in match.log.prefix(index + 1) { m.advance(point.winner) }
    return m
  }
  var body: some View {
    CourtMenu(.list) {
        if let entry {
          Section { Scoreboard(match: frame) }
          Section {
          HStack {
            Eyebrow(text: "Point \(index+1) of \(match.log.count)")
            Spacer()
            Text(entry.event).font(.caption.bold())
          }
          ZStack {
            CourtDrawing(
              path: entry.path, landings: progress >= 1 ? entry.landings : [],
              progress: reduceMotion ? 1 : min(1, progress)
            ).frame(maxWidth: 320).frame(height: 420)
            if entry.path.isEmpty {
              Text("Manually recorded\n\(entry.outcome)").font(.headline).multilineTextAlignment(
                .center
              ).padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
          }
          Text("\(match.players[entry.winner].name) · \(entry.outcome)").font(.headline)
          Text("\(entry.position.rawValue) · Serve \(entry.serve)").font(.caption).foregroundStyle(.secondary)
          }
          Section("Playback") {
          Slider(
            value: Binding(
              get: { Double(index) },
              set: {
                index = Int($0)
                progress = 0
              }), in: 0...Double(max(1, match.log.count - 1)), step: 1
          ).disabled(match.log.count < 2).accessibilityLabel("Replay point")
          HStack {
            Button {
              index = max(0, index - 1)
              progress = 0
            } label: {
              Image(systemName: "backward.end.fill")
            }.disabled(index == 0).accessibilityLabel("Previous point")
            Spacer()
            Button {
              if index == match.log.count - 1 && progress >= 1 {
                index = 0
                progress = 0
              }
              playing.toggle()
            } label: {
              Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
            }
            Spacer()
            Button {
              index = min(match.log.count - 1, index + 1)
              progress = 0
            } label: {
              Image(systemName: "forward.end.fill")
            }.disabled(index == match.log.count - 1).accessibilityLabel("Next point")
          }.buttonStyle(.bordered).controlSize(.large)
          Picker("Playback speed", selection: $speed) {
            Text("0.5×").tag(0.5)
            Text("1×").tag(1.0)
            Text("2×").tag(2.0)
          }.pickerStyle(.segmented)
          }
        } else {
          ContentUnavailableView("No points yet", systemImage: "play.slash")
        }
    }.listStyle(.insetGrouped).navigationTitle("Match replay").navigationBarTitleDisplayMode(
      .inline
    )
    .toolbar { if presented { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
    .onReceive(clock) { _ in
      guard playing else { return }
      progress += 0.04 * speed / 1.8
      if progress > 1.4 {
        if index < match.log.count - 1 {
          index += 1
          progress = 0
        } else {
          playing = false
        }
      }
    }
    .onChange(of: scenePhase) { _, phase in if phase != .active { playing = false } }
    .onDisappear { playing = false }
  }
}
