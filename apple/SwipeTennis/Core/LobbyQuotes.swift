import Foundation

enum LobbyMove: String, CaseIterable {
  case autograph, racketTaps, interview

  /// Remember the moves already shown in this round across app launches.
  static func next(in defaults: UserDefaults = .standard) -> Self {
    let key = "lobbyMovesShown"
    var shown = (defaults.stringArray(forKey: key) ?? []).compactMap(Self.init(rawValue:))
    var options = allCases.filter { !shown.contains($0) }
    if options.isEmpty {
      // Start a new round without repeating the last move of the old one.
      options = allCases.filter { $0 != shown.last }
      shown.removeAll()
    }
    let move = options.randomElement()!
    shown.append(move)
    defaults.set(shown.map(\.rawValue), forKey: key)
    return move
  }
}

struct LobbyQuotes {
  private var previous: Int?

  mutating func next(for athlete: AthleteModel) -> String {
    // Exclude the same words even when switching between voices.
    let options = (1...7).filter { $0 != previous }
    let index = options.randomElement()!
    previous = index
    let voice = athlete.isWoman ? "female" : "male"
    return "lobby-\(voice)-\(index)"
  }
}

// The speech clock belongs to the recording. It can outlast a complete
// autograph or racket loop. The blink clock continues between lines.
struct LobbyExpression {
  var jaw: Float = 0
  var round: Float = 0
  var smile: Float = 0
  var blink: Float = 0
  var speaking = false

  static func sample(elapsed: Double, power: Float?, afterLine: Double?) -> Self {
    func ease(_ x: Double) -> Float {
      let u = Float(max(0,min(1,x)))
      return u*u*(3-2*u)
    }
    func blink(_ time: Double) -> Float {
      ease((time+0.095)/0.085)*(1-ease((time-0.080)/0.145))
    }
    let t = elapsed.truncatingRemainder(dividingBy:12.8)
    var face = Self()
    face.blink = max(blink(t-1.84),blink(t-5.52),blink(t-10.27))
    if let power {
      face.speaking = true
      // Meter values are in dBFS. Keep breaths and gaps between words closed.
      let sound = ease(Double(power+36)/22)
      face.jaw = 0.62*sound
      face.round = 0.77*sound*(1.16-sound)
    } else if let end = afterLine {
      face.jaw = 0
      face.smile = ease(end/0.42)*(1-ease((end-1.55)/1.22))
      if end < 0.78 { face.blink = blink(end-0.19) }
    }
    return face
  }
}
