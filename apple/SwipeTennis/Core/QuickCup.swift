import Foundation

struct AvatarSTRProgress: Codable, Equatable {
  static let requiredPerLevel = 2
  var easy = 0
  var medium = 0
  var hard = 0

  var remaining: Int {
    CupLevel.allCases.reduce(0) { $0 + remaining(for: $1) }
  }

  func remaining(for level: CupLevel) -> Int {
    Self.requiredPerLevel - max(0, min(Self.requiredPerLevel, self[level]))
  }

  subscript(level: CupLevel) -> Int {
    switch level {
    case .easy: easy
    case .medium: medium
    case .hard: hard
    }
  }
}

struct STRating: Codable, Equatable {
  static let tentativeMatchCount = 5
  static let minimumOpponents = 3
  var points: Double = 4
  var humanMatches: Int = 0
  var wins: Int = 0
  var clubTitles: Int?
  var verifiedOpponents: Int?
  var beatHardBot: Bool?
  var avatarMatches: AvatarSTRProgress?
  var tentative: Bool {
    if let avatarMatches {
      return avatarMatches.remaining > 0
    }
    guard let verifiedOpponents else { return humanMatches < 3 }
    return humanMatches < Self.tentativeMatchCount || verifiedOpponents < Self.minimumOpponents
  }
  var label: String { Self.label(points, tentative: tentative) }
  static func label(_ points: Double, tentative: Bool) -> String {
    let number = points.formatted(.number.precision(.fractionLength(0...2)))
    return "STR \(number)\(tentative ? "t" : "")"
  }
}
struct PlayedSTRMatch: Codable {
  let id: UUID
  let playedAt: Int
  let level: CupLevel
  let score: [Int]
  let displayScore: String
  let won: Bool
  let source: String
  let name: String
  var avatar: AthleteModel?
  var rating: Double?
  var eventID: String?

  static func savedAvatar(id: UUID, date: Date, name: String, model: AthleteModel?,
                          score: String, won: Bool) -> Self? {
    guard let model, let profile = AvatarBotProfile.roster.first(where: { $0.avatar == model }),
          name == model.displayName else { return nil }
    let points = score.split(separator: "–").compactMap { Int($0) }
    guard points.count == 2, let high = points.max(), let low = points.min(), low >= 0,
          won == (points[0] > points[1]) else { return nil }
    guard (high == 7 && low <= 5) || (high > 7 && high - low == 2) else { return nil }
    return Self(id: id, playedAt: Int(date.timeIntervalSince1970 * 1000), level: profile.level, score: points,
                displayScore: score, won: won, source: "Practice", name: name, avatar: model)
  }
}

struct STRatingChange: Codable {
  let userID: String
  let before: Double
  let after: Double
  let humanMatches: Int
  let tentative: Bool
  var beforeTentative: Bool?
  var summary: String {
    // Old receipts used five matches; new receipts include their historical state.
    "\(STRating.label(before, tentative: beforeTentative ?? (humanMatches <= 5))) → \(STRating.label(after, tentative: tentative))"
  }
}

enum CupLevel: String, Codable, CaseIterable, Identifiable {
  case easy, medium, hard
  var id: String { rawValue }
  var title: String { rawValue.capitalized }
  var startingBotSTR: Double { self == .easy ? 3 : self == .medium ? 5.4 : 7.5 }
  var difficulty: Difficulty { self == .easy ? .easy : self == .medium ? .medium : .tough }
  init(_ difficulty: Difficulty) { self = difficulty == .easy ? .easy : difficulty == .medium ? .medium : .hard }
}
enum CupFormat: String, Codable, CaseIterable {
  case elimination, roundRobin
  var title: String { self == .elimination ? "Elimination" : "Round Robin" }
  var explanation: String {
    switch self {
    case .elimination: "Semifinal winners play for the title. The other two play for third place."
    case .roundRobin: "Everyone plays everyone once. The top two play for the title and the other two play for third place."
    }
  }
}

struct CupStanding: Codable, Identifiable {
  let id: String
  let wins, losses, differential: Int
}

extension BotStyle {
  init(cupKey: String?) {
    switch cupKey {
    case "aggressive": self = .aggressive
    case "volley": self = .volley
    case "allcourt": self = .allcourt
    case "retriever": self = .retriever
    default: self = .baseline
    }
  }
}

