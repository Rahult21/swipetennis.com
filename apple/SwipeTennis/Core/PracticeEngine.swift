import Foundation

struct Vec: Codable, Equatable {
  var x: Double
  var y: Double
  static let zero = Vec(x: 0, y: 0)
  func distance(to p: Vec) -> Double { hypot(x - p.x, y - p.y) }
  var length: Double { hypot(x, y) }
}
func clamp(_ v: Double, _ low: Double, _ high: Double) -> Double { max(low, min(high, v)) }
enum Difficulty: String, Codable, CaseIterable {
  case easy = "Easy"
  case medium = "Medium"
  case tough = "Tough"
  var accuracy: Double { self == .easy ? 1 : self == .medium ? 0.9 : 0.8 }
  var reaction: Double { self == .easy ? 0.52 : self == .medium ? 0.32 : 0.19 }
  var speed: Double { self == .easy ? 0.9 : self == .medium ? 1 : 1.07 }
}
enum BotStyle: String, Codable, CaseIterable {
  case baseline = "Baseline"
  case aggressive = "Aggressive baseliner"
  case volley = "Serve & volley"
  case allcourt = "All-court player"
  case retriever = "Retriever"
  var detail: String {
    switch self {
    case .baseline: return "Steady depth. Crosscourt patterns. Patient construction."
    case .aggressive: return "Takes time away and attacks the open corners."
    case .volley: return "Closes the net. Pass with precision or lift a lob."
    case .allcourt: return "Builds from deep and approaches a short ball."
    case .retriever: return "Runs down width. Uses height. Waits for an opening."
    }
  }
  var symbol: String {
    switch self {
    case .baseline: return "arrow.left.arrow.right"
    case .aggressive: return "bolt.fill"
    case .volley: return "arrow.up.forward"
    case .allcourt: return "arrow.up.left.and.arrow.down.right"
    case .retriever: return "figure.run"
    }
  }
  var speed: Double {
    switch self {
    case .baseline: return 5.3
    case .aggressive: return 5.6
    case .volley: return 5.5
    case .allcourt: return 5.7
    case .retriever: return 6.1
    }
  }
  var pace: Double {
    switch self {
    case .baseline: return 1
    case .aggressive: return 1.22
    case .volley: return 1.1
    case .allcourt: return 1.08
    case .retriever: return 0.82
    }
  }
  var risk: Double {
    switch self {
    case .baseline: return 0.12
    case .aggressive: return 0.58
    case .volley: return 0.36
    case .allcourt: return 0.3
    case .retriever: return 0.06
    }
  }
  var depth: Double {
    switch self {
    case .baseline: return 1.5
    case .aggressive: return 0.7
    case .volley: return 3
    case .allcourt: return 1.8
    case .retriever: return 1.6
    }
  }
}
enum ShotKind: String, Codable, CaseIterable {
  case cross = "Crosscourt"
  case line = "Down the line"
  case angle = "Short angle"
  case lob = "Lob"
  case drop = "Drop shot"
  case slice = "Crosscourt slice"
  var symbol: String {
    switch self {
    case .cross: return "arrow.up.left"
    case .line: return "arrow.up"
    case .angle: return "arrow.turn.up.left"
    case .lob: return "arrow.up.forward.circle"
    case .drop: return "arrow.clockwise"
    case .slice: return "arrow.down.right"
    }
  }
}
enum CourtSurface: String, Codable, CaseIterable {
  case grass = "Grass"
  case clay = "Clay"
  case hard = "Hard"
  var pace: Double { self == .grass ? 1.08 : self == .clay ? 0.87 : 1 }
  var bounce: Double { self == .grass ? 0.7 : self == .clay ? 1.3 : 1 }
  var reboundCarry: Double { self == .grass ? 1 : self == .clay ? 0.86 : 1.04 }
}
struct BotCapabilities: Codable, Equatable {
  let revision: Int
  let run, pace, reaction, error, risk: Double
}
struct RallyRatings: Codable {
  var near: Double?
  var far: Double?
}
struct PracticeSettings: Codable {
  var local = false
  var tournament = false
  var botST: Double?
  // Live matches carry ratings, including an empty snapshot for unrated play.
  var rallyRatings: RallyRatings?
  var botCapabilities: BotCapabilities?
  var avatarBot: AthleteModel?
  var avatarMatchPlayerSTR: Double?
  var clubEncounter: ClubEncounter?
  var slamRound: String?
  var soloEvent: SoloEventContext?
  var isCareer: Bool { clubEncounter != nil || slamRound != nil }
  var pressureDay: Int?
  var botSpeed: Double {
    if avatarBot != nil {
      return difficulty == .easy ? 1.01 : difficulty == .medium ? 1.10 : 1.18
    }
    if botCapabilities != nil { return difficulty.speed }
    return botST.map { 0.85 + clamp($0,1,10)*0.026 } ?? difficulty.speed
  }
  static let opponentMovementMultiplier = 1.2
  var opponentRunCeiling: Double {
    avatarBot != nil && difficulty == .tough ? 4.95 : MatchPace.run.upperBound
  }
  func opponentRunSpeed(chasingDrop: Bool = false) -> Double {
    let scale = clamp(botCapabilities?.run ?? 1, 0.85, avatarBot == nil ? 1.15 : 1.20)
    return clamp((chasingDrop ? 4.45 : style.speed*0.69)*botSpeed*scale, MatchPace.run.lowerBound, opponentRunCeiling)
  }
  var botPaceScale: Double { clamp(botCapabilities?.pace ?? 1, 0.85, 1.15) }
  var botPace: Double { style.pace * botSpeed * botPaceScale }
  var botReaction: Double {
    if avatarBot != nil {
      let base = difficulty == .easy ? 0.29 : difficulty == .medium ? 0.20 : 0.14
      return clamp(base * (botCapabilities?.reaction ?? 1), 0.10, 0.35)
    }
    if let capabilities = botCapabilities {
      return clamp(difficulty.reaction * clamp(capabilities.reaction, 0.75, 1.25), 0.14, 0.65)
    }
    return botST.map { 0.60 - clamp($0,1,10)*0.044 } ?? difficulty.reaction
  }
  var botErrorScale: Double { clamp(botCapabilities?.error ?? 1, avatarBot == nil ? 0.65 : 0.60, 1.45) }
  var botRiskScale: Double { clamp(botCapabilities?.risk ?? 1, 0.8, 1.2) }
  func rallySpeedScale(for hitter: Int) -> Double {
    guard let rallyRatings else { return 1 }
    let easy = CupLevel.easy.startingBotSTR
    let medium = CupLevel.medium.startingBotSTR
    let tough = CupLevel.hard.startingBotSTR
    let fallback = CupLevel(difficulty).startingBotSTR
    let savedRating = hitter == 0 ? rallyRatings.near : local ? rallyRatings.far : botST
    let rating = clamp(savedRating ?? fallback, easy, tough)
    let targetTime = rating <= medium
      ? 1.4 - 0.1 * (rating - easy) / (medium - easy)
      : 1.3 - 0.1 * (rating - medium) / (tough - medium)
    // A neutral 20-metre drive on hard court takes 1.21 seconds at unscaled pace.
    return 1.21 / targetTime
  }
  func botNetMissChance(specialistAtNet: Bool) -> Double {
    let base = specialistAtNet ? difficulty.serveAndVolleyNetMissChance : NetExchange.missChance
    return clamp(base * botErrorScale, 0, 1)
  }

  var botErrorInterval: ClosedRange<Int> {
    guard avatarBot != nil else { return difficulty.errorInterval }
    switch difficulty {
    case .easy: return 8...9
    case .medium: return 11...15
    case .tough: return 16...22
    }
  }
  func avatarDriveTime(_ contact: RallyContact) -> Double {
    let baseline: Double = difficulty == .easy ? 1.4 : difficulty == .medium ? 1.3 : 1.2
    let timing = difficulty == .easy ? 0 : contact == .planted ? 0 : contact == .neutral ? 0.05 : 0.17
    return baseline + timing - 0.18 * (botPaceScale - 1)
  }
  var botDropReturnGroup: Int? {
    guard avatarBot != nil else { return nil }
    switch difficulty {
    case .easy: return 3
    case .medium: return 5
    case .tough: return 10
    }
  }
  func backhandError(pressured: Bool) -> Double {
    let weakness: Double = difficulty == .easy ? 0.13 : difficulty == .medium ? 0.075 : 0.035
    return weakness * (pressured ? 1 : 0.35)
  }

  func placementChance(_ baseline: Double, bot: Bool) -> Double {
    guard bot, slamRound != nil else { return baseline }
    return clamp(1 - (1-baseline)*botErrorScale*botErrorScale,0,1)
  }
  var difficulty: Difficulty = .easy
  var style: BotStyle = .baseline
  var opponentSpecialty: AthleteSpecialty?
  var venue: TennisVenue?
  var surface: CourtSurface = .grass
  var allCourtTraining = true
  var scoring: PracticeScoring = .tennis
  var playerName = ""
  var opponentName = ""
  // Local profile hint for compound first names, excluded from saves and network snapshots.
  var scoreboardFirstName: String?

  enum CodingKeys: String, CodingKey {
    case local, tournament, botST, rallyRatings, botCapabilities, avatarBot, avatarMatchPlayerSTR, pressureDay, clubEncounter, slamRound, soloEvent, venue, difficulty, style, opponentSpecialty, surface, allCourtTraining, scoring, playerName, opponentName
  }
  init(
    local: Bool = false, difficulty: Difficulty = .easy, style: BotStyle = .baseline,
    surface: CourtSurface = .grass, allCourtTraining: Bool = true,
    scoring: PracticeScoring = .tennis, playerName: String = "", opponentName: String = ""
  ) {
    self.local = local
    self.difficulty = difficulty
    self.style = style
    self.surface = surface
    self.allCourtTraining = allCourtTraining
    self.scoring = scoring
    self.playerName = playerName
    self.opponentName = opponentName
  }
  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    local = try values.decodeIfPresent(Bool.self, forKey: .local) ?? false
    botST = try values.decodeIfPresent(Double.self, forKey: .botST)
    rallyRatings = try values.decodeIfPresent(RallyRatings.self, forKey: .rallyRatings)
    botCapabilities = try values.decodeIfPresent(BotCapabilities.self, forKey: .botCapabilities)
    avatarBot = try values.decodeIfPresent(AthleteModel.self, forKey: .avatarBot)
    avatarMatchPlayerSTR = try values.decodeIfPresent(Double.self, forKey: .avatarMatchPlayerSTR)
    soloEvent = try values.decodeIfPresent(SoloEventContext.self, forKey: .soloEvent)
    slamRound = try values.decodeIfPresent(String.self, forKey: .slamRound)
    clubEncounter = try values.decodeIfPresent(ClubEncounter.self, forKey: .clubEncounter)
    pressureDay = try values.decodeIfPresent(Int.self, forKey: .pressureDay)
    tournament = try values.decodeIfPresent(Bool.self, forKey: .tournament) ?? false
    difficulty = try values.decodeIfPresent(Difficulty.self, forKey: .difficulty) ?? .easy
    style = try values.decodeIfPresent(BotStyle.self, forKey: .style) ?? .baseline
    opponentSpecialty = try values.decodeIfPresent(AthleteSpecialty.self, forKey: .opponentSpecialty)
    venue = try values.decodeIfPresent(TennisVenue.self, forKey: .venue)
    surface = try values.decodeIfPresent(CourtSurface.self, forKey: .surface) ?? .grass
    allCourtTraining = try values.decodeIfPresent(Bool.self, forKey: .allCourtTraining) ?? true
    scoring = try values.decodeIfPresent(PracticeScoring.self, forKey: .scoring) ?? .tennis
    playerName = try values.decodeIfPresent(String.self, forKey: .playerName) ?? ""
    opponentName = try values.decodeIfPresent(String.self, forKey: .opponentName) ?? ""
  }
  func name(_ side: Int) -> String {
    let entered = (side == 0 ? playerName : opponentName)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return entered.isEmpty ? (side == 0 ? "You" : "Opponent") : entered
  }
}
struct CourtPlayer: Codable {
  var pos: Vec
  var destination: Vec
  var velocity = Vec.zero
  var settled = 0.0
  var aim: Vec?
  var kind: ShotKind = .cross
  var madeNetVolley: Bool?
  var splitForReturn: Int?
  var servedAndLandedAt: Double?
  var lastReturn: ReturnDecision?
  var lastHittingPosition: Vec?
  var netEffort: NetEffort?
  var energy: Double?
  var runPace: Double?
  var tappedLanding: Vec?
  var swingStrength: Double?
  var swipeDepth: Double?
  var receiveFlight: Int?
  var recoveryFlight: Int?
  var recoveryMark: Vec?
  var positioningAssistFlight: Int?
  var diveDecision: Int?
}
/// The court position an incoming shot is expected to reach at a given flight progress.
struct CourtIntercept: Codable {
  let point: Vec
  let progress: Double
}

