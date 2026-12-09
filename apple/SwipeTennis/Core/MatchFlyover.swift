import Foundation

enum MatchFlyover {
  static let duration = 15.0
  static func showsHeadToHead(at seconds: Double) -> Bool { seconds >= duration - 6 }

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

  static let soundtrack = "arenaLaunch"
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
    let radius = 46*(1-descent)+2
    let height = 39 + 94*(1-descent) + 9*sin(.pi*t)
    let eye = target + CourtPoint3D(radius*sin(angle),height,radius*cos(angle))
    // Fit the long court in landscape and the doubles sidelines on narrow phones.
    let fov = 53 + max(0,0.46-aspect)*80
    return PlayerCamera(eye:eye,target:target,verticalFOV:fov)
  }
}