struct CupBotProfile: Decodable {
  let level: CupLevel
  let style: String
  let rating: Double
  let capabilities: BotCapabilities
}

struct AvatarBotProfile: Equatable, Codable {
  let avatar: AthleteModel
  let level: CupLevel
  let target: Double
  let rating: Double?
  let capabilities: BotCapabilities

  var label: String {
    let number = (rating ?? target).formatted(.number.precision(.fractionLength(1...2)))
    return rating == nil ? "Target STR \(number)" : "STR \(number)"
  }

  func apply(to settings: inout PracticeSettings) {
    settings.avatarBot = avatar
    settings.difficulty = level.difficulty
    settings.style = avatar.playStyle.baseStyle
    settings.opponentSpecialty = avatar.playStyle
    settings.botST = rating ?? target
    settings.botCapabilities = capabilities
  }

  func applyingUpsetLosses(_ count: Int) -> Self {
    guard count > 0 else { return self }
    let adjustment = min(0.06, 0.15 * (1 - pow(0.90, Double(count))))
    let adjusted = BotCapabilities(
      revision: capabilities.revision,
      run: min(1.20, capabilities.run + adjustment),
      pace: min(1.15, capabilities.pace + 0.5 * adjustment),
      reaction: max(0.75, capabilities.reaction - 1.5 * adjustment),
      error: max(0.60, capabilities.error - 2 * adjustment),
      risk: capabilities.risk
    )
    return Self(avatar: avatar, level: level, target: target, rating: rating, capabilities: adjusted)
  }

  static let roster: [Self] = [
    seed(.remy, .easy, 3.0, run: 1.00, reaction: 1.00, error: 1.00, pace: 0.95, risk: 0.86),
    seed(.ellis, .easy, 3.3, run: 1.02, reaction: 0.97, error: 0.98, pace: 0.95, risk: 0.91),
    seed(.anton, .easy, 3.6, run: 1.04, reaction: 0.94, error: 0.95, pace: 0.97, risk: 0.94),
    seed(.midnightBlue, .easy, 3.9, run: 1.05, reaction: 0.91, error: 0.92, pace: 0.98, risk: 1.00),
    seed(.luca, .medium, 5.0, run: 1.04, reaction: 1.00, error: 0.99, pace: 0.98, risk: 0.86),
    seed(.tomas, .medium, 5.4, run: 1.01, reaction: 0.96, error: 0.96, pace: 1.00, risk: 0.94),
    seed(.emil, .medium, 5.8, run: 1.02, reaction: 0.92, error: 0.93, pace: 1.04, risk: 1.02),
    seed(.ilan, .medium, 6.3, run: 1.04, reaction: 0.88, error: 0.88, pace: 1.04, risk: 1.08),
    seed(.man, .hard, 7.6, run: 1.09, reaction: 0.89, error: 0.72, pace: 1.05, risk: 0.96),
    seed(.nico, .hard, 7.9, run: 1.09, reaction: 0.86, error: 0.76, pace: 1.07, risk: 1.04),
    seed(.finn, .hard, 8.2, run: 1.11, reaction: 0.81, error: 0.77, pace: 1.10, risk: 1.14),
    seed(.raul, .hard, 8.5, run: 1.12, reaction: 0.76, error: 0.72, pace: 1.11, risk: 1.17),
    seed(.woman, .easy, 3.0, run: 1.00, reaction: 1.00, error: 1.00, pace: 0.95, risk: 0.86),
    seed(.sylvie, .easy, 3.3, run: 1.02, reaction: 0.97, error: 0.98, pace: 0.95, risk: 0.91),
    seed(.mara, .easy, 3.6, run: 1.04, reaction: 0.94, error: 0.95, pace: 0.97, risk: 0.94),
    seed(.bea, .easy, 3.9, run: 1.05, reaction: 0.91, error: 0.92, pace: 0.98, risk: 0.94),
    seed(.zuri, .medium, 5.0, run: 1.04, reaction: 1.00, error: 0.99, pace: 0.98, risk: 0.86),
    seed(.etta, .medium, 5.4, run: 1.01, reaction: 0.96, error: 0.88, pace: 1.00, risk: 0.94),
    seed(.faye, .medium, 5.8, run: 1.02, reaction: 0.92, error: 0.93, pace: 1.04, risk: 1.02),
    seed(.lina, .medium, 6.3, run: 1.04, reaction: 0.88, error: 0.89, pace: 1.04, risk: 1.05),
    seed(.iconPlayer, .hard, 7.6, run: 1.07, reaction: 0.86, error: 0.73, pace: 1.03, risk: 1.03),
    seed(.tessa, .hard, 7.9, run: 1.09, reaction: 0.85, error: 0.78, pace: 1.10, risk: 1.13),
    seed(.sara, .hard, 8.5, run: 1.12, reaction: 0.75, error: 0.68, pace: 1.07, risk: 1.09)
  ]

