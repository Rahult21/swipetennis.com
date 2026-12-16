import Foundation

enum AthleteSpecialty: String, CaseIterable, Codable {
  case counterpuncher, allCourt, aggressiveBaseliner, serveAndVolley, bigServer
  case pusher, junkballer, shotmaker, grinder, chipAndCharger

  var title: String {
    switch self {
    case .counterpuncher: "Counterpuncher"
    case .allCourt: "All-Court Player"
    case .aggressiveBaseliner: "Aggressive Baseliner"
    case .serveAndVolley: "Serve-and-Volleyer"
    case .bigServer: "Big Server"
    case .pusher: "Pusher"
    case .junkballer: "Junkballer"
    case .shotmaker: "Shotmaker"
    case .grinder: "Grinder (Retriever)"
    case .chipAndCharger: "Chip-and-Charger"
    }
  }

  var detail: String {
    switch self {
    case .counterpuncher: "Absorbs pace and redirects when the court opens."
    case .allCourt: "Builds from the baseline and follows short balls to the net."
    case .aggressiveBaseliner: "Drives deep and attacks the open corners."
    case .serveAndVolley: "Follows the serve to the net and looks for the first volley."
    case .bigServer: "Hits fast serves and looks for a big first groundstroke."
    case .pusher: "Uses slow, high-margin balls and waits for an error."
    case .junkballer: "Changes the rhythm with slices, drop shots and lobs."
    case .shotmaker: "Looks for sharp angles and down-the-line winners."
    case .grinder: "Retrieves wide balls and stays patient through long rallies."
    case .chipAndCharger: "Slices the return low and follows it forward."
    }
  }

  var baseStyle: BotStyle {
    switch self {
    case .counterpuncher, .pusher: .baseline
    case .allCourt, .junkballer: .allcourt
    case .aggressiveBaseliner, .bigServer, .shotmaker: .aggressive
    case .serveAndVolley, .chipAndCharger: .volley
    case .grinder: .retriever
    }
  }

  func singlesOpponent(for player: AthleteModel) -> AthleteModel? {
    let candidates = AthleteModel.allCases.filter { $0.playStyle == self && (player.isWoman || !$0.isWoman) }
    return candidates.first(where: { $0 != player }) ?? candidates.first
  }

  func serveProfile(number: Int) -> ServeProfile {
    if number == 2 {
      return self == .bigServer ? .init(speed: .medium, spin: .high) : .standard(number)
    }
    switch self {
    case .bigServer, .aggressiveBaseliner, .shotmaker: return .standard(1)
    case .serveAndVolley, .allCourt, .chipAndCharger: return .init(speed: .medium, spin: .medium)
    case .counterpuncher, .pusher, .junkballer, .grinder: return .init(speed: .medium, spin: .high)
    }
  }

  // Draw once per eligible opportunity. Carry that decision through
  // contact so the chip and its follow-in cannot disagree.
  static let signatureChance = 0.60

  func followsToNet(serve: Bool, returningServe: Bool, shortBall: Bool, atNet: Bool, signature: Bool) -> Bool {
    if serve { return self == .serveAndVolley && signature }
    if atNet { return true }
    if self == .chipAndCharger && returningServe { return signature }
    return shortBall && signature && [.allCourt,.serveAndVolley,.chipAndCharger].contains(self)
  }