enum ReturnSwipeTiming: String, Codable {
  case clean, slightlyLate, lateBlock

  var mishitChance: Double { self == .slightlyLate ? 1.0 / 3 : 0 }
}

struct BallFlight: Codable {
  var from: Vec, landing: Vec, contact: Vec
  var strikeOrigin: CourtPoint3D?
  var reboundDepth: Double?
  var extendedReboundDuration: Double?
  var ballisticLob: Bool?
  var netImpactFraction: Double?
  /// Drag coefficient times flight distance. Absent on legacy and demonstration flights.
  var airDrag: Double?
  var rallyReboundSurface: CourtSurface?
  var elapsed = 0.0
  var duration: Double
  var hitter: Int
  var fault: String?
  var explanation: String
  var loft: Double
  var power: CourtPower?
  var powerBackhand: Bool?
  var acknowledge = false
  var serve = false
  var serveNumber = 1
  var servePlacement: Vec?
  var serveAim: Vec?
  var serveSwipeStrength: Double?
  var serveReleaseTime: Double?
  // Flight-local times keep completed strokes tied to this incoming ball.
  var expectedContactTime: Double?
  var swipeFinishedAt: Double?
  var missedSwingWindow: Bool?
  var lastCupContact: Double?
  var isOutFlight: Bool { fault == "wide" || fault == "long" }
  var isFirstServeFault: Bool { serve && serveNumber == 1 && fault != nil }
  var swipeDeadline: Double { time(at: 0.8) + 0.20 }
  var returnSwipeTiming: ReturnSwipeTiming? {
    guard missedSwingWindow != true, let swipeFinishedAt, swipeFinishedAt <= swipeDeadline else { return nil }
    // Count the first displayed bounce frame as on time, including at 30 fps.
    return swipeFinishedAt <= time(at: 0.8) + 1.0 / 30 ? .clean : .slightlyLate
  }
  var bounceDestinations: [Vec]?
  var swingStrength: Double?
  var serveProfile: ServeProfile?
  var contactQuality: RallyContact?
  var jumpLob: Bool?
  var netExchange: NetExchange?
  var opponentIntercept: CourtIntercept?
  var receiverWrongFooted: Bool?
  var kind: ShotKind = .cross
  var stroke: TennisStrokeStyle = .groundstroke
  var tappedShot: Bool?
  var insideOutForehand: Bool?
  // Keep the animation stance separate from the earned pace and sound.
  var timedInsideOut: Bool?
  var rallyDriveStance: StrokeStance?
  var driveSetup: DriveSetup?
  // Remember the first read so crossing the eight-foot line on a chase
  // cannot turn a planned approach into a last-instant flying volley.
  var takeAfterBounce: Bool?
  var steppedIntoDrive: Bool?
  var receiverResetAtWhite: Bool?
  var racketContactGain: Double { (power?.contactGain ?? 1) * (timedInsideOut == true ? 1.2 : 1) }
  var racketImpactIntensity: Double {
    if stroke == .overhead || power == .overhead || power == .rally { return 0.60 }
    if tappedShot == true || stroke == .volley || kind == .slice || kind == .drop || stroke == .slice || stroke == .drop {
      return 0.16
    }
    return 0.32
  }
  var trainingApproach = false
  var trainingReply = false
  var rallyDive: RallyDive?
  var rallyReturns: Int?
  var returnedShortBall: Bool?
  var opponentReplyPrepared = false
  var opponentError: OpponentError?
  var missedChaseTarget: Vec?
  var dropReachable: Bool?
  var approachReply: ApproachReply?
  var travelDuration: Double { fault == "wide" || fault == "long" ? duration/1.25 : duration }

  var progress: Double {
    let bounce = 0.8*travelDuration
    if elapsed <= bounce {
      if let drag = airDrag, drag > 0.0001 {
        return 0.8*log1p(expm1(drag)*max(0,elapsed)/max(0.0001,bounce))/drag
      }
      return elapsed/travelDuration
    }
    return min(1,0.8+0.2*(elapsed-bounce)/reboundDuration)
  }
  var position: Vec { courtPosition(at: progress) }
  var height: Double { altitude(at: progress) }
}
struct Coaching: Codable, Identifiable {
  var id = UUID()
  var title: String
  var reason: String
  var tip: String
}
enum PracticePhase: String, Codable { case ready, serving, serveFault, live, point, finished }
struct PracticeEngine: Codable {
  // The saved match contains simulation state. Guided lessons have a separate progress store.
  private enum CodingKeys: String, CodingKey {
    case baseModels = "playerModels", tourModels, avatarAppearance
    case settings, players, scoring, phase, flight, lastGesture, pointResolution, servePreparation, serveLanding
    case serveExplanation, landingSerial, ball, rally, bestRally, time, reactAt, approach, balanced, attempts, feedback
    case history, contactSerial, bounceSerial, attacking, followingApproach, approachAvailable
    case splitStarted, splitTimed, tactics, opponentErrors, lastLobPlacement, coach, dropGestureEpoch, dropReturns
    case scoutedReplies, rivalReads, matchToss, guestCoach
    case inventory, powerEarnedThisPoint, queuedPower, assist, momentum
  }

  static let width = 8.23, length = 23.77, net = 11.885
  static let contactRadius = 0.85
  static let recoveryOffsetLimit = 3 * 0.3048  // Three feet in the court's meter coordinates.
  var settings: PracticeSettings
  private var baseModels: [AthleteModel]?
  private var tourModels: [AthleteModel]?
  var avatarAppearance: MatchAvatarAppearance?
  var playerModels: [AthleteModel]? {
    get { tourModels ?? baseModels }
    set {
      baseModels = newValue?.map(\.template)
      tourModels = baseModels == newValue ? nil : newValue
    }
  }
  var players: [CourtPlayer] = [24.6, -0.8].map {
    CourtPlayer(pos: Vec(x: 4.115, y: $0), destination: Vec(x: 4.115, y: $0))
  }
  var scoring: PracticeScore
  var matchToss: MatchCoinToss?
  var scoutedReplies: [ScoutedReply]?
  var rivalReads: RivalReads?
  var phase: PracticePhase = .ready
  var flight: BallFlight?
  private var lastGesture: WinnerCelebration?
  var pointResolution: PointResolution?
  var servePreparation: ServePreparation?
  var legacyGuestServe: Bool?
  var serveExplanation: String?
  var serveLanding: ServeLanding?
  var landingSerial = 0
  var ball = Vec(x: 4.115, y: -0.8)
  var rally = 0, bestRally = 0
  var time = 0.0, reactAt = 0.0
  var approach = false
  var balanced = [0, 0], attempts = [0, 0]
  var feedback = Coaching(
    title: "Read. Move. Settle.",
    reason: "Move to the contact ring early, then brake before the ball arrives.",
    tip: "Swipe toward yellow to receive and white to recover. Tap in position to split, volley, or smash.")
  var history: [Coaching] = []
  var contactSerial = 0
  var bounceSerial = 0
  var attacking = [false, false]
  var followingApproach = [false, false]
  var approachAvailable = [false, false]
  var splitStarted = [-10.0, -10.0]
  var splitTimed = [false, false]
  var tactics = [TacticalStats(), TacticalStats()]
  var opponentErrors = OpponentErrors()
  var lastLobPlacement: Int?
  var coach = Coachability()
  var guestCoach: Coachability?
  var dropGestureEpoch: [Int?] = [nil, nil]
  var dropReturns = DropShotReturns()
  var inventory = PowerInventory()
  var powerEarnedThisPoint: CourtPower?
  var queuedPower: CourtPower?
  var assist: AssistedContact?
  var momentum = PointMomentum()
  var demo: ShotDemoRun?

  init(settings: PracticeSettings) {
    self.settings = settings
    scoring = settings.clubEncounter?.openingScore
      ?? PracticeScore(format:settings.scoring, tiebreakTarget:settings.slamRound == nil ? nil : settings.careerTarget)
    if let day = settings.pressureDay, settings.scoring == .tiebreak {
      for _ in 0..<5 { scoring.award(0); scoring.award(1) }
      switch day % 3 {
      case 0: scoring.award(1)
      case 1: scoring.award(0)
      default: scoring.award(0); scoring.award(1)
      }
    }
    playerModels = AthleteModel.roster(localSide:0,selected:.selected)
    avatarAppearance = .current()
  }
  var isLiveCup: Bool { settings.tournament && settings.local }

  func name(_ side: Int) -> String { settings.name(side) }
  func athleteModel(_ side: Int) -> AthleteModel {
    if let models = playerModels, models.count == 2 { return models[side] }
    // Historical games used right-handed strokes on both court ends.
    return side == 0 ? .woman : .man
  }
  func quickNetFeet(_ side: Int) -> Bool {
    phase == .live && (side == 0 || settings.local) && players[side].madeNetVolley == true
      && abs(players[side].pos.y - Self.net) <= Self.net - ServeGeometry.serviceLine
      && flight?.fault == nil
  }
  static func own(_ side: Int, _ p: Vec) -> Vec {
    Vec(
      x: clamp(p.x, -1.6, 9.83), y: side == 0 ? clamp(p.y, 12.585, CourtRunoff.depth.upperBound - 1) : clamp(p.y, CourtRunoff.depth.lowerBound + 1, 11.185)
    )
  }
  static func aim(_ side: Int, _ p: Vec) -> Vec {
    Vec(
      x: clamp(p.x, 0.15, 8.08), y: side == 0 ? clamp(p.y, 0.15, 11.385) : clamp(p.y, 12.385, 23.62)
    )
  }
  static func red(_ p: Vec) -> Bool {
    min(p.x, 8.23 - p.x) < 0.85 || min(p.y, 23.77 - p.y) < 0.8
      || (abs(p.y - 11.885) < 5 && min(p.x, 8.23 - p.x) < 2)
  }
  /// A match can be saved before the toss or between racket contact and landing.
  /// Preserve the chosen target, the toss clock and any ball already in flight.
  mutating func restoreCourtFootwork() {
    restoreReceiveMark()
    guard demo == nil else { return }
    if phase == .serving, let serve = servePreparation {
      let side = serve.server
      let depth = ServeGeometry.stanceDepth(side)
      guard players[side].pos.y != depth else { return }
      players[side].pos.y = depth
      players[side].destination.y = depth
      players[side].velocity = .zero
      ball = players[side].pos
    } else if phase == .live, let old = serveLanding {
      let side = old.server
      let stance = Vec(x:old.from.x,y:ServeGeometry.stanceDepth(side))
      let plant = Vec(x:old.to.x,y:ServeGeometry.landingDepth(side))
      let retreat = Vec(x:plant.x,y:ServeGeometry.recoveryDepth(side))
      if (side == 0 || settings.local), players[side].recoveryFlight != contactSerial,
         players[side].destination == retreat { players[side].destination = plant }
      guard old.from != stance || old.to != plant else { return }
      let landing = ServeLanding(server:side,from:stance,to:plant,elapsed:old.elapsed)
      serveLanding = landing
      players[side].pos = landing.position
      players[side].velocity = .zero
      if players[side].destination == old.to || players[side].destination == old.from {
        players[side].destination = side == 0 || settings.local ? plant : retreat
      }
    }
  }

  // Saved rallies keep their original rebound, even when the footwork guide changes.
  mutating func restoreReceiveMark() {
    guard phase == .live, var shot = flight, shot.power == nil, shot.reboundDepth == nil else { return }
    let receiver = 1 - shot.hitter
    let previous = shot.contact
    if shot.serve {
      shot.contact = ServeGeometry.returnMark(through: shot.landing, from: shot.launchPosition, server: shot.hitter, number: shot.serveNumber)
    } else {
      shot.reboundDepth = abs(previous.y - shot.landing.y)
      shot.contact = Self.receiveMark(landing: shot.landing, receiver: receiver)
    }
    if players[receiver].destination == previous {
      players[receiver].destination = Self.own(receiver, shot.contact)
    }
    flight = shot
  }

  static let bounceSpacing = 2.0

  static func receiveMark(landing: Vec, receiver: Int) -> Vec {
    Vec(x: landing.x, y: landing.y + (receiver == 0 ? bounceSpacing : -bounceSpacing))
  }

  private static func coverAcross(from x: Double) -> Double {
    let center = width / 2
    if abs(center - x) < 0.000001 { return center }
    return center + clamp(center - x, -recoveryOffsetLimit, recoveryOffsetLimit)
  }

  static func recovery(_ side: Int, _ opponent: Vec) -> Vec {
    Vec(x: coverAcross(from: opponent.x), y: side == 0 ? length : 0)
  }

  func recoveryTarget(_ side: Int) -> Vec {
    let opponent = players[1-side]
    // Match the receiver's predicted interception, including early volleys
    // and redirects where the bounce and the strike straddle the center.
    if let shot = flight, shot.hitter == side, shot.fault == nil {
      return Self.recovery(side, intercept(1-side))
    }
    return Self.recovery(side, opponent.lastHittingPosition ?? opponent.pos)
  }

