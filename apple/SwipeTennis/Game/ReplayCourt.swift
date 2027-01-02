import Combine
import RealityKit
import SwiftUI

enum ReplayAngle: String, CaseIterable {
  case stroke = "Stroke", you = "You", opponent = "Opponent", neutral = "Neutral"
}

@MainActor struct ReplayCourt: UIViewRepresentable {
  let replay: PointReplay
  let surface: CourtSurface
  var official: MatchOfficial? = nil
  var venue: TennisVenue? = nil
  var tourStop: ProTourStop? = nil
  var localSide = 0
  let angle: ReplayAngle
  let seconds: Double
  let playing: Bool
  let playbackID: Int
  let playbackStart: Double
  let reduceMotion: Bool
  var automatic = false
  var reactionTime: Double?
  var celebration: WinnerCelebration?
  var winner = 0
  var highlightTime: Double? = nil
  var liveStadium: CourtReplayView?

  final class Stage: UIView {
    let stadium: CourtReplayView
    var winnerWalk: WinnerWalk?
    let ownsSurface: Bool
    let stroke: ReplayStrokeCamera?
    private var cameraAspect: Float = 0
    private(set) var strokeCamera: PlayerCamera?
    var redraw: ((Stage) -> Void)?

    private(set) var flight: ReplayFlightCameras?

    func fitCamera(_ replay: PointReplay) {
      let aspect = Float(stadium.bounds.width/max(1,stadium.bounds.height))
      guard aspect > 0, aspect != cameraAspect else { return }
      strokeCamera = stroke?.frame(aspect:aspect)
      flight = ReplayFlightCameras(replay,aspect:aspect)
      cameraAspect = aspect
    }

    init(stadium: CourtReplayView, ownsSurface: Bool, replay: PointReplay) {
      stroke = ReplayStrokeCamera(replay)
      self.stadium = stadium
      self.ownsSurface = ownsSurface
      super.init(frame: .zero)
      isOpaque = false
      backgroundColor = .clear
      stadium.reviewStage = self
      stadium.playbackID = -1
      stadium.lastTime = -1
      if ownsSurface { addSubview(stadium) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
      super.layoutSubviews()
      guard stadium.reviewStage === self, !bounds.isEmpty else { return }
      if ownsSurface { stadium.frame = bounds }
      else if let parent = stadium.superview, window != nil, parent.window === window {
        stadium.frame = convert(bounds,to:parent)
      }
      if cameraAspect != Float(stadium.bounds.width/max(1,stadium.bounds.height)) { redraw?(self) }
    }
  }

  func makeUIView(context: Context) -> Stage {
    let stage = Stage(stadium: liveStadium ?? CourtReplayView(surface: surface, venue: venue, localSide: localSide,models:replay.playerModels,matchAppearance:replay.avatarAppearance,tourStop:tourStop,official:official), ownsSurface:liveStadium == nil, replay:replay)
    if let official { stage.stadium.selectOfficial(official) }
    if let celebration {
      stage.winnerWalk = WinnerWalk(shot:replay,winner:winner,celebration:celebration)
    }
    return stage
  }

  static func dismantleUIView(_ stage: Stage, coordinator: ()) {
    if stage.stadium.reviewStage === stage { stage.stadium.finishReview() }
  }

  func updateUIView(_ stage: Stage, context: Context) {
    stage.redraw = draw
    draw(stage)
  }

  private func draw(_ stage: Stage) {
    let view = stage.stadium
    guard view.reviewStage === stage else { return }
    if let walk = stage.winnerWalk {
      if let time = reactionTime {
        Immersion.shared.updateOvation(at:highlightTime,playing:playing,longRally:highlightTime != nil)
        view.drawWinner(walk,at:time,reduceMotion:reduceMotion,ovation:highlightTime)
        return
      }
      view.finishWinnerWalk()
      stage.winnerWalk = nil
    }
    guard let frame = replay.frame(at: seconds) else { return }
    let beat = replay.strikes.last.flatMap { strike in
      strike.power.map { _ in seconds - strike.time }
    }
    let ceremony = replay.ceremonyStart.flatMap { seconds >= $0 ? seconds-$0 : nil }
    Immersion.shared.updateOvation(at:highlightTime ?? ceremony,playing:playing,longRally:highlightTime != nil)
    let handshake = ceremony != nil
    view.drawOfficial(ceremony.flatMap { replay.handshake?.chairGreeting(at:$0) },
                      time:seconds,reduceMotion:reduceMotion)
    stage.fitCamera(replay)
    let strokeCamera: PlayerCamera?
    let stroke = automatic ? stage.strokeCamera?.wideHighlight : stage.strokeCamera
    if automatic && reduceMotion {
      strokeCamera = nil
    } else if automatic, let flight = stage.flight {
      strokeCamera = flight.camera(at:seconds,stroke:stroke)
    } else {
      strokeCamera = seconds <= (stage.stroke?.cutToCourt ?? -1) ? stroke : nil
    }
    let aspect = Float(view.bounds.width/max(1,view.bounds.height))
    view.draw(frame, angle: angle, reduceMotion: reduceMotion, powerBeat: beat, handshake:handshake,
      strokeCamera: strokeCamera, time: seconds, ceremony:ceremony,
      handshakeCamera: ceremony.flatMap { automatic ? PlayerCamera.netExchange(aspect:aspect)
        : replay.handshake?.camera(at:$0,aspect:aspect,reduceMotion:reduceMotion) }, ovation:highlightTime)
    for (index, dot) in view.powerTrail.enumerated() {
      let lag = Double(index + 1) * PointReplay.tick * 1.5
      dot.isEnabled = !reduceMotion && (beat ?? -1) >= lag && (beat ?? 2) <= 0.48
      if dot.isEnabled, let past = replay.ball(at: seconds - lag) { dot.position = past }
    }
    let after = playbackID == view.playbackID ? view.lastTime : playbackStart.nextDown
    if playing, seconds > after {
      for hit in replay.strikes where hit.time > after && hit.time <= seconds {
        let x = angle == .opponent ? PracticeEngine.width - Double(hit.point.x) : Double(hit.point.x)
        Immersion.shared.hit(x: x, gain: hit.gain, blocked:hit.blocked, in:view)
      }
    }
    view.playbackID = playbackID; view.lastTime = seconds
  }
}

@MainActor final class CourtReplayView: ARView {
  private let court = AnchorEntity(world: .zero)
  private let fittedPortrait: Bool
  private let raulPortrait: Bool
  private var selectedOfficial: MatchOfficial?
  private var portraitModel: AthleteModel?
  func selectOfficial(_ choice: MatchOfficial) {
    guard let courtside, players.count == 2 else { return }
    let model = choice.portrait(excluding:players[0].model,players[1].model)
    guard choice != selectedOfficial || model != portraitModel else { return }
    portraitModel = model
    selectedOfficial = choice
    tossCoin?.removeFromParent()
    tossCoin = nil
    questionStart = nil
    farewellStart = nil
    courtside.installOfficial(choice,model:model,in:court)
  }

  func drawOfficial(_ greeting: MatchHandshake.ChairGreeting?, time: Double, reduceMotion: Bool) {
    courtside?.present(greeting,time:time,reduceMotion:reduceMotion)
  }

  private var courtside: ArenaCourtside?
  private var audience: GrandstandAudience?
  private var audienceView: GrandstandAudience.ViewCone {
    .init(rotation:camera.orientation,verticalFOV:camera.camera.fieldOfViewInDegrees,
          aspect:Float(bounds.width/max(1,bounds.height)))
  }
  private let scenery = Entity()
  private var baselineStands: [Entity] = []
  private var hiddenStand: Int?
  private func hideBaselineStand(_ end: Int?) {
    guard end != hiddenStand else { return }
    hiddenStand = end
    for (index, stand) in baselineStands.enumerated() { stand.isEnabled = index != end }
    audience?.hideBaselineStand(end)
  }
  private static var skies: [String:EnvironmentResource] = [:]
  private static var ballMaterial: SimpleMaterial?
  private static var venueTemplate: (venue: TennisVenue, guides: Bool, scenery: Entity)?
  private let camera = PerspectiveCamera()
  private var tossCoin: Entity?
  private weak var standingOfficial: Entity?
  private weak var seatedOfficial: Entity?
  private weak var coinForearm: Entity?
  private weak var coinPalm: Entity?
  private let matchVenue: TennisVenue
  private let nightCourt: Bool
  private weak var officialMouth: Entity?
  private weak var officialBrows: Entity?
  private weak var officialHead: Entity?
  private weak var officialEyes: Entity?
  private weak var welcomingArm: Entity?
  private var farewellStart: Double?
  private var questionStart: Double?
  private weak var officialSmile: Entity?
  private weak var officialGaze: Entity?
  private weak var coinThumb: Entity?
  private let impression: ModelEntity
  private let ball: ModelEntity
  private var portraitBackdrop: ModelEntity?
  private static var portraitCourtMap: TextureResource?
  private let shadow: ModelEntity
  private var players: [ReplayAthlete]
  var hasFittedPlayers: Bool { players.allSatisfy(\.usesAnatomicalMesh) }
  let powerTrail: [ModelEntity]
  private var firstFrame: Cancellable?
  private var checkingFrame = false
  private var readinessID = UUID()
  fileprivate weak var reviewStage: ReplayCourt.Stage?
  var isReviewing: Bool { reviewStage != nil }
  var playbackID = -1
  var lastTime = -1.0

