import Combine
import RealityKit
import SwiftUI

private struct Autograph {
  static let release: Float = 4.58
  let t: Float
  init(time: Double) { t = Float(time.truncatingRemainder(dividingBy:7.2)) }

  func ramp(_ a: Float, _ b: Float) -> Float {
    let u = max(0,min(1,(t-a)/(b-a)))
    return u*u*(3-2*u)
  }
  var signature: Float { ramp(0.85,2.8) }
  var contact: Float { ramp(0.28,0.82)*(1-ramp(2.83,3.28)) }

  // A looping initial and a trailing stroke lie on the front of the felt.
  static func inkPoint(_ u: Float) -> CourtPoint3D {
    let x = -0.020 + u*0.041 + 0.003*sin(u*5 * .pi)
    let y = 0.006 + 0.007*sin(u*5 * .pi)*(1-u) + 0.004*u
    return [x,y,-sqrt(0.0337*0.0337-x*x-y*y)]
  }

  func pose(leftHanded: Bool) -> AthletePose {
    var pose = AthletePose()
    let load = ramp(3.35,4.08)*(1-ramp(4.08,4.59))
    let toss = ramp(4.08,4.67)*(1-ramp(4.90,5.84))
    let lift = ramp(0,0.72)*(1-ramp(3.22,4.05))
    let hips = CourtPoint3D(0.014*load,0.934-0.022*load,0)
    let chest = hips+CourtPoint3D(-0.008*load,0.496+0.003*cos(t*2 * .pi/7.2),-0.034)
    let ballHand = chest+CourtPoint3D(-0.155+0.100*lift,-0.46+0.26*lift+0.44*toss,-0.105-0.17*lift-0.33*toss)
    let writingRest = chest+CourtPoint3D(0.226,-0.402,-0.115)
    let writingTarget = ballHand+CourtPoint3D(0.079,0.072,-0.031)+Self.inkPoint(signature)
    let writingHand = writingRest+(writingTarget-writingRest)*contact
    let leg = LimbGeometry(upper:0.465,lower:0.445)
    let arm = LimbGeometry(upper:0.29,lower:0.28)
    for right in [false,true] {
      let sign: Float = right ? 1 : -1
      let hip = hips+CourtPoint3D(0.10*sign,0,0)
      let shoe = CourtPoint3D(0.155*sign,0.060,0.054*sign)
      let shoulder = chest+CourtPoint3D(0.175*sign,0,0.016*sign*toss)
      let hand = right ? writingHand : ballHand
      let pole = CourtPoint3D(0.32*sign,-0.23,0.16)
      pose[right ? .rightHip : .leftHip] = hip
      pose[right ? .rightShoe : .leftShoe] = shoe
      pose[right ? .rightKnee : .leftKnee] = leg.hinge(from:hip,to:shoe,guide:hip+[0.12*sign,-0.3,-0.6],fallback:[0,0,-1])
      pose[right ? .rightShoulder : .leftShoulder] = shoulder
      pose[right ? .rightElbow : .leftElbow] = arm.hinge(from:shoulder,to:hand,guide:shoulder+pole,fallback:pole)
      pose[right ? .grip : .leftHand] = hand
    }
    pose[.head] = chest+[0,0.19,-0.02]
    pose[.strings] = writingHand+[0.32,0.34,0.10]
    pose[.racketEdge] = pose[.strings]+[0.06,-0.075,0.092]
    pose.fingerCurl = [0.67-0.51*toss,0.78]
    pose.supportGrip = 1
    pose.contactWeight = contact
    pose.smile = SIMD2(repeating:0.44+0.40*ramp(2.7,3.4)*(1-ramp(5.8,7.1)))
    pose.gaze = [0.08*sin(t*2 * .pi/7.2),-0.34*lift+0.09*toss]
    pose.blink = ramp(3.07,3.14)*(1-ramp(3.14,3.24))
    return leftHanded ? pose.reflectedForLeftHand(across:0) : pose
  }
}

struct MatchdayPlayer: UIViewRepresentable {
  let model: AthleteModel
  let reduceMotion: Bool

