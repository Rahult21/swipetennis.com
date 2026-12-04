import Foundation

enum PracticeScoring: String, Codable, CaseIterable {
  case tennis = "Tennis"
  case tiebreak = "Tiebreak"

  var detail: String {
    self == .tennis
      ? "One set. 0, 15, 30, 40, deuce and advantage. First to six games, win by two. No automatic tiebreak."
      : "One tiebreak. First to seven points, win by two."
  }
}

enum PracticeAward: String, Codable { case point, game, set, tiebreak }

struct PracticeScore: Codable {
  let format: PracticeScoring
  private(set) var firstServer: Int
  private let oneGame: Bool?
  private let tiebreakTarget: Int?
  private var savedServeFromRight: Bool?
  private(set) var points = [0, 0]
  private(set) var games = [0, 0]
  private(set) var server: Int
  private(set) var winner: Int?
  private(set) var lastAward: PracticeAward = .point

  init(format: PracticeScoring, firstServer: Int = 1, oneGame: Bool = false, tiebreakTarget: Int? = nil) {
    self.tiebreakTarget = tiebreakTarget
    self.oneGame = oneGame ? true : nil
    self.format = format
    self.firstServer = firstServer == 0 ? 0 : 1
    server = self.firstServer
  }

  func pointLabel(_ side: Int) -> String {
    if format == .tiebreak { return String(points[side]) }
    if points.min()! >= 3, points[0] != points[1] {
      return points[side] > points[1 - side] ? "AD" : "40"
    }
    return ["0", "15", "30", "40"][min(3, points[side])]
  }

  var isMatchPoint: Bool {
    guard winner == nil else { return false }
    return (0...1).contains { side in
      var next = self
      next.award(side)
      return next.winner != nil
    }
  }

  var deuce: Bool { format == .tennis && points[0] == points[1] && points[0] >= 3 }
  var advantage: Int? {
    guard format == .tennis, points.min()! >= 3, points[0] != points[1] else { return nil }
    return points[0] > points[1] ? 0 : 1
  }
  var serveFromRight: Bool { savedServeFromRight ?? points.reduce(0, +).isMultiple(of: 2) }

  mutating func keepCurrentServe(from previous: PracticeScore) {
    server = previous.server
    savedServeFromRight = previous.serveFromRight
  }

  mutating func chooseOpeningServer(_ side: Int) {
    let rotation = format == .tiebreak ? TieBreak.server(first: 0, played: points.reduce(0, +))
      : games.reduce(0, +) % 2
    firstServer = rotation == 0 ? side : 1 - side
    server = side
  }

  mutating func award(_ side: Int) {
    guard winner == nil else { return }
    savedServeFromRight = nil
    points[side] += 1
    lastAward = .point
    if format == .tiebreak {
      if points[side] >= (tiebreakTarget ?? 7) && points[side] - points[1 - side] >= 2 {
        winner = side
        lastAward = .tiebreak
      } else {
        server = TieBreak.server(first: firstServer, played: points.reduce(0, +))
      }
      return
    }
    guard points[side] >= 4 && points[side] - points[1 - side] >= 2 else { return }
    games[side] += 1
    points = [0, 0]
    lastAward = .game
    if oneGame == true {
      winner = side
    } else if games[side] >= 6 && games[side] - games[1 - side] >= 2 {
      winner = side
      lastAward = .set
    } else {
      server = 1 - server
    }
  }
}

extension PracticeEngine {
  var scoreSummary: String {
    if scoring.format == .tiebreak {
      return "\(name(0)) \(scoring.points[0]) · \(name(1)) \(scoring.points[1]) points"
    }
    return "Games: \(name(0)) \(scoring.games[0]) · \(name(1)) \(scoring.games[1])"
  }

  var scoreSituation: String {
    if let winner = scoring.winner { return "\(name(winner)) won the \(scoring.lastAward.rawValue)." }
    if scoring.deuce { return "Deuce" }
    if let side = scoring.advantage { return "Advantage: \(name(side))" }
    return "\(name(scoring.server)) serving · \(scoring.serveFromRight ? "Deuce" : "Ad") court"
  }

  var scoreAnnouncement: String {
    let points = scoring.format == .tennis && scoring.winner == nil
      ? " Points: \(name(0)) \(scoring.pointLabel(0)), \(name(1)) \(scoring.pointLabel(1))." : ""
    return "\(feedback.title) \(scoreSummary).\(points)"
  }
}

/// Keep the spoken call in the order of service, including tiebreak rotations.
struct CourtScoreCall: Equatable {
  let server: Int
  let words: [String]
  let gameScore: Bool
  let numeric: Bool
  let deuce: Bool

  init(_ score: PracticeScore) {
    server = score.server
    let gameScore = score.format == .tennis && (score.lastAward == .game || score.lastAward == .set)
    self.gameScore = gameScore
    numeric = gameScore || score.format == .tiebreak
    deuce = score.deuce
    words = (0...1).map { side in
      if score.format == .tiebreak { return Self.number(score.points[side]) }
      if gameScore { return Self.number(score.games[side]) }
      if score.advantage == side { return "advantage" }
      return ["love", "fifteen", "thirty", "forty"][min(3, score.points[side])]
    }
  }

  var order: [Int] { [server, 1 - server] }

  var recording: RefereeCall? {
    if words == ["love", "love"] { return .loveAll }
    if numeric && words.contains("one") && words.contains("love") { return .oneLove }
    return nil
  }

  var unnamed: String {
    if deuce { return "Deuce." }
    if let advantage = words.firstIndex(of: "advantage") {
      return advantage == server ? "Advantage, server." : "Advantage, receiver."
    }
    let prefix = gameScore ? "Games. " : ""
    if recording == .loveAll { return prefix + "Love all." }
    if recording == .oneLove { return prefix + "One-love." }
    return prefix + (words[0] == words[1] ? "\(words[server]) all." : "\(words[server]), \(words[1 - server]).")
  }

  private static func number(_ count: Int) -> String {
    let words = ["love", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
    return words.indices.contains(count) ? words[count] : String(count)
  }
}
