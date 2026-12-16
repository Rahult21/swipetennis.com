import Foundation

/// Version 1 is the two-stop pilot. Rules, field, form and every drawn match live
/// in the save so a catalog change cannot reroll an event already under way.
struct ProTourStop: Codable, Identifiable {
  let id, title: String
  let venue: TennisVenue
  let target: Int
  let points: [Int] // Qualifying loss, quarterfinal, semifinal, runner-up, title.
  static let coast = Self(id:"south_coast_250",title:"South Coast 250",venue:.harbor,
                          target:7,points:[0,25,75,150,250])
  static let melbourne = Self(id:GrandSlam.australian.rawValue,title:GrandSlam.australian.title,
                              venue:.harbor,target:10,points:[0,200,600,1200,2000])
  static let rome = Self(id:"roman_clay_1000",title:"Roman Clay Classic",venue:.mesa,
                         target:7,points:[0,100,300,600,1000])
  static let pilot = [coast,melbourne]
}

extension PracticeSettings {
  var tourMatch: Bool { soloEvent?.mode == .tour }
  var eventTitle: String? {
    if tourMatch { return ProTourStop.pilot.first { $0.id == soloEvent?.eventID }?.title }
    return slamEvent?.title
  }
  var careerTarget: Int { soloEvent?.target ?? 10 }
}

struct ProTourSeason: Codable, Identifiable {
  struct Entry: Codable, Identifiable {
    let id: AthleteModel
    let strength: Double
    let bestSurface: CourtSurface
    var form = 0
    var points = 0
    var majors = 0
    var titles = 0

    init(_ player: AthleteModel) {
      id = player
      // Three women in the offline lineup do not yet have ranked bot profiles.
      let base = AvatarBotProfile.roster.first { $0.avatar == player }?.target
      strength = base ?? (player == .sara ? 8.5 : player == .tessa ? 7.9 : 7.6)
      switch player.playStyle {
      case .grinder, .pusher, .counterpuncher: bestSurface = .clay
      case .serveAndVolley, .chipAndCharger, .bigServer: bestSurface = .grass
      default: bestSurface = .hard
      }
    }

    func level(on surface: CourtSurface) -> Double {
      strength + (bestSurface == surface ? 0.45 : 0) + Double(form) * 0.22
    }
  }

  enum Stage: Int, Codable, CaseIterable {
    case qualifying, quarterfinal, semifinal, final
    var title: String {
      switch self {
      case .qualifying: "Qualifying"
      case .quarterfinal: "Quarterfinal"
      case .semifinal: "Semifinal"
      case .final: "Final"
      }
    }
  }

  struct Match: Codable, Identifiable {
    let id: Int
    let stage: Stage
    let left, right: AthleteModel
    var score: [Int]?
    var winner: AthleteModel? {
      guard let score else { return nil }
      return score[0] > score[1] ? left : right
    }
    func includes(_ player: AthleteModel) -> Bool { left == player || right == player }
    func other(_ player: AthleteModel) -> AthleteModel { player == left ? right : left }
    func result(for player: AthleteModel) -> String? {
      guard let score else { return nil }
      return player == left ? "\(score[0])–\(score[1])" : "\(score[1])–\(score[0])"
    }
  }

  struct Receipt: Codable, Identifiable {
    let id: String
    let title: String
    let opponent: AthleteModel
    let finish, score: String
    let points, total, before, after: Int
    let champion: AthleteModel
    let wonTitle: Bool
    let date: Date
  }

  struct Draw: Codable {
    let stop: ProTourStop
    let seeds: [AthleteModel]
    var matches: [Match] = []
    var receipt: Receipt?

    mutating func pair(_ stage: Stage, _ a: AthleteModel, _ b: AthleteModel) {
      matches.append(Match(id:matches.count,stage:stage,left:a,right:b))
    }
    mutating func advance() {
      switch matches.count {
      case 0:
        pair(.qualifying,seeds[6],seeds[9])
        pair(.qualifying,seeds[7],seeds[8])
      case 2:
        pair(.quarterfinal,seeds[0],matches[1].winner!)
        pair(.quarterfinal,seeds[3],seeds[4])
        pair(.quarterfinal,seeds[2],seeds[5])
        pair(.quarterfinal,seeds[1],matches[0].winner!)
      case 6:
        pair(.semifinal,matches[2].winner!,matches[3].winner!)
        pair(.semifinal,matches[4].winner!,matches[5].winner!)
      case 8:
        pair(.final,matches[6].winner!,matches[7].winner!)
      default: break
      }
    }
  }

