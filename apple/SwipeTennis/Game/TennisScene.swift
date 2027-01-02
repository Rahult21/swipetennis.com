import GameController
import SpriteKit
import SwiftUI

@MainActor final class PracticeSession: ObservableObject {
  @Published var snapshot: PracticeEngine
  @Published var paused = false
  @Published var coachMiss: CoachMiss?
  let scene: TennisScene
  private var inventoryKey: String?
  private var reactionKey: String?
  init(engine saved: PracticeEngine, interactiveRally: Bool = true) {
    var engine = saved
    engine.restoreCourtFootwork()
    snapshot = engine
    scene = TennisScene(settings: engine.settings)
    if engine.settings.local { scene.matchCamera = .wide }
    scene.engine = engine
    scene.interactiveRally = interactiveRally
    scene.restorePresentation()
    scene.publish = { [weak self] engine in
      guard let self else { return }
      if let key = reactionKey, let remaining = engine.momentum.gamesUntilReaction,
        UserDefaults.standard.integer(forKey: key) != remaining {
        UserDefaults.standard.set(remaining, forKey: key)
      }
      if snapshot.inventory != engine.inventory, let key = inventoryKey,
        let data = try? JSONEncoder().encode(engine.inventory) {
        UserDefaults.standard.set(data, forKey: key)
      }
      snapshot = engine
    }
    scene.publishCoachMiss = { [weak self] miss in self?.coachMiss = miss }
  }
  func restoreInventory(owner: String?) {
    guard inventoryKey == nil, !scene.engine.settings.tournament, !scene.engine.settings.local, let owner else { return }
    let key = "matchPowers." + owner
    inventoryKey = key
    let cooldownKey = "opponentReactionGames." + owner
    reactionKey = cooldownKey
    if let stored = UserDefaults.standard.object(forKey: cooldownKey) as? Int {
      scene.engine.momentum.gamesUntilReaction = stored
    }
    if scene.engine.phase == .ready, let data = UserDefaults.standard.data(forKey: key),
      let saved = try? JSONDecoder().decode(PowerInventory.self, from: data) {
      scene.engine.inventory = saved
    }
  }
  func start(save: (PracticeEngine) throws -> Void) throws {
    var next = scene.engine
    if next.phase == .finished {
      next = PracticeEngine(settings: next.settings)
      next.playerModels = scene.engine.playerModels
      next.inventory = scene.engine.inventory
      next.momentum.gamesUntilReaction = scene.engine.momentum.gamesUntilReaction
    }
    guard next.phase == .ready || next.phase == .point else { return }
    if next.phase == .ready && next.matchToss == nil { next.beginCoinToss() }
    next.start()
    try save(next)
    scene.engine = next
    paused = false
    scene.suspended = false
    scene.resetRallyPresentation()
    snapshot = scene.engine
    scene.resetClock()
    scene.configureMotion()
  }
  func pause() {
    paused = true
    scene.suspended = true
    scene.resetClock()
    Immersion.shared.stop()
  }
  func resume() {
    paused = false
    scene.suspended = false
    scene.resetClock()
    scene.configureMotion()
  }
  func choose(_ side: Int, _ kind: ShotKind) {
    scene.engine.choose(side, kind)
    snapshot = scene.engine
  }
}
@MainActor final class TennisScene: SKScene {
  var engine: PracticeEngine
  var interactiveRally = true
  var announcesScores = false
  private var announcedPoint: UUID?
  weak var stadium: CourtReplayView?
  private static let entranceDuration = 1.45
  private var entrance: Double = 0
  var isIntroducingCourt: Bool { !reduceMotion && entrance < Self.entranceDuration }
  private var cameraPlayerX: Float = 4.115
  private var visualAids = CourtVisualAids()
  var matchCamera = MatchViewpoint(rawValue:UserDefaults.standard.string(forKey:"matchViewpoint") ?? "") ?? .baseline
  private var aimPreview: (cue: ShotDirection, epoch: Int?)?
  var controlledSide: Int?
  var spectating = false
  private var spectatorCheer: String?
  var perspectiveSide = 0
  var isReplica = false
  var onCupInput: ((CupInput) -> Void)?
  var onCupFrame: ((PracticeEngine) -> Void)?
  private var networkPublishAt = 0.0
  private var replicaTransition: CupFrameTransition?
  private var spectatorFrames: [PracticeEngine] = []
  private var spectatorDelay = 0.18
  private var spectatorInterval = 0.0
  private var spectatorIdle = 0.0
  private var lastHostTime: Double?
  private var freshSnapshot = false
  var publish: ((PracticeEngine) -> Void)?
  var publishCoachMiss: ((CoachMiss?) -> Void)?
  private var missPresentation = CoachMissPresentation()
  private let missedOpportunityRing = SKShapeNode(ellipseOf: CGSize(width: 43, height: 15))
  private let courtReaction = CourtReaction()
  let introduction = EntranceClock()
  private var tossAnnouncer = TossAnnouncer()
  private var tossSession: UUID?
  private var announcedOpeningGame: Int?
  var suspended = false
  private let world = SKNode(), marks = SKNode(), dynamic = SKNode()
  private var actors: [PlayerFigure] = []
  private(set) var performance: CourtPerformance
  private var pointWalk: (id: UUID, start: Double, origins: [Vec], formation: PracticeEngine)?
  private var readyMotions = [AthleteMotion(), AthleteMotion()]
  private var lastReadySample = 0.0
  private var preparingNextPoint: Bool { engine.phase == .point && pointWalk?.id == engine.feedback.id }
  func beginPointWalk() {
    guard engine.phase == .point, pointWalk?.id != engine.feedback.id else { return }
    var next = engine
    next.start(random: { 0.5 })
    // Sample a neutral receiving stance at the new footprints without running the next serve.
    next.servePreparation = nil
    next.phase = .live
    pointWalk = (engine.feedback.id, animationTime, engine.players.map(\.pos), next)
    readyMotions = [AthleteMotion(), AthleteMotion()]
    lastReadySample = animationTime
  }

