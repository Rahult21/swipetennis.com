import Foundation

enum TourFormat: Int, CaseIterable, Identifiable {
  case pilot = 1, express, full
  var id: Int { rawValue }
  var title: String {
    switch self { case .pilot: "Pilot"; case .express: "Express"; case .full: "Full Tour" }
  }
  func calendar(_ division: SoloEventContext.Division, year: Int) -> [ProTourStop] {
    switch self {
    case .pilot: ProTourStop.pilot
    case .express: ProTourStop.express
    case .full: ProTourStop.full(division,year:year)
    }
  }
}

/// Versions 1–3 freeze the selected calendar. Rules, field, form and every drawn match live
/// in the save so a catalog change cannot reroll an event already under way.
struct ProTourStop: Codable, Identifiable {
  let id, title: String
  let venue: TennisVenue
  let target: Int
  let points: [Int] // Qualifying loss, quarterfinal, semifinal, runner-up, title.
  var host: String?
  static let coast = Self(id:"south_coast_250",title:"South Coast 250",venue:.harbor,
                          target:7,points:[0,25,75,150,250])
  static let melbourne = Self(id:GrandSlam.australian.rawValue,title:majorName(.australian),
                              venue:.harbor,target:10,points:[0,200,600,1200,2000])
  static let rome = Self(id:"roman_clay_1000",title:"Roman Clay Classic",venue:.mesa,
                         target:7,points:[0,100,300,600,1000])
  private static func majorName(_ event: GrandSlam) -> String {
    switch event {
    case .australian: "Melbourne Solar Major"
    case .french: "Paris Copper Major"
    case .wimbledon: "London Linden Major"
    case .us: "New York Skyline Major"
    }
  }
  // Saved draws keep their IDs and original rules. Present the current catalog name.
  var displayTitle: String { Self.named(id)?.title ?? title }
  static func major(_ event: GrandSlam) -> Self {
    Self(id:event.rawValue,title:majorName(event),venue:event.venue,target:10,points:melbourne.points)
  }
  static let meadow = Self(id:"meadow_500",title:"Meadow 500",venue:.lawn,
                           target:7,points:[0,50,150,300,500])
  static let ohio = Self(id:"ohio_valley_1000",title:"Ohio Valley Classic",venue:.night,
                         target:7,points:rome.points)
  static let finals = Self(id:"season_finals",title:"Season Finals",venue:.night,
                           target:10,points:[0,0,0,0,0])
  static let pilot = [coast,melbourne]
  static let express = pilot + [rome,major(.french),meadow,major(.wimbledon),ohio,major(.us),finals]
  private static func elite(_ id:String, _ title:String, _ venue:TennisVenue) -> Self {
    Self(id:id+"_1000",title:title,venue:venue,target:7,points:rome.points)
  }
  static let gulf = elite("gulf_pearl","Gulf Pearl Classic",.night)
  static let oasis = elite("california_oasis","California Oasis",.harbor)
  static let beach = elite("south_beach","South Beach Classic",.harbor)
  static let riviera = elite("riviera_clay","Riviera Clay Classic",.mesa)
  static let iberia = elite("iberian_clay","Iberian Clay Classic",.mesa)
  static let lakes = elite("great_lakes","Great Lakes Classic",.harbor)
  static let bund = elite("bund_harbor","Bund Harbor Classic",.night)
  static let capital = elite("beijing_capital","Beijing Capital Classic",.harbor)
  static let seine = elite("seine_indoor","Seine Indoor Classic",.night)
  static let han = elite("han_river","Han River Classic",.night)
  static let additions = [gulf,oasis,beach,riviera,iberia,lakes,bund,capital,seine,han]
  static let catalog = express + additions

