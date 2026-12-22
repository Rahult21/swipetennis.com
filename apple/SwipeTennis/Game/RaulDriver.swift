import Foundation
import RealityKit
import CoreGraphics
import simd
import Metal

private typealias V3 = SIMD3<Float>
private typealias Q = simd_quatf
private func norm3(_ v: V3) -> V3 { simd_length(v) > 0.0001 ? simd_normalize(v) : [0, 1, 0] }
private func basis(_ x: V3, _ y: V3) -> Q {
  let u = norm3(x)
  let w = norm3(simd_cross(u, y))
  return Q(simd_float3x3(columns: (u, simd_cross(w, u), w)))
}
@MainActor final class RaulDriver {
  let root: Entity
  private var nodes = [ModelEntity]()
  private let showcase: Bool
  private var fittedRig = false
  private(set) var marker: RaulLobbyHands.Marker.Placement?
  private static var source: Entity?
  private static var portraitSource: Entity?
  // The studio and home use the same polo. Court materials retain their
  // own slots. Only autograph scenes use the narrow writing grip.
  private enum Surface { case court, polo, autograph }
  private static var surfaces: [Surface:(mesh:MeshResource,helpers:Bool)] = [:]
  private static let rootMap = makeRootMap(showcase:false)
  private static let portraitRoots = makeRootMap(showcase:true)
  private static func makeRootMap(showcase: Bool) -> TextureResource? {
    let width = RaulHair.columns+1
    guard let provider = CGDataProvider(data:Data(RaulHair.rootPixels(showcase:showcase)) as CFData),
          let image = CGImage(width:width,height:1,bitsPerComponent:8,bitsPerPixel:32,
                              bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),
                              provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
    else { return nil }
    return try? TextureResource.generate(from:image,options:.init(semantic:.raw))
  }
  private var rootedHair = false
  private var hairSlots = [(ModelEntity,Int)]()
  private var lastSway = SIMD2<Float>.zero
  private static let portraitShaders = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle: .main) }
    .map { library in
      (standard: CustomMaterial.SurfaceShader(named:"raulPortrait",in:library),
       limbs: CustomMaterial.SurfaceShader(named:"raulLimbs",in:library),
       hair: CustomMaterial.SurfaceShader(named:"raulHair",in:library),
       movement: CustomMaterial.GeometryModifier(named:"raulHairMovement",in:library))
    }
  private var faces: [(ModelEntity, Int)] = []
  private var expression = SIMD4<Float>.zero
  private var cloth = [(ModelEntity,Int)]()
  private var skin = [(ModelEntity,Int)]()
  private var shownLoad: CourtFabricLoad?
  private var shownSweat: Float = -1
  private var indices = [[Int]]()
  private static let bodyNames = [
    "root", "pelvis", "spine", "chest", "neck", "head", "clavicleR", "upperArmR", "forearmR",
    "handR", "thighR", "shinR", "footR", "toeR", "clavicleL", "upperArmL", "forearmL", "handL",
    "thighL", "shinL", "footL", "toeL", "shortsR", "shortsL", "racket",
    "curl00", "curl01", "curl02", "curl10", "curl11", "curl12",
    "curl20", "curl21", "curl22", "curl30", "curl31", "curl32", "opposition",
  ]
  private static let faceNames = RaulExpression.Control.allCases.map(\.rawValue)
  private let names = bodyNames + faceNames
  private var skinnedFace = false
  private lazy var bind = [V3](repeating: .zero, count: names.count)
  // Keep the studio fit isolated. Both variants use the native face,
  // skin weights, hair and expression rig from the same asset.
  init?(kit: AthleteKit, showcase: Bool, signing: Bool) {
    self.showcase = showcase
    let stock = kit.isRaulPortrait
    let surface: Surface = signing ? .autograph : (showcase ? .polo : .court)
    let kit = showcase ? kit.raulShowcaseKit : kit
    var template = showcase ? Self.portraitSource : Self.source
    if template == nil,
       let url = Bundle.main.url(forResource: AthleteModel.raul.meshName, withExtension: "usdz"),
       let asset = try? Entity.load(contentsOf: url) {
      func fit(_ entity: Entity) {
        if let model = entity as? ModelEntity, !model.jointNames.isEmpty {
          CourtAvatarFit.refine(model,athlete:.raul,raulShowcase:showcase)
          if #available(iOS 18, *) {
            if let shaders = Self.portraitShaders,
               var hair = try? CustomMaterial(surfaceShader:shaders.hair,geometryModifier:shaders.movement,lightingModel:.lit) {
              // Tag the added material independently of the imported slot order.
              hair.custom.value = [0,0,0,1]
              CourtAvatarFit.fitRaulHair(model,material:hair,showcase:showcase)
            }
            CourtAvatarFit.bindRaulFace(model)
          }
        }
        for child in entity.children { fit(child) }
      }
      fit(asset)
      if showcase { Self.portraitSource = asset } else { Self.source = asset }
      template = asset
    }
    guard let asset = template?.clone(recursive:true) else { return nil }
    root = asset
    func visit(_ entity: Entity) {
      if let model = entity as? ModelEntity, !model.jointNames.isEmpty {
        var ids = model.jointNames.compactMap {
          names.firstIndex(of: String($0.split(separator: "/").last ?? ""))
        }
        let unique = Set(ids)
        guard ids.count == model.jointTransforms.count, unique.count == ids.count,
              unique.isSuperset(of:Self.bodyNames.indices),
              ids.count == Self.bodyNames.count || ids.count == names.count else { return }
        skinnedFace = skinnedFace || ids.count == names.count
        for (j, i) in ids.enumerated() { bind[i] = model.jointTransforms[j].translation }
        if stock, #available(iOS 18, *) {
          // Some RealityKit versions retain the original skeleton when a
          // mesh is replaced. Retry with that layout so an optional elbow
          // helper cannot discard the fitted hands, bands and garments.
          for supported in [true,false] {
            let entry = Self.surfaces[surface]
            if supported && entry?.helpers == false { continue }
            let cached = entry?.helpers == supported ? entry?.mesh : nil
            guard let mesh = cached ?? CourtAvatarFit.raulGarments(model,supportJoints:supported,signing:signing),
                  var fitted = model.model else { continue }
            let transforms = model.jointTransforms
            let original = fitted
            fitted.mesh = mesh
            model.model = fitted
            let extended = names+["elbowR","elbowL"]
            let updated = model.jointNames.compactMap {
              extended.firstIndex(of:String($0.split(separator:"/").last ?? ""))
            }
            let rest = updated.compactMap { id -> Transform? in
              let source = id < names.count ? id : (id == names.count ? 8 : 16)
              return ids.firstIndex(of:source).map { transforms[$0] }
            }
            let expected = supported ? unique.union([names.count,names.count+1]) : unique
            if updated.count == model.jointNames.count, rest.count == expected.count,
               Set(updated) == expected {
              ids = updated
              model.jointTransforms = rest
              Self.surfaces[surface] = (mesh,supported)
              fittedRig = true
              break
            } else {
              model.model = original
              model.jointTransforms = transforms
            }
          }
        }
        if var component = model.model {
          let extra = showcase ? model.components[CourtAvatarFit.PortraitSlots.self]?.names : nil
          let fittedHair = component.materials.contains { ($0 as? CustomMaterial)?.custom.value.w == 1 }
          let parts = model.children.map(\.name).filter { $0 != "Skeleton" }
          for (slot, material) in component.materials.enumerated() {
            if let hair = material as? CustomMaterial, hair.custom.value.w == 1 {
              hairSlots.append((model,slot))
              continue
            }
            guard var base = material as? PhysicallyBasedMaterial else { continue }
            let label: String
            if #available(iOS 18.0, *), let name = extra?[slot] ?? material.name { label = name }
            else { label = slot < parts.count ? parts[slot] : model.name }
            if AnatomicalAthlete.accessorySurfaces.contains(label) {
              component.materials[slot] = AnatomicalAthlete.material(label,kit:kit)
              continue
            }
            let part = label.split(separator:"_").first.map(String.init) ?? label
            if part == "Wristbands", showcase || kit.accessories.terryWristbands {
              component.materials[slot] = AnatomicalAthlete.material("Wristband",kit:kit)
              continue
            }
            if var apparel = AnatomicalAthlete.apparelMaterial(part,kit:kit,base:base) {
              if fittedRig, part == "Shorts", var fabric = apparel as? CustomMaterial {
                // These two yoke flags are mutually exclusive on the tour.
                // Their combination identifies the lobby cut in tourApparel.
                fabric.custom.value.w = Float(Int(fabric.custom.value.w) | 4096 | 8192)
                apparel = fabric
              }
              if TourApparel.followsPose(part) { cloth.append((model,slot)) }
              component.materials[slot] = apparel
              continue
            }
            if kit.skinTone != .honey, ["Head","Neck","Ears","EarInset","Helix","Arms","Palms","Fingers","Thumbs","Legs"].contains(part) {
              base.baseColor.tint = kit.skinTone.pigment
            }
            component.materials[slot] = base
            let digits = fittedRig && (part == "Fingers" || part == "Palms" || part == "Thumbs")
            if digits || part == "Arms" || part == "Legs", let shaders = Self.portraitShaders,
               base.baseColor.texture != nil,
               var limb = try? CustomMaterial(from:base,surfaceShader:shaders.limbs) {
              let arm: Float = fittedRig ? 2 : 1
              let leg: Float = fittedRig ? -3 : (showcase ? -2 : -1)
              let surface: Float = digits ? (part == "Thumbs" ? 4 : 3) : (part == "Arms" ? arm : leg)
              limb.custom.value = [surface,kit.model.limbHair,0,0]
              if #available(iOS 27, *) { limb.custom.value.w = 1 }
              skin.append((model,slot))
              component.materials[slot] = limb
              continue
            }
            let head = part == "Head"
            if base.baseColor.texture != nil, let shaders = Self.portraitShaders,
               var face = try? CustomMaterial(from:base,surfaceShader:shaders.standard) {
              let skinDetail = ["Head","Neck","Ears","EarInset","Helix"].contains(part)
              face.custom.value = [fittedRig && skinDetail ? 1024 : 0,0,0,0]
              if head, fittedHair, let map = showcase ? Self.portraitRoots : Self.rootMap {
                face.custom.texture = .init(map)
                rootedHair = true
              }
              component.materials[slot] = face
              if head { faces.append((model,slot)) }
            }
          }
          model.model = component
        }
        nodes.append(model)
        indices.append(ids)
      }
      for child in entity.children { visit(child) }
    }
    visit(root)
    guard !nodes.isEmpty else { return nil }
  }

  private typealias Joint = AnatomicalAthlete.Joint
  // The imported rig faces +Z. The shared anatomical bind faces -Z.
  private static let courtBasis = Q(angle:.pi,axis:[0,1,0])
  // The sculpted fingers form a tunnel across the palm, from the little
  // finger to the index. The racket in the source file points down the arm.
  private static let palmCenter = V3(-0.314,0.951,0.065)
  private static let fingerAxis = norm3([-0.135,0,1])
  private static let shaft = norm3([-0.245,-0.964,0.105])
  private static let racketBasis = basis(norm3(simd_cross(shaft,[1.28,0,1])),shaft)
  // Grip-to-centre distance measured on the native Strings mesh.
  static let stringReach: Float = 0.45
  private static let jointMap: [(Int,Joint)] = [
    (1,.pelvis),(2,.waist),(3,.chest),(4,.neck),(5,.head),
    (6,.clavR),(7,.upperArmR),(8,.forearmR),(9,.handR),(10,.thighR),(11,.shinR),(12,.footR),
    (14,.clavL),(15,.upperArmL),(16,.forearmL),(17,.handL),(18,.thighL),(19,.shinL),(20,.footL),
  ]

  private func footBasis(_ foot: Int) -> Q {
    let splay = bind[foot+1]-bind[foot]
    return Q(angle:.pi-atan2(splay.x,splay.z),axis:[0,1,0])
  }

  private func plantedRotation(_ joint: Int, end: Int, point: V3, nextPoint: V3, forward: V3) -> Q {
    // Keep the kneecap facing along the shoe. Project that heading into
    // each bone's frame so the bind asymmetry cannot introduce ankle roll.
    func frame(up axis: V3, forward: V3) -> Q {
      let up = norm3(axis)
      return basis(simd_cross(up,forward),up)
    }
    let source = frame(up:bind[joint]-bind[end],forward:[0,0,1])
    let target = frame(up:point-nextPoint,forward:forward)
    return target*source.inverse
  }

  /// Anatomical solver targets in metres, calibrated to the visible skinned asset.
  var courtAnchors: [AnatomicalAthlete.Joint: CourtPoint3D] {
    let flip = Self.courtBasis
    var fit = Dictionary(uniqueKeysWithValues:Self.jointMap.map { ($0.1,flip.act(bind[$0.0])) })
    // Center the head over the collar. The eye anchors
    // follow the same pivot through a turn.
    fit[.head] = flip.act(bind[5]+[0,-0.011,-0.006])
    if showcase {
      fit[.head]!.y -= RaulPortraitFit.headDrop
      fit[.upperArmL]!.x -= RaulPortraitFit.shoulderSpread
      fit[.upperArmR]!.x += RaulPortraitFit.shoulderSpread
    }
    fit[.palmR] = flip.act(Self.palmCenter)
    fit[.palmL] = flip.act([0.263,0.954,0.060])
    fit[.gripAxisR] = flip.act(Self.palmCenter+Self.fingerAxis*0.055)
    fit[.gripAxisL] = fit[.palmL]! + flip.act(norm3([0.35,0,1])*0.055)
    let scale = CourtGarmentFit.raulHeadScale
    fit[.eyeL] = fit[.head]! + flip.act([0.037,0.105,0.086])*scale
    fit[.eyeR] = fit[.head]! + flip.act([-0.037,0.105,0.086])*scale
    // Flat outsole contact measured at the front and back of each shoe.
    for (foot,toe,heel) in [(12,Joint.toeR,Joint.heelR),(20,.toeL,.heelL)] {
      let ankle = flip.act(bind[foot])
      fit[toe] = ankle+[0,-0.0888,-0.174]
      fit[heel] = ankle+[0,-0.0888,0.0875]
    }
    return fit
  }

  /// Fit the hand targets to Raul's native string reach before solving the arms.
  /// Keep the support hand with the corrected handle on a two-handed stroke.
  static func gripPose(_ pose: AthletePose) -> AthletePose {
    guard pose.contactWeight > 0 else { return pose }
    let hand = pose.racketHand
    let toStrings = pose[.strings]-pose[hand]
    let reach = simd_length(toStrings)
    guard reach > 0.001 else { return pose }
    let shift = toStrings*(1-stringReach/reach)*pose.contactWeight
    var fit = pose
    fit[hand] += shift
    fit[pose.leftHanded ? .grip : .leftHand] += shift*pose.supportGrip
    return fit
  }

  static func racketFrame(_ pose: AthletePose, at grip: CourtPoint3D) -> simd_quatf {
    let frame = pose.racketOrientation(at:grip)
    let target = pose[.strings]-grip
    guard pose.contactWeight > 0, simd_length_squared(target) > 0.0001 else { return frame }
    let steer = Q(from:frame.act([0,1,0]),to:simd_normalize(target))
    return simd_slerp(frame,steer*frame,pose.contactWeight)
  }

  func apply(_ p: AthletePose, solver: AnatomicalAthlete, grip: CourtPoint3D,
             racketFrame: simd_quatf, showRacket: Bool, plantedPortrait: Bool,
             interviewTime: Float? = nil, ballHold: Float = 0,
             writing: RaulLobbyHands.Marker.Target? = nil) {
    let features = RaulExpression(p)
    let sway = RaulHair.movement(p)
    if sway != lastSway {
      for (node,slot) in hairSlots {
        guard var component = node.model,
              var hair = component.materials[slot] as? CustomMaterial else { continue }
        hair.custom.value = [sway.x,sway.y,0,1]
        component.materials[slot] = hair
        node.model = component
      }
      lastSway = sway
    }
    let load = CourtFabricLoad(p)
    if load != shownLoad {
      for (node,slot) in cloth {
        guard var component = node.model else { continue }
        TourApparel.apply(load,to:&component.materials[slot])
        node.model = component
      }
      shownLoad = load
    }
    let sweat = (min(1,max(0,p.exertion))*16).rounded()/16
    if sweat != shownSweat {
      for (node,slot) in skin {
        guard var component = node.model,
              var limb = component.materials[slot] as? CustomMaterial else { continue }
        limb.custom.value.z = sweat
        component.materials[slot] = limb
        node.model = component
      }
      shownSweat = sweat
    }
    // Glance is integral, even when looking left. Reserve the lower
    // half of its fractional range for moisture without moving the iris.
    let next = features.material(blink:features.blink,skinned:skinnedFace,
                                 glance:features.packedGlance,sweat:sweat,roots:rootedHair)
    if next != expression {
      for (node, slot) in faces {
        guard var component = node.model,
              var face = component.materials[slot] as? CustomMaterial else { continue }
        face.custom.value = next
        if fittedRig { face.custom.value.x += 1024 }
        component.materials[slot] = face
        node.model = component
      }
      expression = next
    }

    let origin = solver.solvedJoint(.pelvis).point
    root.position = origin
    var posed = [Transform](repeating:Transform(),count:names.count+(fittedRig ? 2 : 0))
    func put(_ i: Int, _ point: V3, _ rotation: Q) {
      posed[i] = Transform(scale:.one,rotation:rotation,translation:point-origin)
    }
    for (native,joint) in Self.jointMap {
      let solved = solver.solvedJoint(joint)
      put(native,solved.point,solved.rotation*Self.courtBasis)
    }
    if p.fittedMatch && !plantedPortrait && p.walkWeight == 0 {
      // The native spine has independent, absolute joint transforms.
      // Reorient the jersey around the collar so neither the neck seam
      // nor the solved shoulder sockets, hands, racket or feet are moved.
      // The waist frame already follows the measured hip-to-shoulder axis.
      let spine = posed[2].rotation.act([0,1,0])
      let chest = posed[3].rotation
      let ribs = RaulTorso.ribs(chest:chest,spine:spine)
      let collar = bind[4]-bind[3]
      posed[3].translation += chest.act(collar)-ribs.act(collar)
      posed[3].rotation = ribs
      let width = RaulTorso.waistWidth(hips:posed[1].rotation,ribs:ribs)
      posed[2].scale = [width,1,width]
      // This mesh has no deltoid joint. Carry the sleeve's intermediate
      // clavicle weights around the socket as the arm rises. Use the
      // outside of the shoulder even when the arm passes straight up.
      for arm in [7,15] {
        let socket = posed[arm].translation
        let direction = norm3(posed[arm+1].translation-socket)
        let height = simd_dot(direction,spine)
        if p.serviceArmWeight > 0 {
          // Ease sleeve twist independently of the elbow and grip as
          // the tossing arm folds back against the shirt.
          posed[arm].rotation = RaulTorso.serveSleeve(rotation:posed[arm].rotation,ribs:ribs,
            rest:norm3(bind[arm+1]-bind[arm]),direction:direction,weight:p.serviceArmWeight)
        }
        let lift = min(1,max(0,(height+0.32)/1.20))
        guard lift > 0 else { continue }
        let amount = lift*lift*(3-2*lift)
        let sign: Float = arm == 7 ? -1 : 1
        let cap = ribs*Q(angle:sign*(0.68+0.65*lift),axis:[0,0,1])
        let clav = arm-1
        let previous = posed[clav]
        let rotation = simd_slerp(previous.rotation,cap,amount)
        let offset = (rotation*previous.rotation.inverse).act(previous.translation-socket)
        posed[clav].translation = socket+offset
        posed[clav].rotation = rotation
      }
    }
    // Hair, ears and the face share this joint in every presentation.
    posed[5].scale = V3(repeating:CourtGarmentFit.raulHeadScale)
    let pelvisForward = solver.solvedJoint(.pelvis).rotation.act([0,0,-1])
    let levelShorts = Q(angle:atan2(-pelvisForward.x,-pelvisForward.z),axis:[0,1,0])*Self.courtBasis
    for (foot,footJoint,thigh,thighJoint,shinJoint,hem,hemJoint) in [
      (12,Joint.footR,10,Joint.thighR,Joint.shinR,22,Joint.hemR),
      (20,.footL,18,.thighL,.shinL,23,.hemL)
    ] {
      let ankle = solver.solvedJoint(footJoint)
      let shoe = ankle.rotation*footBasis(foot)
      put(foot,ankle.point,shoe)
      put(foot+1,ankle.point+shoe.act(bind[foot+1]-bind[foot]),shoe)
      let leg = solver.solvedJoint(thighJoint)
      let fabric = solver.solvedJoint(hemJoint)
      var thighFrame = leg.rotation*Self.courtBasis
      let panel: Q
      if plantedPortrait {
        let knee = solver.solvedJoint(shinJoint).point
        let forward = ankle.rotation.act([0,0,-1])
        thighFrame = plantedRotation(thigh,end:thigh+1,point:leg.point,nextPoint:knee,forward:forward)
        let shin = plantedRotation(thigh+1,end:foot,point:knee,nextPoint:ankle.point,forward:forward)
        put(thigh,leg.point,thighFrame)
        put(thigh+1,knee,shin)
        // Keep both hems close to level in the planted lobby stance.
        // Their centres still follow the respective thigh pivots.
        panel = simd_slerp(levelShorts,thighFrame,0.20)
      } else {
        // Keep the opening nearly perpendicular to the moving thigh.
        // The pelvis weights above it already provide most of the drape.
        panel = simd_slerp(fabric.rotation*Self.courtBasis,thighFrame,0.94)
      }
      let cuff = V3(0,0.034,0)
      let center = leg.point+thighFrame.act(bind[hem]+cuff-bind[thigh])
      put(hem,center-panel.act(cuff),panel)
    }
    // This rig uses its own skinned mesh instead of the solver's mesh.
    // Keep each shorts opening fitted to the corresponding thigh.
    let profile = AthleteModel.raul.muscleProfile
    for i in [10,18,22,23] { posed[i].scale *= [1+profile,1,1+0.8*profile] }
    for i in [11,19] { posed[i].scale *= [1+0.57*profile,1,1+0.82*profile] }
    if plantedPortrait {
      let hemHeight = (posed[22].translation.y+posed[23].translation.y)*0.5
      posed[22].translation.y = hemHeight
      posed[23].translation.y = hemHeight
    }
    marker = nil
    if fittedRig, let writing {
      let placement = RaulLobbyHands.Marker.place(wrist:posed[9].translation+origin,rest:bind[9],
        rotation:posed[9].rotation,target:solver.cuppedBall+writing.offset,contact:writing.contact)
      posed[9].rotation = placement.rotation
      marker = placement
    }
    // Fold the support hand around the second grip during a backhand,
    // then release it for the toss, handshake and open-palm lobby poses.
    let restingCurl = min(0.32,p.fingerCurl[0]*0.52)
    let gripAmount = max(p.supportGrip,p.reactionFist,p.victoryLift)
    let closure = max(0.46*ballHold,max(restingCurl,gripAmount))*max(0,1-p.floorBrace)
    let relaxed = plantedPortrait ? p.relaxedFreeArm*max(0,1-gripAmount)*(1-ballHold) : 0
    // Relax the fingers in a cascade, letting the little finger curl most.
    let fan: [Float] = [-0.115,-0.032,0.039,0.112]
    // The fitted mesh already has a curved distal phalanx. Add just
    // enough flexion to stagger the fingertips when the hand is empty.
    let restingBend: [Float] = fittedRig ? [0.063,0.117,0.166,0.218] : [0.24,0.30,0.38,0.47]
    let relaxedJointBend: [Float] = [0.43,0.96,0.59]
    let gripJointBend: [Float] = [0.20,1.04,1.13]
    posed[17].rotation *= Q(angle:(fittedRig ? -0.12 : -0.38)*relaxed,axis:norm3([0,-1,0.24]))
    let wrist = posed[17]
    // Index leads the opening. The little finger folds back first.
    // Keep the wrist and every grip target on the existing arm solution.
    func opening(_ lag: Float) -> Float {
      guard let t = interviewTime, t > 1.53, t < 2.95 else { return 0 }
      func ease(_ u: Float) -> Float {
        let x = min(1,max(0,u))
        return x*x*(3-2*x)
      }
      return ease((t-1.53-lag)/0.40)*ease((2.95-lag-t)/0.53)
    }
    let extensionBend: [Float] = [0.034,0.064,0.124,0.195]
    let spread: [Float] = [-0.148,-0.038,0.053,0.149]
    for digit in 0..<4 {
      let open = opening(Float(digit)*0.038)
      var previous = 17
      for segment in 0..<3 {
        let joint = 25+digit*3+segment
        let parent = posed[previous]
        let pivot = parent.translation + parent.rotation.act(bind[joint]-bind[previous])
        let gripBend = closure*gripJointBend[segment]
        let looseBend = restingBend[digit]*relaxedJointBend[segment]
        let rest = gripBend+(looseBend-gripBend)*relaxed
        let bend = rest+(extensionBend[digit]*relaxedJointBend[segment]-rest)*open
        let curl = Q(angle:-bend,axis:norm3([0.35,0,1]))
        let base = fan[digit]*relaxed*(fittedRig ? 0.36 : 1)
        let turn = segment == 0 ? Q(angle:base+(spread[digit]-base)*open,axis:[1,0,0])*curl : curl
        posed[joint] = Transform(scale:.one,rotation:parent.rotation*turn,translation:pivot)
        previous = joint
      }
    }
    let thumb = wrist.translation + wrist.rotation.act(bind[37]-bind[17])
    let thumbOpen = opening(0.052)
    let opposition = Q(angle:0.28*closure-0.13*relaxed-0.14*thumbOpen,axis:[0,0,1])
    let thumbRest = Q(angle:-0.14*relaxed-0.19*thumbOpen,axis:[1,0,0])
    posed[37] = Transform(scale:.one,rotation:wrist.rotation*thumbRest*opposition,translation:thumb)
    put(24,grip,racketFrame*Self.racketBasis.inverse)
    if !showRacket { posed[24].scale = .init(repeating:0.00001) }
    if fittedRig {
      // Face controls inherit the head scale below. Preserve the height
      // of the eyes and soles as well as all equipment contact points.
      let r = RaulPortraitFit.lobbyRadius
      for i in [4,5,12,13,20,21] { posed[i].scale *= V3(r,1,r) }
    }
    if skinnedFace {
      let head = posed[5]
      for (i,control) in RaulExpression.Control.allCases.enumerated() {
        var joint = head
        joint.translation += head.rotation.act(features.offset(control)*head.scale)
        posed[Self.bodyNames.count+i] = joint
      }
    }
    if fittedRig {
      // Keep the pivot fixed at the solved elbow. Rotating the central
      // section halfway avoids collapsing its diameter during deep flexion.
      for (offset,i) in [8,16].enumerated() {
        var hinge = posed[i]
        hinge.rotation = simd_slerp(posed[i-1].rotation,posed[i].rotation,0.5)
        posed[names.count+offset] = hinge
      }
    }
    for (model, ids) in zip(nodes,indices) { model.jointTransforms = ids.map { posed[$0] } }
  }
}
