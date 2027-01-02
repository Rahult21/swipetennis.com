import Foundation
import OSLog
import SwiftUI

struct ClubSummary: Decodable, Identifiable {
  let id, name, city, state, country, visibility: String
  let adminID: String?
  let activity: Int?
  var location: String { [city, state, country].filter { !$0.isEmpty }.joined(separator: ", ") }
}

struct ClubPerson: Decodable, Identifiable {
  let id, name: String
  var rank: Double?
  var canAdmin: Bool?
}

struct ClubRecord: Decodable, Identifiable {
  let id, name: String
  let wins, losses, matches: Int
  var record: String { "\(wins)–\(losses) · \(matches) matches" }
  var percentage: String { (Double(wins) / Double(max(1, matches))).formatted(.percent.precision(.fractionLength(0...1))) }
}

struct ClubDraw: Decodable, Identifiable {
  let code, title, kind, status: String
  let hostID, opponentID: String?
  let createdAt, startedAt: Double?
  let enrolled: Bool
  var id: String { code }
}

struct ClubChallenge: Decodable, Identifiable {
  let code, clubName, clubID, title, challenger: String
  var id: String { code }
}

struct ClubHistory: Decodable {
  struct Match: Decodable, Identifiable, Equatable {
    let id, code, matchID, title, kind, status, drawStatus, name0, name1: String
    let player0, player1, reason: String?
    let score0, score1, bot0, bot1: Int
    let completedAt: Double?
    let rematchAllowed: Bool?
    var allowsRematch: Bool { rematchAllowed ?? (kind == "challenge" || matchID.hasPrefix("round-")) }
    var ongoing: Bool { completedAt == nil && drawStatus == "playing" }
    var played: Bool { reason == "played" }
    var vs: String { name0 + " vs " + name1 }
    var result: String {
      if !played && drawStatus == "abandoned" { return "Abandoned due to rain" }
      switch reason {
      case "simulated": return "\(score0)–\(score1) · Simulated"
      case "forfeit": return "Forfeit"
      case "disconnect": return "Disconnected"
      case "played": return "\(score0)–\(score1)"
      default: return status == "live" && ongoing ? "On court" : (ongoing ? "Awaiting play" : drawStatus.capitalized)
      }
    }
    func opponent(of id: String?) -> String? {
      guard let id, played, bot0 == 0, bot1 == 0 else { return nil }
      if id == player0 { return player1 }
      return id == player1 ? player0 : nil
    }
  }
  var matches: [Match] = []
  var more = false
}

struct ClubBoard: Decodable {
  struct Rivalry: Decodable, Identifiable {
    let leftID, rightID: String
    let leftWins, matches: Int
    var id: String { leftID + "/" + rightID }
  }
  struct Recap: Decodable {
    struct Match: Decodable {
      let ids: [String]?
      let completedAt: Double?
      let players: [String]
      let score: [Int]
      let winner: Int
      let upset: Double?
      var summary: String {
        players.joined(separator: " vs ") + " · " + score.map(String.init).joined(separator: "–")
      }
    }
    struct Player: Decodable { let name: String; let upsetWins: Int }
    let week: Double
    let biggest, closest, firstWin, tied: Match?
    let player: Player?
  }
  let wins, ratio: [ClubRecord]
  let head: [Rivalry]
  let season: Double
  let seasons: [Double]
  let minimumMatches: Int
  let recap: Recap
}

struct ClubDetails: Decodable {
  let club: ClubSummary
  let members, requests: [ClubPerson]
  let draws: [ClubDraw]
  let board: ClubBoard
  let history: ClubHistory
  let liveMatches: [ClubHistory.Match]?
}

struct ClubDirectory: Decodable {
  var clubs: [ClubSummary] = []
  var invitations: [ClubSummary] = []
  var requests: [String] = []
  var challenges: [ClubChallenge] = []
  struct Reminder: Decodable, Identifiable {
    let clubID: String
    let starts: Double
    var id: String { clubID }
  }
  struct Fixture: Decodable, Identifiable {
    let night,clubID,proposer:String
    let slot,accepted:Int
    let starts:Double
    var id:String { night + "-" + String(slot) }
  }
  var fixtures:[Fixture]?
  var reminders: [Reminder]?
  var hasAlerts: Bool?
  var scheduled: [ClubPlan]?
}

struct ClubInvitationPreview: Decodable {
  enum Status: String, Decodable { case pending, member, accepted, declined, requested }
  let club: ClubSummary
  let memberCount: Int
  let adminName: String
  let group: Bool?
  let publicLink: Bool?
  let expiresAt: Double
  let status: Status
}

@MainActor final class ClubStore: ObservableObject {
  @Published private(set) var directory = ClubDirectory()
  @Published var pendingInvitation: ClubInviteLink?
  private var refreshID = UUID()
  private var owner: String?

  func refresh(_ account: CoachAccountStore) async throws {
    let current = account.identity?.userID
    if owner != current {
      directory = ClubDirectory()
      owner = current
    }
    guard let current else { return }
    let request = UUID()
    refreshID = request
    let next: ClubDirectory = try await account.request("clubs", authenticated: true)
    guard current == account.identity?.userID, current == owner, refreshID == request, !Task.isCancelled else { return }
    let requestDelivery = next.hasAlerts == true && directory.hasAlerts != true
    directory = next
    if requestDelivery { await ClubAlertDelegate.requestDelivery() }
  }
}

extension CoachAccountStore {
  func clubWrite<T: Decodable>(_ path: String, _ fields: [String: Any]) async throws -> T {
    try await request(path, method: "POST", body: JSONSerialization.data(withJSONObject: fields), authenticated: true)
  }
}

/// Send only the stage and a random identifier when the account opts in.
@MainActor enum ClubInvitePilot {
  private static let logger = Logger(subsystem:"com.swipetennis.app",category:"ClubInvitePilot")
  private static var trace: ClubInviteTrace?

  static func opened() {
    let next = ClubInviteTrace()
    trace = next
    log(next)
  }
  static func cancel() { trace = nil }
  static func record(_ stage: ClubInviteTrace.Stage, clubID: String? = nil, code: String? = nil) {
    guard trace?.record(stage,clubID:clubID,code:code) == true, let updated = trace else { return }
    log(updated)
    if stage == .saved { cancel() }
  }
  private static func log(_ trace: ClubInviteTrace) {
    if trace.stage == .authenticated { PilotLog.shared.record("opened",trace.id) }
    PilotLog.shared.record(String(describing:trace.stage),trace.id)
    logger.info("Invite \(trace.id.uuidString,privacy:.public) \(String(describing:trace.stage),privacy:.public)")
  }
}

struct ClubPlan: Decodable, Identifiable {
  let id, clubID, clubName, opponent, opponentName, proposer, surface: String
  let startsAt: Double
  let accepted: Int
  var date: Date { Date(timeIntervalSince1970: startsAt / 1000) }
  var needsReply: Bool { accepted == 0 && proposer == opponent }
  var ready: Bool { accepted == 1 && (-1800...600).contains(date.timeIntervalSinceNow) }
}

extension CoachAccountStore {
  func series(club: String, left: String, right: String, period: String = "all", offset: Int = 0) async throws -> ClubSeries {
    var query = URLComponents()
    query.queryItems = [URLQueryItem(name:"left",value:left), URLQueryItem(name:"right",value:right),
                        URLQueryItem(name:"period",value:period), URLQueryItem(name:"offset",value:String(offset))]
    return try await request("clubs/\(club)/rivalry?" + (query.percentEncodedQuery ?? ""), authenticated:true)
  }
}
