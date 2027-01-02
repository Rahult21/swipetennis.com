import RealityKit
import UIKit

/// A single rig drives match play, the three replay cameras and the locker room.
@MainActor final class ReplayAthlete {
  let root = Entity()
  let model: AthleteModel
  let usesAnatomicalMesh: Bool
  private let raul: RaulDriver?
  private let uprightPortrait: Bool
  private let lobbyMove: LobbyMove?
  private var racketVisible = true
  private let equipment: AvatarRacket
  private let greetingEquipment: AvatarRacket
  private var activeEquipment: AvatarRacket = .shared
  private let athlete: AnatomicalAthlete?
  private let fallback: PrimitiveAthlete?
  private let racket: Entity
  private let side: Int
  private let stamp: ModelEntity
  static let portraitKey: CourtPoint3D = [-2.8,6.4,-3.9]
  private let projected: [ModelEntity]
  private let footShadows: [ModelEntity]

  init(side: Int, sphere: MeshResource, shadow: ModelEntity, localSide: Int = 0, poseSide: Int? = nil,
       kitOverride: AthleteKit? = nil, footShadow: ModelEntity? = nil, nightCourt: Bool = false,
       portrait: Bool = false, projectShadow: Bool = false, raulShowcase: Bool = false, homeLobby: Bool = false, lobbyMove: LobbyMove? = nil) {
    let kit = kitOverride ?? AthleteKit.current(side:side,localSide:localSide)
    model = kit.model
    // Raul's custom mesh consumes the same solver as the tour roster, fitted
    // to the native asset's joint centres, palm and outsole measurements.
    // Presentation controls the pose (and the pen grip), never the
    // model or wardrobe used on court.
    let showcase = portrait && raulShowcase && kit.isStockRaul
    self.lobbyMove = showcase ? lobbyMove : nil
    let profile = model.avatar
    let customRig = profile.skeleton == .raul ? RaulDriver(kit:kit,signing:self.lobbyMove == .autograph) : nil
    uprightPortrait = (portrait && homeLobby) || (showcase && customRig != nil)
    let solverKit = profile.solver == model ? kit : AthleteKit.tour(profile.solver)
    // A failed custom import must not silently turn Raúl into Ilan.
    if profile.skeleton == .raul && customRig == nil {
      athlete = nil
    } else {
      athlete = AnatomicalAthlete(kit:solverKit,side:poseSide ?? side,
                                 fittedAnchors:customRig?.courtAnchors ?? [:],
                                 nightCourt:nightCourt,lobby:portrait,lobbyMove:lobbyMove)
    }
    raul = athlete == nil ? nil : customRig
    equipment = athlete == nil ? .shared : profile.racket(kit.racket)
    greetingEquipment = profile.racket(kit.racket,handshake:true)
    activeEquipment = equipment
    usesAnatomicalMesh = athlete != nil
    fallback = athlete == nil ? PrimitiveAthlete(kit:kit,side:poseSide ?? side,sphere:sphere) : nil
    self.side = side
    stamp = shadow
    // Portraits are composited over a photograph or transparent UI. No
    // floor receives a depth map there. Reuse soft stamps along the rig.
    if projectShadow {
      let penumbra = CourtReplayView.shadowStamp(opacity:0.32)
      projected = (0..<11).map { _ in penumbra.clone(recursive:true) }
    } else { projected = [] }
    let contact = footShadow ?? shadow
    footShadows = [contact.clone(recursive:true),contact.clone(recursive:true)]
    racket = CourtRacket.make(finish:kit.racket)
    if let raul { root.addChild(raul.root) }
    else if let athlete { root.addChild(athlete.entity) }
    if let fallback { root.addChild(fallback.root) }
    root.addChild(racket); root.addChild(stamp)
    footShadows.forEach { root.addChild($0) }
    projected.forEach { root.addChild($0) }
  }

  var cuppedBall: CourtPoint3D? { athlete?.cuppedBall }
  var eyeCenter: CourtPoint3D? { athlete?.eyeCenter }
  var markerPlacement: RaulLobbyHands.Marker.Placement? { raul?.marker }
  func palm(right: Bool, pose: AthletePose) -> CourtPoint3D {
    athlete?.palms[right ? 1 : 0] ?? pose[right ? .grip : .leftHand]
  }
  func setRacketVisible(_ visible: Bool) {
    racketVisible = visible
    racket.isEnabled = visible && activeEquipment == .shared
  }

