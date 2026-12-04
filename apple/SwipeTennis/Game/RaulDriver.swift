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
  var measure: ((Float, Float, SIMD3<Float>, Float) -> Void)?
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

  // Retarget the shared match solver to Raul's independent, root-relative joints.
  func apply(_ p: AthletePose, legs: [SolvedLeg], showRacket: Bool = true) {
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
    let original = (p[.rightHip] + p[.leftHip]) * 0.5
    let hip = (legs[0].hip + legs[1].hip) * 0.5
    let shift = hip - original
    let shoulders = (p[.leftShoulder] + p[.rightShoulder]) * 0.5 + shift
    let up = norm3(shoulders - hip)
    let pelvis = basis(p[.leftHip] - p[.rightHip], [0, 1, 0])
    let torso = p.raulUpperBodyRotation
    var t = [Transform](repeating: Transform(), count: 25)
    func put(_ i: Int, _ pos: V3, _ rot: Q) {
      t[i] = Transform(scale: .one, rotation: rot, translation: pos - hip)
    }
    func aim(_ i: Int, _ j: Int, _ start: V3, _ end: V3, _ frame: Q) -> Q {
      Q(from: norm3(frame.act(bind[j] - bind[i])), to: norm3(end - start)) * frame
    }
    root.position = hip
    put(1, hip, pelvis)
    put(2, hip + (shoulders - hip) * 0.32, simd_slerp(pelvis, torso, 0.32))
    // All three joints share one frame, even when the walk rotates past 180°.
    // Anchor the neck to the shirt so neither gaze nor court side can flip it.
    put(3, shoulders - up * 0.14, torso)
    put(4, shoulders + torso.act([0, 0.078, 0]), torso)
    put(5, shoulders + torso.act([0, 0.156, 0]), torso)
    for side in 0...1 {
      let right = side == 0
      let i = right ? 6 : 14
      let shoulder = shoulders + torso.act(right ? [-0.194, 0, 0] : [0.194, 0, 0])
      let elbow = (right ? p[.rightElbow] : p[.leftElbow]) + shift * 0.5
      let hand = right ? p[.grip] : p[.leftHand]
      let arm = aim(i + 1, i + 2, shoulder, elbow, torso)
      let sleeve = simd_slerp(torso, arm, 0.52)
      let lower = aim(i + 2, i + 3, elbow, hand, arm)
      let wrist = hand - lower.act(right ? (bind[24] - bind[9]) : V3(0, -0.065, 0.015))
      put(i, shoulder + sleeve.act(bind[i] - bind[i + 1]), sleeve)
      put(i + 1, shoulder, arm)
      put(i + 2, elbow, lower)
      put(i + 3, wrist, lower)
      let leg = legs[side]
      let socket = leg.hip
      let knee = leg.knee
      // Raul faces +Z at bind and has a splayed stance. Undo that toe-out
      // before applying the game's planted heading and heel roll.
      let toe = bind[i + 7] - bind[i + 6]
      let foot = leg.rotation * Q(angle: .pi - atan2(toe.x, toe.z), axis: [0, 1, 0])
      var ankle = leg.ankle
      let contact = leg.rotation.act([0, -0.089, -0.174])
      let heel = leg.rotation.act([0, -0.089, 0.087])
      ankle.y = leg.clearance - min(contact.y, heel.y)
      let upperLeg = aim(i + 4, i + 5, socket, knee, pelvis)
      let shin = aim(i + 5, i + 6, knee, ankle, foot)
      func flex(_ a: V3) -> Float {
        acos(max(-1, min(1, simd_dot(norm3(knee - socket), norm3(a - knee))))) * 180 / Float.pi
      }
      measure?(flex(leg.ankle), flex(ankle), ankle, leg.clearance)
      put(i + 4, socket, upperLeg)
      put(i + 5, knee, shin)
      put(i + 6, ankle, foot)
      put(i + 7, ankle + foot.act(bind[i + 7] - bind[i + 6]), foot)
      let hem = socket + upperLeg.act(bind[22 + side] - bind[i + 4])
      put(22 + side, hem, simd_slerp(pelvis, upperLeg, 0.90))
    }
    let shaft = norm3([-0.245, -0.964, 0.105])
    let across = norm3(simd_cross(shaft, [1.28, 0, 1]))
    let racket = p.racketOrientation(at: p[.grip]) * basis(across, shaft).inverse
    put(24, p[.grip], racket)
    if !showRacket { t[24].scale = .init(repeating: 0.00001) }
    for (m, ids) in zip(nodes, indices) { m.jointTransforms = ids.map { t[$0] } }
  }
}