  private static let lobTargets = [
    Vec(x: -1.30, y: 4.65), Vec(x: 1.30, y: 4.65), Vec(x: 0, y: 5.72),
    Vec(x: -0.88, y: 3.15), Vec(x: 0.88, y: 3.15)
  ]

  static func lobTarget(_ side: Int, _ index: Int) -> Vec {
    let offset = lobTargets[index]
    return Vec(x: width / 2 + offset.x, y: net + (side == 0 ? -offset.y : offset.y))
  }

  static func preset(_ side: Int, _ kind: ShotKind, _ p: Vec) -> Vec {
    var x = p.x < 4.115 ? 6.83 : 1.4
    if kind == .line { x = clamp(p.x, 0.5, 7.73) }
    if kind == .angle { x = x < 4 ? 0.55 : 7.68 }
    let depth = kind == .drop ? net - 1.6 : kind == .angle ? 8.4 : kind == .lob ? 2.2 : 1.8
    return Vec(x: x, y: side == 0 ? depth : 23.77 - depth)
  }
  static func contactChance(
    _ difficulty: Difficulty, settled: Double, gap: Double, speed: Double, risky: Bool
  ) -> Double {
    if gap > 1.35 { return 0 }
    if gap <= 0.85 && settled >= 0.18 && speed < 2.2 { return difficulty.accuracy }
    return clamp(
      difficulty.accuracy - 0.22 - max(0, gap - 0.6) * 0.3 - (speed > 3 ? 0.13 : 0)
        - (risky ? 0.14 : 0), 0.12, 0.78)
  }
  mutating func choose(_ side: Int, _ kind: ShotKind) {
    guard side != 0 || queuedPower == nil else { return }
    guard phase != .serving || servePreparation?.server != side else { return }
    players[side].tappedLanding = nil
    players[side].swipeDepth = nil
    if phase == .live, let incoming = flight, incoming.hitter == 1 - side,
       incoming.swipeFinishedAt == nil || players[side].swingStrength == nil {
      flight?.swipeFinishedAt = incoming.elapsed
      // When the player commits early, the extra depth reserved for a
      // late swipe is free. Take the shorter intercept before the last
      // strides begin. Leave a locked bounce or manual route alone.
      if let shot = flight, let old = shot.driveSetup, shot.time(at:0.8)-shot.elapsed > 0.44,
         players[side].destination == old.mark, let setup = driveSetup(side,incoming:shot),
         setup.stance == old.stance, setup.progress < old.progress {
        flight?.driveSetup = setup
        flight?.expectedContactTime = shot.time(at:setup.progress)
        players[side].destination = setup.mark
      }
    }
    players[side].swingStrength = 0.5
    players[side].kind = kind
    players[side].aim = Self.preset(side, kind, players[side].pos)
    if side == 0, demo != nil, canChooseShot(side) {
      let epoch = shotGestureEpoch(side)
      demo?.chosenShot = kind
      demo?.chosenEpoch = epoch
    }
  }
  func committedRun(_ side: Int) -> Vec? {
    guard phase == .live, let routes = flight?.bounceDestinations, routes.indices.contains(side) else { return nil }
    return routes[side]
  }

  private mutating func lockRunsAtBounce() {
    guard flight?.bounceDestinations == nil, flight?.fault == nil, flight?.power == nil else { return }
    let routes = players.enumerated().map { side, player -> Vec in
      if serveLanding?.server == side { return player.destination }
      let dx = player.destination.x - player.pos.x, dy = player.destination.y - player.pos.y
      let distance = hypot(dx, dy), speed = player.velocity.length
      if player.recoveryFlight == contactSerial { return player.destination }
      if let effort = player.netEffort, effort.serial == contactSerial { return effort.landing }
      if let f = flight, f.hitter != side, let setup = f.driveSetup { return setup.mark }
      if player.receiveFlight == contactSerial { return player.destination }
      guard distance > 0.02, speed > 0.05,
        player.velocity.x * dx + player.velocity.y * dy >= 0.7 * speed * distance else { return player.pos }
      return player.destination
    }
    flight?.bounceDestinations = routes
    for side in players.indices {
      players[side].destination = routes[side]
      if routes[side] == players[side].pos && (flight?.hitter == side || flight?.driveSetup == nil) {
        players[side].velocity = .zero
      }
    }
  }

  func canReset(_ side: Int) -> Bool {
    acceptsCourtMovement && phase == .live && flight?.hitter == side && (side == 0 || settings.local)
      && queuedPower == nil && flight?.power == nil
  }

  mutating func resetPosition(_ side: Int, to point: Vec, pace: Double = 1) {
    guard canReset(side) else { return }
    let target = Self.own(side,point)
    let white = recoveryGuide(side)
    if side == 0, demo?.stage == .rallyRecovery, players[side].recoveryFlight != contactSerial {
      let white = recoveryTarget(side)
      demo?.recoveryTarget = white
    }
    let netDepth = abs(target.y-Self.net)
    if canFollowShot(side), netDepth <= Self.net-ServeGeometry.serviceLine,
       netDepth+Self.contactRadius < abs(players[side].pos.y-Self.net) {
      followShot(side)
    } else {
      followingApproach[side] = false
      attacking[side] = false
    }
    players[side].receiveFlight = nil
    players[side].recoveryFlight = contactSerial
    players[side].recoveryMark = target == white ? target : nil
    players[side].runPace = pace == MovementGuide.automaticPace ? pace : clamp(pace,0.75,1.25)
    players[side].destination = target
    if flight?.bounceDestinations != nil { flight?.bounceDestinations?[side] = target }
  }

  mutating func recoverFromRing(_ side: Int) {
    guard canReset(side), let recovery = recoveryGuide(side) else { return }
    let guide = outgoingMovementGuide(side)
    let white = guide?.kind == .recover ? guide?.to ?? recovery : recovery
    if players[side].pos.distance(to: white) <= Self.contactRadius && inSplitWindow(side) {
      beginSplit(side)
    }
    resetPosition(side,to:white,pace:demo == nil ? MovementGuide.boostedPace : 1)
  }

  mutating func recover(_ side: Int) {
    if canReset(side), let white = recoveryGuide(side) { resetPosition(side,to:white); return }
    guard committedRun(side) == nil else { return }
    guard side != 0 || queuedPower == nil else { return }
    attacking[side] = false
    followingApproach[side] = false
    approachAvailable[side] = false
    players[side].receiveFlight = nil
    players[side].recoveryFlight = contactSerial
    if flight?.hitter == 1-side { flight?.driveSetup = nil }
    players[side].recoveryMark = nil
    players[side].destination = recoveryTarget(side)
  }
  mutating func move(_ side: Int, to point: Vec) {
    guard committedRun(side) == nil else { return }
    guard side != 0 || queuedPower == nil else { return }
    guard phase != .serving || servePreparation?.server != side else { return }
    followingApproach[side] = false
    players[side].receiveFlight = nil
    players[side].recoveryFlight = nil
    if flight?.hitter == 1-side { flight?.driveSetup = nil }
    players[side].destination = Self.own(side, point)
  }
  // Free steering can still chase an incoming ball or recover laterally after the bounce.
  mutating func steer(_ side: Int, to target: Vec) {
    if canReset(side) { resetPosition(side,to:target); return }
    guard phase.isPlaying, flight?.fault == nil else { return }
    var destination = target
    if !canFollowShot(side) {
      let here = players[side].pos.y
      let meet = contactGuide(side)?.y ?? here
      destination.y = side == 0 ? max(target.y, min(here, meet)) : min(target.y, max(here, meet))
    }
    move(side, to: destination)
  }
  mutating func restartNetworkPoint() {
    contactSerial += 1
    phase = .point
    start()
  }

  mutating func start(random: () -> Double = { Double.random(in: 0..<1) }) {
    guard phase == .ready || phase == .point else { return }
    guard phase != .ready || matchToss == nil || matchToss?.server != nil else { return }
    for i in 0...1 {
      let p = Vec(x: 4.115, y: i == 0 ? 24.6 : -0.8)
      players[i].pos = p
      players[i].destination = p
      players[i].velocity = .zero
      players[i].madeNetVolley = nil
      players[i].splitForReturn = nil
      players[i].servedAndLandedAt = nil
      players[i].lastReturn = nil
      players[i].lastHittingPosition = nil
      players[i].netEffort = nil
      players[i].receiveFlight = nil
      players[i].recoveryFlight = nil
      players[i].recoveryMark = nil
      players[i].positioningAssistFlight = nil
      players[i].runPace = nil
      players[i].swingStrength = nil
      players[i].swipeDepth = nil
      players[i].tappedLanding = nil
      players[i].settled = 0
      players[i].aim = nil
      if players[i].kind == .drop || players[i].kind == .slice { players[i].kind = .cross }
    }
    phase = .serving
    serveExplanation = nil
    coach.startPoint()
    if isLiveCup {
      if guestCoach == nil { guestCoach = Coachability() }
      guestCoach?.startPoint()
    }
    powerEarnedThisPoint = nil
    flight = nil
    pointResolution = nil
    serveLanding = nil
    rally = 0
    approach = false
    attacking = [false, false]
    followingApproach = [false, false]
    approachAvailable = [false, false]
    splitStarted = [-10, -10]
    splitTimed = [false, false]
    dropGestureEpoch = [nil, nil]
    let server = scoring.server
    let fromRight = scoring.serveFromRight
    // Each server keeps serving for the game, alternating deuce/ad service courts.
    players[server].pos = ServeGeometry.stance(server,fromRight:fromRight)
    players[server].destination = players[server].pos
    let receiver = 1 - server
    let receiverX = players[server].pos.x < Self.width / 2 ? 6.1 : Self.width - 6.1
    players[receiver].pos.x = receiverX
    players[receiver].destination = players[receiver].pos
    let initial = ServeGeometry.target(.body, from: players[server].pos,
      receiver: players[receiver].pos, server: server, fromRight: fromRight,leftHanded:athleteModel(server).leftHanded)
    let bot = server == 1 && !settings.local
    let choice = bot ? ServePlacement.allCases[Int(clamp(random(), 0, 0.999999) * 3)] : .body
    let target = ServeGeometry.target(choice, from: players[server].pos,
      receiver: players[receiver].pos, server: server, fromRight: fromRight,leftHanded:athleteModel(server).leftHanded)
    servePreparation = ServePreparation(server: server, target: initial, destination: target,
      placement: choice)
    if bot, let style = settings.opponentSpecialty {
      // A big server mixes in a safer spin serve between flat first serves.
      servePreparation?.customProfile = style == .bigServer && random() >= AthleteSpecialty.signatureChance
        ? ServeProfile(speed: .medium, spin: .high) : style.serveProfile(number: 1)
    }
    ball = players[server].pos
    feedback = Coaching(title: "Set up the serve.",
      reason: "Blue is the serve's bounce target. Yellow is the receiver's contact position.",
      tip: bot ? "Read the blue target and move to yellow before the toss."
        : "Set blue, wait for the toss, then swipe toward blue.")
  }