  func stringContact(above: Bool) -> CourtPoint3D {
    let normal = racket.orientation.act([0,0,1])
    let sign: Float = (normal.y >= 0) == above ? 1 : -1
    let strings = activeEquipment.stringReach
    return racket.position + racket.orientation.act([0,strings,0]) + normal * (sign * 0.034)
  }

  func draw(_ p: AthletePose, handshake: Bool = false, winnerStep: Bool = false, plantedPortrait: Bool = false,
            interviewTime: Float? = nil, ballHold: Float = 0, palmUp: Float = 0, lobbyTime: Float = 0,
            writing: RaulLobbyHands.Marker.Target? = nil) {
    let active = handshake ? greetingEquipment : equipment
    let pose = active.fitting(p)
    athlete?.pose(pose,handshake:handshake,renderMesh:raul == nil,
                  plantedPortrait:plantedPortrait,uprightPortrait:uprightPortrait,winnerStep:winnerStep,
                  lobbyAction:lobbyMove.map { RaulLobbyAction(move:$0,time:lobbyTime) },
                  interviewTime:interviewTime,ballHold:ballHold,palmUp:palmUp)
    activeEquipment = active
    fallback?.draw(pose,handshake:handshake)
    racket.position = athlete?.palms[pose.leftHanded ? 0 : 1] ?? pose[pose.racketHand]
    racket.orientation = active.orientation(pose,at:racket.position)
    if let raul, let athlete {
      // Handshakes use the shared prop in the non-greeting hand.
      racket.isEnabled = active == .shared && racketVisible
      raul.apply(pose,solver:athlete,grip:racket.position,racketFrame:racket.orientation,
                 showRacket:active == .integrated && racketVisible,plantedPortrait:plantedPortrait,
                 interviewTime:interviewTime,ballHold:ballHold,writing:writing)
    }
    if handshake {
      racket.position = athlete?.palms[0] ?? p[.leftHand]
      let axis = p.handshakeRacketAxis
      let across = simd_normalize(p[.rightHip]-p[.leftHip])
      let edge = simd_normalize(across-axis*simd_dot(across,axis))
      racket.orientation = simd_quatf(simd_float3x3(columns:(edge,axis,simd_cross(edge,axis))))
    }
    let hip = (p[.leftHip]+p[.rightHip])*0.5
    for (i, shadow) in footShadows.enumerated() {
      let foot = p[i == 0 ? .leftShoe : .rightShoe]
      var center = foot, height = max(0,foot.y-0.06), length: Float = 0.38
      if let sole = athlete?.soles[i] {
        // The contact shadow follows the lowest part of the actual shoe.
        // On a pivot it gathers under the toes as the heel lifts off court.
        let line = sole.toe-sole.heel
        let balance = 0.50+0.43*tanh((sole.heel.y-sole.toe.y)*13)
        center = sole.heel+line*balance
        height = max(0,min(sole.heel.y,sole.toe.y))
        length = hypot(line.x,line.z)+0.055-abs(balance-0.5)*0.24
        shadow.orientation = simd_quatf(angle:atan2(line.x,line.z),axis:[0,1,0])
      }
      let contact = max(0,1-height/0.25)
      shadow.isEnabled = contact > 0.03
      shadow.position = [center.x,0.011,center.z]
      shadow.scale = [0.21*contact,1,length*contact]
    }
    if !projected.isEmpty {
      stamp.isEnabled = false
      let chest = (p[.leftShoulder]+p[.rightShoulder])*0.5
      let key = Self.portraitKey
      func floorPoint(_ point: CourtPoint3D) -> CourtPoint3D {
        point-key*(point.y/key.y)
      }
      func shade(_ index: Int, _ a: CourtPoint3D, _ b: CourtPoint3D, _ width: Float) {
        let start = floorPoint(a), end = floorPoint(b), line = end-start
        let node = projected[index]
        node.position = (start+end)*0.5+[0,0.003,0]
        node.orientation = simd_quatf(angle:atan2(line.x,line.z),axis:[0,1,0])
        node.scale = [width,1,simd_length(line)*1.32+width*0.68]
      }
      shade(0,p[.leftShoe],p[.leftKnee],0.23)
      shade(1,p[.rightShoe],p[.rightKnee],0.23)
      shade(2,p[.leftKnee],p[.leftHip],0.30)
      shade(3,p[.rightKnee],p[.rightHip],0.30)
      shade(4,hip,chest,0.67)
      shade(5,chest,p[.head],0.38)
      shade(6,p[.leftShoulder],p[.leftElbow],0.23)
      shade(7,p[.rightShoulder],p[.rightElbow],0.23)
      shade(8,p[.leftElbow],p[.leftHand],0.19)
      shade(9,p[.rightElbow],p[.grip],0.19)
      projected[10].isEnabled = racketVisible
      if racketVisible { shade(10,racket.position,p[.strings],0.24) }
    } else if plantedPortrait && (model.usesRefinedCourtModel || model.usesTourPolish) {
      // The Court portrait's key light comes from above and camera-left.
      stamp.position = [hip.x+0.17,0.008,hip.z+0.13]
      stamp.scale = [0.51,1,1.23]
      stamp.orientation = .init(angle:0.83,axis:[0,1,0])
    } else {
      stamp.position = [hip.x,0.008,hip.z]
      stamp.scale = [0.96,1,0.65]
    }
  }
}

