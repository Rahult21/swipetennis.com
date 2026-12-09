import RealityKit
import UIKit

/// Distant details share one mesh per material across the entire venue.
@MainActor enum TournamentGrounds {
  static func build(in scenery: Entity, base: UIColor, surround: UIColor, paving: UIColor) {
    let paths = ReplayMeshLines(), apron = ReplayMeshLines(), surface = ReplayMeshLines()
    let chalk = ReplayMeshLines(), mesh = ReplayMeshLines(), wood = ReplayMeshLines()
    let linen = ReplayMeshLines(), coral = ReplayMeshLines(), gold = ReplayMeshLines()
    let leaves = ReplayMeshLines(), shade = ReplayMeshLines()
    let origin = MatchFlyover.center
    for site in MatchFlyover.courts {
      apron.box(center:site + [0,-0.045,0],size:[18.5,0.08,36])
      surface.box(center:site,size:[10.97,0.025,23.77])
      for x: Float in [-5.485,-4.115,4.115,5.485] {
        chalk.box(center:site + [x,0.029,0],size:[0.11,0.025,23.8])
      }
      chalk.box(center:site + [0,0.029,0],size:[0.10,0.025,12.8])
      for sign: Float in [-1,1] {
        chalk.box(center:site + [0,0.029,sign*11.885],size:[11,0.025,0.13])
        chalk.box(center:site + [0,0.029,sign*6.4],size:[8.23,0.025,0.10])
        mesh.box(center:site + [0,1,sign*17.8],size:[18.5,2,0.12])
        mesh.box(center:site + [sign*9.1,0.54,0],size:[0.09,1.08,35.6])
        linen.box(center:site + [sign*7.7,0.38,2],size:[0.75,0.76,3.2])
      }
      mesh.box(center:site + [0,0.5,0],size:[12.8,1,0.09])
      chalk.box(center:site + [0,1.04,0],size:[12.8,0.09,0.13])
    }
    for sign: Float in [-1,1] {
      paths.box(center:origin + [sign*27,-0.10,0],size:[8,0.09,171])
      paths.box(center:origin + [0,-0.10,sign*42],size:[145,0.09,5])
      paths.box(center:origin + [sign*51.5,-0.10,0],size:[2.4,0.09,162])
      // Shop fronts, serving counters and striped pitched awnings on both avenues.
      for i in -7...7 where i != 0 && abs(i) != 5 {
        let p = origin + [sign*29,0,Float(i)*7.7]
        let fabric = i.isMultiple(of:2) ? coral : gold
        wood.box(center:p + [0,1,0],size:[2.7,2,4.5])
        linen.box(center:p + [-sign*1.65,0.54,0],size:[0.84,1.08,4.5])
        for j in 0..<6 {
          let ridge = p + [0,3.68,Float(j)*0.86-2.58]
          let stripe = j.isMultiple(of:2) ? fabric : linen
          for side: Float in [-1,1] {
            let edge = ridge + [side*2.25,-1.21,0]
            stripe.panel(ridge,edge,edge+[0,0,0.86],ridge+[0,0,0.86],facing:[side*0.47,0.88,0])
          }
        }
      }
      for i in -12...12 {
        for x: Float in [23.1,75,82] {
          let p = origin + [sign*x,0,Float(i)*7.1+sin(Float(i))]
          let r = (x < 25 ? 1.55 : 3.2) + 0.42*cos(Float(i)*3)
          wood.box(center:p + [0,1.6,0],size:[0.45,3.2,0.45])
          shade.oval(p + [0,3.2,0],radii:[r,r*0.94,r])
          leaves.oval(p + [-0.34,4,0.28],radii:[r*0.84,r*0.92,r*0.79])
        }
      }
    }
    scenery.addChild(paths.model(color:paving))
    scenery.addChild(apron.model(color:surround))
    scenery.addChild(surface.model(color:base))
    scenery.addChild(chalk.model(color:.white))
    scenery.addChild(mesh.model(color:UIColor(red:0.06,green:0.18,blue:0.19,alpha:1)))
    scenery.addChild(wood.model(color:.brown))
    scenery.addChild(linen.model(color:UIColor(white:0.96,alpha:1)))
    scenery.addChild(coral.model(color:.systemRed))
    scenery.addChild(gold.model(color:.systemOrange))
    scenery.addChild(shade.model(color:UIColor(red:0.08,green:0.25,blue:0.15,alpha:1)))
    scenery.addChild(leaves.model(color:UIColor(red:0.26,green:0.49,blue:0.18,alpha:1)))
  }
}

/// Small articulated figures for the opening shot only. The venue cache
/// holds architecture, never moving actors or a previous match's animation.
@MainActor final class TournamentVisitors {
  let root = Entity()
  private enum Action: Int, CaseIterable { case pennant, photo, scarf, practice }
  private struct Fan {
    let person, arms: Entity
    let action: Action
    let phase, speed: Float
  }
  private struct Rally {
    let site: CourtPoint3D
    let near, far: Fan
    let ball: Entity
    let phase, speed: Float
  }
  private var supporters: [Fan] = []
  private var rallies: [Rally] = []
  private var previousTick = -1
  private var distant: [Entity] = []

