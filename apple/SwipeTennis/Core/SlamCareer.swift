import Foundation

/// These IDs belong to the save format. Copy, venues and artwork can change independently.
enum GrandSlam: String, Codable, CaseIterable {
  case australian = "major_01", french = "major_02", wimbledon = "major_03", us = "major_04"

  static let series = "The Four Majors"
  static let journey = "Chase the Four"
  // Build 319 and the deployed rating service use this source. Never send a display name.
  static let journalSource = "Grand Slam"

  struct Presentation {
    let title: String
    let venue: TennisVenue
    let stadiumAsset: String
    let scene: String
    let victory: String
  }

  var presentation: Presentation {
    switch self {
    case .australian:
      .init(title:"Melbourne Major", venue:.harbor, stadiumAsset:"SlamMelbourne",
            scene:"The blue courts shimmer in the Melbourne sun.", victory:"Melbourne rises to its feet")
    case .french:
      .init(title:"Paris Major", venue:.mesa, stadiumAsset:"SlamParis",
            scene:"Your shoes leave their first marks on the red clay of Paris.", victory:"Your footprints are the last ones on the clay")
    case .wimbledon:
      .init(title:"London Major", venue:.lawn, stadiumAsset:"SlamLondon",
            scene:"Fresh stripes run the length of the grass in London.", victory:"A standing ovation at Linden Gardens")
    case .us:
      .init(title:"New York Major", venue:.night, stadiumAsset:"SlamNewYork",
            scene:"The lights come on over New York. You can hear the crowd from the tunnel.", victory:"New York lights up for you")
    }
  }
  var title: String { presentation.title }
  var venue: TennisVenue { presentation.venue }
  var scene: String { presentation.scene }
  var victory: String { presentation.victory }

  init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    let value = try container.decode(String.self)
    switch value {
    case "Australian Open": self = .australian
    case "Roland-Garros": self = .french
    case "Wimbledon": self = .wimbledon
    case "US Open": self = .us
    default:
      guard let event = Self(rawValue:value) else {
        throw DecodingError.dataCorruptedError(in:container,debugDescription:"Unrecognized championship ID")
      }
      self = event
    }
  }

  static func journalTitle(source: String, event: SoloEventContext? = nil) -> String {
    if source == "Tour" {
      return ProTourStop.named(event?.eventID)?.title ?? "Pro Tour"
    }
    guard source == journalSource || source == "Major" else { return source }
    return event?.major?.title ?? "Major"
  }
}

/// A court may host several events. Identity is independent of venue, account and match UUID.
struct SoloEventContext: Codable, Equatable {
  enum Mode: String, Codable { case journey, tour }
  enum Division: String, Codable { case women, men }
  let eventID: String
  let mode: Mode
  let division: Division
  let seasonID: UUID?
  var target: Int? = nil
  var host: String? = nil

  static func journey(_ event: GrandSlam, player: AthleteModel) -> Self {
    .init(eventID:event.rawValue,mode:.journey,division:player.isWoman ? .women : .men,seasonID:nil)
  }
  var major: GrandSlam? { GrandSlam(rawValue:eventID) }
}

extension PracticeSettings {
  var slamEvent: GrandSlam? {
    guard slamRound != nil else { return nil }
    if let soloEvent { return soloEvent.major }
    // Before build 320 the four journey venues had a one-to-one relationship to majors.
    return GrandSlam.allCases.first { $0.venue == matchVenue }
  }
}

enum SlamLength: Int, CaseIterable, Codable {
  case short = 10, medium = 15, long = 20
  var title: String { switch self { case .short: "Short"; case .medium: "Medium"; case .long: "Long" } }
}

struct SlamTrophy: Identifiable, Codable {
  let id: UUID
  let event: GrandSlam
  let player: AthleteModel
  let wonAt: Date
  let finalOpponent: AthleteModel
  let score: String
  var title: String {
    "Swipe Tennis \(event.title) \(player.isWoman ? "Women’s" : "Men’s") Champion"
  }
  var inscription: String { "\(wonAt.formatted(date:.long, time:.omitted)) · vs bots" }
}