/// Kept for a device that fails to import the bundled USD. It allocates no
/// meshes or streaming buffers when the anatomical model loads successfully.
@MainActor private final class PrimitiveAthlete {
  let root = Entity()
  private let torso = Entity(), hips = Entity(), face = Entity()
  private let skin: SimpleMaterial, fabric: SimpleMaterial
  private let shorts = SimpleMaterial(color:UIColor(red:0.10,green:0.15,blue:0.19,alpha:1),roughness:0.9,isMetallic:false)
  private let white = SimpleMaterial(color:.white,roughness:0.87,isMetallic:false)
  private let garment: ReplayShorts
  private let sphere: MeshResource
  private let kit: AthleteKit
  private let side: Int
  private var pupils: [Entity] = []
  private let looseHair = Entity()
  private var mouth: [ModelEntity] = []
  private var skirt: ModelEntity?
  private var limbs: [ModelEntity] = []
  private var shoes: [Entity] = []

  init(kit: AthleteKit, side: Int, sphere: MeshResource) {
    self.kit = kit; self.side = side; self.sphere = sphere
    skin = SimpleMaterial(color:kit.skinTone.tint,roughness:0.85,isMetallic:false)
    fabric = SimpleMaterial(color:kit.color.tint,roughness:0.92,isMetallic:false)
    garment = ReplayShorts(material:shorts)
    for part in [torso, hips, face, garment.model] { root.addChild(part) }
    if kit.skort {
      let drape = ModelEntity(mesh:Self.profile([[0.248,-0.235,0.168],[0.241,-0.20,0.162],[0.19,-0.02,0.134],[0.166,0.06,0.113]]),materials:[fabric])
      skirt = drape
      hips.addChild(drape)
    }
    // Cross sections give the shirt a waist, rib cage and sloping shoulder seams.
    let jersey = Self.profile([
      [0.159,-0.27,0.115], [0.181,-0.245,0.119], [0.167,-0.085,0.110],
      [0.19,0.045,0.122], [0.218,0.146,0.136], [0.216,0.195,0.12],
      [0.173,0.226,0.109], [0.087,0.259,0.074]])
    torso.addChild(ModelEntity(mesh: jersey, materials: [Self.jerseyMaterial(color: kit.color.tint, base: fabric)]))
    if kit.model.isWoman { torso.scale = [0.92,1,0.98]; face.scale = [0.96,0.97,0.96] }
    if kit.shirt == .polo {
      for sign: Float in [-1,1] {
        let collar = ModelEntity(mesh: .generateBox(size:[0.066,0.068,0.012],cornerRadius:0.009), materials:[white])
        collar.position = [sign*0.046,0.218,-0.091]
        collar.orientation = simd_quatf(angle:sign * 0.52,axis:[0,0,1]); torso.addChild(collar)
      }
    }
    for x: Float in [-0.195,0.195] {
      ellipsoid(torso, [x,0.218,0], [0.087,0.068,0.099], kit.shirt == .sleeveless ? skin : fabric)
    }
    ellipsoid(face, [0, -0.148, 0.008], [0.063, 0.102, 0.063], skin)
    ellipsoid(torso, [0, 0.236, 0], [0.105, 0.030, 0.095], white)
    ellipsoid(torso, [0.12, 0.12, -0.124], [0.025, 0.011, 0.006], white)
    face.addChild(ModelEntity(mesh: Self.profile([[0.047,-0.12,0.064], [0.076,-0.095,0.084],
      [0.094,-0.035,0.099], [0.098,0.025,0.106], [0.094,0.082,0.10],
      [0.061,0.119,0.071], [0.004,0.138,0.006]]), materials: [skin]))
    for x: Float in [-0.096, 0.096] { ellipsoid(face, [x, -0.013,0], [0.015,0.028,0.017], skin) }
    let hair = SimpleMaterial(color: UIColor(red: 0.12, green: 0.081, blue: 0.065, alpha: 1), roughness: 1, isMetallic: false)
    face.addChild(looseHair)
    ellipsoid(looseHair, [0, 0.064, 0.012], [0.104, 0.091, 0.106], hair)
    if kit.model == .iconPlayer {
      for side: Float in [-1,1] {
        ellipsoid(looseHair,[side*0.081,-0.052,0.025],[0.034,0.122,0.072],hair)
      }
      let fringe = ellipsoid(looseHair,[-0.020,0.065,-0.077],[0.078,0.020,0.035],hair)
      fringe.orientation = simd_quatf(angle:0.30,axis:[0,0,1])
    } else if kit.model.isWoman {
      ellipsoid(face, [0,0.032,0.096], [0.057,0.070,0.063], hair)
      ellipsoid(looseHair, [0,-0.05,0.125], [0.042,0.090,0.043], hair)
    }
    if kit.prop == .visor { ellipsoid(face, [0,0.042,-0.089], [0.114,0.012,0.084], fabric) }
    if kit.prop != .plain { face.addChild(ModelEntity(mesh: Self.profile([[0.102,0.031,0.109], [0.104,0.050,0.111]]), materials: [white])) }
    ellipsoid(face, [0, -0.019, -0.099], [0.024, 0.034, 0.025], skin)
    for x: Float in [-0.039, 0.039] {
      ellipsoid(face, [x, 0.008, -0.094], [0.014, 0.0065, 0.008], white)
      let pupil = ModelEntity(mesh:sphere, materials:[hair])
      pupil.position = [x,0.008,-0.101]; pupil.scale = [0.0065,0.006,0.003]
      face.addChild(pupil); pupils.append(pupil)
    }
    for x: Float in [-0.038,0.038] {
      ellipsoid(face,[x,0.019,-0.097],[0.020,0.003,0.005],hair)
    }
    let lips = SimpleMaterial(color: UIColor(red:0.43,green:0.22,blue:0.18,alpha:1),roughness:0.85,isMetallic:false)
    for x: Float in [-0.014,0.014] {
      let corner = ModelEntity(mesh:sphere,materials:[lips])
      corner.position = [x,-0.062,-0.091]
      corner.scale = [0.015,0.0035,0.005]
      face.addChild(corner)
      mouth.append(corner)
    }
    // Each limb mesh is one unit long, with its proximal end at -0.5.
    func limb(_ sections: [(Float, Float)]) -> MeshResource {
      Self.profile(sections.map { CourtPoint3D($0.1, $0.0, $0.1 * 0.92) })
    }
    let thigh = limb([(-0.55,0.76),(-0.36,1.03),(0,1.0),(0.28,0.82),(0.53,0.68)])
    let cuff = limb([(-0.53,0.89),(-0.3,1.05),(0.37,1.05),(0.54,1.0)])
    let calf = limb([(-0.56,0.88),(-0.37,0.98),(-0.15,1.07),(0.22,0.64),(0.55,0.53)])
    let sock = limb([(-0.54,0.72),(0.12,0.86),(0.5,1.04)])
    let arm = limb([(-0.54,0.82),(-0.28,1.07),(0.05,0.96),(0.55,0.68)])
    let forearm = limb([(-0.56,1.02),(-0.28,1.08),(0.13,0.84),(0.54,0.61)])
    let meshes = [thigh, cuff, calf, sock, arm, cuff, forearm, cuff, sphere]
    for _ in 0..<2 {
      for (mesh, material) in zip(meshes, [skin, white, skin, white, skin, kit.shirt == .sleeveless ? skin : fabric, skin, white, skin]) {
        let part = ModelEntity(mesh: mesh, materials: [material])
        root.addChild(part); limbs.append(part)
      }
      let shoe = Entity(); root.addChild(shoe); shoes.append(shoe)
      ellipsoid(shoe, [0, 0.005, -0.046], [0.062, 0.065, 0.142], white)
      ellipsoid(shoe, [0, -0.038, -0.05], [0.064, 0.025, 0.145], shorts)
      ellipsoid(shoe, [0, 0.032, -0.089], [0.043, 0.035, 0.068], fabric)
      let laces = ReplayMeshLines()
      for row in 0..<3 {
        let z = -0.062 - Float(row)*0.022
        laces.line([-0.029,0.062,z],[0.028,0.062,z-0.013],radius: 0.003)
        laces.line([0.029,0.062,z],[-0.028,0.062,z-0.013],radius: 0.003)
      }
      shoe.addChild(laces.model(color: .white))
    }
  }

