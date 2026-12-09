import Foundation

enum MatchFlyover {
  static let duration = 18.0
  static let reveal = 4.0
  static let clearCourt = duration - 1.5

  static func matchupOpacity(at seconds: Double, reduceMotion: Bool) -> Double {
    guard seconds >= reveal, seconds < clearCourt else { return 0 }
    return reduceMotion ? 1 : min(1,(seconds-reveal)/0.45,(clearCourt-seconds)/0.45)
  }

  static func showsHeadToHead(at seconds: Double) -> Bool { seconds >= 12 && seconds < clearCourt }

  struct Record {
    let wins, losses: Int
    let scope: String

    init(wins: Int, matches: Int, scope: String) {
      self.wins = wins
      losses = max(0, matches - wins)
      self.scope = scope
    }

    static func ranked(_ rating: STRating) -> Self {
      Self(wins: rating.wins, matches: rating.humanMatches, scope: "Ranked")
    }
  }

  static let soundtracks = (1...4).map { "arenaOpening-\($0)" }
  static func nextTrack(in defaults: UserDefaults = .standard) -> String {
    let key = "lastArenaOpening"
    let previous = defaults.string(forKey:key)
    let next = soundtracks.filter { $0 != previous }.randomElement() ?? soundtracks[0]
    defaults.set(next,forKey:key)
    return next
  }

  // Stable for a match. The rotating cheer travels around the actual bowl
  // in angular order, independently of the order the stands were built.
  struct Gallery {
    let seed: UInt32
    func response(section: Int, bearing: Double, seconds: Double) -> Response {
      let hash = (seed &+ UInt32(section) &* 747796405) &* 2891336453
      let delay = Double(hash % 1000) / 1000
      let offset = Double(seed % 360)/360
      let direction = seed & 1 == 0 ? 1.0 : -1.0
      let phase = offset + direction * bearing / (2 * .pi)
      let start = 11.1 + (phase - floor(phase))*4.15 + delay*0.24
      let age = seconds - start
      if age >= 0 && age < 2.35 { return .wave(min(33,Int(age*14.4))) }
      let period = 4.2 + Double((hash >> 10) % 24)*0.1
      let beat = (seconds+period*delay).truncatingRemainder(dividingBy:period)
      if beat < 1.6 && seconds < 17.6 { return .applause(Int(beat*6)%4) }
      return .watching
    }
    enum Response: Equatable { case watching, applause(Int), wave(Int) }
  }

  static let musicKey = "matchLaunchMusic"

  static func musicEnabled(in defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: musicKey) as? Bool ?? true
  }

  static let center = CourtPoint3D(4.115,0,11.885)
  static let courts: [CourtPoint3D] = {
    var sites: [CourtPoint3D] = []
    for sign: Float in [-1,1] {
      for x: Float in [41,62] {
        for z: Float in [-63,-20,20,63] { sites.append(center + [sign*x,0,z]) }
      }
      for x: Float in [-11,11] { sites.append(center + [x,0,sign*66]) }
    }
    return sites
  }()

  static func camera(seconds: Double, aspect: Float, reduceMotion: Bool) -> PlayerCamera {
    let t = reduceMotion ? 0.47 : Float(min(1,max(0,seconds/duration)))
    let sweep = t*t*(3-2*t)
    let approach = max(0,(t-0.23)/0.77)
    let descent = approach*approach*(3-2*approach)
    let offset = (1-sweep)*(1-sweep)
    let target = center + CourtPoint3D(-42*offset,0,-27*offset+14*sin(.pi*t)*offset)
    let angle = -0.94*(1-sweep)
    // Finish above the near gallery, looking along the court. Keep the
    // near rows in the foreground so the final cheer is visible on phones.
    let radius = 48 - 10*sin(.pi*descent)
    let height = 32 + 101*(1-descent) + 9*sin(.pi*t)
    let eye = target + CourtPoint3D(radius*sin(angle),height,radius*cos(angle))
    // Fit the long court in landscape and the doubles sidelines on narrow phones.
    let fov = 53 + max(0,0.46-aspect)*80
    return PlayerCamera(eye:eye,target:target,verticalFOV:fov)
  }
}
