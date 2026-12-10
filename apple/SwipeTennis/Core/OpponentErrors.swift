import Foundation

enum OpponentError: String, Codable, CaseIterable {
  case net, wide, unreachable, long
}

extension Difficulty {
  var title: String { self == .tough ? "Hard" : rawValue }
  var serveAndVolleyNetMissChance: Double {
    switch self {
    case .easy: 0.50
    case .medium: 0.30
    case .tough: 0.10
    }
  }
  var errorInterval: ClosedRange<Int> {
    switch self {
    case .easy: return 4...8
    case .medium: return 6...12
    case .tough: return 10...16
    }
  }
}

/// Counts ordinary opponent return opportunities across points; controlled lob feeds are excluded.
struct OpponentErrors: Codable {
  private(set) var remaining: Int?
  private var intervalRemainder: Double?
  private var serveReturns: Int?
  private var serveReturnMissed: Bool?

  mutating func next(
    difficulty: Difficulty, canMissByFootwork: Bool, errorScale: Double = 1,
    interval: ClosedRange<Int>? = nil, carryIntervalRemainder: Bool = false, random: () -> Double
  ) -> OpponentError? {
    if remaining == nil {
      let range = interval ?? difficulty.errorInterval
      let interval = range.lowerBound + Int(clamp(random(), 0, 0.999999) * Double(range.count))
      // Carry rounding across avatar lapses so small calibration steps still
      // change the average interval, including when Easy rolls only 8 or 9.
      let precise = max(2, Double(interval) / errorScale + (intervalRemainder ?? 0))
      let whole = precise.rounded()
      remaining = Int(whole)
      intervalRemainder = carryIntervalRemainder ? precise - whole : nil
    }
    remaining! -= 1
    guard remaining == 0 else { return nil }
    remaining = nil
    let choices = OpponentError.allCases.filter { canMissByFootwork || $0 != .unreachable }
    return choices[Int(clamp(random(), 0, 0.999999) * Double(choices.count))]
  }

  mutating func resetAfterMiss() { remaining = nil }

  mutating func prepareServeReturn(difficulty: Difficulty, random: () -> Double) -> OpponentError? {
    guard serveReturnMissed != true else { return nil }
    let attempts = (serveReturns ?? 0) + 1
    serveReturns = attempts
    let earliest = difficulty == .easy ? 4 : difficulty == .medium ? 6 : 8
    guard attempts >= earliest, attempts >= earliest + 3 || random() < 0.25 else { return nil }
    return .wide
  }

  mutating func recordServeReturnMiss() { serveReturnMissed = true }
}

extension PracticeEngine {
  mutating func prepareOpponentReply(contestEveryBall: Bool = false, random: () -> Double) {
    guard !settings.local, flight?.isDefensiveLob != true, flight?.defendedAttack != true else { return }
    if flight?.netExchange?.exhausted == true && flight?.opponentError == .unreachable { return }
    if prepareApproachReply(contestEveryBall: contestEveryBall, random: random) { return }
    guard !settings.local, let incoming = flight, incoming.hitter == 0,
      incoming.fault == nil, !incoming.opponentReplyPrepared else { return }
    flight!.opponentReplyPrepared = true
    if settings.avatarBot != nil, incoming.serve {
      flight!.opponentError = opponentErrors.prepareServeReturn(difficulty: settings.difficulty, random: random)
      return
    }
    if incoming.kind == .drop || incoming.kind == .slice {
      let isDrop = incoming.kind == .drop
      let speed = settings.opponentRunSpeed(chasingDrop: isDrop)
      let travel = CourtTactics.travelTime(distance: players[1].pos.distance(to: incoming.contact), speed: speed)
      let succeeds = !isDrop || contestEveryBall || dropReturns.next(
        difficulty: settings.difficulty, groupSize: settings.botDropReturnGroup, random: random)
      let reaction = isDrop ? 0.06 : settings.botReaction

      if isDrop {
        flight!.dropReachable = succeeds
        // Every drop is chased. A missed read begins late and arrives after the low second bounce.
        if !succeeds { reactAt = time + max(0.2, flight!.duration - travel + 0.2) }
        else { reactAt = time + reaction }
      }
      return // Protected touch-shot returns do not consume an ordinary-error opportunity.
    }
    guard !incoming.trainingApproach, !(incoming.kind == .lob && contestEveryBall) else { return }
    let error = opponentErrors.next(
      difficulty: settings.difficulty,
      canMissByFootwork: settings.avatarBot == nil && !contestEveryBall && players[1].pos.distance(to: incoming.contact) > 2.2,
      errorScale: settings.avatarBot == nil ? settings.botErrorScale : min(1, settings.botErrorScale),
      interval: settings.botErrorInterval, carryIntervalRemainder: settings.avatarBot != nil, random: random)
    flight!.opponentError = error
    if error == .unreachable {
      // A late chase stops short of contact. Keep a real, visible gap instead of faking a hit.
      let contact = incoming.contact
      let from = players[1].pos
      let distance = from.distance(to: contact)
      flight!.missedChaseTarget = Self.own(1, Vec(
        x: contact.x + (from.x - contact.x) / distance * 1.9,
        y: contact.y + (from.y - contact.y) / distance * 1.9))
    }
  }
}