  static func suggestedOpponents(for level: CupLevel, excluding player: AthleteModel) -> [AthleteModel] {
    roster.filter { $0.level == level && $0.avatar != player }
      .sorted { $0.target < $1.target }.prefix(2).map(\.avatar)
  }

  static func profiles(using live: [Self]) -> [Self] {
    roster.map { seed in live.first { $0.avatar == seed.avatar && $0.level == seed.level } ?? seed }
  }

  private static func seed(_ avatar: AthleteModel, _ level: CupLevel, _ target: Double, run: Double,
                           reaction: Double, error: Double, pace: Double, risk: Double) -> Self {
    Self(avatar: avatar, level: level, target: target, rating: nil,
         capabilities: .init(revision: 1, run: run, pace: pace, reaction: reaction, error: error, risk: risk))
  }
}

struct CupPlayer: Codable, Identifiable {
  let id: String
  let name: String
  let kind: String
  let ready: Bool
  var level: CupLevel?
  var botST: Double?
  var currentBotST: Double?
  var capabilities: BotCapabilities?
  var style: String?
  var stRating: STRating?
  var avatar: String?
  var avatarBot: AvatarBotProfile?
  var isBot: Bool { kind == "bot" }
  func botLabel(defaultLevel: CupLevel) -> String {
    if let avatarBot { return avatarBot.label + " · " + avatarBot.level.title + " AI" }
    let tier = level ?? defaultLevel
    let rating = currentBotST ?? botST ?? tier.startingBotSTR
    return "STR " + rating.formatted(.number.precision(.fractionLength(1...2))) + " · " + tier.title + " AI"
  }
  var botStyle: BotStyle { BotStyle(cupKey: style) }
}
struct CupMatch: Codable, Identifiable {
  let id: String
  let playerIDs: [String]
  let authorityID: String?
  let status: String
  let score: [Int]
  let winnerID: String?
  let reason: String?
  var completedAt: Double?
  var rematchRequestedBy: String?
  var ratingChanges: [STRatingChange]?
  static func title(for id: String) -> String {
    if id == "final" { return "Final" }
    if id == "bronze" { return "Third-place match" }
    if id.hasPrefix("round-") {
      let pieces = id.split(separator: "-")
      if pieces.count == 3 { return "Round \(pieces[1]) · Match \(pieces[2])" }
    }
    return (id.hasPrefix("quarter-") ? "Quarterfinal " : "Semifinal ") + id.suffix(1)
  }
  var title: String { Self.title(for: id) }
  var complete: Bool { status == "complete" }
}
struct QuickCup: Codable, Identifiable {
  let code: String
  let title: String
  var size: Int?
  var division: String?
  var adaptive: Bool?
  var rankedAvatar: Bool?
  var eventWeek: Double?
  var clubID: String?
  var format: CupFormat?
  var standings: [CupStanding]?
  var podium: [String]?
  var capacity: Int { size ?? 4 }
  let hostID: String
  let status: String
  let level: CupLevel
  let surface: String
  let createdAt: Double
  let expiresAt: Double
  let participants: [CupPlayer]
  let matches: [CupMatch]
  let championID: String?
  let version: Int
  var id: String { code }
  var inviteURL: URL { URL(string: "https://swipetennis.com/cup/\(code)")! }
  var isLobby: Bool { status == "lobby" }
  var isClosed: Bool { ["complete", "cancelled", "expired", "abandoned"].contains(status) }
  var allowsRematches: Bool { capacity == 2 || format == .roundRobin }
  var closureMessage: String {
    status == "abandoned" ? "Tournament abandoned due to rain." : "This cup has \(status)."
  }
  var surfaceValue: CourtSurface { surface == "grass" ? .grass : surface == "clay" ? .clay : .hard }
  func player(_ id: String?) -> CupPlayer? { participants.first { $0.id == id } }
  func avatar(for player: CupPlayer) -> AthleteModel? {
    if let profile = player.avatarBot { return profile.avatar }
    if !player.isBot { return player.avatar.flatMap(AthleteModel.init(rawValue:)) }
    let candidates = AthleteModel.allCases.filter { $0.playStyle.baseStyle == player.botStyle }
    guard !candidates.isEmpty else { return nil }
    let index = player.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % candidates.count }
    return candidates[index]
  }
  func nextMatch(for userID: String) -> CupMatch? {
    guard status == "playing" else { return nil }
    return matches.first { !$0.complete && $0.playerIDs.contains(userID) }
  }
  func engine(for match: CupMatch) -> PracticeEngine {
    let near = player(match.playerIDs.first), far = player(match.playerIDs.last)
    var settings = PracticeSettings(local: far?.isBot == false, difficulty: (far?.level ?? level).difficulty,
      style: far?.botStyle ?? .baseline, surface: surfaceValue, allCourtTraining: false,
      scoring: .tiebreak, playerName: near?.name ?? "Player", opponentName: far?.name ?? "Opponent")
    settings.rallyRatings = RallyRatings(near: near?.stRating?.points, far: far?.stRating?.points)
    if let far, far.isBot { settings.botST = far.botST ?? (far.level ?? level).startingBotSTR }
    settings.botCapabilities = far?.capabilities
    far?.avatarBot?.apply(to: &settings)
    settings.tournament = true
    return PracticeEngine(settings: settings)
  }
  static func inviteCode(from text: String) -> String? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let candidate: String
    if let url = URL(string: text), url.scheme != nil {
      if url.scheme == "swipetennis", url.host == "cup" { candidate = url.lastPathComponent }
      else if url.scheme == "https", url.host == "swipetennis.com", url.pathComponents.count == 3,
        url.pathComponents[1] == "cup" { candidate = url.lastPathComponent }
      else { return nil }
    } else { candidate = text }
    let normalized = candidate.uppercased()
    return normalized.range(of: "^[A-HJ-NP-Z2-9]{8}$", options: .regularExpression) == nil ? nil : normalized
  }
}