  init(seed: UInt32) {
    var state = seed
    func draw(_ n: Int) -> Int {
      state = 1664525 &* state &+ 1013904223
      return Int(state >> 8) % n
    }
    // Share the same small set of meshes across the concourse and stands.
    let kits = Action.allCases.flatMap { action in
      (0..<3).map { Self.figure(action,variant:$0) }
    }
    func place(_ action: Action, _ point: CourtPoint3D, yaw: Float) -> Fan {
      let kit = kits[action.rawValue*3+draw(3)]
      let person = kit.0.clone(recursive:false)
      let arms = kit.1.clone(recursive:false)
      person.position = point
      person.orientation = simd_quatf(angle:yaw,axis:[0,1,0])
      person.scale = .init(repeating:0.92+Float(draw(16))*0.01)
      arms.position = [0,1.39,0]
      person.addChild(arms)
      root.addChild(person)
      return Fan(person:person,arms:arms,action:action,phase:Float(draw(628))/100,speed:0.82+Float(draw(41))/100)
    }
    let center = MatchFlyover.center
    for sign: Float in [-1,1] {
      // Supporters at the upper railing look into the court. Leave each
      // stair opening clear and alternate the heights and colours of signs.
      for side in [false,true] {
        for i in -3...3 where i != 0 {
          let along = Float(i)*(side ? 5.8 : 4.2) + Float(draw(7)-3)/10
          let offset: CourtPoint3D = side ? [sign*21.83,5.32,along] : [along,5.32,sign*28.6]
          let action = Action.allCases[draw(3)]
          let yaw: Float = side ? sign * .pi/2 : (sign < 0 ? .pi : 0)
          supporters.append(place(action,center+offset,yaw:yaw))
        }
      }
      // Fans watch the practice courts from outside the fence. Small groups
      // form on both sides of each crossing, away from the refreshment stalls.
      for lane: Float in [-1,1] {
        for x: Float in [10,35,56] {
          let z = lane * (draw(2) == 0 ? 39.2 : 44.4)
          for j in 0..<(2+draw(2)) {
            let offset = CourtPoint3D(sign*(x+Float(j)*0.86),0,z+Float(draw(30))/100)
            let facesNear = (abs(z)<42) == (lane>0)
            let group = place(draw(3)==0 ? .pennant : .photo,center+offset,yaw:facesNear ? 0 : .pi)
            supporters.append(group)
            distant.append(group.person)
          }
        }
      }
    }
    let ball = ModelEntity(mesh:.generateSphere(radius:0.102),materials:[UnlitMaterial(color:.systemYellow)])
    for (index,site) in MatchFlyover.courts.enumerated() where index.isMultiple(of:2) || draw(3)==0 {
      let near = place(.practice,site+[1.58,0,12.42],yaw:0)
      let far = place(.practice,site+[-1.58,0,-12.42],yaw:.pi)
      let copy = ball.clone(recursive:false)
      root.addChild(copy)
      distant += [near.person,far.person,copy]
      rallies.append(Rally(site:site,near:near,far:far,ball:copy,
                           phase:Float(draw(200))/100,speed:0.68+Float(draw(15))/100))
    }
  }

  func update(seconds: Double, reduceMotion: Bool) {
    let time = reduceMotion ? Float(0) : Float(seconds)
    let tick = Int(time*24)
    guard tick != previousTick else { return }
    previousTick = tick
    // Drop the outer avenue once the camera is inside the stadium.
    let showOuter = time < 13
    if distant.first?.isEnabled != showOuter {
      for entity in distant { entity.isEnabled = showOuter }
    }
    for fan in supporters where fan.person.isEnabled {
      let t = time*fan.speed+fan.phase
      let lift = max(0,min(1,0.6+1.6*sin(t*1.25)))
      let pitch: Float
      let roll: Float
      switch fan.action {
      case .pennant:
        pitch = -0.76+0.67*lift
        roll = sin(5*t)*(0.08+0.42*lift)
      case .scarf:
        pitch = -1.35+1.26*lift
        roll = 0.14*sin(3.8*t)*lift
      case .photo:
        pitch = -1.17+1.21*lift
        roll = 0.035*sin(t)
      case .practice: continue
      }
      fan.arms.orientation = simd_quatf(angle:roll,axis:[0,0,1])*simd_quatf(angle:pitch,axis:[1,0,0])
    }
    guard showOuter else { return }
    for rally in rallies {
      let cycle = (time*rally.speed+rally.phase).truncatingRemainder(dividingBy:2)
      let t = cycle.truncatingRemainder(dividingBy:1)
      let z = (cycle < 1 ? 1 : Float(-1))*(12.1-24.2*t)
      let height: Float = t < 0.88 ? 1-t/0.88+1.45*sin(.pi*t/0.88) : sin((t-0.88)*(.pi/0.24))
      rally.ball.position = rally.site+[z*0.21,0.10+height,z]
      // Alternate contacts at opposite baselines. Wind up before the ball
      // arrives, sweep through it and return to ready during the other hit.
      for (i,player) in [rally.near,rally.far].enumerated() {
        let contact = cycle-Float(i)
        let dt = contact > 1 ? contact-2 : contact
        let stroke = max(0,1-abs(dt)*2.5)
        player.arms.orientation = simd_quatf(angle:sin(dt*9)*stroke*2,axis:[0,1,0])
        player.person.position.y = 0.045*abs(sin(.pi*cycle))
      }
    }
  }