  /// UVs wrap the torso from the side seam. The knit, shoulder panels and hems turn with the shirt.
  private static func jerseyMaterial(color: UIColor, base: SimpleMaterial) -> SimpleMaterial {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1; format.opaque = true
    let bounds = CGRect(x: 0,y: 0,width: 512,height: 512)
    let image = UIGraphicsImageRenderer(size: bounds.size,format: format).image { renderer in
      let ctx = renderer.cgContext
      ctx.setFillColor(color.cgColor); ctx.fill(bounds)
      for x: CGFloat in [0,256,512] {
        let panel = UIBezierPath()
        panel.move(to: CGPoint(x: x-72,y: 0)); panel.addLine(to: CGPoint(x: x+72,y: 0))
        panel.addQuadCurve(to: CGPoint(x: x+21,y: 170),controlPoint: CGPoint(x: x+35,y: 94))
        panel.addLine(to: CGPoint(x: x+14,y: 510)); panel.addLine(to: CGPoint(x: x-14,y: 510))
        panel.addLine(to: CGPoint(x: x-21,y: 170)); panel.close()
        UIColor.black.withAlphaComponent(0.19).setFill(); panel.fill()
        UIColor.white.withAlphaComponent(0.50).setStroke(); panel.lineWidth = 2; panel.stroke()
      }
      ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.065).cgColor)
      ctx.setLineWidth(1)
      for y in stride(from: -12, through: 520, by: 5) {
        ctx.move(to: CGPoint(x: 0,y: y)); ctx.addLine(to: CGPoint(x: 512,y: y+12))
      }
      ctx.strokePath()
      ctx.setFillColor(UIColor.black.withAlphaComponent(0.15).cgColor)
      ctx.fill(CGRect(x: 0,y: 491,width: 512,height: 3))
    }
    guard let cg = image.cgImage, let texture = try? TextureResource.generate(from: cg, options: .init(semantic: .color)) else { return base }
    var result = base
    result.color = .init(tint: .white, texture: .init(texture))
    return result
  }

  /// Elliptical rings in ascending height, with normals following the change in radius.
  private static func profile(_ rings: [CourtPoint3D]) -> MeshResource {
    var vertices: [CourtPoint3D] = [], normals: [CourtPoint3D] = [], indices: [UInt32] = []
    let sides = 20, stride = 21
    var uv: [SIMD2<Float>] = []
    let firstY = rings[0].y, span = max(0.00001, rings[rings.count-1].y-firstY)
    for (row, ring) in rings.enumerated() {
      let tangent = rings[min(rings.count-1,row+1)] - rings[max(0,row-1)]
      for n in 0...sides {
        let u = Float(n) / Float(sides), a = 2 * Float.pi * u, c = cos(a), s = sin(a)
        vertices.append([ring.x*c, ring.y, ring.z*s])
        uv.append([u, 1 - (ring.y-firstY)/span])
        let dy = CourtPoint3D(tangent.x*c, tangent.y, tangent.z*s)
        let da = CourtPoint3D(-ring.x*s, 0, ring.z*c)
        normals.append(simd_normalize(simd_cross(dy, da)))
        if row > 0 && n < sides {
          let k = UInt32(row*stride+n), lower = k-UInt32(stride)
          indices += [lower,k,k+1, lower,k+1,lower+1]
        }
      }
    }
    let last = UInt32((rings.count-1) * stride)
    for n in 1..<(sides-1) {
      indices += [0, UInt32(n), UInt32(n+1), last, last+UInt32(n+1), last+UInt32(n)]
    }
    var mesh = MeshDescriptor()
    mesh.positions = MeshBuffers.Positions(vertices); mesh.normals = MeshBuffers.Normals(normals)
    mesh.textureCoordinates = .init(uv)
    mesh.primitives = .triangles(indices)
    return (try? MeshResource.generate(from: [mesh])) ?? .generateSphere(radius: 0.1)
  }

  @discardableResult private func ellipsoid(_ parent: Entity, _ at: CourtPoint3D, _ radii: CourtPoint3D, _ material: SimpleMaterial) -> ModelEntity {
    let node = ModelEntity(mesh: sphere, materials: [material])
    node.position = at; node.scale = radii; parent.addChild(node)
    return node
  }

  private func segment(_ node: Entity, _ a: CourtPoint3D, _ b: CourtPoint3D, _ radius: Float) {
    let d = b - a, length = max(0.0001, simd_length(d))
    node.position = (a + b) / 2
    node.scale = [radius, length, radius]
    node.orientation = simd_quatf(from: [0, 1, 0], to: d / length)
  }

  func draw(_ p: AthletePose, handshake: Bool) {
    garment.draw(p)
    let hip = (p[.leftHip] + p[.rightHip]) / 2
    let shoulder = (p[.leftShoulder] + p[.rightShoulder]) / 2
    let up = simd_normalize(shoulder - hip)
    func basis(_ x: CourtPoint3D) -> simd_quatf {
      let z = simd_normalize(simd_cross(x, up))
      return simd_quatf(simd_float3x3(columns: (simd_cross(up, z), up, z)))
    }
    hips.position = hip; hips.orientation = basis(p[.rightHip] - p[.leftHip])
    torso.position = (hip + shoulder) / 2; torso.orientation = basis(p[.rightShoulder] - p[.leftShoulder])
    face.position = p[.head]
    let forward = simd_quatf(angle: side == 0 ? 0 : .pi, axis: [0,1,0])
    let gaze = p.gaze
    face.orientation = simd_slerp(p.walking ? hips.orientation : forward, torso.orientation, 0.18)
      * simd_quatf(angle:-gaze.x * 0.82, axis:[0,1,0]) * simd_quatf(angle:gaze.y * 0.8,axis:[1,0,0])
    let wind = p.hairWind*(side == 0 ? Float(1) : -1)
    looseHair.orientation = simd_quatf(angle:(p.hairSway.x+wind.x*0.32)*0.30,axis:[0,0,1])
      * simd_quatf(angle:(p.hairSway.y-wind.y*0.32)*0.24,axis:[1,0,0])
    let localDrift = hips.orientation.inverse.act([p.hemDrift.x,0,p.hemDrift.y])
    skirt?.orientation = simd_quatf(angle:localDrift.x*3.4,axis:[0,0,1])
      * simd_quatf(angle:-localDrift.z*3.4,axis:[1,0,0])
    for (index, corner) in mouth.enumerated() {
      corner.position.y = -0.062+0.003*p.smile[index]-0.002*p.jawOpen
      corner.scale.y = 0.0035+0.005*p.jawOpen*p.portraitSpeech
      corner.position.x = (index == 0 ? -1 : 1)*(0.014-0.003*p.lipRound*p.portraitSpeech)
      corner.orientation = simd_quatf(angle:(index == 0 ? -1 : 1)*0.36*p.smile[index],axis:[0,0,1])
    }
    for (index, pupil) in pupils.enumerated() {
      pupil.position.x = (index == 0 ? -0.039 : 0.039) + gaze.x * 0.0035
      pupil.position.y = 0.008 + gaze.y * 0.003
    }
    for i in 0..<2 {
      let h = p[i == 0 ? .leftHip : .rightHip], k = p[i == 0 ? .leftKnee : .rightKnee]
      let foot = p[i == 0 ? .leftShoe : .rightShoe]
      let s = p[i == 0 ? .leftShoulder : .rightShoulder], e = p[i == 0 ? .leftElbow : .rightElbow]
      let hand = p[i == 0 ? .leftHand : .grip], j = i * 9
      segment(limbs[j], h + (k-h) * 0.41, k, 0.084)
      segment(limbs[j+1], foot + (k-foot)*0.33, foot + (k-foot)*0.37, 0.062)
      segment(limbs[j+2], k, foot, 0.066)
      segment(limbs[j+3], foot, foot + (k-foot) * 0.36, 0.060)
      segment(limbs[j+4], s + (e-s) * 0.36, e, kit.model.isWoman ? 0.054 : 0.062)
      segment(limbs[j+5], s, s + (e-s) * 0.46, 0.076)
      segment(limbs[j+6], e, hand, 0.048)
      segment(limbs[j+7], hand + (e-hand)*0.12, hand + (e-hand)*0.26, 0.045)
      limbs[j+8].position = hand; limbs[j+8].scale = [0.048, 0.060, 0.042]
      shoes[i].position = foot
      let facing = simd_quatf(angle: side == 0 ? 0 : .pi, axis: [0,1,0])
      let hipAxis = p[.rightHip] - p[.leftHip]
      let yaw = simd_quatf(angle: atan2(-hipAxis.z, hipAxis.x), axis: [0,1,0])
      let heading = p.walking ? facing*simd_quatf(angle:p.soleHeading?[i] ?? 0,axis:[0,1,0]) : simd_slerp(facing,yaw,0.32)
      shoes[i].orientation = heading * simd_quatf(angle:-p.heelPitch-(handshake || p.walking ? p.footRoll[i] : 0),axis:[1,0,0])
    }
  }
}

