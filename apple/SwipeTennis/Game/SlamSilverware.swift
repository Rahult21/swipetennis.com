import SwiftUI
import RealityKit
import Combine

/// The cabinet keeps a still of each rendered award, so scrolling a long
/// history never needs a continuously running 3D renderer for every row.
struct CabinetSilverware: View {
  let trophy: SlamTrophy
  @State private var still: UIImage?
  @MainActor private static let cache = NSCache<NSString,UIImage>()
  private var key: NSString { trophy.title as NSString }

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

/// Rings describe an original turned-metal replica from its foot to its lip.
/// The cabinet and the ceremony use the same mesh and division.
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
    private let dish: Bool

    init(_ trophy: SlamTrophy, ceremony: Bool) {
      dish = trophy.event == .wimbledon && trophy.player.isWoman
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
        cup.position = [-0.62,dish ? 1.08 : 0.54,-0.10]
        let plinth = ModelEntity(mesh:.generateBox(size:[0.84,0.54,0.65],cornerRadius:0.035),
          materials:[SimpleMaterial(color:UIColor(trophy.event.colors[0]),roughness:0.42,isMetallic:false)])
        plinth.position = [-0.62,0.27,-0.10]
        anchor.addChild(plinth)
        decorate(plinth, year:Calendar(identifier:.gregorian).component(.year,from:trophy.wonAt))
      } else { cup.position.y = dish ? 0 : -0.51 }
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
      let metal = ReplayMeshLines()
      let women = trophy.player.isWoman
      let gold = trophy.event == .wimbledon
      func turn(_ profile: [(Float,Float)]) {
        metal.contour(.zero,rings:profile.map { ($0.0,$0.1,$0.1,0) },sectors:64)
      }
      func rim(_ height: Float, _ radius: Float, _ gauge: Float) {
        var previous = CourtPoint3D(radius,height,0)
        for i in 1...64 {
          let a = Float(i)*Float.pi/32
          let next = CourtPoint3D(radius*cos(a),height,radius*sin(a))
          metal.line(previous,next,radius:gauge)
          previous = next
        }
      }
      if dish {
        turn([(0,0.001),(0,0.46),(0.05,0.52),(0.08,0.51),(0.06,0.41),
              (0.035,0.37),(0.025,0.22),(0.05,0.16),(0.06,0.001)])
        for radius: Float in [0.18,0.22,0.39,0.48,0.51] { rim(0.062,radius,0.011) }
        for i in 0..<24 {
          let a = Float(i)*Float.pi/12
          metal.oval([0.31*cos(a),0.04,0.31*sin(a)],radii:[0.031,0.018,0.031])
        }
      } else {
        let width, lip, bowl, handle: Float
        switch trophy.event {
        case .australian: (width,lip,bowl,handle) = women ? (0.27,0.81,0.32,0.16) : (0.397,0.85,0.305,0.18)
        case .french: (width,lip,bowl,handle) = women ? (0.33,0.91,0.36,0.15) : (0.43,0.80,0.44,0.17)
        case .wimbledon: (width,lip,bowl,handle) = (0.26,0.79,0.29,0.15)
        case .us: (width,lip,bowl,handle) = (0.32,0.90,0.26,0.20)
        }
        let lidded = gold || trophy.event == .australian && women
        let broad = trophy.event == .french && !women
        let waist: Float = broad ? 0.17 : 0.085
        let vase = trophy.event == .australian && !women
        let foot: [(Float,Float)] = [(0,0.23),(0.036,0.23),(0.055,0.20),(0.085,0.20),
          (0.12,0.14),(0.17,waist),(bowl-0.045,waist),(bowl,0.125)]
        let body: [(Float,Float)]
        if vase {
          // The Melbourne men's cup has a low, rounded belly and rolled lip.
          body = [(0.335,0.20),(0.38,0.27),(0.46,0.337),(0.55,0.375),
                  (0.65,0.384),(0.73,0.359),(0.80,0.364),(lip,width)]
        } else if broad {
          body = [(0.46,0.21),(0.49,0.29),(0.54,0.35),(0.62,0.40),(0.73,0.42),(lip,width)]
        } else if trophy.event == .french {
          body = [(0.40,0.185),(0.465,0.226),(0.645,0.247),(0.78,0.27),(0.86,0.30),(lip,width)]
        } else if gold {
          body = [(0.34,0.18),(0.43,0.218),(0.63,0.23),(0.74,0.25),(lip,width)]
        } else {
          body = [(bowl+0.06,width*0.78),(bowl+0.15,width*0.94),(lip-0.08,width*0.95),
                  (lip-0.026,width),(lip,width)]
        }
        turn(foot + body + [(lip,width-0.018),(lip-0.09,width*0.86),(bowl+0.08,0.002)])
        rim(lip,width,0.013)
        rim(lip-0.026,width*(vase ? 0.97 : 0.99),0.007)
        if vase || gold {
          // Raised acanthus leaves at the base of the bowl.
          for i in 0..<30 {
            let angle = Float(i)*Float.pi/15
            let radius: Float = vase ? 0.296 : 0.204
            let height: Float = vase ? 0.422 : 0.40
            metal.oval([radius*cos(angle),height,radius*sin(angle)],radii:[0.022,0.06,0.022])
          }
        }
        rim(0.086,0.20,0.009)
        for side: Float in [-1,1] {
          let start: Float = trophy.event == .french && women ? 0.86 : 0.94
          var previous = CourtPoint3D(side*width*start,lip-0.065,0)
          for i in 1...32 {
            let t = Float(i)/32
            let x = width*(start-(start-0.66)*t) + handle*sin(.pi*t)
            let y = lip-0.065 + (broad ? 0.18 : 0.115)*sin(2*Float.pi*t) - (lip-bowl-0.12)*t
            let next = CourtPoint3D(side*x,y,0)
            metal.line(previous,next,radius:vase ? 0.031 : (broad ? 0.025 : 0.017))
            if vase {
              let twist = CourtPoint3D(0,0,0.029*cos(t*8*Float.pi))
              metal.line(previous+twist,next+twist,radius:0.012)
            }
            previous = next
          }
        }
        if broad {
          let stone = ModelEntity(mesh:.generateBox(size:[0.52,0.115,0.45],cornerRadius:0.014),
            materials:[SimpleMaterial(color:.darkGray,roughness:0.38,isMetallic:false)])
          stone.position.y = 0.055
          cup.addChild(stone)
        }
        if lidded {
          turn([(lip,width),(lip+0.035,width*0.86),(lip+0.081,0.12),(lip+0.098,0.042)])
          metal.oval([0,lip+0.15,0],radii:[0.047,0.073,0.047])
          if gold {
            for i in -2...2 { metal.line([0,lip+0.19,0],[Float(i)*0.02,lip+0.25,0],radius:0.009) }
          }
        }
      }
      if let mesh = try? MeshResource.generate(from:[metal.descriptor()]) {
        let tint = gold ? UIColor(red:1,green:0.76,blue:0.30,alpha:1) : UIColor(red:0.82,green:0.9,blue:1,alpha:1)
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint:tint)
        material.metallic = 0.74
        material.roughness = 0.23
        material.faceCulling = .none
        cup.addChild(ModelEntity(mesh:mesh,materials:[material]))
      }
    }

    private func pose(moving: Bool) {
      let yaw: Float = moving ? 0.46*sin(Float(elapsed)*1.3) : 0.15
      cup.orientation = simd_quatf(angle:yaw,axis:[0,1,0]) * simd_quatf(angle:dish ? -1.43 : 0,axis:[1,0,0])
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