  private func betweenPoints(_ frame: RallyFrame) -> RallyFrame {
    guard let walk = pointWalk, engine.phase == .point, walk.id == engine.feedback.id else { return frame }
    let t = min(PointResolution.readyDuration,animationTime-walk.start)
    let dt = min(0.1,max(0,animationTime-lastReadySample))
    lastReadySample = animationTime
    var formation = walk.formation
    formation.time += t
    for side in readyMotions.indices { readyMotions[side].model = formation.athleteModel(side) }
    let score = engine.scoring
    let exchange = score.format == .tiebreak ? score.points.reduce(0,+).isMultiple(of:6)
      : score.lastAward == .game && !score.games.reduce(0,+).isMultiple(of:2)
    func player(_ side: Int, _ initial: AthletePose) -> AthletePose {
      var from = walk.origins[side]
      let to = formation.players[side].pos
      var destination = to
      let longWalk = exchange || from.distance(to:to) > 3.2
      if longWalk {
        // Show departure around the net post, then cut to the new end
        // with the player walking into the next service formation.
        if t < 0.85 {
          if exchange { destination = Vec(x:side == 0 ? -1.4 : 9.6,y:PracticeEngine.net) }
        } else {
          let arrival = exchange ? Vec(x:to.x+(side == 0 ? -1.35 : 1.35),y:to.y) : from
          let scale = min(1,1.35/max(0.001,arrival.distance(to:to)))
          from = Vec(x:to.x+(arrival.x-to.x)*scale,y:to.y+(arrival.y-to.y)*scale)
        }
      }
      let distance = from.distance(to:destination)
      let arriving = longWalk && t >= 0.85
      let duration = longWalk && !arriving ? CourtWalk.duration(distance)
        : min(arriving ? 1.55 : 2.35, CourtWalk.duration(distance))
      let elapsed = arriving ? t-0.85 : t
      let fraction = CourtWalk.travel(at:elapsed,duration:duration)
      let root = from.world()+(destination.world()-from.world())*Float(fraction)
      let yaw = Float(atan2(from.x-destination.x,from.y-destination.y))
      var pose = CourtWalk.pose(distance:Float(distance*fraction),total:Float(distance),
        travelYaw:yaw,side:side,at:root,womenStride:formation.athleteModel(side).isWoman) { _ in yaw }
      pose.applyBreeze(at:engine.time+t,position:root.courtPosition,side:side,venue:engine.settings.matchVenue,reduceMotion:reduceMotion)
      let arrival = (arriving ? 0.85 : 0) + duration
      let standing = t - arrival
      if standing >= 0 {
        let beat = max(0,standing-0.20-Double(side)*0.09)
        if standing >= 0.20+Double(side)*0.09 {
          formation.splitStarted[side] = formation.time-beat.truncatingRemainder(dividingBy:0.58)
        }
        let ready = readyMotions[side].sample(game:formation,side:side,hit:false,dt:dt,reduceMotion:reduceMotion)
        pose = pose.blended(to:ready,by:Float(min(1,standing/0.20)))
      }
      return initial.blended(to:pose,by:Float(min(1,t/0.22)))
    }
    return RallyFrame(near:player(0,frame.near),far:player(1,frame.far),ball:frame.ball)
  }
  private var animationTime = 0.0
  private let ballNode = SKShapeNode(circleOfRadius: 4),
    shadow = SKShapeNode(ellipseOf: CGSize(width: 9, height: 4))
  private let contactRings = (0..<2).map { _ in SKShapeNode(circleOfRadius: 13) }
  private let movementRings = (0..<2).map { _ in (0..<5).map { _ in SKShapeNode() } }
  private let splitRings = (0..<2).map { _ in SKShapeNode(ellipseOf: CGSize(width: 32, height: 12)) }
  private let targetRing = SKShapeNode(circleOfRadius: 8)
  private let serveRing = SKShapeNode(circleOfRadius: 12)
  private let servePath = SKShapeNode()
  private let faultRing = SKShapeNode(circleOfRadius: 12)
  private struct ServeTouch {
    let start: CGPoint
    let startCourt: Vec
    let initialTarget: Vec
    let relative: Bool
    var dragging = false
    let tossID: UUID?
    let canPlace: Bool
    var swing: Vec?
  }
  private var serveTouches: [UITouch: ServeTouch] = [:]
  private var affirmationTouches: [UITouch: CGPoint] = [:]
  private let approachPath = SKShapeNode(), openCourt = SKShapeNode()
  private let swingLabel = SKLabelNode(fontNamed: "AvenirNext-DemiBold")
  private let openLabel = SKLabelNode(fontNamed: "AvenirNext-DemiBold")
  private var swipeCoach = SwipeCoach()
  private let swipeHand = SKSpriteNode()
  private let swipeTouch = SKShapeNode(circleOfRadius: 6)
  private let demoGesturePath = SKShapeNode()
  private let shotLine = SKSpriteNode()
  private var ribbonMotion = ShotRibbonMotion()
  private var shotDirection: ShotDirection?
  private let trail = SKShapeNode()
  private var trails: [CourtPoint3D] = []
  private var frameClock = CourtFrameClock()
  private var ovationStartedAt: TimeInterval?
  private var accumulator = 0.0, publishAt = 0.0
  private var touchGestures: [UITouch: PracticeGesture] = [:]
  private var keyboardMoving = [false, false]
  private var heldShotButtons = [Set<Int>(), Set<Int>()]
  var reduceMotion = false
  init(settings: PracticeSettings) {
    engine = PracticeEngine(settings: settings)
    performance = CourtPerformance(game: engine)
    super.init(size: CGSize(width: 390, height: 520))
    scaleMode = .resizeFill
  }
  required init?(coder: NSCoder) { fatalError("Use init(settings:)") }
  func resetClock() {
    frameClock.reset()
    ovationStartedAt = nil
    accumulator = 0
    touchGestures.removeAll()
    serveTouches.removeAll()
    affirmationTouches.removeAll()
    aimPreview = nil
    shotDirection = nil
    shotLine.isHidden = true
    keyboardMoving = [false, false]
    heldShotButtons = [Set<Int>(), Set<Int>()]
  }
  func configureMotion() {
    if UserDefaults.standard.bool(forKey: "tilt") && !engine.settings.local {
      Immersion.shared.startMotion()
    }
  }
  override func didMove(to view: SKView) {
    view.isMultipleTouchEnabled = true
    backgroundColor = stadium == nil ? UIColor(red: 0.10, green: 0.22, blue: 0.17, alpha: 1) : .clear
    if world.parent == nil {
      addChild(world)
      world.addChild(marks)
      world.addChild(dynamic)
      setupActors()
    }
    Immersion.shared.prepareCourtFeedback(in:view)
    drawCourt()
    performance.update(game: engine, dt: 0, reduceMotion: reduceMotion)
    render()
  }
  override func didChangeSize(_ oldSize: CGSize) {
    if world.parent != nil {
      drawCourt()
      render()
    }
  }
  // Perspective projection keeps far court smaller while retaining exact inverse touch mapping.
  func project(_ p: Vec) -> CGPoint {
    if let stadium, let screen = stadium.project(p.world()) {
      return CGPoint(x: screen.x, y: size.height-screen.y)
    }
    let p = CupPerspective.court(p, side: perspectiveSide)
    let t = (p.y + 3) / 29.77
    let width = size.width * (0.64 + 0.24 * t)
    return CGPoint(
      x: size.width / 2 + (p.x - 4.115) / 10.97 * width,
      y: size.height - 52 - max(1, size.height - 90) * t)
  }
  func unproject(_ p: CGPoint) -> Vec {
    if let stadium, let ray = stadium.ray(through:CGPoint(x:p.x,y:size.height-p.y)), abs(ray.direction.y) > 0.001 {
      let ground = ray.origin - ray.direction * (ray.origin.y / ray.direction.y)
      return Vec(x:Double(ground.x),y:Double(ground.z))
    }
    let t = (size.height - 52 - p.y) / max(1, size.height - 90)
    let width = size.width * (0.64 + 0.24 * t)
    return CupPerspective.court(Vec(x: (p.x - size.width / 2) / width * 10.97 + 4.115, y: t * 29.77 - 3), side: perspectiveSide)
  }
  private func polygon(_ values: [Vec], fill: UIColor, stroke: UIColor = .clear, width: CGFloat = 1)
    -> SKShapeNode
  {
    let p = CGMutablePath()
    p.addLines(between: values.map(project))
    p.closeSubpath()
    let node = SKShapeNode(path: p)
    node.fillColor = fill
    node.strokeColor = stroke
    node.lineWidth = width
    return node
  }
  private func line(_ a: Vec, _ b: Vec, width: CGFloat = 1.2, color: UIColor = .white)
    -> SKShapeNode
  {
    let p = CGMutablePath()
    p.move(to: project(a))
    p.addLine(to: project(b))
    let node = SKShapeNode(path: p)
    node.strokeColor = color
    node.lineWidth = width
    return node
  }
  private func drawCourt() {
    marks.removeAllChildren()
    if stadium != nil { return }
    let surface = engine.settings.surface
    let color =
      surface == .clay
      ? UIColor(red: 0.68, green: 0.34, blue: 0.23, alpha: 1)
      : surface == .hard
        ? UIColor(red: 0.23, green: 0.43, blue: 0.56, alpha: 1)
        : UIColor(red: 0.32, green: 0.48, blue: 0.34, alpha: 1)
    marks.addChild(
      polygon(
        [Vec(x: -1.37, y: 0), Vec(x: 9.6, y: 0), Vec(x: 9.6, y: 23.77), Vec(x: -1.37, y: 23.77)],
        fill: color, stroke: .white.withAlphaComponent(0.8)))
    for i in 0..<8 where i % 2 == 0 {
      let y = Double(i) * 23.77 / 8
      marks.addChild(
        polygon(
          [
            Vec(x: -1.37, y: y), Vec(x: 9.6, y: y), Vec(x: 9.6, y: y + 23.77 / 8),
            Vec(x: -1.37, y: y + 23.77 / 8),
          ], fill: .white.withAlphaComponent(0.035)))
    }
    for x in [0.0, 8.23] { marks.addChild(line(Vec(x: x, y: 0), Vec(x: x, y: 23.77))) }
    for y in [5.485, 18.285] { marks.addChild(line(Vec(x: 0, y: y), Vec(x: 8.23, y: y))) }
    marks.addChild(line(Vec(x: 4.115, y: 5.485), Vec(x: 4.115, y: 18.285)))
    for y in [0.0, 23.77] {
      marks.addChild(line(Vec(x: 4.115, y: y), Vec(x: 4.115, y: y + (y == 0 ? 0.35 : -0.35))))
    }
    if visualAids.yellow {
      for x in [0.0, 7.38] {
        marks.addChild(
          polygon(
            [
              Vec(x: x, y: 0), Vec(x: x + 0.85, y: 0), Vec(x: x + 0.85, y: 23.77),
              Vec(x: x, y: 23.77),
            ], fill: .systemOrange.withAlphaComponent(0.10)))
      }
    }
    let left = CourtNet.posts.lowerBound, right = CourtNet.posts.upperBound
    func meshPoint(_ x: Double, upper: Bool) -> CGPoint {
      let base = project(Vec(x:x,y:PracticeEngine.net))
      return CGPoint(x:base.x,y:base.y+(upper ? CGFloat(13*CourtNet.height(at:x)/CourtNet.postHeight) : 0))
    }
    let meshPath = CGMutablePath(), bandPath = CGMutablePath()
    meshPath.move(to:meshPoint(left,upper:false))
    meshPath.addLine(to:meshPoint(right,upper:false))
    bandPath.move(to:meshPoint(right,upper:true))
    for tick in (0...24).reversed() {
      let x = left+(right-left)*Double(tick)/24
      meshPath.addLine(to:meshPoint(x,upper:true))
      bandPath.addLine(to:meshPoint(x,upper:true))
      let thread = CGMutablePath()
      thread.move(to:meshPoint(x,upper:false)); thread.addLine(to:meshPoint(x,upper:true))
      let meshLine = SKShapeNode(path:thread)
      meshLine.strokeColor = .white.withAlphaComponent(0.20)
      meshLine.lineWidth = 0.5
      marks.addChild(meshLine)
    }
    meshPath.closeSubpath()
    let mesh = SKShapeNode(path:meshPath)
    mesh.fillColor = .black.withAlphaComponent(0.3)
    mesh.strokeColor = .white.withAlphaComponent(0.5)
    marks.addChild(mesh)
    let band = SKShapeNode(path:bandPath)
    band.strokeColor = .white
    band.lineWidth = 2.5
    marks.addChild(band)
    let strap = CGMutablePath()
    strap.move(to:meshPoint(CourtNet.middle,upper:false))
    strap.addLine(to:meshPoint(CourtNet.middle,upper:true))
    let center = SKShapeNode(path:strap)
    center.strokeColor = .white
    center.lineWidth = 2
    marks.addChild(center)
    for (text, y) in [
      (surface.rawValue.uppercased() + " COURT", 26.0)
    ] {
      let label = SKLabelNode(fontNamed: "AvenirNext-Medium")
      label.text = text
      label.fontSize = 8
      label.fontColor = .white.withAlphaComponent(0.55)
      label.position = project(Vec(x: 4.115, y: y))
      marks.addChild(label)
    }
  }
  private func setupActors() {
    for side in 0...1 {
      let athlete = PlayerFigure(courtSide: side)
      actors.append(athlete)
      dynamic.addChild(athlete)
    }
    func addRing(_ ring: SKShapeNode, color: UIColor) {
      ring.strokeColor = color
      ring.lineWidth = 1.4
      ring.fillColor = color.withAlphaComponent(0.06)
      dynamic.addChild(ring)
    }
    for ring in contactRings { addRing(ring, color: .systemYellow) }
    for ring in movementRings.flatMap({ $0 }) {
      addRing(ring,color:.white)
      ring.isHidden = true
      ring.zPosition = 7
    }
    for ring in splitRings {
      addRing(ring, color: .white)
      ring.zPosition = 18
      ring.isHidden = true
    }
    addRing(missedOpportunityRing, color: .systemRed)
    missedOpportunityRing.lineWidth = 2
    missedOpportunityRing.fillColor = .systemRed.withAlphaComponent(0.12)
    missedOpportunityRing.zPosition = 19
    missedOpportunityRing.isHidden = true
    addRing(targetRing, color: .systemOrange)
    addRing(serveRing, color: .systemCyan)
    addRing(faultRing, color: .systemRed)
    faultRing.lineWidth = 2.5
    faultRing.fillColor = .systemRed.withAlphaComponent(0.12)
    faultRing.zPosition = 98
    faultRing.isHidden = true
    serveRing.lineWidth = 2.2
    serveRing.fillColor = .systemBlue.withAlphaComponent(0.22)
    serveRing.zPosition = 8
    servePath.strokeColor = .systemCyan.withAlphaComponent(0.45)
    servePath.lineWidth = 1.2
    servePath.zPosition = 4
    dynamic.addChild(servePath)
    approachPath.strokeColor = .systemYellow.withAlphaComponent(0.65)
    approachPath.lineWidth = 2
    approachPath.zPosition = 5
    openCourt.fillColor = .systemYellow.withAlphaComponent(0.08)
    openCourt.strokeColor = .systemYellow.withAlphaComponent(0.35)
    openCourt.lineWidth = 1
    openCourt.zPosition = 1
    dynamic.addChild(approachPath)
    dynamic.addChild(openCourt)
    for label in [openLabel, swingLabel] {
      label.fontSize = 9
      label.zPosition = 6
      dynamic.addChild(label)
    }
    swingLabel.fontSize = 14
    swingLabel.zPosition = 140
    swingLabel.text = "Swipe to hit"
    swingLabel.fontColor = .white
    openLabel.text = "OPEN"
    openLabel.fontColor = .systemYellow.withAlphaComponent(0.8)
    shotLine.texture = Self.shotRibbonTexture()
    shotLine.anchorPoint = CGPoint(x: 0, y: 0.5)
    shotLine.zPosition = 35
    shotLine.isHidden = true
    dynamic.addChild(shotLine)
    trail.strokeColor = UIColor(red: 0.86, green: 0.93, blue: 0.46, alpha: 0.5)
    trail.lineWidth = 2
    dynamic.addChild(trail)
    shadow.fillColor = .black.withAlphaComponent(0.3)
    shadow.strokeColor = .clear
    dynamic.addChild(shadow)
    ballNode.fillColor = UIColor(red: 0.88, green: 0.96, blue: 0.39, alpha: 1)
    ballNode.strokeColor = .white
    ballNode.lineWidth = 0.6
    ballNode.glowWidth = 1
    ballNode.zPosition = 100
    dynamic.addChild(ballNode)
    if let hand = UIImage(systemName: "hand.point.up.fill",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 46, weight: .regular))?
      .withTintColor(.white, renderingMode: .alwaysOriginal) {
      // SpriteKit reads the underlying symbol pixels; bake UIKit's white tint into the texture.
      let rendered = UIGraphicsImageRenderer(size: hand.size).image { _ in hand.draw(at: .zero) }
      swipeHand.texture = SKTexture(image: rendered)
      swipeHand.size = CGSize(width: 44 * hand.size.width / hand.size.height, height: 44)
    }
    swipeHand.anchorPoint = CGPoint(x: 0.38, y: 1)
    swipeHand.color = .white
    swipeHand.colorBlendFactor = 0
    swipeHand.zPosition = 140
    swipeHand.isHidden = true
    swipeTouch.strokeColor = .white.withAlphaComponent(0.5)
    swipeTouch.fillColor = .white.withAlphaComponent(0.08)
    swipeTouch.lineWidth = 1
    swipeTouch.zPosition = 139
    swipeTouch.isHidden = true
    dynamic.addChild(swipeTouch)
    dynamic.addChild(swipeHand)
    demoGesturePath.strokeColor = .white.withAlphaComponent(0.55)
    demoGesturePath.lineWidth = 2
    demoGesturePath.zPosition = 138
    demoGesturePath.isHidden = true
    dynamic.addChild(demoGesturePath)
  }
  override func update(_ currentTime: TimeInterval) {
    guard !suspended else {
      if engine.isResolvingPoint && (engine.presentsNetOvation || engine.pointResolution?.longRally == true) {
        Immersion.shared.updateOvation(at:engine.arenaOvationTime,playing:false,longRally:engine.pointResolution?.longRally == true)
      }
      ovationStartedAt = nil
      frameClock.reset()
      return
    }
    let dt = frameClock.advance(to:currentTime)
    if engine.phase != .ready && entrance < Self.entranceDuration {
      entrance += dt
      // Give a new solo match its establishing shot before the first serve clock runs.
      if !reduceMotion && engine.phase == .serving && engine.demo == nil && controlledSide == nil && onCupFrame == nil {
        // Advance the camera independently while the service clock is held.
        animationTime += dt
        render()
        return
      }
    }
    let now = ProcessInfo.processInfo.systemUptime
    for (touch, gesture) in touchGestures where gesture.needsHoldSample(at: now) {
      applyTouch(touch, sampleTime: now)
    }
    let oldInventory = engine.inventory
    let oldPhase = engine.phase
    let showedGauges = engine.displayedServeGauges != nil
    let oldResultVisible = engine.showsPointResult
    let oldBounce = engine.bounceSerial
    var racketContact = false
    if isReplica {
      if spectating { advanceSpectatorFrames(dt) }
      if engine.needsSimulation || freshSnapshot { accumulator += dt }
      while accumulator >= PointReplay.tick {
        let advanced = replicaTransition?.advance(PointReplay.tick,game:&engine) ?? false
        if advanced || freshSnapshot {
          performance.update(game: engine, dt: PointReplay.tick, reduceMotion: reduceMotion)
          freshSnapshot = false
        }
        accumulator -= PointReplay.tick
      }
    } else if engine.presentsNetOvation, engine.isResolvingPoint, let resolution = engine.pointResolution {
      // The point is already scored. Sample the stadium shot on its own clock
      // so a dropped render frame never prolongs the celebration.
      let start = ovationStartedAt ?? (currentTime-resolution.elapsed)
      ovationStartedAt = start
      let elapsed = min(resolution.duration,max(resolution.elapsed,currentTime-start))
      let advance = elapsed-resolution.elapsed
      engine.time += advance
      engine.stepPointResolution(advance)
      performance.update(game:engine,dt:advance,reduceMotion:reduceMotion)
      accumulator = 0
    } else if engine.needsSimulation {
      ovationStartedAt = nil
      accumulator += dt
      while accumulator >= 1 / 120 {
        if controlledSide == nil && engine.acceptsCourtMovement && engine.demo?.demonstration != true { applyInputs() }
        let previousBounce = engine.bounceSerial
        engine.step(PointReplay.tick, interactiveRally: interactiveRally)
        if performance.update(game: engine, dt: PointReplay.tick, reduceMotion: reduceMotion) {
          racketContact = true
          if let flight = engine.flight { playRacketContact(flight) }
          trails.removeAll(keepingCapacity:true)
          if let strike = engine.flight?.launchPoint { trails.append(strike) }
        } else if !reduceMotion && previousBounce != engine.bounceSerial, let flight = engine.flight {
          trails.append(engine.secondOutBounce?.world() ?? flight.worldBall(at:0.8))
        }
        accumulator -= 1 / 120
      }
    }
    if !isReplica, ovationStartedAt == nil, engine.presentsNetOvation, let resolution = engine.pointResolution {
      ovationStartedAt = currentTime-resolution.elapsed
    }
    cameraPlayerX += (Float(engine.players[perspectiveSide].pos.x)-cameraPlayerX)*Float(1-exp(-dt*2.5))
    animationTime += dt
    if engine.presentsNetOvation || engine.pointResolution?.longRally == true {
      Immersion.shared.updateOvation(at:engine.arenaOvationTime,playing:true,longRally:engine.pointResolution?.longRally == true)
    }
    let oldMiss = missPresentation.current
    missPresentation.update(coach: engine.coach, delta: dt)
    if oldMiss != missPresentation.current { publishCoachMiss?(missPresentation.current) }
    visualAids = CourtVisualAids(showAll: engine.demo != nil)
    let hint = controlledSide == nil ? engine.movementGuide(0).flatMap { $0.kind == .receive ? $0 : nil } : nil
    swipeCoach.update(guide:hint.flatMap { visualAids.shows($0.kind) ? $0 : nil }, delta:dt)
    if !racketContact && engine.bounceSerial != oldBounce { Immersion.shared.hit(bounce: true, x: engine.ball.x, in:view) }
    if !isReplica { soundLineCall(from:oldPhase,to:engine) }
    if !isReplica, oldPhase == .live, (engine.phase == .point || engine.phase == .finished), engine.demo == nil, !engine.presentsNetOvation, engine.pointResolution?.longRally != true, engine.pointResolution?.highlightOvation != true {
      Immersion.shared.applaudPoint()
    }
    if oldPhase.isPlaying && !engine.phase.isPlaying {
      Immersion.shared.finishRally()
    }
    announceOpening(engine)
    if !oldResultVisible { announcePointIfVisible(engine) }
    if oldPhase == .serveFault && engine.phase == .serving { configureMotion(); trails.removeAll() }
    render()
    if !isReplica, (engine.needsSimulation && currentTime - networkPublishAt >= 0.05)
      || racketContact || oldPhase != engine.phase || oldResultVisible != engine.showsPointResult {
      networkPublishAt = currentTime
      onCupFrame?(engine)
    }
    if currentTime - publishAt > 0.1 || oldInventory != engine.inventory || oldPhase != engine.phase
      || oldResultVisible != engine.showsPointResult || showedGauges != (engine.displayedServeGauges != nil) {
      publishAt = currentTime
      publish?(engine)
    }
  }
  private func applyInputs() {
    let controllers = GCController.controllers()
    for side in 0...(engine.settings.local ? 1 : 0) {
      var shotButtons = Set<Int>()
      if engine.phase == .serving && engine.scoring.server == side { continue }
      let gain = engine.quickNetFeet(side) ? 1.8 : 1.0
      let reach = 1.8 * gain
      if controllers.indices.contains(side), let pad = controllers[side].extendedGamepad {
        let x = Double(pad.leftThumbstick.xAxis.value)
        let y = -Double(pad.leftThumbstick.yAxis.value)
        if (abs(x) + abs(y)) * gain > 0.15 {
          engine.steer(
            side,
            to:
              Vec(x: engine.players[side].pos.x + x * reach, y: engine.players[side].pos.y + y * reach))
        }
        let pressed = [
          pad.buttonA.isPressed, pad.buttonB.isPressed, pad.buttonX.isPressed,
          pad.buttonY.isPressed,
        ]
        for i in pressed.indices where pressed[i] { shotButtons.insert(i) }
      } else if side == 0 && !engine.settings.local && UserDefaults.standard.bool(forKey: "tilt") {
        let t = Immersion.shared.tilt
        if t.length * gain > 0.12 {
          engine.steerWithTilt(t, side: side, reach: reach)
        }
      }
      if let keyboard = GCKeyboard.coalesced?.keyboardInput {
        let movement: [GCKeyCode] =
          side == 0
          ? [.keyA, .keyD, .keyW, .keyS] : [.leftArrow, .rightArrow, .upArrow, .downArrow]
        let pressed = movement.map { keyboard.button(forKeyCode: $0)?.isPressed == true }
        let dx = (pressed[1] ? 1.0 : 0) - (pressed[0] ? 1.0 : 0)
        let dy = (pressed[3] ? 1.0 : 0) - (pressed[2] ? 1.0 : 0)
        if dx != 0 || dy != 0 {
          engine.steer(
            side,
            to:
              Vec(
                x: engine.players[side].pos.x + dx * reach, y: engine.players[side].pos.y + dy * reach))
          keyboardMoving[side] = true
        } else if keyboardMoving[side] {
          if engine.committedRun(side) == nil { engine.players[side].destination = engine.players[side].pos }
          keyboardMoving[side] = false
        }
        let shots: [GCKeyCode] =
          side == 0 ? [.keyZ, .keyX, .keyC, .keyV] : [.one, .two, .three, .four]
        for (index, key) in shots.enumerated()
        where keyboard.button(forKeyCode: key)?.isPressed == true { shotButtons.insert(index) }
      }
      if engine.canChooseShot(side), let index = shotButtons.subtracting(heldShotButtons[side]).max() {
        engine.choose(side, ShotKind.allCases[index])
      }
      heldShotButtons[side] = shotButtons
    }
  }
  func restorePresentation() {
    entrance = engine.phase == .ready ? 0 : Self.entranceDuration
    resetRallyPresentation()
    missPresentation.restore(from: engine.coach)
  }

  func announceToss(_ face: CoinFace?) {
    prepareTossAudio(for:engine)
    guard let toss = engine.openingToss, let cue = tossAnnouncer.call(for:toss,revealing:face) else { return }
    Immersion.shared.announce(cue, official:engine.matchOfficial.voice)
  }

  private func prepareTossAudio(for game: PracticeEngine) {
    guard tossSession != game.coach.sessionID else { return }
    tossSession = game.coach.sessionID
    tossAnnouncer = TossAnnouncer()
    announcedOpeningGame = nil
  }

  private var skippedOpening: UUID?

  private func announceOpening(_ game: PracticeEngine) {
    prepareTossAudio(for:game)
    guard !spectating, game.demo == nil else { return }
    if game.matchToss?.skipped == true, skippedOpening != game.coach.sessionID {
      skippedOpening = game.coach.sessionID
      Immersion.shared.skipTossAudio()
    }
    let games = game.scoring.games.reduce(0,+)
    let atLoveAll = game.scoring.points == [0, 0]
    let firstServe = game.phase == .serving && games == 0 && atLoveAll
    if game.phase == .ready || firstServe, tossAnnouncer.finish(game.matchToss) {
      Immersion.shared.announceWelcome(for:game.coach.sessionID)
    }
    guard announcesScores, Immersion.shared.scoreVoiceEnabled, atLoveAll, game.phase == .serving else { return }
    guard announcedOpeningGame != games else { return }
    announcedOpeningGame = games
    if games == 0 && game.matchOfficial.voice == .man { Immersion.shared.announceMatchOpening("match-open-love-all") }
    else { Immersion.shared.announce(.loveAll) }
  }

  private func soundLineCall(from phase: PracticePhase, to game: PracticeEngine) {
    if let call = RefereeCall.lineCall(from:phase,to:game) { Immersion.shared.announce(call,official:game.matchOfficial.voice) }
  }

  private func announcePointIfVisible(_ game: PracticeEngine) {
    guard game.showsPointResult, announcedPoint != game.feedback.id else { return }
    announcedPoint = game.feedback.id
    if !spectating { Immersion.shared.point() }
    if announcesScores { Immersion.shared.announceScore(game, localSide: controlledSide ?? 0) }
  }

  func resetCupPlayback() {
    spectatorFrames.removeAll()
    spectatorDelay = 0.18
    spectatorInterval = 0
    spectatorIdle = 0
    replicaTransition = nil
    lastHostTime = nil
    accumulator = 0
  }

  func resetForNetworkPoint() {
    touchGestures.removeAll()
    serveTouches.removeAll()
    resetRallyPresentation()
    resetClock()
  }

  func queueSpectatorFrame(_ value: PracticeEngine) {
    if spectatorFrames.count >= 18 { spectatorFrames.removeFirst(spectatorFrames.count - 17) }
    spectatorFrames.append(value)
  }

  private func advanceSpectatorFrames(_ dt: Double) {
    guard !spectatorFrames.isEmpty else {
      spectatorInterval = max(0, spectatorInterval - dt)
      spectatorIdle += dt
      if spectatorIdle > 0.12 { spectatorDelay = 0.18 }
      return
    }
    spectatorIdle = 0
    if spectatorDelay > 0 {
      spectatorDelay -= dt
      return
    }
    spectatorInterval -= dt
    // Show at least one render of each contact or phase during a packet burst.
    guard spectatorInterval <= 0 else { return }
    let previous = lastHostTime
    let sample = spectatorFrames.removeFirst()
    receiveCupSnapshot(sample)
    let interval = previous.map { clamp(sample.time - $0, 1.0 / 60, 0.13) } ?? 1.0 / 30
    spectatorInterval += interval
  }

  func receiveCupSnapshot(_ value: PracticeEngine) {
    let old = engine
    engine = value
    replicaTransition = CupFrameTransition(from:old,to:value,previousHostTime:lastHostTime)
    lastHostTime = value.time
    freshSnapshot = true
    replicaTransition?.advance(0,game:&engine)
    if old.phase.isPlaying && value.phase == .serving && value.servePreparation?.number == 1
      && old.contactSerial != value.contactSerial {
      resetForNetworkPoint()
    }
    if old.phase == .point && value.phase != .point || old.phase == .ready && value.phase != .ready
      || old.openingToss == nil && value.openingToss != nil {
      resetRallyPresentation()
    }
    soundLineCall(from:old.phase,to:value)
    announceOpening(value)
    if old.coach.sessionID == value.coach.sessionID { announcePointIfVisible(value) }
    if old.phase.isPlaying, (value.phase == .point || value.phase == .finished), value.demo == nil, !value.presentsNetOvation, value.pointResolution?.longRally != true, value.pointResolution?.highlightOvation != true {
      Immersion.shared.applaudPoint()
    }
    if old.contactSerial != value.contactSerial || !value.phase.isPlaying && !value.isResolvingPoint { trails.removeAll() }
    if old.contactSerial != value.contactSerial, let flight = value.flight {
      if old.coach.sessionID == value.coach.sessionID { playRacketContact(flight) }
    } else if old.bounceSerial != value.bounceSerial {
      Immersion.shared.hit(bounce:true,x:value.ball.x,in:view)
    }
    publish?(value)
  }

  private func playRacketContact(_ flight: BallFlight) {
    let localHit = !spectating && (flight.hitter == (controlledSide ?? 0) || (controlledSide == nil && engine.settings.local))
    Immersion.shared.hit(x: CupPerspective.court(flight.launchPosition, side: perspectiveSide).x,
      gain: flight.racketContactGain, blocked: flight.contactQuality == .stretched || flight.contactQuality == .diving,
      hapticIntensity: localHit ? flight.racketImpactIntensity : nil, in: view)
  }

  private func cupInput(_ input: CupInput, side: Int) {
    if let onCupInput { onCupInput(input) }
    else { input.apply(to: &engine, side: side) }
  }

  func returnFromReplay() {
    stadium?.finishReview()
    render()
  }

  func discardReplay() { performance.discardReplay() }

  func resetRallyPresentation() {

    Immersion.shared.endApplause()
    aimPreview = nil
    shotDirection = nil
    shotLine.isHidden = true
    swipeCoach.dismiss()
    actors.forEach { $0.reset() }
    trails.removeAll()
    performance = CourtPerformance(game: engine)
    performance.update(game: engine, dt: 0, reduceMotion: reduceMotion)
  }

  private func positionPlayers() {
    for i in 0...1 {
      let p = engine.players[i].pos
      actors[i].position = project(p)
      // Scale by actual court depth so approach shots keep their perspective.
      let depth = CupPerspective.court(p, side: perspectiveSide).y
      actors[i].setScale(0.82 + clamp(depth / PracticeEngine.length, 0, 1) * 0.18)
      actors[i].zPosition = 20 + depth
    }
  }

  private func projectWorld(_ point: CourtPoint3D) -> CGPoint {
    if let stadium, let screen = stadium.project(point) { return CGPoint(x:screen.x,y:size.height-screen.y) }
    let depth = clamp(CupPerspective.court(Vec(x: Double(point.x), y: Double(point.z)), side: perspectiveSide).y / PracticeEngine.length, 0, 1)
    let ground = project(Vec(x: Double(point.x), y: Double(point.z)))
    return CGPoint(x: ground.x, y: ground.y + CGFloat(point.y) * (0.82 + depth * 0.18) * 29)
  }

  func setCheer(_ text: String?) {
    spectatorCheer = text
    stadium?.showCheer(text, side: perspectiveSide)
  }

  private func render() {
    swingLabel.isHidden = true
    if !spectating, let flight = engine.flight, engine.promptsReturnSwipe,
       controlledSide == nil || controlledSide == 1 - flight.hitter {
      let p = projectWorld(engine.players[1 - flight.hitter].pos.world(height: 2.05))
      swingLabel.position = CGPoint(x: p.x, y: p.y + 5)
      swingLabel.isHidden = false
    }
    guard actors.count == 2 else { return }
    dynamic.isHidden = (spectating || engine.openingToss != nil || engine.presentsNetOvation) && stadium != nil
    let courtFrame = performance.frame.map(betweenPoints)
    if let stadium, !stadium.isReviewing, let frame = courtFrame {
      stadium.selectOfficial(engine.matchOfficial)
      if !spectating && introduction.pending(engine) {
        stadium.showFlyover(seconds:introduction.seconds,reduceMotion:reduceMotion,session:engine.coach.sessionID)
        return
      }
      stadium.showCoinToss(engine.openingToss, frame:frame,time:animationTime,
                           tossTime:introduction.tossSeconds(for:engine.coach.sessionID),reduceMotion:reduceMotion)
      if engine.openingToss != nil { return }
      let style: MatchViewpoint = spectating || engine.demo != nil || preparingNextPoint ? .wide : matchCamera
      stadium.updateCourtside(for:engine,reduceMotion:reduceMotion)
      stadium.showCheer(spectatorCheer, side: perspectiveSide)
      // Keep the finger and its target in a stable frame from the first
      // lesson frame. The rotating entrance still plays in matches.
      let intro = engine.demo == nil ? Float(StrokeAnimation.ease(entrance/Self.entranceDuration)) : 1
      stadium.liveCamera(side:perspectiveSide,intro:intro,
        player:engine.players[perspectiveSide].pos,trackedX:cameraPlayerX,ball:frame.ball,
        contact:engine.contactGuide(perspectiveSide),recovery:engine.outgoingMovementGuide(perspectiveSide)?.to,
        style:style,freeze:engine.phase.isPlaying && (!touchGestures.isEmpty || !serveTouches.isEmpty),reduceMotion:reduceMotion,time:animationTime,ovation:preparingNextPoint ? nil : engine.arenaOvationTime,
        longRally:engine.pointResolution?.longRally == true, trackingBall:engine.phase == .live,
        salutingWinner:engine.isResolvingPoint && !preparingNextPoint ? engine.pointResolution?.baselineWalk : nil, serving:engine.phase == .serving,
        receiving:!spectating && !preparingNextPoint && engine.demo == nil && engine.receivingServe(perspectiveSide),
        fromRight:engine.scoring.serveFromRight)
      stadium.draw(frame,angle:.neutral,reduceMotion:reduceMotion,powerBeat:nil,time:animationTime,live:true)
    } else { positionPlayers() }
    actors.forEach { $0.isHidden = stadium != nil }
    shadow.isHidden = stadium != nil; ballNode.isHidden = stadium != nil
    if courtReaction.parent == nil { dynamic.addChild(courtReaction) }
    let reaction = engine.isResolvingPoint ? engine.pointResolution?.reaction : nil
    if let reaction, reaction.affirmation != nil, !preparingNextPoint {
      let net = PracticeEngine.net, width = PracticeEngine.width
      let baseline = perspectiveSide == 0 ? PracticeEngine.length : 0
      let corners = [Vec(x: 0, y: net), Vec(x: width, y: net),
                     Vec(x: width, y: baseline), Vec(x: 0, y: baseline)].map(project)
      let area = CourtQuoteLayout.area(corners: corners, viewport: frame.insetBy(dx: 8, dy: 8))
      courtReaction.draw(reaction, in: area, elapsed: engine.pointResolution?.elapsed ?? 0, reduceMotion: reduceMotion)
    } else { courtReaction.isHidden = true }
    missedOpportunityRing.position = project(engine.players[0].pos)
    missedOpportunityRing.isHidden = missPresentation.ringProgress == nil
    if let progress = missPresentation.ringProgress {
      missedOpportunityRing.alpha = 0.9 * (1 - progress)
      missedOpportunityRing.setScale(reduceMotion ? 1 : 1 + progress * 0.12)
    }
    for i in 0...1 {
      if stadium == nil, let frame = courtFrame {
        actors[i].draw(pose: i == 0 ? frame.near : frame.far, project: projectWorld, in: self,
          frustration: i == 1 ? reaction?.frustration ?? 0 : 0,
          surprise: i == 1 && engine.flight?.power == .ace,
          trail: !reduceMotion && engine.flight?.hitter == i && (engine.flight?.elapsed ?? 1) < 0.18)
      }
      let progress = engine.splitProgress(i)
      splitRings[i].isHidden = progress == nil || !engine.phase.isPlaying
      splitRings[i].position = project(engine.players[i].pos)
      splitRings[i].strokeColor = engine.splitTimed[i] ? .systemMint : .white
      splitRings[i].alpha = 1 - (progress ?? 0) * 0.65
      splitRings[i].setScale(reduceMotion ? 1 : 1 + (progress ?? 0) * 0.35)
    }
    let ball = performance.frame?.ball ?? engine.worldBall
    let ground = project(Vec(x: Double(ball.x), y: Double(ball.z)))
    shadow.position = ground
    ballNode.position = projectWorld(ball)
    let lift = max(0, ballNode.position.y - ground.y)
    ballNode.setScale(1 + min(0.3, lift / 150))
    let showingFlight = engine.phase == .live || engine.isResolvingPoint
    if showingFlight && !reduceMotion && trails.last != ball {
      trails.append(ball)
      // Retain the complete fault path through its impact and rebound, until the result appears.
      let limit = engine.flight?.fault == nil ? 9 : 480
      if trails.count > limit { trails.removeFirst(trails.count - limit) }
    }
    let path = CGMutablePath()
    // A camera move changes every screen coordinate, even those sampled
    // earlier. A point behind the lens must also break the visible stroke.
    var connected = false
    for sample in trails where showingFlight && !reduceMotion {
      let point: CGPoint
      if let stadium {
        guard let pixel = stadium.project(sample) else { connected = false; continue }
        point = CGPoint(x:pixel.x,y:size.height-pixel.y)
      } else { point = projectWorld(sample) }
      if connected { path.addLine(to:point) } else { path.move(to:point) }
      connected = true
    }
    drawShotDirection()
    trail.path = path
    trail.isHidden = reduceMotion || !showingFlight
    faultRing.isHidden = engine.pointResolution?.showsMarker != true
    if let impact = engine.pointResolution?.impact {
      faultRing.position = projectWorld(impact.point.world(height: Float(impact.height)))
    }
    for side in 0...1 {
      // Each human sees one next-action guide: receive, then recover after contact.
      let golden = engine.showsGoldenContact(side)
      let chasingOut = engine.outBallChaseTarget(side) != nil
      let visible = chasingOut || (controlledSide == nil || controlledSide == side) && (engine.phase == .serving
        || (engine.acceptsCourtMovement && engine.flight != nil && (side == 0 || engine.settings.local)))
      let contact = engine.contactGuide(side)
      contactRings[side].strokeColor = golden
        ? UIColor(red: 1, green: 0.69, blue: 0.12, alpha: 1) : .yellow
      contactRings[side].lineWidth = golden ? 4.2 : 2
      contactRings[side].glowWidth = golden ? 2 : 0
      contactRings[side].alpha = golden && !reduceMotion ? 0.6 + 0.4 * (0.5 + 0.5 * sin(animationTime * 2 * .pi)) : 1
      contactRings[side].isHidden = !visualAids.yellow || !visible || contact == nil || engine.demo?.target != nil
      if let contact, visible { placeRing(contactRings[side], at: contact, radius: PracticeEngine.contactRadius) }
      drawMovementRings(side:side,visible:visible)
    }
    if let goal = engine.demo?.target, engine.phase == .serving {
      targetRing.isHidden = false
      let placed = engine.servePreparation.map {
        ServeLessonTarget.accepts(blue: $0.target, mint: goal)
      } == true
      targetRing.strokeColor = UIColor(red: 0.41, green: 1, blue: 0.76, alpha: 1)
      targetRing.fillColor = targetRing.strokeColor.withAlphaComponent(placed ? 0.42 : 0.09)
      targetRing.setScale(1)
      placeRing(targetRing, at: goal, radius: ServeLessonTarget.mintRadius)
    } else if let demo = engine.demo, demo.lesson == .recoverySplit, demo.stage == .rallyRecovery,
      demo.bounceWindowOpen, demo.result == nil, let landing = engine.flight?.landing {
      targetRing.fillColor = .clear
      placeRing(targetRing, at: landing, radius: 0.6)
      targetRing.strokeColor = .systemMint
      targetRing.setScale(1.4)
      targetRing.isHidden = false
    } else {
      let side = aimPreview?.cue.side ?? controlledSide ?? (engine.settings.local ? 1-(engine.flight?.hitter ?? 1) : 0)
      let preview = aimPreview.flatMap { $0.epoch == engine.shotGestureEpoch(side) ? $0.cue.landing : nil }
      let aim = preview ?? engine.players[side].aim
      targetRing.fillColor = .clear
      targetRing.strokeColor = .systemPurple
      targetRing.isHidden = !engine.canChooseShot(side) || aim == nil
      if let aim { targetRing.setScale(1); placeRing(targetRing, at: aim, radius: 0.60) }
    }
    let serveInFlight = engine.phase == .live && engine.flight?.serve == true && (engine.flight?.progress ?? 1) < 0.8
    serveRing.isHidden = !visualAids.blue || (engine.phase != .serving && !serveInFlight)
    if serveInFlight, let flight = engine.flight { placeRing(serveRing, at: flight.servePlacement ?? flight.serveAim ?? flight.landing, radius: ServeLessonTarget.blueRadius) }
    servePath.isHidden = !visualAids.blue || !visualAids.yellow || engine.phase != .serving || engine.servePreparation?.swingCommitted != true
    if engine.phase == .serving, let serve = engine.servePreparation {
      placeRing(serveRing, at: serve.target, radius: ServeLessonTarget.blueRadius)
      let teaching = engine.demo?.target != nil
      serveRing.alpha = teaching || serve.isTossing ? 1 : 0.85
      serveRing.fillColor = UIColor.systemBlue.withAlphaComponent(teaching ? 0.82 : 0.22)
      let line = CGMutablePath()
      line.move(to: project(serve.intendedLanding))
      if let receiver = engine.serveReceiveTarget(1 - serve.server) { line.addLine(to: project(receiver)) }
      servePath.path = line.copy(dashingWithPhase: 0, lengths: [4, 5])
    }
    if engine.settings.tournament && engine.settings.local,
      engine.phase == .serving, controlledSide != engine.scoring.server {
      // Do not expose the human server's private aim before contact.
      serveRing.isHidden = true
      servePath.isHidden = true
    }
    for ring in contactRings + [serveRing,targetRing] where !ring.isHidden {
      if ring.children.isEmpty {
        for scale in [1.34,1.72] {
          let halo = SKShapeNode(); halo.setScale(scale); halo.lineWidth = 0.9
          halo.alpha = scale < 1.5 ? 0.42 : 0.20; ring.addChild(halo)
        }
      }
      for case let halo as SKShapeNode in ring.children {
        halo.path = ring.path; halo.strokeColor = ring.strokeColor
      }
    }
    drawTacticalGuides()
    drawSwipeCoach()
  }

  /// Project two ground-plane radii so every ring lies flat even as the camera follows a rally.
  private func placeRing(_ ring: SKShapeNode, at point: Vec, radius: Double) {
    let center = project(point)
    let across = project(Vec(x: point.x + radius, y: point.y))
    let down = project(Vec(x: point.x, y: point.y + radius))
    var axes = CGAffineTransform(a: across.x-center.x, b: across.y-center.y,
                                 c: down.x-center.x, d: down.y-center.y, tx: 0, ty: 0)
    let maxRadius = min(size.width, size.height) * 0.30
    guard center.x.isFinite, center.y.isFinite,
      hypot(axes.a, axes.b) <= maxRadius, hypot(axes.c, axes.d) <= maxRadius else {
      ring.path = nil
      return
    }
    ring.position = center
    ring.path = CGPath(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2), transform: &axes)
  }

  private func drawMovementRings(side: Int, visible: Bool) {
    let rings = movementRings[side]
    guard visible, let guide = engine.outgoingMovementGuide(side), visualAids.shows(guide.kind) else {
      rings.forEach { $0.isHidden = true }
      return
    }
    let green = UIColor(red:0.71,green:0.96,blue:0.24,alpha:1)
    let color = guide.kind == .approach ? green : .white
    for (index, ring) in rings.enumerated() {
      ring.isHidden = false
      let layer = Double(index)
      let spread = reduceMotion ? 0 : (0.5+0.5*sin(animationTime*2.6-layer*0.48))
      let radius = 0.23+0.15*layer+spread*0.055*(layer/4)
      ring.strokeColor = color.withAlphaComponent(max(0.14,0.98-0.19*layer))
      ring.fillColor = index == 0 ? color.withAlphaComponent(0.22) : .clear
      ring.lineWidth = index == 0 ? 2.0 : 1.5
      placeRing(ring,at:guide.to,radius:radius)
    }
  }

  private func drawTacticalGuides() {
    let active =
      visualAids.yellow && engine.settings.allCourtTraining && !engine.settings.local
      && engine.phase == .live && engine.attacking[0] && engine.flight?.fault == nil
    openCourt.isHidden = !active
    openLabel.isHidden = !active
    let guide = engine.movementGuide(0).flatMap { $0.kind == .receive ? $0 : nil }
    let enabled = visualAids.yellow && guide != nil
    let forwardLine = guide.map { $0.to.y < $0.from.y - 0.15 } ?? false
    let showLine = !forwardLine || engine.demo != nil || engine.showsGoldenContact(0)
    approachPath.isHidden = !enabled || !showLine
    if active {
      let aim = CourtTactics.openCourt(side: 0, opponent: engine.players[1].pos, overhead: false)
      let left = aim.x < 4.115 ? 0.7 : 4.6
      let right = aim.x < 4.115 ? 3.63 : 7.53
      let region = CGMutablePath()
      region.addLines(
        between: [
          Vec(x: left, y: 1), Vec(x: right, y: 1),
          Vec(x: right, y: 6), Vec(x: left, y: 6),
        ].map(project))
      region.closeSubpath()
      openCourt.path = region
      openLabel.position = project(Vec(x: (left + right) / 2, y: 3.5))
    }
    if let guide, enabled {
      let from = project(guide.from)
      let to = project(guide.to)
      let path = CGMutablePath()
      path.move(to: from)
      path.addLine(to: to)
      let dx = to.x - from.x
      let dy = to.y - from.y
      let length = max(1, hypot(to.x - from.x, to.y - from.y))
      path.move(
        to: CGPoint(
          x: to.x - dx / length * 8 - dy / length * 4,
          y: to.y - dy / length * 8 + dx / length * 4))
      path.addLine(to: to)
      path.addLine(
        to: CGPoint(
          x: to.x - dx / length * 8 + dy / length * 4,
          y: to.y - dy / length * 8 - dx / length * 4))
      approachPath.path = path
    }
  }

  private func drawSwipeCoach() {
    if engine.demo != nil { drawDemoGesture(); return }
    demoGesturePath.isHidden = true
    guard engine.phase.isPlaying, let guide = swipeCoach.active, visualAids.shows(guide.kind) else {
      swipeHand.isHidden = true
      swipeTouch.isHidden = true
      return
    }
    let cycle = swipeCoach.elapsed.truncatingRemainder(dividingBy: 1.2) / 1.2
    let progress = reduceMotion ? 0.5 : StrokeAnimation.ease(clamp((cycle - 0.12) / 0.68, 0, 1))
    let from = project(guide.from)
    let to = project(guide.to)
    let distance = max(1, hypot(to.x - from.x, to.y - from.y))
    // Demonstrate a short directional swipe, not a drag across the whole display.
    let travel = min(distance, 72)
    let point = CGPoint(
        x: from.x + (to.x - from.x) / distance * travel * progress,
        y: from.y + (to.y - from.y) / distance * travel * progress)
    swipeHand.position = point
    swipeTouch.position = point
    swipeHand.alpha = 0.58 * min(1, max(0, (swipeCoach.duration - swipeCoach.elapsed) / 0.2))
    swipeTouch.alpha = swipeHand.alpha * 0.65
    swipeHand.isHidden = false
    swipeTouch.isHidden = false
  }
  private func drawDemoGesture() {
    swipeHand.isHidden = true
    swipeTouch.isHidden = true
    demoGesturePath.isHidden = true
    guard let demo = engine.demo, demo.result == nil, engine.phase.isPlaying else { return }
    let cycle = demo.stageTime.truncatingRemainder(dividingBy: 1.6) / 1.6
    var progress = reduceMotion ? 0.55 : StrokeAnimation.ease(clamp((cycle - 0.1) / 0.7, 0, 1))
    let player = project(engine.players[0].pos)
    var from = player, to = player
    var tap = false, circle = false
    var dragPoint: CGPoint?
    if engine.phase == .serving, let goal = demo.target, let serve = engine.servePreparation {
      guard visualAids.blue else { return }
      if serve.acceptsSwing {
        let blue = project(serve.target)
        let distance = max(1, hypot(blue.x - from.x, blue.y - from.y))
        to = CGPoint(x: from.x + 56 * (blue.x - from.x) / distance,
                     y: from.y + 56 * (blue.y - from.y) / distance)
        if demo.demonstration && !reduceMotion {
          progress = clamp((demo.stageTime - ServeLessonTarget.swingStart) / ServeLessonTarget.swingDuration, 0, 1)
        }
      } else if serve.pickedBlue {
        return
      } else if demo.demonstration, let initial = demo.initialBlue {
        from = project(initial)
        to = project(goal)
        // Project the actual blue center on every frame. Interpolating the
        // screen endpoints separately can drift from the ring in perspective.
        dragPoint = project(serve.target)
      } else {
        guard serve.aimingBlue != true else { return }
        from = project(serve.target)
        to = project(goal)
        // The player's blue marker stays put until they touch it.
        dragPoint = from
      }
    } else if demo.stage == .rallyRecovery, let white = demo.recoveryTarget {
      guard visualAids.white else { return }
      guard demo.recoveredAt == nil || (demo.lesson == .recoverySplit && demo.bounceWindowOpen && !demo.splitAfterRecovery) else { return }
      if demo.recoveredAt == nil {
        to = project(white)
        let distance = max(1, hypot(to.x - from.x, to.y - from.y))
        to = CGPoint(x: from.x + (to.x - from.x) / distance * min(48, distance),
          y: from.y + (to.y - from.y) / distance * min(48, distance))
      } else { from = project(white); tap = true }
    } else if demo.stage == .approachFlight {
      guard visualAids.yellow, !demo.approached, engine.canFollowShot(0) else { return }
      from = CGPoint(x: player.x + 44, y: player.y - 5)
      to = CGPoint(x: from.x, y: from.y + 65)
    } else if demo.stage == .receive || demo.stage == .volleyReceive {
      guard demo.chosenShot == nil else { return }
      let yellow = engine.contactGuide(0)
      let movingToYellow = engine.players[0].receiveFlight == engine.contactSerial
        || yellow.map { engine.players[0].destination.distance(to: $0) <= 0.3 } == true
      if demo.quickStart && demo.demonstration && !reduceMotion {
        progress = clamp((demo.stageTime - (movingToYellow ? 1.05 : 0.2)) / 0.6, 0, 1)
      }
      if demo.lesson.isFootwork && movingToYellow { return }
      if !movingToYellow, let yellow {
        guard visualAids.yellow else { return }
        to = project(yellow)
        let distance = max(1, hypot(to.x - from.x, to.y - from.y))
        to = CGPoint(x: from.x + (to.x - from.x) / distance * min(48, distance),
          y: from.y + (to.y - from.y) / distance * min(48, distance))
      } else if demo.lesson == .overhead || demo.stage == .volleyReceive {
        guard engine.canTapNetShot(0) else { return }
        from = CGPoint(x: player.x, y: player.y + 25); tap = true
      } else {
        let opposite: CGFloat = (yellow ?? engine.players[0].pos).x < PracticeEngine.width / 2 ? 1 : -1
        from = CGPoint(x: player.x, y: player.y + 25)
        switch demo.lesson.shot {
        case .line: to = CGPoint(x: from.x, y: from.y + 55)
        case .cross: to = CGPoint(x: from.x + 48 * opposite, y: from.y + 48)
        case .angle: to = CGPoint(x: from.x + 60 * opposite, y: from.y)
        case .lob: to = CGPoint(x: from.x, y: max(46, from.y - 45))
        case .drop: from.x += 28; circle = true
        case .slice:
          from = project(Vec(x: -1.65, y: PracticeEngine.net))
          to = project(Vec(x: 6.8, y: PracticeEngine.length - 0.5))
        }
      }
    } else { return }
    let path = CGMutablePath()
    let point: CGPoint
    if tap {
      point = CGPoint(x: from.x, y: from.y + (reduceMotion ? 0 : sin(cycle * .pi) * 6))
    } else if circle {
      path.addEllipse(in: CGRect(x: from.x - 22, y: from.y - 22, width: 44, height: 44))
      point = CGPoint(x: from.x + cos(progress * 2 * .pi) * 22, y: from.y + sin(progress * 2 * .pi) * 22)
    } else {
      path.move(to: from); path.addLine(to: to)
      point = dragPoint ?? CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
    }
    demoGesturePath.path = path.copy(dashingWithPhase: 0, lengths: [3, 4])
    demoGesturePath.isHidden = tap
    swipeHand.position = point
    swipeTouch.position = point
    swipeHand.alpha = 0.7
    swipeTouch.alpha = 0.45
    swipeHand.isHidden = false
    swipeTouch.isHidden = false
  }

  private static func shotRibbonTexture() -> SKTexture {
    let size = CGSize(width: 256, height: 48)
    let image = UIGraphicsImageRenderer(size: size).image { renderer in
      let context = renderer.cgContext
      let mid = size.height / 2
      context.move(to: CGPoint(x: 0, y: mid))
      context.addCurve(to: CGPoint(x: size.width, y: mid),
        control1: CGPoint(x: 80, y: -8), control2: CGPoint(x: 176, y: -8))
      context.addCurve(to: CGPoint(x: 0, y: mid),
        control1: CGPoint(x: 176, y: 56), control2: CGPoint(x: 80, y: 56))
      context.closePath()
      context.clip()
      let colors = [0.10, 0.50, 0.10].map { UIColor.white.withAlphaComponent($0).cgColor }
      if let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray,
                               locations: [0, 0.5, 1]) {
        context.drawLinearGradient(fade, start: .zero, end: CGPoint(x: size.width, y: 0), options: [])
      }
    }
    return SKTexture(image: image)
  }

  private func drawShotDirection() {
    let cue: ShotDirection
    let opacity: Double
    var serveRibbon = false
    let serveTouch = serveTouches.values.first { $0.swing != nil && $0.tossID == engine.servePreparation?.tossID }
    if let preview = aimPreview, engine.phase.isPlaying,
       preview.epoch == engine.shotGestureEpoch(preview.cue.side) {
      cue = preview.cue
      opacity = 1
    } else if let alpha = shotDirection?.opacity(at: ProcessInfo.processInfo.systemUptime,
      serial: engine.contactSerial, hitter: engine.flight?.hitter, launchPosition: engine.flight?.launchPosition), alpha > 0,
      let committed = shotDirection, engine.phase == .live {
      cue = committed
      opacity = alpha
    } else if visualAids.blue, var serve = engine.serveDirection(viewer: controlledSide, swipe: serveTouch?.swing, tossID: serveTouch?.tossID) {
      opacity = serve.opacity(at: engine.time, serial: engine.contactSerial, hitter: engine.flight?.hitter)
      guard opacity > 0 else { shotLine.isHidden = true; return }
      cue = serve
      serveRibbon = true
    } else {
      shotDirection = nil
      shotLine.isHidden = true
      return
    }
    if shotLine.isHidden { ribbonMotion = ShotRibbonMotion() }
    let metres = ribbonMotion.length(for: cue, at: ProcessInfo.processInfo.systemUptime, reduceMotion: reduceMotion)
    let start = projectWorld(cue.startPoint(in: engine, visibleLength: metres).world())
    let end = projectWorld(cue.landing.world())
    let dx = end.x - start.x, dy = end.y - start.y
    shotLine.color = serveRibbon ? .systemCyan : .white
    shotLine.colorBlendFactor = 1
    shotLine.position = start
    shotLine.size = CGSize(width: hypot(dx, dy), height: cue.lineWidth)
    shotLine.zRotation = atan2(dy, dx)
    shotLine.alpha = opacity
    shotLine.isHidden = false
  }

  private func applyTouch(_ touch: UITouch, ended: Bool = false, sampleTime: Double? = nil) {
    guard engine.acceptsCourtMovement && !suspended && engine.demo?.demonstration != true else { return }
    if var serveTouch = serveTouches[touch] {
      let point = touch.location(in: self)
      guard let serve = engine.servePreparation, serve.server == engine.scoring.server else { return }
      if ended, let goal = engine.demo?.target, !serve.isTossing,
         !serveTouch.dragging, hypot(point.x - serveTouch.start.x, point.y - serveTouch.start.y) < 8 {
        let center = project(goal)
        if hypot(point.x - center.x, point.y - center.y) <= 22 {
          cupInput(CupInput(kind: "serveAim", point: goal, finished: true), side: serve.server)
          publish?(engine)
        }
        return
      }
      if let id = serveTouch.tossID {
        guard engine.acceptsServeSwipe(serve), id == serve.tossID else { return }
        let feet = project(engine.players[serve.server].pos), blue = project(serve.destination)
        let dx = blue.x - feet.x, dy = blue.y - feet.y
        let length = max(1, hypot(dx, dy))
        let x = point.x - serveTouch.start.x, y = point.y - serveTouch.start.y
        let swipe = Vec(x: (x * dy - y * dx) / length, y: (x * dx + y * dy) / length)
        serveTouch.swing = swipe
        serveTouches[touch] = serveTouch
        if ended {
          var input = CupInput(kind: "serveSwing", point: swipe)
          input.tossID = id
          cupInput(input, side: serve.server)
          publish?(engine)
        }
        return
      }
      guard serveTouch.canPlace, !serve.isTossing else { return }
      if hypot(point.x - serveTouch.start.x, point.y - serveTouch.start.y) >= 8 { serveTouch.dragging = true }
      serveTouches[touch] = serveTouch
      if serveTouch.dragging {
        let cursor = unproject(point)
        let target = serveTouch.relative ? Vec(x:serveTouch.initialTarget.x+cursor.x-serveTouch.startCourt.x,
          y:serveTouch.initialTarget.y+cursor.y-serveTouch.startCourt.y) : cursor
        cupInput(CupInput(kind:"serveAim", point:target, finished:ended),side:serve.server)
      } else if ended && !serve.pickedBlue && engine.demo?.target == nil {
        cupInput(CupInput(kind:"serve"), side:serve.server)
      }
      if ended { publish?(engine) }
      return
    }
    guard var gesture = touchGestures[touch] else { return }
    if interactiveRally && engine.demo == nil {
      gesture.refreshReceivingIntent(in: engine)
    }
    // Cancel already committed gestures from the previous exchange.
    if gesture.movementEpoch != engine.contactSerial,
       gesture.intent == .rally || gesture.intent == .reset || engine.canReset(gesture.side) {
      touchGestures.removeValue(forKey: touch)
      aimPreview = nil
      return
    }
    let action = gesture.update(
      at: unproject(touch.location(in: self)),
      screenPoint: CupPerspective.screen(Vec(x: touch.location(in: self).x, y: -touch.location(in: self).y), side: perspectiveSide),
      ended: ended, timestamp: sampleTime ?? touch.timestamp, playerPosition: engine.players[gesture.side].pos)
    // Only a fresh steering sample may cross a contact boundary. A late lift
    // or a queued network command still belongs to its original exchange.
    if !ended, gesture.intent != .reset, case .move = action { gesture.movementEpoch = engine.contactSerial }
    touchGestures[touch] = gesture
    if ended { aimPreview = nil }
    else if let delta = gesture.previewDelta, let cue = ShotDirection(action: .shotSwipe(delta),
      side: gesture.side, epoch: gesture.shotEpoch, game: engine, time: touch.timestamp) {
      aimPreview = (cue, gesture.shotEpoch)
    } else { aimPreview = nil }
    if let action {
      let showedGauges = engine.displayedServeGauges != nil
      var input = CupInput(action, shotEpoch: gesture.shotEpoch, movementEpoch: gesture.movementEpoch,
                           runPace: gesture.runPace, shotDistance: gesture.screenTravelled)
      if isReplica, engine.isLiveCup, case .shotSwipe = action,
         engine.phase == .live, gesture.shotEpoch == engine.contactSerial {
        input.seenFlightElapsed = engine.flight?.elapsed
      }
      if let cue = ShotDirection(action:action,side:gesture.side,epoch:gesture.shotEpoch,game:engine,
                                 time:ProcessInfo.processInfo.systemUptime, gestureDistance:gesture.screenTravelled) {
        shotDirection = cue
        input.displayedLanding = cue.landing
        drawShotDirection()
      }
      cupInput(input, side: gesture.side)
      if engine.inventory.held != nil || showedGauges != (engine.displayedServeGauges != nil) { publish?(engine) }
    }
  }
  func dismissAffirmation() {
    guard !suspended, engine.dismissAffirmation() else { return }
    performance.update(game: engine, dt: 0, reduceMotion: reduceMotion)
    affirmationTouches.removeAll()
    touchGestures.removeAll()
    serveTouches.removeAll()
    render()
    publish?(engine)
  }
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    guard !suspended && engine.demo?.demonstration != true else { return }
    if engine.showsAffirmation {
      for touch in touches { affirmationTouches[touch] = touch.location(in: self) }
      return
    }
    guard engine.acceptsCourtMovement else { return }
    for touch in touches {
      let p = unproject(touch.location(in: self))
      let finger = touch.location(in: self)
      if (controlledSide == nil || controlledSide == engine.scoring.server), engine.humanServing,
         let serve = engine.servePreparation {
        let mark = project(serve.target)
        let onMark = hypot(finger.x-mark.x, finger.y-mark.y) <= 22
        let serverEnd = serve.server == 0 ? p.y > PracticeEngine.net : p.y < PracticeEngine.net
        if onMark || controlledSide != nil || !engine.settings.local || serverEnd || (!serve.pickedBlue && engine.demo != nil) {
          guard serveTouches.isEmpty else { continue }
          let canPlace = !serve.isTossing && (!serve.pickedBlue || onMark)
          let swingID = !canPlace && engine.acceptsServeSwipe(serve) ? serve.tossID : nil
          serveTouches[touch] = ServeTouch(start:finger,startCourt:p,initialTarget:serve.destination,
            relative:!onMark, tossID:swingID, canPlace:canPlace)
          continue
        }
      }
      var side = controlledSide ?? (engine.settings.local && p.y < PracticeEngine.net ? 1 : 0)
      let target = (0...(engine.settings.local ? 1 : 0)).compactMap { candidate -> (Int, MovementGuide)? in
        guard controlledSide == nil || controlledSide == candidate,
              let guide = engine.outgoingMovementGuide(candidate), visualAids.shows(guide.kind) else { return nil }
        let center = project(guide.to)
        return hypot(finger.x-center.x,finger.y-center.y) <= 25 ? (candidate,guide) : nil
      }.first
      if let (owner,guide) = target {
        touchGestures[touch] = PracticeGesture(side:owner,intent:.reset,movementEpoch:engine.contactSerial,
          targetGuide:guide,movementOrigin:engine.players[owner].pos,
          allowsApproach:engine.offersSwipeApproach(owner),startedOnMovementRing:guide.kind)
        applyTouch(touch)
        continue
      }
      if engine.demo?.quickStart == true, engine.demo?.lesson == .crosscourt, engine.canChooseShot(0) {
        // A first swipe owns the feet until lift. A fresh touch anywhere
        // controls the racket, including a swipe starting near a net post.
        let moving = engine.players[0].receiveFlight == engine.contactSerial
        touchGestures[touch] = PracticeGesture(side: 0, intent: moving ? .shot : .movement,
          movementEpoch: engine.contactSerial, shotEpoch: engine.shotGestureEpoch(0),
          targetGuide: moving ? nil : engine.swipeMovementGuide(0), movementOrigin: engine.players[0].pos)
        applyTouch(touch)
        continue
      }
      if SlicePath.isNetPost(p), let receiver = (0...1).first(where: { (controlledSide == nil || controlledSide == $0) && engine.canChooseShot($0) }) {
        side = receiver
        touchGestures[touch] = PracticeGesture(side: side, intent: .slice, movementEpoch: engine.contactSerial,
          shotEpoch: engine.shotGestureEpoch(side))
        applyTouch(touch)
        continue
      }
      swipeCoach.dismiss()
      var onPlayer = false
      // A figure at the net can extend into the other half on screen. Its receiving owner wins.
      for candidate in 0...(engine.settings.local ? 1 : 0) where (controlledSide == nil || controlledSide == candidate) && engine.canChooseShot(candidate) {
        let player = project(engine.players[candidate].pos)
        let head = projectWorld(engine.players[candidate].pos.world(height: 1.85))
        let height = max(22, head.y - player.y)
        if abs(finger.x - player.x) <= max(22,height * 0.45) && finger.y >= player.y - 12 && finger.y <= player.y + height + 12 {
          side = candidate
          onPlayer = true
          break
        }
      }
      let intent: CourtTouchIntent
      if engine.canReset(side) && engine.demo?.stage != .approachFlight {
        intent = .reset
      } else if interactiveRally && engine.demo == nil && engine.phase == .live && engine.flight?.fault == nil {
        intent = .rally
      } else {
        intent = engine.canChooseShot(side) && (onPlayer || engine.canDrawDrop(side)) ? .shot : .movement
      }
      touchGestures[touch] = PracticeGesture(side: side, intent: intent, movementEpoch: engine.contactSerial,
        shotEpoch: engine.shotGestureEpoch(side), allowsDrop: engine.canDrawDrop(side),
        targetGuide: engine.swipeMovementGuide(side, onPlayer: intent == .shot),
        movementOrigin: engine.players[side].pos, allowsApproach: engine.offersSwipeApproach(side),
        incomingShortBall: engine.showsGoldenContact(side), isLiveCup: engine.isLiveCup)
      applyTouch(touch)
    }
  }
  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      if let start = affirmationTouches[touch] {
        let point = touch.location(in: self)
        if hypot(point.x - start.x, point.y - start.y) > 10 { affirmationTouches.removeValue(forKey: touch) }
      } else { applyTouch(touch) }
    }
  }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    for touch in touches {
      // Only a new tap begun during the affirmation may skip it. A rally swipe
      // released after the point, or this same tap, cannot advance the next point.
      if let start = affirmationTouches.removeValue(forKey: touch) {
        let point = touch.location(in: self)
        if hypot(point.x - start.x, point.y - start.y) <= 10 { dismissAffirmation() }
        continue
      }
      applyTouch(touch, ended: true)
      touchGestures.removeValue(forKey: touch)
      serveTouches.removeValue(forKey: touch)
    }
  }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    aimPreview = nil
    for touch in touches {
      if serveTouches[touch]?.dragging == true { applyTouch(touch, ended: true) }
      touchGestures.removeValue(forKey: touch)
      serveTouches.removeValue(forKey: touch)
      affirmationTouches.removeValue(forKey: touch)
    }
  }
}