/// Batches thin court/net/racket pieces into one mesh per material.
@MainActor final class ReplayMeshLines {
  private var vertices: [CourtPoint3D] = []
  private var normals: [CourtPoint3D] = []
  private var indices: [UInt32] = []
  func panel(_ a: CourtPoint3D, _ b: CourtPoint3D, _ c: CourtPoint3D, _ d: CourtPoint3D,
             facing normal: CourtPoint3D) {
    let base = UInt32(vertices.count)
    vertices += [a,b,c,d]
    normals += Array(repeating:normal,count:4)
    if simd_dot(simd_cross(b-a,c-a),normal) >= 0 {
      indices += [base,base+1,base+2,base,base+2,base+3]
    } else {
      indices += [base,base+2,base+1,base,base+3,base+2]
    }
  }
  func line(_ a: CourtPoint3D, _ b: CourtPoint3D, radius: Float) {
    let axis = simd_normalize(b-a)
    let ref: CourtPoint3D = abs(axis.y) < 0.9 ? [0,1,0] : [1,0,0]
    let u = simd_normalize(simd_cross(axis, ref)), v = simd_cross(axis, u)
    let base = UInt32(vertices.count)
    for i in 0..<6 {
      let t = Float(i) * .pi / 3
      let n = u*cos(t) + v*sin(t)
      vertices += [a+n*radius, b+n*radius]; normals += [n,n]
      let k = base + UInt32(i * 2), next = base + UInt32((i+1)%6 * 2)
      indices += [k,next,k+1,next,next+1,k+1]
    }
  }
  /// Sweep a smooth fabric surface through the shoulder or knee without a joint seam.
  func sleeve(_ rings: [(center: CourtPoint3D, radius: Float)]) {
    let base = UInt32(vertices.count)
    let sectors = 12
    for (row, ring) in rings.enumerated() {
      let before = rings[max(0,row-1)].center, after = rings[min(rings.count-1,row+1)].center
      let axis = simd_normalize(after-before)
      let across = simd_normalize(simd_cross(axis,CourtPoint3D(1,0,0)))
      let around = simd_cross(axis,across)
      for i in 0..<sectors {
        let angle = Float(i)*2 * .pi / Float(sectors)
        let normal = across*cos(angle)+around*sin(angle)
        vertices.append(ring.center+normal*ring.radius)
        normals.append(normal)
        if row > 0 {
          let n = UInt32(sectors), upper = base+UInt32(row*sectors+i)
          let next = base+UInt32(row*sectors+(i+1)%sectors)
          indices += [upper-n,next-n,upper,next-n,next,upper]
        }
      }
    }
  }
  func box(center: CourtPoint3D, size: CourtPoint3D) {
    let axes: [CourtPoint3D] = [[1,0,0], [0,1,0], [0,0,1]]
    for a in 0..<3 {
      for sign: Float in [-1,1] {
        let normal = axes[a] * sign
        let u = axes[(a+1)%3] * sign, v = axes[(a+2)%3]
        let origin = center + normal * size / 2
        let base = UInt32(vertices.count)
        vertices += [origin-(u+v)*size/2, origin+(u-v)*size/2, origin+(u+v)*size/2, origin+(-u+v)*size/2]
        normals += Array(repeating: normal, count: 4)
        indices += [base,base+1,base+2,base,base+2,base+3]
      }
    }
  }

