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
  // Match the single-name bot on the scoreboard only. Profiles and saved
  // match records keep the original display names.
  func scoreboardName(_ side: Int) -> String {
    let full = name(side)
    guard side == 0, !settings.local else { return full }
    // Cup bots carry a disclosure suffix. It isn't part of their name.
    var rival = settings.opponentName.trimmingCharacters(in: .whitespacesAndNewlines)
    let suffix = " · AI"
    if rival.hasSuffix(suffix) { rival.removeLast(suffix.count) }
    guard !rival.isEmpty, !rival.contains(where: { $0.isWhitespace }) else { return full }
    if let first = settings.scoreboardFirstName, !first.isEmpty,
       full == first || full.hasPrefix(first + " ") { return first }
    return String(full.prefix { !$0.isWhitespace })
  }

  var scoreboardNames: [String] { [scoreboardName(0), name(1)] }

  var scoreSummary: String {
    if scoring.format == .tiebreak {
      return "\(scoreboardName(0)) \(scoring.points[0]) · \(scoreboardName(1)) \(scoring.points[1]) points"
    }
    return "Games: \(scoreboardName(0)) \(scoring.games[0]) · \(scoreboardName(1)) \(scoring.games[1])"
  }

  var scoreSituation: String {
    if let winner = scoring.winner { return "\(scoreboardName(winner)) won the \(scoring.lastAward.rawValue)." }
    if scoring.deuce { return "Deuce" }
    if let side = scoring.advantage { return "Advantage: \(scoreboardName(side))" }
    return "\(scoreboardName(scoring.server)) serving · \(scoring.serveFromRight ? "Deuce" : "Ad") court"
  }

  var scoreAnnouncement: String {
    let points = scoring.format == .tennis && scoring.winner == nil
      ? " Points: \(scoreboardName(0)) \(scoring.pointLabel(0)), \(scoreboardName(1)) \(scoring.pointLabel(1))." : ""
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
  let finishCue: String?

  init(_ score: PracticeScore) {
    server = score.server
    let gameScore = score.format == .tennis && (score.lastAward == .game || score.lastAward == .set)
    self.gameScore = gameScore
    numeric = gameScore || score.format == .tiebreak
    deuce = score.deuce
    if score.winner != nil {
      switch score.lastAward {
      case .set: finishCue = "umpire-match-set"
      case .game: finishCue = "umpire-match-game"
      case .tiebreak: finishCue = "umpire-match-tiebreak-end"
      case .point: finishCue = nil
      }
    } else { finishCue = nil }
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

/// All score tokens resolve to the same bundled umpire. Even a win-by-two
/// tiebreak that exceeds the recorded numbers never enters system speech.
enum ScoreAudio {
  static let numericClipsFolder = "NumericScores"
  private static let units = ["zero", "one", "two", "three", "four", "five",
                              "six", "seven", "eight", "nine", "ten"]
  private static let scales = ["", "thousand", "million", "billion", "trillion",
                               "quadrillion", "quintillion"]

  static func number(_ value: Int) -> [String] {
    if value == 0 { return ["umpire-love"] }
    var remaining = value, group = 0
    var result = [String]()
    while remaining > 0 {
      var n = remaining % 1000
      var part = [String]()
      if n >= 100 {
        part += ["Count-" + units[n / 100], "Count-hundred"]
        n %= 100
      }
      if n >= 20 {
        part.append("Count-\(n / 10 * 10)")
        n %= 10
      }
      if n > 0 { part.append("Count-" + (n <= 10 ? units[n] : String(n))) }
      if group > 0 && !part.isEmpty { part.append("Count-" + scales[group]) }
      result = part + result
      remaining /= 1000
      group += 1
    }
    return result
  }

  static func word(_ word: String) -> [String] {
    switch word {
    case "fifteen": return ["Count-15"]
    case "thirty": return ["Count-30"]
    case "forty": return ["Count-40"]
    case "love", "advantage": return ["umpire-" + word]
    default: return number(Int(word) ?? units.firstIndex(of:word) ?? 0)
    }
  }

  static func player(_ side: Int) -> String { side == 0 ? "umpire-player-one" : "umpire-player-two" }

  static func numericScore(_ first: Int, _ second: Int) -> [String] {
    if (0...12).contains(first) && (0...12).contains(second) { return ["score-\(first)-\(second)"] }
    return number(first) + (first == second ? ["umpire-all"] : number(second))
  }

  static func score(_ call: CourtScoreCall) -> [String] {
    let prefix = call.gameScore ? ["umpire-games"] : []
    if let recording = call.recording { return prefix + [recording.rawValue] }
    if call.deuce { return ["umpire-deuce"] }
    if let side = call.words.firstIndex(of:"advantage") {
      return [side == call.server ? "umpire-advantage-server" : "umpire-advantage-receiver"]
    }
    let first = call.words[call.server], second = call.words[1-call.server]
    if call.numeric {
      // Numeric calls spell zero as "love" and the other single digits as words.
      let a = Int(first) ?? units.firstIndex(of:first) ?? 0
      let b = Int(second) ?? units.firstIndex(of:second) ?? 0
      return prefix + numericScore(a,b)
    }
    return ["umpire-\(first)-\(first == second ? "all" : second)"]
  }

  static func manual(_ match: TennisMatch) -> [String] {
    if let winner = match.winner { return [player(winner), "umpire-won-match"] }
    if let tie = match.tiebreak {
      let a = tie.points[0], b = tie.points[1]
      let score = numericScore(a,b)
      return score + (tie.isMatch ? ["umpire-match-tiebreak"] : match.pointOpportunity.map {
        [player($0.side), "umpire-" + $0.call]
      } ?? ["umpire-set-tiebreak"])
    }
    let p = match.points
    if p[0] == p[1] && p[0] >= 3 { return ["umpire-deuce"] }
    let score: [String]
    if p[0] >= 3 && p[1] >= 3 {
      let leader = p[0] > p[1] ? 0 : 1
      score = [leader == match.server ? "umpire-advantage-server" : "umpire-advantage-receiver"]
    } else {
      let words = ["love","fifteen","thirty","forty"]
      score = ["umpire-\(words[p[0]])-\(p[0] == p[1] ? "all" : words[p[1]])"]
    }
    if let next = match.pointOpportunity { return score + [player(next.side), "umpire-" + next.call] }
    return score + ["umpire-set"] + number(match.sets.count+1)
      + [match.serveAttempt == 1 ? "umpire-first-serve" : "umpire-second-serve"]
  }
}