  mutating func launch(
    _ side: Int, aim: Vec, kind: ShotKind, fault: String? = nil, explanation: String = "",
    serve: Bool = false, serveNumber: Int = 1, serveProfile: ServeProfile? = nil, stroke: TennisStrokeStyle = .groundstroke,
    trainingApproach: Bool = false, trainingReply: Bool = false, finalizeFlight: Bool = true,
    signaturePlay: Bool = false
  ) {
    let receiver = 1 - side
    let recovery = players[receiver]
    let resetAtWhite = recovery.recoveryFlight == contactSerial && recoveryGuide(receiver).map {
      recovery.pos.distance(to:$0) <= Self.contactRadius
        && recovery.destination.distance(to:$0) <= 0.01
    } == true
    let from = players[side].pos
    if fault == nil { players[side].lastHittingPosition = from }
    // The next flight leaves the exact 3D point reached by the incoming ball on this tick.
    let impact: CourtPoint3D
    if serve {
      impact = serviceImpact(at:from,side:side,explosive:queuedPower == .ace,leftHanded:athleteModel(side).leftHanded)
    } else if let incoming = flight, incoming.hitter != side {
      impact = incoming.worldBall(at:incoming.progress)
    } else if stroke == .overhead, athleteModel(side) == .sara || athleteModel(side) == .raul {
      // A standalone smash has no incoming lob. Start above the hitting
      // shoulder instead of forcing the racket through the waist.
      impact = serviceImpact(at:from,side:side,explosive:false,leftHanded:athleteModel(side).leftHanded)
    } else {
      impact = from.world(height:0.93)
    }
    let origin = impact.courtPosition
    var landing = aim
    if fault == "wide" { landing.x = aim.x < 4.115 ? -0.5 : 8.73 }
    if fault == "long" {
      landing.y = serve ? (side == 0 ? ServeGeometry.serviceLine - 0.45 : Self.length - ServeGeometry.serviceLine + 0.45)
        : (side == 0 ? -0.6 : 24.37)
    }
    if fault == "net" {
      // Hit the mesh along the intended shot's line, not the far landing target's x position.
      let depth = aim.y - origin.y
      let fraction = abs(depth) > 0.000001 ? clamp((Self.net - origin.y) / depth, 0, 1) : 0
      landing = Vec(x: origin.x + (aim.x - origin.x) * fraction, y: Self.net)
    }
    // Yellow is a footwork target. The rendered ball continues along its
    // incoming bearing and can meet the racket beside that stance.
    let contact = serve ? ServeGeometry.returnMark(through: landing, from: origin, server: side, number: serveNumber)
      : Self.receiveMark(landing: landing, receiver: 1-side)
    let bot = side == 1 && !settings.local
    let pace = (bot ? settings.botPace : 1) * settings.surface.pace
    // Retrievers use their high looping ball for neutral rallies. A
    // deliberate slice or angle needs a lower trajectory to stay effective.
    let flatterReply = settings.slamRound != nil && (kind == .slice || kind == .angle)
    var loft =
      serve ? 0.4 : stroke == .overhead
      ? 0.45
      : kind == .lob
        ? 2.5
        : stroke == .volley
          ? 0.65
          : bot && settings.style == .retriever && !flatterReply ? 1.7 : 1
    var duration = clamp(
      from.distance(to: landing) / (15 * pace) + 0.35 + (loft - 1) * 0.45, 0.85, 2.65)
    if !serve && kind == .drop {
      let netFraction = clamp(abs((Self.net - from.y) / (landing.y - from.y)), 0.05, 0.95)
      loft = max(0.95, 1.08 / (sin(netFraction * .pi) * 1.7))
      duration = clamp(from.distance(to: landing) / 10 + 0.55, 1.1, 2.8)
    } else if !serve && kind == .slice {
      loft = 0.8
      duration *= 1.35
    }
    let profile = serve ? (serveProfile ?? .standard(serveNumber)) : nil
    if let profile {
      if fault != "net" {
        if let crossing = CourtNet.crossing(from:origin,to:landing) {
          let clearance = CourtNet.height(at:crossing.x) + 0.13 - Double(impact.y)*(1-crossing.fraction)
          loft = max(loft, clearance / (1.7*sin(.pi*crossing.fraction)))
        }
      }
      loft += 0.18 * Double(profile.spin.rawValue)
    }
    if (stroke == .volley && kind != .lob && kind != .drop && kind != .slice) || stroke == .overhead {
      duration = clamp(
        from.distance(to: landing) / (stroke == .overhead ? 23 : 18) + 0.2, 0.65, 1.9)
    }
    let wrongFooted = !serve && fault == nil && demo == nil && (side == 0 || settings.local)
      && CourtTactics.hitsBehind(players[1 - side], target: contact)
    if trainingApproach && demo != nil {
      // Give the practice partner enough flight time to reach the approach with ordinary footwork.
      let speed = settings.opponentRunSpeed() * (wrongFooted ? 0.6 : 1)
      let travel = CourtTactics.travelTime(
        distance: players[1].pos.distance(to: contact), speed: speed)
      duration = max(duration, (travel + 0.15) / 0.86)
    }
    let closeRun = (receiver == 0 || settings.local) && flight?.hitter == receiver
      && (followingApproach[receiver] || ((flight?.progress ?? 1) < 0.8 && advancingToNet(receiver)))
    let returningServe = flight?.serve == true
    let returnedShort = !serve && fault == nil && stroke != .volley && stroke != .overhead
      && flight.map { Self.isShortBall($0, receiving: side) } == true
    let returns = serve ? 0 : (flight?.rallyReturns ?? max(0, rally - 1)) + 1
    pointResolution = nil
    flight = BallFlight(
      from: from, landing: landing, contact: contact, strikeOrigin: impact, reboundDepth: serve ? nil : 1.83, duration: duration, hitter: side,
      fault: fault, explanation: explanation, loft: loft, serve: serve, serveNumber: serveNumber,
      serveProfile: profile, receiverWrongFooted: wrongFooted, kind: kind,
      stroke: serve ? .serve : stroke == .groundstroke ? kind.strokeStyle : stroke,
      receiverResetAtWhite: resetAtWhite ? true : nil, trainingApproach: trainingApproach,
      trainingReply: trainingReply, rallyReturns: returns, returnedShortBall: returnedShort)
    if (settings.rallyRatings != nil || bot && settings.avatarBot != nil)
      && !serve && demo == nil && queuedPower == nil && !trainingApproach && !trainingReply,
       stroke == .groundstroke || stroke == .slice, kind != .lob && kind != .drop {
      flight?.rallyReboundSurface = settings.surface
    }
    if serve, fault == nil, players[receiver].swipeDepth != nil {
      flight?.swipeFinishedAt = 0
    }
    if let profile { flight?.setLaunchSpeed(kph: profile.launchSpeedKPH) }
    if !serve && demo == nil {
      let baseline: Double = stroke == .overhead ? 50 : kind == .drop ? 40 : kind == .slice ? 41 : 45
      let scale = queuedPower == nil && stroke != .overhead ? settings.rallySpeedScale(for: side) : 1
      flight?.setRallySpeed(mph: baseline + 8*(pace-1), scale: scale)
    }
    ball = origin
    players[1 - side].settled = 0
    reactAt = time + (trainingApproach ? 0.08 : settings.botReaction)
    if side == 0 && fault == nil { readCareerShot(serve: serve, from: from, aim: landing) }
    rally += 1
    bestRally = max(bestRally, rally)
    contactSerial += 1
    dropGestureEpoch = [nil, nil]
    if bot {
      if let specialty = settings.opponentSpecialty {
        approach = fault == nil && specialty.followsToNet(serve: serve, returningServe: !serve && returningServe,
          shortBall: returnedShort || from.y >= Self.net - 5, atNet: from.y >= Self.net - 3.2, signature: signaturePlay)
        attacking[1] = approach
      } else {
        approach = settings.style == .volley && (!serve || signaturePlay) || (settings.style == .allcourt && from.y > 3)
        if serve { attacking[1] = approach && fault == nil }
      }
      // Finish a forced short pickup forward. All-court players can
      // deliberately reset on the baseline when they decline an attack.
      if returnedShort && !serve && fault == nil && flight?.stroke == .groundstroke && !trainingApproach,
         settings.opponentSpecialty != .allCourt {
        approach = true
        attacking[1] = true
      }
      let opponent = players[0].lastHittingPosition ?? players[0].pos
      let x = Self.coverAcross(from:opponent.x)
      // A baseline bot holds its court after sending the opponent forward.
      // Otherwise it backpedals away from the overhead on the next reply.
      let spacing = Self.length + 6 * 0.3048
      let offset = sqrt(max(0, spacing * spacing - pow(x - opponent.x, 2)))
      let hold = Vec(x: x, y: settings.style == .retriever ? -1.7 : clamp(opponent.y - offset,0,Self.recoveryOffsetLimit))
      players[1].destination = approach ? CourtTactics.netCoverage(side:1,opponentContact:contact) : hold
    }
    let chasesOut = flight?.isOutFlight == true
    if (closeRun || followingApproach[receiver]) && !chasesOut {
      // An opponent volley can close the approach window before there is a bounce.
      players[receiver].destination = players[receiver].pos
      players[receiver].velocity = .zero
    }
    if chasesOut {
      players[receiver].destination = Self.own(receiver, contact)
      players[receiver].recoveryFlight = nil
    }
    if fault != nil {
      for index in 0...1 where !(chasesOut && index == receiver) {
        players[index].destination = players[index].pos
        players[index].velocity = .zero
        followingApproach[index] = false
      }
    } else if !serve && !bot {
      // The stroke may still carry the body through its landing. End the previous run.
      players[side].destination = players[side].netEffort?.landing ?? players[side].pos
      players[side].receiveFlight = nil
      players[side].recoveryFlight = nil
    }
    followingApproach[receiver] = false
    approachAvailable[receiver] = false
    if players[receiver].positioningAssistFlight == contactSerial-1 {
      players[receiver].runPace = nil
      if !chasesOut { players[receiver].destination = players[receiver].pos }
    }
    if serve {
      let landing = Vec(x: from.x, y: ServeGeometry.landingDepth(side))
      serveLanding = ServeLanding(server: side, from: from, to: landing)
      if !bot { players[side].destination = landing }
      else if !approach {
        players[side].destination = Vec(x:from.x, y:ServeGeometry.recoveryDepth(side))
      }
    }
    if finalizeFlight {
      planNetPlay()
      registerCoachFlight()
    }
  }
  func intercept(_ side: Int) -> Vec {
    if let target = serveReceiveTarget(side) { return target }
    guard let f = flight else { return players[side].pos }
    if let effort = players[side].netEffort, effort.serial == contactSerial { return effort.landing }
    if let planned = f.rallyDive, f.hitter != side { return planned.takeoff }
    if let setup = f.driveSetup, f.hitter != side { return setup.mark }
    if f.takeAfterBounce == true { return f.contact }
    if side == 1, !settings.local, f.hitter == 0, let read = f.opponentIntercept {
      return f.progress <= read.progress ? read.point : f.contact
    }
    return readInterception(side,flight:f).point
  }

  private func readInterception(_ side: Int, flight f: BallFlight) -> CourtIntercept {
    let p = players[side].pos
    if f.takeAfterBounce == true || (f.kind == .drop && !BallContactWindow.atNet(p,side:side)) { return CourtIntercept(point:f.contact,progress:1) }
    if let overhead = BallContactWindow.overheadTarget(flight: f, side: side),
      attacking[side] || abs(p.y - Self.net) < 6.5 || f.isDefensiveLob || (side == 1 && !settings.local)
        || p.distance(to: overhead.point) <= Self.contactRadius,
      f.progress <= overhead.progress
    {
      let bot = side == 1 && !settings.local
      let timeLeft = f.time(at:overhead.progress)-f.elapsed
      if !bot || p.distance(to:overhead.point) <= Self.contactRadius+runningReach(side,toward:overhead.point,in:timeLeft) {
        return CourtIntercept(point:overhead.point,progress:overhead.progress)
      }
      // An overhead already beyond the runner is a rebound chase. Picking
      // the old air contact would take the defender away from the next bounce.
      return CourtIntercept(point:f.contact,progress:1)
    }
    // Keep a groundstroke run aimed behind the bounce as the player moves
    // through midcourt. Only an attacking player needs an airborne intercept.
    if !f.serve && (attacking[side] || BallContactWindow.inServiceBox(p, side: side)) {
      let origin = f.worldBall(at: 0)
      let dy = f.landing.y - Double(origin.z)
      if attacking[side], f.trainingReply, f.kind != .lob, abs(dy) > 0.001 {
        let sign = side == 0 ? 1.0 : -1.0
        let depth = Self.net+sign*min(abs(p.y-Self.net),Self.net-ServeGeometry.serviceLine-0.40)
        let at = 0.8*(depth-Double(origin.z))/dy
        if at >= f.progress, at < 0.77 {
          let pickup = f.worldBall(at:at)
          let remaining = f.time(at:at)-f.elapsed
          if pickup.y >= 0.14, pickup.y <= 2.5,
             p.distance(to:pickup.courtPosition) <= Self.contactRadius+runningReach(side,toward:pickup.courtPosition,in:remaining) {
            return CourtIntercept(point:pickup.courtPosition,progress:at)
          }
        }
      }
      let t = abs(dy) > 0.001 ? (p.y - Double(origin.z)) / dy : -1
      // A receiver behind the first bounce is setting up for a groundstroke,
      // even when that stance happens to be inside the service box.
      if BallContactWindow.inServiceBox(p, side: side), f.hitter != side, f.progress < 0.8, t > 0 && t < 1 {
        let at = min(0.94,t)*0.8
        let intercept = f.worldBall(at:at)
        if f.progress <= at && (f.loft < 2 || intercept.y < 3.12) {
          return CourtIntercept(point:Self.own(side,intercept.courtPosition),progress:at)
        }
      }
      let height = sin(t * .pi) * f.loft * 1.7
      if t > 0 && t < 0.95 && f.progress <= t*0.8 && (f.loft < 2 || (t > 0.5 && height <= 1.7)) {
        return CourtIntercept(point:f.courtPosition(at:t*0.8),progress:t*0.8)
      }
    }
    return CourtIntercept(point:f.contact,progress:1)
  }

  func contactGuide(_ side: Int) -> Vec? {
    if let target = serveReceiveTarget(side) { return target }
    if let target = outBallChaseTarget(side) { return target }
    guard phase == .live, let flight, flight.hitter != side, flight.fault == nil else { return nil }
    return intercept(side)
  }