  /// Elliptical cross-sections from the base up. The changing radius gives a
  /// seated spectator a waist, shoulders and jaw without more draw calls.
  func contour(_ origin: CourtPoint3D, rings: [(y: Float, x: Float, z: Float, lean: Float)], sectors: Int = 10) {
    let base = UInt32(vertices.count)
    for (row,ring) in rings.enumerated() {
      let lo = rings[max(0,row-1)], hi = rings[min(rings.count-1,row+1)]
      for i in 0..<sectors {
        let a = 2*Float.pi*Float(i)/Float(sectors), c = cos(a), s = sin(a)
        vertices.append(origin+[c*ring.x,ring.y,s*ring.z+ring.lean])
        let tangent = CourtPoint3D(-s*ring.x,0,c*ring.z)
        let slope = CourtPoint3D(c*(hi.x-lo.x),hi.y-lo.y,s*(hi.z-lo.z)+hi.lean-lo.lean)
        normals.append(simd_normalize(simd_cross(slope,tangent)))
        if row > 0 {
          let upper = base + UInt32(row*sectors+i), next = base + UInt32(row*sectors+(i+1)%sectors)
          let n = UInt32(sectors)
          indices += [upper-n,upper,next,upper-n,next,next-n]
        }
      }
    }
  }

  func oval(_ center: CourtPoint3D, radii: CourtPoint3D, sectors: Int = 8, rings: Int = 4) {
    let base = UInt32(vertices.count)
    for row in 0...rings {
      let phi = Float(row) * .pi / Float(rings)
      for i in 0..<sectors {
        let a = 2 * Float.pi * Float(i) / Float(sectors)
        let n = CourtPoint3D(sin(phi)*cos(a),cos(phi),sin(phi)*sin(a))
        vertices.append(center + radii*n); normals.append(simd_normalize(n / radii))
        if row > 0 {
          let k = base + UInt32(row*sectors+i), next = base + UInt32(row*sectors+(i+1)%sectors), prev = UInt32(sectors)
          indices += [k-prev,next-prev,k, next-prev,next,k]
        }
      }
    }
  }
  // A level outsole and separate toe box and instep, with the heel
  // and ball of the foot resting on the same surface.
  func dressShoe(_ leg: OfficialFit.Leg) {
    let start = vertices.count
    contour(.zero,rings:[(0,0.053,0.127,-0.052),(0.006,0.059,0.133,-0.052),
      (0.019,0.059,0.133,-0.052),(0.022,0.056,0.129,-0.052),
      (0.039,0.056,0.125,-0.052),(0.051,0.055,0.114,-0.045),
      (0.069,0.053,0.087,-0.023),(0.087,0.052,0.068,-0.005),
      (0.104,0.049,0.057,0),(0.112,0.047,0.055,0)],sectors:24)
    let turn = simd_quatf(angle:leg.yaw,axis:[0,1,0])
    for i in start..<vertices.count {
      vertices[i] = leg.sole+turn.act(vertices[i])
      normals[i] = turn.act(normals[i])
    }
  }

  func descriptor() -> MeshDescriptor {
    var descriptor = MeshDescriptor()
    descriptor.positions = MeshBuffers.Positions(vertices)
    descriptor.normals = MeshBuffers.Normals(normals)
    descriptor.primitives = .triangles(indices)
    return descriptor
  }
  func model(color: UIColor) -> ModelEntity {
    let entity = ModelEntity()
    if let mesh = try? MeshResource.generate(from: [descriptor()]) {
      entity.model = ModelComponent(mesh: mesh, materials: [SimpleMaterial(color: color, roughness: 0.75, isMetallic: false)])
    }
    return entity
  }
}