  func reply(incoming: BallFlight, contact: Vec, opponent: Vec, volley: Bool,
             difficulty: Difficulty, signature: Bool, riskScale: Double = 1, random: () -> Double) -> (Vec, ShotKind) {
    let width = PracticeEngine.width, end = PracticeEngine.length, net = PracticeEngine.net
    let center = width / 2
    let openX = opponent.x < center ? width - 0.85 : 0.85
    let diagonalX = contact.x < center ? width - 1.5 : 1.5
    let roll = random()
    let risk = (difficulty == .easy ? 0.68 : difficulty == .medium ? 0.87 : 1.0) * riskScale
    let driveX = roll < baseStyle.risk * risk ? openX : diagonalX
    func drive(_ x: Double, depth: Double) -> (Vec, ShotKind) {
      let kind: ShotKind = (contact.x - center) * (x - center) > 0 ? .line : .cross
      return (Vec(x: x, y: end - depth), kind)
    }
    if volley { return drive(openX, depth: opponent.y > end - 2.5 ? 5.8 : 1.9) }
    // The remaining opportunities use a safe rally ball with margin.
    guard signature else {
      let target = center + (diagonalX-center)*(0.68+0.30*roll)
      return drive(target, depth: 2.95+0.9*(1-roll))
    }
    switch self {
    case .counterpuncher:
      if opponent.y < net + 4, roll < 0.45 { return (Vec(x: center, y: net + 4.5), .lob) }
      return drive(abs(opponent.x - center) > 1.5 ? openX : diagonalX, depth: 2.2)
    case .allCourt:
      return drive(driveX, depth: contact.y > net - 5 ? 1.8 : 2.8)
    case .aggressiveBaseliner:
      return drive(openX, depth: 1.1)
    case .serveAndVolley:
      return drive(driveX, depth: 2.3)
    case .bigServer:
      return drive(abs(opponent.x - center) > 1.0 ? openX : driveX, depth: 1.6)
    case .pusher:
      return drive(center + (diagonalX - center) * 0.42, depth: 4.0 + roll)
    case .junkballer:
      if roll < 0.26 { return (Vec(x: center, y: net + 4.5), .lob) }
      if roll < 0.48, contact.y > 3, opponent.y > net + 6 {
        return (Vec(x: openX, y: net + 2.1), .drop)
      }
      return (Vec(x: diagonalX, y: end - 3.2), .slice)
    case .shotmaker:
      if roll < 0.38 * risk {
        return (Vec(x: openX < center ? 0.68 : width - 0.68, y: net + 5.4), .angle)
      }
      return drive(contact.x < center ? 0.82 : width-0.82, depth: 1.35)
    case .grinder:
      if opponent.y < net + 4.5, roll < 0.56 { return (Vec(x: center, y: net + 4.5), .lob) }
      return drive(center + (diagonalX - center) * 0.65, depth: 2.75)
    case .chipAndCharger:
      if incoming.serve { return (Vec(x: diagonalX, y: end - 2.8), .slice) }
      return drive(driveX, depth: 2.6)
    }
  }
}


enum ApproachReply: String, Codable { case volley, miss, lob, passing }

/// One draw for the whole run at net, carried with the ball through saves and replays.
struct NetExchange: Codable {
  static let missChance = 0.20
  var attacks = 0
  var lobsReturned = 0
  let lobQuota: Int

  init(random: () -> Double) {
    lobQuota = random() < 2.0/3 ? (random() < 0.5 ? 2 : 3) : 0
  }

  var wantsLob: Bool { lobsReturned < lobQuota }
  var exhausted: Bool { lobQuota > 0 && lobsReturned == lobQuota }
}

extension BallFlight {
  var defendedAttack: Bool {
    hitter == 0 && fault == nil && power == nil && (stroke == .overhead || stroke == .volley)
      && netExchange?.wantsLob == true
  }
  var netExchangeLob: Bool { hitter == 1 && kind == .lob && (netExchange?.lobsReturned ?? 0) > 0 }
}

extension Difficulty {
  var shortBallChance: Double { self == .easy ? 1 / 3 : self == .medium ? 1 / 5 : 1 / 7.5 }
  func approachReply(errorScale: Double = 1, random: () -> Double) -> ApproachReply {
    let roll = clamp(random(), 0, 0.999999)
    switch self {
    case .easy: return roll < errorScale / 3 ? .miss : .volley
    case .medium: return roll < 0.15 * errorScale ? .miss : roll < 0.5 ? .volley : roll < 0.75 ? .lob : .passing
    case .tough: return roll < 0.05 * errorScale ? .miss : roll < 0.25 ? .volley : roll < 0.625 ? .lob : .passing
    }
  }
}

