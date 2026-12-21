#if DEBUG
import Foundation

/// Review times are integer offsets from actual impact at the engine's 120 Hz.
/// Keep the raw live pose distinct from replay interpolation at the same time.
struct RaulBaseline {
  static let models: [AthleteModel] = [.raul, .sara]
  static let orbit = Array(stride(from: 0, to: 360, by: 15))
  static let lockerTime = 0.9
  static let tapsTime = 3.72
  static let interviewTime = 2.1
  static let greetingOffsets = [-0.6, 0.51, 1.08, 1.8, 2.6]
  static let strokes: [StudioStroke] = [.serve, .forehand, .backhand, .chase]
  let clip: StrokeStudioClip
  let contact: Int
  let offsets: [Int]
  var frames: [RallyFrame] { clip.recording.frames }

  init?(_ stroke: StudioStroke) {
    guard let clip = StrokeStudioClip(stroke, wideBall:stroke.supportsWideBall, reviewPair:(.raul,.sara)),
          clip.recording.playerModels == Self.models else { return nil }
    self.clip = clip
    contact = Int((clip.impact / PointReplay.tick).rounded())
    switch stroke {
    case .serve: offsets = Self.serveOffsets
    case .chase: offsets = [-84, -60, -36, -12, 0, 36]
    default: offsets = [-60, -36, -12, 0, 12, 36, 66, 96]
    }
    guard contact + offsets[0] >= 0, contact + offsets.last! < clip.recording.frames.count else { return nil }
  }

  /// Exercise the opponent's real automatic serve, including the far-side
  /// pose solver and replay corrections, with a repeatable random stream.
  static let opponentModels: [AthleteModel] = [.sara,.raul]
  static let serveOffsets = [-72,-24,0,18,48,66]
  static func opponentServe() -> (recording: PointReplay, contact: Int)? {
    var settings = PracticeSettings(surface:.hard,allCourtTraining:false)
    settings.avatarBot = .raul
    var game = PracticeEngine(settings:settings)
    game.playerModels = opponentModels
    game.avatarAppearance = .init(model:.sara,wardrobe:.tour(.sara))
    game.scoring = PracticeScore(format:.tennis,firstServer:1)
    game.start(random:{0.8})
    var performance = CourtPerformance(game:game)
    for _ in 0..<900 {
      game.step(PointReplay.tick,random:{0.8})
      performance.update(game:game,dt:PointReplay.tick)
      guard let strike = performance.replay.strikes.first(where: { $0.serve && $0.hitter == 1 }) else { continue }
      let index = Int((strike.time/PointReplay.tick).rounded())
      if index+serveOffsets.last! < performance.replay.frames.count {
        guard index+serveOffsets[0] >= 0, performance.replay.playerModels == opponentModels else { return nil }
        return (performance.replay,index)
      }
    }
    return nil
  }

  static func greeting(_ venue: TennisVenue) -> MatchHandshake {
    MatchHandshake(starts:[Vec(x:4,y:16),Vec(x:4,y:7)],ball:.zero,venue:venue,
                   firstSpeaker:0,models:models)
  }
}
#endif