  func makeUIView(context: Context) -> Stage { Stage(model:model) }
  func updateUIView(_ view: Stage, context: Context) { view.animate(!reduceMotion) }
  static func dismantleUIView(_ view: Stage, coordinator: ()) {
    view.animate(false)
    view.scene.anchors.removeAll()
  }

  @MainActor final class Stage: ARView {
    let model: AthleteModel
    private let player: ReplayAthlete
    private var updates: Cancellable?
    private let ball = ModelEntity(mesh:.generateSphere(radius:0.0335),materials:[CourtReplayView.tennisBallFelt()])
    private let marker = Entity()
    private var ink: [ModelEntity] = []
    private var releasePosition: CourtPoint3D?
    private var elapsed = 0.0
    private var lastPose = 0.0
    private let camera = PerspectiveCamera()

    init(model: AthleteModel) {
      self.model = model
      let kit = AthleteKit.current(side:0,localSide:0,modelOverride:model)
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
      player.setRacketVisible(false)
      anchor.addChild(ball)
      anchor.addChild(marker)
      let graphite = SimpleMaterial(color:.darkGray,roughness:0.6,isMetallic:false)
      let barrel = ModelEntity(mesh:.generateBox(size:[0.011,0.109,0.011],cornerRadius:0.005),materials:[graphite])
      let tip = ModelEntity(mesh:.generateSphere(radius:0.004),materials:[SimpleMaterial(color:.black,roughness:1,isMetallic:false)])
      barrel.position.y = 0.0665
      tip.position.y = 0.006
      tip.scale = [1,1.5,1]
      marker.addChild(barrel)
      marker.addChild(tip)
      for i in 0..<32 {
        let a = Autograph.inkPoint(Float(i)/32), b = Autograph.inkPoint(Float(i+1)/32)
        let stroke = ModelEntity(mesh:.generateBox(size:[0.0013,simd_distance(a,b)+0.0003,0.0013],cornerRadius:0.0005),materials:[graphite])
        stroke.position = (a+b)*0.5
        stroke.orientation = simd_quatf(from:[0,1,0],to:simd_normalize(b-a))
        ball.addChild(stroke)
        ink.append(stroke)
      }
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
      let target = CourtPoint3D(0,0.96,0)
      let aspect = Float(bounds.width/bounds.height)
      let distance = max(3.65,1.80/max(0.1,aspect))
      camera.look(at:target,from:target+[sin(0.10)*distance,0.30,-cos(0.10)*distance],relativeTo:nil)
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
      let beat = Autograph(time: moving ? time : 2.6)
      var pose = beat.pose(leftHanded:model.leftHanded)
      pose.applyBreeze(at:time,position:.zero,side:0,venue:.mesa,reduceMotion:!moving)
      player.draw(pose)
      let writing = player.palm(right:!model.leftHanded,pose:pose)
      let holding = player.palm(right:model.leftHanded,pose:pose)
      let held = holding + CourtPoint3D(0,0.026,-0.019)
      if beat.t < Autograph.release {
        releasePosition = nil
        ball.position = held
        ball.orientation = .init(angle:0,axis:[0,1,0])
      } else {
        let dt = beat.t - Autograph.release
        let origin = releasePosition ?? held
        releasePosition = origin
        let side: Float = model.leftHanded ? -1 : 1
        ball.position = origin + CourtPoint3D(0.52*side*dt,3.4*dt-4.905*dt*dt,-3.9*dt)
        ball.orientation = .init(angle:dt*6,axis:[1,0,0])
      }
      ball.isEnabled = beat.t < Autograph.release+1.0
      for (i,segment) in ink.enumerated() { segment.isEnabled = Float(i+1)/32 <= beat.signature }
      let onBall = held + Autograph.inkPoint(beat.signature)
      let parked = writing + CourtPoint3D(model.leftHanded ? 0.055 : -0.055,-0.032,-0.015)
      let tip = parked+(onBall-parked)*beat.contact
      marker.position = tip
      let direction = writing-tip
      if simd_length_squared(direction)>0.00001 {
        marker.orientation = simd_quatf(from:[0,1,0],to:simd_normalize(direction))
      }
    }
  }
}
