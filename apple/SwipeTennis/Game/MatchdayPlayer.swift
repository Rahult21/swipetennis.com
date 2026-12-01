import Combine
import RealityKit
import SwiftUI

enum MatchdayLayout: String, CaseIterable {
  case centre = "Centre Court", box = "Players’ Box", sideline = "Sideline"
  case baseline = "Baseline", net = "At the Net"

  var model: AthleteModel {
    switch self {
    case .centre: .iconPlayer
    case .box: .mara
    case .sideline: .man
    case .baseline: .woman
    case .net: .nico
    }
  }

  var cameraAngle: Float {
    switch self {
    case .centre: 0.24
    case .box: -0.43
    case .sideline: 0.46
    case .baseline: -0.16
    case .net: 0.12
    }
  }

  func readyPose(at seconds: Double) -> AthletePose {
    let t = Float(seconds), cycle = seconds.truncatingRemainder(dividingBy:11)
    func glance(_ start: Double, _ hold: Double) -> Float {
      Float(StrokeAnimation.ease((cycle-start)/0.66)*(1-StrokeAnimation.ease((cycle-start-hold)/0.85)))
    }
    let look = 0.63*glance(1.1,2.4)-0.55*glance(6.2,1.8)
    let sway = sin(t*0.82)*0.012, breath = sin(t*1.62)*0.003
    let receiving = self == .centre || self == .baseline || self == .net
    let settle = Float(StrokeAnimation.ease((cycle-3.3)/1.1)*(1-StrokeAnimation.ease((cycle-4.6)/1.7)))
    let turn = simd_quatf(angle:0.14-0.08*look,axis:[0,1,0])
    let weight = 0.034*cos(Float(cycle)*2*Float.pi/11)+0.022*settle
    let hips = CourtPoint3D(sway+weight,(receiving ? 0.908 : 0.947)-0.008*settle,0)
    let chest = hips+[-weight*0.44,0.49+breath,receiving ? -0.075 : -0.032]
    var p = AthletePose()
    p[.head] = chest+[0,0.19,-0.02]
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    let arm = LimbGeometry(upper:0.29,lower:0.28)
    for right in [false,true] {
      let side: Float = right ? 1 : -1
      let hip = hips+turn.act([0.10*side,0,0])
      let shoe = CourtPoint3D((receiving ? 0.225 : 0.165)*side,0.060,0.075*side)
      let shoulder = chest+turn.act([side*0.175,-side*weight*0.16,0])
      p[right ? .rightHip : .leftHip] = hip
      p[right ? .rightShoe : .leftShoe] = shoe
      p[right ? .rightKnee : .leftKnee] = leg.hinge(from:hip,to:shoe,guide:hip+[side*0.12,-0.30,-0.65],fallback:[0,0,-1])
      p[right ? .rightShoulder : .leftShoulder] = shoulder
    }
    let restGrip = CourtPoint3D(0.24,-0.37,-0.16)
    let readyGrip = CourtPoint3D(0.065,-0.33+0.024*settle,-0.30-0.018*settle)
    let grip = chest+turn.act(receiving ? readyGrip : restGrip)
    let restShaft = self == .box ? CourtPoint3D(0.10,0.92,-0.35) : CourtPoint3D(0.70,0.57,-0.26)
    let readyShaft = CourtPoint3D(self == .centre ? -0.70 : -0.54,0.70+0.035*settle,-0.39)
    let shaft = simd_normalize(turn.act(receiving ? readyShaft : restShaft))
    let edge = simd_normalize(simd_cross(shaft,turn.act([0.14,0.16,1])))
    let free = receiving ? grip+shaft*0.19 : hips+turn.act([-0.23,0.055,-0.055])
    p[.grip] = grip
    p[.leftHand] = free
    p[.strings] = grip+shaft*0.49
    p[.racketEdge] = p[.strings]+edge*0.132
    for right in [false,true] {
      let shoulder = p[right ? .rightShoulder : .leftShoulder]
      let pole = turn.act([right ? 0.35 : -0.35,-0.27,0.25])
      p[right ? .rightElbow : .leftElbow] = arm.hinge(from:shoulder,to:right ? grip : free,guide:shoulder+pole,fallback:pole)
    }
    p.supportGrip = receiving ? 0.8 : 0
    p.fingerCurl = [receiving ? 0.80 : 0.44,0.92]
    p.gaze = [look-0.12,0.06+0.03*sin(t*0.67)]
    p.smile = SIMD2(repeating:0.20)
    let blink = seconds.truncatingRemainder(dividingBy:4.4)
    p.blink = Float(StrokeAnimation.ease((blink-2.5)/0.08)*(1-StrokeAnimation.ease((blink-2.59)/0.10)))
    // Hair follows the turn of the head and settles during the held glance.
    let prior = max(0,cycle-0.14)
    func priorGlance(_ start: Double,_ hold: Double) -> Float {
      Float(StrokeAnimation.ease((prior-start)/0.66)*(1-StrokeAnimation.ease((prior-start-hold)/0.85)))
    }
    p.hairSway.x = (0.63*priorGlance(1.1,2.4)-0.55*priorGlance(6.2,1.8)-look)*0.77
    return model.leftHanded ? p.reflectedForLeftHand(across:0) : p
  }
}