/// An invitation pilot spans only this app session. Never store the invitation itself.
/// The anonymous log contains only a fresh trace ID and stage names. The OS timestamps it.
struct ClubInviteTrace {
  enum Stage: Int, CaseIterable { case opened, authenticated, joined, challenged, ready, firstPoint, saved }
  let id = UUID()
  private(set) var stage = Stage.opened
  private var club: String?
  private var room: String?

  mutating func record(_ next: Stage, clubID: String? = nil, code: String? = nil) -> Bool {
    guard next.rawValue == stage.rawValue + 1 else { return false }
    switch next {
    case .opened: return false
    case .authenticated: break
    case .joined:
      guard let clubID else { return false }
      club = clubID
    case .challenged:
      guard club == clubID, let code else { return false }
      room = code
    case .ready, .firstPoint, .saved:
      guard room == code else { return false }
    }
    stage = next
    return true
  }
}

struct ClubInviteLink: Identifiable, Equatable {
  let token: String
  var id: String { token }
  var shareURL: URL { URL(string: "https://swipetennis.com/club/invite/\(token)")! }

  init?(token: String) {
    guard token.utf8.count == 64,
      token.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
    self.token = token
  }

  init?(url: URL) {
    let path = url.pathComponents
    guard url.user == nil, url.password == nil, url.port == nil else { return nil }
    switch (url.scheme?.lowercased(), url.host?.lowercased()) {
    case ("https", "swipetennis.com"):
      guard path.count == 4, path[1] == "club", path[2] == "invite" else { return nil }
    case ("swipetennis", "club"):
      guard path.count == 3, path[1] == "invite" else { return nil }
    default: return nil
    }
    self.init(token: url.lastPathComponent)
  }
}

