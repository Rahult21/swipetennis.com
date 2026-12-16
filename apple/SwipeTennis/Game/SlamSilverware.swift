import SwiftUI
import RealityKit
import Combine

/// One small sheet baked from the same meshes keeps long trophy lists off the GPU.
struct CabinetSilverware: View {
  let design: AwardDesign
  init(trophy: SlamTrophy) { design = .journey(trophy.event) }
  init(design: AwardDesign) { self.design = design }
  private static let images: [AwardDesign:UIImage] = {
    guard let atlas = UIImage(named:"AwardAtlas")?.cgImage else { return [:] }
    let cell = atlas.width/4
    var result: [AwardDesign:UIImage] = [:]
    for (i,award) in AwardDesign.allCases.enumerated() {
      let rect = CGRect(x:i%4*cell,y:i/4*cell,width:cell,height:cell)
      if let crop = atlas.cropping(to:rect) { result[award] = UIImage(cgImage:crop) }
    }
    return result
  }()
  var body: some View {
    if let image = Self.images[design] {
      Image(uiImage:image).resizable().scaledToFit().accessibilityLabel(design.rawValue)
    } else {
      Image(systemName:"trophy.fill").foregroundStyle(.yellow)
    }
  }
}

struct SlamSilverware: UIViewRepresentable {
  let design: AwardDesign
  let champion: SlamTrophy?
  var ready: ((UIImage) -> Void)?
  init(trophy: SlamTrophy, ceremony: Bool, ready: ((UIImage) -> Void)? = nil) {
    design = .journey(trophy.event)
    champion = ceremony ? trophy : nil
    self.ready = ready
  }
  init(design: AwardDesign) {
    self.design = design
    champion = nil
  }
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase

  func makeUIView(context: Context) -> Stage {
    let view = Stage(design,champion:champion)
    if let ready { view.captureFirstFrame(ready) }
    return view
  }
  func updateUIView(_ stage: Stage, context: Context) { stage.animate(!reduceMotion && phase == .active) }
  static func dismantleUIView(_ stage: Stage, coordinator: ()) {
    stage.stopCapture()
    stage.animate(false)
    stage.scene.anchors.removeAll()
  }

  @MainActor final class Stage: ARView {
    private let camera = PerspectiveCamera()
    private let cup = Entity()
    private var champion: ReplayAthlete?
    private var subscription: Cancellable?
    private var capture: Cancellable?
    private var checkingFrame = false
    private var elapsed = 0.0
    private var lastDraw = 0.0

    init(_ design: AwardDesign, champion trophy: SlamTrophy?) {
      super.init(frame:.zero,cameraMode:.nonAR,automaticallyConfigureSession:false)
      backgroundColor = .clear
      environment.background = .color(.clear)
      isOpaque = false
      isUserInteractionEnabled = false
      renderOptions.formUnion([.disableGroundingShadows,.disableMotionBlur,.disableDepthOfField])
      let anchor = AnchorEntity(world:.zero)
      scene.addAnchor(anchor)
      lightPortrait(anchor)
      anchor.addChild(camera)
      camera.camera.fieldOfViewInDegrees = 32
      if #available(iOS 18, *) { camera.camera.fieldOfViewOrientation = .vertical }
      anchor.addChild(cup)
      build(design)
      if let trophy {
        let player = ReplayAthlete(side:0,sphere:.generateSphere(radius:1),shadow:CourtReplayView.shadowStamp(),
                                   kitOverride:AthleteKit.current(side:0,localSide:0,modelOverride:trophy.player))
        champion = player
        player.root.position.x = 0.57
        player.setRacketVisible(false)
        anchor.addChild(player.root)
        cup.position = [-0.62,0.54,-0.10]
        let plinth = ModelEntity(mesh:.generateBox(size:[0.84,0.54,0.65],cornerRadius:0.035),
          materials:[SimpleMaterial(color:UIColor(trophy.event.colors[0]),roughness:0.42,isMetallic:false)])
        plinth.position = [-0.62,0.27,-0.10]
        anchor.addChild(plinth)
        decorate(plinth, year:Calendar(identifier:.gregorian).component(.year,from:trophy.wonAt))
      } else { cup.position.y = -0.51 }
      pose(moving:false)
    }

    @available(*,unavailable) required init(frame:CGRect) { fatalError() }
    @available(*,unavailable) required init?(coder:NSCoder) { fatalError() }

