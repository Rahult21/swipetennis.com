import Foundation

enum DoublesRole: String, CaseIterable {
  case net = "Net", baseline = "Baseline"
}

enum DoublesFeed: String, CaseIterable {
  case drive = "Crosscourt", lob = "Lob"
}

/// Court coordinates are metres from the near baseline, centred on the middle strap.
struct DoublesDrill {
  static let length = 23.77, halfWidth = 5.485
  static let netY = length / 2
  let role: DoublesRole
  let feed: DoublesFeed
  private(set) var players: [Vec]
  private(set) var humanTarget: Vec
  private(set) var partnerTarget: Vec
  private(set) var cue = ""
  private(set) var winner: Int?
  private(set) var contacts = 0
  private(set) var hitter = 3
  private(set) var origin: Vec
  private(set) var landing: Vec
  private(set) var elapsed = 0.0
  private(set) var time = 0.0
  private(set) var duration = 2.2
  private var lob: Bool
  private(set) var initialHeight = 1.05
  private var swingRemaining = 0.0
  private var aim = 0.0
  private var depth = 0.0

  init(role: DoublesRole, feed: DoublesFeed) {
    self.role = role
    self.feed = feed
    let front = Vec(x: -2.6, y: 9), back = Vec(x: 2.6, y: 1.5)
    players = [role == .net ? front : back, role == .net ? back : front,
               Vec(x: 2.5, y: 15.1), Vec(x: -3, y: 22)]
    humanTarget = players[0]
    partnerTarget = players[1]
    origin = players[3]
    lob = feed == .lob
    landing = Vec(x: lob ? -2.9 : 3.3, y: 2)
    duration = lob ? 3.2 : 2.3
    updateTargets()
  }

  private var progress: Double { elapsed / duration }
  var ball: Vec {
    Vec(x: origin.x + (landing.x - origin.x) * progress,
        y: origin.y + (landing.y - origin.y) * progress)
  }
  private var liveHeight: Double?
  var height: Double {
    if let liveHeight { return liveHeight }
    let t = progress
    if t <= 1 { return initialHeight * (1-t) + (lob ? 22 : 5.4) * t * (1-t) }
    let bounce = (elapsed-duration) / 0.52
    return max(0, 4 * bounce * (1-bounce))
  }

  mutating func move(to point: Vec) {
    humanTarget = Vec(x: clamp(point.x, -5.8, 5.8), y: clamp(point.y, -1.5, 11.1))
  }
  mutating func swing(across: Double, deep: Double) {
    swingRemaining = 0.48
    aim = clamp(across, -1, 1) * 5.1
    depth = clamp(deep, 0, 1)
  }
  private func advance(_ p: Vec, to target: Vec, by distance: Double) -> Vec {
    let scale = min(1, distance / max(0.001, p.distance(to: target)))
    return Vec(x: p.x + (target.x-p.x)*scale, y: p.y + (target.y-p.y)*scale)
  }

  /// Forecourt player closes the angle. The deeper player takes any ball that gets through.
  private func interceptX(at y: Double) -> Double {
    let delta = landing.y - origin.y
    guard abs(delta) > 0.1 else { return landing.x }
    return origin.x + (landing.x-origin.x) * clamp((y-origin.y)/delta, 0, 1)
  }
  private mutating func updateTargets() {
    let humanFront = role == .net
    let incoming = hitter >= 2
    if humanFront {
      let crossed = humanTarget.x > -0.3
      partnerTarget = Vec(x: crossed ? -2.7 : 2.7, y: 1.5)
      cue = crossed ? "Partner covering your left lane" : "Partner holding the right lane"
      if incoming && (lob || ball.y < players[0].y - 0.8) {
        partnerTarget = landing
        cue = lob ? "Partner chasing the lob" : "Partner taking the deep ball"
      }
    } else {
      let cross = incoming && !lob
      partnerTarget = Vec(x: cross ? interceptX(at: 9.2) : (humanTarget.x < 0 ? 2.6 : -2.6), y: 9.2)
      cue = cross ? "Partner poaching · cover behind" :
        (incoming && lob ? "Yours deep · partner switching across" : "Partner guarding the net")
    }
  }
  mutating func tick(_ dt: Double) {
    guard winner == nil, dt > 0 else { return }
    time += dt
    elapsed += dt
    updateTargets()
    let incoming = hitter >= 2
    let farNetX = incoming || lob ? -players[3].x * 0.65 : clamp(interceptX(at: 15.1), -5, 5)
    let targets = [humanTarget, partnerTarget, Vec(x: farNetX, y: 15.1),
                   incoming ? Vec(x: -players[2].x, y: 22) : landing]
    for i in players.indices {
      players[i] = advance(players[i], to: targets[i], by: (i == 0 ? 6.6 : 5.8) * dt)
    }
    defer { swingRemaining = max(0, swingRemaining-dt) }
    let candidates = incoming ? [0, 1] : [2, 3]
    for i in candidates where (i != 0 || swingRemaining > 0) {
      guard height > 0.08, height < 2.65, players[i].distance(to: ball) < 1.35 else { continue }
      let hit = ball, contactHeight = height
      let nextLob = i >= 2 && contacts % 5 == 3
      let x: Double
      let y: Double
      if i == 0 {
        x = aim
        y = 16.5 + depth * 6.1
      } else if i == 1 {
        x = players[2].x >= 0 ? -3.8 : 3.8
        y = 21.8
      } else {
        let frontX = role == .net ? players[0].x : players[1].x
        x = nextLob ? frontX : (hit.x > 0 ? -3.4 : 3.4)
        y = 1.9
      }
      origin = hit
      landing = Vec(x: x, y: y)
      hitter = i
      initialHeight = contactHeight
      lob = nextLob
      duration = nextLob ? 3.1 : max(0.95, hit.distance(to: landing)/10)
      elapsed = 0
      swingRemaining = 0
      contacts += 1
      updateTargets()
      return
    }
    if elapsed >= duration + 0.52 { winner = incoming ? 1 : 0 }
  }
}

/// One server frame, in team A's court coordinates. Every device draws its own player first.
struct ClubDoublesFrame: Decodable {
  let players, targets: [Vec]
  let hitter, server, contacts: Int
  let time, elapsed, duration, initialHeight, height: Double
  let origin, landing: Vec
  let lob, waiting: Bool

  static func order(for seat: Int) -> [Int] {
    [seat, seat ^ 1, seat < 2 ? 2 : 0, seat < 2 ? 3 : 1]
  }
}

extension DoublesDrill {
  init?(frame f: ClubDoublesFrame, seat: Int, role: DoublesRole) {
    guard (0..<4).contains(seat), (0..<4).contains(f.hitter), f.players.count == 4,
          f.targets.count == 4, f.duration > 0 else { return nil }
    let order = ClubDoublesFrame.order(for: seat)
    func local(_ p: Vec) -> Vec { seat < 2 ? p : Vec(x: -p.x, y: Self.length-p.y) }
    self.init(role: role, feed: .drive)
    players = order.map { local(f.players[$0]) }
    humanTarget = local(f.targets[seat])
    partnerTarget = local(f.targets[seat ^ 1])
    hitter = order.firstIndex(of: f.hitter)!
    origin = local(f.origin)
    landing = local(f.landing)
    elapsed = f.elapsed
    time = f.time
    contacts = f.contacts
    duration = f.duration
    initialHeight = f.initialHeight
    liveHeight = f.height
    lob = f.lob
  }
}