  func contactWindow(_ side: Int, after progress: Double? = nil) -> BallContactWindow? {
    guard phase == .live, !isResolvingPoint, let flight, flight.power == nil else { return nil }
    if flight.fault != nil {
      guard side == 1, !settings.local, flight.isOutFlight, time >= reactAt else { return nil }
      let current = progress ?? flight.progress
      guard let volley = BallContactWindow.volley(flight: flight, player: players[side].pos,
        side: side, allowOutFlight: true), current <= volley.exit else { return nil }
      return volley
    }
    if side == 1 && !settings.local && flight.hitter == 0 && time < reactAt &&
      (flight.stroke == .volley || flight.stroke == .overhead) { return nil }
    if side == 1 && flight.hitter == 0 && flight.opponentError == .unreachable { return nil }
    if side == 1 && flight.dropReachable == false { return nil }
    if let effort = players[side].netEffort {
      if effort.serial == contactSerial {
        guard effort.reachable, (progress ?? flight.progress) <= effort.progress + 0.000001 else { return nil }
        return BallContactWindow(entry: effort.progress, exit: effort.progress, volley: effort.afterBounce != true,
          overhead: effort.stroke.overhead, netStroke: effort.stroke)
      }
      if time < effort.impactTime + effort.recovery { return nil }
    }
    if flight.rallyDive != nil { return nil }
    let window = BallContactWindow.next(flight: flight, player: players[side].pos, side: side, after: progress)
    if window?.netStroke == .dive && players[side].diveDecision == contactSerial { return nil }
    return window
  }

  mutating func prepareNetEffort(_ side: Int, flight f: BallFlight, dt: Double, overheadOnly: Bool = false) {
    guard players[side].netEffort == nil, assist == nil, queuedPower == nil,
      f.opponentError != .unreachable, f.dropReachable != false,
      let air = BallContactWindow.netOpportunity(flight: f, player: players[side].pos, side: side, after: f.progress),
      let stroke = air.netStroke, stroke.extended, !overheadOnly || (stroke.overhead && air.reachable) else { return }
    let remaining = max(0, f.time(at:air.entry) - f.elapsed)
    guard remaining <= (stroke == .jump ? 0.23 : 0.21) else { return }
    if stroke == .dive, remaining > 0 {
      // Let an approaching player run into an ordinary volley if there is still time.
      let player = players[side]
      let travel = min(remaining, player.pos.distance(to: player.destination) / max(0.001, player.velocity.length))
      let feet = Vec(x: player.pos.x + player.velocity.x * travel, y: player.pos.y + player.velocity.y * travel)
      if BallContactWindow.netOpportunity(flight: f, player: feet, side: side, after: f.progress)?.netStroke == .volley { return }
    }
    let target = f.worldBall(at: air.entry), from = players[side].pos
    let dx = Double(target.x) - from.x, dz = Double(target.z) - from.y
    let travel = min(stroke == .dive ? 0.94 : 0.34, hypot(dx, dz) * 0.55, (remaining + 0.1) * MatchPace.run.upperBound / 1.5)
    let scale = travel / max(0.01, hypot(dx, dz))
    let landing = Self.own(side, Vec(x: from.x + dx * scale, y: from.y + dz * scale))
    if stroke == .dive && !BallContactWindow.atNet(landing,side:side) { return }
    let timeNeeded = stroke == .jump ? max(0, Double(target.y)-2.66)/3.2 : max(0, hypot(dx,dz)-0.94)/5.5
    let reachable = air.reachable && remaining + dt >= timeNeeded
    // A well-read drop can be lifted after the bounce. Keep chasing if this
    // earlier airborne interception would leave the receiver on the ground.
    if f.dropReachable == true && !reachable { return }
    players[side].netEffort = NetEffort(stroke: stroke, serial: contactSerial, startTime: time-dt,
      impactTime: time-dt+remaining, progress: air.entry, from: from, landing: landing,
      target: target, reachable: reachable)
    players[side].destination = landing
  }
  mutating func end(_ winner: Int, reason: String, tip: String,
    random: () -> Double = { Double.random(in: 0..<1) }) {
    guard phase == .live else { return }
    let reaction = momentum.finishPoint(winner: winner, game: coach.gameIndex,
      againstOpponent: !settings.local, random: random)
    queuedPower = nil
    assist = nil
    if winner == 0 { awardPowerIfDue(random: random) }
    pointResolution = PointResolution(impact: flight.flatMap(FaultImpact.init), reaction: reaction,
      celebration: WinnerCelebration.select(winner:winner,flight:flight,previous:lastGesture,random:random))
    if flight?.serve == true, flight?.serveNumber == 2, flight?.fault != nil { pointResolution?.doubleFault = true }
    pointResolution?.longRally = (flight?.rallyReturns ?? max(0,rally-1)) > 8 ? true : nil
    pointResolution?.wasMatchPoint = scoring.isMatchPoint
    if let flight, flight.hitter == winner, flight.fault == nil,
       flight.timedInsideOut == true || pointResolution?.celebration == .saluteCrowd || pointResolution?.longRally == true {
      // Play the applause over the highlight without an extra live celebration.
      pointResolution?.highlightOvation = true
    }
    if presentsNetOvation, pointResolution?.impact?.isNet != false { pointResolution?.baselineWalk = BaselineWalk(side:winner,origin:players[winner].pos) }
    finishFaultFootwork()
    if flight?.hitter == winner && (flight?.stroke == .volley || flight?.stroke == .overhead) {
      tactics[winner].netWinners += 1
    }
    scoring.award(winner)
    if !settings.local && scoring.lastAward != .point { momentum.completedOpponentGame() }
    coach.finishPoint(award: scoring.lastAward, winner: winner, format: scoring.format, time: time)
    if isLiveCup {
      guestCoach?.finishPoint(award: scoring.lastAward, winner: winner, format: scoring.format, time: time)
      coach = coach.cupSnapshot
      guestCoach = guestCoach?.cupSnapshot
    }
    phase = scoring.winner == nil ? .point : .finished
    // Net exchanges never consumed a gameplay draw. Keep future rallies
    // deterministic by using a separate byte of the shared point ID.
    if presentsNetOvation, let point = coach.records.last {
      pointResolution?.netGesture = WinnerCelebration.draw(
        from:[.saluteCrowd,.doublePump,.chestTap,.cupEar,.racketSalute],avoiding:lastGesture,
        random:{ Double(point.id.uuid.1)/256 })
    }
    if presentsNetOvation || qualifiesForReplay(viewer:winner),
       let gesture = pointResolution?.netGesture ?? pointResolution?.celebration { lastGesture = gesture }
    var explanation = reason
    if winner == 1, let f = flight {
      if f.hitter == 0, f.fault != nil {
        if f.serve { explanation += " Use more spin and aim inside the service box." }
        else if let decision = players[0].lastReturn { explanation += " " + decision.lesson }
      } else if f.hitter == 1 && f.fault == nil && (f.expectedContactTime == nil || f.returnSwipeTiming != nil) {
        explanation += " Move toward yellow earlier."
      }
    }
    if let serveExplanation { explanation += " " + serveExplanation }
    feedback = Coaching(
      title: "\(name(winner)) won the \(scoring.lastAward.rawValue).", reason: explanation,
      tip: phase == .finished
        ? "Play again to start a new \(scoring.format == .tennis ? "set" : "tiebreak")." : tip)
    history.insert(feedback, at: 0)
  }
  /// A runaround drive contacts on the backhand half, with the ball on the
  /// racket side of the body, and crosses to the opposite half of the court.
  func isInsideOutForehand(side: Int, player: Vec, contact: Vec, aim: Vec) -> Bool {
    let direction = (side == 0) != athleteModel(side).leftHanded ? 1.0 : -1.0
    let middle = Self.width / 2
    return (contact.x - middle) * direction < -0.22
      && (contact.x - player.x) * direction > 0.16
      && (aim.x - middle) * direction > 0.26
  }

  /// Call the player's forehand on their racket-side half. Across the
  /// centre line, a player needs time and room to set up a runaround.
  func rallyDriveStance(_ side: Int, incoming: BallFlight, contact: CourtPoint3D,
                       arrival: Double = 0) -> StrokeStance? {
    let player = players[side]
    guard demo == nil, queuedPower == nil, incoming.hitter != side,
          incoming.fault == nil, incoming.power == nil, incoming.rallyDive == nil,
          !incoming.defendedAttack, player.netEffort?.serial != contactSerial else { return nil }
    if let setup = incoming.driveSetup { return setup.stance }
    let point = contact.courtPosition
    // An approaching player may intercept before the bounce. Until that
    // window opens, keep the close-range ready and volley reads together.
    if !incoming.serve && (attacking[side] || BallContactWindow.inServiceBox(point,side:side)) { return nil }
    let leftHanded = athleteModel(side).leftHanded
    let courtOffset = StrokeAnimation.racketSideOffset(
      ballX:point.x,from:Self.width/2,courtSide:side,leftHanded:leftHanded)
    if courtOffset >= 0 { return .forehand }

    // Estimate where the receiving move can settle before the unit turn.
    // Match footwork owns the actual run. This read only chooses the wing.
    let travel = player.pos.distance(to:player.destination)
    let beforeTurn = max(0,arrival-0.22)
    let plantReach = runningReach(side,toward:player.destination,in:beforeTurn)
    // A server's pace often leaves only a compact block. Read the feet at
    // impact so the finishing step does not change wings in the last tick.
    let projected = incoming.serve ? runningReach(side,toward:player.destination,in:arrival) : plantReach
    let fraction = travel > 0.01 ? min(1,projected/travel) : 0
    let feet = Vec(x:player.pos.x+(player.destination.x-player.pos.x)*fraction,
                   y:player.pos.y+(player.destination.y-player.pos.y)*fraction)
    let reach = StrokeAnimation.racketSideOffset(
      ballX:point.x,from:feet.x,courtSide:side,leftHanded:leftHanded)
    let canPlant = player.velocity.length <= 2.2 || (beforeTurn > 0 && plantReach >= travel)
    guard canPlant, feet.distance(to:point) <= 1.05,
          (0.57...1.55).contains(contact.y) else { return .backhand }
    // A returner already outside a serve can use the natural forehand.
    // The faster ball leaves no time for the extra runaround movement.
    if incoming.serve { return reach >= 0.08 ? .forehand : .backhand }

    let bounceTime = incoming.time(at:0.8)
    let incomingPace = incoming.launchPosition.distance(to:incoming.landing)/max(0.01,bounceTime)
    let recoveredCross = incoming.receiverResetAtWhite == true && incoming.kind == .cross
    guard incoming.stroke != .volley, incoming.stroke != .overhead, !attacking[incoming.hitter],
          incoming.elapsed + arrival >= 0.90, incomingPace <= (recoveredCross ? 24 : 19.5) else { return .backhand }
    let outsideRoom = incoming.receiverResetAtWhite == true ? 0.16 : 0.08
    return reach >= outsideRoom ? .forehand : .backhand
  }