    override func layoutSubviews() {
      super.layoutSubviews()
      guard !bounds.isEmpty else { return }
      let aspect = Float(bounds.width/bounds.height)
      let target: CourtPoint3D = [0,champion == nil ? 0 : 1,0]
      let distance: Float = champion == nil ? max(2.1,2.35/aspect) : max(4.15,4.72/aspect)
      camera.look(at:target,from:target+[0,0.24,-distance],relativeTo:nil)
    }

    func stopCapture() {
      capture?.cancel()
      capture = nil
    }

    func captureFirstFrame(_ ready: @escaping (UIImage) -> Void) {
      var attempts = 0
      capture = scene.subscribe(to:SceneEvents.Update.self) { [weak self] _ in
        guard let self, window != nil, !bounds.isEmpty, !checkingFrame else { return }
        attempts += 1
        guard attempts > 2 else { return }
        if attempts > 18 { stopCapture(); return }
        checkingFrame = true
        snapshot(saveToHDR:false) { [weak self] image in
          Task { @MainActor in
            guard let self, self.capture != nil else { return }
            if let image, let cg = image.cgImage, CourtReplayView.hasCourtPixels(cg) {
              self.stopCapture()
              ready(image)
            } else {
              try? await Task.sleep(for:.milliseconds(100))
            }
            self.checkingFrame = false
          }
        }
      }
    }

    private func decorate(_ plinth: Entity, year: Int) {
      let brass = SimpleMaterial(color:UIColor(red:1,green:0.79,blue:0.38,alpha:1),
                                 roughness:0.32,isMetallic:true)
      for y: Float in [-0.22,0.22] {
        let trim = ModelEntity(mesh:.generateBox(size:[0.847,0.016,0.657],cornerRadius:0.007),
                               materials:[brass])
        trim.position.y = y
        plinth.addChild(trim)
      }
      let plate = ModelEntity(mesh:.generateBox(size:[0.57,0.245,0.018],cornerRadius:0.009),
                              materials:[brass])
      plate.position.z = -0.329
      plinth.addChild(plate)
      // The portrait camera faces +Z. Centre the actual glyph bounds on the front of the plate.
      let date = MeshResource.generateText(String(year),extrusionDepth:0.005,
        font:.monospacedDigitSystemFont(ofSize:0.165,weight:.bold))
      let label = ModelEntity(mesh:date,materials:[UnlitMaterial(color:UIColor(white:0.09,alpha:1))])
      label.orientation = simd_quatf(angle:.pi,axis:[0,1,0])
      label.position = [date.bounds.center.x,-date.bounds.center.y,-0.010]
      plate.addChild(label)
    }

    private func build(_ design: AwardDesign) {
      for part in design.sculpture() {
        var descriptor = MeshDescriptor()
        descriptor.positions = MeshBuffers.Positions(part.vertices)
        descriptor.normals = MeshBuffers.Normals(part.normals)
        descriptor.primitives = .triangles(part.indices)
        guard let mesh = try? MeshResource.generate(from:[descriptor]) else { continue }
        let rgb = part.tint
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint:UIColor(red:CGFloat(rgb.x),green:CGFloat(rgb.y),blue:CGFloat(rgb.z),alpha:1))
        material.metallic = .init(floatLiteral:part.metallic)
        material.roughness = 0.23
        material.faceCulling = .none
        cup.addChild(ModelEntity(mesh:mesh,materials:[material]))
      }
    }

    private func pose(moving: Bool) {
      let yaw: Float = moving ? 0.46*sin(Float(elapsed)*1.3) : 0.15
      cup.orientation = simd_quatf(angle:yaw,axis:[0,1,0])
      guard let champion else { return }
      var pose = AthletePose.winnerReaction(at:moving ? min(0.94,elapsed) : 0.94,celebration:.matchWin,expressive:true)
      if champion.model.leftHanded == true { pose = pose.reflectedForLeftHand(across:0) }
      champion.draw(pose)
    }

    func animate(_ moving: Bool) {
      if !moving { subscription?.cancel(); subscription = nil; pose(moving:false); return }
      guard subscription == nil else { return }
      subscription = scene.subscribe(to:SceneEvents.Update.self) { [weak self] frame in
        guard let self else { return }
        elapsed += min(frame.deltaTime,0.1)
        if elapsed-lastDraw >= 1.0/24 { pose(moving:true); lastDraw = elapsed }
      }
    }
  }
}
