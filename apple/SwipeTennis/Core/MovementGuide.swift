import Foundation

enum MovementGuideKind: Hashable { case receive, approach, recover }

/// Local display preferences. Court targets and gesture recognition never depend on these.
struct CourtVisualAids {
  static let yellowKey = "showHittingZone"
  static let whiteKey = "showRecoveryPosition"
  static let blueKey = "showServePosition"
  let yellow, white, blue: Bool

  static func register(in defaults: UserDefaults = .standard) {
    let previous = defaults.object(forKey:"guides") as? Bool ?? true
    defaults.register(defaults:[yellowKey:previous, whiteKey:previous, blueKey:true])
  }

  init(_ defaults: UserDefaults = .standard, showAll: Bool = false) {
    yellow = showAll || (defaults.object(forKey:Self.yellowKey) as? Bool ?? true)
    white = showAll || (defaults.object(forKey:Self.whiteKey) as? Bool ?? true)
    blue = showAll || (defaults.object(forKey:Self.blueKey) as? Bool ?? true)
  }

  func shows(_ kind: MovementGuideKind) -> Bool { kind == .recover ? white : yellow }
}

struct MovementGuide: Equatable {
  let kind: MovementGuideKind
  let from: Vec
  let to: Vec

  func acceptsResetFlick(_ delta: Vec, endingAt point: Vec) -> Bool {
    guard kind == .recover else { return false }
    if point.distance(to:to) <= PracticeEngine.contactRadius { return true }
    let path = Vec(x:to.x-from.x,y:to.y-from.y)
    // A compact flick from the player's vicinity can cover the full distance to white.
    let start = Vec(x:point.x-delta.x,y:point.y-delta.y)
    return start.distance(to:from) <= PracticeEngine.contactRadius && delta.length > 0
      && delta.length <= min(1.2,path.length) && delta.x*path.x+delta.y*path.y >= 0.95*delta.length*path.length
  }
}

/// One demonstration per action, at most three during the lifetime of a practice screen.
struct SwipeCoach {
  private(set) var shown: Set<MovementGuideKind> = []
  private(set) var active: MovementGuide?
  private(set) var elapsed = 0.0
  let duration = 2.4

  mutating func update(guide: MovementGuide?, delta: Double) {
    if let active {
      elapsed += max(0, delta)
      if guide?.kind != active.kind || elapsed >= duration { self.active = nil }
    }
    guard active == nil, let guide, shown.count < 3, !shown.contains(guide.kind) else { return }
    shown.insert(guide.kind)
    active = guide
    elapsed = 0
  }

  mutating func dismiss() { active = nil }
}

extension PracticeEngine {
  func movementGuide(_ side: Int) -> MovementGuide? {
    if let to = serveReceiveTarget(side) {
      let from = players[side].pos
      return from.distance(to: to) > Self.contactRadius
        || players[side].destination.distance(to: to) > Self.contactRadius
        ? MovementGuide(kind: .receive, from: from, to: to) : nil
    }
    guard phase == .live, let flight, flight.fault == nil else { return nil }
    let from = players[side].pos
    if flight.hitter != side {
      let to = intercept(side)
      // A player crossing yellow still needs a movement command if their old route would carry
      // them out again before the ball arrives (especially after a fast opponent volley).
      return from.distance(to: to) > Self.contactRadius
        || players[side].destination.distance(to: to) > Self.contactRadius
        ? MovementGuide(kind: .receive, from: from, to: to) : nil
    }
    if followingApproach[side] { return nil }
    if canFollowShot(side) && flight.returnedShortBall == true && approachAvailable[side] {
      let to = CourtTactics.netCoverage(side: side, opponentContact: flight.contact)
      return from.distance(to: to) > 0.5
        ? MovementGuide(kind: .approach, from: from, to: to) : nil
    }
    let to = recoveryTarget(side)
    return from.distance(to: to) > 0.5
      ? MovementGuide(kind: .recover, from: from, to: to) : nil
  }

  func canFollowShot(_ side: Int) -> Bool {
    guard side != 0 || queuedPower == nil else { return false }
    guard phase == .live, let flight, flight.hitter == side, !flight.serve, flight.fault == nil,
      flight.progress < 0.8, side == 0 || settings.local else { return false }
    // A successful approach split closes this exchange, even just before the bounce.
    return !(splitTimed[side] && splitStarted[side] >= time - flight.elapsed && attacking[side])
  }

  func offersSwipeApproach(_ side: Int) -> Bool {
    guard canFollowShot(side), let flight else { return false }
    return flight.returnedShortBall == true || flight.trainingApproach || demo != nil
      || (side == 0 && !coach.approaches.isEmpty)
  }

