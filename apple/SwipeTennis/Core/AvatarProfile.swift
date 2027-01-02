import Foundation
import simd

/// Presentation data is derived from the stable player ID, never serialized into
/// matches or Cup packets. A skeleton, a surface and a movement style can vary
/// independently. In particular Sara uses the tour skeleton with her own atlas.
struct AvatarProfile {
  enum Skeleton { case tour, raul }
  enum Surface { case tour, sara, raul }
  enum Cut { case separates, dress, fittedPolo }

  let model: AthleteModel
  let skeleton: Skeleton
  let surface: Surface
  let cut: Cut

  init(_ model: AthleteModel) {
    self.model = model
    switch model {
    case .raul: (skeleton,surface,cut) = (.raul,.raul,.fittedPolo)
    case .sara: (skeleton,surface,cut) = (.tour,.sara,.dress)
    default: (skeleton,surface,cut) = (.tour,.tour,.separates)
    }
  }

  /// Only the external driver needs a separate solver. Never display that
  /// solver's mesh as a fallback if the requested player fails to load.
  var solver: AthleteModel { skeleton == .raul ? .ilan : model }
  var forward: Float { skeleton == .raul ? 1 : -1 }
  var scale: Float { Float(model.heightCM) / 180 }
  var mensTourFit: Bool { skeleton == .tour && !model.isWoman }
  var fittedReplay: Bool { model.isWoman || model == .raul || model.usesTourPolish }
  var driveClearance: Bool {
    switch model {
    case .mara,.iconPlayer,.zuri,.lina,.tessa,.faye: true
    default: mensTourFit
    }
  }

  func racket(_ finish: RacketFinish, handshake: Bool = false) -> AvatarRacket {
    skeleton == .raul && finish == .classic && !handshake ? .integrated : .shared
  }

  func shirt(_ selected: TennisKit, personalFace: Bool) -> TennisKit {
    cut == .fittedPolo ? (personalFace ? .crew : .polo) : selected
  }

  func wearsSkort(_ preference: Bool?) -> Bool {
    cut == .dress || (model.isWoman && (preference ?? true))
  }

  func opponentWardrobe(against color: KitColor) -> AvatarWardrobe {
    var look = AvatarWardrobe.tour(model)
    // Keep Raúl's signature kit even when it matches the local player.
    if color == look.color && model != .raul {
      look.color = color == .ember ? .navy : .ember
      look.outfit = nil
    }
    return look
  }

  /// Bit layout shared with tourSkin. Keep saved photo pigment and non-face
  /// panels out of the roster correction, even on a customized outfit.
  func skinFlags(visor: Bool, night: Bool, face: Bool) -> Int {
    let shade = visor ? 1 : 0
    guard face, surface == .tour else { return shade }
    // All stock heads use the same cheek UVs. Keep the full-face
    // treatment restricted to the six portraits calibrated for it.
    return shade | (model == .mara ? 2 : 0) | (model.usesTourPolish ? 4 : 0) | (night ? 8 : 0) | 16
  }

  func shadowFill(_ tone: SkinTone) -> Float {
    if surface == .sara { return 0 }
    switch tone {
    case .espresso: return 260
    case .umber, .chestnut: return 150
    case .copper: return 75
    default: return 0
    }
  }

  /// Cache neutral meshes only. Material tint, pose and accessories are applied
  /// to clones. Sara's existing portrait speech and sleeve weights need their
  /// own entry until her visual comparison is approved.
  func meshKey(shirt: TennisKit, headwear: KitProp, personal: Bool,
               portrait: Bool, speaking: Bool) -> String {
    let prefix = (speaking ? "Lobby-" : "") + (personal ? "Personal-" : "")
    let wrap = headwear == .plain ? "" : "Band-"
    return prefix + (portrait ? "Tour-" : "") + wrap + shirt.rawValue + "-" + model.meshName
  }

  /// Crown, tie and free length use separate angular responses in head space.
  struct HairMotion {
    let crown, tie, tip, gravity: Float
    init(_ crown: Float, _ tie: Float, _ tip: Float, gravity: Float = 0.48) {
      self.crown = crown
      self.tie = tie
      self.tip = tip
      self.gravity = gravity
    }
  }
  var hair: HairMotion {
    switch model {
    case .mara,.etta,.bea: .init(0.15,0.33,0.29)
    case .iconPlayer: .init(0.20,0.49,0.43)
    case .sara: .init(0.12,0.29,0.19,gravity:0.08)
    case .faye: .init(0.19,0.43,0.38)
    case .woman,.zuri,.lina,.sylvie,.tessa: .init(0.12,0.58,0.43)
    case .luca,.anton,.remy: .init(0.12,0.10,0.06)
    case .nico,.finn,.tomas: .init(0.22,0.17,0.12)
    case .man,.ilan,.emil,.ellis,.midnightBlue,.raul: .init(0.31,0.26,0.18)
    }
  }
}

