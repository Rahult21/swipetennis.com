import Foundation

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
  func approachReply(random: () -> Double) -> ApproachReply {
    let roll = clamp(random(), 0, 0.999999)
    switch self {
    case .easy: return roll < 1 / 3 ? .miss : .volley
    case .medium: return roll < 0.15 ? .miss : roll < 0.5 ? .volley : roll < 0.75 ? .lob : .passing
    case .tough: return roll < 0.05 ? .miss : roll < 0.25 ? .volley : roll < 0.625 ? .lob : .passing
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
    let stride = min(1.12, max(0, gap - 0.85))
    let run = Self.own(1, Vec(x: ball.x + (feet.x-ball.x)*stride/max(0.001,gap),
                              y: ball.y + (feet.y-ball.y)*stride/max(0.001,gap)))
    let travel = CourtTactics.travelTime(distance: feet.distance(to:run), speed:settings.opponentRunSpeed())
    let recovery = max(0, (players[1].netEffort.map { $0.impactTime + $0.stroke.recovery } ?? time) - time)
    shot.contact = ball
    shot.extendedReboundDuration = max(shot.reboundDuration, recovery + travel + 0.30 - shot.time(at:0.8))
    shot.opponentIntercept = CourtIntercept(point:run,progress:1)
    players[1].destination = run
    reactAt = time
    flight = shot
  }

  mutating func defendNetAttack(_ shot: BallFlight) {
    guard shot.defendedAttack, let run = shot.opponentIntercept,
          players[1].netEffort == nil, shot.progress >= 0.8 else { return }
    let remaining = shot.time(at:1) - shot.elapsed
    let target = shot.worldBall(at:1)
    let ball = target.courtPosition, feet = players[1].pos, gap = feet.distance(to:ball)
    guard remaining > 0, remaining <= 0.24, gap > Self.contactRadius, gap <= 1.9,
          feet.distance(to:run.point) <= 0.85 else { return }
    let reach = min(0.82,gap-0.55) / gap
    let landing = Self.own(1,Vec(x:feet.x+(ball.x-feet.x)*reach,y:feet.y+(ball.y-feet.y)*reach))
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
    let reply = settings.difficulty.approachReply(random: random)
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
