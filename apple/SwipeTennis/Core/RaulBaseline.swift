#if DEBUG
import Foundation

/// Review times are integer offsets from actual impact at the engine's 120 Hz.
/// Keep the raw live pose distinct from replay interpolation at the same time.
struct RaulBaseline {
  struct Pair {
    let player: AthleteModel
    var rival: AthleteModel { player.isWoman ? .raul : .sara }
    var models: [AthleteModel] { [player,rival] }
    var opponentModels: [AthleteModel] { [rival,player] }
    static let original = Pair(player:.raul)
  }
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

  init?(_ stroke: StudioStroke, pair: Pair = .original) {
    guard let clip = StrokeStudioClip(stroke, wideBall:stroke.supportsWideBall, reviewPair:(pair.player,pair.rival)),
          clip.recording.playerModels == pair.models else { return nil }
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
  static let serveOffsets = [-72,-24,0,18,48,66]
  static func opponentServe(pair: Pair = .original) -> (recording: PointReplay, contact: Int)? {
    var settings = PracticeSettings(surface:.hard,allCourtTraining:false)
    settings.avatarBot = pair.player
    var game = PracticeEngine(settings:settings)
    game.playerModels = pair.opponentModels
    game.avatarAppearance = .init(model:pair.rival,wardrobe:.tour(pair.rival))
    game.scoring = PracticeScore(format:.tennis,firstServer:1)
    game.start(random:{0.8})
    var performance = CourtPerformance(game:game)
    for _ in 0..<900 {
      game.step(PointReplay.tick,random:{0.8})
      performance.update(game:game,dt:PointReplay.tick)
      guard let strike = performance.replay.strikes.first(where: { $0.serve && $0.hitter == 1 }) else { continue }
      let index = Int((strike.time/PointReplay.tick).rounded())
      if index+serveOffsets.last! < performance.replay.frames.count {
        guard index+serveOffsets[0] >= 0, performance.replay.playerModels == pair.opponentModels else { return nil }
        return (performance.replay,index)
      }
    }
    return nil
  }

  static func greeting(_ venue: TennisVenue, pair: Pair = .original) -> MatchHandshake {
    MatchHandshake(starts:[Vec(x:4,y:16),Vec(x:4,y:7)],ball:.zero,venue:venue,
                   firstSpeaker:0,models:pair.models)
  }
}
#endif
