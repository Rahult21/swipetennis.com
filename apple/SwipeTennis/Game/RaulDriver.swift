import Foundation
import RealityKit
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
  private static let portraitShader = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle: .main) }
    .map { CustomMaterial.SurfaceShader(named: "raulPortrait", in: $0) }
  private var faces: [(ModelEntity, Int)] = []
  private var expression = SIMD4<Float>.zero
  private var indices = [[Int]]()
  private let names = [
    "root", "pelvis", "spine", "chest", "neck", "head", "clavicleR", "upperArmR", "forearmR",
    "handR", "thighR", "shinR", "footR", "toeR", "clavicleL", "upperArmL", "forearmL", "handL",
    "thighL", "shinL", "footL", "toeL", "shortsR", "shortsL", "racket",
  ]
  private var bind = [V3](repeating: .zero, count: 25)
  init?() {
    guard let url = Bundle.main.url(forResource: AthleteModel.raul.meshName, withExtension: "usdz"),
      let asset = try? Entity.load(contentsOf: url)
    else { return nil }
    root = asset
    func visit(_ entity: Entity) {
      if let model = entity as? ModelEntity, !model.jointNames.isEmpty {
        let ids = model.jointNames.compactMap {
          names.firstIndex(of: String($0.split(separator: "/").last ?? ""))
        }
        guard Set(ids).count == names.count, ids.count == model.jointTransforms.count else {
          return
        }
        for (j, i) in ids.enumerated() { bind[i] = model.jointTransforms[j].translation }
        if let shader = Self.portraitShader, var component = model.model {
          for (slot, material) in component.materials.enumerated() {
            guard let base = material as? PhysicallyBasedMaterial, base.baseColor.texture != nil,
                  var face = try? CustomMaterial(from: base, surfaceShader: shader) else { continue }
            face.custom.value = .zero
            component.materials[slot] = face
            faces.append((model, slot))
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

  /// Anatomical solver targets in metres, calibrated to the visible skinned asset.
  var courtAnchors: [AnatomicalAthlete.Joint: CourtPoint3D] {
    let flip = Self.courtBasis
    var fit = Dictionary(uniqueKeysWithValues:Self.jointMap.map { ($0.1,flip.act(bind[$0.0])) })
    fit[.palmR] = flip.act(bind[24])
    fit[.palmL] = flip.act(bind[17]+[0,-0.065,0.015])
    fit[.gripAxisR] = flip.act(bind[24]+Self.shaft*0.055)
    fit[.gripAxisL] = fit[.palmL]! + flip.act(V3(-Self.shaft.x,Self.shaft.y,Self.shaft.z)*0.055)
    fit[.eyeL] = flip.act(bind[5]+[0.037,0.105,0.086])
    fit[.eyeR] = flip.act(bind[5]+[-0.037,0.105,0.086])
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
             racketFrame: simd_quatf, showRacket: Bool) {
    let glance = max(-5, min(5, ((p.eyeTarget ?? p.gaze).x - p.gaze.x) * 32))
    let next = (SIMD4(p.blink, p.smile.x, p.smile.y, glance) * Float(32)).rounded(.toNearestOrAwayFromZero) / Float(32)
    if next != expression {
      for (node, slot) in faces {
        guard var component = node.model,
              var face = component.materials[slot] as? CustomMaterial else { continue }
        face.custom.value = next
        component.materials[slot] = face
        node.model = component
      }
      expression = next
    }

    let origin = solver.solvedJoint(.pelvis).point
    root.position = origin
    var posed = [Transform](repeating:Transform(),count:names.count)
    func put(_ i: Int, _ point: V3, _ rotation: Q) {
      posed[i] = Transform(scale:.one,rotation:rotation,translation:point-origin)
    }
    for (native,joint) in Self.jointMap {
      let solved = solver.solvedJoint(joint)
      put(native,solved.point,solved.rotation*Self.courtBasis)
    }
    for (foot,footJoint,thigh,thighJoint,hem,hemJoint) in [
      (12,Joint.footR,10,Joint.thighR,22,Joint.hemR),(20,.footL,18,.thighL,23,.hemL)
    ] {
      let ankle = solver.solvedJoint(footJoint)
      let shoe = ankle.rotation*footBasis(foot)
      put(foot,ankle.point,shoe)
      put(foot+1,ankle.point+shoe.act(bind[foot+1]-bind[foot]),shoe)
      let leg = solver.solvedJoint(thighJoint)
      let fabric = solver.solvedJoint(hemJoint)
      let thighFrame = leg.rotation*Self.courtBasis
      put(hem,leg.point+thighFrame.act(bind[hem]-bind[thigh]),fabric.rotation*Self.courtBasis)
    }
    put(24,grip,racketFrame*Self.racketBasis.inverse)
    if !showRacket { posed[24].scale = .init(repeating:0.00001) }
    for (model, ids) in zip(nodes,indices) { model.jointTransforms = ids.map { posed[$0] } }
  }
}