struct SlamRound: Codable, Identifiable {
  let id: Int
  let title: String
  let opponent: AthleteModel
  let rating: Double
  var attempts = 0
  var lastScore: String?
  var winningScore: String?
  var focus: CoachJournalStats.RuleResult?
  var drill: DemoLesson {
    switch focus?.rule {
    case .shortBallApproach, .changeDirectionApproach: return .approachVolley
    case .deepCenterLob: return .centerLob
    case .firstServeBody: return .firstReturn
    case .secondServeRise: return .secondReturn
    case .wideServeCross: return .serveWide
    case .recoveryAndSplit: return .recoverySplit
    case nil:
      switch opponent.playStyle {
      case .bigServer: return .firstReturn
      case .chipAndCharger, .serveAndVolley: return .centerLob
      case .pusher, .grinder: return .approachVolley
      case .junkballer, .shotmaker: return .recoverySplit
      default: return .crosscourt
      }
    }
  }
  var scoutingTip: String {
    switch opponent.playStyle {
    case .bigServer: "Keep your first return simple. Aim back at the server and get ready for the next ball."
    case .chipAndCharger, .serveAndVolley: "Watch for a rush to the net. A deep lob can send them back."
    case .pusher, .grinder: "Stay patient until the ball lands short. Then move in behind your shot."
    case .junkballer, .shotmaker: "Expect a change of direction. Recover to the white ring and split as the ball lands."
    case .counterpuncher, .allCourt, .aggressiveBaseliner: "Use the lower middle of the net. A deep crosscourt shot gives you room to recover."
    }
  }
  var difficulty: Difficulty { rating < 4.5 ? .easy : rating < 7 ? .medium : .tough }
  var ratingLabel: String { STRating.label(rating, tentative:false) }

  func game(player: AthleteModel, event: GrandSlam) -> PracticeEngine {
    var settings = PracticeSettings(difficulty:difficulty, style:opponent.playStyle.baseStyle,
      surface:event.venue.surface, allCourtTraining:false, scoring:.tiebreak,
      playerName:player.displayName, opponentName:opponent.displayName)
    settings.slamRound = title
    settings.soloEvent = .journey(event,player:player)
    settings.tournament = true
    settings.venue = event.venue
    settings.opponentSpecialty = opponent.playStyle
    // Fixed per draw. No account rating or player specialty enters the opponent profile.
    settings.botST = rating
    settings.botCapabilities = settings.tournamentCapabilities(for:opponent)
    var engine = PracticeEngine(settings:settings)
    engine.playerModels = [player, opponent]
    return engine
  }
}