// A small typed command preserves the same gesture epochs used by local play.
// The room assigns the side; clients can never choose their opponent's side.
struct CupInput: Codable {
  static let tossCapability = "canChooseOpeningServe"
  var avatar: AthleteModel?
  var tourAvatar: AthleteModel?
  var gestureFirstServe: Bool?
  var kind: String
  var point: Vec?
  var shot: ShotKind?
  var shotEpoch: Int?
  var movementEpoch: Int?
  var tossID: UUID?
  var shotDistance: Double?
  var displayedLanding: Vec?
  var seenFlightElapsed: Double?
  var runPace: Double?
  var speed: ServeLevel?
  var spin: ServeLevel?
  var finished: Bool?
  init(kind: String, point: Vec? = nil, shot: ShotKind? = nil, shotEpoch: Int? = nil,
    movementEpoch: Int? = nil, speed: ServeLevel? = nil, spin: ServeLevel? = nil, finished: Bool? = nil) {
    self.kind = kind; self.point = point; self.shot = shot; self.shotEpoch = shotEpoch
    self.movementEpoch = movementEpoch; self.speed = speed; self.spin = spin; self.finished = finished
  }
  init(_ action: PracticeGestureAction, shotEpoch: Int?, movementEpoch: Int?, runPace: Double? = nil, shotDistance: Double? = nil) {
    self.init(kind: "", shotEpoch: shotEpoch, movementEpoch: movementEpoch)
    self.runPace = runPace
    switch action {
    case .position(let p): kind = "position"; point = p
    case .move(let p): kind = "move"; point = p
    case .aim(let p): kind = "aim"; point = p
    case .shot(let s): kind = "shot"; shot = s; self.shotDistance = shotDistance
    case .guidedMove(let guide): kind = guide == .receive ? "receive" : guide == .recover ? "recover" : "approach"
    case .courtTap(let p): kind = "tap"; point = p
    case .run(let p): kind = "run"; point = p
    case .shotSwipe(let p): kind = "swipe"; point = p
    }
  }
  func apply(to engine: inout PracticeEngine, side: Int) {
    guard side == 0 || (side == 1 && engine.settings.local) else { return }
    if let point, !point.x.isFinite || !point.y.isFinite || abs(point.x) > 10000 || abs(point.y) > 10000 { return }
    var action: PracticeGestureAction?
    switch kind {
    case "skipToss": engine.skipOpeningToss()
    case "callHeads", "callTails":
      engine.callCoin(kind == "callHeads" ? .heads : .tails, side: side)
    case "openServe", "openReceive":
      engine.chooseOpeningServe(kind == "openServe", side: side)
    case "position": if let point { action = .position(point) }
    case "move": if let point { action = .move(point) }
    case "aim": if let point { action = .aim(point) }
    case "shot": if let shot { action = .shot(shot) }
    case "tap": if let point { action = .courtTap(point) }
    case "run": if let point { action = .run(point) }
    case "swipe": if let point { action = .shotSwipe(point) }
    case "receive": action = .guidedMove(.receive)
    case "recover": action = .guidedMove(.recover)
    case "approach": action = .guidedMove(.approach)
    case "split": engine.beginSplit(side)
    case "serve": engine.requestServe(side)
    case "serveSwing": if let point { engine.swingServe(point, side: side, tossID: tossID) }
    case "serveAim": if let point { engine.aimServe(at: point, side: side, finished: finished ?? true) }
    case "serveTune": engine.adjustServe(speed: speed, spin: spin, side: side)
    default: break
    }
    if let displayedLanding, !displayedLanding.x.isFinite || !displayedLanding.y.isFinite ||
        displayedLanding != PracticeEngine.aim(side, displayedLanding) { return }
    guard let action else { return }
    let previousSwing = engine.flight?.swipeFinishedAt
    engine.apply(action, side: side, shotEpoch: shotEpoch, movementEpoch: movementEpoch,
      runPace: runPace, shotDistance: shotDistance, displayedLanding: displayedLanding)
    // Use the displayed ball clock within a bounded allowance and only for a new
    // stroke on this flight. The host still decides whether contact was possible.
    if case .shotSwipe = action, engine.isLiveCup, shotEpoch == engine.contactSerial,
       previousSwing == nil, let current = engine.flight, current.swipeFinishedAt != nil,
       let seenFlightElapsed, seenFlightElapsed.isFinite, (0...current.elapsed).contains(seenFlightElapsed) {
      engine.flight?.swipeFinishedAt = max(current.elapsed - 0.12, seenFlightElapsed)
    }
  }
}