  mutating func returnBall(_ side: Int, volley: Bool, overhead: Bool = false, timing: ReturnSwipeTiming? = nil, random: () -> Double)
  {
    if side == 1 { prepareOpponentReply(random: random) }
    guard let f = flight else { return }
    if side == 1 && f.opponentError == .unreachable { return }
    if side == 1 && f.dropReachable == false { return }
    let p = players[side]
    let contact = volley ? ball : f.driveSetup?.mark ?? f.contact
    let gap = f.serve && !volley ? min(p.pos.distance(to: contact), p.pos.distance(to: ball)) : p.pos.distance(to: contact)
    let speed = p.velocity.length
    let bot = side == 1 && !settings.local
    let effort = p.netEffort.flatMap { $0.serial == contactSerial && $0.reachable ? $0 : nil }
    let jumpLob = effort?.stroke == .jumpLob
    let defense = bot && f.defendedAttack && queuedPower == nil
    let smash = overhead && queuedPower == nil && demo == nil && !defense
    let swipeLanding = !bot && !jumpLob && p.swipeDepth != nil ? p.aim : nil
    let specialty = bot && demo == nil ? settings.opponentSpecialty : nil
    let easyBot = bot && settings.difficulty == .easy && specialty == nil
    let ordinaryBot = bot && !jumpLob && !smash && !defense
    let netReply = ordinaryBot ? f.approachReply : nil
    let dropReply = ordinaryBot && f.kind == .drop
    let signature = ordinaryBot && specialty != nil && !volley && !dropReply && netReply == nil
      && random() < AthleteSpecialty.signatureChance
    var aim = p.aim ?? Self.preset(side, p.kind, p.pos)
    var kind = p.kind
    if smash {
      aim = CourtTactics.openCourt(side:side,opponent:players[1-side].pos,overhead:true)
      kind = .cross
    } else if dropReply {
      aim = Vec(x: Self.width / 2, y: Self.length - 0.55)
      kind = .lob
    } else if let netReply {
      switch netReply {
      case .lob:
        aim = Vec(x: clamp(players[0].pos.x + (random() - 0.5) * 2.6, 1.3, 6.93),
          y: Self.length - 0.4 - random() * 0.8)
        kind = .lob
      case .passing:
        let right = abs(players[0].pos.x - Self.width / 2) < 0.8
          ? random() < 0.5 : players[0].pos.x < Self.width / 2
        aim = Vec(x: right ? 7.1 + random() * 0.5 : 0.6 + random() * 0.5,
          y: Self.length - 0.8 - random() * 1.3)
        kind = .line
      case .volley, .miss:
        let cover = CourtTactics.netCoverage(side: 0, opponentContact: p.pos)
        aim = Vec(x: clamp(cover.x + (random() - 0.5) * 1.4, 1.2, 7.03),
          y: Self.net + 6.5 + random() * 1.2)
        kind = .cross
      }
    } else if ordinaryBot, let specialty {
      (aim, kind) = specialty.reply(incoming: f, contact: p.pos, opponent: players[0].pos,
                                    volley: volley, difficulty: settings.difficulty, signature: signature, riskScale: settings.botRiskScale, random: random)
      if !signature {
        (aim, kind) = settings.slamReply((aim, kind), incoming:f, contact:p.pos, opponent:players[0].pos,
                                         volley:volley, random:random)
      }
    } else if easyBot && ordinaryBot {
      aim = Self.preset(side, .cross, p.pos)
      kind = .cross
    } else if ordinaryBot {
      let open = players[0].pos.x < 4.115 ? 7.73 : 0.5
      var x = random() < settings.style.risk * settings.botRiskScale ? open : (p.pos.x < 4.115 ? 6.6 : 1.6)
      if settings.style == .retriever { x = clamp(8.23 - players[0].pos.x, 1.5, 6.73) }
      aim = Vec(
        x: clamp(x + (random() - 0.5) * 0.5, 0.2, 8.03),
        y: 23.77 - (approach && p.pos.y > 5 ? 5 : settings.style.depth))
      if settings.style == .retriever { kind = .lob }
    }
    if ordinaryBot && specialty == nil && !dropReply && netReply == nil {
      if random() < settings.difficulty.shortBallChance {
        aim.y = Self.length - 6.2 - random() * 1.8
        kind = .cross
      } else {
        aim.y = max(aim.y, Self.length - 3.2)
      }
    }
    if bot && queuedPower == .overhead {
      aim = Vec(x: players[0].pos.x, y: Self.net + 5)
      kind = .lob
    }
    if ordinaryBot && specialty == nil && !easyBot && kind == .cross && !dropReply && netReply == nil {
      let diagonal = (p.pos.x - Self.width / 2) * (aim.x - Self.width / 2) < 0
      if !diagonal { kind = .line }
      else if aim.y < Self.length - 5 && min(aim.x, Self.width - aim.x) < 1 { kind = .angle }
    }
    let guideGap = p.pos.distance(to: intercept(side))
    let onTime = guideGap <= Self.contactRadius + 0.000001
    let lineApproach =
      settings.allCourtTraining && !settings.local && side == 0
      && p.swipeDepth == nil && p.tappedLanding == nil && onTime && kind == .line && !f.serve && !volley && !overhead
    if !bot && kind == .line && !(volley && p.aim != nil) {
      aim = f.serve && f.serveNumber == 1
        ? Self.aim(side, players[1 - side].pos) : Self.preset(side, .line, p.pos)
    }
    if !bot && (kind == .drop || kind == .slice) {
      aim = Self.preset(side, kind, p.pos)
    }
    if !bot && (volley || overhead) && p.aim == nil {
      aim = CourtTactics.openCourt(side: side, opponent: players[1 - side].pos, overhead: overhead)
    }
    if !smash, let target = p.tappedLanding { aim = target }
    var quality = demo == nil && !overhead ? p.rallyContact(gap: gap) : .neutral
    if timing != nil && quality == .stretched { quality = .neutral }
    if volley && quality == .planted { quality = .neutral }
    if effort?.stroke == .dive {
      quality = .diving
    }
    if quality == .diving && !dropReply {
      kind = .lob
      aim = Vec(x: Self.width / 2, y: side == 0 ? 3.8 : Self.length - 3.8)
    } else if quality == .stretched && !dropReply && kind != .drop && queuedPower == nil {
      // A runner can borrow pace to block but cannot drive deep from full stretch.
      let depth = side == 0 ? aim.y : Self.length - aim.y
      let short = max(5.3, depth)
      aim.y = side == 0 ? short : Self.length - short
    }
    if let swipeLanding, quality != .diving { aim = swipeLanding }
    if jumpLob {
      kind = .lob
      aim = Vec(x: Self.width/2, y: side == 0 ? 2.2 : Self.length-2.2)
      quality = .stretched
    }
    let lateBlock = timing == .lateBlock
    if lateBlock {
      kind = .cross
      let depth = 7.2
      aim = Vec(x: clamp(aim.x, 2.7, Self.width - 2.7), y: side == 0 ? depth : Self.length - depth)
      quality = .stretched
    }
    if defense { kind = .lob }
    let defensiveLob = defense || jumpLob || quality == .diving
    if kind == .lob, queuedPower == nil, demo == nil, p.tappedLanding == nil {
      // Normal lobs use central service-box targets without repeating the last placement.
      let indices = Self.lobTargets.indices.filter { $0 != lastLobPlacement }
      let choice = indices[Int(clamp(random(), 0, 0.999999) * Double(indices.count))]
      lastLobPlacement = choice
      aim = Self.lobTarget(side, choice)
      if defensiveLob {
        // A rushed loft needs more length to clear a player already at the net.
        aim.y = side == 0 ? min(aim.y, Self.net - 5.25) : max(aim.y, Self.net + 5.25)
      }
    }
    let namedBackhand = ordinaryBot && settings.avatarBot != nil && !volley && !dropReply && netReply == nil
      && [.cross, .line, .angle].contains(kind)
      && StrokeAnimation.baselineStance(ballX: ball.x, playerX: p.pos.x, courtSide: side,
                                      leftHanded: athleteModel(side).leftHanded, style: .groundstroke,
                                      defensive: false) == .backhand
    let pressuredBackhand = !onTime || p.settled < 0.18 || speed >= 2.2
    let backhandError = namedBackhand ? settings.backhandError(pressured: pressuredBackhand) : 0
    if namedBackhand && pressuredBackhand {
      aim.x += (Self.width / 2 - aim.x) * backhandError * 2
      aim.y = max(Self.net + 1, aim.y - 7 * backhandError)
    }
    let risk = Self.red(aim)
    let settled = onTime && p.settled >= 0.18 && speed < 2.2
    attempts[side] += 1
    if settled { balanced[side] += 1 }
    // Reaching the ring guarantees a swing. Placement is a separate decision for both players.
    let contactChance = timing != nil || quality == .diving || bot || onTime || volley ? 1 : Self.contactChance(
      settings.difficulty, settled: p.settled, gap: gap, speed: speed, risky: risk)
    let controlledFeed = bot && ((overhead && f.isDefensiveLob) || dropReply || f.kind == .slice || f.trainingApproach
      || netReply == .volley || queuedPower == .overhead)
    let redirect = !f.serve && CourtTactics.redirects(from: f.from, at: p.pos, to: aim)
    let netAttack = !lateBlock && (smash || volley) && !defense && !jumpLob && quality != .diving && queuedPower == nil && demo == nil
    let decision = ReturnDecision(shot: kind, redirected: redirect,
      shorterSide: redirect && CourtTactics.courtLength(from: p.pos, toward: aim, side: side) + 0.35
        < CourtTactics.courtLength(from: p.pos, toward: f.from, side: side),
      split: !bot && p.splitForReturn == contactSerial,
      baseAccuracy: swipeLanding != nil || quality == .diving || demo != nil || controlledFeed
        ? 1 : CourtTactics.landingChance(kind: kind, redirects: redirect),
      swipeTiming: timing, netAttack: netAttack ? true : nil)
    if !bot { players[side].lastReturn = decision }
    let placementChance = settings.placementChance(decision.accuracy, bot: bot)
    let forcedMiss = bot && f.opponentError != nil && queuedPower != .overhead
    let missedContact = !jumpLob && contactChance < 1 && random() >= contactChance
    if !jumpLob && swipeLanding != nil && missedContact {
      end(f.hitter, reason: "\(name(side)) didn't reach the ball in time.",
          tip: "Move toward the contact circle earlier.", random: random)
      return
    }
    // A playable attacking net stroke gets one placement roll. A defensive
    // pickup and a special power retain their own rules.

    let miss: Bool
    if defense || lateBlock {
      miss = false
    } else if bot && settings.avatarBot != nil {
      // Use one error schedule for named opponents so placement and
      // net attack rolls cannot stack extra unforced errors.
      miss = !jumpLob && forcedMiss
    } else if netAttack {
      let specialistAtNet = specialty == .serveAndVolley && p.pos.y >= ServeGeometry.serviceLine
      let chance = bot ? settings.botNetMissChance(specialistAtNet: specialistAtNet) : NetExchange.missChance
      miss = random() < chance
    } else if let timing {
      miss = timing.mishitChance > 0 && random() < timing.mishitChance
    } else {
      miss = !jumpLob && (forcedMiss || missedContact
        || (placementChance < 1 && random() < 1 - placementChance))
    }
    let reason =
      lateBlock ? "Late contact floated a short ball into the middle of the court."
      : defense ? "Opponent scrambled back a defensive lob."
      : netAttack ? (miss ? "The net attack missed." : "Clean attacking contact.")
      : timing == .slightlyLate ? (miss ? "The swipe finished just after the bounce and the return was mishit." : "The swipe was slightly late, but the return landed cleanly.")
      : timing == .clean ? "The return was ready by the bounce."
      : smash ? (miss ? "The overhead smash missed." : "The overhead smash landed in the open court.")
      : miss ? "\(name(side)) missed the \(kind.rawValue.lowercased()) shot."
      : jumpLob ? "A running jump lifted a defensive lob."
      : quality == .diving ? "A full-stretch dive lifted a defensive lob."
      : quality == .stretched && !dropReply ? "A late contact took pace off the return."
      : dropReply
      ? "Opponent chased your drop shot and lifted a lob."
      : netReply != nil
        ? "Opponent read your approach and played \(netReply == .lob ? "a lob" : netReply == .passing ? "a passing shot" : netReply == .miss ? "a pressured error" : "a softer volley feed")."
      : easyBot ? "The Easy opponent played crosscourt."
        : onTime && !bot
          ? "On-time contact inside the yellow guide."
          : settled
            ? "Balanced contact with quiet feet."
            : gap > 0.85
              ? String(format: "Stretched %.1f m from the ball.", gap)
              : speed >= 2.2 ? "Still running through contact." : "Too late to settle the feet."
    var fault: String?
    if miss {
      if bot, let planned = f.opponentError { fault = planned.rawValue }
      else { fault = ["net", "wide", "long"][Int(clamp(random(), 0, 0.999999) * 3)] }
      if bot && settings.avatarBot != nil && f.serve { opponentErrors.recordServeReturnMiss() }
    }
    var exchange = f.netExchange
    if !settings.local && !bot && netAttack && !miss {
      if exchange == nil { exchange = NetExchange(random: random) }
      exchange?.attacks += 1
      if exchange?.wantsLob == true && p.aim == nil {
        // An instinctive body attack gives the defender a running chance.
        // Preserve deliberate placement even when it beats the defender.
        let defender = players[1]
        let towardMiddle = defender.pos.x < Self.width / 2 ? 1.0 : -1.0
        let direction = abs(defender.velocity.x) < 1 ? towardMiddle : (defender.velocity.x > 0 ? 1.0 : -1.0)
        // On the next smash the defender is often still recovering from
        // the dive. Lead that stride instead of demanding a full reversal.
        let pickup = Vec(x:clamp(defender.pos.x + 1.65*direction,0.35,Self.width-0.35),
                         y:defender.pos.y + 0.16*defender.velocity.y)
        let depth = min(Self.net - 1, max(0.25, pickup.y + 1.83))
        aim = Self.aim(side, pickup.projected(from: f.position, toDepth: depth))
      }
    }
    players[side].aim = nil
    players[side].tappedLanding = nil
    players[side].swipeDepth = nil
    players[side].swingStrength = nil
    if !bot { players[side].kind = .cross }
    if overhead { tactics[side].overheads += 1 } else if volley { tactics[side].volleys += 1 }
    if !bot && (volley || overhead)
      && (aim.x - Self.width / 2) * (players[1 - side].pos.x - Self.width / 2) < 0
    {
      tactics[side].openCourtShots += 1
    }
    let title: String
    if lateBlock { title = "Late contact. Short reply." }
    else if netAttack { title = miss ? "Net attack missed." : "Clean net attack." }
    else if timing == .slightlyLate { title = miss ? "Late swipe. Mishit." : "Late swipe. Clean return." }
    else if miss { title = "Shot missed." }
    else if timing == .clean || onTime && !bot { title = "On time. Clean return." }
    else { title = settled ? "Early feet. Quiet contact." : "Give yourself more time." }
    feedback = Coaching(title: title, reason: reason,
      tip: risk ? "A red-zone target leaves less margin." : "Recover toward the coverage ring.")
    let driveStance = rallyDriveStance(side,incoming:f,contact:f.worldBall(at:f.progress))
    launch(
      side, aim: aim, kind: kind, fault: fault,
      explanation: reason,
      stroke: defense ? .lob : overhead ? .overhead : quality == .diving ? .lob : volley ? .volley : kind == .lob ? .lob : .groundstroke,
      trainingApproach: lineApproach && !miss, trainingReply: netReply != nil || dropReply, finalizeFlight:false, signaturePlay:signature)
    if p.tappedLanding != nil { flight?.tappedShot = true }
    if var outgoing = flight, outgoing.stroke == .groundstroke {
      outgoing.rallyDriveStance = driveStance
      if f.driveSetup != nil && effort == nil { outgoing.steppedIntoDrive = true }
      if driveStance == .forehand, !f.serve, kind == .cross || kind == .angle, p.tappedLanding == nil, !miss,
         quality != .stretched, quality != .diving,
         isInsideOutForehand(side:side,player:p.pos,contact:outgoing.launchPosition,aim:aim) {
        outgoing.insideOutForehand = true
      }
      flight = outgoing
    }
    if jumpLob {
      flight?.jumpLob = true
      flight!.loft = 3.3
    }
    if effort?.stroke == .dive && !miss {
      flight!.loft = max(flight!.loft, 2.65)
    }
    if quality != .diving && netReply == .volley && !volley {
      flight!.loft = 0.9
    } else if quality != .diving && netReply == .passing {
      flight!.loft = 0.85
    }
    if side == 1 && demo == nil {
      let backhand = (flight!.strikeOrigin?.x ?? Float(p.pos.x)) > Float(p.pos.x)
      let reply = ScoutedReply(stretched: quality == .stretched || quality == .diving,
        short: Self.isShortBall(flight!, receiving: 0), backhand: backhand)
      scoutedReplies = Array(((scoutedReplies ?? []) + [reply]).suffix(12))
    }
    flight!.contactQuality = quality
    if !bot, let strength = p.swingStrength { flight?.swingStrength = strength }
    if !settings.local, queuedPower == nil, demo == nil {
      if defense {
        exchange?.lobsReturned += 1
      } else if !bot && !netAttack {
        exchange = nil
      }
      flight?.netExchange = exchange
      if flight?.defendedAttack == true {
        chaseNetAttack()
      } else if !bot && netAttack && !miss && exchange?.exhausted == true {
        // The defender has spent their saves. Let the last clean attack play out.
        flight?.opponentError = .unreachable
        flight?.opponentReplyPrepared = true
      }
    }
    if kind == .lob, !miss, queuedPower == nil, demo == nil, var lob = flight {
      let release = Double(lob.launchPoint.y)
      let apex = max(release + (defensiveLob ? 1.4 : 1.18), defensiveLob ? 3.95 : 3.12)
      // A low contact near the net still needs clearance as it crosses the tape.
      lob.setLobArc(apex: apex)
      if let crossing = CourtNet.crossing(from:lob.launchPosition,to:lob.landing),
         (0.03...0.97).contains(crossing.fraction) {
        let progress = 0.8*crossing.fraction
        let clearance = CourtNet.height(at:crossing.x)+0.16
        if lob.altitude(at:progress) < clearance {
          let fraction = lob.time(at:progress)/lob.time(at:0.8)
          let hang = sqrt((clearance-release*(1-fraction))/(4.905*fraction*(1-fraction)))
          let riseSpeed = max(0,4.905*hang-release/hang)
          lob.setLobArc(apex:release+riseSpeed*riseSpeed/19.62)
        }
      }
      flight = lob
    } else if demo == nil {
      let effort = p.swingStrength ?? clamp((quality.pace-0.8)/0.4,0,1)
      let pace: Double
      switch kind {
      case .lob, .drop: pace = 40 + 2*effort
      case .slice: pace = 41 + 4*effort
      default: pace = smash ? 50 : 42 + 8*effort
      }
      let stylePace = specialty.map { 9 * ($0.baseStyle.pace - 1) - ($0 == .pusher ? 2 : 0) } ?? 0
      let calibratedPace = bot && !smash ? pace + 20 * (settings.botPaceScale - 1) : pace
      let speed = lateBlock ? 30 : calibratedPace + stylePace + (smash ? 0 : 5 * (settings.surface.pace - 1))
      let earnedInsideOut = flight?.insideOutForehand == true && settled && timing == .clean
        && !bot && !lateBlock && queuedPower == nil && flight?.fault == nil
      if earnedInsideOut { flight?.timedInsideOut = true }
      let insideOutBoost = earnedInsideOut ? 1.2 : 1
      let scale = (queuedPower == nil && !smash ? settings.rallySpeedScale(for: side) : 1) * insideOutBoost
      if lateBlock, var reply = flight {
        _ = reply.shapeDrive(overNetAt: 1.40, speed: speed)
        flight = reply
      } else if var drive = flight, drive.stroke == .groundstroke, [.cross,.line,.angle].contains(kind),
         !bot, !controlledFeed, queuedPower == nil, !drive.trainingApproach, !drive.trainingReply,
         drive.fault == nil, p.swingStrength != nil {
        let firm = max(0,2*(effort-0.5))
        let height = 1.04 + (onTime ? 0.09 : 0) - (timing == .slightlyLate ? 0.11 : 0)
          - (quality == .stretched ? 0.08 : 0) - 0.06*firm
        if drive.shapeDrive(overNetAt:height,speed:speed,scale:scale) {
          drive.insideOutForehand = nil
          drive.timedInsideOut = nil
          feedback = Coaching(title:"Caught the net tape.", reason:drive.explanation,
            tip:"Aim crosscourt for more net clearance, or take the line with cleaner contact.")
        }
        flight = drive
      } else if var drive = flight, bot, settings.avatarBot != nil, !volley, !smash,
                drive.stroke == .groundstroke, drive.fault == nil, queuedPower == nil,
                !drive.trainingReply, drive.launchPosition.distance(to:drive.landing) >= 17 {
        drive.setRallySpeed(mph:speed, scale:scale)
        let arrival = BallContactWindow.groundstroke(flight:drive, player:drive.contact)?.entry ?? 1
        let target = settings.avatarDriveTime(quality) / settings.surface.pace
        drive.setRallySpeed(mph:speed, scale:scale * clamp(drive.time(at:arrival)/target, 0.70, 1.50))
        flight = drive
      } else { flight?.setRallySpeed(mph:speed,scale:scale) }
    }
    if side == 0 || isLiveCup {
      assessCoachReturn(side:side,incoming:f,aim:aim,kind:kind,clean:flight?.fault == nil,explicit:p.aim != nil)
    }
    planNetPlay()
    registerCoachFlight()
    if !bot {
      if volley && !overhead && !miss && abs(p.pos.y - Self.net) <= Self.net - ServeGeometry.serviceLine {
        players[side].madeNetVolley = true
      }
      // The post-stroke movement assist respects a manual recovery command.
      approachAvailable[side] = flight?.returnedShortBall == true
      followingApproach[side] = false
    }
  }

