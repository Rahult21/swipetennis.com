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
      stadium = CourtReplayView(surface:scene.engine.settings.surface,venue:scene.engine.settings.matchVenue,localSide:scene.spectating ? -1 : scene.perspectiveSide,models:scene.engine.playerModels,matchAppearance:scene.engine.avatarAppearance)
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
    view.stadium.updateRoster(scene.engine,localSide:scene.spectating ? -1 : scene.perspectiveSide)
    view.controls.isPaused = paused
    // The live RealityKit drawable stays mounted while replay controls drive its camera.
    view.controls.alpha = reviewing ? 0 : 1
    view.controls.isUserInteractionEnabled = !reviewing && !scene.spectating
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
  let windTime: TimeInterval?
  var frontWarmup = false
  var garmentDetail = false
  var previewKit: AthleteKit?
  let ready: (UIImage) -> Void

  final class Coordinator {
    var base: RallyFrame?
    var model = AthleteModel.defaultSelection
    var windTime: TimeInterval?
    var capturedAngle: Float?
    var rendered = false
    var takingSnapshot = false
  }
  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> CourtReplayView {
    let selected = previewKit?.model ?? AthleteKit.current(side:0,localSide:0).model
    let models = AthleteModel.roster(localSide:0, selected:selected)
    let view = CourtReplayView(surface: .grass, studio: true, models: models, previewKit: previewKit)
    context.coordinator.model = selected
    var game = PracticeEngine(settings: .init())
    game.playerModels = models
    game.players[0].pos = Vec(x:4.115,y:24.6)
    game.players[0].destination = game.players[0].pos
    var performance = CourtPerformance(game:game)
    performance.update(game:game,dt:0,reduceMotion:true)
    if let frame = performance.frame {
      var pose = frame.near
      pose.jawOpen = 0
      pose.lipRound = 0
      pose.focus = 0
      pose.contactWeight = 0
      context.coordinator.base = RallyFrame(near:pose,far:frame.far,ball:frame.ball)
      updatePose(view, in: context.coordinator)
    }
    view.portraitCamera(azimuth: azimuth, closeUp: closeUp, garmentDetail: garmentDetail)
    let holder = context.coordinator
    holder.capturedAngle = azimuth
    view.whenFrameIsReady { [weak holder] image in
      holder?.rendered = true
      ready(image)
    }
    return view
  }

  func updateUIView(_ view: CourtReplayView, context: Context) {
    let holder = context.coordinator
    let moved = windTime != holder.windTime
    if moved { updatePose(view, in: holder) }
    // Posing the studio resets the replay camera. Frame the close-up
    // after updating the rig so each captured wind phase uses the same view.
    view.portraitCamera(azimuth: azimuth, closeUp: closeUp, garmentDetail: garmentDetail)
    guard moved || holder.capturedAngle != azimuth, holder.rendered, !holder.takingSnapshot else { return }
    holder.capturedAngle = azimuth
    holder.takingSnapshot = true
    // The locker uses the studio's drawable image, including on
    // platforms that cannot composite the live Metal surface into a Form.
    view.snapshot(saveToHDR: false) { [weak holder] image in
      Task { @MainActor in
        guard let holder else { return }
        holder.takingSnapshot = false
        if let image, let frame = image.cgImage, CourtReplayView.hasCourtPixels(frame) { ready(image) }
      }
    }
  }

  private func updatePose(_ view: CourtReplayView, in holder: Coordinator) {
    guard let base = holder.base else { return }
    var pose = base.near
    if frontWarmup, let windTime {
      pose.lockerWarmup(model:holder.model,at:windTime)
    } else {
      pose.poseForLocker(model:holder.model, closeUp:closeUp, time:windTime, garmentDetail:garmentDetail)
    }
    if holder.model == .raul && !frontWarmup {
      // The full-body camera is below his eye line. Let the eyes lead
      // the head toward the spinning racket, then settle on the viewer.
      let cycle = Float((windTime ?? 0).truncatingRemainder(dividingBy:8.8))
      func look(_ start: Float, _ end: Float) -> Float {
        let t = min(1,max(0,(cycle-start)/(end-start)))
        return t*t*(3-2*t)
      }
      let glance = look(4.31,4.61)-look(5.31,5.66)
      let follow = look(4.51,4.93)-look(5.51,5.99)
      pose.gaze.y -= (closeUp ? 0 : 0.185) + 0.08*follow
      pose.eyeTarget = pose.gaze + [0.08*follow-0.16*glance,0]
    }
    if let windTime {
      pose.applyBreeze(at: windTime, position: Vec(x:4.115,y:24.6), side: 0, venue: .lawn, reduceMotion: false)
    }
    holder.windTime = windTime
    view.draw(RallyFrame(near:pose,far:base.far,ball:base.ball),angle:.neutral,
              reduceMotion:windTime == nil,powerBeat:nil)
  }

  static func dismantleUIView(_ view: CourtReplayView, coordinator: Coordinator) {
    view.finishReview()
    view.scene.anchors.removeAll()
  }
}