struct SlamJourney: Codable, Identifiable {
  let id: UUID
  let event: GrandSlam
  let player: AthleteModel
  private(set) var rounds: [SlamRound]
  private(set) var active: PracticeEngine?
  private(set) var playing: Int?
  var wins: Int { rounds.prefix { $0.winningScore != nil }.count }
  var complete: Bool { wins == rounds.count }
  var next: Int? { complete ? nil : wins }
  var chapter: String {
    let remaining = rounds.count - wins
    switch remaining {
    case 0: return event.victory
    case 1: return "One more walk through the tunnel. The title is one match away."
    case 2: return "Four players remain. You’ve earned your place among them."
    case 3: return "You’re in the last eight. Picture the first return before you walk on court."
    case 4...6: return "The stands are filling up. Keep the routines that got you here."
    case 7: return "You qualified! Find your name in the main draw."
    case 8...9: return "The main draw is \(remaining-7) \(remaining == 8 ? "win" : "wins") away."
    case 10: return "\(event.scene) Win three qualifiers to enter the main draw."
    default: return "Your invitation has arrived. Play \(remaining-10) more warm-up \(remaining == 11 ? "match" : "matches") before qualifying."
    }
  }
  var quote: String {
    if complete { return "Remember the first practice that made you want to play again." }
    let tries = rounds[wins].attempts
    if tries > 0 {
      let retries = ["A loss gives you a clue. What will you try on the next return?",
                     "Give yourself room over the net. A safe shot can start a brave rally.",
                     "Take a breath. You get to solve this one ball at a time."]
      return retries[(tries-1) % retries.count]
    }
    let cues = ["Every big court starts with one small target.",
                "Start your next point with a plan you can say in one breath.",
                "A mistake is useful when it changes your next choice.",
                "Your feet can win time before your racquet moves.",
                "Leave room inside the lines. Make the court feel bigger.",
                "Read the ball before you choose the swing.",
                "Try the brave shot you practised, even if you missed it yesterday.",
                "Finish the swing. Then let the last point go.",
                "The score can wait until the ball lands.",
                "Confidence grows every time you try again.",
                "Choose your target before you start your toss.",
                "Watch the bounce. Let your feet do the rushing.",
                "A deep return buys you time to find your balance.",
                "Recover after every shot. Give your next swing a chance.",
                "Pick a corner, then give yourself a little room.",
                "Hear the crowd between points. Hear the ball during them.",
                "Make your opponent play one more ball.",
                "You’ve practised this swing. Trust it.",
                "A steady breath is part of your serve.",
                "Play the point in front of you."]
    return cues[wins == 0 ? 0 : min(cues.count-1, cues.count-rounds.count+wins)]
  }

  init(player: AthleteModel, event: GrandSlam, length: SlamLength) {
    self.id = UUID()
    self.player = player
    self.event = event
    let pool = AthleteModel.allCases.filter { $0 != player && $0.isWoman == player.isWoman }
    let stages = ["Qualifier 1", "Qualifier 2", "Final qualifier", "Round of 128", "Round of 64",
                  "Round of 32", "Round of 16", "Quarterfinal", "Semifinal", "Final"]
    let lead = length.rawValue - stages.count
    var draw: [SlamRound] = []
    // Shuffle backwards so all ten championship opponents are distinct.
    var bag: [AthleteModel] = []
    for i in (0..<length.rawValue).reversed() {
      if bag.isEmpty {
        bag = pool.shuffled()
        if bag.last == draw.last?.opponent { bag.swapAt(0,bag.count-1) }
      }
      let title = i < lead ? "Warm-up \(i+1)" : stages[i-lead]
      let rating = (30 + 65 * Double(i) / Double(length.rawValue-1)).rounded() / 10
      draw.append(.init(id:i,title:title,opponent:bag.removeLast(),rating:rating))
    }
    rounds = draw.reversed()
  }

  // Upgrade only in memory. The next ordinary atomic save persists the stable ID.
  mutating func restoreEventContext() throws {
    guard let settings = active?.settings else { return }
    let expected = SoloEventContext.journey(event,player:player)
    guard settings.slamEvent == event, settings.soloEvent == nil || settings.soloEvent == expected else {
      throw DecodingError.dataCorrupted(.init(codingPath:[],debugDescription:"Mismatched career event"))
    }
    active?.settings.soloEvent = expected
  }

  mutating func enter(_ index: Int) -> PracticeEngine? {
    guard rounds.indices.contains(index), index <= wins else { return nil }
    if let active { return playing == index ? active : nil }
    playing = index
    active = rounds[index].game(player:player,event:event)
    return active
  }

  mutating func checkpoint(_ game: PracticeEngine) -> SlamTrophy? {
    guard let index = playing, rounds.indices.contains(index), active?.coach.sessionID == game.coach.sessionID,
          game.settings.soloEvent == .journey(event,player:player),
          game.settings.slamRound == rounds[index].title, game.playerModels == [player,rounds[index].opponent]
    else { return nil }
    guard let winner = game.scoring.winner else { active = game; return nil }
    active = nil
    playing = nil
    let score = "\(game.scoring.points[0])–\(game.scoring.points[1])"
    rounds[index].attempts += 1
    rounds[index].lastScore = score
    // Retain a single teachable moment, without storing the whole rally log.
    rounds[index].focus = CoachJournalStats(points:game.coach.records).strongestFirst
      .last { $0.missed > 0 }
    guard winner == 0, rounds[index].winningScore == nil else { return nil }
    rounds[index].winningScore = score
    guard complete else { return nil }
    return SlamTrophy(id:id,event:event,player:player,wonAt:.now,finalOpponent:rounds[index].opponent,score:score)
  }
}

