import Foundation

/// Examples are recorded through the match engine and its actual footwork and racket solver.
/// Changing a stroke in gameplay therefore also changes the locker room demonstration.
enum StudioStroke: String, CaseIterable {
  case serve = "Serve", forehand = "Forehand", backhand = "Backhand", volley = "Volley", chase = "Run"

  var supportsWideBall: Bool { self == .forehand || self == .backhand }

  var cue: String {
    switch self {
    case .serve: return "Watch the tossing shoulder rise, then the racket climb through contact."
    case .chase: return "Watch the first step toward the ball and the outside foot plant before the return."
    case .forehand: return "Watch the outside leg load and the hitting shoulder turn through the ball."
    case .backhand: return "Watch the hitting shoulder turn toward the net and the racket extend through contact."
    case .volley: return "Watch the step toward the ball and the short punch in front of the body."
    }
  }
}

struct StrokeStudioClip {
  let stroke: StudioStroke
  let wideBall: Bool
  let recording: PointReplay
  let start, impact, end: Double
  var duration: Double { end-start }
  var contactTime: Double { impact-start }
  func frame(_ time: Double) -> RallyFrame? { recording.frame(at:start+clamp(time,0,duration)) }

  init?(_ stroke: StudioStroke, wideBall: Bool = false,
        reviewPair: (AthleteModel, AthleteModel)? = nil) {
    self.stroke = stroke
    self.wideBall = wideBall && stroke.supportsWideBall
    let wide = self.wideBall
    var game: PracticeEngine
    // Reproduce a review without selecting an athlete or writing to the locker.
    func configureReview(_ game: inout PracticeEngine) {
      guard let (player, rival) = reviewPair else { return }
      game.playerModels = [player, rival]
      game.avatarAppearance = .init(model:player, wardrobe:.tour(player))
    }
    if stroke == .serve {
      game = TrainingFeed.serve(.wide,surface:.hard)
      configureReview(&game)
      game.requestServe(0)
    } else {
      game = PracticeEngine(settings:.init(local:true,surface:.hard,allCourtTraining:false))
      configureReview(&game)
      game.phase = .live
      let net = stroke == .volley
      let side = (stroke == .backhand) != (reviewPair?.0 ?? AthleteModel.selected).leftHanded ? -1.0 : 1.0
      let startX = wide ? 4.115-side*0.45 : stroke == .chase ? 1.78 : 4.115
      game.players[0].pos = Vec(x:startX,y:net ? 15.6 : 22.6)
      game.players[1].pos = Vec(x:4.115,y:1)
      for i in 0...1 { game.players[i].destination = game.players[i].pos }
      let shotX = wide ? 4.115+side*2.6 : stroke == .chase ? 6.75 : 4.115+side*(net ? 0.68 : 0.43)
      game.launch(1,aim:Vec(x:shotX,
                            y:net ? 20.8 : game.players[0].pos.y - PracticeEngine.bounceSpacing + 0.72),kind:.cross)
      if wide || stroke == .chase { game.apply(.guidedMove(.receive),side:0) }
      if stroke == .forehand { game.selectShotSwipe(Vec(x:-82,y:-124),side:0) }
      if stroke == .backhand { game.selectShotSwipe(Vec(x:29,y:-31),side:0) }
    }
    var performance = CourtPerformance(game:game)
    var strike: RecordedStrike?
    var recovered = false
    let tail = wide ? 0.94 : 0.63
    // Record the same footwork, contact and recovery commands used in a match.
    if wide { performance.update(game:game,dt:0) }
    for _ in 0..<900 {
      if let serve = game.servePreparation, serve.acceptsSwing {
        game.swingServe(Vec(x: 0, y: 82), side: serve.server, tossID: serve.tossID)
      }
      game.step(PointReplay.tick,random:{0.8})
      performance.update(game:game,dt:PointReplay.tick)
      if strike == nil { strike = performance.replay.strikes.last(where:{$0.hitter == 0}) }
      if wide, !recovered, game.flight?.hitter == 0, (game.flight?.elapsed ?? 0) >= 0.085 {
        game.recoverFromRing(0)
        recovered = true
      }
      if let strike, performance.replay.duration >= strike.time+tail+0.03 { break }
    }
    guard let strike else { return nil }
    recording = performance.replay
    impact = strike.time
    start = wide ? 0 : max(0,impact-(stroke == .chase ? 1.84 : stroke == .serve ? 0.90 : 0.66))
    end = min(recording.duration,impact+tail)
  }
}
