import RealityKit
import SpriteKit
import SwiftUI

/// One simulation drives the live athlete rigs, the recorded point and the touch overlay.
struct LiveCourt: UIViewRepresentable {
  let scene: TennisScene
  var paused = false
  var reviewing = false

  final class Container: UIView {
    let stadium: CourtReplayView
    let controls = SKView()
    init(scene: TennisScene) {
      stadium = CourtReplayView(surface:scene.engine.settings.surface,venue:scene.engine.settings.matchVenue,localSide:scene.perspectiveSide,models:scene.engine.playerModels)
      super.init(frame:.zero)
      addSubview(stadium); addSubview(controls)
      controls.allowsTransparency = true
      controls.isOpaque = false
      controls.backgroundColor = .clear
      controls.preferredFramesPerSecond = 60
      scene.stadium = stadium
      controls.presentScene(scene)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
      super.layoutSubviews()
      if stadium.superview === self && !stadium.isReviewing { stadium.frame = bounds }
      controls.frame = bounds
    }
  }
  func makeUIView(context: Context) -> Container { Container(scene:scene) }
  func updateUIView(_ view: Container, context: Context) {
    view.stadium.updateRoster(scene.engine,localSide:scene.perspectiveSide)
    view.controls.isPaused = paused
    // The live RealityKit drawable stays mounted while replay controls drive its camera.
    view.controls.alpha = reviewing ? 0 : 1
    view.controls.isUserInteractionEnabled = !reviewing
  }
  static func dismantleUIView(_ view: Container, coordinator: ()) {
    (view.controls.scene as? TennisScene)?.stadium = nil
    view.controls.presentScene(nil)
    view.stadium.scene.anchors.removeAll()
  }
}

struct KitPreview: UIViewRepresentable {
  let azimuth: Float
  let closeUp: Bool
  let ready: (UIImage) -> Void
  func makeUIView(context: Context) -> CourtReplayView {
    let view = CourtReplayView(surface:.grass, studio:true)
    var game = PracticeEngine(settings:.init())
    game.players[0].pos = Vec(x:4.115,y:24.6); game.players[0].destination = game.players[0].pos
    var performance = CourtPerformance(game:game)
    performance.update(game:game,dt:0,reduceMotion:true)
    if let frame = performance.frame {
      var pose = frame.near
      pose.jawOpen = 0
      pose.lipRound = 0
      pose.focus = 0
      pose.smile = SIMD2(repeating:0.30)
      pose.gaze = closeUp ? [0.12,0.035] : .zero
      let portrait = RallyFrame(near:pose,far:frame.far,ball:frame.ball)
      view.draw(portrait,angle:.neutral,reduceMotion:true,powerBeat:nil)
    }
    view.portraitCamera(azimuth: azimuth, closeUp: closeUp)
    view.whenFrameIsReady(ready)
    return view
  }
  func updateUIView(_ view: CourtReplayView, context: Context) { view.portraitCamera(azimuth: azimuth, closeUp: closeUp) }
  static func dismantleUIView(_ view: CourtReplayView, coordinator: ()) {
    view.finishReview()
    view.scene.anchors.removeAll()
  }
}