  let version: Int
  let id: UUID
  let player: AthleteModel
  let difficulty: Difficulty
  let division: SoloEventContext.Division
  let calendar: [ProTourStop]
  let seed: UInt64
  private(set) var randomState: UInt64
  private(set) var field: [Entry]
  private(set) var draws: [Draw] = []
  private(set) var active: PracticeEngine?
  var receipts: [Receipt] { draws.compactMap(\.receipt) }
  var complete: Bool { receipts.count == calendar.count }
  var current: Draw? { complete ? nil : draws.last }
  var pending: Match? { current?.matches.first { $0.includes(player) && $0.score == nil } }
  var standings: [Entry] {
    // The original field order breaks ties after points, majors and titles.
    field.enumerated().sorted { a,b in
      let x = a.element, y = b.element
      if x.points != y.points { return x.points > y.points }
      if x.majors != y.majors { return x.majors > y.majors }
      if x.titles != y.titles { return x.titles > y.titles }
      return a.offset < b.offset
    }.map(\.element)
  }
  var rank: Int { (standings.firstIndex { $0.id == player } ?? 0) + 1 }
  var played: [Match] { draws.flatMap(\.matches).filter { $0.includes(player) && $0.score != nil } }
  var nextOpponents: [AthleteModel] {
    guard let pending, let draw = current else { return [] }
    switch pending.stage {
    case .qualifying: return [draw.seeds[pending.id == 0 ? 1 : 0]]
    case .quarterfinal,.semifinal:
      let other = draw.matches[pending.id ^ 1]
      if let winner = other.winner { return [winner] }
      return [other.left,other.right]
    case .final: return []
    }
  }

  init(player: AthleteModel, difficulty: Difficulty, seed: UInt64 = .random(in:1...UInt64.max)) {
    id = UUID()
    self.player = player
    self.difficulty = difficulty
    division = player.isWoman ? .women : .men
    version = 1
    calendar = ProTourStop.pilot
    self.seed = seed
    randomState = seed
    let rivals = AthleteModel.allCases.filter { $0.isWoman == player.isWoman && $0 != player }
    let sorted = rivals.map(Entry.init).sorted(by:Self.stronger)
    field = (Array(sorted.prefix(9)) + [Entry(player)]).sorted(by:Self.stronger)
    prepareDraw()
  }

  private static func stronger(_ a: Entry, _ b: Entry) -> Bool {
    a.strength == b.strength ? a.id.rawValue < b.id.rawValue : a.strength > b.strength
  }

  private mutating func prepareDraw() {
    guard draws.count < calendar.count else { return }
    draws.append(Draw(stop:calendar[draws.count],seeds:standings.map(\.id)))
    resolveDraw()
  }

  // SplitMix64 keeps simulated scores reproducible across processes and Swift releases.
  private mutating func randomUnit() -> Double {
    randomState &+= 0x9E3779B97F4A7C15
    var z = randomState
    z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
    z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
    return Double((z ^ (z >> 31)) >> 11) / 9007199254740992.0
  }

  private func level(_ id: AthleteModel, _ stop: ProTourStop) -> Double {
    field.first { $0.id == id }?.level(on:stop.venue.surface) ?? 5
  }
  private mutating func simulate(_ game: Match, _ stop: ProTourStop) -> [Int] {
    let margin = level(game.left,stop) - level(game.right,stop)
    let probability = clamp(0.5 + margin * 0.045,0.31,0.69)
    var score = [0,0]
    repeat { score[randomUnit() < probability ? 0 : 1] += 1 }
    while max(score[0],score[1]) < stop.target || abs(score[0]-score[1]) < 2
    return score
  }