extension PracticeEngine {
  /// Keep the attack's launch speed. Give a scrambling defender a playable
  /// rebound on the same bearing, with the last stride available for a dive.
  mutating func chaseNetAttack() {
    guard var shot = flight, shot.defendedAttack else { return }
    let ball = shot.reboundEnd
    let feet = players[1].pos
    let gap = feet.distance(to: ball)
    // Preserve room for the last reaching step. Running the feet all the way
    // into the bounce leaves the racket trapped against the hip on a low lob.
    let run: Vec
    if BallContactWindow.atNet(feet,side:1) {
      let stride = min(1,1.24/max(0.001,gap))
      run = Self.own(1,Vec(x:ball.x+(feet.x-ball.x)*stride,y:ball.y+(feet.y-ball.y)*stride))
    } else {
      // Meet the lifting ball ahead of the hips and to the racket side.
      let wing = feet.x < ball.x ? -1.0 : 1.0
      run = Self.own(1,Vec(x:ball.x+wing*0.58,y:ball.y-0.55))
    }
    shot.contact = ball
    shot.opponentIntercept = CourtIntercept(point:run,progress:1)
    players[1].destination = run
    reactAt = time
    flight = shot
  }

  mutating func defendNetAttack(_ shot: BallFlight) {
    guard shot.defendedAttack, let run = shot.opponentIntercept,
          players[1].netEffort == nil else { return }
    let remaining = shot.time(at:1) - shot.elapsed
    let target = shot.worldBall(at:1)
    let ball = target.courtPosition, feet = players[1].pos, gap = feet.distance(to:ball)
    guard BallContactWindow.atNet(feet,side:1), remaining > 0, remaining <= 0.24, gap > Self.contactRadius, gap <= 1.9,
          feet.distance(to:run.point) <= 0.85 else { return }
    let reach = min(0.82,gap-0.55) / gap
    let landing = Self.own(1,Vec(x:feet.x+(ball.x-feet.x)*reach,y:feet.y+(ball.y-feet.y)*reach))
    guard BallContactWindow.atNet(landing,side:1) else { return }
    players[1].netEffort = NetEffort(stroke:.dive,serial:contactSerial,startTime:time,
      impactTime:time+remaining,progress:1,from:feet,landing:landing,target:target,reachable:true,afterBounce:true)
  }

  static let shortBallDepth = 5.0
  static func isShortBall(_ flight: BallFlight, receiving side: Int) -> Bool {
    guard flight.hitter != side, !flight.serve, flight.fault == nil else { return false }
    let depth = side == 0 ? length - flight.landing.y : flight.landing.y
    return depth >= shortBallDepth - 0.000001 && depth < net
  }
  func showsGoldenContact(_ side: Int) -> Bool {
    phase == .live && flight.map { Self.isShortBall($0, receiving: side) } == true
  }
  var playerIsApproaching: Bool {
    followingApproach[0] || (attacking[0] && players[0].pos.y < Self.net + 5.5)
  }

  mutating func prepareApproachReply(contestEveryBall: Bool = false, random: () -> Double) -> Bool {
    guard let incoming = flight, incoming.hitter == 0, incoming.fault == nil,
      incoming.kind != .drop, playerIsApproaching else { return false }
    guard incoming.approachReply == nil else { return true }
    let selection = settings.difficulty.approachReply(errorScale: settings.botErrorScale, random: random)
    let reply = settings.avatarBot != nil && selection == .miss ? .volley : selection
    flight!.approachReply = reply
    flight!.opponentReplyPrepared = true
    flight!.opponentError = nil
    flight!.missedChaseTarget = nil
    if reply == .miss {
      let distance = players[1].pos.distance(to: incoming.contact)
      let errors: [OpponentError] = !contestEveryBall && distance > 2.2 ? [.net, .wide, .long, .unreachable] : [.net, .wide, .long]
      let error = errors[Int(clamp(random(), 0, 0.999999) * Double(errors.count))]
      flight!.opponentError = error
      if error == .unreachable {
        let from = players[1].pos, contact = incoming.contact
        flight!.missedChaseTarget = Self.own(1, Vec(
          x: contact.x + (from.x - contact.x) / distance * 1.9,
          y: contact.y + (from.y - contact.y) / distance * 1.9))
      }
    }
    return true
  }
}