  // Keep the seventeen windows aligned in data. A rest never becomes a draw or receipt.
  static func windows(_ division:SoloEventContext.Division, year:Int) -> [Self?] {
    let women = division == .women, alternate = year.isMultiple(of:2)
    var pearl = gulf, canada = lakes
    pearl.host = alternate ? "Dubai" : "Doha"
    canada.host = alternate ? "Montréal" : "Toronto"
    return [coast,melbourne,women ? pearl : nil,oasis,beach,women ? nil : riviera,
            iberia,rome,major(.french),meadow,major(.wimbledon),canada,ohio,major(.us),
            women ? capital : bund,women ? han : seine,finals]
  }
  static func full(_ division:SoloEventContext.Division, year:Int) -> [Self] {
    windows(division,year:year).compactMap { $0 }
  }
  var elite: Bool { points.last == 1000 }
  var indoor: Bool { isFinals || id == Self.seine.id }
  var venueLabel: String {
    if let host { return host }
    switch id {
    case Self.oasis.id: return "Desert Pavilion"
    case Self.beach.id: return "Coral Promenade"
    case Self.riviera.id: return "Cliffside Gallery"
    case Self.iberia.id: return "Saffron Court"
    case Self.bund.id: return "Shanghai Quay"
    case Self.capital.id: return "Jade Courtyard"
    case Self.seine.id: return "Paris Lantern Hall"
    case Self.han.id: return "Seoul Riverfront"
    case Self.finals.id: return "Finals Arena"
    default: return venue.rawValue
    }
  }
  var isFinals: Bool { id == Self.finals.id }
  var isMajor: Bool { GrandSlam(rawValue:id) != nil }
  var surfaceName: String { venue.surface.rawValue }
  var reward: String { isFinals ? "Top four · Trophy" : "\(points[4]) pts" }
  static func named(_ id: String?) -> Self? { catalog.first { $0.id == id } }

}

// Older servers may accept the pilot but reject an entire batch containing an Express event.
struct TourJournalSupport: Decodable {
  var tourJournal: Bool?
  var expressJournal: Bool?
  var fullTourJournal: Bool?
  func accepts(_ id: String?) -> Bool {
    guard tourJournal == true, let stop = ProTourStop.named(id) else { return false }
    if fullTourJournal == true { return true }
    if ProTourStop.additions.contains(where:{ $0.id == stop.id }) { return false }
    return expressJournal == true || ProTourStop.pilot.contains { $0.id == stop.id }
  }
}