extension AthleteModel {
  // The creator needs both a selectable identity and the shared face-map UVs.
  // Choose right-handed bodies by default and keep the left-handed alternative.
  static func creatorBase(woman: Bool, leftHanded: Bool) -> Self {
    if woman { return leftHanded ? .mara : .bea }
    return leftHanded ? .nico : .luca
  }

  var avatar: AvatarProfile { AvatarProfile(self) }
  // Shared motion and grip controls are independent of the texture atlas.
  var usesTourPolish: Bool {
    switch self {
    case .mara, .nico, .tessa, .bea, .remy, .luca: true
    default: false
    }
  }
  var usesAthleticSeparates: Bool { self == .mara || self == .tessa || self == .bea }
  var usesFittedStance: Bool { self == .sara || usesTourPolish }
  var usesRefinedCourtModel: Bool { avatar.surface != .tour }
  var usesFittedReplayPresentation: Bool { avatar.fittedReplay }
  var usesSharedCourtRig: Bool { avatar.skeleton == .tour }
  var usesMensCourtFit: Bool { avatar.mensTourFit }
  var needsDriveClearance: Bool { avatar.driveClearance }
}

/// Equipment measurements affect presentation only. Leave recorded string
/// targets and simulation timing untouched, including during a replay seek.
enum AvatarRacket {
  case shared, integrated
  var stringReach: Float { self == .integrated ? 0.45 : 0.49 }

  func fitting(_ pose: AthletePose) -> AthletePose {
    guard self == .integrated, pose.contactWeight > 0 else { return pose }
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

  func orientation(_ pose: AthletePose, at grip: CourtPoint3D) -> simd_quatf {
    let frame = pose.racketOrientation(at:grip)
    guard self == .integrated, pose.contactWeight > 0 else { return frame }
    let target = pose[.strings]-grip
    guard simd_length_squared(target) > 0.0001 else { return frame }
    let steer = simd_quatf(from:frame.act([0,1,0]),to:simd_normalize(target))
    return simd_slerp(frame,steer*frame,pose.contactWeight)
  }
}

/// Resolve USD joint paths once at import. The common rest pose is in court
/// metres. External driver measurements are already in those units.
struct AvatarSkeleton {
  enum Joint: String, CaseIterable {
    case root, pelvis, chest, neck, head, jaw, upperLip
    case upperArmL, forearmL, handL, thighL, shinL, footL
    case upperArmR, forearmR, handR, thighR, shinR, footR
    case palmL, gripAxisL, palmR, gripAxisR
    case lidTopL, lidTopR, lidBottomL, lidBottomR
    case eyeL, eyeR, toeL, toeR, heelL, heelR
    case deltoidL, deltoidR, elbowCapL, elbowCapR, hipCapL, hipCapR, kneeCapL, kneeCapR
    case deltoidInnerL, deltoidOuterL, deltoidInnerR, deltoidOuterR
    case elbowCapInnerL, elbowCapOuterL, elbowCapInnerR, elbowCapOuterR
    case hipCapInnerL, hipCapOuterL, hipCapInnerR, hipCapOuterR
    case kneeCapInnerL, kneeCapOuterL, kneeCapInnerR, kneeCapOuterR
    case browL, browR, cheekL, cheekR, lipCornerL, lipCornerR, hemL, hemR, crown
    case waist, clavL, clavR, twistL, twistR, tailBase, tailTip
  }

  let index: [Joint:Int]
  let landmarks: [CourtPoint3D]

  init?(paths: [String], points: [CourtPoint3D], scale: Float,
        overrides: [Joint:CourtPoint3D] = [:]) {
    guard paths.count == points.count, scale.isFinite, scale > 0 else { return nil }
    var keys: [Joint:Int] = [:]
    var positions = points.map { $0*scale }
    for (i,path) in paths.enumerated() {
      guard let name = path.split(separator:"/").last,
            let joint = Joint(rawValue:String(name)) else { continue }
      guard keys.updateValue(i,forKey:joint) == nil else { return nil }
      if let measured = overrides[joint] { positions[i] = measured }
      guard simd_length_squared(positions[i]).isFinite else { return nil }
    }
    guard keys.count == Joint.allCases.count else { return nil }
    index = keys
    landmarks = positions
  }
}