extension PracticeSettings {
  /// A specialty is a preference. Experienced opponents take openings
  /// outside their favourite pattern, even when playing from the baseline.
  // Retain the draw's strength curve. Apply small style biases to *new*
  // matches only, so a saved match continues with its original capabilities.
  func tournamentCapabilities(for opponent: AthleteModel) -> BotCapabilities {
    let t = slamExperience
    var run = 0.91+0.19*t, pace = 0.91+0.18*t
    var reaction = 1.16-0.36*t, error = 1.28-0.58*t, risk = 0.9+0.2*t
    switch opponent.playStyle {
    case .aggressiveBaseliner: pace += 0.028; risk += 0.055; error += 0.025
    case .chipAndCharger: reaction -= 0.024; risk += 0.036
    case .serveAndVolley: pace += 0.017; reaction -= 0.023
    case .grinder: run += 0.027; error -= 0.024; pace -= 0.018
    case .counterpuncher: run += 0.024; reaction -= 0.030; risk -= 0.027
    case .pusher: run += 0.021; risk -= 0.044; pace -= 0.027
    case .bigServer: pace += 0.036; run -= 0.021
    case .junkballer: pace -= 0.023; risk += 0.027
    case .allCourt: reaction -= 0.018; run += 0.014
    case .shotmaker:
      if opponent == .raul { pace += 0.033; risk += 0.060 }
      else if opponent == .sara { reaction -= 0.034; error -= 0.022; risk += 0.017 }
      else { risk += 0.028; reaction -= 0.015 }
    }
    return BotCapabilities(revision:1,run:run,pace:pace,reaction:reaction,error:error,risk:risk)
  }

  var slamExperience: Double { clamp(((botST ?? 3) - 3) / 6.5,0,1) }

  func slamReply(_ usual: (Vec, ShotKind), incoming: BallFlight, contact: Vec,
                 opponent: Vec, volley: Bool, random: () -> Double) -> (Vec, ShotKind) {
    guard slamRound != nil, !volley else { return usual }
    let centre = PracticeEngine.width/2
    let net = PracticeEngine.net
    let depth = PracticeEngine.length
    let progress = slamExperience
    let choice = random()
    // New qualifiers rally with margin and leave more short balls.
    if choice < 0.32*(1-progress) {
      let x = centre + (usual.0.x-centre)*0.52
      let kind: ShotKind = (contact.x-centre)*(x-centre) > 0 ? .line : .cross
      return (Vec(x:x,y:depth-3.5-random()*1.7),kind)
    }
    // Keep the chip-and-charge return. Otherwise change rhythm when
    // there is room to go around a defender.
    if incoming.serve && opponentSpecialty == .chipAndCharger { return usual }
    let short = contact.y > 3.0
    let stretched = abs(opponent.x-centre) > 1.5
    let chance = progress * (short || stretched ? 0.53 : 0.31)
    guard choice > 1-chance else { return usual }
    let openX = opponent.x < centre ? PracticeEngine.width-0.95 : 0.95
    if opponent.y < net+4 { return (Vec(x:centre,y:depth-1.6),.lob) }
    if !incoming.serve && opponent.y > depth-1.0 && short && random() < 0.35 {
      return (Vec(x:openX,y:net+2.4),.drop)
    }
    if (contact.x-centre)*(openX-centre) <= 0 {
      return (Vec(x:openX,y:net+5.6),.angle)
    }
    return (Vec(x:openX,y:depth-3.1),.slice)
  }
}
