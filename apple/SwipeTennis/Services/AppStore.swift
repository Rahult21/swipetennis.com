import SwiftUI

struct PracticeJournalEntry: Codable, Identifiable {
  let id: UUID
  let playedAt: Date
  let opponent: String
  var opponentModel: AthleteModel?
  var avatarUpset: Bool?
  var strMatch: PlayedSTRMatch?
  let score: String
  let won: Bool
  let kind: String
  var soloEvent: SoloEventContext?
  let coaching: CoachJournalStats?
}

struct SavedData: Codable {
  var match: TennisMatch?
  var history: [TennisMatch] = []
  var practiceHistory: [PracticeJournalEntry]?
  var syncedSTRMatches: Set<UUID>?
  var player: TennisPlayer?
  var practice: PracticeSettings = .init()
}
@MainActor final class AppStore: ObservableObject {
  @Published var data = SavedData()
  @Published var storageError: String?
  private let directory: URL
  private var url: URL
  private var owner: String?
  private var strSync: Task<Void, Error>?
  init() {
    directory = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
        "SwipeTennis", isDirectory: true)
    url = directory.appendingPathComponent("matches.json")
    load()
  }

  func activate(userID: String?, profile: PlayerProfile?) {
    if owner != userID {
      owner = userID
      // The original archive predates account ownership and stays on this device under Guest.
      url = directory.appendingPathComponent(userID.map { "matches-" + Data($0.utf8).map { String(format: "%02x", $0) }.joined() + ".json" } ?? "matches.json")
      data = SavedData()
      storageError = nil
      load()
    }
    guard let profile else { return }
    let id = userID ?? DemoProgressArchive.guest
    var changed = data.match?.renamePlayer(owner: id, to: profile.displayName) == true
    for i in data.history.indices {
      if data.history[i].renamePlayer(owner: id, to: profile.displayName) { changed = true }
    }
    if changed { save() }
  }

  private func load() {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: url.path) {
        data = try JSONDecoder().decode(SavedData.self, from: Data(contentsOf: url))
      }
    } catch {
      storageError =
        "Could not load saved matches. Your existing file has been kept. \(error.localizedDescription)"
    }
  }
  func wins(for game: PracticeEngine) -> [Int] {
    let opponent = game.name(1)
    let unnamed = game.settings.opponentName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    return (data.practiceHistory ?? []).reduce(into:[0,0]) { wins, entry in
      if game.settings.tourMatch || entry.kind == "Tour" {
        guard game.settings.tourMatch, entry.kind == "Tour",
              game.settings.soloEvent?.seasonID == entry.soloEvent?.seasonID else { return }
      }
      guard entry.opponent.caseInsensitiveCompare(opponent) == .orderedSame else { return }
      // Old anonymous "Opponent" entries have no reliable identity.
      if unnamed && entry.opponentModel != game.athleteModel(1) { return }
      wins[entry.won ? 0 : 1] += 1
    }
  }

  func avatarUpsetLosses(_ avatar: AthleteModel, owner: String) -> Int {
    guard owner == (self.owner ?? DemoProgressArchive.guest) else { return 0 }
    return (data.practiceHistory ?? []).count { $0.opponentModel == avatar && $0.avatarUpset == true }
  }

  func recordPractice(_ match: PracticeEngine, owner: String) throws -> Bool {
    guard owner == (self.owner ?? DemoProgressArchive.guest), let winner = match.scoring.winner,
          match.demo == nil, (!match.settings.tournament || match.settings.isCareer) else { return false }
    let id = match.coach.sessionID
    var entries = data.practiceHistory ?? []
    guard !entries.contains(where: { $0.id == id }) else { return false }
    let scoreboard = match.scoring.format == .tiebreak ? match.scoring.points : match.scoring.games
    let kind = match.settings.tourMatch ? "Tour" : match.settings.slamRound != nil ? GrandSlam.journalSource
      : match.settings.clubEncounter != nil ? "Career"
      : match.settings.pressureDay != nil ? "Daily challenge"
      : match.settings.local ? "Local human" : "Practice"
    let coaching = match.settings.local ? nil : CoachJournalStats(points: match.coach.records)
    let upset: Bool? = if winner == 0, let playerSTR = match.settings.avatarMatchPlayerSTR,
                         let avatarSTR = match.settings.botST, playerSTR < avatarSTR { true } else { nil }
    let playedAt = Date.now
    let displayScore = "\(scoreboard[0])–\(scoreboard[1])"
    var points = [0, 0]
    for record in match.coach.records where (0...1).contains(record.winner) { points[record.winner] += 1 }
    if (match.scoring.format == .tiebreak && match.settings.pressureDay == nil) || points == [0, 0] {
      points = scoreboard
    }
    let level = match.settings.local ? CupLevel.medium : CupLevel(match.settings.difficulty)
    let namedAvatar = AvatarBotProfile.roster.first { $0.avatar == match.settings.avatarBot && $0.level == level }?.avatar
    let strMatch = PlayedSTRMatch(id: id, playedAt: Int(playedAt.timeIntervalSince1970 * 1000),
      level: level,
      score: points, displayScore: displayScore, won: winner == 0, source: kind, name: String(match.name(1).prefix(60)),
      avatar: namedAvatar, rating: match.settings.local ? 4 : match.settings.botST,
      eventID: match.settings.tourMatch ? match.settings.soloEvent?.eventID : nil)
    entries.append(.init(id: id, playedAt: playedAt, opponent: match.name(1), opponentModel:match.athleteModel(1),
      avatarUpset: upset, strMatch: strMatch,
      score: displayScore, won: winner == 0, kind: kind, soloEvent: match.settings.soloEvent, coaching: coaching))
    if let storageError { throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: storageError]) }
    var next = data
    next.practiceHistory = entries
    try JSONEncoder().encode(next).write(to: url, options: .atomic)
    data = next
    return true
  }

  func syncSTRMatches(_ account: CoachAccountStore) async throws {
    guard let owner, account.identity?.userID == owner else { return }
    if let strSync {
      try await strSync.value
      return
    }
    let task = Task { try await uploadSTRMatches(account, owner: owner) }
    strSync = task
    defer { strSync = nil }
    try await task.value
  }

  private func uploadSTRMatches(_ account: CoachAccountStore, owner: String) async throws {
    struct Upload: Encodable { let matches: [PlayedSTRMatch] }
    struct Receipt: Decodable { let accepted: [UUID] }
    struct Features: Decodable { var tourJournal: Bool? }
    var tourEnabled = false
    while self.owner == owner, account.identity?.userID == owner {
      let synced = data.syncedSTRMatches ?? []
      let pending = (data.practiceHistory ?? []).compactMap { entry -> PlayedSTRMatch? in
        guard !synced.contains(entry.id) else { return nil }
        if let played = entry.strMatch { return played }
        guard entry.kind == "Practice" else { return nil }
        return PlayedSTRMatch.savedAvatar(id: entry.id, date: entry.playedAt, name: entry.opponent,
                                          model: entry.opponentModel, score: entry.score, won: entry.won)
      }
      // Drain older sources first. Leave Tour results queued on pre-pilot servers.
      let regular = pending.filter { $0.source != "Tour" }
      if regular.isEmpty && !pending.isEmpty && !tourEnabled {
        let features: Features = try await account.request("me",authenticated:true)
        guard features.tourJournal == true, self.owner == owner, account.identity?.userID == owner else { return }
        tourEnabled = true
      }
      let batch = Array((regular.isEmpty ? pending : regular).prefix(12))
      guard !batch.isEmpty else { return }
      let receipt: Receipt = try await account.request("me/match-results", method: "POST",
        body: JSONEncoder().encode(Upload(matches: batch)), authenticated: true)
      guard self.owner == owner, account.identity?.userID == owner else { return }
      let accepted = Set(receipt.accepted).intersection(batch.map(\.id))
      guard !accepted.isEmpty else { return }
      if let storageError { throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: storageError]) }
      var next = data
      next.syncedSTRMatches = (next.syncedSTRMatches ?? []).union(accepted)
      try JSONEncoder().encode(next).write(to: url, options: .atomic)
      data = next
    }
  }

  func save() {
    // Do not overwrite an unreadable archive until the user has recovered it.
    guard storageError == nil else { return }
    do { try JSONEncoder().encode(data).write(to: url, options: .atomic) } catch {
      storageError = "Could not save matches: \(error.localizedDescription)"
    }
  }
  func update(_ match: TennisMatch) {
    data.match = match
    data.history.removeAll { $0.id == match.id }
    if match.winner != nil { data.history.insert(match, at: 0) }
    save()
  }
  func edit(_ action: (inout TennisMatch) -> Void) {
    guard var match = data.match else { return }
    action(&match)
    update(match)
  }
}