  mutating func updateFootwork(_ dt: Double, humanReceiver: Int? = nil, only runner: Int? = nil) {
    for i in 0...1 {
      if let runner, runner != i { continue }
      if phase == .serving && servePreparation?.server == i { continue }
      if let flight, flight.isFirstServeFault, !flight.isOutFlight, flight.hitter != i {
        players[i].destination = players[i].pos
        players[i].velocity = .zero
        players[i].netEffort = nil
        continue
      }
      if var landing = serveLanding, landing.server == i {
        landing.elapsed = min(ServeLanding.duration, landing.elapsed + dt)
        let position = landing.position
        players[i].velocity = Vec(x: (position.x - players[i].pos.x) / max(dt, 0.000001),
          y: (position.y - players[i].pos.y) / max(dt, 0.000001))
        players[i].pos = position
        players[i].settled = 0
        serveLanding = landing.progress >= 1 ? nil : landing
        if landing.progress >= 1 {
          if players[i].destination == landing.to { players[i].velocity = .zero }
          landingSerial += 1
          if flight?.fault == nil { players[i].servedAndLandedAt = time }
        }
        continue
      }
      // Let the lead leg receive the stroke before the automatic recovery.
      // An explicit run or a follow-in remains available immediately.
      if let outgoing = flight, outgoing.hitter == i, outgoing.steppedIntoDrive == true,
         outgoing.elapsed < DriveSetup.followThrough, players[i].recoveryFlight != contactSerial,
         players[i].destination == players[i].lastHittingPosition || (i == 1 && !settings.local),
         !followingApproach[i] {
        let v = players[i].velocity
        let stop = min(1,dt*15/max(0.001,v.length))
        players[i].velocity = Vec(x:v.x*(1-stop),y:v.y*(1-stop))
        players[i].pos = Self.own(i,Vec(x:players[i].pos.x+v.x*dt*(1-stop),y:players[i].pos.y+v.y*dt*(1-stop)))
        continue
      }
      let route = (i == 0 || settings.local) ? committedRun(i) : nil
      let guided = players[i].receiveFlight == contactSerial
      if let flight, flight.hitter != i, let plan = flight.rallyDive, players[i].netEffort == nil {
        players[i].destination = plan.takeoff
      } else if guided, players[i].netEffort == nil, let yellow = contactGuide(i) {
        let target = Self.own(i,yellow)
        players[i].destination = humanReceiver == i && route == nil
          ? flight.map { forehandFootworkTarget(i,incoming:$0,toward:target) } ?? target : route ?? target
        if route != nil { flight?.bounceDestinations?[i] = players[i].destination }
      } else if let route {
        players[i].destination = route
      }
      // Only a run explicitly targeting white follows a revised intercept.
      // Never pull a manual destination or a net approach back to the line.
      if players[i].recoveryFlight == contactSerial, let mark = players[i].recoveryMark,
         players[i].destination == mark, let white = recoveryGuide(i), white != mark {
        players[i].destination = white
        players[i].recoveryMark = white
        if flight?.bounceDestinations != nil { flight?.bounceDestinations?[i] = white }
      }
      var p = players[i]
      if i == humanReceiver, flight?.driveSetup == nil {
        p.destination.y = receivingDepth(p.destination.y, side: i)
      }
      if let effort = p.netEffort {
        if time < effort.impactTime + effort.recovery {
          var next = Self.own(i, effort.position(at: time))
          if i == humanReceiver { next.y = receivingDepth(next.y, side: i) }
          next = MatchPace.step(from:p.pos,toward:next,during:dt)
          players[i].velocity = Vec(x: (next.x-p.pos.x)/max(0.00001,dt), y: (next.y-p.pos.y)/max(0.00001,dt))
          players[i].pos = next
          players[i].settled = 0
          continue
        }
        if (effort.stroke == .jumpLob || effort.fullExtension == true), p.destination.distance(to:effort.landing) < 0.02 {
          p.destination = p.pos
          players[i].destination = p.pos
        }
        players[i].netEffort = nil
        p.netEffort = nil
      }
      let setup = flight.flatMap { $0.hitter != i ? $0.driveSetup : nil }
      let d = p.pos.distance(to: p.destination)
      let (maxSpeed,acceleration,effort) = runningLimits(i,toward:p.destination,distance:d,settingDrive:setup != nil)
      // A tap can split and queue a run together; the hop must not stall that run.
      let splitting = (!guided || d == 0) && d <= Self.contactRadius && time >= splitStarted[i] && time < splitStarted[i] + 0.18
      // Give a fast lateral receiver a longer braking runway for the
      // final plant when the predicted contact leaves time to settle.
      let lateral = abs(p.destination.x-p.pos.x) > abs(p.destination.y-p.pos.y)*1.35
      let earlyArrival = guided && lateral && d < 1.70 && p.velocity.length > 1.65
        && flight.map { incoming in
          incoming.hitter != i && !incoming.serve && incoming.power == nil && incoming.fault == nil
            && incoming.duration-incoming.elapsed > d/maxSpeed+0.23
        } == true
      let desired: Vec
      let rate: Double
      if let setup, let incoming = flight, p.destination == setup.mark {
        (desired,rate) = setup.velocity(for:p, incoming:incoming, bot:i == 1 && !settings.local,
          distance:d, speedLimit:splitting ? 0 : maxSpeed, acceleration:acceleration, dt:dt)
      } else {
        let braking = acceleration*(earlyArrival ? 0.78 : 1)
        let speed = splitting ? 0 : min(maxSpeed,sqrt(2*braking*d))
        desired = d > 0.02 ? Vec(x:(p.destination.x-p.pos.x)*speed/d,y:(p.destination.y-p.pos.y)*speed/d) : .zero
        rate = acceleration
      }
      let change = p.velocity.distance(to: desired)
      let fraction = change > 0 ? min(1, rate * dt / change) : 1
      p.velocity.x += (desired.x - p.velocity.x) * fraction
      p.velocity.y += (desired.y - p.velocity.y) * fraction
      let resetting = p.recoveryFlight == contactSerial || followingApproach[i]
      let crosses = dt * (p.velocity.x * (p.destination.x - p.pos.x) + p.velocity.y * (p.destination.y - p.pos.y)) >= d * d
      let landed = setup == nil && (guided || resetting || route != nil) && (d <= 0.02 || crosses)
      if landed {
        p.pos = p.destination
        p.velocity = .zero
      } else {
        p.pos = Self.own(i, Vec(x: p.pos.x + p.velocity.x * dt, y: p.pos.y + p.velocity.y * dt))
      }
      if i == humanReceiver, setup == nil {
        let allowed = receivingDepth(p.pos.y, side: i)
        if allowed != p.pos.y {
          p.pos.y = allowed
          p.velocity.y = 0
        }
      }
      if demo == nil && phase.isPlaying {
        p.expendEnergy(pace: effort, distance: p.pos.distance(to: players[i].pos), dt: dt, late: lateMatch)
      }
      if d < 0.15 { p.runPace = nil }
      if abs(p.pos.y - Self.net) > Self.net - ServeGeometry.serviceLine { p.madeNetVolley = nil }
      p.settled =
        p.pos.distance(to: intercept(i)) <= 0.85 && p.velocity.length < 2.2 ? p.settled + dt : 0
      players[i] = p
    }
  }

