import SwiftUI
import RealityKit
import Combine

/// The cabinet keeps a still of each rendered award, so scrolling a long
/// history never needs a continuously running 3D renderer for every row.
struct CabinetSilverware: View {
  let trophy: SlamTrophy
  @State private var still: UIImage?
  @MainActor private static let cache = NSCache<NSString,UIImage>()
  private var key: NSString { trophy.event.rawValue as NSString }

  var body: some View {
    if let frame = still ?? Self.cache.object(forKey:key) {
      Image(uiImage:frame).resizable().scaledToFit()
    } else {
      ZStack {
        Image(systemName:"trophy.fill").font(.title).foregroundStyle(.yellow)
        SlamSilverware(trophy:trophy) { frame in
          Self.cache.setObject(frame,forKey:key)
          still = frame
        }
      }
    }
  }
}

/// Each city has one design shared by both draws, the ceremony and the cabinet.
struct SlamSilverware: UIViewRepresentable {
  let trophy: SlamTrophy
  var ceremony = false
  var ready: ((UIImage) -> Void)? = nil
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var phase

  func makeUIView(context: Context) -> Stage {
    let view = Stage(trophy,ceremony:ceremony)
    if let ready { view.captureFirstFrame(ready) }
    return view
  }
  func updateUIView(_ stage: Stage, context: Context) { stage.animate(ceremony && !reduceMotion && phase == .active) }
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

    init(_ trophy: SlamTrophy, ceremony: Bool) {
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
      build(trophy)
      if ceremony {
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

    private func build(_ trophy: SlamTrophy) {
      let gold = ReplayMeshLines()
      let enamel = ReplayMeshLines()
      func turn(_ mesh: ReplayMeshLines, _ profile: [(Float,Float)], sides: Int = 48) {
        mesh.contour(.zero,rings:profile.map { ($0.0,$0.1,$0.1,0) },sectors:sides)
      }
      // Dark enamel foot with narrow brass steps. Keep all four designs within the same frame.
      turn(enamel,[(0,0.001),(0,0.26),(0.10,0.25),(0.10,0.001)])
      turn(gold,[(0.01,0.26),(0.03,0.27),(0.04,0.26),(0.04,0.24)])
      turn(gold,[(0.09,0.26),(0.12,0.26),(0.14,0.18),(0.18,0.14),(0.18,0.001)])
      let tint: UIColor
      switch trophy.event {
      case .australian:
        // Two rising arcs cradle the morning sun above Harbor Glass.
        tint = UIColor(red:0.05,green:0.69,blue:0.73,alpha:1)
        for side: Float in [-1,1] {
          var last = CourtPoint3D(side*0.07,0.15,0)
          for i in 1...32 {
            let t = Float(i)/32
            let x = 0.07 + 0.22*sin(t*2.8) + 0.06*t
            let next = CourtPoint3D(side*x,0.15+t*0.83,0)
            gold.line(last,next,radius:0.055-0.04*t)
            last = next
          }
        }
        turn(gold,[(0.14,0.075),(0.44,0.037),(0.51,0.11)])
        enamel.oval([0,0.64,0],radii:[0.19,0.19,0.19],sectors:32,rings:16)
      case .french:
        // A glazed clay bowl, with stepped terraces and a bronze rim.
        tint = UIColor(red:0.78,green:0.25,blue:0.11,alpha:1)
        turn(gold,[(0.16,0.14),(0.22,0.17),(0.30,0.10),(0.36,0.21)])
        turn(enamel,[(0.32,0.12),(0.39,0.24),(0.49,0.31),(0.70,0.36),(0.88,0.39),
                     (0.88,0.36),(0.69,0.32),(0.51,0.27),(0.43,0.17),(0.43,0.001)])
        for (h,r): (Float,Float) in [(0.49,0.315),(0.55,0.331),(0.87,0.395)] {
          turn(gold,[(h-0.015,r-0.01),(h,r+0.01),(h+0.018,r+0.01),(h+0.018,r-0.04)])
        }
      case .wimbledon:
        // Three interwoven leaves, twisting around a single stem.
        tint = UIColor(red:0.05,green:0.48,blue:0.40,alpha:1)
        turn(gold,[(0.16,0.12),(0.28,0.04),(1.04,0.012)])
        for leaf in 0..<3 {
          let phase = Float(leaf)*2*Float.pi/3
          var previous = CourtPoint3D(0,0.17,0)
          for i in 1...36 {
            let t = Float(i)/36
            let a = phase + 2.5*t
            let radius = 0.27*sin(Float.pi*t)
            let next = CourtPoint3D(radius*cos(a),0.17+0.87*t,radius*sin(a))
            enamel.line(previous,next,radius:0.018+0.062*sin(Float.pi*t))
            let offset = CourtPoint3D(0.065*cos(a),0,0.065*sin(a))*sin(Float.pi*t)
            gold.line(previous+offset,next+offset,radius:0.013)
            previous = next
          }
        }
      case .us:
        // An octagonal midnight beacon with an illuminated crown.
        tint = UIColor(red:0.15,green:0.26,blue:0.78,alpha:1)
        turn(enamel,[(0.15,0.13),(0.29,0.19),(0.77,0.265),(0.96,0.15),(0.96,0.001)],sides:8)
        for i in 0..<8 {
          let a = Float(i)*Float.pi/4
          let edge = CourtPoint3D(0.27*cos(a),0.77,0.27*sin(a))
          gold.line([0.19*cos(a),0.29,0.19*sin(a)],edge,radius:0.012)
          gold.line(edge,[0,1.07,0],radius:0.016)
        }
        turn(gold,[(0.93,0.18),(0.98,0.14),(1.07,0.001)],sides:8)
      }
      func finish(_ part: ReplayMeshLines, color: UIColor, metallic: Float) {
        guard let mesh = try? MeshResource.generate(from:[part.descriptor()]) else { return }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint:color)
        material.metallic = .init(floatLiteral:metallic)
        material.roughness = 0.23
        material.faceCulling = .none
        cup.addChild(ModelEntity(mesh:mesh,materials:[material]))
      }
      finish(gold,color:UIColor(red:1,green:0.76,blue:0.34,alpha:1),metallic:0.72)
      finish(enamel,color:tint,metallic:0.24)
    }

    private func pose(moving: Bool) {
      let yaw: Float = moving ? 0.46*sin(Float(elapsed)*1.3) : 0.15
      cup.orientation = simd_quatf(angle:yaw,axis:[0,1,0])
      var pose = AthletePose.winnerReaction(at:moving ? min(0.94,elapsed) : 0.94,celebration:.matchWin,expressive:true)
      if champion?.model.leftHanded == true { pose = pose.reflectedForLeftHand(across:0) }
      champion?.draw(pose)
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
