import Combine
import SwiftUI

struct HistoryView: View {
  @EnvironmentObject private var store: AppStore
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var cups: CupStore
  @State private var online: OnlineJournal?
  @State private var loadFailed = false

  private struct OnlineJournal: Decodable {
    struct RankedMatch: Decodable {
      let id, opponent: String
      let playedAt, before, after: Double
      let ownScore, otherScore: Int
      let won: Bool
    }
    let matches: [RankedMatch]
    let coachability: CoachJournalStats
  }

  private struct Entry: Identifiable {
    let id: String
    let date: Date
    let opponent, score, kind: String
    let won: Bool
    var change: Double?
    var manual: TennisMatch?
  }

  private var entries: [Entry] {
    let personal = (store.data.practiceHistory ?? []).map { match in
      Entry(id:"practice:"+match.id.uuidString, date:match.playedAt, opponent:match.opponent,
        score:match.score, kind:match.kind, won:match.won)
    }
    let manual = store.data.history.compactMap { match -> Entry? in
      guard match.players.count == 2, let winner = match.winner else { return nil }
      let side = match.players.firstIndex { $0.ownerID == account.owner }
      guard side != nil || (account.identity == nil && match.players[0].ownerID == nil) else { return nil }
      let own = side ?? 0
      return Entry(id:"manual:"+match.id.uuidString, date:match.log.last?.date ?? match.createdAt,
        opponent:match.players[1-own].name, score:match.score, kind:"Recorded", won:own == winner, manual:match)
    }
    let ranked = (online?.matches ?? []).map { match in
      Entry(id:match.id, date:Date(timeIntervalSince1970:match.playedAt/1000), opponent:match.opponent,
        score:"\(match.ownScore)–\(match.otherScore)", kind:"Ranked", won:match.won, change:match.after-match.before)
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
    return result.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
  }

  private var coaching: CoachJournalStats {
    let local = (store.data.practiceHistory ?? []).compactMap(\.coaching)
      .reduce(into: CoachJournalStats(points: [])) { $0.include($1) }
    guard var synced = online?.coachability, synced.highestPoint != nil else { return local }
    // The same practice points can arrive from this device and the account.
    // Compare personal bests, but use the account's rule counts when available.
    synced.highestPoint = [synced.highestPoint, local.highestPoint].compactMap { $0 }.max()
    synced.highestMatch = [synced.highestMatch, local.highestMatch].compactMap { $0 }.max()
    if synced.rules.isEmpty { synced.rules = local.rules }
    return synced
  }

  var body: some View {
    let stats = coaching
    let matches = entries
    CourtMenu(.list) {
      Section("Swipe Tennis Ranking") {
        STRankingSummary(rating: account.identity?.stRating ?? STRating())
        if !account.isSignedIn { Text("Sign in from Profile to save your ranked results.").font(.caption) }
      }
      Section("Coachability bests") {
        LabeledContent("Highest points in a point", value: cp(stats.highestPoint))
        LabeledContent("Highest points in a match", value: cp(stats.highestMatch))
        CourtMenuLink("Coachability leaderboard") { CoachLeaderboardView() }
      }
      Section {
        if stats.rules.isEmpty { Text("Play practice points to see which habits are strongest.").foregroundStyle(.secondary) }
        ForEach(stats.strongestFirst) { result in
          VStack(alignment: .leading, spacing: 4) {
            LabeledContent(result.rule.title, value: result.rate.formatted(.percent.precision(.fractionLength(0))))
            Text("\(result.followed) of \(result.total) opportunities").font(.caption).foregroundStyle(.secondary)
            if result.missed > 0 { Text(result.rule.missedCorrection).font(.caption).foregroundStyle(.secondary) }
          }
        }
      } header: { Text("Strengths and areas to improve") }
      footer: { if !stats.rules.isEmpty { Text("Ordered by how often you followed each rule.") } }

      Section("Match history") {
        if matches.isEmpty { Text("Completed matches will appear here.").foregroundStyle(.secondary) }
        ForEach(matches) { entry in
          if let match = entry.manual {
            CourtMenuLink { ReportView(match: match) } label: { row(entry) }
          } else { row(entry) }
        }
        if loadFailed { Button("Refresh online results") { Task { await reload() } } }
      }
    }.navigationTitle("Journal").listStyle(.insetGrouped)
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
    async let ranking: Void = account.refreshRanking()
    async let recent: Void = cups.refresh(account)
    do {
      let data: OnlineJournal = try await account.request("journal", authenticated: true)
      if account.identity?.userID == owner && !Task.isCancelled {
        online = data
        loadFailed = false
      }
    } catch {
      if account.identity?.userID == owner && !Task.isCancelled { loadFailed = true }
    }
    _ = await (ranking, recent)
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