  mutating func step(_ delta: Double, interactiveRally: Bool = false, random: () -> Double = { Double.random(in: 0..<1) }) {
    if demo != nil { stepShotDemo(delta); return }
    guard needsSimulation else { return }
    let dt = clamp(delta, 0, 0.04)
    time += dt
    if isResolvingPoint { stepPointResolution(dt); return }
    startArmedPower()
    if phase == .serving { stepServe(dt, random: random); return }
    if assist != nil { stepAssistedContact(dt, random: random); return }
    if queuedPower == .overhead, flight?.hitter == 1, flight?.fault == nil {
      alignForPower(.overhead)
      stepAssistedContact(dt, random: random)
      return
    }
    guard flight != nil else { return }
    if interactiveRally, let incoming = flight, incoming.elapsed == 0, incoming.isDeepDrive,
       queuedPower == nil, !attacking[1-incoming.hitter] {
      let mark = deepReceiveMark(1-incoming.hitter,incoming:incoming)
      flight?.contact = mark
    }
    if flight?.power == nil { prepareOpponentReply(contestEveryBall: interactiveRally, random: random) }
    if let shot = flight, shot.elapsed == 0 {
      // The tactical reply can change the landing after launch.
      planNetPlay()
    }
    // Commit the first read to this incoming ball. A runner crossing the
    // service line should not repeatedly reverse between volley and bounce.
    // After an airborne chance passes, pursue the rebound.
    if interactiveRally, !settings.local, let incoming = flight, incoming.hitter == 0,
       incoming.opponentIntercept == nil, incoming.fault == nil, incoming.power == nil {
      let read = readInterception(1,flight:incoming)
      flight?.opponentIntercept = read
    }
    if interactiveRally, flight!.progress >= 0.8 { lockRunsAtBounce() }
    let receiver = 1 - flight!.hitter
    let humanReceiving = interactiveRally && (receiver == 0 || settings.local)
    let manualStrike = humanReceiving && flight!.power == nil && flight!.fault == nil && queuedPower == nil
    if interactiveRally, var shot = flight, shot.elapsed == 0 {
      if manualStrike, shot.rallyDive == nil, !showsGoldenContact(receiver) {
        shot.extendReceiveWindow(to: players[receiver].pos.y, side: receiver)
      }
      shot.driveSetup = driveSetup(receiver,incoming:shot)
      flight = shot
    }
    if manualStrike && flight!.expectedContactTime == nil {
      let shot = flight!
      let mark = committedRun(receiver) ?? intercept(receiver)
      let target = Self.own(receiver,Vec(x:mark.x,y:receivingDepth(mark.y,side:receiver)))
      let stance = committedRun(receiver) == nil ? forehandFootworkTarget(receiver,incoming:shot,toward:target) : target
      players[receiver].destination = stance
      dropGestureEpoch[receiver] = contactSerial
      players[receiver].recoveryFlight = nil
      let entry = shot.driveSetup?.progress ?? BallContactWindow.next(flight:shot,player:stance,side:receiver)?.entry ?? 1
      flight?.expectedContactTime = shot.time(at: entry)
    }
    let current = flight!
    let guidedChase = manualStrike && players[receiver].receiveFlight == contactSerial
    if let planned = current.rallyDive {
      approachRallyDive(planned,shot:current,side:receiver)
    } else if current.defendedAttack {
      defendNetAttack(current)
    } else if guidedChase {
      attemptRunningDive(receiver, incoming: current, guided: true)
    } else if interactiveRally {
      prepareJumpLob(receiver, incoming: current, dt: dt)
    }
    let saving = players[receiver].netEffort.map {
      $0.serial == contactSerial && ($0.fullExtension == true || $0.stroke == .jumpLob || (guidedChase && $0.stroke == .dive && $0.afterBounce == true))
    } ?? false
    let hasStroke = manualStrike && !saving && players[receiver].swingStrength != nil
    let timing: ReturnSwipeTiming?
    if hasStroke, isLiveCup, let finished = current.swipeFinishedAt {
      timing = finished <= current.time(at: 0.8) + 1.0 / 30 ? .clean : .lateBlock
    } else {
      timing = hasStroke ? current.returnSwipeTiming : nil
    }
    let swingReady = saving || !manualStrike || timing != nil
    // Airborne finishes have their own contact clock. The player still has
    // to reach the ball, but a bounce-timed groundstroke is unnecessary.
    let attackingVolley = attacking[receiver] || BallContactWindow.atNet(players[receiver].pos,side:receiver) || (manualStrike && current.swipeFinishedAt != nil && players[receiver].aim != nil)
    let readAirBall = attackingVolley || current.kind == .lob
    if current.rallyDive == nil && !current.defendedAttack && current.bounceDestinations == nil && (swingReady || readAirBall) && (settings.local || receiver == 0 || time >= reactAt) {
      prepareNetEffort(receiver, flight: current, dt: dt, overheadOnly: !swingReady && !attackingVolley)
      if swingReady { attemptRunningDive(receiver, incoming: current) }
    }
    if current.power == nil && !settings.local && receiver == 1 &&
      (current.defendedAttack || (interactiveRally && settings.avatarBot == nil)
        || ((interactiveRally || current.bounceDestinations == nil) && time >= reactAt)) {
      if botChasesOut, time >= reactAt {
        players[1].recoveryFlight = nil
        players[1].destination = contactWindow(1) == nil ? Self.own(1, current.contact) : players[1].pos
      }
      else if current.fault == nil {
        players[1].recoveryFlight = nil
        let target = Self.own(1,intercept(1))
        players[1].destination = interactiveRally ? forehandFootworkTarget(1,incoming:current,toward:target) : target
        if !interactiveRally, let miss = current.missedChaseTarget { players[1].destination = miss }
      }
    }
    if interactiveRally { startAssistedMovement(current.hitter) }
    updateFootwork(dt, humanReceiver: humanReceiving && !current.isOutFlight ? receiver : nil)
    updateCoachApproaches()
    updateCoachRecovery()
    flight!.elapsed = current.elapsed + dt
    var f = flight!
    let progress = f.progress
    if isLiveCup && manualStrike,
       let contact = BallContactWindow.cupPickup(flight: f, player: players[receiver].pos, side: receiver,
         from: current.progress, through: progress) {
      f.lastCupContact = f.time(at: contact)
      flight?.lastCupContact = f.lastCupContact
    }
    // Resolve a swept air contact before counting a bounce in the same display frame.
    let window = contactWindow(receiver, after: current.progress)
    let preparesContact = swingReady || window?.overhead == true || (attackingVolley && window?.volley == true)
    if let window, preparesContact, f.time(at:window.entry)-f.elapsed <= 0.18 {
      plantAssistedApproach(f.hitter)
    } else if current.progress < 1, progress >= 1, !manualStrike,
              players[receiver].pos.distance(to:f.contact) <= 1.35 {
      plantAssistedApproach(f.hitter)
    }
    if manualStrike && !isLiveCup && !saving && timing == nil && f.elapsed > f.swipeDeadline {
      flight?.missedSwingWindow = true
    }
    if let window, window.volley || window.netStroke != nil,
       swingReady || window.overhead || (attackingVolley && window.volley), progress + 0.000001 >= window.entry {
      let impact = min(progress, max(window.entry, window.exit))
      flight!.elapsed = f.time(at:impact)
      let hit = f.worldBall(at: impact)
      ball = Vec(x: Double(hit.x), y: Double(hit.z))
      returnBall(receiver, volley: window.volley, overhead: window.overhead, timing: window.overhead ? nil : timing, random: random)
      return
    }
    if current.progress < 0.8 && progress >= 0.8 {
      bounceSerial += 1
      plantApproachAtBounce(f.hitter)
      if interactiveRally { lockRunsAtBounce() }
    }
    ball = f.position
    if let power = f.power {
      if progress >= 1 { end(0, reason: "\(power.rawValue) winner.", tip: "", random: random) }
      return
    }
    if let fault = f.fault, progress >= 0.8 {
      // Preserve the exact impact frame. Presentation continues independently after the point ends.
      flight!.elapsed = f.time(at:0.8)
      ball = f.landing
      if f.serve && f.serveNumber == 1 {
        phase = .serveFault
        pointResolution = PointResolution(impact: FaultImpact(flight: f))
        coach.receiving = nil
        coach.firstServeWasWide = nil
        guestCoach?.receiving = nil
        guestCoach?.firstServeWasWide = nil
        finishFaultFootwork()
        for side in players.indices { players[side].netEffort = nil }
        return
      }
      end(
        receiver,
        reason: f.serve && f.serveNumber == 2 ? "Double fault. The second serve \(fault == "net" ? "hit the net" : "landed " + fault)."
          : "\(name(f.hitter) == "You" ? "Your" : name(f.hitter) + "'s") shot \(fault == "net" ? "hit the net" : "landed " + fault).",
        tip: receiver == 0
          ? "Keep moving early and aim into open court."
          : "Aim farther inside the lines on your next shot.", random: random)
      return
    }
    if swingReady, let window, window.netStroke == nil,
      progress + 0.000001 >= window.entry
    {
      if let setup = f.driveSetup, current.progress <= setup.progress, window.entry <= setup.progress,
         setup.progress <= window.exit, progress >= setup.progress {
        flight!.elapsed = f.time(at:setup.progress)
        ball = f.courtPosition(at:setup.progress)
      } else if f.rallyReboundSurface != nil, progress > window.exit {
        flight!.elapsed = f.time(at:window.exit)
        ball = f.courtPosition(at:window.exit)
      }
      returnBall(receiver, volley: window.volley, overhead: window.overhead, timing: timing, random: random)
      return
    }
    if isLiveCup && manualStrike, let contact = f.lastCupContact, f.elapsed - contact <= 0.12 {
      if hasStroke {
        let impact = f.cupContactProgress(at: contact)
        flight?.elapsed = contact
        ball = f.courtPosition(at: impact)
        returnBall(receiver, volley: impact < 0.8, timing: .lateBlock, random: random)
        return
      }
      // A swipe still in transit may use the last reachable contact on this flight.
      if f.elapsed < f.time(at: 1) + 0.10 { return }
    }
    if progress < 1 { return }
    if manualStrike {
      end(f.hitter, reason: "\(name(receiver)) missed the return.",
        tip: timing == nil ? "Finish your swipe before or at the bounce for clean contact."
          : "The swipe was ready. Recover toward white to cover the next ball.", random: random)
      return
    }
    let gap = players[receiver].pos.distance(to: f.contact)
    if f.serve || f.driveSetup != nil || (players[receiver].diveDecision == contactSerial && gap > Self.contactRadius) || gap > 1.35 || players[receiver].netEffort != nil || current.opponentError == .unreachable || current.dropReachable == false {
      if receiver == 1 && !settings.local { opponentErrors.resetAfterMiss() }
      end(
        f.hitter,
        reason: current.dropReachable == false ? "Opponent couldn't lift the drop shot before its second bounce." : "\(name(receiver)) didn't reach the ball in time.",
        tip: receiver == 0
          ? "Swipe toward yellow sooner for the next ball."
          : "Keep using the open court to move your opponent.", random: random)
      return
    }
    returnBall(receiver, volley: false, random: random)
  }
}
