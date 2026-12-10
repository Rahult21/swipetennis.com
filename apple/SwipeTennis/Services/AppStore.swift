import SwiftUI

struct PracticeJournalEntry: Codable, Identifiable {
  let id: UUID
  let playedAt: Date
  let opponent: String
  var opponentModel: AthleteModel?
  var avatarUpset: Bool?
  let score: String
  let won: Bool
  let kind: String
  let coaching: CoachJournalStats?
}

struct SavedData: Codable {
  var match: TennisMatch?
  var history: [TennisMatch] = []
  var practiceHistory: [PracticeJournalEntry]?
  var player: TennisPlayer?
  var practice: PracticeSettings = .init()
}
@MainActor final class AppStore: ObservableObject {
  @Published var data = SavedData()
  @Published var storageError: String?
  private let directory: URL
  private var url: URL
  private var owner: String?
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

  func recordPractice(_ match: PracticeEngine, owner: String) throws {
    guard owner == (self.owner ?? DemoProgressArchive.guest), let winner = match.scoring.winner,
          match.demo == nil, !match.settings.tournament else { return }
    let id = match.coach.sessionID
    var entries = data.practiceHistory ?? []
    guard !entries.contains(where: { $0.id == id }) else { return }
    let scoreboard = match.scoring.format == .tiebreak ? match.scoring.points : match.scoring.games
    let kind = match.settings.clubEncounter != nil ? "Career" : match.settings.pressureDay != nil ? "Daily challenge" : "Practice"
    let coaching = match.settings.local ? nil : CoachJournalStats(points: match.coach.records)
    let upset: Bool? = if winner == 0, let playerSTR = match.settings.avatarMatchPlayerSTR,
                         let avatarSTR = match.settings.botST, playerSTR < avatarSTR { true } else { nil }
    entries.append(.init(id: id, playedAt: .now, opponent: match.name(1), opponentModel:match.athleteModel(1),
      avatarUpset: upset,
      score: "\(scoreboard[0])–\(scoreboard[1])", won: winner == 0, kind: kind, coaching: coaching))
    if let storageError { throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: storageError]) }
    var next = data
    next.practiceHistory = entries
    try JSONEncoder().encode(next).write(to: url, options: .atomic)
    data = next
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