struct MatchdayPlayer: UIViewRepresentable {
  let layout: MatchdayLayout
  let reduceMotion: Bool

  func makeUIView(context: Context) -> Stage { Stage(layout:layout) }
  func updateUIView(_ view: Stage, context: Context) { view.animate(!reduceMotion) }
  static func dismantleUIView(_ view: Stage, coordinator: ()) {
    view.animate(false)
    view.scene.anchors.removeAll()
  }

  @MainActor final class Stage: ARView {
    let layout: MatchdayLayout
    private let player: ReplayAthlete
    private var updates: Cancellable?
    private var elapsed = 0.0
    private var lastPose = 0.0
    private let camera = PerspectiveCamera()

    init(layout: MatchdayLayout) {
      self.layout = layout
      let current = AthleteKit.current(side:0,localSide:0)
      let kit = current.model == layout.model ? current : AthleteKit.tour(layout.model)
      player = ReplayAthlete(side:0,sphere:.generateSphere(radius:1),shadow:CourtReplayView.shadowStamp(),kitOverride:kit)
      super.init(frame:.zero,cameraMode:.nonAR,automaticallyConfigureSession:false)
      isUserInteractionEnabled = false
      isOpaque = false
      backgroundColor = .clear
      environment.background = .color(.clear)
      renderOptions.formUnion([.disableGroundingShadows,.disableMotionBlur,.disableDepthOfField])
      let anchor = AnchorEntity(world:.zero)
      scene.addAnchor(anchor)
      anchor.addChild(camera)
      anchor.addChild(player.root)
      let sun = DirectionalLight()
      sun.light.intensity = 2680
      sun.light.color = UIColor(red:1,green:0.94,blue:0.84,alpha:1)
      sun.look(at:[0,1,0],from:[3,5,-4],relativeTo:nil)
      anchor.addChild(sun)
      let fill = DirectionalLight()
      fill.light.intensity = 580
      fill.look(at:[0,1,0],from:[-3,2,-2],relativeTo:nil)
      anchor.addChild(fill)
      camera.camera.fieldOfViewInDegrees = 34
      if #available(iOS 18, *) { camera.camera.fieldOfViewOrientation = .vertical }
      drawPose(at:0,moving:false)
    }

    @available(*, unavailable) required init(frame: CGRect) { fatalError() }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
      super.layoutSubviews()
      guard !bounds.isEmpty else { return }
      let target = CourtPoint3D(0,0.89,0)
      let aspect = Float(bounds.width/bounds.height)
      let distance = max(3.10,1.80/max(0.1,aspect))
      camera.look(at:target,from:target+[sin(layout.cameraAngle)*distance,0.30,-cos(layout.cameraAngle)*distance],relativeTo:nil)
    }

    func animate(_ moving: Bool) {
      if !moving {
        updates?.cancel()
        updates = nil
        drawPose(at:0,moving:false)
      } else if updates == nil {
        updates = scene.subscribe(to:SceneEvents.Update.self) { [weak self] event in
          guard let self else { return }
          elapsed += min(event.deltaTime,0.10)
          if elapsed-lastPose >= 1.0/30 {
            drawPose(at:elapsed,moving:true)
            lastPose = elapsed
          }
        }
      }
    }

    private func drawPose(at time: Double, moving: Bool) {
      var pose = layout.readyPose(at:time)
      pose.applyBreeze(at:time,position:.zero,side:0,venue:.mesa,reduceMotion:!moving)
      player.draw(pose)
    }
  }
}