extension PracticeSettings {
  var tourMatch: Bool { soloEvent?.mode == .tour }
  var eventTitle: String? {
    if tourMatch { return ProTourStop.named(soloEvent?.eventID)?.title }
    return slamEvent?.title
  }
  var tourStop: ProTourStop? {
    guard tourMatch, var stop = ProTourStop.named(soloEvent?.eventID) else { return nil }
    stop.host = soloEvent?.host
    return stop
  }
  var venueLabel: String { tourStop?.venueLabel ?? matchVenue.rawValue }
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
    var retired: AthleteModel?
    var winner: AthleteModel? {
      if let retired { return other(retired) }
      guard let score else { return nil }
      return score[0] > score[1] ? left : right
    }
    func includes(_ player: AthleteModel) -> Bool { left == player || right == player }
    func other(_ player: AthleteModel) -> AthleteModel { player == left ? right : left }
    func result(for player: AthleteModel) -> String? {
      if retired != nil { return "Walkover" }
      guard let score else { return nil }
      return player == left ? "\(score[0])–\(score[1])" : "\(score[1])–\(score[0])"
    }
  }

  struct Receipt: Codable, Identifiable {
    let id: String
    let title: String
    let opponent: AthleteModel?
    let finish, score: String
    let points, total, before, after: Int
    let champion: AthleteModel
    let wonTitle: Bool
    let date: Date
    var host: String?
  }

  struct Draw: Codable {
    let stop: ProTourStop
    let seeds: [AthleteModel]
    var matches: [Match] = []
    var receipt: Receipt?

    mutating func pair(_ stage: Stage, _ a: AthleteModel, _ b: AthleteModel) {
      matches.append(Match(id:matches.count,stage:stage,left:a,right:b))
    }
    // A skipped event has nine entrants. Seed 7 receives a bye and 8 plays 9.
    mutating func advance() {
      switch matches.last?.stage {
      case nil:
        if stop.isFinals {
          pair(.semifinal,seeds[0],seeds[3])
          pair(.semifinal,seeds[1],seeds[2])
        } else if seeds.count == 9 {
          pair(.qualifying,seeds[7],seeds[8])
        } else {
          pair(.qualifying,seeds[6],seeds[9])
          pair(.qualifying,seeds[7],seeds[8])
        }
      case .qualifying:
        let qualifiers = matches.compactMap(\.winner)
        pair(.quarterfinal,seeds[0],qualifiers.last!)
        pair(.quarterfinal,seeds[3],seeds[4])
        pair(.quarterfinal,seeds[2],seeds[5])
        pair(.quarterfinal,seeds[1],seeds.count == 9 ? seeds[6] : qualifiers[0])
      case .quarterfinal:
        let winners = matches.suffix(4).compactMap(\.winner)
        pair(.semifinal,winners[0],winners[1])
        pair(.semifinal,winners[2],winners[3])
      case .semifinal:
        let winners = matches.suffix(2).compactMap(\.winner)
        pair(.final,winners[0],winners[1])
      case .final: break
      }
    }
  }

  let version: Int
  private(set) var seasonYear: Int?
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
  var pending: Match? { current?.matches.first { $0.includes(player) && $0.winner == nil } }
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
  var format: TourFormat { TourFormat(rawValue:version) ?? .pilot }
  var express: Bool { format == .express }
  var hasFinals: Bool { calendar.last?.isFinals == true }
  var ceiling: Int { calendar.reduce(0) { $0 + ($1.points.last ?? 0) } }
  var peakRank: Int { receipts.reduce(rank) { min($0,$1.before,$1.after) } }
  var sweep: Bool {
    Set(receipts.filter { $0.wonTitle && GrandSlam(rawValue:$0.id) != nil }.map(\.id)).count == 4
  }
  var canSkip: Bool {
    guard hasFinals, active == nil, let draw = current, !draw.stop.isFinals else { return false }
    return !draw.matches.contains { $0.includes(player) && $0.score != nil }
  }

  @discardableResult mutating func skip(stopID: String) -> Bool {
    guard canSkip, let draw = current, draw.stop.id == stopID else { return false }
    draws[draws.count-1] = Draw(stop:draw.stop,seeds:draw.seeds.filter { $0 != player })
    resolveDraw()
    return true
  }
  mutating func withdraw(stopID: String, matchID: Int) -> Bool {
    guard let match = pending, match.id == matchID, current?.stop.id == stopID else { return false }
    draws[draws.count-1].matches[match.id].retired = player
    active = nil
    resolveDraw()
    return true
  }

  // Compare guaranteed points with today's cut line. Other entrants can still gain points.
  var projection: String? {
    guard hasFinals, let stop = current?.stop, !stop.isFinals, let round = pending?.stage else { return nil }
    let currentPoints = receipts.last?.total ?? 0
    let floor = currentPoints + stop.points[round.rawValue+1]
    let gap = floor - standings[3].points
    let outlook = gap == 0 ? "level with fourth" : "\(abs(gap)) \(gap > 0 ? "above" : "below") fourth"
    return "Win for at least \(floor) pts, \(outlook) on today’s table. A loss leaves you on \(currentPoints + stop.points[round.rawValue])."
  }

  var meetings: [TourMeeting] {
    draws.flatMap { draw in
      draw.matches.compactMap { game -> TourMeeting? in
        guard game.includes(player), let score = game.score, score.count == 2 else { return nil }
        return TourMeeting(opponent:game.other(player),surface:draw.stop.venue.surface,
                           points:score[game.left == player ? 0 : 1],against:score[game.left == player ? 1 : 0])
      }
    }
  }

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

  init(player: AthleteModel, difficulty: Difficulty, seed: UInt64 = .random(in:1...UInt64.max),
       express: Bool = false, priorOrder: [AthleteModel] = []) {
    self.init(player:player,difficulty:difficulty,seed:seed,format:express ? .express : .pilot,year:1,priorOrder:priorOrder)
  }
  init(player: AthleteModel, difficulty: Difficulty, seed: UInt64 = .random(in:1...UInt64.max),
       format: TourFormat, year: Int, priorOrder: [AthleteModel] = []) {
    id = UUID()
    self.player = player
    self.difficulty = difficulty
    division = player.isWoman ? .women : .men
    version = format.rawValue
    seasonYear = year
    calendar = format.calendar(division,year:year)
    self.seed = seed
    randomState = seed
    let rivals = AthleteModel.allCases.filter { $0.isWoman == player.isWoman && $0 != player }
    let sorted = rivals.map(Entry.init).sorted(by:Self.stronger)
    field = (Array(sorted.prefix(9)) + [Entry(player)]).sorted(by:Self.stronger)
    if format != .pilot, priorOrder.count == field.count, Set(priorOrder).count == field.count,
       priorOrder.allSatisfy({ $0.isWoman == player.isWoman }) {
      // A replacement entrant starts behind returning players. Keep the survivors in order.
      let entrants = field
      let returning = priorOrder.compactMap { id in entrants.first { $0.id == id } }
      field = returning + field.filter { !priorOrder.contains($0.id) }
    }
    prepareDraw()
  }

  private static func stronger(_ a: Entry, _ b: Entry) -> Bool {
    a.strength == b.strength ? a.id.rawValue < b.id.rawValue : a.strength > b.strength
  }

  private mutating func prepareDraw() {
    guard draws.count < calendar.count else { return }
    let stop = calendar[draws.count]
    let seeds = standings.prefix(stop.isFinals ? 4 : field.count).map(\.id)
    draws.append(Draw(stop:stop,seeds:seeds))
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
    while draw.matches.last?.stage != .final {
      draw.advance()
      for slot in draw.matches.indices where draw.matches[slot].score == nil && !draw.matches[slot].includes(player) {
        draw.matches[slot].score = simulate(draw.matches[slot],draw.stop)
      }
      if draw.matches.contains(where:{ $0.winner == nil }) {
        draws[index] = draw
        return
      }
    }
    // The last completed player match may already have been the final.
    guard let champion = draw.matches.last?.winner else { return }
    let last = draw.matches.last(where:{ $0.includes(player) })
    let before = rank
    var earned = 0
    // Finals award a trophy only. Keep the complete race order frozen, including ties.
    for i in field.indices where !draw.stop.isFinals {
      let athlete = field[i].id
      let games = draw.matches.filter { $0.includes(athlete) }
      guard let end = games.last else { continue }
      let won = athlete == champion
      let award = end.retired == athlete ? 0 : draw.stop.points[won ? 4 : end.stage.rawValue]
      field[i].points += award
      field[i].form = min(3,games.filter { $0.winner == athlete }.count) - (won ? 0 : 1)
      if won {
        field[i].titles += 1
        if draw.stop.isMajor { field[i].majors += 1 }
      }
      if athlete == player { earned = award }
    }
    let absence = draw.stop.isFinals ? "Outside the top four" : "Skipped"
    let finish = last?.retired == player ? "Withdrew" : last.map { champion == player ? "Champion" : $0.stage.title + " loss" } ?? absence
    draw.receipt = Receipt(id:draw.stop.id,title:draw.stop.title,opponent:last?.other(player),
      finish:finish,score:last?.result(for:player) ?? "",points:earned,
      total:field.first { $0.id == player }?.points ?? 0,before:before,
      after:rank,champion:champion,wonTitle:champion == player,date:.now,host:draw.stop.host)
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
    settings.soloEvent = SoloEventContext(eventID:stop.id,mode:.tour,division:division,seasonID:id,target:stop.target,host:stop.host)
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

extension ProTourSeason.Receipt {
  var displayTitle: String { ProTourStop.named(id)?.title ?? title }
}

struct ProTourSummary: Codable, Identifiable {
  let id: UUID
  let player: AthleteModel
  let difficulty: Difficulty
  let receipts: [ProTourSeason.Receipt]
  var meetings: [TourMeeting]?
  var peak: Int?
  var version: Int?
  var seasonYear: Int?
  var finalOrder: [AthleteModel]?
  var format: TourFormat { version.flatMap(TourFormat.init(rawValue:)) ?? (receipts.count == 2 ? .pilot : .express) }
  var sweep: Bool { Set(receipts.filter { $0.wonTitle && GrandSlam(rawValue:$0.id) != nil }.map(\.id)).count == 4 }
  var division: SoloEventContext.Division { player.isWoman ? .women : .men }
}

struct TourMeeting: Codable {
  let opponent: AthleteModel
  let surface: CourtSurface
  let points, against: Int
  var won: Bool { points > against }
}

extension SoloCareer {
  func previousSeasons(_ format:TourFormat, player:AthleteModel) -> [ProTourSummary] {
    var history = pastTours ?? []
    if let tour, tour.complete { history.insert(tour.summary,at:0) }
    return history.filter { $0.format == format && $0.player.isWoman == player.isWoman }
  }
  func meetings(player: AthleteModel, rival: AthleteModel, surface: CourtSurface? = nil) -> [TourMeeting] {
    let archive = (pastTours ?? []).reversed().filter { $0.player == player }.flatMap { $0.meetings ?? [] }
    let current = tour?.player == player ? tour?.meetings ?? [] : []
    return (archive + current).filter { $0.opponent == rival && (surface == nil || $0.surface == surface) }
  }
}

extension ProTourSeason {
  var summary: ProTourSummary {
    ProTourSummary(id:id,player:player,difficulty:difficulty,receipts:receipts,
      meetings:meetings,peak:peakRank,version:version,seasonYear:seasonYear,finalOrder:standings.map(\.id))
  }
}