  init(surface: CourtSurface, venue: TennisVenue? = nil, localSide: Int = 0, studio: Bool = false,
       models: [AthleteModel]? = nil, previewKit: AthleteKit? = nil, matchAppearance: MatchAvatarAppearance? = nil, tourStop: ProTourStop? = nil, reviewTourKit: Bool = false, official: MatchOfficial? = nil) {
    let selectedVenue = venue ?? .standard(surface)
    let usesNightLighting = !studio && selectedVenue == .night
    matchVenue = selectedVenue
    nightCourt = usesNightLighting
    let sphere = MeshResource.generateSphere(radius: 1)
    let markColor: UIColor = surface == .clay ? UIColor(red:0.49,green:0.245,blue:0.14,alpha:1)
      : surface == .grass ? UIColor(red:0.35,green:0.40,blue:0.22,alpha:1) : UIColor(white:0.69,alpha:1)
    impression = ModelEntity(mesh:sphere,materials:[SimpleMaterial(color:markColor,roughness:1,isMetallic:false)])
    impression.isEnabled = false
    ball = ModelEntity(mesh:sphere,materials:[Self.tennisBallFelt()])
    powerTrail = (0..<6).map { index in
      let material = UnlitMaterial(color: UIColor(red: 0.96, green: 0.98, blue: 0.52, alpha: 0.45 - CGFloat(index)*0.055))
      let dot = ModelEntity(mesh: sphere, materials: [material])
      dot.scale = .init(repeating: 0.035 - Float(index)*0.004)
      dot.isEnabled = false
      return dot
    }
    let showcase = studio && previewKit?.isStockRaul == true
    fittedPortrait = studio && previewKit?.usesFittedPortrait == true
    raulPortrait = showcase
    let stamp = raulPortrait ? Self.shadowStamp(opacity:0.34) : Self.shadowStamp()
    let footShadow = raulPortrait ? Self.shadowStamp(opacity:0.64) : (studio ? nil : Self.shadowStamp(opacity:0.66))
    shadow = stamp
    // Kit previews draw one rig directly and never enter rally playback.
    players = (studio ? [0] : [0, 1]).map { side in
      let model = models.flatMap { $0.count == 2 ? $0[side] : nil }
      let kit = (reviewTourKit ? model.map(AthleteKit.tour) : nil) ?? (side == localSide ? previewKit : nil)
        ?? AthleteKit.current(side:side,localSide:localSide,modelOverride:model,matchAppearance:matchAppearance)
      return ReplayAthlete(side:side,sphere:sphere,shadow:stamp.clone(recursive:true),localSide:localSide,
                           kitOverride:kit,footShadow:footShadow,nightCourt:usesNightLighting,
                           portrait:previewKit != nil,projectShadow:studio,
                           raulShowcase:showcase)
    }
    super.init(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
    renderOptions.formUnion([.disableGroundingShadows,.disableMotionBlur,.disableDepthOfField])
    isUserInteractionEnabled = false
    environment.background = .color(UIColor(red: 0.66, green: 0.79, blue: 0.85, alpha: 1))
    if #available(iOS 18.0, *) { camera.camera.fieldOfViewOrientation = .vertical }
    scene.addAnchor(court)
    court.addChild(camera); court.addChild(ball); court.addChild(shadow); court.addChild(impression)
    powerTrail.forEach { court.addChild($0) }
    players.forEach { court.addChild($0.root) }
    if raulPortrait, let previewKit {
      lightLobbyPlayer(court,kit:previewKit)
      ball.isEnabled = false
      shadow.isEnabled = false
      return
    }
    let selected = selectedVenue
    let sun = DirectionalLight()
    let lightPosition: CourtPoint3D
    switch studio ? .harbor : selected {
    case .lawn:
      sun.light.color = UIColor(red:1,green:0.94,blue:0.81,alpha:1)
      sun.light.intensity = 3090; lightPosition = [-5.5,18,19]
    case .mesa:
      sun.light.color = UIColor(red:1,green:0.86,blue:0.71,alpha:1)
      sun.light.intensity = 3380; lightPosition = [12.5,18,1]
    case .harbor:
      sun.light.color = UIColor(red:0.95,green:0.98,blue:1,alpha:1)
      sun.light.intensity = 2980; lightPosition = [-5,19,8]
    case .night:
      sun.light.color = UIColor(red:0.84,green:0.90,blue:1,alpha:1)
      sun.light.intensity = 1940; lightPosition = [-8,22,26]
      let rim = DirectionalLight()
      rim.light.intensity = 1420
      rim.light.color = UIColor(red:1,green:0.91,blue:0.80,alpha:1)
      rim.look(at:[4,0,12],from:[16,11,-7],relativeTo:nil)
      court.addChild(rim)
    }
    if !studio {
      if #available(iOS 18, *) {
        // Fit the shadow map to the playable court. The portrait uses the
        // diffuse skylight and the fitted face normals at much closer range.
        sun.shadow = .init(shadowProjection:.fixed(zNear:0.1,zFar:65,orthographicScale:36),
                           depthBias:0.64)
      } else { sun.shadow = .init(maximumDistance:38,depthBias:0.9) }
    }
    if studio {
      sun.light.intensity = 2510
      sun.light.color = UIColor(red:1,green:0.96,blue:0.91,alpha:1)
    }
    sun.look(at: studio ? [4,1.5,24] : [4,0,12], from: studio ? [4,1.5,24]+ReplayAthlete.portraitKey : lightPosition, relativeTo: nil)
    court.addChild(sun)
    if studio {
      court.addChild(scenery)
      environment.background = .color(UIColor(red:0.70,green:0.78,blue:0.77,alpha:1))
      let fill = DirectionalLight()
      fill.light.intensity = 750
      fill.light.color = UIColor(red:0.74,green:0.86,blue:1,alpha:1)
      fill.look(at:[4,1,24],from:[8,2.8,18.6],relativeTo:nil)
      court.addChild(fill)
      let rim = DirectionalLight()
      rim.light.color = UIColor(red:1,green:0.84,blue:0.62,alpha:1)
      rim.light.intensity = 1740
      rim.look(at:[4,1,24],from:[9,5,31],relativeTo:nil)
      court.addChild(rim)
      environment.lighting.intensityExponent = -0.35
      ball.isEnabled = false
      shadow.isEnabled = false
    } else {
      let fill = DirectionalLight()
      fill.light.color = selected == .mesa ? UIColor(red:0.81,green:0.90,blue:1,alpha:1)
        : UIColor(red:1,green:0.94,blue:0.86,alpha:1)
      // Keep the near baseline readable when the key is behind the player.
      let backlit = selected == .night || selected == .lawn
      fill.light.intensity = selected == .night ? 420 : 560
      fill.look(at:[4,1,12],from:backlit ? [-6,6,-4] : [12,7,25],relativeTo:nil)
      court.addChild(fill)
      if selected != .night {
        let rim = DirectionalLight()
        rim.light.color = UIColor(red:1,green:0.93,blue:0.82,alpha:1)
        rim.light.intensity = selected == .mesa ? 460 : 650
        rim.look(at:[4,1,12],from:[-14,9,30],relativeTo:nil)
        court.addChild(rim)
      }
      audience = GrandstandAudience(night:selected == .night)
      if let audience { court.addChild(audience.root) }
      let guides = CourtVisualAids().yellow
      if selected == .night {
        environment.background = .color(UIColor(red: 0.055, green: 0.075, blue: 0.16, alpha: 1))
      }
      let sky = selected == .night ? "night" : selected == .mesa ? "late" : "day"
      if #available(iOS 18, *) {
        if Self.skies[sky] == nil, let image = UIImage(named:"venue-sky-"+sky)?.cgImage {
          Self.skies[sky] = try? EnvironmentResource(equirectangular:image)
        }
        if let resource = Self.skies[sky] {
          environment.background = .skybox(resource)
          environment.lighting.resource = resource
          environment.lighting.intensityExponent = selected == .night ? 0.2 : selected == .mesa ? 0.22 : 0.30
        }
      }
      // Reuse immutable meshes and materials when a point cuts to the replay camera.
      if let cached = Self.venueTemplate, cached.venue == selected, cached.guides == guides {
        court.addChild(cached.scenery.clone(recursive: true))
      } else {
        buildCourt(selected, guides: guides)
        if #available(iOS 18, *) {
          for node in scenery.children { node.components.set(DynamicLightShadowComponent(castsShadow:false)) }
        }
        Self.venueTemplate = (selected, guides, scenery.clone(recursive: true))
        court.addChild(scenery)
      }
      if tourStop?.indoor == true { installIndoorRoof() }
      courtside = ArenaCourtside(court:court)
      selectOfficial(official ?? MatchOfficial(session:UUID()))
      baselineStands = (0...1).compactMap { court.findEntity(named: "baseline-stand-" + String($0)) }
      if let tourStop, tourStop.elite || tourStop.isFinals { dressStands(for:tourStop) }
    }
  }
  @MainActor required dynamic init(frame frameRect: CGRect) { fatalError("Use init(surface:)") }
  @MainActor required dynamic init?(coder decoder: NSCoder) { fatalError("Use init(surface:)") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    #if targetEnvironment(simulator)
    // Keep touch and SwiftUI at native scale. A two-sample-per-point 3D surface
    // leaves the simulator GPU more time for the stroke itself.
    if window != nil { contentScaleFactor = min(contentScaleFactor,2) }
    #endif
  }

  func whenRendering(_ ready: @escaping () -> Void) { whenFrameIsReady { _ in ready() } }

  func whenFrameIsReady(_ ready: @escaping (UIImage) -> Void) {
    let id = UUID()
    readinessID = id
    checkingFrame = false
    firstFrame = scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.readinessID == id, self.firstFrame != nil, !self.checkingFrame,
              self.window != nil, self.bounds.width > 0 else { return }
        self.checkingFrame = true
        self.snapshot(saveToHDR: false) { [weak self] image in
          Task { @MainActor in
            guard let self, self.readinessID == id else { return }
            if let image, let frame = image.cgImage, Self.hasCourtPixels(frame) {
              self.firstFrame?.cancel()
              self.firstFrame = nil
              ready(image)
            } else {
              // RealityKit can deliver scene updates while its drawable still contains only sky.
              try? await Task.sleep(for: .milliseconds(100))
            }
            guard self.readinessID == id else { return }
            self.checkingFrame = false
          }
        }
      }
    }
  }

  static func hasCourtPixels(_ frame: CGImage) -> Bool {
    var pixels = [UInt8](repeating: 0, count: 12*12*4)
    return pixels.withUnsafeMutableBytes { buffer in
      guard let context = CGContext(data: buffer.baseAddress, width: 12, height: 12, bitsPerComponent: 8,
                                    bytesPerRow: 48, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
      context.draw(frame, in: CGRect(x: 0, y: 0, width: 12, height: 12))
      let values = buffer.bindMemory(to: UInt8.self)
      return (0..<3).contains { channel in
        let samples = stride(from: channel, to: values.count, by: 4).map { Int(values[$0]) }
        return (samples.max() ?? 0) - (samples.min() ?? 0) > 28
      }
    }
  }

  func finishReview() {
    finishWinnerWalk()
    readinessID = UUID()
    firstFrame?.cancel()
    firstFrame = nil
    drawOfficial(nil,time:0,reduceMotion:true)
    reviewStage = nil
    superview?.setNeedsLayout()
    superview?.layoutIfNeeded()
    Immersion.shared.updateOvation(at:nil,playing:false)
    powerTrail.forEach { $0.isEnabled = false }
  }

  static func shadowStamp(opacity: CGFloat = 0.46) -> ModelEntity {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
    let image = renderer.image { context in
      let colors = [UIColor.black.withAlphaComponent(opacity).cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray
      if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0,1]) {
        context.cgContext.drawRadialGradient(gradient, startCenter: CGPoint(x: 32,y: 32), startRadius: 0,
          endCenter: CGPoint(x: 32,y: 32), endRadius: 32, options: [])
      }
    }
    var mat = UnlitMaterial()
    if let cg = image.cgImage, let texture = try? TextureResource.generate(from: cg, options: .init(semantic: .color)) {
      mat.color = .init(tint: .white, texture: .init(texture))
    } else { mat.color = .init(tint: .black.withAlphaComponent(0.18)) }
    mat.blending = .transparent(opacity: .init(floatLiteral: 1))
    if #available(iOS 18, *) { mat.writesDepth = false }
    let stamp = ModelEntity(mesh:.generatePlane(width:1,depth:1),materials:[mat])
    // This translucent contact shadow sits on the floor. Its rectangular
    // carrier must not cast another, hard-edged shadow beside the shoes.
    if #available(iOS 18, *) { stamp.components.set(DynamicLightShadowComponent(castsShadow:false)) }
    return stamp
  }

  private func box(_ at: CourtPoint3D, _ size: CourtPoint3D, _ color: UIColor, parent: Entity? = nil) {
    let node = ModelEntity(mesh: .generateBox(size: size), materials: [SimpleMaterial(color: color, roughness: 1, isMetallic: false)])
    node.position = at; (parent ?? scenery).addChild(node)
  }
  // Keep the roof outside the shared Midnight Pier scenery cache.
  private func installIndoorRoof() {
    func panel(_ size: SIMD3<Float>, _ position: SIMD3<Float>, _ color: UIColor) {
      let mesh = MeshResource.generateBox(size:size)
      let entity = ModelEntity(mesh:mesh,materials:[UnlitMaterial(color:color)])
      entity.position = position
      court.addChild(entity)
    }
    let slate = UIColor(red:0.045,green:0.08,blue:0.15,alpha:1)
    let ice = UIColor(red:0.67,green:0.94,blue:1,alpha:1)
    environment.background = .color(slate)
    panel([66,0.4,90],[4,29,12],slate)
    for z: Float in [-31,55] {
      panel([66,31,0.4],[4,14,z],slate)
      for y: Float in [11,12,21] { panel([65,0.23,0.6],[4,y,z],y == 12 ? .systemPurple : ice) }
    }
    for x: Float in [-28,36] {
      panel([0.4,31,88],[x,14,12],slate)
      for z in stride(from:Float(-26),through:50,by:8) {
        panel([0.7,1,6],[x,14,z],ice)
      }
    }
    for z in stride(from:Float(-24),through:48,by:6) {
      panel([64,0.6,0.4],[4,28,z],.darkGray)
      panel([23,0.2,0.9],[4,27.6,z],ice)
    }
  }

  // Attach to each cloned stand, so the near end fades with the replay camera.
  // Two batched meshes per end keep the additional geometry off the per-frame path.
  private func dressStands(for stop:ProTourStop) {
    guard let award = AwardDesign.tour(stop.id) else { return }
    let rgb = award.enamel
    let accent = UIColor(red:CGFloat(rgb.x),green:CGFloat(rgb.y),blue:CGFloat(rgb.z),alpha:1)
    let night = stop.venue == .night
    let trim = night ? UIColor(red:0.99,green:0.82,blue:0.48,alpha:1) : UIColor.white
    for (index,stand) in baselineStands.enumerated() {
      let side:Float = index == 0 ? -1 : 1
      let panels = ReplayMeshLines(), frame = ReplayMeshLines()
      let z:Float = 11.885+side*27.1
      let fascia:Float = 11.885+side*21.68
      panels.box(center:[4.115,2.10,fascia],size:[29.48,0.15,0.07])
      frame.box(center:[4.115,2.24,fascia],size:[29.48,0.045,0.08])
      // A different roofline and bay rhythm for each Elite stop.
      let bays:Int
      switch award {
      case .shell: bays = stop.host == "Dubai" ? 6 : 4
      case .sail,.bridge: bays = 3
      case .compass: bays = stop.host == "Montréal" ? 7 : 5
      case .cactus,.prism: bays = 9
      case .summit: bays = 4
      default: bays = 6
      }
      let span = Float(30)/Float(bays)
      for bay in 0..<bays {
        let left:Float = -10.885+Float(bay)*span
        let alternate:Float = bay.isMultiple(of:2) ? 1 : -1
        func crest(_ t:Float) -> Float {
          let wave = sin(Float.pi*t)
          let ridge = 1-abs(2*t-1)
          switch award {
          case .shell: return 1.85*wave
          case .cactus: return (1.45+alternate*0.52)*ridge
          case .sail: return 0.52+1.65*t-0.58*wave
          case .cove: return 1.6*sqrt(max(0,1-pow(2*t-1,2)))
          case .ember: return 1.1+0.93*sin(2*Float.pi*t)
          case .compass: return 1.97*ridge+0.35*alternate
          case .bridge: return 2.1-1.65*wave
          case .gate: return 0.56+1.06*pow(abs(2*t-1),3)
          case .prism: return 0.55+1.65*(alternate > 0 ? t : 1-t)
          case .ripple: return 1.2+0.58*alternate*wave
          case .arches: return 1.44*wave
          case .rivers: return 0.95+0.72*alternate*wave
          default: return 0.83+2.10*ridge
          }
        }
        func rib(_ t:Float) -> CourtPoint3D { [left+t*span,7.85+crest(t),z] }
        frame.line([left,5.8,z],rib(0),radius:0.083)
        for i in 0..<12 {
          let a = rib(Float(i)/12), b = rib(Float(i+1)/12)
          let rim = CourtPoint3D(0,-0.37,-side*1.8)
          panels.line(a,b,radius:0.17)
          frame.line(a+rim,b+rim,radius:0.074)
          if i.isMultiple(of:3) { frame.line(a,a+rim,radius:0.066) }
        }
        let mid = left+span/2
        panels.box(center:[mid,6.32,z],size:[span-0.10,0.53,0.23])
        if award == .bridge || award == .gate || award == .compass {
          frame.line(rib(0.5),[mid,6.4,z],radius:0.038)
          panels.box(center:[mid,7.23,z],size:[0.58,0.83,0.58])
        }
      }
      frame.line([19.115,5.8,z],[19.115,8.0,z],radius:0.08)
      let ribbon = panels.model(color:accent)
      if night { ribbon.model?.materials = [UnlitMaterial(color:accent)] }
      stand.addChild(ribbon)
      stand.addChild(frame.model(color:trim))
    }
  }

  private func buildCourt(_ venue: TennisVenue, guides: Bool) {
    let surface = venue.surface
    let night = venue == .night
    let green = UIColor(red: 0.18, green: 0.42, blue: 0.31, alpha: 1)
    let base = night ? UIColor(red:0.17,green:0.24,blue:0.53,alpha:1) : surface == .grass ? green : surface == .clay ? UIColor(red: 0.70, green: 0.34, blue: 0.21, alpha: 1) : UIColor(red: 0.18, green: 0.43, blue: 0.61, alpha: 1)
    let surround: UIColor
    switch venue {
    case .lawn: surround = UIColor(red:0.12,green:0.28,blue:0.24,alpha:1)
    case .harbor: surround = UIColor(red:0.14,green:0.39,blue:0.43,alpha:1)
    case .mesa: surround = UIColor(red:0.52,green:0.27,blue:0.18,alpha:1)
    case .night: surround = UIColor(red:0.15,green:0.13,blue:0.26,alpha:1)
    }
    let grounds = night ? UIColor(white:0.15,alpha:1) : UIColor(red:0.23,green:0.33,blue:0.24,alpha:1)
    let paving = night ? UIColor(white:0.25,alpha:1) : UIColor(red:0.59,green:0.57,blue:0.51,alpha:1)
    box([4.115,-0.18,11.885], [680,0.1,680], grounds)
    box([4.115,-0.12,11.885], [48.7,0.08,62.5], paving)
    box([4.115,-0.06,11.885], [31.6,0.09,45.0], surround)
    // The high broadcast camera sees the public walks outside the bowl.
    for side: Float in [-1,1] {
      box([4.115+side*32,-0.11,11.885],[16,0.06,2.5],paving)
      box([4.115,-0.11,11.885+side*38],[3.5,0.06,14],paving)
    }
    let asset: String
    switch venue { case .lawn: asset = "lawn"; case .mesa: asset = "mesa"; case .harbor: asset = "harbor"; case .night: asset = "night" }
    var material = SimpleMaterial(color:base,roughness:surface == .hard ? 0.78 : 0.98,isMetallic:false)
    if let bitmap = UIImage(named:"court-" + asset)?.cgImage,
       let texture = try? TextureResource.generate(from:bitmap,options:.init(semantic:.color)) {
      let tint: UIColor
      switch venue {
      case .harbor: tint = UIColor(red:0.90,green:0.96,blue:0.97,alpha:1)
      case .mesa: tint = UIColor(red:0.94,green:0.94,blue:0.96,alpha:1)
      case .night, .lawn: tint = .white
      }
      material.color = .init(tint:tint,texture:.init(texture))
    }
    if surface == .clay {
      let apron = ModelEntity(mesh:.generatePlane(width:31.6,depth:45),materials:[material])
      apron.position = [4.115,-0.011,11.885]
      scenery.addChild(apron)
    }
    let playingSurface = ModelEntity(mesh:.generatePlane(width:10.97,depth:23.77),materials:[material])
    playingSurface.position = [4.115,-0.003,11.885]
    scenery.addChild(playingSurface)
    if guides {
      var margin = UnlitMaterial(color:.systemYellow)
      margin.blending = .transparent(opacity:.init(floatLiteral:0.055))
      for x: Float in [0.425,7.805] {
        let lane = ModelEntity(mesh:.generatePlane(width:0.85,depth:23.77), materials:[margin])
        lane.position = [x,-0.001,11.885]; scenery.addChild(lane)
      }
    }
    let ends = (0...1).map { index in
      let stand = Entity()
      stand.name = "baseline-stand-" + String(index)
      scenery.addChild(stand)
      return stand
    }
    for end: Float in [-1,1] {
      let stand = ends[end < 0 ? 0 : 1]
      let structure = ReplayMeshLines(), fascia = ReplayMeshLines(), lamps = ReplayMeshLines()
      let z: Float = 11.885 + end*29.1
      switch venue {
      case .lawn:
        // An open gallery above the back row; the spectators below stay visible.
        for bay in 0..<8 {
          let x = -9.8+Float(bay)*3.96
          structure.line([x,4.9,z],[x,8.3,z],radius:0.070)
          for dz: Float in [-1,1] {
            structure.line([x,7.58,z+dz*1.9],[x,8.34,z],radius:0.09)
            fascia.box(center:[x+1.86,7.60,z+dz*1.95],size:[3.83,0.17,0.13])
            let roof = ModelEntity(mesh:.generateBox(size:[3.99,0.13,2.19]),
              materials:[SimpleMaterial(color:surround,roughness:0.9,isMetallic:false)])
            roof.position=[x+1.88,7.99,z+dz*0.97]
            roof.orientation = simd_quatf(angle:dz*0.34,axis:[1,0,0])
            stand.addChild(roof)
          }
        }
      case .mesa:
        for bay in 0..<7 {
          let x = -10.2+Float(bay)*4.35
          structure.box(center:[x,4.05,z],size:[0.32,8.1,0.8])
          for i in 0..<10 {
            func arch(_ step: Int) -> CourtPoint3D {
              let a = Float(step)*Float.pi/10
              return [x+2.16-cos(a)*2.16,6.36+sin(a)*1.77,z]
            }
            structure.line(arch(i),arch(i+1),radius:0.185)
          }
          fascia.box(center:[x+2.14,8.46,z],size:[4.34,0.16,2.15])
        }
      case .harbor:
        for bay in 0..<6 {
          let x = -10.4+Float(bay)*5.0
          structure.line([x,3.5,z+end*0.6],[x,8.25,z+end*0.35],radius:0.10)
          structure.line([x,8.17,z+end*0.35],[x+3.92,7.38,z-end*2.3],radius:0.044)
          structure.line([x,8.17,z+end*0.35],[x-0.3,7.38,z-end*2.3],radius:0.044)
          let awning = ModelEntity(mesh:.generateBox(size:[4.65,0.09,3.05]),
            materials:[SimpleMaterial(color:UIColor(white:0.86,alpha:1),roughness:0.94,isMetallic:false)])
          awning.position = [x+1.88,7.59,z-end*0.94]
          awning.orientation = simd_quatf(angle:-end*0.14,axis:[1,0,0])
          stand.addChild(awning)
        }
      case .night:
        for x: Float in [-12,20] {
          for dx: Float in [-0.33,0.33] { structure.line([x+dx,3,z],[x+dx*0.66,11.9,z],radius:0.075) }
          for i in 0..<8 {
            let y = Float(i)+3.6
            structure.line([x-0.28,y,z],[x+0.28,y+0.72,z],radius:0.035)
          }
          structure.box(center:[x,11.74,z],size:[3.5,1.02,0.21])
          for row in 0..<2 { for col in 0..<7 {
            lamps.oval([x-1.41+Float(col)*0.47,11.49+Float(row)*0.49,z-end*0.16],radii:[0.161,0.166,0.069])
          } }
        }
        fascia.box(center:[4.1,6.65,z],size:[32,0.15,0.28])
      }
      stand.addChild(structure.model(color:venue == .mesa ? UIColor(red:0.62,green:0.36,blue:0.22,alpha:1) : .lightGray))
      stand.addChild(fascia.model(color:venue == .night ? .systemIndigo : UIColor(white:0.80,alpha:1)))
      if night {
        let bulbs = lamps.model(color:.white)
        bulbs.model?.materials = [UnlitMaterial(color:UIColor(red:0.91,green:0.96,blue:1,alpha:1))]
        stand.addChild(bulbs)
      }
    }
    let chalk = UIColor(white: 0.94, alpha: 1)
    for x: Float in [-1.37,0,8.23,9.60] { box([x,0.002,11.885], [0.05,0.005,23.77], chalk) }
    for z: Float in [0,23.77] {
      box([4.115,0.003,z], [10.97,0.005,0.10], chalk)
      box([4.115,0.004,z == 0 ? 0.07 : z-0.07], [0.05,0.005,0.14], chalk)
    }
    for z: Float in [5.485,18.285] { box([4.115,0.003,z], [8.23,0.005,0.05], chalk) }
    box([4.115,0.004,11.885], [0.05,0.005,12.8], chalk)
    let mesh = ReplayMeshLines(), tape = ReplayMeshLines()
    let x0 = Float(CourtNet.posts.lowerBound), width = Float(CourtNet.halfSpan*2), netZ = Float(PracticeEngine.net)
    func height(_ u: Float) -> Float { Float(CourtNet.height(at:Double(x0+u*width))) }
    for i in 0...154 {
      let u = Float(i)/154, x = x0 + u * width
      mesh.line([x,0.025,netZ], [x,height(u),netZ], radius: 0.0045)
    }
    for i in 0..<16 {
      let a = Float(i)/16, b = Float(i+1)/16
      for j in 1...12 {
        let y = Float(j)/13
        mesh.line([x0+a*width, height(a)*y, netZ], [x0+b*width, height(b)*y, netZ], radius: 0.004)
      }
      tape.line([x0+a*width,height(a)-0.025,netZ], [x0+b*width,height(b)-0.025,netZ], radius: 0.025)
    }
    scenery.addChild(mesh.model(color: UIColor(white: 0.13, alpha: 1))); scenery.addChild(tape.model(color: chalk))
    let strapHeight = Float(CourtNet.centerHeight)
    box([Float(CourtNet.middle),strapHeight/2,netZ], [Float(CourtNet.strapWidth),strapHeight,0.055], chalk)
    let post = Float(CourtNet.postHeight)
    for x in [x0, x0+width] { box([x,post/2,netZ], [0.085,post,0.085], surround) }
    let wall = UIColor(red: 0.075, green: 0.20, blue: 0.19, alpha: 1)
    for end in 0..<4 {
      let stand = end < 2 ? ends[end] : scenery
      let seats = [ReplayMeshLines(), ReplayMeshLines()]
      let crowd = GrandstandAudience.available ? nil : ReplayCrowd()
      let terraces = ReplayMeshLines()
      let sideStand = end >= 2
      let outward: CourtPoint3D = sideStand ? [end == 2 ? -1 : 1,0,0] : [0,0,end == 0 ? -1 : 1]
      let across: CourtPoint3D = sideStand ? [0,0,1] : [1,0,0]
      let boundary = CourtPoint3D(4.115,0,11.885) + outward * (sideStand ? 15.115 : 21.885)
      let count = sideStand ? 58 : 40
      let width = Float(count)*0.74
      let yaw = atan2(outward.x,outward.z)
      func size(_ w: Float, _ h: Float, _ d: Float) -> CourtPoint3D { sideStand ? [d,h,w] : [w,h,d] }
      if !sideStand {
        box(boundary + [0,1.12,0],size(width,2.24,0.28),wall,parent:stand)
        box(boundary + [0,2.25,0],size(width,0.06,0.30),chalk,parent:stand)
      }
      for row in 0..<7 {
        let rise = 2.35 + Float(row)*0.48
        let center = boundary + outward*(0.9 + Float(row)*0.89)
        terraces.box(center: center+[0,rise/2,0], size: size(width,rise,0.90))
        for seat in 0..<count where seat % 12 != 0 {
          let position = center + across*((Float(seat)+0.5)*0.74-width/2) + [0,rise+0.42,0]
          let batch = seats[(seat/12+row/3)%2]
          batch.box(center: position, size: size(0.54,0.10,0.42))
          batch.box(center: position + outward*0.19 + [0,0.17,0], size: size(0.54,0.35,0.07))
          crowd?.seat(at:position+[0,0.05,0],yaw:yaw)
        }
      }
      stand.addChild(terraces.model(color: UIColor(red: 0.39,green: 0.43,blue: 0.40,alpha: 1)))
      if let crowd { stand.addChild(crowd.model()) }
      stand.addChild(seats[0].model(color: UIColor(red: 0.11,green: 0.34,blue: 0.32,alpha: 1)))
      stand.addChild(seats[1].model(color: UIColor(red: 0.24,green: 0.47,blue: 0.42,alpha: 1)))
    }
    let braces = ReplayMeshLines()
    for corner in TerraceCorner.all {
      let treads = ReplayMeshLines(), rails = ReplayMeshLines(), chairs = ReplayMeshLines()
      for row in 0..<7 {
        let height = 2.35+Float(row)*0.48
        let inner = 0.45+Float(row)*0.89, outer = inner+0.89
        for sector in 0..<12 {
          let a = corner.outward(Float(sector)*(.pi/24)), b = corner.outward(Float(sector+1)*(.pi/24))
          let level = corner.center+CourtPoint3D(0,height,0)
          let p = level+a*inner, q = level+b*inner, r = level+b*outer, s = level+a*outer
          treads.panel(p,q,r,s,facing:[0,1,0])
          let rise: CourtPoint3D = [0,row == 0 ? height : 0.48,0]
          treads.panel(p-rise,q-rise,q,p,facing:-simd_normalize(a+b))
          if row == 6 {
            treads.panel(s,r,r-[0,height,0],s-[0,height,0],facing:simd_normalize(a+b))
            rails.line(s+[0,0.85,0],r+[0,0.85,0],radius:0.034)
            if sector % 3 == 0 { rails.line(s,s+[0,0.85,0],radius:0.028) }
          }
        }
        for seat in corner.seatPositions(row:row) { chairs.box(center:seat,size:[0.48,0.10,0.48]) }
      }
      let stand = ends[corner.baseline]
      stand.addChild(treads.model(color:UIColor(red:0.39,green:0.43,blue:0.40,alpha:1)))
      stand.addChild(chairs.model(color:wall))
      stand.addChild(rails.model(color:.lightGray))
    }
    for x: Float in [-11,19.23] {
      box([x,1.12,11.885], [0.20,2.24,44], wall)
      for z in stride(from: -10.0, through: 34.0, by: 3.0) {
        braces.box(center: [x,1.16,Float(z)], size: [0.24,2.32,0.055])
      }
    }
    scenery.addChild(braces.model(color: UIColor(red: 0.24,green: 0.40,blue: 0.37,alpha: 1)))
    // Umpire chair, player benches and tunnel lettering give the stadium a human scale.
    let rails = ReplayMeshLines()
    let seat = MatchHandshake.chair.y-0.065
    for x: Float in [10.75,11.45] {
      for z: Float in [11.4,12.2] { rails.line([x,0,z],[x,seat+0.18,z],radius:0.045) }
      rails.line([x,0.1,12.9],[x,seat,12.15],radius:0.038)
    }
    for step in 0..<7 { let t = Float(step)/7
      rails.line([10.75,0.2+(seat-0.2)*t,12.86-0.75*t],[11.45,0.2+(seat-0.2)*t,12.86-0.75*t],radius:0.033)
    }
    scenery.addChild(rails.model(color:.lightGray))
    // Stop behind the knee crease. Keep the heel and toe on the same step.
    box([11.15,seat,MatchHandshake.chair.z],[0.75,0.11,1.0],wall)
    box([11.43,seat+0.29,MatchHandshake.chair.z],[0.11,0.64,1],wall)
    let step = MatchHandshake.chair.y+OfficialFit.footrest
    box([10.63,step-0.0225,MatchHandshake.chair.z],[0.41,0.045,0.74],wall)
    for z: Float in [7.4,16.3] {
      box([11.8,0.48,z],[0.62,0.12,2.25],chalk)
      for dz: Float in [-0.82,0.82] { box([11.8,0.22,z+dz],[0.46,0.44,0.085],wall) }
    }
    ArenaCourtside.build(scenery:scenery,ends:ends,venue:venue)
    TournamentGrounds.build(in:scenery,base:base,surround:surround,paving:paving)
    ArenaPromenade.build(in: scenery, venue: venue)
    if let grove = Self.grove(night:night) { scenery.addChild(grove) }
  }

  private static func grove(night: Bool) -> ModelEntity? {
    guard let image = UIImage(named:"venue-trees")?.cgImage,
      let map = try? TextureResource.generate(from:image,options:.init(semantic:.color)) else { return nil }
    var leaves = UnlitMaterial()
    leaves.color = .init(tint:UIColor(white:night ? 0.38 : 0.91,alpha:1),texture:.init(map))
    leaves.opacityThreshold = 0.32
    if #available(iOS 18, *) { leaves.faceCulling = .none }
    var points:[CourtPoint3D]=[], uv:[SIMD2<Float>]=[], indices:[UInt32]=[]
    for end in 0...1 { for i in 0..<24 {
      let variant = (i*5+i/6+end)%6, size = 9.4+Float((i*7+end*3)%9)*0.59
      let x = -54+Float(i)*5.25
      let row: Float = abs(x-4.115) < 19 ? 38 : 89
      let z: Float = 11.885 + (end == 0 ? -row : row) + Float((i*17)%9)*(end == 0 ? -1 : 1)
      let left = Float(variant)/6+0.001, right = Float(variant+1)/6-0.001
      let span = CourtPoint3D(end == 0 ? size/2 : -size/2,0,0)
      let root = CourtPoint3D(x,0,z), crown = root+[0,size,0]
      for width in [span,CourtPoint3D(0,0,size/2)] {
        let base = UInt32(points.count)
        points += [root-width,root+width,crown+width,crown-width]
        uv += [[left,0.5005],[right,0.5005],[right,0.9995],[left,0.9995]]
        indices += [base,base+1,base+2,base,base+2,base+3]
      }
      // A crown drawn from the same branches gives overhead views foliage
      // at its actual height. The two side views keep the trunks grounded.
      let base = UInt32(points.count)
      let middle = root+CourtPoint3D(0,size*0.73,0), depth = CourtPoint3D(0,0,size/2)
      points += [middle-span-depth,middle+span-depth,middle+span+depth,middle-span+depth,
                 middle+[0,size*0.22,0]]
      uv += [[left,0.0005],[right,0.0005],[right,0.4995],[left,0.4995],[(left+right)/2,0.25]]
      indices += [base,base+1,base+4,base+1,base+2,base+4,base+2,base+3,base+4,base+3,base,base+4]
    } }
    var grove = MeshDescriptor()
    grove.positions = .init(points); grove.textureCoordinates = .init(uv); grove.primitives = .triangles(indices)
    guard let mesh = try? MeshResource.generate(from:[grove]) else { return nil }
    return ModelEntity(mesh:mesh,materials:[leaves])
  }

  private var liveFrame: PlayerCamera?
  private var previousIntro: Float = 0
  private var previousAspect: Float = 0
  private var previousDraw = 0.0
  private var wasServing = false
  private var wasReceiving = false
  func showCheer(_ message: String?, side: Int) { courtside?.showCheer(message, side: side) }

  func updateCourtside(for game: PracticeEngine, reduceMotion: Bool) { courtside?.update(game,reduceMotion:reduceMotion) }

  private var visitors: TournamentVisitors?

  func showFlyover(seconds: Double, reduceMotion: Bool, session: UUID) {
    let view = MatchFlyover.camera(seconds:seconds,aspect:Float(bounds.width/max(1,bounds.height)),reduceMotion:reduceMotion)
    hideBaselineStand(nil)
    ball.isEnabled = false
    shadow.isEnabled = false
    camera.camera.far = 500
    camera.camera.fieldOfViewInDegrees = view.verticalFOV
    camera.look(at:view.target,from:view.eye,relativeTo:nil)
    courtside?.moveFlags(at:seconds,venue:matchVenue,reduceMotion:reduceMotion)
    let seed = UInt32(truncatingIfNeeded:session.hashValue)
    audience?.face(camera:view.eye,view:audienceView,reduceMotion:reduceMotion,
                   clock:seconds,gallery:.init(seed:seed))
    if visitors == nil {
      let people = TournamentVisitors(seed:seed)
      court.addChild(people.root)
      visitors = people
    }
    visitors?.update(seconds:seconds,reduceMotion:reduceMotion)
  }

  func showCoinToss(_ toss: MatchCoinToss?, frame: RallyFrame, time: Double, tossTime: Double, reduceMotion: Bool) {
    if let visitors {
      visitors.root.removeFromParent()
      self.visitors = nil
    }
    guard let toss else {
      if standingOfficial?.isEnabled == true {
        tossCoin?.isEnabled = false
        standingOfficial?.isEnabled = false
        seatedOfficial?.isEnabled = true
        courtside?.present(nil,time:time,reduceMotion:reduceMotion)
        questionStart = nil
        farewellStart = nil
        officialHead?.orientation = simd_quatf(angle:0,axis:[1,0,0])
      }
      return
    }
    if tossCoin == nil {
      let coin = Self.umpireCoin()
      court.addChild(coin)
      tossCoin = coin
      standingOfficial = court.findEntity(named: "toss-official")
      seatedOfficial = court.findEntity(named: "chair-official")
      coinForearm = standingOfficial?.findEntity(named:"coin-forearm")
      officialMouth = standingOfficial?.findEntity(named:"official-mouth")
      officialBrows = standingOfficial?.findEntity(named:"official-brows")
      officialHead = standingOfficial?.findEntity(named:"crew-head")
      officialEyes = standingOfficial?.findEntity(named:"official-eyes")
      welcomingArm = standingOfficial?.findEntity(named:"welcome-forearm")
      coinPalm = standingOfficial?.findEntity(named:"coin-palm")
      coinThumb = standingOfficial?.findEntity(named:"coin-thumb")
      officialSmile = standingOfficial?.findEntity(named:"official-smile")
      officialGaze = standingOfficial?.findEntity(named:"official-gaze")
    }
    courtside?.moveFlags(at:time, venue:matchVenue, reduceMotion:reduceMotion)
    tossCoin?.isEnabled = true
    standingOfficial?.isEnabled = true
    seatedOfficial?.isEnabled = false
    if questionStart == nil { questionStart = time }
    let asking = toss.result == nil
    let elapsed = !asking && reduceMotion ? MatchCoinToss.revealDuration : tossTime
    if toss.server != nil && farewellStart == nil { farewellStart = time }
    let farewell = farewellStart.map { time-$0 }
    let woman = selectedOfficial?.voice == .woman
    let lineTime = farewell ?? (asking ? time-(questionStart ?? time) : elapsed-MatchCoinToss.revealTime)
    let duration = farewell != nil ? (selectedOfficial?.welcomeDuration ?? MatchVoiceLines.openingDuration) : asking ? (woman ? 1.16 : 1.30) : 0.76
    let speech = Float(StrokeAnimation.ease(lineTime/0.08)
      * (1-StrokeAnimation.ease((lineTime-duration+0.14)/0.14)))
    let syllable = Float(abs(sin(lineTime*13.5)*cos(lineTime*3.3)))
    let progress = MatchCoinToss.flightProgress(at:elapsed)
    let airborne = 4*progress*(1-progress)
    let reveal = Float(StrokeAnimation.ease((elapsed-MatchCoinToss.catchTime)/0.42))
    let gesture = farewell.map { StrokeAnimation.ease($0/0.22)*(1-StrokeAnimation.ease(($0-0.68)/0.36)) } ?? 0

    func forearmRotation(_ t: Double) -> simd_quatf {
      let load = StrokeAnimation.ease(t/0.46)*(1-StrokeAnimation.ease((t-0.47)/0.20))
      let lift = StrokeAnimation.ease((t-0.47)/0.20)*(1-StrokeAnimation.ease((t-0.74)/0.30))
      let catchTime = MatchCoinToss.catchTime
      let reach = StrokeAnimation.ease((t-catchTime+0.22)/0.22)
      let give = StrokeAnimation.ease((t-catchTime)/0.11)*(1-StrokeAnimation.ease((t-catchTime-0.11)/0.20))
      let pitch = Float(-0.40*load+0.64*lift+0.21*reach-0.29*give)
      return simd_quatf(angle:pitch,axis:[1,0,0])
    }
    coinForearm?.orientation = forearmRotation(elapsed)
    let snap = StrokeAnimation.ease((elapsed-0.56)/0.11)*(1-StrokeAnimation.ease((elapsed-0.72)/0.19))
    coinThumb?.orientation = simd_quatf(angle:Float(-0.95*snap),axis:[1,0,0])
    welcomingArm?.orientation = simd_quatf(angle:reduceMotion ? 0 : Float(gesture)*0.50,axis:[0.8,0,-0.6])

    if let coinForearm, let welcomingArm {
      courtside?.tossHands(coin:coinForearm.orientation,welcome:welcomingArm.orientation,snap:Float(snap))
    }
    let down = reveal*(farewell == nil ? 1 : 0)
    let smile = max(reveal*(1-speech),Float(gesture))
    officialMouth?.scale = [1-0.18*speech,0.12+speech*(0.32+0.80*syllable),1]
    officialSmile?.scale = [1+0.15*smile,0.38+0.85*smile,1]
    officialBrows?.position.y = 0.010*airborne+0.004*speech-0.003*down
    officialGaze?.position.y = 0.003*airborne-0.0025*down
    let glance = Float(sin((time-(questionStart ?? time))*1.6))*0.14*(1-airborne)*(1-down)
    let pitch = 0.34*airborne-0.24*down-Float(gesture)*0.17
    officialHead?.orientation = simd_quatf(angle:reduceMotion ? 0 : glance,axis:[0,1,0])
      * simd_quatf(angle:pitch,axis:[1,0,0])
    let blinkTime = (time+0.7).truncatingRemainder(dividingBy:3.6)
    let blink = reduceMotion ? 0 : Float(StrokeAnimation.ease((blinkTime-2.8)/0.07)
      * (1-StrokeAnimation.ease((blinkTime-2.88)/0.1)))
    officialEyes?.scale.y = 1-0.88*blink-0.13*down*(1-blink)
    courtside?.tossExpression(blink:blink,speech:speech*(0.24+0.73*syllable),
                              smile:smile,look:airborne-0.82*down)

    func palm(at seconds: Double) -> CourtPoint3D {
      guard let official = standingOfficial, let arm = coinForearm, let palm = coinPalm else {
        return [4.98,1.22,12.12]
      }
      return official.convert(position:arm.position+forearmRotation(seconds).act(palm.position),to:court)
    }
    let release = palm(at:MatchCoinToss.releaseTime)
    let catchPoint = palm(at:MatchCoinToss.catchTime)
    let hand = palm(at:elapsed)
    let coinPosition = progress > 0 && progress < 1
      ? MatchCoinToss.coinPosition(from:release,to:catchPoint,progress:progress) : hand
    tossCoin?.position = coinPosition
    tossCoin?.orientation = MatchCoinToss.coinRotation(face:toss.result ?? .heads,progress:progress)
    tossCoin?.isEnabled = farewell == nil
    let poses = [frame.near,frame.far]
    let tossFocus = StrokeAnimation.ease(elapsed/0.16)*(1-StrokeAnimation.ease((elapsed-MatchCoinToss.revealDuration)/0.28))
    let activity = reduceMotion ? 0 : Float((1-tossFocus)*(1-min(1,gesture)))
    for (side, base) in poses.enumerated() {
      var player = base
      player.warmUpForCoinToss(at:time-(questionStart ?? time),side:side,activity:activity)
      player.holdRacketForCoinToss()
      player.gaze = [side == 0 ? 0.65 : -0.65,-0.12+0.40*airborne]
      player.focus = 0.16+0.47*airborne
      player.smile = SIMD2(repeating:0.08 + (toss.winner == side ? 0.48*reveal : 0))
      if !reduceMotion {
        let breath = Float(sin(time*2.1+Double(side)*1.5))*0.008
        for joint: BodyJoint in [.leftShoulder,.rightShoulder,.head] { player[joint].y += breath }
        let lid = (time+Double(side)*1.41).truncatingRemainder(dividingBy:3.95)
        player.blink = Float(StrokeAnimation.ease((lid-2.71)/0.06)*(1-StrokeAnimation.ease((lid-2.8)/0.10)))*(1-airborne)
      }
      player.applyBreeze(at:time,position:((base[.leftHip]+base[.rightHip])*0.5).courtPosition,side:side,venue:matchVenue,reduceMotion:reduceMotion)
      players[side].draw(player,handshake:true)
    }
    ball.isEnabled = false
    shadow.isEnabled = false
    impression.isEnabled = false
    hideBaselineStand(nil)
    let aspect = max(0.29,Float(bounds.width/max(1,bounds.height)))
    let official = standingOfficial?.position(relativeTo:court) ?? [5.42,0,Float(PracticeEngine.net)+0.35]
    let view: PlayerCamera
    if !asking, farewell == nil && (reduceMotion || elapsed >= MatchCoinToss.revealTime && elapsed < MatchCoinToss.revealDuration) {
      view = .tossReveal(coin:coinPosition,aspect:aspect)
    } else if !asking, farewell == nil && elapsed < MatchCoinToss.revealTime {
      let apex = MatchCoinToss.coinPosition(from:release,to:catchPoint,progress:0.5)
      let head = officialHead?.position(relativeTo:court) ?? official+[0,1.54,0]
      view = .tossFlight(hand:palm(at:0),apex:apex,head:head,aspect:aspect)
    } else {
      view = .coinToss(players:poses,official:official,aspect:aspect)
    }
    camera.camera.fieldOfViewInDegrees = view.verticalFOV
    camera.look(at:view.target,from:view.eye,relativeTo:nil)
    audience?.face(camera:view.eye,view:audienceView)
  }

  private static func umpireCoin() -> Entity {
    let coin = Entity()
    let radius: Float = 0.0205
    let rim = SimpleMaterial(color:UIColor(red:0.75,green:0.48,blue:0.17,alpha:1),roughness:0.36,isMetallic:true)
    let edge = ReplayMeshLines()

    let sectors = 48
    var points: [CourtPoint3D] = [[0,0.0017,0]]
    var uv: [SIMD2<Float>] = [[0.5,0.5]]
    var indices: [UInt32] = []
    for i in 0..<sectors {
      let angle = 2 * Float.pi * Float(i)/Float(sectors)
      let next = angle+2 * .pi/Float(sectors)
      let x = cos(angle), z = sin(angle)
      let a = CourtPoint3D(radius*x,0.0017,radius*z)
      let b = CourtPoint3D(radius*cos(next),0.0017,radius*sin(next))
      edge.panel(a,b,b-[0,0.0034,0],a-[0,0.0034,0],facing:[cos((angle+next)/2),0,sin((angle+next)/2)])
      points.append(a)
      uv.append([0.5+0.5*z,0.5+0.5*x])
      indices += [0,UInt32((i+1)%sectors+1),UInt32(i+1)]
    }
    if let edgeMesh = try? MeshResource.generate(from:[edge.descriptor()]) {
      coin.addChild(ModelEntity(mesh:edgeMesh,materials:[rim]))
    }
    var face = MeshDescriptor()
    face.positions = .init(points)
    face.textureCoordinates = .init(uv)
    face.normals = .init(Array(repeating:[0,1,0],count:points.count))
    face.primitives = .triangles(indices)
    guard let mesh = try? MeshResource.generate(from:[face]) else { return coin }

    for side in [CoinFace.heads,.tails] {
      let gold = UIColor(red:0.96,green:0.76,blue:0.39,alpha:1)
      let ink = UIColor(red:0.27,green:0.15,blue:0.047,alpha:1)
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      let image = UIGraphicsImageRenderer(size:CGSize(width:256,height:256),format:format).image { renderer in
        gold.setFill()
        renderer.fill(CGRect(x:0,y:0,width:256,height:256))
        ink.setStroke()
        for (inset,width) in [(12.0,4.0),(21.0,1.5)] {
          let ring = UIBezierPath(ovalIn:CGRect(x:inset,y:inset,width:256-2*inset,height:256-2*inset))
          ring.lineWidth = width
          ring.stroke()
        }
        let symbol = side == .heads ? "person.fill" : "tennis.racket"
        UIImage(systemName:symbol)?.withTintColor(ink,renderingMode:.alwaysOriginal)
          .draw(in:CGRect(x:86,y:51,width:84,height:83))
        let text = side.rawValue.uppercased() as NSString
        let attributes: [NSAttributedString.Key:Any] = [.font:UIFont.systemFont(ofSize:37,weight:.black),.foregroundColor:ink]
        let size = text.size(withAttributes:attributes)
        text.draw(at:CGPoint(x:(256-size.width)/2,y:143),withAttributes:attributes)
      }
      var material = UnlitMaterial(color:gold)
      if let cg = image.cgImage, let texture = try? TextureResource.generate(from:cg,options:.init(semantic:.color)) {
        material.color = .init(tint:.white,texture:.init(texture))
      }
      let disc = ModelEntity(mesh:mesh,materials:[material])
      if side == .tails { disc.orientation = simd_quatf(angle:.pi,axis:[1,0,0]) }
      coin.addChild(disc)
    }
    return coin
  }

  func addDoublesPair(partner: AthleteModel, opponent: AthleteModel) {
    let sphere = MeshResource.generateSphere(radius: 1)
    for (side, model) in [partner, opponent].enumerated() {
      let athlete = ReplayAthlete(side: side, sphere: sphere, shadow: Self.shadowStamp(),
                                 kitOverride: .tour(model), nightCourt: nightCourt)
      court.addChild(athlete.root)
      players.append(athlete)
    }
  }

  func drawDoubles(_ poses: [AthletePose], ball point: CourtPoint3D, camera view: PlayerCamera,
                   time: Double, reduced: Bool) {
    hideBaselineStand(1)
    camera.camera.fieldOfViewInDegrees = view.verticalFOV
    camera.look(at: view.target, from: view.eye, relativeTo: nil)
    draw(RallyFrame(near: poses[0], far: poses[3], ball: point), angle: .you, reduceMotion: reduced,
         powerBeat: nil, time: time, live: true)
    players[2].draw(poses[1])
    players[3].draw(poses[2])
  }

  func liveCamera(side: Int, intro: Float, player: Vec, trackedX: Float, ball: CourtPoint3D,
                  contact: Vec?, recovery: Vec?, style: MatchViewpoint, freeze: Bool, reduceMotion: Bool, time: Double, ovation: Double? = nil, longRally: Bool = false, trackingBall: Bool = false, salutingWinner: BaselineWalk? = nil,
                  serving: Bool = false, receiving: Bool = false, fromRight: Bool = true) {
    if let walk = salutingWinner, let ovation {
      let frame = MatchCeremony.saluteView(winner:walk.position(at:ovation),side:walk.side,
        aspect:Float(bounds.width/max(1,bounds.height)))
      hideBaselineStand(nil)
      camera.camera.fieldOfViewInDegrees = frame.verticalFOV
      camera.look(at:frame.target,from:frame.eye,relativeTo:nil)
      audience?.face(camera:frame.eye,view:audienceView,ovation:ovation,reduceMotion:reduceMotion,fullOvation:true)
      return
    }
    // The adaptive portrait camera can back through the gallery behind its baseline.
    hideBaselineStand(side == 0 ? 1 : 0)
    let aspect = max(0.32,Float(bounds.width/max(bounds.height,1)))
    let rotated = abs(aspect-previousAspect)>0.04
    let requested = receiving
      ? PlayerCamera.serveReturn(side:side,fromRight:fromRight,player:player,mark:contact,ball:ball,
        aspect:aspect,style:style,reduceMotion:reduceMotion)
      : PlayerCamera.frame(side:side,player:player,trackedX:trackedX,receiver:contact,recovery:recovery,
      ball:ball,aspect:aspect,intro:intro,reduceMotion:reduceMotion,style:style,serving:serving)
    let startingServe = (serving && !wasServing) || (receiving && !wasReceiving)
    if !freeze || rotated || startingServe || liveFrame == nil {
      if let last = liveFrame, intro >= 1, previousIntro >= 1,
         !rotated, !startingServe, !reduceMotion, previousDraw <= time {
        let backingUp = simd_distance(requested.eye,requested.target)>simd_distance(last.eye,last.target)
        let k = Float(1-exp(-max(0,min(0.1,time-previousDraw))*(backingUp ? 11 : 4.2)))
        liveFrame = PlayerCamera(eye:last.eye+(requested.eye-last.eye)*k,target:last.target+(requested.target-last.target)*k,
                                 verticalFOV:last.verticalFOV+(requested.verticalFOV-last.verticalFOV)*k)
      } else {
        // The entrance supplies its own eased flight. Following it with the
        // tracking lag leaves the court overhead into the first serve.
        liveFrame = requested
      }
    }
    previousDraw = time; previousAspect = aspect; previousIntro = intro; wasServing = serving
    wasReceiving = receiving
    if let trackedFrame = liveFrame {
      var frame = trackedFrame
      if !freeze && !reduceMotion {
        if receiving {
          frame = frame.fittingIncomingServe(ball,mark:contact,aspect:aspect)
        } else {
          frame = frame.including(ball,aspect:aspect)
        }
      }
      camera.camera.fieldOfViewInDegrees = frame.verticalFOV
      camera.look(at:frame.target,from:frame.eye,relativeTo:nil)
      audience?.face(camera:frame.eye,view:audienceView,ovation:ovation,reduceMotion:reduceMotion,longRally:longRally,ball:trackingBall ? ball : nil,clock:time)
    }
  }
  static func tennisBallFelt() -> SimpleMaterial {
    if let ballMaterial { return ballMaterial }
    var felt = SimpleMaterial(color:UIColor(red:0.87,green:0.96,blue:0.21,alpha:1),roughness:1,isMetallic:false)
    if let image = UIImage(named:"match-ball")?.cgImage,
       let map = try? TextureResource.generate(from:image,options:.init(semantic:.color)) {
      felt.color = .init(tint:.white,texture:.init(map))
    }
    Self.ballMaterial = felt
    return felt
  }

  func drawPortrait(_ pose: AthletePose, planted: Bool = false) {
    players[0].draw(pose,plantedPortrait:planted)
  }

  func portraitCamera(azimuth: Float, closeUp: Bool = false, garmentDetail: Bool = false) {
    // Keep the outdoor plate behind the athlete as the camera orbits.
    if portraitBackdrop == nil {
      if Self.portraitCourtMap == nil, let image = UIImage(named:"PortraitCourt")?.cgImage {
        Self.portraitCourtMap = try? TextureResource.generate(from:image,options:.init(semantic:.color))
      }
      if let map = Self.portraitCourtMap {
        var material = UnlitMaterial()
        material.color = .init(tint:.white,texture:.init(map))
        let plate = ModelEntity(mesh:.generatePlane(width:1.5,height:1),materials:[material])
        camera.addChild(plate)
        portraitBackdrop = plate
      }
    }
    let aspect = Float(bounds.width / max(1, bounds.height))
    let size: Float = closeUp ? 2.2 : max(4.2, 2.12 * aspect)
    portraitBackdrop?.scale = .init(repeating:size)
    portraitBackdrop?.position = [0,closeUp ? 0 : -0.05,-5]
    if raulPortrait {
      let shot = RaulLocker.camera(azimuth:azimuth,closeUp:closeUp,detail:garmentDetail,eyes:players[0].eyeCenter)
      camera.camera.fieldOfViewInDegrees = shot.verticalFOV
      camera.look(at:shot.target,from:shot.eye,relativeTo:nil)
      return
    }
    if closeUp, let eyes = players[0].eyeCenter {
      // Orbit the skull behind the eye plane so the hair stays
      // in frame at profile angles. This runs only in the Face preview.
      let offset = fittedPortrait ? CourtPoint3D(0,-0.005,0.102) : CourtPoint3D(0,-0.025,0)
      let target = eyes + offset
      camera.camera.fieldOfViewInDegrees = 18
      camera.look(at:target,from:target+[1.31*sin(azimuth),0.036,-1.31*cos(azimuth)],relativeTo:nil)
      return
    }
    camera.camera.fieldOfViewInDegrees = 35
    let distance: Float = garmentDetail ? 1.82 : 3.38
    let target = CourtPoint3D(4.115, garmentDetail ? 1.13 : 0.965, 24.6)
    let eye = target + CourtPoint3D(distance * sin(azimuth), -0.09, -distance * cos(azimuth))
    camera.look(at:target,from:eye,relativeTo:nil)
  }

  func updateRoster(_ game: PracticeEngine, localSide: Int) {
    for side in players.indices where players[side].model != game.athleteModel(side) {
      let kit = AthleteKit.current(side:side,localSide:localSide,modelOverride:game.athleteModel(side),matchAppearance:game.avatarAppearance)
      let replacement = ReplayAthlete(side:side,sphere:.generateSphere(radius:1),
                                     shadow:Self.shadowStamp(),localSide:localSide,kitOverride:kit,
                                     footShadow:Self.shadowStamp(opacity:0.66),nightCourt:nightCourt)
      players[side].root.removeFromParent()
      court.addChild(replacement.root)
      players[side] = replacement
    }
  }

  func drawStudio(_ frame: RallyFrame, origin: CourtPoint3D, azimuth: Float, stroke: StudioStroke,
                  wideBall: Bool = false, courtCamera: Bool = false) {
    hideBaselineStand(nil)
    let serve = stroke == .serve
    let pelvis = (frame.near[.leftHip]+frame.near[.rightHip])*0.5
    let lead = wideBall ? pelvis : stroke == .chase ? origin+(pelvis-origin)*0.65 : origin
    let centre = CourtPoint3D(lead.x,0,lead.z)
    players[0].draw(frame.near); players[1].draw(frame.far)
    ball.orientation = frame.ballRotation
    ball.position = frame.ball
    ball.scale = .init(repeating:0.034)
    ball.isEnabled = true
    shadow.isEnabled = true
    shadow.position = [frame.ball.x,0.009,frame.ball.z]
    shadow.scale = [0.18,1,0.13]
    if courtCamera {
      let player = Vec(x:Double(pelvis.x),y:Double(pelvis.z))
      let far = (frame.far[.leftHip]+frame.far[.rightHip])*0.5
      let receiver = Vec(x:Double(far.x),y:Double(far.z))
      let aspect = Float(bounds.width/max(1,bounds.height))
      let view = PlayerCamera.frame(side:0,player:player,trackedX:pelvis.x,receiver:receiver,recovery:nil,
        ball:frame.ball,aspect:aspect,intro:1,reduceMotion:false,style:.baseline)
      camera.camera.fieldOfViewInDegrees = view.verticalFOV
      camera.look(at:view.target,from:view.eye,relativeTo:nil)
      audience?.face(camera:view.eye,view:audienceView)
      return
    }
    let height: Float = serve ? 1.52 : 1.10
    let target = centre + CourtPoint3D(0,height,0)
    camera.camera.fieldOfViewInDegrees = 38
    let distance: Float = stroke == .chase ? 5.7 : serve ? 4.95 : 3.9
    let eye = target+CourtPoint3D(distance*sin(azimuth),0.25,-distance*cos(azimuth))
    camera.look(at:target,from:eye,relativeTo:nil)
    audience?.face(camera:eye,view:audienceView)
  }

  func drawWinner(_ walk: WinnerWalk, at time: Double, reduceMotion: Bool, ovation: Double?) {
    courtside?.scrollAds(time: time, reduceMotion: reduceMotion)
    courtside?.moveFlags(at:time, venue:matchVenue, reduceMotion:reduceMotion)
    let model = players[walk.side].model
    var pose = walk.highlightPose(at:time,reduceMotion:reduceMotion,leftHanded:model.leftHanded)
    pose.applyBreeze(at:time,position:walk.origin.courtPosition,side:walk.side,venue:matchVenue,reduceMotion:reduceMotion)
    let winner = players[walk.side]
    players[1-walk.side].root.isEnabled = false
    winner.root.position = walk.origin
    winner.root.orientation = simd_quatf(real:1,imag:.zero)
    winner.draw(pose)
    ball.isEnabled = false; shadow.isEnabled = false; impression.isEnabled = false
    powerTrail.forEach { $0.isEnabled = false }
    hideBaselineStand(nil)

    let fitted = walk.highlightCamera(aspect:Float(bounds.width/max(1,bounds.height)),leftHanded:model.leftHanded)
    camera.camera.fieldOfViewInDegrees = fitted.verticalFOV
    camera.look(at:fitted.target,from:fitted.eye,relativeTo:nil)
    audience?.face(camera:fitted.eye,view:audienceView,ovation:ovation,reduceMotion:reduceMotion,longRally:ovation != nil)
  }

  func finishWinnerWalk() {
    for player in players {
      player.root.position = .zero
      player.root.orientation = simd_quatf(real:1,imag:.zero)
      player.root.isEnabled = true
    }
  }

  func draw(_ frame: RallyFrame, angle: ReplayAngle, reduceMotion: Bool, powerBeat: Double?, handshake: Bool = false, strokeCamera: PlayerCamera? = nil, time: Double = 0, live: Bool = false, ceremony: Double? = nil, handshakeCamera: PlayerCamera? = nil, ovation: Double? = nil) {
    courtside?.scrollAds(time: time, reduceMotion: reduceMotion)
    courtside?.moveFlags(at:frame.near.sampleTime ?? time, venue:matchVenue, reduceMotion:reduceMotion)
    for (side, body) in [frame.near,frame.far].enumerated() {
      if reduceMotion {
        var still = body
        still.hemDrift = .zero
        still.hairSway = .zero
        still.hairWind = .zero
        still.hairTipWind = .zero
        still.hemRipple = .zero
        still.fabricLag = .zero
        still.hemTwist = 0
        players[side].draw(still,handshake:handshake)
      } else { players[side].draw(body,handshake:handshake) }
    }
    ball.isEnabled = !handshake; shadow.isEnabled = !handshake
    impression.isEnabled = frame.bounce != nil && !handshake
    if let mark = frame.bounce, !handshake {
      let v = mark.visibility
      impression.position = [Float(mark.position.x),0.0001,Float(mark.position.y)]
      impression.scale = [0.055*v,0.001,0.115*v]
      impression.orientation = simd_quatf(angle:mark.direction,axis:[0,1,0])
    }
    ball.orientation = frame.ballRotation
    ball.position = frame.ball
    shadow.position = [frame.ball.x,0.009,frame.ball.z]
    let shadeSize = 0.13 + 0.045 * min(4,frame.ball.y)
    shadow.scale = [shadeSize,1,shadeSize]
    if live {
      ball.scale = .init(repeating:max(0.044,min(0.084,simd_distance(camera.position,frame.ball)*0.0025)))
      return
    }
    hideBaselineStand(handshake || angle == .neutral || angle == .stroke ? nil : angle == .you ? 1 : 0)
    let near = (frame.near[.leftHip] + frame.near[.rightHip]) / 2
    let far = (frame.far[.leftHip] + frame.far[.rightHip]) / 2
    let position: CourtPoint3D, target: CourtPoint3D
    let beat = powerBeat
    let focus = reduceMotion ? 0 : Float(beat.map {
      StrokeAnimation.ease(($0 + 1.65) / 0.80) * (1 - StrokeAnimation.ease(($0 - 0.085) / 0.74))
    } ?? 0)
    if angle == .stroke, let strokeCamera, !handshake {
      position = strokeCamera.eye
      target = strokeCamera.target
      camera.camera.fieldOfViewInDegrees = strokeCamera.verticalFOV
    } else if angle == .neutral || angle == .stroke {
      let wideTarget = CourtPoint3D(4.115,0.48,14.0)
      let direction = simd_normalize(CourtPoint3D(0.13,1.04,1))
      let right = simd_normalize(simd_cross([0,1,0],direction)), up = simd_cross(direction,right)
      let tanY = tan(Float.pi/6), aspect = max(0.32,Float(bounds.width/max(1,bounds.height)))
      var distance: Float = 15
      func fit(_ point: CourtPoint3D) {
        let v = point - wideTarget
        let margin = max(abs(simd_dot(v,right))/(tanY*aspect),abs(simd_dot(v,up))/tanY)
        distance = max(distance,simd_dot(v,direction)+margin*1.025)
      }
      let sides: [Float] = reduceMotion ? [-4,12.23] : [-1.65,9.88]
      let ends: [Float] = reduceMotion ? [-7.5,31.27] : [-2.2,26.2]
      for x in sides { for z in ends { fit([x,0,z]) } }
      if !reduceMotion { fit(frame.ball) }
      position = wideTarget + direction * distance
      target = wideTarget
      camera.camera.fieldOfViewInDegrees = 60
    } else {
      let own = angle == .you ? near : far, other = angle == .you ? far : near
      let sign: Float = angle == .you ? 1 : -1
      let x = reduceMotion ? Float(4.115) : own.x
      let z = reduceMotion ? (angle == .you ? Float(24) : -0.5) : own.z
      position = [x-0.88*sign,2.35,z+3.65*sign]
      target = [x*0.66+other.x*0.34,0.64 + focus*0.65,z-6.8*sign]
      camera.camera.fieldOfViewInDegrees = 58
    }
    let aspect = Float(bounds.width/max(1,bounds.height))
    var replayCamera = PlayerCamera(eye:position,target:target,verticalFOV:camera.camera.fieldOfViewInDegrees)
    let playerView = angle == .you || angle == .opponent
    if reduceMotion && playerView {
      let z: Float = angle == .you ? 31.27 : -7.5
      for x: Float in [-4,12.23] { replayCamera = replayCamera.including([x,0,z],aspect:aspect) }
    } else if !reduceMotion && playerView {
      replayCamera = replayCamera.including(frame.ball,aspect:aspect)
    }
    if playerView && !handshake && !reduceMotion {
      replayCamera = replayCamera.including(angle == .you ? frame.near : frame.far,aspect:aspect)
    }
    camera.look(at:replayCamera.target,from:replayCamera.eye,relativeTo:nil)
    if let ceremony, let shot = handshakeCamera {
      camera.camera.fieldOfViewInDegrees = shot.verticalFOV
      camera.look(at:shot.target,from:shot.eye,relativeTo:nil)
      audience?.face(camera:shot.eye,view:audienceView,ovation:ceremony,reduceMotion:reduceMotion,netGreeting:true)
    } else {
      audience?.face(camera:replayCamera.eye,view:audienceView,ovation:ovation,reduceMotion:reduceMotion,longRally:ovation != nil,ball:handshake ? nil : frame.ball,
                     clock:frame.near.sampleTime ?? time)
    }
    // At the far baseline the physical ball would occupy less than one pixel on smaller phones.
    let radius = max(0.034,min(0.079,simd_distance(replayCamera.eye,frame.ball)*0.0023))
    ball.scale = .init(repeating: radius)
  }
}
