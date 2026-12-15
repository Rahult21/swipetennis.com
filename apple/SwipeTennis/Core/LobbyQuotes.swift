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

/// A sampled mouth shape. Amplitude alone can't distinguish "ball" from
/// "feel", or close both lips on a voiced M.
struct LobbyMouth: Sendable {
  var jaw: Float = 0
  var round: Float = 0

  static func metered(_ power: Float) -> Self {
    let t = min(1,max(0,(power+36)/22))
    let sound = t*t*(3-2*t)
    return Self(jaw:0.72*sound,round:0.32*sound*(1.16-sound))
  }
}

struct LobbySpeechTrack {
  private struct Cue {
    let start: Double
    let mouth: LobbyMouth
  }
  private let cues: [Cue]
  var duration: Double { cues.last?.start ?? 0 }

  init?(recording: String, duration: Double) {
    guard let line = LobbyPhonemes.lines[recording] else { return nil }
    cues = line.split(separator:" ").compactMap { token in
      let digits = token.prefix(while:{ $0.isNumber })
      guard let tick = Double(digits) else { return nil }
      let shape: LobbyMouth
      switch token.dropFirst(digits.count) {
      case "SIL", "B", "M", "P": shape = .init()
      case "F", "V": shape = .init(jaw:0.07)
      case "S", "Z", "T", "D", "N", "TH", "DH": shape = .init(jaw:0.14)
      case "SH", "ZH", "JH", "CH": shape = .init(jaw:0.22,round:0.54)
      case "W", "UW": shape = .init(jaw:0.29,round:0.96)
      case "OW", "OY", "AO": shape = .init(jaw:0.63,round:0.78)
      case "R", "ER": shape = .init(jaw:0.37,round:0.43)
      case "IY", "IH": shape = .init(jaw:0.40)
      case "EY", "EH", "AH": shape = .init(jaw:0.67)
      case "AA", "AY", "AE", "AW": shape = .init(jaw:0.92)
      default: shape = .init(jaw:0.31)
      }
      return Cue(start:tick/100,mouth:shape)
    }
    // Fall back to metering if the recording is replaced without realigning.
    guard cues.count > 1, abs(self.duration-duration) < 0.045 else { return nil }
  }

  func sample(at time: Double, power: Float) -> LobbyMouth {
    guard time >= 0, time < duration, power > -54,
          let i = cues.lastIndex(where:{ $0.start <= time }) else { return .init() }
    let cue = cues[i]
    let remaining = cues[i+1].start-time
    let elapsed = time-cue.start
    // Cross-fade around each boundary, leaving the midpoint of even
    // short consonants intact. The shape is a function of playback time.
    let j = elapsed < remaining ? i : i+1
    var shape = cue.mouth
    if j > 0, j < cues.count-1 {
      let boundary = cues[j].start
      let width = min(0.036,0.45*min(boundary-cues[j-1].start,cues[j+1].start-boundary))
      if width > 0 && abs(time-boundary) < width {
        let x = Float(0.5 + 0.5*(time-boundary)/width)
        let t = x*x*(3-2*x)
        let a = cues[j-1].mouth, b = cues[j].mouth
        shape = LobbyMouth(jaw:a.jaw+(b.jaw-a.jaw)*t,round:a.round+(b.round-a.round)*t)
      }
    }
    let intensity = min(1,max(0,(power+54)/20))
    shape.jaw *= intensity*(0.72+0.28*LobbyMouth.metered(power).jaw/0.72)
    shape.round *= intensity
    return shape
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
    sample(elapsed:elapsed,mouth:power.map(LobbyMouth.metered),afterLine:afterLine)
  }

  static func sample(elapsed: Double, mouth: LobbyMouth?, afterLine: Double?) -> Self {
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
    if let mouth {
      face.speaking = true
      face.jaw = mouth.jaw
      face.round = mouth.round
    } else if let end = afterLine {
      face.jaw = 0
      face.smile = ease(end/0.42)*(1-ease((end-1.55)/1.22))
      if end < 0.78 { face.blink = blink(end-0.19) }
    }
    return face
  }
}