  private static func figure(_ action: Action, variant: Int) -> (ModelEntity,ModelEntity) {
    let shirts: [UIColor] = [.systemTeal,.systemOrange,.systemIndigo]
    let skin: [UIColor] = [UIColor(red:0.56,green:0.32,blue:0.19,alpha:1),
                           UIColor(red:0.91,green:0.65,blue:0.48,alpha:1),
                           UIColor(red:0.76,green:0.49,blue:0.31,alpha:1)]
    let ink = UIColor(red:0.07,green:0.12,blue:0.2,alpha:1)
    func model(_ parts: [(ReplayMeshLines,UIColor)]) -> ModelEntity {
      let pieces = parts.enumerated().map { index, pair -> MeshDescriptor in
        var piece = pair.0.descriptor()
        piece.materials = .allFaces(UInt32(index))
        return piece
      }
      let entity = ModelEntity()
      if let mesh = try? MeshResource.generate(from:pieces) {
        entity.model = .init(mesh:mesh,materials:parts.map { SimpleMaterial(color:$0.1,roughness:1,isMetallic:false) })
      }
      if #available(iOS 18, *) { entity.components.set(DynamicLightShadowComponent(castsShadow:false)) }
      return entity
    }
    let shirt = ReplayMeshLines(), face = ReplayMeshLines(), legs = ReplayMeshLines(), white = ReplayMeshLines()
    shirt.contour(.zero,rings:[(0.78,0.18,0.14,0),(1.14,0.16,0.13,0),(1.38,0.24,0.14,0),(1.47,0.085,0.08,0)],sectors:8)
    face.oval([0,1.59,0],radii:[0.124,0.16,0.13])
    white.oval([0,1.70,-0.04],radii:[0.148,0.078,0.19])
    for side: Float in [-1,1] {
      let foot = CourtPoint3D(side*(action == .practice ? 0.33 : 0.16),0.08,side*0.07)
      legs.line([side*0.095,0.82,0],foot,radius:0.084)
      white.oval(foot+[0,0,-0.06],radii:[0.091,0.074,0.16])
    }
    let body = model([(shirt,shirts[variant]),(face,skin[variant]),(legs,ink),(white,.white)])
    let arms = ReplayMeshLines(), prop = ReplayMeshLines(), trim = ReplayMeshLines()
    for side: Float in [-1,1] {
      let hand: CourtPoint3D
      switch action {
      case .photo: hand = [0.11*side,0.23,-0.48]
      case .pennant: hand = side > 0 ? [0.36,0.40,-0.24] : [-0.25,-0.44,-0.17]
      case .scarf: hand = [0.51*side,0.49,-0.16]
      case .practice: hand = side > 0 ? [0.50,-0.29,-0.32] : [-0.34,-0.21,-0.32]
      }
      let shoulder = CourtPoint3D(side*0.19,0,0)
      let elbow = (shoulder+hand)*0.5 + [side*0.10,-0.10,0.02]
      arms.line(shoulder,elbow,radius:0.072)
      arms.line(elbow,hand,radius:0.056)
    }
    switch action {
    case .photo:
      prop.box(center:[0,0.23,-0.48],size:[0.24,0.13,0.025])
      trim.box(center:[0,0.23,-0.462],size:[0.20,0.10,0.012])
    case .pennant:
      trim.line([0.36,0.29,-0.24],[0.36,1.27,-0.24],radius:0.022)
      let a = CourtPoint3D(0.36,1.26,-0.24), b = CourtPoint3D(0.36,0.77,-0.24)
      let c = CourtPoint3D(1.08,1.07,-0.04)
      prop.panel(a,b,c,a,facing:[0,0,1])
      prop.panel(a,c,b,a,facing:[0,0,-1])
    case .scarf:
      prop.box(center:[0,0.54,-0.16],size:[1.34,0.22,0.045])
      for side: Float in [-1,1] {
        trim.box(center:[side*0.52,0.54,-0.16],size:[0.11,0.23,0.05])
        prop.box(center:[side*0.645,0.365,-0.16],size:[0.11,0.32,0.045])
      }
    case .practice:
      prop.line([0.45,-0.29,-0.32],[0.80,-0.29,-0.32],radius:0.027)
      trim.oval([0.96,-0.29,-0.32],radii:[0.21,0.16,0.025])
    }
    let colour = action == .photo ? ink : shirts[(variant+1)%3]
    return (body,model([(arms,skin[variant]),(prop,colour),(trim,.white)]))
  }
}
