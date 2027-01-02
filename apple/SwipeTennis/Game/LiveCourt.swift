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
      stadium = CourtReplayView(surface:scene.engine.settings.surface,venue:scene.engine.settings.matchVenue,localSide:scene.spectating ? -1 : scene.perspectiveSide,models:scene.engine.playerModels,matchAppearance:scene.engine.avatarAppearance,tourStop:scene.engine.settings.tourStop,official:scene.engine.matchOfficial)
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
  let previewKit: AthleteKit
  let ready: (UIImage) -> Void

  final class Coordinator {
    let base: AthletePose
    var dismantled = false
    init(model: AthleteModel) { base = .lockerBase(for:model) }
    var windTime: TimeInterval?
    var capturedAngle: Float?
    var rendered = false
    var takingSnapshot = false
  }
  func makeCoordinator() -> Coordinator { Coordinator(model:previewKit.model) }

  func makeUIView(context: Context) -> CourtReplayView {
    let view = CourtReplayView(surface:.grass, studio:true, previewKit:previewKit)
    updatePose(view, in:context.coordinator)
    view.portraitCamera(azimuth: azimuth, closeUp: closeUp, garmentDetail: garmentDetail)
    let holder = context.coordinator
    holder.capturedAngle = azimuth
    view.whenFrameIsReady { [weak holder] image in
      guard let holder, !holder.dismantled else { return }
      holder.rendered = true
      ready(image)
    }
    return view
  }

  func updateUIView(_ view: CourtReplayView, context: Context) {
    let holder = context.coordinator
    let moved = windTime != holder.windTime
    if moved { updatePose(view, in: holder) }
    // Frame the close-up after the rig has updated its eye position.
    view.portraitCamera(azimuth: azimuth, closeUp: closeUp, garmentDetail: garmentDetail)
    // The live surface owns rotation. Avoid replaying a delayed frame
    // over it while the user is dragging, even when motion is reduced.
    guard !previewKit.liveRaulPreview else { return }
    guard moved || holder.capturedAngle != azimuth, holder.rendered, !holder.takingSnapshot,
          view.window != nil, view.bounds.width > 0, view.bounds.height > 0 else { return }
    holder.capturedAngle = azimuth
    holder.takingSnapshot = true
    // The locker uses the studio's drawable image, including on
    // platforms that cannot composite the live Metal surface into a Form.
    view.snapshot(saveToHDR: false) { [weak holder] image in
      Task { @MainActor in
        guard let holder, !holder.dismantled else { return }
        holder.takingSnapshot = false
        if let image, let frame = image.cgImage, CourtReplayView.hasCourtPixels(frame) { ready(image) }
      }
    }
  }

  private func updatePose(_ view: CourtReplayView, in holder: Coordinator) {
    holder.windTime = windTime
    Self.draw(view,kit:previewKit,base:holder.base,time:windTime,frontWarmup:frontWarmup,
              closeUp:closeUp,garmentDetail:garmentDetail)
  }

  // Debug comparisons use the exact production pose for each locker view.
  @MainActor static func draw(_ view: CourtReplayView, kit previewKit: AthleteKit,
                              base: AthletePose, time windTime: TimeInterval?,
                              frontWarmup: Bool = false, closeUp: Bool = false, garmentDetail: Bool = false) {
    if previewKit.isStockRaul {
      view.drawPortrait(RaulLocker.pose(at:windTime),planted:true)
      return
    }
    var pose = base
    if frontWarmup, let windTime {
      pose.lockerWarmup(model:previewKit.model,at:windTime)
    } else {
      pose.poseForLocker(model:previewKit.model, closeUp:closeUp, time:windTime, garmentDetail:garmentDetail)
    }
    if previewKit.model == .raul && !frontWarmup {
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
    // Exclude the return-ready forward lean and reach solver from inspection.
    view.drawPortrait(pose,planted:previewKit.usesFittedPortrait && !frontWarmup)
  }

  static func dismantleUIView(_ view: CourtReplayView, coordinator: Coordinator) {
    coordinator.dismantled = true
    view.finishReview()
    view.scene.anchors.removeAll()
  }
}