/// A guest renders two authoritative samples on the court clock. Serve toss,
/// landing, racket motion and ball flight advance together between packets.
struct CupFrameTransition {
  private let from: PracticeEngine
  private let to: PracticeEngine
  private let duration: Double
  private var elapsed = 0.0

  init?(from: PracticeEngine, to: PracticeEngine, previousHostTime: Double?) {
    let gap = to.time-from.time
    guard gap > 0, gap <= 0.25, from.coach.sessionID == to.coach.sessionID,
          from.phase == to.phase, from.contactSerial == to.contactSerial,
          from.servePreparation?.tossID == to.servePreparation?.tossID,
          from.scoring.points == to.scoring.points else { return nil }
    self.from = from
    self.to = to
    // After a late packet, recover the normal one-packet delay gently.
    let interval = to.time-(previousHostTime ?? from.time)
    duration = min(gap,max(gap/1.20,interval))
  }

  @discardableResult mutating func advance(_ dt: Double, game: inout PracticeEngine) -> Bool {
    guard elapsed < duration else { return false }
    elapsed = min(duration,elapsed+dt)
    let u = elapsed/duration
    func blend(_ a: Double, _ b: Double) -> Double { a+(b-a)*u }
    game.time = blend(from.time,to.time)
    for side in 0...1 {
      let a = from.players[side], b = to.players[side]
      game.players[side].pos = Vec(x:blend(a.pos.x,b.pos.x),y:blend(a.pos.y,b.pos.y))
      game.players[side].velocity = Vec(x:blend(a.velocity.x,b.velocity.x),y:blend(a.velocity.y,b.velocity.y))
    }
    if let a = from.flight, let b = to.flight { game.flight?.elapsed = blend(a.elapsed,b.elapsed) }
    if let a = from.servePreparation, let b = to.servePreparation {
      game.servePreparation?.elapsed = blend(a.elapsed,b.elapsed)
      if let x = a.tossElapsed, let y = b.tossElapsed { game.servePreparation?.tossElapsed = blend(x,y) }
    }
    if let a = from.serveLanding, let b = to.serveLanding { game.serveLanding?.elapsed = blend(a.elapsed,b.elapsed) }
    if let a = from.pointResolution, let b = to.pointResolution { game.pointResolution?.elapsed = blend(a.elapsed,b.elapsed) }
    game.ball = game.worldBall.courtPosition
    return true
  }
}

enum CupPerspective {
  static func court(_ point: Vec, side: Int) -> Vec {
    side == 0 ? point : Vec(x: PracticeEngine.width - point.x, y: PracticeEngine.length - point.y)
  }
  static func screen(_ point: Vec, side: Int) -> Vec {
    side == 0 ? point : Vec(x: -point.x, y: -point.y)
  }
}

/// Scores are always oriented to the requested first player, independent of service order.
struct ClubSeries: Decodable {
  struct Game: Decodable, Identifiable {
    let code, matchID: String
    let l, r, won: Int
    let surface: String?
    let completedAt: Double
    var id: String { code + ":" + matchID }
    var score: String { "\(l)–\(r)" }
  }

  let leftName, rightName: String
  struct SurfaceRecord: Decodable {
    let surface: String
    let wins,matches: Int
  }
  var courts: [SurfaceRecord]?
  let matches, leftWins, leftPoints, rightPoints, streak: Int
  let closest: String?
  var games: [Game]
  var more: Bool
  var rightWins: Int { matches - leftWins }
  var score: String { "\(leftWins)–\(rightWins)" }
  var stakes: String {
    if matches == 0 { return "First meeting · Who takes the lead?" }
    if leftWins == rightWins { return "All square · Next win takes the lead" }
    let leader = leftWins > rightWins ? leftName : rightName
    let trailer = leftWins > rightWins ? rightName : leftName
    if abs(leftWins - rightWins) == 1 { return "\(leader) leads · \(trailer) can tie it" }
    return "\(leader) leads by \(abs(leftWins - rightWins))"
  }
  func shareText(season: Bool) -> String {
    func initials(_ name: String) -> String {
      let letters = name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
      return letters.isEmpty ? "?" : String(letters).uppercased()
    }
    let period = season ? "This season" : "All time"
    return "SwipeTennis · Club H2H · \(period)\n\(initials(leftName))  \(score)  \(initials(rightName))"
  }
}