  mutating func followShot(_ side: Int) {
    guard canFollowShot(side), let flight else { return }
    if side == 0 { demo?.approached = true }
    if !followingApproach[side] {
      tactics[side].approaches += 1
      if side == 0 && settings.clubEncounter != nil {
        var reads = rivalReads ?? RivalReads()
        reads.observeApproach(flight.landing.x < Self.width/2 ? 0 : 1)
        rivalReads = reads
      }
    }
    approachAvailable[side] = false
    players[side].recoveryFlight = nil
    attacking[side] = true
    followingApproach[side] = true
    if side == 0 {
      for index in coach.approaches.indices { coach.approaches[index].commanded = true }
    }
    players[side].destination = Self.own(
      side, CourtTactics.netCoverage(side: side, opponentContact: flight.contact))
  }

  /// Human receivers hold depth on ordinary balls. A short-ball call opens
  /// only the space between the player's feet and the receiving ring.
  func receivingDepth(_ proposed: Double, side: Int) -> Double {
    guard phase == .live, let flight, flight.hitter != side,
      side == 0 || settings.local else { return proposed }
    let feet = players[side].pos.y
    if flight.rallyDive != nil || players[side].receiveFlight == contactSerial { return proposed }
    let ring = showsGoldenContact(side) ? intercept(side).y : feet
    return side == 0 ? max(proposed, min(feet, ring)) : min(proposed, max(feet, ring))
  }

  /// Resolve a receiving run against the incoming ball on the host.
  @discardableResult
  mutating func runToContact(_ side: Int, pace: Double? = nil) -> Bool {
    guard contactGuide(side) != nil else { return false }
    receiveAtGuide(side)
    if let pace { players[side].runPace = clamp(pace,0.75,1.25) }
    return true
  }

  private mutating func positionDuringRally(_ side: Int, epoch: Int?, pace: Double?) {
    guard phase == .live, epoch == contactSerial, let flight, flight.power == nil,
          flight.fault == nil || outBallChaseTarget(side) != nil, committedRun(side) == nil else { return }
    let receiver = 1 - flight.hitter
    let contact = contactWindow(receiver)?.entry ?? 1
    guard flight.time(at: contact) - flight.elapsed > 0.16 else { return }
    runToContact(side,pace:pace ?? 0.8)
  }

  mutating func apply(_ action: PracticeGestureAction, side: Int, shotEpoch: Int? = nil, movementEpoch: Int? = nil, runPace: Double? = nil, shotDistance: Double? = nil, displayedLanding: Vec? = nil) {
    guard !phase.isPlaying || side != 0 || (queuedPower == nil && flight?.power == nil) else { return }
    if case .shotSwipe = action, shotEpoch != shotGestureEpoch(side) { return }
    switch action {
    case .position(let point):
      if canReset(side), movementEpoch == contactSerial { resetPosition(side,to:point,pace:runPace ?? 1) }
      else { positionDuringRally(side,epoch:movementEpoch,pace:runPace) }
    case .move(let point):
      if canReset(side) {
        guard movementEpoch == nil || movementEpoch == contactSerial else { return }
        resetPosition(side,to:point,pace:runPace ?? 1)
        return
      }
      guard committedRun(side) == nil else { return }
      if let movementEpoch {
        guard movementEpoch == contactSerial, acceptsCourtMovement,
              flight?.fault == nil || outBallChaseTarget(side) != nil else { return }
      }
      if !runToContact(side,pace:runPace ?? 1) && flight?.fault == nil {
        if movementEpoch != nil { move(side,to:point) } else { steer(side,to:point) }
      }
    case .aim(let point): if canChooseShot(side) { players[side].aim = point }
    case .shot(let kind):
      if kind == .drop || kind == .slice { selectTouchShot(kind, side: side, epoch: shotEpoch, distance: shotDistance, displayedLanding: displayedLanding) }
      else if canChooseShot(side) { choose(side, kind) }
    case .courtTap(let point):
      guard movementEpoch == nil || movementEpoch == contactSerial else { return }
      tapCourt(side, at: point)
    case .run(let delta):
      guard canReset(side) || committedRun(side) == nil else { return }
      guard movementEpoch == nil || movementEpoch == contactSerial else { return }
      swipeCourt(side,delta:delta,pace:runPace ?? 1)
    case .shotSwipe(let delta): selectShotSwipe(delta, side: side, displayedLanding: displayedLanding)
    case .guidedMove(let kind):
      // Resolve against the live target: the ball may have moved since the swipe began.
      guard movementEpoch == nil || movementEpoch == contactSerial else { return }
      switch kind {
      case .receive: receiveAtGuide(side)
      case .approach: followShot(side)
      case .recover: if recoveryGuide(side) != nil { recover(side) }
      }
      // A tap and a flick toward the same circle use the same running gait.
      players[side].runPace = 1
    }
  }
}