  private mutating func resolveDraw() {
    let index = draws.count-1
    var draw = draws[index]
    guard draw.receipt == nil else { return }
    while draw.matches.count < 9 {
      draw.advance()
      for slot in draw.matches.indices where draw.matches[slot].score == nil && !draw.matches[slot].includes(player) {
        draw.matches[slot].score = simulate(draw.matches[slot],draw.stop)
      }
      if draw.matches.contains(where:{ $0.score == nil }) {
        draws[index] = draw
        return
      }
    }
    // The last completed player match may already have been the final.
    guard let champion = draw.matches.last?.winner,
          let last = draw.matches.last(where:{ $0.includes(player) }), let score = last.result(for:player) else { return }
    var earned = 0
    for i in field.indices {
      let athlete = field[i].id
      let games = draw.matches.filter { $0.includes(athlete) }
      guard let end = games.last else { continue }
      let won = athlete == champion
      let award = draw.stop.points[won ? 4 : end.stage.rawValue]
      field[i].points += award
      field[i].form = min(3,games.filter { $0.winner == athlete }.count) - (won ? 0 : 1)
      if won {
        field[i].titles += 1
        if draw.stop.id == ProTourStop.melbourne.id { field[i].majors += 1 }
      }
      if athlete == player { earned = award }
    }
    draw.receipt = Receipt(id:draw.stop.id,title:draw.stop.title,opponent:last.other(player),
      finish:champion == player ? "Champion" : last.stage.title + " loss",score:score,points:earned,
      total:field.first { $0.id == player }?.points ?? 0,before:draw.seeds.firstIndex(of:player)! + 1,
      after:rank,champion:champion,wonTitle:champion == player,date:.now)
    draws[index] = draw
    prepareDraw()
  }

  var scouting: SlamRound? {
    guard let match = pending, let stop = current?.stop else { return nil }
    let rival = match.other(player)
    let base = difficulty == .easy ? 3.3 : difficulty == .medium ? 5.6 : 8.0
    return SlamRound(id:match.id,title:match.stage.title,opponent:rival,
                     rating:clamp(base + (level(rival,stop)-5.5)*0.35,2.5,9.5))
  }

  mutating func enter() -> PracticeEngine? {
    if let active { return active }
    guard let stop = current?.stop, let round = scouting else { return nil }
    var settings = PracticeSettings(difficulty:difficulty,style:round.opponent.playStyle.baseStyle,
      surface:stop.venue.surface,allCourtTraining:false,scoring:.tiebreak,
      playerName:player.displayName,opponentName:round.opponent.displayName)
    settings.soloEvent = SoloEventContext(eventID:stop.id,mode:.tour,division:division,seasonID:id,target:stop.target)
    settings.slamRound = round.title
    settings.venue = stop.venue
    settings.tournament = true
    settings.opponentSpecialty = round.opponent.playStyle
    settings.botST = round.rating
    let ramp = settings.slamExperience
    settings.botCapabilities = BotCapabilities(revision:1,run:0.91+0.19*ramp,pace:0.91+0.18*ramp,
      reaction:1.16-0.36*ramp,error:1.28-0.58*ramp,risk:0.9+0.2*ramp)
    var game = PracticeEngine(settings:settings)
    game.playerModels = [player,round.opponent]
    active = game
    return game
  }

  mutating func checkpoint(_ game: PracticeEngine) -> Bool {
    guard let active, let pending, let stop = current?.stop,
          game.coach.sessionID == active.coach.sessionID,
          game.settings.soloEvent == active.settings.soloEvent,
          game.settings.soloEvent?.seasonID == id, game.settings.soloEvent?.eventID == stop.id,
          game.settings.slamRound == pending.stage.title, game.settings.difficulty == difficulty,
          game.playerModels == [player,pending.other(player)] else { return false }
    guard let winner = game.scoring.winner else { self.active = game; return true }
    let score = game.scoring.points
    guard score[winner] >= stop.target, score[winner]-score[1-winner] >= 2 else { return false }
    draws[draws.count-1].matches[pending.id].score = pending.left == player ? score : Array(score.reversed())
    self.active = nil
    resolveDraw()
    return true
  }
}

struct ProTourSummary: Codable, Identifiable {
  let id: UUID
  let player: AthleteModel
  let difficulty: Difficulty
  let receipts: [ProTourSeason.Receipt]
}
