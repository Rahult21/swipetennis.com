import Metal
import RealityKit
import UIKit

/// Drives the same skinned asset in the match, slow-motion replay and kit studio.
/// Major joints are siblings under an identity root, so recorded positions are
/// applied directly. Each hand carries its own local finger chains.
@MainActor final class AnatomicalAthlete {
  typealias Joint = AvatarSkeleton.Joint
  struct SoleContact {
    let toe, heel: SIMD3<Float>
  }
  private(set) var soles = Array(repeating: SoleContact(toe: .zero, heel: .zero), count: 2)
  private(set) var eyeCenter = SIMD3<Float>.zero
  private(set) var palms = [SIMD3<Float>](repeating:.zero,count:2)
  private let walkingHeels: [SIMD3<Float>]
  private let modelScale: Float
  private let usesMeasuredFit: Bool
  let entity: ModelEntity
  private let rest: [SIMD3<Float>]
  private let bindRotation: [simd_quatf]
  private var transforms: [Transform]
  private let index: [Joint:Int]
  struct Finger {
    let index, side, digit, segment: Int
    let axis: SIMD3<Float>
    let bend: Float
    let grip, fist, cup: simd_quatf
  }
  private var serviceArms = [ServiceArm(),ServiceArm()]
  private typealias GripFrame = (time: Double, rotation: simd_quatf, palm: SIMD3<Float>)
  private var lastGripFrame = [GripFrame?](repeating:nil,count:2)
  private var elbowBends = [LimbBend(),LimbBend()]
  private var kneeBends = [LimbBend(),LimbBend()]
  private var upperRoll = [LimbRoll(),LimbRoll()]
  private var forearmRoll = [LimbRoll(),LimbRoll()]
  private var wristRoll = [LimbRoll(),LimbRoll()]
  private var thighRoll = [LimbRoll(),LimbRoll()]
  private let fingers: [Finger]
  private(set) var officialArms: OfficialArms?
  private let ballOffset: SIMD3<Float>
  private(set) var cuppedBall = SIMD3<Float>.zero
  private let leftPalmNormal: SIMD3<Float>
  private let arms, legs: [LimbGeometry]
  private let shoulderMid, hipMid: SIMD3<Float>
  private let side: Int
  private struct Seam {
    let index, parent, side: Int
    let hem: Bool
  }
  private struct SkirtPanel {
    let joint: Int
    let point, outward: SIMD3<Float>
    let rightShare: Float
    let thighClearance: SIMD2<Float>
  }
  private struct SkirtCourse {
    let panels: [SkirtPanel]
    let release: Float
  }
  private struct ClothInfluence {
    let joint: Int
    let weightedBindPoint: SIMD4<Float>
  }
  private struct ClothProbe {
    let influences: [ClothInfluence]
  }
  private let courses: [SkirtCourse]
  private let clothProbes, skirtSamples: [ClothProbe]
  private static var samplesByModel: [AthleteModel:[ClothProbe]] = [:]
  private static var probesByModel: [AthleteModel:[ClothProbe]] = [:]
  private let bobLocks: [Int]
  private let groomGuides: [Int?]
  private let curlJoints: [Int]
  private var previewCurls = CurlDynamics()
  private let seams: [Seam]
  private let hasSleeves: Bool
  private let muscleProfile: Float
  private let profile: AvatarProfile
  private let hairStyle: AthleteModel
  private let tourPortrait: Bool
  private let illustrated: Bool
  private let wearsSkort: Bool
  private let skinSlots: [Int]
  private let fabricSlots: [Int]
  private var shownLoad: CourtFabricLoad?
  private let saraLowerRim: (slot: Int, material: PhysicallyBasedMaterial)?
  private let smileTeeth: (slot: Int, material: PhysicallyBasedMaterial)?
  private var teethVisible = true
  private let saraEyeSlot: Int?
  private var shownEyeOffset = SIMD2<Float>.zero
  private var shownRimOpacity: Float = 1
  private var shownFlush: Float = -1
  private static let saraSkinShaders = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle: .main) }
    .map { library in
      (standard: CustomMaterial.SurfaceShader(named:"saraComplexion",in:library),
       night: CustomMaterial.SurfaceShader(named:"saraNightComplexion",in:library))
    }
  private static let hairSurfaces: [String:Float] = [
    "GroomBase":0,"GroomStrands":1,"LooseLayers":1,"LooseFringe":1,"PonyCore":2,"Braids":3
  ]
  private static let tourHairShader = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle: .main) }
    .map { CustomMaterial.SurfaceShader(named:"tourHair",in:$0) }
  private static let saraHairShader = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle: .main) }
    .map { CustomMaterial.SurfaceShader(named:"saraHair",in:$0) }
  private static let browTexture: MaterialParameters.Texture? = {
    guard let image = UIImage(named:"SaraBrow")?.cgImage,
          let map = try? TextureResource.generate(from:image,options:.init(semantic:.color)) else { return nil }
    return .init(map)
  }()
  private static let lipShader = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle:.main) }
    .map { CustomMaterial.SurfaceShader(named:"saraLips",in:$0) }
  private static let eyeShader = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle: .main) }
    .map { CustomMaterial.SurfaceShader(named:"saraEye",in:$0) }
  private static let illustrationShader = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle: .main) }
    .map { CustomMaterial.SurfaceShader(named:"illustratedPlayer",in:$0) }
  private static let skinShader = MTLCreateSystemDefaultDevice()
    .flatMap { try? $0.makeDefaultLibrary(bundle: .main) }
    .map { CustomMaterial.SurfaceShader(named:"tourSkin",in:$0) }
  private static let models: NSCache<NSString,ModelEntity> = {
    let cache = NSCache<NSString,ModelEntity>()
    cache.countLimit = 5
    return cache
  }()
  private static let maps: NSCache<NSString,TextureResource> = {
    let cache = NSCache<NSString,TextureResource>()
    cache.totalCostLimit = 88*1024*1024
    return cache
  }()

  init?(kit: AthleteKit, side: Int, fittedAnchors: [Joint: CourtPoint3D] = [:], nightCourt: Bool = false, lobby: Bool = false, lobbyMove: LobbyMove? = nil, officialCoat: UIColor? = nil) {
    self.side = side
    wearsSkort = kit.skort
    let profile = kit.model.avatar
    self.profile = profile
    hairStyle = kit.model
    muscleProfile = kit.customFace == nil ? kit.model.muscleProfile : 0
    illustrated = kit.customFace?.rig?.illustrated == true
    usesMeasuredFit = !fittedAnchors.isEmpty
    let name = kit.model.meshName
    let personal = kit.customFace?.personalKit != nil
    tourPortrait = kit.customFace == nil && TourPortrait(kit.model) != nil
    // The shared forearm edge is fitted to the selected upper-arm panel.
    let speakingSara = lobby && profile.surface == .sara
    let cacheKey = profile.meshKey(shirt:kit.shirt,headwear:kit.headwear,personal:personal,
                                   portrait:tourPortrait,speaking:speakingSara) as NSString
    var source = Self.models.object(forKey:cacheKey)
    if source == nil, let url = Bundle.main.url(forResource:name,withExtension:"usdz"),
       let asset = try? Entity.load(contentsOf:url), let model = asset.findEntity(named:"Athlete") as? ModelEntity {
      let fitted = CourtAvatarFit.refine(model,athlete:kit.model,personal:personal,tourPortrait:tourPortrait,shirt:kit.shirt,speakingSara:speakingSara,headwear:kit.headwear)
      Self.models.setObject(fitted,forKey:cacheKey)
      source = fitted
    }
    guard let copy = source?.clone(recursive:true) else { return nil }
    entity = copy
    transforms = copy.jointTransforms
    let bindPoints = transforms.map(\.translation)
    guard let skeleton = AvatarSkeleton(paths:copy.jointNames,points:bindPoints,
                                        scale:profile.scale,overrides:fittedAnchors) else { return nil }
    let keys = skeleton.index
    if let rig = kit.customFace?.rig, profile.surface == .tour, kit.model.isWoman == rig.female {
      CourtAvatarFit.apply(copy,rig:rig)
    } else if let shape = kit.customFace?.shape {
      CourtAvatarFit.personalize(copy,shape:shape,left:bindPoints[keys[.eyeL]!],right:bindPoints[keys[.eyeR]!])
    }
    modelScale = profile.scale
    let scale = modelScale
    rest = skeleton.landmarks
    copy.scale = SIMD3(repeating:scale)
    bindRotation = transforms.map(\.rotation)
    index = keys
    // Close the fingers toward this mesh's palm. The thumb opposes the
    // index and middle knuckles instead of bending about their shared axis.
    // Imported digit offsets are local to their parent, unlike the arm joints.
    let paths = Dictionary(uniqueKeysWithValues:copy.jointNames.enumerated().map { ($0.element,$0.offset) })
    let names = Dictionary(uniqueKeysWithValues:paths.compactMap { path,i -> (String,Int)? in
      guard let name = path.split(separator:"/").last, name.hasPrefix("digit") || name.hasPrefix("tourCurl") else { return nil }
      return (String(name),i)
    })
    bobLocks = ["L","R","N"].compactMap { suffix in paths["root/head/lock"+suffix] }
    let layout = CurlDynamics.Layout(kit.model)
    let curls = (0..<layout.count).compactMap { names[CurlDynamics.Layout.name($0)] }
    curlJoints = curls.count == layout.count ? curls : []
    groomGuides = ["groomCrownL","groomCrownR","groomLockL","groomLockR","groomNape"].map {
      paths["root/head/" + $0]
    }
    hasSleeves = kit.shirt != .sleeveless
    seams = paths.compactMap { path,i in
      guard let slash = path.lastIndex(of:"/"), let parent = paths[String(path[..<slash])] else { return nil }
      let name = path[path.index(after:slash)...]
      guard name.hasPrefix("seam") else { return nil }
      return Seam(index:i,parent:parent,side:name.hasSuffix("R") ? 1 : 0,hem:name.hasPrefix("seamHem"))
    }
    guard (1...5).allSatisfy({ n in (1...3).allSatisfy { names["digit\(n)\($0)L"] != nil } }) else { return nil }
    let points = rest
    func digitOffset(_ finger: Int,_ segment: Int) -> SIMD3<Float> {
      points[names["digit\(finger)\(segment)L"]!]
    }
    let knuckles = (2...5).map { digitOffset($0,1) }
    let along = simd_normalize(knuckles.reduce(.zero,+)*0.25)
    let across = simd_normalize(knuckles[0]-knuckles[3])
    let inward = simd_normalize(simd_cross(-across,along))
    leftPalmNormal = inward
    var fistRotations: [Int:simd_quatf] = [:]
    for digit in 1...5 {
      var parent = simd_quatf(real:1,imag:.zero), at = digitOffset(digit,1)
      for segment in 1...3 {
        let resting = digitOffset(digit,min(3,segment+1))
        let direction: SIMD3<Float>
        if digit == 1 {
          // The pad lies over the folded index, with the tip toward the middle finger.
          let opposition = [knuckles[0]+inward*0.017,
                            knuckles[0]+inward*0.033+along*0.007,
                            knuckles[1]+inward*0.028+along*0.004]
          direction = simd_normalize(opposition[segment-1]-at)
        } else {
          let rays = [inward*0.91+along*0.42,-along*0.97+inward*0.24,-along*0.67-inward*0.74]
          direction = simd_normalize(rays[segment-1])
        }
        let bone = simd_quatf(from:simd_normalize(resting),to:direction)
        fistRotations[digit*10+segment] = parent.inverse*bone
        parent = bone; at += direction*simd_length(resting)
      }
    }
    // Solve the grip once in wrist space. Each phalanx keeps its length and
    // lands on the cylinder around the shaft, with space for the finger pad.
    // The thumb comes back across the index, from the other side of the grip.
    let center = points[keys[.palmL]!] - points[keys[.handL]!]
    let shaft = simd_normalize(points[keys[.gripAxisL]!] - points[keys[.palmL]!])
    // A pen and the interview microphone have their own narrower grasp.
    let fittedRacket = profile.model.usesSharedCourtRig && (lobbyMove == nil || lobbyMove == .racketTaps)
    let fittedMic = profile.model.usesFittedStance && lobbyMove == .interview
    let thumbTargets: [SIMD3<Float>] = fittedRacket ? SaraAthleticFit.thumbGrip
      : fittedMic ? SaraAthleticFit.Microphone.thumb
      : [[0.019,0.036,0.015],[0.028,0.010,-0.009],[0.016,-0.021,-0.003]]
    var grips: [Int:simd_quatf] = [:]
    for digit in 1...5 {
      var parent = simd_quatf(real:1,imag:.zero)
      var at = digitOffset(digit,1)-center
      for segment in 1...3 {
        let bone = digitOffset(digit,min(segment+1,3))
        let length = simd_length(bone)
        let target: SIMD3<Float>
        if digit == 1 {
          target = thumbTargets[segment-1]*scale
        } else {
          let z = simd_dot(at,shaft)
          let radial = at-z*shaft
          let from = max(0.001,simd_length(radial))
          let slide = fittedMic
            ? SaraAthleticFit.Microphone.slide(digit:digit,segment:segment,height:z)
            : simd_dot(bone,shaft)*0.62
          let chordSquared = length*length - slide*slide
          let radius: Float = fittedRacket || fittedMic
            ? SaraAthleticFit.gripRadius(from:from,chordSquared:chordSquared,digit:digit,segment:segment,
                                         handleRadius:fittedMic ? SaraAthleticFit.Microphone.radius/scale : 0.0175)
            : [0.028,0.025,0.024][segment-1]
          let cosine = (from*from+radius*radius-chordSquared)/(2*from*radius)
          let bend = simd_quatf(angle:-acos(max(-1,min(1,cosine))),axis:shaft)
          target = bend.act(radial)*(radius/from) + (z+slide)*shaft
        }
        let direction = simd_normalize(target-at)
        let rotation = simd_quatf(from:simd_normalize(bone),to:direction)
        grips[digit*10+segment] = parent.inverse*rotation
        parent = rotation
        at += direction*length
      }
    }
    // Place the sphere against the metacarpal pads. Walk each digit around
    // its own great circle, retaining the fitted lengths of all three bones.
    ballOffset = knuckles.reduce(.zero,+)*0.25 - along*0.002 + inward*0.039
    var cupRotations: [Int:simd_quatf] = [:]
    for digit in 1...5 {
      var at = digitOffset(digit,1)-ballOffset
      var parent = simd_quatf(real:1,imag:.zero)
      let reach = digit == 1 ? across*0.70+along*0.85 : along
      let axis = simd_normalize(simd_cross(at,reach))
      for segment in 1...3 {
        let bone = digitOffset(digit,min(segment+1,3))
        let length = simd_length(bone)
        let distance = max(0.001,simd_length(at))
        let radius: Float = 0.038
        let cosine = (distance*distance+radius*radius-length*length)/(2*distance*radius)
        let next = simd_quatf(angle:acos(max(-1,min(1,cosine))),axis:axis).act(at)*(radius/distance)
        let direction = simd_normalize(next-at)
        let rotation = simd_quatf(from:simd_normalize(bone),to:direction)
        cupRotations[digit*10+segment] = parent.inverse*rotation
        at += length*direction
        parent = rotation
      }
    }
    var fingerRig: [Finger] = []
    for (i,path) in copy.jointNames.enumerated() {
      guard let label = path.split(separator:"/").last, label.hasPrefix("digit") else { continue }
      let digits = Array(label.dropFirst(5))
      guard digits.count == 3, let finger = digits[0].wholeNumberValue,
        let segment = digits[1].wholeNumberValue, (1...3).contains(segment) else { continue }
      let right = digits[2] == "R"
      let line = rest[keys[right ? .gripAxisR : .gripAxisL]!]-rest[keys[right ? .palmR : .palmL]!]
      let angles: [Float] = [0.71,1.08,0.77]
      let cascade: Float = profile.model.usesFittedStance ? [0.39,0.77,0.90,1.01,1.10][finger-1]
        : (finger == 1 ? 0.46 : 0.95+Float(finger-2)*0.035)
      let bend = angles[segment-1]*cascade
      let leftFist = fistRotations[finger*10+segment]!
      // The fitted right phalanges mirror the left across the sagittal plane.
      func reflected(_ rotation: simd_quatf) -> simd_quatf {
        right ? simd_quatf(real:rotation.real,imag:rotation.imag*[1,-1,-1]) : rotation
      }
      let grip = reflected(grips[finger*10+segment]!)
      fingerRig.append(Finger(index:i,side:right ? 1 : 0,digit:finger,segment:segment,axis:simd_normalize(line),
                              bend:bend*(right ? 1 : -1),grip:grip,fist:reflected(leftFist),cup:reflected(cupRotations[finger*10+segment]!)))
    }
    fingers = fingerRig
    shoulderMid = (rest[keys[.upperArmL]!] + rest[keys[.upperArmR]!]) * 0.5
    hipMid = (rest[keys[.thighL]!] + rest[keys[.thighR]!]) * 0.5
    let joints = rest
    func chain(_ start: Joint, _ middle: Joint, _ end: Joint) -> LimbGeometry {
      LimbGeometry(upper: simd_distance(joints[keys[start]!],joints[keys[middle]!]),
                   lower: simd_distance(joints[keys[middle]!],joints[keys[end]!]))
    }
    arms = [chain(.upperArmL,.forearmL,.handL), chain(.upperArmR,.forearmR,.handR)]
    legs = [chain(.thighL,.shinL,.footL), chain(.thighR,.shinR,.footR)]
    let rings = Dictionary(grouping:paths.compactMap { path,i -> (String,Int)? in
      guard let name = path.split(separator:"/").last, name.hasPrefix("drape"),
            let row = name.split(separator:"_").first else { return nil }
      return (String(row),i)
    },by:{ $0.0 })
    let pelvis = hipMid
    let halfWidth = abs(joints[keys[.thighR]!].x-pelvis.x)
    func distanceToThigh(_ point: SIMD3<Float>,_ hip: Joint,_ knee: Joint) -> Float {
      let start = joints[keys[hip]!], ray = joints[keys[knee]!] - start
      let t = max(0,min(1,simd_dot(point-start,ray)/simd_length_squared(ray)))
      return simd_distance(point,start+t*ray)
    }
    courses = rings.values.map { ring in
      let centerZ = ring.reduce(Float(0)) { $0+joints[$1.1].z }/Float(ring.count)
      let t = max(0,min(1,(pelvis.y+0.083-joints[ring[0].1].y)/0.256))
      let release = t*t*(3-2*t)
      let panels = ring.map { _,i in
        let center = SIMD3<Float>(pelvis.x,joints[i].y,centerZ)
        let offset = joints[i]-center
        let at = joints[i]
        let radial = simd_normalize(offset)
        let gaps = SIMD2(distanceToThigh(at,.thighL,.shinL),distanceToThigh(at,.thighR,.shinR))
        return SkirtPanel(joint:i,point:at,outward:radial,rightShare:0.5+(at.x-pelvis.x)/(2*halfWidth),thighClearance:gaps)
      }
      return SkirtCourse(panels:panels.sorted {
        Self.clothAzimuth($0.outward) < Self.clothAzimuth($1.outward)
      },release:release)
    }
    let feet = [joints[keys[.footL]!],joints[keys[.footR]!]]
    var heels = [joints[keys[.heelL]!]-feet[0],joints[keys[.heelR]!]-feet[1]]
    var skinSlots: [Int] = [], fabricSlots: [Int] = []
    var lowerRim: (Int, PhysicallyBasedMaterial)?
    var teeth: (Int, PhysicallyBasedMaterial)?
    var eyeSlot: Int?
    var probes: [ClothProbe] = []
    // Keep personal materials on this instance only, outside the shared roster cache.
    let personalSkin = kit.customFace.flatMap(Self.customTexture)
    guard officialCoat == nil || copy.model != nil else { return nil }
    if var component = copy.model {
      // iOS 17 exposes the original mesh child names but not Material.name.
      let parts = copy.children.map(\.name).filter { $0 != "Rig" }
      if kit.skort, #available(iOS 18.0, *) {
        if let cached = Self.probesByModel[kit.model] {
          probes = cached
        } else {
          let bodyMaterials: Set<String> = profile.surface == .sara ? ["Skin","SaraSkin"] : ["Skin","Liner"]
          let materialSlots = Set(component.materials.indices.filter { i in
            let label = component.materials[i].name ?? (i < parts.count ? parts[i] : "")
            return bodyMaterials.contains(label)
          })
          // Each kit clones the same bind mesh, regardless of the outfit or
          // custom fit. Reuse its samples when opening another court view.
          let bindHip = (bindPoints[keys[.thighL]!].y+bindPoints[keys[.thighR]!].y)*0.5
          probes = Self.clothProbes(mesh:component.mesh,slots:materialSlots,bindNames:copy.jointNames,
                                    standardJoints:keys,hip:bindHip)
          Self.probesByModel[kit.model] = probes
          let fabrics: Set<String> = profile.surface == .sara ? ["Fabric","SaraFabric","Piping","SaraPiping"] : ["Skort"]
          let clothSlots = Set(component.materials.indices.filter { i in
            fabrics.contains(component.materials[i].name ?? (i < parts.count ? parts[i] : ""))
          })
          Self.samplesByModel[kit.model] = Self.clothProbes(mesh:component.mesh,slots:clothSlots,
            bindNames:copy.jointNames,standardJoints:keys,hip:bindHip,garment:true)
        }
      }
      let fittedHair = component.mesh.contents.models.contains { mesh in
        mesh.parts.contains { $0.id.hasSuffix("-tour-hair") }
      }
      let fittedBrows = profile.surface == .sara && component.mesh.contents.models.contains { mesh in
        mesh.parts.contains { $0.id.hasSuffix("-brow-groom") }
      }
      var hairlineMap: MaterialParameters.Texture?
      if #available(iOS 27, *), profile.surface == .sara {
        let roots = component.materials.first { $0.name == "Hairline" || $0.name == "SaraHairline" }
        hairlineMap = (roots as? PhysicallyBasedMaterial)?.baseColor.texture
      }
      var shoeIndex: Int?
      var labels = [String]()
      component.materials = component.materials.enumerated().map { i, material in
        let name: String
        if #available(iOS 18.0, *), let label = material.name { name = label }
        else if i < parts.count { name = parts[i] }
        else { return material }
        if officialCoat != nil { labels.append(name) }
        if name == "Shoe" { shoeIndex = i }
        // Sara's UV atlas is embedded with the mesh, including her clothing.
        if profile.surface == .sara {
          if Self.accessorySurfaces.contains(name) { return Self.material(name,kit:kit) }
          if name == "Wristband" {
            var band = Self.material(name,kit:kit)
            if kit.wristband == .none && !kit.accessories.terryWristbands { Self.hide(&band) }
            return band
          }
          guard var pbr = material as? PhysicallyBasedMaterial else { return material }
          switch name {
          case "Eye", "SaraEye":
            eyeSlot = i
            if let shader = Self.eyeShader, pbr.baseColor.texture != nil,
               let eye = try? CustomMaterial(from:pbr,surfaceShader:shader) { return eye }
            pbr.roughness = .init(floatLiteral:0.63)
            pbr.specular = .init(floatLiteral:0.035)
            pbr.clearcoat = .init(floatLiteral:0)
          case "DetailLipSeam_13", "SaraDetailLipSeam_13":
            if speakingSara {
              pbr.baseColor = .init(tint:UIColor(red:0.35,green:0.135,blue:0.115,alpha:1))
              pbr.roughness = .init(floatLiteral:1)
              pbr.specular = .init(floatLiteral:0)
              pbr.faceCulling = .none
              return pbr
            }
            // A muted, matte crease between the separate textured lips.
            pbr.baseColor = .init(tint:UIColor(red:0.52,green:0.25,blue:0.215,alpha:1))
            pbr.emissiveColor = .init(color:UIColor(red:0.30,green:0.13,blue:0.115,alpha:1))
            pbr.roughness = .init(floatLiteral:0.81)
            pbr.specular = .init(floatLiteral:0.09)
          case "Lips", "SaraLips":
            if kit.skinTone != AvatarWardrobe.tour(.sara).skinTone { pbr.baseColor.tint = kit.skinTone.pigment }
            if let shader = Self.lipShader, pbr.baseColor.texture != nil,
               var lip = try? CustomMaterial(from:pbr,surfaceShader:shader) {
              lip.blending = .transparent(opacity:.init(floatLiteral:1))
              return lip
            }
            pbr.roughness = .init(floatLiteral:0.73)
            pbr.specular = .init(floatLiteral:0.23)
          case "DetailBrows_9", "SaraDetailBrows_9":
            pbr.faceCulling = .none
            pbr.baseColor.tint = UIColor(red:0.32,green:0.21,blue:0.16,alpha:1)
            if fittedBrows, let texture = Self.browTexture {
              pbr.baseColor = .init(tint:.white,texture:texture)
              pbr.blending = .transparent(opacity:.init(floatLiteral:1))
            }
            pbr.roughness = .init(floatLiteral:0.86)
            pbr.specular = .init(floatLiteral:0.06)
          case "DetailLidMargin_5", "SaraDetailLidMargin_5":
            pbr.baseColor.tint = UIColor(red:0.285,green:0.165,blue:0.115,alpha:1)
            pbr.roughness = .init(floatLiteral:0.72)
            pbr.specular = .init(floatLiteral:0.12)
          case "DetailLidMargin_6", "SaraDetailLidMargin_6":
            pbr.baseColor.tint = UIColor(red:0.735,green:0.435,blue:0.345,alpha:1)
            pbr.roughness = .init(floatLiteral:0.75)
            pbr.specular = .init(floatLiteral:0.09)
            lowerRim = (i,pbr)
          case "Hairline", "SaraHairline":
            if #available(iOS 27, *), hairlineMap != nil, Self.saraSkinShaders != nil {
              // On fitted models the same fibres are shaded directly on the scalp.
              Self.hide(&pbr)
              return pbr
            }
            pbr.faceCulling = .none
            pbr.blending = .transparent(opacity:.init(floatLiteral:1))
            pbr.roughness = .init(floatLiteral:0.77)
            pbr.specular = .init(floatLiteral:0.12)
          case "Hair", "SaraHair":
            if let shader = Self.saraHairShader, pbr.baseColor.texture != nil,
               var hair = try? CustomMaterial(from:pbr,surfaceShader:shader) {
              if #available(iOS 27, *), let hairlineMap {
                hair.custom.texture = .init(hairlineMap)
                hair.blending = .transparent(opacity:.init(floatLiteral:1))
                hair.opacityThreshold = 0.50
                hair.custom.value.w = 1
              }
              return hair
            }
            pbr.roughness = .init(floatLiteral:0.73)
            pbr.specular = .init(floatLiteral:0.16)
          case "Fabric", "SaraFabric", "Piping", "SaraPiping":
            if TourApparel.followsPose(name) { fabricSlots.append(i) }
            return Self.apparelMaterial(name,kit:kit,base:pbr) ?? pbr
          case "Skin", "SaraSkin":
            if kit.skinTone != AvatarWardrobe.tour(.sara).skinTone { pbr.baseColor.tint = kit.skinTone.pigment }
            if pbr.baseColor.texture != nil, let shaders = Self.saraSkinShaders,
               var skin = (nightCourt ? try? CustomMaterial(from:pbr,surfaceShader:shaders.night) : nil)
                          ?? (try? CustomMaterial(from:pbr,surfaceShader:shaders.standard)) {
              skin.custom.value.y = kit.model.ageFraction
              if #available(iOS 27, *) {
                skin.custom.value.w = 1
                if let hairlineMap {
                  skin.custom.texture = .init(hairlineMap)
                  skin.custom.value.w = 2
                }
              }
              skinSlots.append(i)
              return skin
            }
            pbr.roughness = .init(floatLiteral:0.64)
            pbr.specular = .init(floatLiteral:0.21)
          default: break
          }
          return pbr
        }
        var base = Self.material(name,kit:kit,personalSkin:personalSkin,fittedHair:fittedHair)
        if kit.customFace?.croppedHair == true && !kit.model.isWoman &&
           ["GroomBase","GroomStrands","HairlineFibres","SweepFibres","LockBody","LooseLayers","LooseFringe"].contains(name) {
          Self.hide(&base)
          return base
        }
        if fittedHair, let kind = Self.hairSurfaces[name], Self.showsHair(name,kit:kit),
           kit.customFace?.rig?.illustrated != true, let shader = Self.tourHairShader,
           var hair = try? CustomMaterial(from:base,surfaceShader:shader) {
          let curls: Float = kit.customFace != nil ? 0 : kit.model == .mara ? 1 : kit.model == .nico ? 2 : 0
          let cards = curls > 0 && (name == "GroomStrands" || name == "PonyCore")
          hair.custom.value = [kind,kit.model == .luca ? 0.84 : 1,curls,cards ? 1 : 0]
          return hair
        }
        if name == "Teeth" { teeth = (i,base) }
        if let apparel = Self.apparelMaterial(name,kit:kit,base:base) {
          if TourApparel.followsPose(name) { fabricSlots.append(i) }
          return apparel
        }
        let exposedSkin = name == "Skin" || name == "HairRoots"
          || name == (kit.shirt == .sleeveless ? "TankSkin" : "CrewSkin")
        if kit.customFace?.rig?.illustrated == true,
           exposedSkin || name == "Eyes" || Self.hairSurfaces[name] != nil && Self.showsHair(name,kit:kit),
           let shader = Self.illustrationShader,
           var paint = try? CustomMaterial(from:base,surfaceShader:shader) {
          let kind: Float = exposedSkin ? 0 : name == "Eyes" ? 1 : name == "PonyCore" || name == "Braids" ? 3 : 2
          let beard = kit.model.isWoman ? -1 : kit.customFace?.rig?.head?.beard ?? 0
          paint.custom.value = [0,kind,beard,nightCourt ? 1 : 0]
          if exposedSkin {
            guard let zones = Self.texture(kit.model.meshName+"SkinZones.png") else { return base }
            paint.custom.texture = .init(zones)
            skinSlots.append(i)
          }
          return paint
        }
        guard exposedSkin,
              let shader = Self.skinShader,
              let zones = Self.texture(kit.model.meshName+"SkinZones.png"),
              var skin = try? CustomMaterial(from:base,surfaceShader:shader) else { return base }
        skin.custom.texture = .init(zones)
        // Z carries the signed tour age range, reserving 0 and 0.5 for
        // personal textures whose facial pigment must remain their own.
        let portrait: Float = kit.customFace == nil
          ? (kit.model.isWoman ? 1 : -1)*(1+kit.model.ageFraction)
          : (kit.model.isWoman ? 0 : 0.5)
        // Send the face flag only on the active head panel. The older tour
        // women carry their head on the top cut, the men on the body.
        let facePanel = kit.model.isWoman ? (name == "CrewSkin" || name == "TankSkin") : name == "Skin"
        let flags = kit.model.avatar.skinFlags(visor:kit.headwear == .visor,night:nightCourt,
          face:facePanel && kit.customFace == nil && officialCoat == nil)
        skin.custom.value = [0,Float(flags),portrait,0]
        if name != "HairRoots" && officialCoat == nil {
          // The trimmed official portrait has no limbs to shade.
          // Negative values select the UV0 atlas on older systems.
          let detail = 1+kit.model.limbHair
          if #available(iOS 27, *) { skin.custom.value.w = detail }
          else { skin.custom.value.w = -detail }
        }
        skinSlots.append(i)
        return skin
      }
      if let shoeIndex {
        // The flat outsole marker can lie on the midfoot. Find where this
        // shoe's curved heel touches when the toe is raised at heel strike.
        let soleNormal = SIMD3<Float>(0,1,-0.55)
        for mesh in component.mesh.contents.models {
          for part in mesh.parts where part.materialIndex == shoeIndex {
            for vertex in part.positions {
              let side = vertex.x < 0 ? 0 : 1
              let offset = vertex*scale-feet[side]
              if simd_dot(offset,soleNormal) < simd_dot(heels[side],soleNormal) {
                heels[side] = [0,offset.y,offset.z]
              }
            }
          }
        }
      }
      if let coat = officialCoat {
        let names = copy.jointNames
        if #available(iOS 18.0, *), let skin = labels.firstIndex(of:"Skin"), labels.count == component.materials.count {
          officialArms = OfficialArms(source:component,slot:skin,names:names,rest:transforms,
            joints:keys,digits:fingerRig,color:coat,woman:kit.model.isWoman)
        }
        guard labels.count == component.materials.count,
              OfficialPortrait.trim(&component,labels:labels,neck:bindPoints[keys[.neck]!],
                                    head:bindPoints[keys[.head]!],woman:kit.model.isWoman) else { return nil }
        copy.model = component
        guard copy.jointNames == names else { return nil }
        copy.jointTransforms = transforms
      } else { copy.model = component }
    }
    clothProbes = probes
    skirtSamples = kit.skort ? Self.samplesByModel[kit.model] ?? [] : []
    self.smileTeeth = teeth
    self.skinSlots = skinSlots
    self.fabricSlots = fabricSlots
    saraLowerRim = lowerRim
    saraEyeSlot = eyeSlot
    if fittedAnchors.isEmpty {
      walkingHeels = heels
    } else {
      walkingHeels = [rest[keys[.heelL]!] - rest[keys[.footL]!],
                      rest[keys[.heelR]!] - rest[keys[.footR]!]]
    }
  }

  private static func texture(_ name: String) -> MaterialParameters.Texture? {
    if let cached = maps.object(forKey:name as NSString) { return .init(cached) }
    let options: TextureResource.CreateOptions
    if name.contains("Normal") {
      options = .init(semantic:.normal)
    } else if name.contains("Roughness") || name.contains("Specular") || name.contains("Zones") {
      options = .init(semantic:.raw)
    } else {
      options = .init(semantic:.color)
    }
    guard let url = Bundle.main.url(forResource:name,withExtension:nil),
          let map = try? TextureResource.load(contentsOf:url,options:options) else { return nil }
    maps.setObject(map,forKey:name as NSString,cost:map.width*map.height*4)
    return .init(map)
  }

  static func apparelMaterial(_ name: String, kit: AthleteKit,
                              base: PhysicallyBasedMaterial) -> (any Material)? {
    let visible = switch name {
    case "Shorts": !kit.skort
    case "Skort", "Liner": kit.skort
    case "Tank", "TankBinding": kit.shirt == .sleeveless
    case "Shirt", "Sleeves", "SidePanel": kit.shirt != .sleeveless
    case "Collar", "CollarEdge": kit.shirt == .polo
    case "SleeveEdge": !kit.model.isWoman && kit.shirt == .polo
    // The hem uses the same trim slot on crews and tanks, with no button strip.
    case "Placket": kit.usesMensTailoring || kit.shirt == .polo
    default: true
    }
    guard visible else { return nil }
    return TourApparel.material(name,kit:kit,base:base)
  }

  private static func customTexture(_ asset: CustomFaceAsset) -> MaterialParameters.Texture? {
    guard let image = UIImage(data: asset.texture)?.cgImage,
          let resource = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return nil }
    return .init(resource)
  }

  private static func visorTint(_ model: AthleteModel) -> UIColor {
    switch model {
    case .woman: return UIColor(red:0.17,green:0.63,blue:0.57,alpha:1)
    case .lina: return UIColor(red:0.24,green:0.31,blue:0.49,alpha:1)
    default: return UIColor(white:0.96,alpha:1)
    }
  }

  static let accessorySurfaces: Set<String> = ["SatinBow","Headband","Visor","TennisJewelry","VarsityCrew","VarsityKnee"]

  private static func groomColor(_ model: AthleteModel) -> (Int,Int,Int) {
    let rgb: (Int,Int,Int)
    switch model {
    case .woman: rgb = (91,54,37)
    case .mara: rgb = (35,24,23)
    case .zuri: rgb = (60,36,25)
    case .iconPlayer, .sara: rgb = (36,31,33)
    case .bea: rgb = (116,68,42)
    case .etta, .nico, .tomas: rgb = (51,40,35)
    case .lina: rgb = (50,31,23)
    case .ilan: rgb = (69,48,34)
    case .remy: rgb = (29,27,30)
    case .midnightBlue, .raul: rgb = (91,57,36)
    case .sylvie: rgb = (182,147,92)
    case .emil: rgb = (129,99,69)
    case .tessa: rgb = (144,106,75)
    case .luca: rgb = (66,54,48)
    case .faye: rgb = (151,60,31)
    case .finn: rgb = (206,154,80)
    case .man, .anton: rgb = (62,50,43)
    case .ellis: rgb = (32,25,23)
    }
    return rgb
  }

  private static func showsHair(_ name: String, kit: AthleteKit) -> Bool {
    if name == "LooseFringe" && (kit.headwear != .plain || kit.model == .ellis || kit.model == .tomas) {
      return false
    }
    if kit.customFace?.rig?.head?.registeredPortrait == true && !kit.model.isWoman &&
       ["LooseFringe","LooseLayers","LockBody"].contains(name) { return false }
    return kit.model != .ellis || !["LooseLayers","LockBody","SweepFibres"].contains(name)
  }

  static func material(_ name: String, kit: AthleteKit,
                       personalSkin: MaterialParameters.Texture? = nil, fittedHair: Bool = false) -> PhysicallyBasedMaterial {
    var mat = PhysicallyBasedMaterial()
    mat.roughness = .init(floatLiteral:0.8)
    var color = UIColor.white
    var image: String?
    var hidden = false
    let surface = name == "Wristband" && kit.wristband == .none && !kit.accessories.terryWristbands ? "Skin" : name
    switch surface {
    case "Skin","TankSkin","CrewSkin","HairRoots":
      hidden = (name == "TankSkin" && kit.shirt != .sleeveless) || (name == "CrewSkin" && kit.shirt == .sleeveless)
      color = kit.skinTone.pigment
      image = kit.model.meshName+"Skin.jpg"
      mat.roughness = .init(floatLiteral:0.68)
      mat.specular = .init(floatLiteral:0.20)
      if let pores = texture("SkinPoreNormal.png") { mat.normal = .init(texture:pores) }
    case "Brows","Lashes":
      image = "WomenLashes.png"
      if name == "Brows" {
        // New skins include the player's eyebrows in the moving face UVs.
        hidden = personalSkin != nil && kit.customFace?.rig?.head?.registeredPortrait == true
        let rgb = kit.customFace?.hair?.rgb ?? groomColor(kit.model)
        // Retain the individual hairs in the atlas and lift their highlights
        // in proportion to the athlete's hair colour.
        image = kit.model.isWoman ? "WomenBrowFibres.png" : "MenBrowFibres.png"
        color = UIColor(red:CGFloat(rgb.0)*0.82/255,green:CGFloat(rgb.1)*0.76/255,
                        blue:CGFloat(rgb.2)*0.72/255,alpha:1)
      }
      mat.faceCulling = .none
      let lashOpacity: Float = kit.model.isWoman ? 0.85 : kit.customFace?.rig?.illustrated == true ? 0.42 : 0.59
      let pilot = kit.customFace == nil && TourPortrait(kit.model) != nil
      let lash = pilot ? (kit.model == .mara ? Float(0.48) : kit.model.isWoman ? 0.64 : 0.36) : lashOpacity
      let brow: Float = pilot ? (kit.model.isWoman ? 0.80 : 0.71) : 0.89
      mat.blending = .transparent(opacity:.init(floatLiteral:name == "Lashes" ? lash : brow))
      mat.opacityThreshold = kit.model.isWoman ? 0.23 : 0.26
    case "SportsFrames":
      color = UIColor(red:0.18,green:0.115,blue:0.082,alpha:1)
      mat.roughness = .init(floatLiteral:0.38)
    case "Hair","Waves":
      hidden = kit.headwear != .plain
      image = name == "Hair" ? "IconPlayerHair.png" : "IconWaves.png"
      color = UIColor(red:1,green:0.92,blue:0.84,alpha:1)
      mat.faceCulling = .none
      mat.roughness = .init(floatLiteral:0.62)
      mat.blending = .transparent(opacity:.init(floatLiteral:1))
      mat.opacityThreshold = 0.28
    case "GroomBase","PonyCore","GroomStrands","HairlineFibres","SweepFibres","LockBody","LooseLayers","LooseFringe","Braids":
      let rgb = kit.customFace?.hair?.rgb ?? groomColor(kit.model)
      let strands = name == "GroomStrands" || name == "LooseFringe"
      hidden = !showsHair(name,kit:kit)
      if fittedHair, let kind = hairSurfaces[name] {
        color = UIColor(red:CGFloat(rgb.0)/255,green:CGFloat(rgb.1)/255,blue:CGFloat(rgb.2)/255,alpha:1)
        image = name == "GroomBase" ? "WomenHairRoots.png" : "GroomUndercoat.png"
        mat.roughness = .init(floatLiteral:0.66)
        mat.specular = .init(floatLiteral:0.15)
        mat.faceCulling = .none
        let flowing = kit.customFace == nil && (kit.model == .mara || kit.model == .nico)
        if flowing && (name == "GroomStrands" || name == "PonyCore") {
          mat.blending = .transparent(opacity:.init(floatLiteral:1))
          mat.opacityThreshold = 0.38
        } else if kind < 1.5 && !(flowing && name == "GroomBase") {
          mat.blending = .transparent(opacity:.init(floatLiteral:1))
        }
        break
      }
      let brightness: CGFloat = name == "SweepFibres" ? 1.08 : strands ? 1.18 : (name == "GroomBase" ? 1.11 : 0.95)
      color = UIColor(red:CGFloat(rgb.0)*brightness/255,green:CGFloat(rgb.1)*brightness/255,
                      blue:CGFloat(rgb.2)*brightness/255,alpha:1)
      mat.roughness = .init(floatLiteral:strands ? 0.49 : 0.63)
      mat.specular = .init(floatLiteral:strands ? 0.28 : 0.18)
      mat.faceCulling = .none
      if name == "LockBody" { image = "GroomUndercoat.png" }
      if name == "GroomStrands" || name == "GroomBase" {
        image = strands ? "GroomFibres.png" : "WomenHairRoots.png"
        let coverage: Float = name == "GroomBase" && kit.model == .luca ? 0.79 : 1
        mat.blending = .transparent(opacity:.init(floatLiteral:coverage))
        mat.opacityThreshold = strands ? 0.23 : 0.10
      }
      if name == "LooseLayers" || name == "LooseFringe" {
        // This strip has a dense centre and feathered tips at court distance.
        // Keep individual fibres on the surrounding crown and flyaways.
        switch kit.model {
        case .sylvie,.emil,.tessa,.finn: image = "WheatWaves.png"
        case .faye: image = "AuburnWaves.png"
        default: image = "IconWaves.png"
        }
        color = UIColor(red:min(1,CGFloat(rgb.0)/58),green:min(1,CGFloat(rgb.1)/41),
                        blue:min(1,CGFloat(rgb.2)/36),alpha:1)
        mat.blending = .transparent(opacity:.init(floatLiteral:1))
        mat.opacityThreshold = 0.27
      }
    case "TourMetal":
      color = UIColor(red:0.90,green:0.77,blue:0.55,alpha:1)
      mat.metallic = .init(floatLiteral:0.68)
      mat.roughness = .init(floatLiteral:0.28)
    case "TennisJewelry":
      color = UIColor(red:1.0,green:0.83,blue:0.52,alpha:1)
      mat.metallic = .init(floatLiteral:0.66)
      mat.roughness = .init(floatLiteral:0.30)
      hidden = !kit.accessories.tennisJewelry
    case "SatinBow":
      color = UIColor(red:0.68,green:0.28,blue:0.43,alpha:1)
      mat.roughness = .init(floatLiteral:0.31)
      mat.specular = .init(floatLiteral:0.44)
      mat.faceCulling = .none
      hidden = !kit.accessories.satinBow
    case "TourCord":
      color = kit.color.tint
      image = "TourWeave.jpg"
      mat.roughness = .init(floatLiteral:0.88)
    case "TourTracker":
      color = UIColor(white:0.16,alpha:1)
      mat.roughness = .init(floatLiteral:0.44)
    case "PonyElastic":
      color = kit.model.isWoman ? kit.color.tint : UIColor(white:0.12,alpha:1)
      mat.roughness = .init(floatLiteral:0.93)
    case "Wristband":
      mat.faceCulling = .none
      if kit.accessories.terryWristbands {
        color = UIColor(red:0.68,green:0.82,blue:0.75,alpha:1)
        image = "TourWeave.jpg"
        if let terry = texture("TerryNormal.png") { mat.normal = .init(texture:terry) }
      } else {
        color = kit.wristband == .match ? kit.color.tint : .white
      }
      mat.roughness = .init(floatLiteral:0.95)
    case "Teeth":
      image = "CourtTeeth.jpg"
      color = UIColor(red:0.97,green:0.95,blue:0.90,alpha:1)
      mat.roughness = .init(floatLiteral:0.57)
      mat.specular = .init(floatLiteral:0.22)
    case "Eyes":
      switch kit.model {
      case .sylvie, .anton, .emil, .finn: image = "SteelEyes.jpg"
      case .bea, .ellis: image = "MossEyes.jpg"
      case .lina, .remy, .ilan: image = "HazelEyes.jpg"
      case .sara, .iconPlayer, .woman, .mara, .etta, .faye, .zuri, .man, .nico, .tomas, .luca, .tessa, .midnightBlue, .raul: image = "UmberEyes.jpg"
      }
      if let eyes = kit.customFace?.eyes { image = eyes.texture }
      color = kit.model == .mara && kit.customFace == nil
        ? UIColor(red:0.85,green:0.82,blue:0.79,alpha:1)
        : UIColor(red:0.94,green:0.92,blue:0.90,alpha:1)
      if kit.model.usesSharedCourtRig {
        // Preserve the iris pigment and its painted catchlight. A glossy
        // clearcoat reflects the court across the lower half of the eye.
        mat.roughness = .init(floatLiteral:0.62)
        mat.specular = .init(floatLiteral:0.045)
        mat.clearcoat = .init(floatLiteral:0)
        break
      }
      mat.roughness = .init(floatLiteral:0.24)
      mat.specular = .init(floatLiteral:0.28)
      mat.clearcoat = .init(floatLiteral:0.30)
      mat.clearcoatRoughness = .init(floatLiteral:0.23)
    case "Shoe":
      image = kit.model == .midnightBlue && kit.shoe == .midnight ? "MidnightBlueShoes.jpg" : kit.shoe.texture
    case "Sock":
      color = UIColor(white:0.90,alpha:1)
    case "VarsityCrew","VarsityKnee":
      image = "VarsitySock.jpg"
      hidden = kit.accessories.socks != (name == "VarsityCrew" ? .crew : .knee)
      mat.faceCulling = .none
    case "Shorts","Liner","Skort":
      switch kit.bottomColor {
      case .graphite: color = UIColor(red:0.22,green:0.26,blue:0.31,alpha:1)
      case .white: color = UIColor(white:0.97,alpha:1)
      case .match: color = kit.color.tint
      }
      image = "TourWeave.jpg"
      hidden = name == "Shorts" ? kit.skort : !kit.skort
    case "Tank","TankBinding":
      hidden = kit.shirt != .sleeveless
      let binding = name == "TankBinding"
      color = binding ? kit.color.tint.sidePanelTint : kit.color.tint
      image = "TourWeave.jpg"
      mat.roughness = .init(floatLiteral:0.88)
    case "SidePanel":
      hidden = kit.shirt == .sleeveless
      color = kit.color.tint.sidePanelTint
      image = "TourWeave.jpg"
    case "Shirt","Sleeves":
      color = kit.color.tint; image = "TourWeave.jpg"
      hidden = kit.shirt == .sleeveless
    case "PoloButtons":
      color = UIColor(white:0.88,alpha:1)
      mat.roughness = .init(floatLiteral:0.34)
      mat.clearcoat = .init(floatLiteral:0.25)
      hidden = kit.shirt != .polo
      mat.faceCulling = .none
    case "Collar","CollarEdge","Placket":
      image = "TourWeave.jpg"
      color = kit.color.tint.sidePanelTint
      hidden = kit.shirt != .polo && !(name == "Placket" && kit.usesMensTailoring)
    case "SleeveEdge":
      color = kit.color.tint.sidePanelTint
      hidden = kit.model.isWoman || kit.shirt != .polo
    case "Headband":
      mat.faceCulling = .none
      if kit.model.isWoman && kit.headwear == .band { color = kit.color.tint }
      if kit.headwear == .visor { color = kit.accessories.retroVisor ? .init(red:0.49,green:0.23,blue:0.16,alpha:1) : visorTint(kit.model) }
      image = "TourWeave.jpg"
      hidden = kit.headwear == .plain
    case "Visor":
      image = "TourWeave.jpg"
      color = kit.accessories.retroVisor ? .init(red:0.97,green:0.83,blue:0.63,alpha:1) : visorTint(kit.model)
      hidden = kit.headwear != .visor
      mat.faceCulling = .none
    default: break
    }
    if kit.usesMidnightBlueTrim {
      switch name {
      case "Shirt", "SidePanel", "Sleeves", "Sock":
        color = .white
        image = "MidnightBlueKit.jpg"
      case "Shorts" where kit.bottomColor == .graphite:
        color = .white
        image = "MidnightBlueKit.jpg"
      case "Wristband" where surface == "Wristband" && kit.wristband == .match:
        color = UIColor(red:0.14,green:0.17,blue:0.29,alpha:1)
      default: break
      }
    }
    if let outfit = kit.outfit, ["Tank","Shirt","Skort"].contains(name) { image = "Knit-"+outfit.rawValue+".jpg" }
    let skinAtlas = ["Skin", "TankSkin", "CrewSkin", "HairRoots"].contains(surface)
      ? personalSkin : nil
    mat.baseColor = .init(tint:color,texture:skinAtlas ?? image.flatMap(texture))
    if ["Tank","TankBinding","Shirt","SidePanel","Sleeves","Shorts","Liner","Skort","Sock","Collar","CollarEdge","Placket"].contains(name) { mat.faceCulling = .none }
    if ["Tank","TankBinding","Shirt","SidePanel","Sleeves","Shorts","Skort","Liner"].contains(name),
       let normal = texture("TourWeaveNormal.png") {
      mat.normal = .init(texture:normal)
    }
    if ["Tank","TankBinding","Shirt","SidePanel","Sleeves","Skort","Shorts","Liner"].contains(name) {
      mat.roughness = .init(floatLiteral:name == "TankBinding" ? 0.52 : (name == "Shorts" ? 0.84 : 0.73))
      mat.specular = .init(floatLiteral:0.24)
    }
    if hidden { hide(&mat) }
    return mat
  }

  static func hide(_ material: inout PhysicallyBasedMaterial) {
    material.blending = .transparent(opacity:.init(floatLiteral:0))
    material.opacityThreshold = 0.99
    if #available(iOS 18.0, *) { material.writesDepth = false }
  }

  private func anchor(_ joint: Joint) -> SIMD3<Float> { rest[index[joint]!] }
  private func set(_ joint: Joint, at point: SIMD3<Float>, rotation: simd_quatf) {
    let i = index[joint]!
    transforms[i].rotation = rotation * bindRotation[i]
    transforms[i].translation = point/modelScale
  }

  /// The mesh bake weights each vertex between adjacent frames on this arc.
  /// All frames rotate rigidly around the same anatomical joint centre.
  private func setBendArc(_ joints: (Joint,Joint,Joint), at pivot: SIMD3<Float>, from a: simd_quatf, to b: simd_quatf, midpoint: simd_quatf? = nil) {
    let half = midpoint ?? simd_slerp(a,b,0.5)
    set(joints.0,at:pivot,rotation:simd_slerp(a,half,0.5))
    set(joints.1,at:pivot,rotation:half)
    set(joints.2,at:pivot,rotation:simd_slerp(half,b,0.5))
  }

  private func align(_ joint: Joint, end: Joint, from a: SIMD3<Float>, to b: SIMD3<Float>, base: simd_quatf, pole: (rest:SIMD3<Float>,pose:SIMD3<Float>)? = nil) -> simd_quatf {
    let direction = b-a
    var rotation: simd_quatf
    if simd_length_squared(direction) > 0.00001 {
      let bind = base.act(simd_normalize(anchor(end)-anchor(joint)))
      rotation = simd_quatf(from:bind,to:simd_normalize(direction)) * base
    } else { rotation = base }
    if let pole, simd_length_squared(direction)>0.00001 {
      let axis = simd_normalize(direction)
      let src = rotation.act(pole.rest), dst = pole.pose
      let x = src-axis*simd_dot(src,axis), y = dst-axis*simd_dot(dst,axis)
      if min(simd_length_squared(x),simd_length_squared(y))>0.0007 {
        let from = simd_normalize(x), to = simd_normalize(y)
        // A nearly straight limb carries little roll information. Suppress
        // that correction gradually, including when the bend planes oppose.
        let confidence = min(1, simd_length(y) / 0.115)
        let twist = atan2(simd_dot(axis,simd_cross(from,to)),max(0.40,simd_dot(from,to)))
        rotation = simd_quatf(angle:twist*confidence,axis:axis)*rotation
      }
    }
    return rotation
  }

  private static func clothAzimuth(_ point: SIMD3<Float>) -> Float {
    atan2(point.x,point.z)
  }

  @available(iOS 18.0, *)
  private static func clothProbes(mesh: MeshResource, slots: Set<Int>, bindNames: [String],
                                  standardJoints: [Joint:Int], hip: Float, garment: Bool = false) -> [ClothProbe] {
    let geometry = mesh.contents
    let runtime = Dictionary(uniqueKeysWithValues:bindNames.enumerated().map { ($0.element,$0.offset) })
    var result: [ClothProbe] = []
    var cells: Set<SIMD3<Int32>> = []
    var vertices: Set<SIMD3<Float>> = []
    for model in geometry.models {
      for part in model.parts where slots.contains(part.materialIndex) {
        let rig = geometry.skeletons.first { $0.id == part.skeletonID }
          ?? (geometry.skeletons.count == 1 ? geometry.skeletons.first : nil)
        guard let rig, let weights = part.jointInfluences.map({ Array($0.influences) }) else { continue }
        let positions = Array(part.positions)
        guard !positions.isEmpty, !weights.isEmpty, weights.count.isMultiple(of:positions.count) else { continue }
        let stride = weights.count/positions.count
        let names = rig.joints.map { String($0.name.split(separator:"/").last ?? "") }
        for (vertex,p) in positions.enumerated() {
          guard abs(p.x) < 0.31, p.y > hip-0.30, p.y < hip+0.10 else { continue }
          let influences = weights[(vertex*stride)..<((vertex+1)*stride)].filter { $0.weight > 0.001 }
          guard influences.allSatisfy({ names.indices.contains($0.jointIndex) }) else { continue }
          let onLeg = influences.reduce(Float(0)) { sum, influence in
            let name = names[influence.jointIndex]
            let leg = name.hasPrefix("thigh") || name.hasPrefix("shin")
              || name.hasPrefix("hipCap") || name.hasPrefix("kneeCap")
            return sum+(leg ? influence.weight : 0)
          }
          // Drape bones already move with the skirt. They cannot act as an
          // obstacle for its collision solver or it will push against itself.
          let draped = influences.contains { names[$0.jointIndex].hasPrefix("drape") }
          guard garment ? draped : (onLeg > 0.45 && !draped) else { continue }
          let cell = SIMD3<Int32>(Int32(floor(p.x/0.029)), Int32(floor(p.y/0.026)), Int32(floor(p.z/0.029)))
          if !garment && cells.contains(cell) { continue }
          if garment && !vertices.insert(p).inserted { continue }
          let points = influences.compactMap { influence -> ClothInfluence? in
            let source = rig.joints[influence.jointIndex]
            let joint = runtime[source.name] ?? Joint(rawValue:names[influence.jointIndex]).flatMap { standardJoints[$0] }
            guard let joint else { return nil }
            let local = source.inverseBindPoseMatrix*SIMD4<Float>(p,1)
            return ClothInfluence(joint:joint,weightedBindPoint:local*influence.weight)
          }
          if points.count == influences.count {
            cells.insert(cell)
            result.append(ClothProbe(influences:points))
          }
        }
      }
    }
    return result
  }

  private static let clothSectors = 24

  private static func clothSector(_ radial: SIMD3<Float>) -> Int {
    let angle = clothAzimuth(radial) + .pi
    return Int(angle*Float(clothSectors)/(2*Float.pi))%clothSectors
  }

  private func skirtObstacles(relativeTo hip: SIMD3<Float>, rotation: simd_quatf) -> [[SIMD3<Float>]] {
    var sectors = [[SIMD3<Float>]](repeating:[],count:Self.clothSectors)
    guard !clothProbes.isEmpty else { return sectors }
    let joints = transforms.map(\.matrix)
    let inverse = rotation.inverse
    for probe in clothProbes {
      let posed = probe.influences.reduce(SIMD4<Float>.zero) { accumulated,binding in
        accumulated+joints[binding.joint]*binding.weightedBindPoint
      }
      let point = inverse.act(SIMD3<Float>(posed.x,posed.y,posed.z)*modelScale-hip)
      sectors[Self.clothSector(point)].append(point)
    }
    return sectors
  }

  /// Each course of pleats wraps around both thighs. The front panels can
  /// ride up on a bent lead knee while the back stays down over the other leg.
  private func poseSkirt(hip: SIMD3<Float>, hips: simd_quatf, up: SIMD3<Float>,
                         wind: SIMD3<Float>, ripple: SIMD2<Float>, twist: Float, straightPortrait: Bool, matchMotion: Bool, walkingSara: Bool) {
    func leg(_ thigh: Joint,_ shin: Joint) -> (at:SIMD3<Float>,line:SIMD3<Float>,inverseLengthSquared:Float,swing:simd_quatf,bind:SIMD3<Float>) {
      let h = transforms[index[thigh]!].translation*modelScale
      let k = transforms[index[shin]!].translation*modelScale
      let bind = anchor(thigh)
      let direction = simd_normalize(k-h)
      let swing = simd_quatf(from:hips.act(simd_normalize(anchor(shin)-bind)),to:direction)*hips
      return (h,k-h,1/max(0.000001,simd_length_squared(k-h)),swing,bind)
    }
    let left = leg(.thighL,.shinL), right = leg(.thighR,.shinR)
    let thighs = [left,right]
    let obstacles = skirtObstacles(relativeTo:hip,rotation:hips)
    let inverse = hips.inverse
    let saraSkort = profile.cut == .dress
    let fittedSkort: Bool
    if #available(iOS 18, *) { fittedSkort = hairStyle.isWoman }
    else { fittedSkort = false }
    let fittedPortrait = straightPortrait && fittedSkort
    // In Sara’s staggered lobby stance the near thigh comes forward
    // under the hem while the opposite hip bears the weight. Let the
    // fabric bridge both contours without changing her stance.
    let saraPortrait = fittedPortrait && saraSkort
    let activeDrape = (matchMotion && (fittedSkort || saraSkort)) || walkingSara
    let bindHipHeight = hipMid.y/modelScale
    let thighAxes = thighs.map { $0.line*sqrt($0.inverseLengthSquared) }
    // Introduce clearance above the raised thigh before the leg reaches
    // horizontal. Keep the original drape on a quiet or planted stance.
    let highKnee = max(simd_dot(thighAxes[0],up),simd_dot(thighAxes[1],up))
    let kneeRise = activeDrape ? min(1,max(0,(highKnee+0.82)/0.42)) : 0
    let rise = kneeRise*kneeRise*(3-2*kneeRise)
    let thighFlex = thighAxes.map { axis -> Float in
      let height = min(1,max(0,(simd_dot(axis,up)+0.80)/0.42))
      return height*height*(3-2*height)
    }
    let localLegs = thighs.map { (start:inverse.act($0.at-hip),line:inverse.act($0.line)) }
    func thighLoad(_ side: Int, facing radial: SIMD3<Float>) -> Float {
      let wrap = min(1,max(0,(simd_dot(thighAxes[side],radial)+0.16)/0.66))
      return wrap*wrap*(3-2*wrap)*thighFlex[side]
    }
    // As the legs separate, draw in the free pleats before the clearance pass.
    let separation = simd_length(thighAxes[0]-thighAxes[1])
    let hemTuck = (saraSkort || activeDrape) ? modelScale*0.016*min(1,max(0,(separation-0.20)/0.65)) : 0
    let split = activeDrape ? min(1,max(0,(separation-0.82)/0.72)) : 0
    let splitLoad = split*split*(3-2*split)
    for course in courses {
      let q = course.release
      // Let the hem hang between the thighs in a split stance. Following
      // the entire leg swing lifts the side seams into rigid wings.
      let carry = q*(activeDrape ? 0.53-0.085*rise : 0.70)
      let l = simd_slerp(hips,left.swing,carry), r = simd_slerp(hips,right.swing,carry)
      let turn = simd_quatf(angle:twist*q*0.36,axis:up)
      let clothFollow = q*(0.40+0.14*q)
      let slack = min(1,max(0,(q-0.06)/0.49))
      let bridge = 4*q*(1-q)
      let support = 0.22*(1-0.34*q)+(saraSkort ? 0.106 : 0.078)*bridge*bridge
      let liftWeight = modelScale*support*slack*slack*(3-2*slack)
      var fitted: [(index:Int,point:SIMD3<Float>,outward:SIMD3<Float>,rotation:simd_quatf,offset:Float,
                    fit:SIMD3<Float>,load:Float)] = []
      for panel in course.panels {
        let out = hips.act(panel.outward)
        let horizontal = out-up*simd_dot(out,up)
        let radial = simd_length_squared(horizontal) > 0.001 ? simd_normalize(horizontal) : out
        // The raised thigh takes up the slack across a broad part of the
        // hem. Blend back to the hanging direction across the side seams.
        let leftLoad = activeDrape ? thighLoad(0,facing:radial) : 0
        let rightLoad = activeDrape ? thighLoad(1,facing:radial) : 0
        let leftDrape = leftLoad > 0 ? simd_slerp(l,left.swing,clothFollow*leftLoad) : l
        let rightDrape = rightLoad > 0 ? simd_slerp(r,right.swing,clothFollow*rightLoad) : r
        let a = left.at+leftDrape.act(panel.point-left.bind)
        let b = right.at+rightDrape.act(panel.point-right.bind)
        let share = max(0,min(1,panel.rightShare+simd_dot(b-a,out)*q*4.4))
        let w = share*share*(3-2*share)
        let rotation = simd_slerp(leftDrape,rightDrape,w)
        let normal = rotation.act(panel.outward)
        let wave = ripple.x+(ripple.y-ripple.x)*w
        var at = hip+turn.act(a+(b-a)*w-hip)
        // Give the lower courses a flared, pressed edge. The waistband
        // stays anchored when the skirt twists around a bent lead leg.
        let pleat = cos(12 * atan2(panel.outward.x,panel.outward.z))
        at += normal * ((0.001+0.0015*pleat)*q*q*modelScale)
        let pressure = max(0,simd_dot(normal,wind))
        // The free hem lifts on the exposed side. The fitted upper courses stay close to the hips.
        at += (wind*(0.24*q)+normal*((pressure*0.15+0.050*abs(wave))*q))*0.65
        at += up*((wave*0.085+pressure*0.19)*q*q)
        let release = min(1,max(0,(q-0.10+0.079*rise)/(0.65-0.25*rise)))
        let drape = saraPortrait ? min(1,q/0.61) : release
        let ease = drape*drape*(3-2*drape)
        let load = max(leftLoad,rightLoad)
        at += up*(liftWeight*load)
        // When a knee lifts forward, the nearby portion of the hem rides up
        // over that thigh. In a wide stance it clears sideways instead.
        var lift: Float = 0
        for axis in thighAxes {
          let flex = min(1,max(0,(simd_dot(axis,up)+0.88)/0.58))
          let facesPanel = max(0,simd_dot(axis,radial))
          lift = max(lift,1.85*flex*facesPanel*ease)
        }
        if activeDrape { lift *= 0.76-0.13*rise }
        at -= radial*(hemTuck*ease)
        let outward = simd_normalize(radial+up*lift)
        let sideSeam = abs(panel.outward.x)
        let allowance = modelScale*(saraPortrait ? 0.072 : fittedPortrait ? 0.051 : 0.144-0.015*sideSeam*sideSeam+0.072*lift)*ease
        var surface = at
        if fittedSkort {
          let bind = panel.point/modelScale
          let fit = CourtAvatarFit.straightSkort(bind,hipHeight:bindHipHeight,athlete:hairStyle)-bind
          surface += (turn*rotation).act(fit*modelScale)
        }
        var correction: Float = 0
        for _ in 0..<2 {
          for (side,thigh) in thighs.enumerated() {
            let fromHip = surface+outward*correction-thigh.at
            let t = simd_dot(fromHip,thigh.line)*thigh.inverseLengthSquared
            let along = max(0,min(1,t))
            let delta = fromHip-thigh.line*along
            // The upper liner is wider than the skin-only debug capsule.
            // As the course releases, give the outside quad room to spread.
            let targetedRadius: Float = fittedPortrait && !clothProbes.isEmpty ? (saraPortrait ? 0.100-0.024*along : 0.091-0.029*along)
              : (clothProbes.isEmpty ? 0.136-0.050*along : 0.112-0.038*along)
            let quad = max(0,simd_dot(thighAxes[side],radial))
            let sideTension = 0.033*splitLoad*quad*(0.5+0.5*q)
            let hemRadius = modelScale*(targetedRadius+0.014*quad*(1-q)*rise+sideTension)
            let restRadius = min(panel.thighClearance[side],hemRadius)
            let radius = restRadius+(hemRadius-restRadius)*ease
            let gap = radius*radius-simd_length_squared(delta)
            let axis = t > 0 && t < 1 ? simd_normalize(thigh.line) : SIMD3<Float>.zero
            let direction = outward-axis*simd_dot(outward,axis)
            let rate = max(0.055,simd_length_squared(direction))
            let offset = simd_dot(delta,direction)
            let discriminant = offset*offset+gap*rate
            // Use the outer intersection even if the panel begins on the
            // inside of a leg that's swung past it during a forward lunge.
            guard discriminant > 0, correction < allowance else { continue }
            let needed = (sqrt(discriminant)-offset)/rate
            correction = min(allowance,correction+max(0,needed))
          }
        }
        if ease > 0.01, !clothProbes.isEmpty {
          let local = inverse.act(surface-hip)
          let direction = inverse.act(outward)
          let tangent = SIMD3<Float>(-panel.outward.z,0,panel.outward.x)
          let heightAxis = simd_cross(direction,tangent)
          let sector = Self.clothSector(local)
          let n = Self.clothSectors
          let span = modelScale*(saraPortrait ? 0.080 : fittedPortrait ? 0.055 : 0.092+0.025*lift)
          let width = modelScale*(saraPortrait ? 0.061 : fittedPortrait ? 0.046 : 0.048+0.028*q)
          let clearance = modelScale*(saraPortrait ? 0.014 : fittedPortrait ? 0.011 : 0.016)+hemTuck*0.60
          for offset in -2...2 {
            for point in obstacles[(sector+offset+n)%n] {
              let delta = point-local
              let height = 1-abs(simd_dot(delta,heightAxis))/span
              let near = 1-abs(simd_dot(delta,tangent))/width
              if height > 0, near > 0 {
                let response: Float = saraPortrait ? 1.47 : fittedPortrait ? 1.25 : activeDrape ? 1.65-0.045*rise : 2.4
                let over = (simd_dot(delta,direction)+clearance)*height*near*response
                correction = max(correction,min(allowance,over))
              }
            }
          }
        }
        fitted.append((panel.joint,at,outward,turn*rotation,correction,surface-at,load))
      }
      for i in fitted.indices {
        let guide = fitted[i], count = fitted.count
        // Give both neighbours some ease around a loaded leg so individual
        // pleats cannot spike out while the rest of the hem stays flat.
        let left = fitted[(i+count-1)%count].offset
        let right = fitted[(i+1)%count].offset
        // Keep clearance over the knee without carrying the full
        // displacement into adjacent loose panels at the front hem.
        let spread: Float = saraPortrait ? 0.61 : activeDrape ? 0.55+rise*(0.065-0.16*q*q) : 0.36
        var at = guide.point+guide.outward*max(guide.offset,max(left,right)*spread)
        let edgeLift = 0.67*splitLoad*q*q
        if max(guide.load,edgeLift) > 0 {
          // Once radial spreading is complete, check the vertical silhouette
          // of the elevated thigh. A radial ray can miss a leg above the hem.
          let sample = inverse.act(at+guide.fit-hip)
          let base = SIMD2(sample.x,sample.z)
          var lift: Float = 0
          for (side,leg) in localLegs.enumerated() {
            let support = max(thighFlex[side],edgeLift)
            guard support > 0 else { continue }
            let start = SIMD2(leg.start.x,leg.start.z)
            let line = SIMD2(leg.line.x,leg.line.z)
            let squared = simd_length_squared(line)
            guard squared > 0.006 else { continue }
            let center = min(1,max(0,simd_dot(base-start,line)/squared))
            for offset: Float in [-0.12,0,0.12] {
              let t = min(1,max(0,center+offset))
              let radius = modelScale*(0.142-0.051*t)
              let distance = simd_distance(base,start+line*t)
              let inside = min(1,max(0,(radius+0.018*modelScale-distance)/(0.041*modelScale)))
              let cap = sqrt(max(0,radius*radius-distance*distance))
              let top = leg.start.y+leg.line.y*t+cap+0.014*modelScale
              lift = max(lift,max(0,top-sample.y)*inside*inside*(3-2*inside)*support)
            }
          }
          let release = min(1,max(0,(q-0.07)/0.48))
          let raised = min(1,1.7*guide.load)
          at += hips.act([0,min(0.135*modelScale,lift)*release*release*(3-2*release)*max(raised,edgeLift),0])
        }
        if saraPortrait {
          // Leave clearance between the upper pleats over both quadriceps.
          // The waistband and the bottom edge keep their original fit.
          at += guide.outward*(modelScale*0.006*bridge*bridge)
          let hem = min(1,max(0,(q-0.42)/0.50))
          // The free leg angles forward. Carry the lower pleats over the
          // quadriceps in the direction the thigh projects, keeping the
          // side seam close to the hip.
          let lead = thighAxes[1]-up*simd_dot(thighAxes[1],up)
          let forward = min(1,max(0,simd_dot(guide.outward,lead)*4))
          at += lead*(modelScale*0.055*hem*hem*(3-2*hem)*forward)
        }
        if rise > 0 {
          // Lift the fabric between the waist and the hem, with the most
          // give at the forward-facing pleat over the raised knee.
          let pressure = max(0,simd_dot(thighAxes[0],guide.outward),simd_dot(thighAxes[1],guide.outward))
          at += up*(0.025*pressure*(4*q*(1-q))*rise)
        }
        at.y = max(0.013*modelScale,at.y)
        transforms[guide.index].translation = at/modelScale
        transforms[guide.index].rotation = guide.rotation
      }
    }
    guard matchMotion, fittedSkort, splitLoad > 0, rise > 0, !skirtSamples.isEmpty else { return }
    fitSkinnedPleats(legs:thighs.map { ($0.at/modelScale,$0.line/modelScale) },
                     up:up,flex:thighFlex,load:splitLoad*rise)
  }

  // A pleat can cross a thigh between two clear guides. Evaluate the imported
  // blend at the actual fabric vertices, then share the deepest contact with
  // the guides that skin that vertex. Work in unscaled model coordinates.
  private func fitSkinnedPleats(legs: [(start:SIMD3<Float>,line:SIMD3<Float>)],
                                up: SIMD3<Float>, flex: [Float], load: Float) {
    let matrices = transforms.map(\.matrix)
    let inverseLengths = legs.map { 1/max(0.0001,simd_length_squared($0.line)) }
    var offsets = [SIMD3<Float>](repeating:.zero,count:transforms.count)
    for sample in skirtSamples {
      let p = sample.influences.reduce(SIMD4<Float>.zero) { sum,binding in
        sum+matrices[binding.joint]*binding.weightedBindPoint
      }
      let point = SIMD3<Float>(p.x,p.y,p.z)
      for side in legs.indices {
        let leg = legs[side]
        let t = simd_dot(point-leg.start,leg.line)*inverseLengths[side]
        guard t > 0, t < 0.95 else { continue }
        let delta = point-leg.start-leg.line*t
        let radius: Float = 0.131-0.046*t
        let distance = simd_length(delta)
        guard distance < radius else { continue }
        let support = min(1,t/0.16)
        let normal = delta/max(0.001,distance)
        let lift = up*flex[side]*max(0,1-simd_dot(normal,up))
        let direction = normal+lift
        let gap = min(0.052,(radius-distance)*1.25)*support*load
        let shift = direction*(gap/max(0.1,simd_length(direction)))
        for binding in sample.influences {
          let joint = binding.joint
          let candidate = shift*min(1,2*binding.weightedBindPoint.w)
          if simd_length_squared(candidate) > simd_length_squared(offsets[joint]) {
            offsets[joint] = candidate
          }
        }
      }
    }
    for course in courses {
      let ring = course.panels
      for (i,panel) in ring.enumerated() {
        let before = offsets[ring[(i+ring.count-1)%ring.count].joint]
        let after = offsets[ring[(i+1)%ring.count].joint]
        let offset = offsets[panel.joint]*0.82+(before+after)*0.15
        transforms[panel.joint].translation += offset
      }
    }
  }

  // Follow the interview's palm opening. Let the index lead and the
  // outer fingers stay curved, with the tips following their knuckles.
  private func interviewFinger(_ finger: Finger, relaxed: simd_quatf, time: Float) -> simd_quatf {
    let delay: Float
    let fold: Float
    let fan: Float
    switch finger.digit {
    case 1: (delay,fold,fan) = (0.035,0.13,0.055)
    case 2: (delay,fold,fan) = (0,0.012,0.092)
    case 3: (delay,fold,fan) = (0.032,0.066,0.018)
    case 4: (delay,fold,fan) = (0.065,0.133,-0.034)
    default: (delay,fold,fan) = (0.095,0.205,-0.102)
    }
    let lag = delay + Float(finger.segment-1)*0.018
    func ease(_ u: Float) -> Float {
      let x = min(1,max(0,u))
      return x*x*(3-2*x)
    }
    let open = ease((time-1.53-lag)/0.50)*(1-ease((time-2.28+lag)/0.67))
    guard open > 0 else { return relaxed }
    // The fitted fist already gives the thumb its own opposition axis.
    let curl = simd_slerp(relaxed,finger.fist,fold*open)
    guard finger.segment == 1 else { return curl }
    let side: Float = finger.side == 0 ? 1 : -1
    let axis = leftPalmNormal * SIMD3<Float>(side,1,1)
    return simd_quatf(angle:side*fan*open,axis:axis)*curl
  }

  func pose(_ p: AthletePose, handshake: Bool, renderMesh: Bool = true, plantedPortrait: Bool = false,
            uprightPortrait: Bool = false, winnerStep: Bool = false, lobbyAction: RaulLobbyAction? = nil,
            interviewTime: Float? = nil, ballHold: Float = 0, palmUp: Float = 0) {
    let woman = hairStyle.isWoman
    let closeStance = plantedPortrait && woman
    // Only relax the standing portrait. A match, walk or warm-up must
    // keep the recorded knee flexion and planted foot targets.
    let tallStance = closeStance && hairStyle.usesAthleticSeparates && !handshake && !winnerStep && p.walkWeight == 0
    let balancedLobby = plantedPortrait && !usesMeasuredFit
    let fittedMatch = p.fittedMatch && !handshake && !plantedPortrait && p.walkWeight == 0
    let saraCourt = woman && profile.model.usesFittedStance && fittedMatch && p.diveWeight == 0 && p.floorBrace == 0
    let blink = profile.model.usesFittedStance
      ? SaraFaceFit.closure(blink:p.blink,contact:p.contactWeight,serve:p.serviceArmWeight) : p.blink
    // A captured bend can cross the hinge axis on a differently sized rig.
    // Use the rendered athlete's lengths and anatomical bend guides.
    let standardMen = !woman && !usesMeasuredFit
    let fittedMan = standardMen && fittedMatch && p.serviceArmWeight == 0
    let fittedWoman = woman && !profile.model.usesFittedStance && fittedMatch && p.serviceArmWeight == 0
    // The non-airborne slide braces on the free hand. Follow the bend
    // through that plant without changing the normal stride or stroke.
    let slide = fittedMatch && (profile.model.usesFittedStance || usesMeasuredFit)
      && p.floorBrace > 0 && p.diveWeight == 0
    let trackKnees = fittedMan || fittedWoman || slide
    let diveLanding = fittedMan && p.diveWeight > 0.75 && p.floorBrace > 0
      && [.remy,.ellis,.finn,.luca,.tomas,.anton,.man].contains(hairStyle)
    // Keep the existing arm roll timing during normal running strokes.
    let measuredStride = usesMeasuredFit && fittedMatch && p.serviceArmWeight == 0 && p.diveWeight == 0
    // WinnerWalk authors the fist, gaze and racket separately from the
    // regular walk. Retarget only its lower body to the measured skeleton.
    let step: Float = winnerStep && usesMeasuredFit ? 1 : p.walkWeight
    let raulWalk = usesMeasuredFit && (handshake ? p.walking : step > 0)
    let raulLegs = usesMeasuredFit && fittedMatch && p.diveWeight == 0 && p.floorBrace == 0
    // Filter twist about each bone without delaying its endpoints. Allow
    // quicker pronation during the service reach and through impact.
    let saraLobby = profile.model.usesFittedStance && plantedPortrait && uprightPortrait
    let rollTime = fittedMan || measuredStride || saraCourt || saraLobby ? p.sampleTime : nil
    let effortRoll: Float = saraCourt ? max(p.serviceArmWeight,p.contactWeight) : 0
    let socketWidth: Float = closeStance ? 0.86 : 1
    var hip = (p[.leftHip]+p[.rightHip])*0.5
    var capturedShoulder = (p[.leftShoulder]+p[.rightShoulder])*0.5
    let hipAxis = simd_normalize(p[.rightHip]-p[.leftHip])
    let sign: Float = side == 0 ? 1 : -1
    let hipYaw = atan2(-hipAxis.z*sign,hipAxis.x*sign)
    let facing = simd_quatf(angle:side == 0 ? 0 : .pi,axis:[0,1,0])
    // Heading follows the hips. A torso lean must not tip an otherwise
    // planted shoe through the court while the support knee is flexing.
    let footFacing = facing*simd_quatf(angle:hipYaw*(handshake ? 1 : 0.27),axis:[0,1,0])
    func footTarget(_ i: Int) -> (rotation: simd_quatf, ankle: SIMD3<Float>, toe: SIMD3<Float>, heel: SIMD3<Float>) {
      let right = i == 1
      let foot = anchor(right ? .footR : .footL)
      let toe = anchor(right ? .toeR : .toeL)-foot
      let heel = anchor(right ? .heelR : .heelL)-foot
      let heading: simd_quatf
      if let recorded = p.soleHeading, !handshake || p.walking {
        heading = facing*simd_quatf(angle:recorded[i],axis:[0,1,0])
      } else { heading = footFacing*simd_quatf(angle:p.shoeYaw[i],axis:[0,1,0]) }
      let toeAtPlant = heading*simd_quatf(angle:p.toePivotYaw[i],axis:[0,1,0])
      let rotation = heading*simd_quatf(angle:-p.heelPitch-p.footRoll[i],axis:[1,0,0])
      let shoe = p[right ? .rightShoe : .leftShoe]
      // A walking heel leads on landing. The forefoot supports toe-off.
      let landing = step > 0.5 && p.footRoll[i] < 0
      let pivot = landing ? walkingHeels[i] : toe
      let heelContact = landing && rotation.act(pivot).y < rotation.act(heel).y ? pivot : heel
      var ankle = shoe+toeAtPlant.act(pivot)-rotation.act(pivot)
      if right == p.leftHanded, p.serviceToe.y > 0 {
        // Shoe lengths differ between the two fitted bodies. Set the lead
        // toe from the actual outsole before solving the knee and pelvis.
        ankle.z += (p.serviceToe.x-(ankle+rotation.act(toe)).z)*p.serviceToe.y
      }
      let clearance = max(0,shoe.y-0.06-0.14*sin(p.heelPitch))
      ankle.y = clearance-min(rotation.act(toe).y,rotation.act(heelContact).y)
      return (rotation,ankle,toe,heelContact)
    }
    let hittingIndex = p.leftHanded ? 0 : 1
    let chestLine = simd_normalize(p[.rightShoulder]-p[.leftShoulder])
    let socketOffset = chestLine*(anchor(p.leftHanded ? .upperArmL : .upperArmR).x-shoulderMid.x)
    let radius = arms[hittingIndex].upper+arms[hittingIndex].lower+simd_distance(anchor(p.leftHanded ? .handL : .handR),anchor(p.leftHanded ? .palmL : .palmR))
    if usesMeasuredFit && !handshake && !balancedLobby && p.contactWeight > 0 {
      // A short fitted arm can reach farther by transferring weight over
      // the plant. Move the body before solving both legs against their soles.
      let ray = p[p.racketHand]-capturedShoulder-socketOffset
      let distance = simd_length(ray)
      let amount = min(0.10,max(0,distance-radius+0.015))
        * p.contactWeight * (1-p.airborneReach) * (1-p.diveWeight)
      let shift = ray*(amount/max(distance,0.001))
      hip += shift
      capturedShoulder += shift
    }
    var feetTargets = (left:footTarget(0),right:footTarget(1))
    // A live stride has no replay lookahead. Check the centres of the
    // fitted soles after toe roll, before either knee is solved. A level
    // step opens sideways, a shoe already in flight passes over its mate.
    if fittedMatch && woman && p.plantedFoot == nil && p.diveWeight == 0 && p.serviceArmWeight == 0 {
      let l = feetTargets.left, r = feetTargets.right
      let gap = r.ankle-l.ankle + (r.rotation.act(r.toe+r.heel)-l.rotation.act(l.toe+l.heel))*0.5
      let distance = simd_length(gap)
      if distance < 0.205 {
        let t = min(1,(0.205-distance)/0.095)
        let room = (0.205-distance)*t*(2-t)
        let raised = min(1,abs(gap.y)/0.082)
        let lift = raised*raised*(3-2*raised)
        let lateral = min(1,max(-1,(sign*gap.x+0.072)/0.048))
        let width = sign*0.5*room*(1-0.50*lift)*lateral
        feetTargets.left.ankle.x -= width
        feetTargets.right.ankle.x += width
        if gap.y > 0 { feetTargets.right.ankle.y += room*lift }
        else { feetTargets.left.ankle.y += room*lift }
      }
    }
    // Start the walk at this model's standing height. The reach solve below
    // lowers the pelvis just enough for the planted heel at each step.
    if p.walkWeight > 0 {
      let ankleHeight = anchor(.footL).y-min(anchor(.heelL).y,anchor(.toeL).y)
      let weightShift = hip.y-CourtWalk.hipHeight
      let extensionRatio: Float = raulWalk ? 0.989 : 0.977
      hip.y += (ankleHeight+(legs[0].upper+legs[0].lower)*extensionRatio+weightShift-hip.y)*p.walkWeight
    }
    // A taller player's natural knee flex needs a higher socket, even if
    // the reference hip is already within reach. Preserve the low airborne
    // and walking poses that have their own landing mechanics.
    let standing = max(0,min(1,(hip.y-0.53)/0.27))*(1-p.walkWeight)
    let athletic: Float = fittedMatch ? (1-p.serviceArmWeight)*(1-p.diveWeight)*(1-p.airborneReach) : 0
    // A jumping save already transfers the whole body toward the racket.
    // Fade the running adjustment as that separate reach takes over.
    let lift = min(1,p.airborneReach*100)
    let strideLoad = athletic*(1-lift*lift*(3-2*lift))
    var settle: Float = -0.12*standing
    for i in 0...1 {
      let right = i == 1
      let referenceHip = p[right ? .rightHip : .leftHip]
      let knee = p[right ? .rightKnee : .leftKnee]
      var referenceAnkle = p[right ? .rightShoe : .leftShoe]
      referenceAnkle.y += 0.18*max(0,sin(p.heelPitch+p.footRoll[i])-sin(p.heelPitch))
      let span = legs[i].span(matching:knee-referenceHip,lowerRay:referenceAnkle-knee)
      let socket = hip+hipAxis*((anchor(right ? .thighR : .thighL).x-hipMid.x)*socketWidth)
      let ankle = right ? feetTargets.right.ankle : feetTargets.left.ankle
      let d = socket-ankle
      let limit = (legs[i].upper+legs[i].lower)*(0.995-0.003*step-0.017*athletic)
      let reach = tallStance ? (legs[i].upper+legs[i].lower)*0.997 : min(span,limit)+max(0,limit-span)*step
      let height = sqrt(max(0,reach*reach-d.x*d.x-d.z*d.z))
      var drop = d.y-height
      if fittedMatch {
        // As the leg approaches horizontal, matching its bend by lowering
        // the hip alone can turn a millimetre of foot travel into a large
        // vertical jump. Gradually transfer the load along the leg instead.
        // The reach pass below still holds the foot at its recorded mark.
        let t = min(1,height/0.55)
        let projected = d.y*(1-reach/max(0.001,simd_length(d)))
        // At the edge of a long lunge, height grows as a square root.
        // Give the vertical correction a zero slope there so the
        // pelvis doesn't snap down as the ankle moves back under her.
        let flat = max(0,1-1.5*t)
        let blend = t*t*(3-2*t)*(1-strideLoad*flat*flat)
        drop = projected+(drop-projected)*blend
      }
      if step > 0.5 && (handshake || i == 1) {
        // Round the handoff between the two reach limits. A sharp max
        // makes the seat change vertical direction in a single frame
        // as the leading heel arrives. The extra flex keeps both marks.
        // The measured rig needs less overlap or both legs crouch
        // together even when the supporting shoe is under the hip.
        let range: Float = raulWalk ? 0.032 : handshake ? 0.082 : 0.065
        let blend = max(0,1-abs(settle-drop)/range)
        settle = max(settle,drop)+0.25*range*blend*blend
      } else if i == 1 && athletic > 0 {
        let blend = max(0,1-abs(settle-drop)/0.064)
        settle = max(settle,drop)+0.016*athletic*blend*blend
      } else { settle = max(settle,drop) }
    }
    hip.y -= min(0.21,settle)
    if raulLegs {
      // Share the deepest part of a load between both feet. Apply this
      // before the normal leg reach passes so the far sole stays planted.
      var relief: Float = 0
      for i in 0...1 {
        let target = i == 0 ? feetTargets.left : feetTargets.right
        let socket = hip+hipAxis*(anchor(i == 0 ? .thighL : .thighR).x-hipMid.x)
        let clearance = target.ankle.y+min(target.rotation.act(target.heel).y,target.rotation.act(target.toe).y)
        let lift = RaulLeg.supportLift(span:simd_distance(socket,target.ankle),
                                       length:legs[i].upper+legs[i].lower,clearance:clearance)
        relief = max(relief,lift)
      }
      let rise = relief*(1-p.contactWeight)*(1-p.airborneReach)
      hip.y += rise
      capturedShoulder.y += rise
    }
    if fittedMatch && !usesMeasuredFit && (p.reachTransfer != .zero || (p.saraGroundstroke && p.contactWeight > 0)) {
      // Fit the reach after the pelvis settles. The shoulder can be
      // lower than the marker even when the target arm looks reachable.
      // Shift through the hips before fitting each leg to its own footprint.
      let spine = simd_distance(shoulderMid,hipMid)
      let socket = hip + simd_normalize(capturedShoulder-hip)*spine + socketOffset
      let ray = p[p.racketHand]-socket
      let length = simd_length(ray)
      let margin: Float = 0.046
      let extra = min(0.15,max(0,length-radius+margin))
      let anticipated = max(0,simd_dot(p.reachTransfer,ray)/max(0.001,length))
      let remaining = max(0,extra-anticipated)
      let shift = p.reachTransfer + ray * (remaining*p.contactWeight/max(0.001,length))
      hip += shift*0.8
      capturedShoulder += shift*1.18
    }
    // On a cut the short rig may still be too far from the planted ankle.
    // Transfer the pelvis toward that support leg instead of hauling its sole
    // off the ground. Each correction preserves the rig's segment lengths.
    // When the hands brace a dive the trailing leg can still be at
    // full reach. Start bending it before the hip crosses that limit.
    let brace: Float = fittedMatch && !usesMeasuredFit ? p.diveWeight*p.floorBrace : 0
    for pass in 0..<2 {
      for i in 0...1 {
        let ankle = i == 1 ? feetTargets.right.ankle : feetTargets.left.ankle
        let socket = hip+hipAxis*((anchor(i == 1 ? .thighR : .thighL).x-hipMid.x)*socketWidth)
        let leg = socket-ankle
        let limit = (legs[i].upper+legs[i].lower)*((tallStance ? 0.997 : 0.993)-0.001*step-0.013*athletic)
        let distance = simd_length(leg)
        if pass == 0 && (strideLoad > 0 || brace > 0) {
          // Start transferring weight just before a long stride runs
          // out of reach. Match the slope on both sides of the limit,
          // leaving the second pass to enforce the exact footprint.
          let stride = min(1,max(0,(hypot(leg.x,leg.z)-0.40)/0.22))
          let range = max(0.05*strideLoad*stride*stride*(3-2*stride),0.008*brace)*(1-p.contactWeight)
          if abs(distance-limit) < range {
            let lead = distance-limit+range
            hip -= leg*(lead*lead/(4*range*distance))
            continue
          }
        }
        if distance > limit { hip -= leg*(1-limit/distance) }
      }
    }
    let standingAtNet: Float = handshake ? p.netStance : 0
    let legLimit: Float = 0.997+0.0024*standingAtNet
    if standingAtNet > 0 {
      // At rest, share weight between the staggered feet. Solve the
      // highest comfortable pelvis for the shorter reach, with both soles
      // fixed. Keep a little flex so neither knee locks or flips backward.
      let left = feetTargets.left.ankle, right = feetTargets.right.ankle
      let leftBase = left-hipAxis*(anchor(.thighL).x-hipMid.x)
      let rightBase = right-hipAxis*(anchor(.thighR).x-hipMid.x)
      let leftSpan = (legs[0].upper+legs[0].lower)*legLimit
      let rightSpan = (legs[1].upper+legs[1].lower)*legLimit
      // Balance differences in leg length and the resting shoe height.
      // A rolling heel must not push the pelvis sideways mid-step.
      let gap = rightBase-leftBase
      let horizontal = SIMD3<Float>(gap.x,0,gap.z)
      let width = max(0.001,simd_length(horizontal))
      let leftRest = anchor(.footL).y-min(anchor(.heelL).y,anchor(.toeL).y)
      let rightRest = anchor(.footR).y-min(anchor(.heelR).y,anchor(.toeR).y)
      let bias = (leftSpan*leftSpan-rightSpan*rightSpan
        + (leftSpan+rightSpan)*(leftRest-rightRest))/(2*width)
      var center = (leftBase+rightBase)*0.5+horizontal*(max(-0.04,min(0.04,bias))/width)
      func hipHeight(_ base: SIMD3<Float>,_ span: Float) -> Float {
        let d = center-base
        return base.y+sqrt(max(0,span*span-d.x*d.x-d.z*d.z))
      }
      center.y = min(hipHeight(leftBase,leftSpan),hipHeight(rightBase,rightSpan))
      let shift = (center-hip)*standingAtNet
      hip += shift
      capturedShoulder += shift
    }
    let handRay = p[p.racketHand]-capturedShoulder-socketOffset
    let handDistance = simd_length(handRay)
    // Ease both ends of the torso lean during takeoff. The contact
    // pose and the fully braced position keep their recorded reach.
    // Release the extra reach allowance as Sara returns to ready. Keep
    // the full extension needed for the toss, hit and two-handed grip.
    let reachDemand: Float = saraCourt ? max(effortRoll,p.supportGrip,min(1,p.airborneReach)) : 1
    var excess = handDistance-radius+0.015*reachDemand
    if fittedMatch && !usesMeasuredFit && p.diveWeight > 0 {
      let width = min(0.045,0.045*p.diveWeight*60)*(1-p.contactWeight)*(1-p.floorBrace)
      if width > 0 {
        let t = max(0,1-abs(excess)/width)
        let v = max(0,1-abs(excess-0.10)/width)
        excess = min(0.10,max(0,excess))+0.25*width*(t*t-v*v)
      }
    }
    let reachLean = handRay/max(handDistance,0.001)*min(0.10,max(0,excess))
    // In a balanced lobby pose, let the arms follow the props
    // while the rib cage stays stacked vertically above the pelvis.
    var torso: SIMD3<Float> = balancedLobby ? [0,1,0] : simd_normalize(capturedShoulder+reachLean-hip)
    if uprightPortrait && plantedPortrait { torso = simd_normalize(capturedShoulder-hip) }
    if fittedMatch && (woman || usesMeasuredFit) && p.serviceArmWeight == 0 && p.diveWeight > 0 {
      torso = LimbGeometry.divePosture(torso,hip:hip,headReach:simd_distance(anchor(.head),hipMid),
                                       grip:p[p.racketHand],weight:p.diveWeight,brace:p.floorBrace)
    }
    let breath = (saraCourt ? 0.006 : 0.017)*p.recoveryBreath*(1-muscleProfile*2)
    let shoulder = hip+torso*(simd_distance(shoulderMid,hipMid)+breath)
    let up = simd_normalize(shoulder-hip)
    let hips = CourtBodyFrame.orientation(across:p[.rightHip]-p[.leftHip],up:up)
    let chest = CourtBodyFrame.orientation(across:p[.rightShoulder]-p[.leftShoulder],up:up)
    // Sara’s fitted skort follows the leg with less free swing.
    let skortMotion: Float = profile.cut == .dress ? 0.65 : 1
    let hemMotion: Float = wearsSkort ? skortMotion : woman ? 0.04 : 0.16
    let fistAccent: Float = woman ? p.reactionFist : 0
    let gaze = p.gaze * (1 - 0.36*fistAccent)
    let headYaw = gaze.x * (woman ? 0.65 : 0.84)
    let headPitch = gaze.y * (woman ? 0.65 : 0.8)
    let head = simd_slerp(handshake ? hips : simd_slerp(facing,hips,p.walkWeight),chest,0.22) * simd_quatf(angle:-headYaw,axis:[0,1,0])
      * simd_quatf(angle:headPitch,axis:[1,0,0])
    set(.pelvis,at:hip+hips.act(anchor(.pelvis)-hipMid),rotation:hips)
    var middle = simd_slerp(hips,chest,0.52)
    if (!woman && fittedMatch) || saraCourt {
      // The jersey is weighted directly to the pelvis, spine and chest.
      // Keep its centre on the spine while the two ends turn independently.
      let spine = middle.act([0,1,0])
      middle = simd_quatf(from:spine,to:up)*middle
    }
    let waistFraction = (anchor(.waist).y-hipMid.y)/(shoulderMid.y-hipMid.y)
    let spineMid = hip+(shoulder-hip)*waistFraction
    let waistRest = hipMid+(shoulderMid-hipMid)*waistFraction
    set(.waist,at:spineMid+middle.act(anchor(.waist)-waistRest),rotation:middle)
    set(.chest,at:shoulder+chest.act(anchor(.chest)-shoulderMid),rotation:chest)
    let neck = shoulder+chest.act(anchor(.neck)-shoulderMid)
    let neckFrame = simd_slerp(chest,head,0.52)
    set(.neck,at:neck,rotation:neckFrame)
    let headCenter = neck+neckFrame.act(anchor(.head)-anchor(.neck))
    set(.head,at:headCenter,rotation:head)
    let ease = (1 - 0.58*p.focus) * (1 - 0.75*p.lipRound)
    let mara = hairStyle == .mara && tourPortrait
    let recoveryBreath: Float = saraCourt || (fittedMan && profile.model.usesTourPolish) ? p.recoveryBreath*(1-p.focus)*(1-effortRoll) : 0
    let restingSmile: Float = (saraCourt || profile.model.usesTourPolish ? 0.075+0.065*recoveryBreath : mara ? 0.08 : 0.14) * ease
    var smile = SIMD2(max(p.smile.x, restingSmile), max(p.smile.y, restingSmile*0.94)) * (1 - 0.62*fistAccent)
    if hairStyle.hasClosedSmile {
      if tourPortrait {
        // Keep the speaking lip free while letting the closed smile reach the eyes.
        let amount: Float = mara ? 0.76 : hairStyle == .nico ? 0.83 : 0.72
        smile = simd_clamp(smile*amount, .zero, SIMD2(0.62,0.59))
      } else {
        smile = simd_clamp(smile*0.58, .zero, SIMD2(0.32,0.30))
      }
    }
    // Open on the effort beat and relax as the fist drops.
    // The tour jaw pivots behind the mouth. It needs less travel than
    // Sara's translating lip or Raúl's independent controls.
    let travel: Float = plantedPortrait && profile.model != .sara ? (mara ? 0.91 : 0.72) : 1
    let jawOpen = max(1.12*fistAccent,p.jawOpen*travel)
    set(.jaw,at:headCenter+head.act(anchor(.jaw)-anchor(.head)),
        rotation:head*simd_quatf(angle:0.048-jawOpen*0.201,axis:[1,0,0]))
    let jawLedPortrait: Bool
    switch hairStyle {
    case .sylvie, .iconPlayer, .etta, .woman, .faye: jawLedPortrait = plantedPortrait
    default: jawLedPortrait = false
    }
    let portraitSpread = jawLedPortrait ? modelScale*(1-p.portraitSpeech) : 0
    var lip = anchor(.upperLip)-anchor(.head)
    if hairStyle.hasClosedSmile {
      // Let the upper margin meet the lower one at rest. The jaw still opens for speech.
      lip += SIMD3<Float>(0,-0.0024 + 0.0014*min(1,jawOpen),-0.0009)*modelScale
      if plantedPortrait { lip.z -= 0.003*p.lipRound*modelScale }
      if mara { lip.y -= 0.00050*max(0,1-4*jawOpen)*modelScale }
    } else if jawLedPortrait {
      // In a silent smile the center lifts and retracts less than the corners.
      // During a line the jaw carries the syllables beneath a settled upper lip.
      let center = portraitSpread*max(0,((smile.x+smile.y)*0.5-0.24)/0.76)
      lip += SIMD3<Float>(0,-0.0013+0.0025*center+0.0015*jawOpen,0.0035*center-0.003*p.lipRound)
    } else {
      lip += SIMD3<Float>(0,-0.0013+jawOpen*0.002,-p.lipRound*0.004)
    }
    set(.upperLip,at:headCenter+head.act(lip),rotation:head)
    if profile.surface == .sara {
      // The seam is centred at 1.6057 m in the bind mesh. Let the lower
      // lip drop and the seam fill the gap, with the corners still anchored.
      let open = min(0.92,jawOpen * 1.14)
      let drop = (plantedPortrait ? 0.010 : 0.006)*open
      let stretch = 1+drop/0.00084
      let lower = anchor(.jaw)-anchor(.head)+SIMD3<Float>(0,-drop,-0.002*p.lipRound)*modelScale
      set(.jaw,at:headCenter+head.act(lower),rotation:head)
      var line = anchor(.upperLip)-anchor(.head)
      line.y += (0.0203*(stretch-1)-drop*0.5)*modelScale
      line.z -= (0.0015*open+0.002*p.lipRound)*modelScale
      set(.upperLip,at:headCenter+head.act(line),rotation:head)
      transforms[index[.upperLip]!].scale.y = stretch
    }
    for (lid,angle) in [(Joint.lidTopL,-0.46),(.lidTopR,-0.46),(.lidBottomL,0.10),(.lidBottomR,0.10)] {
      // The upper lid normally covers the top of the iris. Let the lid
      // follow the eye slightly as the player tracks a dropping ball.
      let upperLid = lid == .lidTopL || lid == .lidTopR
      let eyeSmile = lid == .lidTopL || lid == .lidBottomL ? smile.x : smile.y
      let relaxedLid: Float = upperLid ? (hairStyle.isWoman ? 0.045 : 0.018) : 0
      let smileLid = (upperLid ? 0.055 : 0.22) * eyeSmile
        + (mara ? (upperLid ? 0.018 : 0.12)*eyeSmile : 0)
      let rest = max(0.07,min(0.32,0.155+gaze.y*0.16+0.050*p.focus))+relaxedLid+smileLid
      // The fitted women's inner corners need a little more travel at the
      // end of the blink to bring the upper and lower lash roots together.
      let closed: Float = hairStyle.isWoman ? (upperLid ? 1.17 : 1.12) : 1
      let closure = rest+(1-rest)*blink+(closed-1)*blink*blink
      // The illustrated eye opening is taller. Follow the larger arc,
      // rotating about the globe in both the lobby and on court.
      let travel: Float = illustrated ? 1+0.34*blink : 1
      let rotation = simd_quatf(angle:Float(angle)*closure*travel,axis:[1,0,0])
      var position = anchor(lid)-anchor(.head)
      if (plantedPortrait || illustrated) && profile.surface != .sara && blink > 0 {
        // The imported lid pivot sits above the centre of the globe.
        // Rotate about the eye during contact so the lid stays in front
        // of the iris instead of disappearing inside it.
        let offset = SIMD3<Float>(0,woman ? -0.015 : -0.020,0)*modelScale
        position += (offset-rotation.act(offset))*blink
      }
      set(lid,at:headCenter+head.act(position),rotation:head*rotation)
    }
    for right in [false,true] {
      let sign: Float = right ? 1 : -1
      let brow: Joint = right ? .browR : .browL
      let cheek: Joint = right ? .cheekR : .cheekL
      let gather = SIMD3<Float>(-sign*0.002,-0.003,0)*max(p.focus,0.72*fistAccent)
      let cheekSmile = smile[right ? 1 : 0]
      // The outer lip shares its skin weights with the cheek. Carry both
      // outward as the smile opens, with less lift at the cheek than the lip.
      let spread = portraitSpread*max(0,(cheekSmile-0.24)/0.76)
      var lift = SIMD3<Float>(sign*0.003,0.0072,-0.0022)*max(woman ? 0.46*fistAccent : p.reactionFist,cheekSmile)
        + SIMD3<Float>(sign*0.003,0.001,0)*spread
      var browLift: Float = (right ? 0.0031 : 0.0019) * cheekSmile - 0.0008 * blink
      if profile.surface == .sara {
        // Give the brows a small response to an open vowel. Release it
        // during concentration and let the cheek carry a closed smile.
        let vowel = p.portraitSpeech*jawOpen*(1-p.focus)
        browLift += (right ? 0.0016 : 0.0021)*vowel-0.00045*cheekSmile
        // Cheeks tighten with effort and soften on the recovery breath.
        browLift += 0.0011*recoveryBreath-0.00055*effortRoll
        lift.y += (0.0012*effortRoll+0.00065*blink)*modelScale
      }
      let corner: Joint = right ? .lipCornerR : .lipCornerL
      var mouth = anchor(corner)-anchor(.head)+SIMD3<Float>(sign*0.0026,0.0054,0.0002)*cheekSmile
      mouth += SIMD3<Float>(sign*0.0065,0.0016,0.004)*spread
      if mara {
        // Let the cheeks follow the smile without pulling the mouth
        // sideways during the rounded part of a spoken vowel.
        let response = cheekSmile*(1-p.lipRound)*(1-p.portraitSpeech)
        mouth += SIMD3<Float>(sign*0.0020,-0.0010,0.00035)*response*modelScale
        lift += SIMD3<Float>(sign*0.0005,0.0024,-0.0010)*response*modelScale
      }
      var cornerFrame = head
      if jawLedPortrait {
        mouth += SIMD3<Float>(-sign*0.005*p.lipRound,-0.001*jawOpen,-0.002*p.lipRound)*modelScale
      } else if plantedPortrait && profile.surface != .sara {
        // Pull the corners together for rounded vowels. Once the jaw
        // settles, lift the corners into the cheek instead.
        let lift = max(0,cheekSmile-0.42)*(1-jawOpen)
        mouth += SIMD3<Float>(-sign*0.005*p.lipRound,0.005*lift,-0.002*p.lipRound)*modelScale
        let curl = simd_quatf(angle:sign*0.19*lift,axis:[0,0,1])
        let pivot = SIMD3<Float>(0,-0.022,-0.004)*modelScale
        mouth += pivot-curl.act(pivot)
        cornerFrame = head*curl
      }
      if profile.surface == .sara {
        // The lips are weighted to the corners. Curl the tips around the
        // real seam, rather than pulling the entire lower lip up with them.
        // Relax the corners as the jaw opens. A broad smile spreads
        // laterally before it lifts the cheek.
        mouth += SIMD3<Float>(sign*0.0021,-0.0014-0.0016*jawOpen,0.0006)*cheekSmile*modelScale
        // Lift the joined lip tips with the adjacent cheek at rest.
        // Release the smile as speech rounds the lips or play takes focus.
        let quiet = max(0,1-3*jawOpen-p.lipRound-p.portraitSpeech)*max(0,1-1.4*p.focus)
        let closedSmile = quiet*(1-fistAccent)*(1-0.40*cheekSmile)
        mouth += SIMD3<Float>(sign*0.0014,0.00235,0.00035)*closedSmile*modelScale
        lift += SIMD3<Float>(sign*0.00032,0.00085,-0.00015)*closedSmile*modelScale
        let portrait = plantedPortrait && !handshake && !winnerStep
        if portrait {
          mouth.y = anchor(corner).y-anchor(.head).y
          mouth.y += (SaraFaceFit.portraitCornerLift(smile:cheekSmile,quiet:closedSmile)
                      - 0.0016*jawOpen*cheekSmile)*modelScale
        }
        let curl = simd_quatf(angle:sign*(0.068*cheekSmile+0.056*closedSmile)*(portrait ? 0.30 : 1),axis:[0,0,1])
        let pivot: SIMD3<Float> = [0,-0.019,0.018]
        mouth += (pivot-curl.act(pivot))*modelScale
        mouth += [sign*(0.0009*cheekSmile-0.004*p.lipRound),0.0002*cheekSmile-0.002*jawOpen,-0.001*p.lipRound]
        cornerFrame = head*curl
      } else {
        let quiet = max(0,1-3*jawOpen-p.lipRound-p.portraitSpeech)*max(0,1-1.4*p.focus)
        let rest = quiet*(1-fistAccent)*(1-cheekSmile)
        mouth += SIMD3<Float>(sign*0.0014,0.00235,0.00035)*rest*modelScale
        lift += SIMD3<Float>(sign*0.00032,0.00085,-0.00015)*rest*modelScale
      }
      if tourPortrait {
        // Avoid pulling the entire cheek outward when the corner curls.
        let free = max(0,1-jawOpen-p.lipRound)*(1-p.focus)
        lift.x *= 0.65
        lift.y *= 0.82
        if profile.surface != .sara || !plantedPortrait {
          mouth.y += (profile.surface == .sara ? 0.0016 : 0.0010)*modelScale*free*cheekSmile
        }
      }
      set(corner,at:headCenter+head.act(mouth),rotation:cornerFrame)
      set(brow,at:headCenter+head.act(anchor(brow)-anchor(.head)+gather+[0,browLift,0]),rotation:head)
      set(cheek,at:headCenter+head.act(anchor(cheek)-anchor(.head)+lift),rotation:head)
    }
    let base = headCenter+head.act(anchor(.tailBase)-anchor(.head))
    // Project the court gust onto the moving head. A free lock below its
    // anchor and a crest above it need opposite rotations to travel downwind.
    let localWind = head.inverse.act([p.hairWind.x,0,p.hairWind.y])
    let localSway = SIMD2<Float>(localWind.x,-localWind.z)
    let tipWind = head.inverse.act([p.hairTipWind.x,0,p.hairTipWind.y])
    let tipSway = SIMD2<Float>(tipWind.x,-tipWind.z)
    let hair = profile.hair
    let (crown,tied,tipBend) = (hair.crown,hair.tie,hair.tip)
    func bendHair(_ angles: SIMD2<Float>) -> simd_quatf {
      simd_quatf(angle:angles.x,axis:[0,0,1])*simd_quatf(angle:angles.y,axis:[1,0,0])
    }
    let ruffle = head*bendHair(-(localSway+p.hairSway*0.55)*crown*(woman ? 0.56 : 1))
    set(.crown,at:headCenter+head.act(anchor(.crown)-anchor(.head)),rotation:ruffle)
    func limited(_ motion: SIMD2<Float>, to radians: Float) -> SIMD2<Float> {
      motion*min(1,radians/max(0.0001,simd_length(motion)))
    }
    let tail = limited((p.hairSway*1.12+localSway)*tied,to:0.43)
    // Gravity keeps a long pony hanging when the head bows over a pickup.
    // The tie still turns with the head, and the free length can swing out.
    let down = SIMD3<Float>(0,-1,0)
    let gravity = simd_quatf(from:head.act(down),to:down)
    // Sara wears a high knot. Keep the tie anchored during a deep bow.
    let fall = hair.gravity
    let hang = hairStyle.isWoman ? simd_slerp(simd_quatf(real:1,imag:.zero),gravity,fall)*head : head
    let sway = hang*bendHair(tail)
    set(.tailBase,at:base,rotation:sway)
    let tip = base+sway.act(anchor(.tailTip)-anchor(.tailBase))
    let ripple = profile.model.usesFittedStance ? p.hairTipLag : SIMD2<Float>(p.hemRipple.x,-p.hemRipple.y)*1.7
    // The input lag is derived from recorded hair velocity. Use it
    // directly so a replay seek never depends on the preceding frame.
    let curledTail = tourPortrait && hairStyle == .mara
    let endLag = curledTail ? ripple*1.65 : ripple
    let tipAngle = limited((p.hairSway+tipSway+endLag)*(curledTail ? 0.42 : tipBend),to:0.31)
    set(.tailTip,at:tip,rotation:sway*bendHair(tipAngle))
    for (i,lock) in bobLocks.enumerated() {
      let sign: Float = i == 0 ? -1 : 1
      // The windward lock rests against the cheek; the other lifts free.
      let pressure: Float = i == 2 ? 1 : max(0.19,min(1,0.62+0.55*sign*localWind.x))
      let motion = (tipSway+p.hairSway*0.82)*(i == 2 ? 0.38 : 0.32)
      transforms[lock].rotation = bendHair([motion.x*pressure,motion.y*(i == 2 ? 1 : 0.74)])
    }
    let seconds = Float(p.sampleTime ?? 0)
    let breezeStrength = min(1, simd_length(localSway))
    for (section, index) in groomGuides.enumerated() {
      guard let index else { continue }
      // Different guide locks lag the gust by different amounts. Skin
      // weights leave the roots fixed, even while the loose ends separate.
      let sign: Float = section.isMultiple(of: 2) ? -1 : 1
      let phase = seconds * (5.0 + 0.43 * Float(section)) + 1.42 * Float(section)
      let flutter = SIMD2<Float>(sin(phase), sin(phase * 0.77 + 0.93)) * (0.046 * breezeStrength)
      let crownSection = section < 2
      let lee = max(0.32, min(1, 0.72 + sign * 0.45 * localWind.x))
      let drag = localSway * (crownSection ? 0.65 : 0.32) + tipSway * (crownSection ? 0.35 : 0.68)
      var drift = drag + p.hairSway * (crownSection ? 0.58 : 1.02)
      drift *= crownSection ? -crown * 0.92 : (0.18 + 0.61 * tied) * lee
      let limit: Float = woman ? (crownSection ? 0.115 : 0.19) : (crownSection ? 0.21 : 0.32)
      if tourPortrait && (hairStyle == .nico || hairStyle == .mara) {
        let response: Float = hairStyle == .nico ? 0.84 : 0.42
        let drag = p.hairTipLag*(response*(1+0.21*sign))
        drift += crownSection ? -drag : drag*0.52
      }
      let bend = limited(drift + flutter, to:limit)
      transforms[index].rotation = bendHair(bend) * bindRotation[index]
    }
    if !curlJoints.isEmpty {
      let layout = CurlDynamics.Layout(hairStyle)
      // Match play carries simulated positions in the recording. The
      // locker and lobby use their own clock and never alter match state.
      let offsets = p.curlOffsets.isEmpty
        ? previewCurls.sample(model:hairStyle,pose:p,reduced:p.sampleTime == nil)
        : p.curlOffsets
      for (i,joint) in curlJoints.enumerated() {
        let crownLock = i < layout.crown
        let source = index[crownLock ? .head : .tailTip]!
        var transform = transforms[source]
        let offset = offsets.indices.contains(i) ? offsets[i] : .zero
        transform.translation += (crownLock ? head : sway).act(offset)
        transforms[joint] = transform
      }
    }
    // Eyes can acquire the ball while the heavier head is still turning.
    // Bound rotation within the fitted lids, including abrupt replay cuts.
    let target = p.eyeTarget ?? gaze
    let eyeYaw = max(-0.42,min(0.42,target.x-headYaw))
    let eyePitch = max(-0.27,min(0.27,target.y-headPitch))
    let eyes = head * simd_quatf(angle:-eyeYaw,axis:[0,1,0]) * simd_quatf(angle:eyePitch,axis:[1,0,0])
    for eye in [Joint.eyeL,.eyeR] {
      if profile.surface == .sara {
        // Sara has curved eye patches, not spherical eyeballs. Close the
        // white, lash line and iris together about the same horizontal axis.
        let lid: Joint = eye == .eyeL ? .lidTopL : .lidTopR
        let warmth = eye == .eyeL ? smile.x : smile.y
        // The fitted opening already exposes the iris at rest. Focus and
        // smiling bring the upper lid down from that neutral position.
        let aperture = SaraFaceFit.aperture(blink:blink,focus:p.focus,smile:warmth,pitch:eyePitch)
        let lash: Joint = eye == .eyeL ? .lidBottomL : .lidBottomR
        // Ease the arch into a shallow line through the last part of
        // closure. Only the upper lash strip keeps this residual height.
        let contact = max(0,1-aperture/0.56)
        let lashScale = aperture + 0.28*contact*contact
        var margin = anchor(lash)-anchor(.head)
        // Let the lower rim follow the smiling cheek without separating
        // the eye layers as they close.
        let rise = 0.0008*warmth*(1-blink)*modelScale
        margin.y += (anchor(eye).y-anchor(lash).y)*(1-lashScale) + rise
        // Scale about the fitted lower lid, 20 mm below the eye joint.
        let pivotDepth: Float = 0.020
        margin.y += (pivotDepth*(lashScale-1)-0.0035*blink)*modelScale
        margin.z -= 0.0023*blink*modelScale
        set(lash,at:headCenter+head.act(margin),rotation:head)
        transforms[index[lash]!].scale.y = lashScale
        var local = anchor(lid) - anchor(.head)
        local.y += (anchor(eye).y - anchor(lid).y) * (1 - aperture)
        local.y += rise + (aperture-1)*pivotDepth*modelScale
        local.z += pow(blink,4)*0.003*modelScale
        set(lid,at:headCenter + head.act(local),rotation:head)
        transforms[index[lid]!].scale.y = aperture
      } else {
        set(eye,at:headCenter+head.act(anchor(eye)-anchor(.head)),rotation:eyes)
      }
    }
    // The shaft passes through the baked palm landmark, between thumb and
    // curled fingers. The elbow fixes the roll around that shaft.
    func handBasis(_ axis: SIMD3<Float>, towardWrist: SIMD3<Float>) -> simd_quatf {
      let y = simd_normalize(axis)
      var x = towardWrist-y*simd_dot(towardWrist,y)
      if simd_length_squared(x)<0.000001 { x = simd_cross(y,abs(y.x)<0.8 ? [1,0,0] : [0,0,1]) }
      x = simd_normalize(x)
      return simd_quatf(simd_float3x3(columns:(x,y,simd_cross(x,y))))
    }
    let lateral = chest.act([1,0,0]), anterior = chest.act([0,0,-1])
    func torsoRadii(at depth: Float) -> SIMD2<Float> {
      let t = max(0,min(1,depth))
      let waist = sin(.pi*t)
      // Clearance includes the hand outside the fitted waist.
      let inset: SIMD2<Float> = hairStyle.isWoman ? [0.032,0.024] : [0.045,0.049]
      return SIMD2(0.203+0.014*t,0.182+0.015*t)-inset*(waist*waist)
    }
    func outsideTorso(_ target: SIMD3<Float>, right: Bool, racket: Bool = false) -> SIMD3<Float> {
      let spineHeight = max(0.24,simd_dot(shoulder-hip,up))
      let level = simd_dot(shoulder-target,up)/spineHeight
      let fade = min(1,max(0,(level+0.12)*9))*min(1,max(0,(1.48-level)*6))
      let guideGrip = fittedMatch && racket && p.serviceArmWeight < 0.65
        && p.diveWeight < 0.35 && p.floorBrace < 0.35
      guard fade > 0 || guideGrip else { return target }
      let center = shoulder+(hip-shoulder)*level
      let relative = target-center
      let x = simd_dot(relative,lateral), z = simd_dot(relative,anterior)
      // Leave room for the palm and wristband outside the fitted shirt.
      // Near the waist, a hand crossing the midline travels in front of the pelvis.
      let radii = torsoRadii(at:level)
      let width = radii.x, thickness = radii.y
      let side: Float = right ? 1 : -1
      if fittedMatch {
        var guided = target
        var guideWeight: Float = 0
        if guideGrip {
          // A cross-body recovery can pass through the centre of the
          // ellipse. Its radial direction is undefined there. Guide the
          // handle around the front instead, releasing it past the seam.
          let u = abs(x)/width
          let shoulder = min(1,max(0,(1.69-u)/1.04))
          let front = thickness*shoulder*shoulder*(3-2*shoulder)
          let side = min(1,max(0,(1.85-u)/0.88))
          let depth = min(1,max(0,(z+0.34)/0.16))
          let overlap = front-z
          let d = max(0,1-abs(overlap)/0.055)
          let push = max(0,overlap)+0.01375*d*d
          let h = min(1,max(0,(level+0.26)/0.40))*min(1,max(0,(1.52-level)/0.35))
          let correction = push*h*h*(3-2*h)*side*side*(3-2*side)*depth*depth*(3-2*depth)
          guided += anterior*correction
          let transition = max(p.serviceArmWeight/0.65,max(p.diveWeight,p.floorBrace)/0.35)
          guideWeight = 1-transition*transition*(3-2*transition)
          if guideWeight == 1 { return guided }
        }
        // When the racket comes down beside the waist, switching from a
        // forward correction to a sideways one teleports the wrist. Follow
        // the same elliptical shirt boundary through the entire transition.
        let u = x/width, v = z/thickness
        let radius = hypot(u,v)
        // Allow a gradual approach to the shirt during a serve
        // recovery. The hand remains outside the padded boundary.
        let margin: Float = woman ? 0.16*min(1,p.serviceArmWeight*12) : 0
        guard radius < 1+margin else { return target+(guided-target)*guideWeight }
        // The deeper the intrusion, the more the hand favours the
        // front of the body. The bias vanishes smoothly at the surface.
        let bias = max(0,1-radius)*max(0,1-radius)
        let edge = SIMD2(u+side*bias*0.26,v+bias*0.72)
        let point = simd_length_squared(edge) > 0.000001 ? simd_normalize(edge) : SIMD2<Float>(0,1)
        var reach = point
        if margin > 0 {
          let blend = max(0,1-abs(radius-1)/margin)
          reach *= max(1,radius)+0.25*margin*blend*blend
        }
        let radial = target+(lateral*(reach.x*width-x)+anterior*(reach.y*thickness-z))*fade
        return radial+(guided-radial)*guideWeight
      }
      if side*x < 0.56*width, abs(x) < width, z > -0.065 {
        let front = thickness*sqrt(max(0,1-x*x/(width*width)))
        return target+anterior*(max(0,front-z)*fade)
      }
      let radius = hypot(x/width,z/thickness)
      guard radius < 1 else { return target }
      let lane = width*sqrt(max(0,1-z*z/(thickness*thickness)))
      return target+lateral*(side*max(0,lane-side*x)*fade)
    }
    // The elbow can sit outside the shirt while the upper arm still cuts
    // across the chest. Test the links as well as the hinge, then rotate the
    // bent elbow about the shoulder–wrist line. Both bone lengths stay fixed.
    func clearElbow(_ elbow: SIMD3<Float>, socket: SIMD3<Float>, wrist: SIMD3<Float>, right: Bool, fittedFreeArm: Bool) -> SIMD3<Float> {
      let sign: Float = right ? 1 : -1
      if min(simd_dot(elbow-shoulder,lateral)*sign,simd_dot(wrist-shoulder,lateral)*sign) > 0.20 { return elbow }
      func clearance(_ point: SIMD3<Float>) -> Float {
        let depth = simd_dot(shoulder-point,up)/max(0.20,simd_dot(shoulder-hip,up))
        guard depth > -0.26 && depth < 1.35 else { return 2 }
        let relative = point-(shoulder+(hip-shoulder)*depth)
        // The upper chest continues above the glenohumeral joint. A flat
        // cutoff at the socket allowed a cross-body arm to pass through the
        // collar and emerge through the opposite shoulder on shorter rigs.
        let cap = 1-min(0.60,max(0,-depth)*2.5)
        let radius = torsoRadii(at:depth)*cap
        let x = simd_dot(relative,lateral)/radius.x
        let z = simd_dot(relative,anterior)
        let front = z/(radius.y*(z >= 0 ? 1.02 : 0.9))
        return x*x+front*front
      }
      func pathMargin(_ e: SIMD3<Float>) -> Float {
        // The fitted socket can be inside the padded shirt boundary.
        // Test the distal arm without forcing the fixed socket outside.
        if fittedFreeArm { return min(clearance(e),clearance((e+wrist)*0.5)) }
        return min(clearance(socket+(e-socket)*0.37),clearance(socket+(e-socket)*0.72),
            clearance(e),clearance((e+wrist)*0.5))
      }
      let initial = pathMargin(elbow)
      guard initial < 1 else { return elbow }
      let axis = simd_normalize(wrist-socket)
      let center = socket+axis*simd_dot(elbow-socket,axis)
      let radial = elbow-center, radius = simd_length(radial)
      guard radius > 0.001 else { return elbow }
      let away = anterior*0.92+lateral*(0.64*sign)-up*0.14
      let preferred = away-axis*simd_dot(away,axis)
      guard simd_length_squared(preferred) > 0.0001 else { return elbow }
      let destination = simd_normalize(preferred)
      let turn = atan2(simd_dot(axis,simd_cross(radial,destination)),simd_dot(radial,destination))
      // Clearance along the arc is nonlinear. Measure the links at each
      // candidate and refine the first clear pose instead of blending margins.
      var best = elbow, bestMargin = initial
      for direction: Float in [turn, turn > 0 ? turn - 2 * .pi : turn + 2 * .pi] {
        var lower: Float = 0
        for step in 1...12 {
          let angle = direction * Float(step) / 12
          let candidate = center+simd_quatf(angle:angle,axis:axis).act(radial)
          let margin = pathMargin(candidate)
          if margin > bestMargin {
            best = candidate
            bestMargin = margin
          }
          if margin >= 1 {
            var upper = angle
            for _ in 0..<6 {
              let middle = (lower+upper)*0.5
              let probe = center+simd_quatf(angle:middle,axis:axis).act(radial)
              if pathMargin(probe) >= 1 { upper = middle } else { lower = middle }
            }
            return center+simd_quatf(angle:upper,axis:axis).act(radial)
          }
          lower = angle
        }
      }
      return best
    }
    var gripCorrection = SIMD3<Float>.zero
    var shirtTension = SIMD2<Float>.zero
    // Measure cross-body motion from the racket side, including left-handers.
    let racketSide = p.leftHanded ? -lateral : lateral
    for right in [!p.leftHanded,p.leftHanded] {
      let hitting = right != p.leftHanded
      let upper: Joint = right ? .upperArmR : .upperArmL, fore: Joint = right ? .forearmR : .forearmL
      let hand: Joint = right ? .handR : .handL
      let thigh: Joint = right ? .thighR : .thighL, shin: Joint = right ? .shinR : .shinL
      let foot: Joint = right ? .footR : .footL
      let palmJoint: Joint = right ? .palmR : .palmL
      let across: Joint = right ? .gripAxisR : .gripAxisL
      let index = right ? 1 : 0
      let capturedElbow = p[right ? .rightElbow : .leftElbow]
      let tap = plantedPortrait && hitting ? p.lobbyTap : nil
      let gesture = uprightPortrait && plantedPortrait ? lobbyAction?.arm(right:right,rest:p.lobbyTap?.rest ?? 0) : nil
      var elbowGuide = outsideTorso(capturedElbow,right:right)
      let clav: Joint = right ? .clavR : .clavL
      let pivot = shoulder+chest.act(anchor(clav)-shoulderMid)
      let socket = shoulder+chest.act(anchor(upper)-shoulderMid)
      if let gesture {
        elbowGuide = socket+chest.act(gesture.upper)*arms[index].upper
      } else if let tap {
        elbowGuide = tap.joints(from:socket,arm:arms[index],right:right).elbow
      }
      let arm = simd_normalize(elbowGuide-socket)
      // The shoulder blade rises with an overhead arm and glides forward on
      // a two-handed drive. The shirt collar follows the collarbone weights.
      let elevation = max(0,simd_dot(arm,up)+0.12)
      shirtTension[index] = woman || hasSleeves ? min(1,elevation*1.35+0.3*p.serviceArmWeight) : 0
      let ahead = chest.act([0,0,-1])
      let targetHand = p[right ? .grip : .leftHand]
      let acrossBody = min(1,max(0,-simd_dot(targetHand-shoulder,lateral)*(right ? 1 : -1)/0.32))
      var glide = up*(elevation*(0.055+0.070*p.serviceArmWeight))+ahead*(max(0,simd_dot(arm,ahead))*0.024+0.082*acrossBody)
      if saraLobby {
        // A bent elbow can lift the hand while the upper arm points down.
        // Carry that effort through the collarbone before solving the wrist.
        let reach = min(1,max(0,simd_dot(targetHand-socket,ahead)/0.38))
        let load = reach*reach*(3-2*reach)
        glide += (ahead*0.011+up*0.008)*load
      }
      let clavRotation = simd_quatf(from:simd_normalize(socket-pivot),
                                    to:simd_normalize(socket+glide-pivot))*chest
      set(clav,at:pivot,rotation:clavRotation)
      var s = pivot+clavRotation.act(anchor(upper)-anchor(clav))
      // Follow the handle throughout a two-handed stroke. Waiting for
      // impact would retract the support shoulder during the follow-through.
      let twoHandedStroke = !hitting && (p.saraGroundstroke || p.saraTouch || (!woman && fittedMatch))
      let supportLoad = twoHandedStroke ? 0.75 : p.contactWeight
      let shoulderLoad = hitting ? p.contactWeight : supportLoad*p.supportGrip
      if fittedMatch && shoulderLoad > 0 && p.serviceArmWeight == 0
          && p.diveWeight == 0 && p.floorBrace == 0 {
        // Allow the shoulder blade to glide over the ribs for the last
        // few centimetres of a stretched return. Keep the feet fixed,
        // and let the supporting shoulder follow only a held grip.
        let reach = targetHand-s
        let span = simd_length(reach)
        let reachLimit = standardMen
          ? arms[index].upper+arms[index].lower+simd_distance(anchor(hand),anchor(palmJoint))
          : 0.598
        let load = min(1,max(0,(span-reachLimit+0.056)/0.056))
        s += reach*(0.024*load*load*(3-2*load)*shoulderLoad/max(0.001,span))
      }
      if fittedMatch && !usesMeasuredFit && p.approachCarry > 0 {
        // The fitted shoulder can sit below the motion marker. Transport
        // the elbow in shoulder space as she runs, or the supporting arm
        // can turn up over her shoulder when it crosses to the throat.
        let side: Float = right ? 1 : -1
        let pole = simd_normalize(lateral*(side*0.44)-up*0.92-ahead*0.10)
        let below = s+pole*arms[index].upper
        elbowGuide += (below-elbowGuide)*p.approachCarry
      }
      var targetPalm = p[right ? .grip : .leftHand] + (hitting ? .zero : gripCorrection*p.supportGrip)
      let relaxedArm = hitting ? p.relaxedRacketArm : p.relaxedFreeArm
      let directionWeight = max(p.walkWeight*(right && handshake ? 1-p.greetingReach : 1), relaxedArm)
      if directionWeight > 0 {
        // Retarget the directions of a relaxed arm to this player's lengths.
        // A short marker chain forces a longer fitted arm to fold at the elbow.
        let capturedSocket = p[right ? .rightShoulder : .leftShoulder]
        let upperDirection = simd_normalize(capturedElbow-capturedSocket)
        let lowerDirection = simd_normalize(targetPalm-capturedElbow)
        let walkElbow = s+upperDirection*arms[index].upper
        let walkPalm = walkElbow+lowerDirection*(arms[index].lower+simd_distance(anchor(hand),anchor(palmJoint)))
        elbowGuide += (walkElbow-elbowGuide)*directionWeight
        targetPalm += (walkPalm-targetPalm)*directionWeight
      }
      if !hitting && fistAccent > 0 {
        // Draw the free fist toward the collarbone as the elbow settles
        // alongside the ribs, preserving the fitted arm lengths.
        let inward = lateral * (right ? -1 : 1)
        targetPalm += (0.095*inward - 0.13*up + 0.045*ahead)*fistAccent
        elbowGuide += (0.080*inward - 0.10*up)*fistAccent
      }
      // Ease out the recovery guide while reaching for the court.
      // Switching bend planes on the first nonzero dive sample pops the elbow.
      let divePhase = min(1,p.diveWeight/0.30)
      let upright = 1-divePhase*divePhase*(3-2*divePhase)
      let fittedFreeArm = fittedMatch && !hitting
        && p.serviceArmWeight < 1 && upright > 0 && (p.floorBrace == 0 || p.diveWeight > 0)
        && relaxedArm == 0 && fistAccent == 0
      if fittedFreeArm {
        // Returning from a wide volley, the straight path to the throat
        // can pass through the fitted shoulder. Round that corner in chest
        // space before solving either joint. Leave task contacts anchored.
        // Start rounding the free hand's path sooner on a long arm.
        // A short turn close to the shoulder whips the elbow around the ribs.
        let arc: Float = fittedMan ? 0.84*(arms[index].upper+arms[index].lower) : 0.43
        let fold = min(1,max(0,(arc-simd_distance(s,targetPalm))/0.35))
        // The ordinary arm solve runs during the serve blend too. Bring
        // its recovery guide in before the last service sample so the
        // elbow never changes bend planes at zero service weight.
        let recovery = 1-p.serviceArmWeight
        let readiness = recovery*recovery*(3-2*recovery)*upright
        let free = (1-max(p.supportGrip,p.contactWeight))*readiness
        let pocket = s+ahead*0.215-up*0.085+lateral*(right ? 0.075 : -0.075)
        targetPalm += (pocket-targetPalm)*(fold*fold*(3-2*fold)*free)
        // The captured elbow belongs to a higher shoulder. Use a downward,
        // outward bend plane through the fold, including during a regrip.
        // Bring the elbow around the front of the ribs as the hand
        // crosses the body. An inward bend here would cut the shirt.
        let inward = simd_dot(targetPalm-s,lateral)*(right ? -1 : 1)
        let across = min(1,max(0,(inward-0.025)/0.39))
        let wrap = across*across*(3-2*across)
        // Keep the bend behind the hand while it is out to the side.
        // Otherwise both routes around the ribs can be equally short.
        let open = min(1,max(0,(-inward-0.04)/0.20))
        let depth = 1.75*wrap-0.30-0.69*open*open*(3-2*open)
        let pole = lateral*(right ? 0.82 : -0.82)-up*0.95+ahead*depth
        let t = min(1,max(0,(0.66-simd_distance(s,targetPalm))/0.18))
        let weight = max(wrap,t*t*(3-2*t))*readiness
        elbowGuide += (s+pole*arms[index].upper-elbowGuide)*weight
      }
      // Fade the racket-arm guide on the same clock as the free arm.
      let fittedRacketArm = fittedMatch && hitting && upright > 0
        && relaxedArm == 0
      if fittedRacketArm {
        // Give the elbow a consistent path in chest space when a
        // backhand travels from one side of the body to the other.
        let inward = simd_dot(s-targetPalm,racketSide)
        let across = min(1,max(0,(inward-0.035)/0.26))
        let wrap = across*across*(3-2*across)
        let open = min(1,max(0,(-inward-0.05)/0.21))
        let high = min(1,max(0,simd_dot(targetPalm-s,up)/0.32))
        let depth = (0.48+0.86*high*high*(3-2*high))*wrap-0.46-0.54*open*open*(3-2*open)
        let bend = racketSide*1.22-up*0.96+ahead*depth
        let tucked = min(1,max(0,(0.68-simd_distance(targetPalm,s))/0.22))
        let amount = max(wrap,(0.72+0.28*open)*tucked*tucked*(3-2*tucked))*(1-p.serviceArmWeight)
        // A high cross-body volley can pass almost straight through the shoulder
        // line. Retain the captured bend plane as the arm extends so
        // the chest guide cannot spin the elbow around the racket arm.
        let height = min(1,max(0,(targetPalm.y-1.10)/0.30))
        let crossBody = min(1,max(0,inward/0.16))
        let carry = height*height*(3-2*height)*crossBody*crossBody*(3-2*crossBody)
        let follow = p.volleyGuide*carry*(0.45+0.55*min(1,p.contactWeight/0.8))
        elbowGuide += (s+bend*arms[index].upper-elbowGuide)*(amount*(1-follow)*upright)
      }
      if fittedFreeArm && p.supportGrip > 0 {
        let low = min(1,max(0,simd_dot(s-targetPalm,up)/0.20))*min(1,max(0,(0.27-simd_dot(targetPalm-s,racketSide))/0.22))
        let guide = s-racketSide*0.32-up*0.10-ahead*0.02
        // Let the elbow open as the support hand returns close to the shoulder.
        let depth = min(1,max(0,(0.41-simd_distance(targetPalm,s))/0.18))
        let gripGuide: Float = p.saraLob ? 1-0.60*depth*depth*(3-2*depth) : 1
        elbowGuide += (guide-elbowGuide)*(low*low*(3-2*low)*p.supportGrip*gripGuide)
      }
      if fittedRacketArm && p.saraLob {
        // Keep a folded lob on the same side of the torso as the wrist comes back.
        let hand = targetPalm-s
        let fold = min(1,max(0,(0.45-simd_length(hand))/0.22))
        let back = min(1,max(0,(0.32-simd_dot(hand,ahead))/0.22))
        let bias = fold*fold*(3-2*fold)*back*back*(3-2*back)
        elbowGuide -= ahead*(0.25*bias)
      }
      var clearPalm = outsideTorso(targetPalm,right:right,racket:hitting)
      if fittedFreeArm && p.forehandPreparation > 0 {
        // Protect the inside of the elbow as the free palm crosses the
        // shoulder. A hand supporting the handle retains its grip.
        let gap = 0.26-simd_dot(clearPalm-s,ahead)
        clearPalm += ahead*(max(0,gap)*p.forehandPreparation*(1-p.supportGrip))
      }
      if fittedRacketArm && p.supportGrip > 0 {
        // Move both hands around the shirt together. The supporting
        // wrist needs clearance before the handle crosses the torso.
        let support = p[p.leftHanded ? .grip : .leftHand]
        let arm = support-shoulder
        let x = abs(simd_dot(arm,lateral))
        let y = simd_dot(arm,up)
        let z = simd_dot(arm,ahead)
        let overlap = min(1,max(0,(0.48-x)/0.31))*min(1,max(0,(0.64+y)/0.21))
          * min(1,max(0,(0.16-y)/0.18))*min(1,max(0,(z+0.33)/0.25))
        // Ease both wrists into the clearance arc before the handle
        // reaches the shirt. Contact still overrides the displacement.
        let gap = 0.255-z-simd_dot(clearPalm-targetPalm,ahead)
        let approach = max(0,1-abs(gap)/0.060)
        let need = max(0,gap)+0.015*approach*approach
        clearPalm += ahead*(need*overlap*overlap*(3-2*overlap)*p.supportGrip)
      }
      let fixedContact = handshake && right ? p.greetingReach : (hitting ? max(p.airborneReach,p.contactWeight) : p.supportGrip)
      var palm = clearPalm+(targetPalm-clearPalm)*fixedContact
      if fittedRacketArm && hairStyle.needsDriveClearance && !usesMeasuredFit && p.diveWeight == 0 {
        // Correct before wrist IK. The support hand inherits the same
        // translation through gripCorrection on a two-handed finish.
        palm += p.driveClearance(head:headCenter,palm:palm)
      }
      if fittedRacketArm && usesMeasuredFit {
        palm.y += p.overheadLift(head:headCenter,palm:palm)
      }
      let offset = anchor(hand)-anchor(palmJoint)
      // The fitted grip landmarks describe the actual palm, including
      // the thumb side. The proxy mesh has a different wrist orientation.
      let fittedPad = gesture != nil && !hitting
        ? simd_normalize(simd_cross(-offset,anchor(across)-anchor(palmJoint))) : leftPalmNormal
      // The free hand follows a high lob past the fitted arm’s reach.
      // Ease toward full extension so the elbow can open and fold back
      // without a hard stop. Leave the swing and all held grips alone.
      if fittedFreeArm, p.saraSmash, p.supportGrip == 0, p.floorBrace == 0, p.diveWeight == 0 {
        let ray = palm-s
        let span = simd_length(ray)
        let limit = (arms[index].upper+arms[index].lower+simd_length(offset))*0.997
        let width: Float = 0.045
        if abs(span-limit) < width {
          let u = 1-abs(span-limit)/width
          palm = s+ray*((min(span,limit)-0.25*width*u*u)/span)
        }
      }
      // Align the knuckles with the forearm when the hand is free. Using the
      // bind-pose forearm alone leaves the wrist cocked as the running arm swings.
      let bend = chest.act([right ? 0.6 : -0.6,-0.6,0.5])
      func strokeArm() -> (upper:simd_quatf,forearm:simd_quatf,hand:simd_quatf) {
        let palmDirection = simd_normalize(palm-elbowGuide)
        let restHand = simd_normalize(anchor(palmJoint)-anchor(hand))
        let natural = simd_quatf(from:chest.act(restHand),to:palmDirection)*chest
        let attachment: Float = handshake ? (right ? 0 : 1) : hitting ? 1-relaxedArm : p.supportGrip
        func orientHand(elbow: SIMD3<Float>) -> simd_quatf {
          let alongArm = simd_normalize(palm-elbow)
          let open = simd_quatf(from:natural.act(restHand),to:alongArm)*natural
          if handshake && right && p.greetingReach > 0 {
            // Rotate the index side up before contact. Keep the thumb
            // above the partner's palm and the racket in the other hand.
            let line = anchor(across)-anchor(palmJoint)
            let upright = handBasis(alongArm,towardWrist:[0,1,0])*handBasis(restHand,towardWrist:line).inverse
            let turn = Float(StrokeAnimation.ease(Double(p.greetingReach)/0.85))
            return simd_slerp(open,upright,turn)
          }
          if !hitting, p.floorBrace > 0 {
            // Spread the supporting hand on the court. Knuckle order reverses
            // between the two hands, so both palm pads face the turf.
            let acrossPalm = anchor(across)-anchor(palmJoint)
            let pad = simd_normalize(simd_cross(acrossPalm,restHand)) * Float(right ? 1 : -1)
            let forward = open.act(restHand)
            let flat = SIMD3<Float>(forward.x,0,forward.z)
            if simd_length_squared(flat) > 0.0001 {
              let planted = handBasis(simd_normalize(flat),towardWrist:[0,-1,0])
                * handBasis(restHand,towardWrist:pad).inverse
              return simd_slerp(open,planted,p.floorBrace)
            }
          }
          if !hitting && fistAccent > 0 {
            let roll = simd_quatf(angle:(right ? -0.82 : 0.82)*fistAccent,axis:alongArm)
            return roll*open
          }
          guard attachment > 0 else { return open }
          let handle = handshake ? p.handshakeRacketAxis : simd_normalize(p[.strings]-p[p.racketHand])
          let knuckles = simd_normalize(anchor(across)-anchor(palmJoint))
          // A tennis handle crosses the palm diagonally. Let that diagonal
          // vary between the knuckle line and the heel of the hand as the
          // racket lays back, without moving the grip off the handle.
          let microphone = interviewTime != nil && profile.model.usesFittedStance && hitting
          let diagonal = microphone ? 0 : max(-0.44,min(0.44,simd_dot(handle,alongArm)-simd_dot(knuckles,restHand)))
          let gripAxis = simd_normalize(knuckles+restHand*diagonal)
          let bind = handBasis(gripAxis,towardWrist:offset)
          let aligned = simd_quatf(from:open.act(gripAxis),to:handle)*open
          let wrist = elbow-palm
          let projected = wrist-handle*simd_dot(wrist,handle)
          let confidence = min(1,simd_length(projected)/0.14)
          let facing = simd_slerp(aligned,handBasis(handle,towardWrist:projected)*bind.inverse,
                                   confidence*confidence*(3-2*confidence))
          var held = simd_slerp(open,facing,attachment*attachment*(3-2*attachment))
          // Near parallel, the handle no longer determines a unique
          // wrist roll. Ease toward the forearm before the axis flips.
          // During the slide the wrist briefly lines up with the handle.
          // Keep the forearm guide active until the free hand takes over.
          if fittedFreeArm || fittedRacketArm || (hitting && diveLanding) {
            let straight = simd_length(simd_cross(alongArm,handle))
            let t = min(1,max(0,(straight-0.24)/0.54))
            held = simd_slerp(open,held,t*t*(3-2*t))
          }
          // At the deepest racket drop and a low volley, let the handle sit
          // farther across the fingers before forcing a retroflexed wrist.
          // The wrist is behind the palm by |offset|. The sine rule converts
          // the wrist limit to an angle measured from the elbow to the palm.
          let limit: Float = 1.13
          let lever = max(0.001,simd_distance(palm,elbow))
          let allowed = max(0,limit-asin(min(1,simd_length(offset)*sin(limit)/lever)))
          let palmAxis = held.act(restHand)
          let turn = simd_quatf(from:palmAxis,to:alongArm)
          guard turn.angle > allowed, turn.angle > 0.001 else { return held }
          return simd_slerp(simd_quatf(real:1,imag:.zero),turn,1-allowed/turn.angle)*held
        }
        if let gesture {
          // Work in the shoulder frame, with a rigid joint-to-joint span.
          // No collision branch or near-straight IK pole can change sides.
          let e = s+chest.act(gesture.upper)*arms[index].upper
          let direction = chest.act(gesture.lower)
          let wrist = e+direction*arms[index].lower
          let upperFrame = align(upper,end:fore,from:s,to:e,base:chest)
          let lowerFrame = align(fore,end:hand,from:e,to:wrist,base:upperFrame)
          var hand = simd_quatf(from:chest.act(restHand),to:direction)*chest
          if gesture.supination > 0 {
            // Turn the finger pads up around the forearm as the ball
            // arrives. Keep a stable horizontal bearing near the hip.
            let bearing = simd_normalize(gesture.lower+SIMD3<Float>(0.16,0,-0.15))
            let shelf = handBasis(chest.act([bearing.x,0,bearing.z]),towardWrist:up)
              * handBasis(restHand,towardWrist:fittedPad).inverse
            hand = simd_slerp(hand,shelf,gesture.supination)
          }
          return (upperFrame,lowerFrame,hand)
        }
        if let tap {
          // Drive the wrist from the fitted elbow. A fixed low palm target
          // otherwise forces the elbow up and out as the racket descends.
          let (e,wrist) = tap.joints(from:s,arm:arms[index],right:right)
          let upperRotation = align(upper,end:fore,from:s,to:e,base:chest,
                                    pole:(anchor(hand)-anchor(fore),wrist-e))
          let proximal = align(fore,end:hand,from:e,to:wrist,base:upperRotation)
          // The fingers were fitted around the mesh's grip axis. Keep
          // that cylinder on the shaft, with the thumb over the handle.
          let shaft = p[.strings]-p[p.racketHand]
          let axis = anchor(across)-anchor(palmJoint)
          // In the lobby the elbow supplies the handle roll. A world-up
          // bias kinks the wrist as the racket moves down beside the hip.
          let neutral = usesMeasuredFit && lobbyAction?.move == .racketTaps
          let towardWrist = neutral ? e-wrist : e-wrist+SIMD3<Float>(0,0.065,0)
          let held = handBasis(shaft,towardWrist:towardWrist)
            * handBasis(axis,towardWrist:offset).inverse
          return (upperRotation,proximal,held)
        }
        // The offset from the grip centre to the wrist changes with pronation.
        // Resolve it against the retargeted elbow, then keep that palm fixed.
        let palmChain = LimbGeometry(upper: arms[index].upper, lower: arms[index].lower+simd_length(offset))
        let freeElbow = palmChain.hinge(from:s,to:palm,guide:elbowGuide,fallback:bend)
        var handRotation = orientHand(elbow:freeElbow)
        var wristPoint = palm+handRotation.act(offset)
        if attachment > 0 {
          let provisional = arms[index].hinge(from:s,to:wristPoint,guide:elbowGuide,fallback:bend)
          handRotation = orientHand(elbow:provisional)
          wristPoint = palm+handRotation.act(offset)
        }
        let finishing = fittedRacketArm && p.forehandFinish > 0
        let carryGrip = hitting ? finishing || !fittedRacketArm || p.serviceArmWeight > 0 : fittedMatch && !fittedFreeArm
        if (profile.model.usesFittedStance || (woman && (fittedMatch || handshake)) || (standardMen && fittedMatch)) && carryGrip {
          // A palm axis nearly parallel to the handle can admit opposite
          // wrist rolls. Transport the previous grip through this ambiguity
          // before solving the wrist and elbow around the fixed palm.
          if let last = lastGripFrame[index], let time = p.sampleTime,
             abs(time-last.time) < 0.075, simd_distance(palm,last.palm) < 0.46 {
            let turn = 2*acos(min(1,abs(simd_dot(last.rotation.vector,handRotation.vector))))
            let limit = (finishing ? Float(14) : 31)*Float(abs(time-last.time))
            if turn > limit {
              // Release the filter as the arm reaches extension. Retaining
              // an earlier wrist angle must never pull a contact off target.
              let limited = simd_slerp(last.rotation,handRotation,limit/turn)
              let span = simd_distance(s,palm+limited.act(offset))
              let room = min(1,max(0,(arms[index].upper+arms[index].lower-span)/0.045))
              // When the torso has already diverted the palm, let that
              // clearance solve lead the wrist into the next support grip.
              let deflection = hitting ? 0 : min(1,simd_distance(clearPalm,targetPalm)/0.032)
              let task = hitting ? p.contactWeight : max(p.supportGrip,p.floorBrace,deflection)
              // Let the wrist roll through the finish even as the elbow
              // extends. Contact still overrides the rotation limit.
              let slack = room*room*(3-2*room)
              let carry = saraCourt ? slack*p.forehandFinish : 1
              let weight = (finishing ? carry : slack)*max(0,1-task)
              handRotation = simd_slerp(handRotation,limited,weight)
              wristPoint = palm+handRotation.act(offset)
            }
          }
          lastGripFrame[index] = p.sampleTime.map { ($0,handRotation,palm) }
        } else if standardMen || saraCourt {
          lastGripFrame[index] = nil
        }
        if fittedRacketArm && p.contactWeight > 0 && p.serviceArmWeight == 0 {
          // At full reach the wrist can still be bent a few degrees
          // too far for the palm to reach the handle. Ease it straight
          // before shortening the arm, keeping the palm on the racket.
          let limit = (arms[index].upper+arms[index].lower)*0.997
          let span = simd_distance(s,wristPoint)
          if span > limit && simd_distance(s,palm) > 0.001 {
            let turn = simd_quatf(from:simd_normalize(handRotation.act(offset)),to:simd_normalize(s-palm))
            let fraction = min(1,min(0.38,24*(span-limit))/max(0.001,turn.angle))
            handRotation = simd_slerp(handRotation,turn*handRotation,fraction*p.contactWeight)
            wristPoint = palm+handRotation.act(offset)
          }
        }
        if fittedRacketArm && p.saraTouch && p.contactWeight > 0 && p.diveWeight == 0 {
          // A short forearm can run out of reach even after the wrist
          // straightens on a wide slice. Let the scapula finish the reach
          // without lengthening the forearm or displacing the planted foot.
          let ray = wristPoint-s
          let span = simd_length(ray)
          let excess = span-(arms[index].upper+arms[index].lower)*0.997
          let ease: Float = 0.004
          if excess > -ease {
            let glide = excess >= ease ? excess : (excess+ease)*(excess+ease)/(4*ease)
            s += ray*(min(0.012,glide)*p.contactWeight/max(0.001,span))
          }
        }
        if twoHandedStroke && fittedFreeArm && p.supportGrip > 0 && p.serviceArmWeight == 0 {
          // Pronation changes the distance to the wrist. Allow the
          // scapula up to 2 cm more travel before the elbow locks out.
          // Let the elbow open progressively near full reach. A hard stop
          // here locks the elbow for one frame as the hand passes the shoulder.
          let ray = wristPoint-s
          let span = simd_length(ray)
          let limit = (arms[index].upper+arms[index].lower)*0.997
          let width: Float = 0.020
          let t = min(1,max(0,(span-limit+width)/(2*width)))
          s += ray*(width*t*t*p.supportGrip/max(0.001,span))
        }
        if fittedMatch && !usesMeasuredFit && hitting && p.diveWeight > 0 {
          // Let the elbow open progressively near full reach. A hard stop
          // here locks the elbow for one frame as the hand passes the shoulder.
          let ray = wristPoint-s
          let span = simd_length(ray)
          let limit = (arms[index].upper+arms[index].lower)*0.997
          let width = (0.068-0.022*p.floorBrace*p.floorBrace)*p.diveWeight*(1-p.contactWeight)
          if width > 0 && abs(span-limit) < width {
            let u = 1-abs(span-limit)/width
            wristPoint = s+ray*((min(span,limit)-0.25*width*u*u)/span)
          }
        }
        wristPoint = arms[index].reachable(from:s,toward:wristPoint)
        let guide = arms[index].hinge(from:s,to:wristPoint,guide:elbowGuide,fallback:bend)
        let distalClearance = (fittedFreeArm && p.floorBrace == 0) || (fittedRacketArm && p.serviceArmWeight == 0) || (handshake && woman && p.walking)
        let posed = distalClearance ? guide : arms[index].hinge(from:s,to:wristPoint,guide:outsideTorso(guide,right:right),fallback:bend)
        var clear = clearElbow(posed,socket:s,wrist:wristPoint,right:right,fittedFreeArm:distalClearance)
        if !hitting && brace > 0 && p.diveWeight < 0.58 && p.floorBrace < 0.23 {
          // Ease from the braced upper arm to the free elbow as the
          // palm unloads. Keep the wrist fixed throughout the handoff.
          let loose = clearElbow(guide,socket:s,wrist:wristPoint,right:right,fittedFreeArm:true)
          let t = p.floorBrace/0.23
          clear = arms[index].hinge(from:s,to:wristPoint,guide:loose+(clear-loose)*(t*t*(3-2*t)),fallback:bend)
        }
        if fittedRacketArm {
          let across = min(1,max(0,(simd_dot(s-palm,racketSide)-0.04)/0.19))
          clear = arms[index].hinge(from:s,to:wristPoint,guide:clear+(guide-clear)*(across*across*(3-2*across)),fallback:bend)
        }
        if fittedMatch && !usesMeasuredFit && hitting && p.floorBrace > 0 && p.diveWeight < 0.90 {
          // As the trunk comes up, carry the racket elbow down and out
          // around the rib cage before releasing the supporting hand.
          let rise = min(1,(0.90-p.diveWeight)/0.23)
          let release = min(1,p.floorBrace/0.13)
          let phase = min(1,max(0,(0.70-p.diveWeight)/0.37))
          let pole = ahead*(0.85-1.60*phase)-up*(0.55+0.55*sin(.pi*phase))+racketSide*(0.90*phase-0.30)
          let target = arms[index].hinge(from:s,to:wristPoint,guide:s+pole,fallback:bend)
          let weight = rise*rise*(3-2*rise)*release*release*(3-2*release)
          clear = arms[index].hinge(from:s,to:wristPoint,guide:clear+(target-clear)*weight,fallback:bend)
        }
        // Carry the cleared bend plane forward. A second collision solve
        // after this filter can switch sides of the shirt within one frame.
        let speed: Float = fittedFreeArm ? 15+33*upright : fittedRacketArm ? 15+31*upright : 15
        // Give longer arms a slower bend-plane turn for the same elbow
        // travel. Leave the contact point and the measured wrist intact.
        let overhead = usesMeasuredFit && hitting && p.overheadFollow > 0
        // Theo's forearm changes direction quickly as the racket crosses
        // his chest. Slow only the elbow turn after forehand contact.
        let finishTravel: Float = hairStyle == .man ? 1.32 : 2.5
        let travel: Float = finishing ? finishTravel : 5.6
        var bendSpeed = fittedMan || overhead ? min(speed,travel/arms[index].upper) : speed
        if saraLobby { bendSpeed = 7.5 }
        if saraCourt && p.saraGroundstroke {
          bendSpeed = SaraCourtMotion.bendSpeed(speed,upper:arms[index].upper,finish:p.forehandFinish,
            engagement:hitting ? 1 : p.supportGrip,contact:p.contactWeight)
        }
        let e = elbowBends[index].follow(clear,shoulder:s,wrist:wristPoint,
          time:p.sampleTime,floor:0.047,outward:bend,speed:bendSpeed)
        let upperRotation = align(upper,end:fore,from:s,to:e,base:chest,
                  pole:(anchor(hand)-anchor(fore),wristPoint-e))
        let proximal = align(fore,end:hand,from:e,to:wristPoint,base:upperRotation)
        return (upperRotation,proximal,handRotation)
      }
      let weight = handshake ? 0 : p.serviceArmWeight
      let upperRotation, proximal: simd_quatf
      var handRotation: simd_quatf
      var elbowHalf: simd_quatf?
      if weight > 0 {
        let handle = hitting ? simd_normalize(p[.strings]-p[p.racketHand]) : nil
        var servePalm = palm
        if woman && fittedMatch {
          // As the hand nears full extension, progressively share the
          // remaining reach with the jump. A hard length limit transfers
          // the entire hand speed to both feet in a single frame.
          let ray = palm-s
          let length = simd_length(ray)
          let limit = (arms[index].upper+simd_distance(anchor(palmJoint),anchor(fore)))*0.997
          // The tossing hand can soften only after it has released the
          // ball. Above the head, ease into the fold around the face.
          let width: Float = hitting ? 0.088 : 0.105*p.tossFollow
          if width > 0 {
            let u = max(0,1-abs(length-limit)/width)
            let span = min(length,limit)-0.25*width*u*u
            servePalm = s+ray*(span/max(0.001,length))
          }
        }
        let serve = serviceArms[index].solve(upper:anchor(fore)-anchor(upper),
          forearmToPalm:anchor(palmJoint)-anchor(fore),knuckles:anchor(across)-anchor(palmJoint),
          shoulder:s,clavicle:clavRotation,palm:servePalm,guide:elbowGuide,fallback:bend,handle:handle,time:p.sampleTime)
        if weight < 1 {
          let base = strokeArm()
          upperRotation = simd_slerp(base.upper,serve.upper,weight)
          proximal = simd_slerp(base.forearm,serve.forearm,weight)
          handRotation = simd_slerp(base.hand,serve.forearm,weight)
          elbowHalf = simd_slerp(simd_slerp(base.upper,base.forearm,0.5),serve.elbowHalf,weight)
        } else {
          (upperRotation,proximal,handRotation) = (serve.upper,serve.forearm,serve.forearm)
          elbowHalf = serve.elbowHalf
        }
      } else {
        (upperRotation,proximal,handRotation) = strokeArm()
      }
      if gesture == nil && palmUp > 0 && !hitting {
        // Supinate before the ball arrives so its lower hemisphere settles on the pads.
        let axis = simd_normalize(proximal.act(anchor(hand)-anchor(fore)))
        let pad = handRotation.act(leftPalmNormal * SIMD3<Float>(right ? -1 : 1,1,1))
        let face = CourtPoint3D(0,1,0)
        let twist = atan2(simd_dot(axis,simd_cross(pad,face)),simd_dot(pad,face)-simd_dot(axis,pad)*simd_dot(axis,face))
        let roll = simd_quatf(angle:twist,axis:axis)
        var openPalm = simd_quatf(from:roll.act(pad),to:face)*roll*handRotation
        if p.lobbyTap == nil {
          // For the autograph the marker approaches from across the body.
          // Carry the ball on a transverse shelf of fingers below that path.
          let forward = openPalm.act(anchor(palmJoint)-anchor(hand))
          let bearing = CourtPoint3D(right ? -0.88 : 0.88,0,-0.47)
          let yaw = atan2(simd_dot(face,simd_cross(forward,bearing)),simd_dot(forward,bearing))
          openPalm = simd_quatf(angle:yaw,axis:face)*openPalm
        }
        handRotation = simd_slerp(handRotation,openPalm,palmUp)
      }
      let e = s+upperRotation.act(anchor(fore)-anchor(upper))
      let wristPoint = e+proximal.act(anchor(hand)-anchor(fore))
      let armFrame = upperRoll[index].follow(upperRotation,from:s,to:e,time:rollTime,speed:12+6*effortRoll)
      let foreFrame = forearmRoll[index].follow(proximal,from:e,to:wristPoint,time:rollTime,speed:16+8*effortRoll)
      set(upper,at:s,rotation:armFrame)
      set(fore,at:e,rotation:foreFrame)
      palms[index] = wristPoint-handRotation.act(offset)
      if !hitting && plantedPortrait {
        let center = gesture == nil ? ballOffset * SIMD3<Float>(right ? -1 : 1,1,1) : -offset+0.031*fittedPad
        cuppedBall = wristPoint + handRotation.act(center)
      }
      if hitting {
        gripCorrection = palms[index]-palm
        if fittedRacketArm { gripCorrection += palm-targetPalm }
      }
      setBendArc(right ? (.deltoidInnerR,.deltoidR,.deltoidOuterR) : (.deltoidInnerL,.deltoidL,.deltoidOuterL),
           at:s,from:clavRotation,to:armFrame)
      setBendArc(right ? (.elbowCapInnerR,.elbowCapR,.elbowCapOuterR) : (.elbowCapInnerL,.elbowCapL,.elbowCapOuterL),
           at:e,from:armFrame,to:foreFrame,midpoint:elbowHalf)
      let twist: Joint = right ? .twistR : .twistL
      let t = min(1,simd_distance(anchor(twist),anchor(fore))/simd_distance(anchor(hand),anchor(fore)))
      let axis = simd_normalize(wristPoint-e)
      let squeeze: Float = woman ? (hitting ? p.fingerCurl[index]*0.42 : max(fistAccent,p.victoryLift)) : 0
      let forearmFlex = muscleProfile*0.75 + squeeze*(0.035+0.025*max(0,simd_dot(-arm,axis)))
      transforms[self.index[fore]!].scale = [1+forearmFlex,1,1+0.55*forearmFlex]
      let delta = handRotation*foreFrame.inverse
      // Resolve only the wrist's twist about the long bones of the forearm.
      let signedRoll = atan2(simd_dot(delta.imag,axis),delta.real)*2
      // Beyond anatomical pronation the wrist supplies no reliable roll
      // sign. Ease to neutral through that seam during a frame-by-frame seek.
      let roll = atan2(sin(signedRoll),max(0.18,cos(signedRoll)))
      let fraction = profile.model.usesSharedCourtRig ? SaraAthleticFit.Forearm.rollFraction(t) : t
      let sleeve = simd_quatf(angle:max(-1.48,min(1.48,roll))*fraction,axis:axis)*foreFrame
      let wristFrame = wristRoll[index].follow(sleeve,from:e,to:wristPoint,time:rollTime,speed:19+10*effortRoll)
      set(twist,at:e+(wristPoint-e)*t,rotation:wristFrame)
      set(hand,at:wristPoint,rotation:handRotation)
      var hipOffset = anchor(thigh)-hipMid
      hipOffset.x *= socketWidth
      let h = hip+hips.act(hipOffset)
      let target = right ? feetTargets.right : feetTargets.left
      let outside = hips.act([right ? 1 : -1,0,0])
      var feet = target.rotation
      var ankleTarget = target.ankle
      if brace > 0.52 && p.plantedFoot != index {
        // When bracing on one hand, the trailing shoe can tuck across
        // the hip and leave the knee trapped against the court. Let the
        // free shin trail out and back, rolling the heel up at toe height.
        let lean = min(1,max(0,(simd_dot(up,outside)-0.31)/0.38))
        let load = min(1,max(0,(brace-0.52)/0.44))
        let clearance = ankleTarget.y+min(feet.act(target.toe).y,feet.act(target.heel).y)
        let air = min(1,max(0,clearance/0.012))
        let release = air*air*(3-2*air)*lean*lean*(3-2*lean)*load*load*(3-2*load)
        let offset = outside*0.13 + feet.act([0,0,0.09])
        feet = feet*simd_quatf(angle:-0.26*release,axis:[1,0,0])
        ankleTarget += SIMD3<Float>(offset.x,0,offset.z)*release
        ankleTarget.y += target.rotation.act(target.toe).y-feet.act(target.toe).y
      }
      if fittedWoman && (hairStyle == .mara || hairStyle == .tessa) && right
          && p.diveWeight == 0 && hip.y < 0.64 && p.plantedFoot != index {
        // Keep the airborne heel away from the hip on low two-handed
        // saves. Ease out before the sole takes any weight.
        let air = min(1,max(0,(ankleTarget.y-0.12)/0.12))
        let low = min(1,(0.64-hip.y)/0.24)
        ankleTarget.z -= sign*0.13*air*air*(3-2*air)*low*low*(3-2*low)
      }
      if raulLegs && p.serviceArmWeight > 0 && p.airborneReach > 0 {
        let clearance = ankleTarget.y+min(feet.act(target.toe).y,feet.act(target.heel).y)
        let kick = p[.rightShoe].y-p[.leftShoe].y
        let release: Float = right ? min(1,max(0,(kick-0.055)/0.13)) : 0
        let drive = p.serviceArmWeight*p.airborneReach*(1-release*release*(3-2*release))
        ankleTarget.y -= RaulLeg.extensionDrop(hip:h,ankle:ankleTarget,length:legs[index].upper+legs[index].lower,
                                              clearance:clearance,drive:drive)
      }
      let ankle = legs[index].reachable(from:h,toward:ankleTarget,extensionLimit:legLimit)
      // On a turning step a nearly straight leg has an ambiguous bend plane.
      // The kneecap tracks the heading of the planted shoe as weight transfers.
      let forwardKnee = feet.act([right ? 0.09 : -0.09,0,-1])
      var kneeGuide = p[right ? .rightKnee : .leftKnee]+forwardKnee*(0.20*p.walkWeight)
      if athletic > 0 {
        // A knee from the taller capture can fall behind the fitted
        // hip-to-ankle line. Guide the patella along the forefoot and
        // keep a small share of the captured direction while turning.
        let axis = (ankle-h)/max(0.00001,simd_distance(ankle,h))
        let toe = forwardKnee-axis*simd_dot(forwardKnee,axis)
        let observed = kneeGuide-h
        let radial = observed-axis*simd_dot(observed,axis)
        let lead = simd_cross(SIMD3<Float>(0,1,0),hipAxis)
        let pole = toe*0.72+lead*0.28
        kneeGuide += (h+pole*0.34+radial*0.52-kneeGuide)*min(1,athletic*3)
      }
      if trackKnees {
        // A sliding or airborne foot points behind the player. As the
        // pelvis drops, transfer the recorded thigh direction to the
        // fitted socket instead of steering the knee by the trailing toes.
        let source = p[right ? .rightHip : .leftHip]
        let thigh = p[right ? .rightKnee : .leftKnee]-source
        // Start following the trailing thigh before the toe turns back
        // on the left-handed slide, avoiding a reversal at mid-stride.
        let early = right && (hairStyle == .remy || hairStyle == .ellis) && p.diveWeight == 0
        let low = min(1,max(0,((early ? 0.86 : 0.78)-source.y)/0.21))
        kneeGuide += (h+thigh-kneeGuide)*(low*low*(3-2*low))
      }
      if tallStance { kneeGuide = (h+ankle)*0.5+forwardKnee*0.12 }
      else if closeStance { kneeGuide.x += (right ? -0.010 : 0.010)*modelScale/(169.0/180.0) }
      if raulWalk || (handshake && woman && p.walking) {
        // Bend along the sole while it carries weight. A second hinge
        // inherited from the taller capture snaps when that leg straightens.
        let axis = simd_normalize(hipAxis*(right ? 0.11 : -0.11)+simd_cross([0,1,0],hipAxis))
        let guide = h + axis*0.38 + forwardKnee*0.62
        if handshake { kneeGuide = guide }
        else { kneeGuide += (guide-kneeGuide)*step }
      }
      if raulLegs {
        kneeGuide = RaulLeg.guide(hip:h,ankle:ankle,recorded:kneeGuide,
                                  forward:feet.act([0,0,-1]),service:p.serviceArmWeight)
      }
      let hinge = legs[index].hinge(from:h,to:ankle,guide:kneeGuide,fallback:forwardKnee,extensionLimit:legLimit)
      let k: SIMD3<Float>
      let floorEase: Float = trackKnees ? 0.16*legs[index].upper : 0
      if p.diveWeight > 0 {
        // Slow the knee's turn toward the shoe while the hand still
        // carries the trunk. Restore the running speed as it lifts.
        let rise = min(1,max(0,(0.90-p.diveWeight)/0.15))
        let kneeSpeed: Float = 10-3.5*rise*rise*(3-2*rise)*min(1,brace*5)
        k = kneeBends[index].follow(hinge,shoulder:h,wrist:ankle,time:p.sampleTime,
                                      floor:0.106*modelScale,outward:outside,speed:kneeSpeed,floorEase:floorEase)
      } else if (standardMen && fittedMatch) || fittedWoman || slide || measuredStride || raulLegs || saraCourt {
        // Follow the previous bend plane through a near-straight plant.
        // The knee moves on its hinge circle, leaving the planted shoe fixed.
        k = kneeBends[index].follow(hinge,shoulder:h,wrist:ankle,time:p.sampleTime,
                                    floor:0.106*modelScale,outward:forwardKnee,
                                    speed:trackKnees ? 5.4/legs[index].upper : 18,floorEase:floorEase)
      } else {
        kneeBends[index] = LimbBend()
        k = LimbGeometry.clearingCourt(hinge,from:h,to:ankle,clearance:0.106*modelScale,outward:outside)
      }
      let femur, tibia: simd_quatf
      if raulLegs || raulWalk, let frames = RaulLeg.frames(upper:k-h,lower:ankle-k,
        restUpper:anchor(shin)-anchor(thigh),restLower:anchor(foot)-anchor(shin)) {
        femur = frames.thigh
        tibia = frames.shin
      } else {
        let aimed = align(thigh,end:shin,from:h,to:k,base:hips,pole:(anchor(foot)-anchor(shin),ankle-k))
        femur = thighRoll[index].follow(aimed,from:h,to:k,time:rollTime,speed:9)
        tibia = align(shin,end:foot,from:k,to:ankle,base:femur)
      }
      set(thigh,at:h,rotation:femur)
      let downLeg = simd_normalize(k-h)
      let drift = SIMD3<Float>(p.hemDrift.x,0,p.hemDrift.y) * (right ? 0.92 : 1.04) * hemMotion
      let flutter = simd_quatf(from:downLeg,to:simd_normalize(downLeg+drift/0.22))
      // The skirt opens around a lifted thigh without twisting with the
      // patella. The men's panels follow most of the thigh rotation,
      // with the waistband held by the pelvis in the mesh weights.
      let swing = simd_quatf(from:hips.act(simd_normalize(anchor(shin)-anchor(thigh))),to:downLeg)*hips
      // The waistband stays pelvis-bound. Keep the full knee swing but
      // transfer only part of its axial twist into the woven leg panels.
      let fabric = simd_slerp(swing,femur,wearsSkort ? 0.22 : 0.83)
      let hem: Joint = right ? .hemR : .hemL
      set(hem,at:h,rotation:flutter*fabric)
      set(shin,at:k,rotation:tibia)
      setBendArc(right ? (.hipCapInnerR,.hipCapR,.hipCapOuterR) : (.hipCapInnerL,.hipCapL,.hipCapOuterL),
           at:h,from:hips,to:femur)
      setBendArc(right ? (.kneeCapInnerR,.kneeCapR,.kneeCapOuterR) : (.kneeCapInnerL,.kneeCapL,.kneeCapOuterL),
           at:k,from:femur,to:tibia)
      // Bind Y runs along each long bone. Widen only its cross section
      // as the knee loads or the heel rises, preserving joint and sole positions.
      let flex = max(0, min(1, (1-simd_dot(downLeg,simd_normalize(ankle-k)))*1.4))
      let shoeHeight = p[right ? .rightShoe : .leftShoe].y
      let grounded = max(0, min(1, (0.19-shoeHeight)/0.13))
      let load = grounded * (p.plantedFoot == 1-index ? 0.40 : 1)
      let push = max(0, min(1, (feet.act([0,0,1]).y)*3.2))
      let quad = muscleProfile + flex*(0.022+0.048*load)
      let calf = muscleProfile*0.82 + load*(0.016*flex+0.035*push)
      transforms[self.index[thigh]!].scale = [1+quad,1,1+0.8*quad]
      if !wearsSkort {
        // The shorts follow the same leg volume as the body when the knee
        // loads, avoiding skin through the front panel on a wide plant.
        transforms[self.index[hem]!].scale = [1+quad,1,1+0.8*quad]
      }
      transforms[self.index[shin]!].scale = [1+0.70*calf,1,1+calf]
      set(foot,at:ankle,rotation:feet)
      soles[index] = SoleContact(toe: ankle+feet.act(target.toe), heel: ankle+feet.act(target.heel))
    }
    let drift = p.hemDrift+p.fabricLag
    let wind = SIMD3<Float>(drift.x,0,drift.y)
    for seam in seams {
      let outward = (seam.side == 0 ? -lateral : lateral)
      let lee = max(0,simd_dot(outward,wind))
      let flutter = p.hemRipple[seam.side]
      // Let the leeward panel open, with the waist and neckline attached.
      // Convert the court offset into the rotating parent bone's local space.
      let across = wind*(seam.hem ? (wearsSkort ? 0.55 : 0.39) : 0.18)
      let billow = outward*(lee*0.57+abs(flutter)*0.10)
      let lift = up*(simd_length(wind)*0.085+flutter*0.067)
      // The raised shoulder pulls its side seam up and toward the chest.
      let pull = shirtTension[seam.side]*0.75+shirtTension[1-seam.side]*0.25
      let tension = seam.hem ? SIMD3<Float>.zero : (up*0.018-outward*0.007+anterior*0.006)*pull
      let offset = seam.hem ? (across+billow+lift)*(wearsSkort ? skortMotion : 1)
        : across+(billow+lift)*0.42+tension
      let parent = transforms[seam.parent]
      let lever = parent.translation*modelScale-hip
      let twist = simd_quatf(angle:p.hemTwist*(seam.hem ? (wearsSkort ? 0.78*skortMotion : 0.48) : 0.25),axis:up)
      transforms[seam.index].translation = parent.rotation.inverse.act(twist.act(lever)-lever+offset)/modelScale
      transforms[seam.index].rotation = parent.rotation.inverse*twist*parent.rotation
    }
    if wearsSkort {
      poseSkirt(hip:hip,hips:hips,up:up,wind:wind*skortMotion,
                ripple:p.hemRipple*skortMotion,twist:p.hemTwist*skortMotion,straightPortrait:closeStance,
                matchMotion:p.sampleTime != nil && !plantedPortrait && !handshake && p.walkWeight == 0,
                walkingSara:handshake && p.walking && profile.cut == .dress)
    }
    for finger in fingers {
      let easeGrip: Float = finger.side == hittingIndex ? 0.07 : 0.29
      let relaxedCurl = p.fingerCurl[finger.side]*(1-easeGrip*p.recoveryBreath)
      let holding: Float = handshake ? (finger.side == 0 ? 1 : 0)
        : finger.side == hittingIndex ? 1 : p.supportGrip
      let fist = finger.side != hittingIndex ? max(p.reactionFist,p.victoryLift) : 0
      var relaxed = simd_quatf(angle:finger.bend*relaxedCurl,axis:finger.axis)
      if let interviewTime, profile.model.usesFittedStance, plantedPortrait, !handshake,
         finger.side != hittingIndex, holding == 0, fist == 0 {
        relaxed = interviewFinger(finger,relaxed:relaxed,time:interviewTime)
      }
      if ballHold > 0 && finger.side != hittingIndex { relaxed = simd_slerp(relaxed,finger.cup,ballHold) }
      let grasp = simd_slerp(relaxed,finger.grip,holding)
      transforms[finger.index].rotation = simd_slerp(grasp,finger.fist,fist)*bindRotation[finger.index]
    }
    // At the apex the feet are free. Carry the whole jumper the final few
    // centimetres to the recorded strings; there is no bone stretch or foot slide.
    let airborneOffset = (p[p.racketHand]-palms[hittingIndex])*p.airborneReach
    eyeCenter = headCenter + head.act((anchor(.eyeL)+anchor(.eyeR))*0.5-anchor(.head)) + airborneOffset
    entity.position = airborneOffset
    for i in 0..<2 {
      palms[i] += airborneOffset
      soles[i] = SoleContact(toe:soles[i].toe+airborneOffset,heel:soles[i].heel+airborneOffset)
    }
    if renderMesh { entity.jointTransforms = transforms }
    if renderMesh, let slot = saraEyeSlot {
      // Move the photographed iris inside the single curved eye surface.
      // Blink scales that same surface, so the iris stays under the lids.
      let offset = SaraFaceFit.gaze(yaw:eyeYaw,pitch:eyePitch)
      let step = SIMD2<Float>((offset.x*4096).rounded(),(offset.y*4096).rounded())/4096
      if step != shownEyeOffset, var component = entity.model {
        if var eye = component.materials[slot] as? CustomMaterial {
          eye.custom.value = [step.x,step.y,0,0]
          component.materials[slot] = eye
        } else if var eye = component.materials[slot] as? PhysicallyBasedMaterial {
          eye.textureCoordinateTransform.offset = step
          component.materials[slot] = eye
        }
        entity.model = component
        shownEyeOffset = step
      }
    }
    if renderMesh, let teeth = smileTeeth {
      // Lobby speech never exposes teeth. Keep the match and replay rules.
      let visible = !plantedPortrait && (!hairStyle.hasClosedSmile || jawOpen > (teethVisible ? 0.19 : 0.25))
      if visible != teethVisible, var component = entity.model {
        var material = teeth.material
        if !visible { Self.hide(&material) }
        component.materials[teeth.slot] = material
        entity.model = component
        teethVisible = visible
      }
    }
    if renderMesh, let rim = saraLowerRim {
      // The socket stays still while the lash sweeps down. Fade its wet
      // edge before contact so only the closing lash describes the seam.
      let t = min(1,max(0,(blink-0.25)/0.33))
      let opacity = 1-t*t*(3-2*t)
      if opacity != shownRimOpacity, var component = entity.model {
        var material = rim.material
        if opacity == 0 {
          Self.hide(&material)
        } else if opacity < 1 {
          material.blending = .transparent(opacity:.init(floatLiteral:opacity))
          if #available(iOS 18.0, *) { material.writesDepth = false }
        }
        component.materials[rim.slot] = material
        entity.model = component
        shownRimOpacity = opacity
      }
    }
    // Quantize the slowly changing skin tint so the material array can stay
    // resident between frames, including during replay and steady idle shots.
    guard renderMesh else { return }
    let flush = (p.exertion*32).rounded()/32
    let load = CourtFabricLoad(p)
    if flush != shownFlush || load != shownLoad, var component = entity.model {
      var materials = component.materials
      if load != shownLoad {
        for slot in fabricSlots { TourApparel.apply(load,to:&materials[slot]) }
        shownLoad = load
      }
      for slot in skinSlots where flush != shownFlush {
        guard var skin = materials[slot] as? CustomMaterial else { continue }
        skin.custom.value.x = flush
        materials[slot] = skin
      }
      component.materials = materials
      entity.model = component
      shownFlush = flush
    }
  }
}


private extension UIColor {
  var sidePanelTint: UIColor {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
    getRed(&r, green:&g, blue:&b, alpha:&a)
    return UIColor(red:r*0.82,green:g*0.85,blue:b*0.89,alpha:a)
  }
}

extension AnatomicalAthlete {
  /// A world-space joint centre and the rotation relative to the solver's bind pose.
  func solvedJoint(_ joint: Joint) -> (point: CourtPoint3D, rotation: simd_quatf) {
    let i = index[joint]!
    return (transforms[i].translation*modelScale + entity.position,
            transforms[i].rotation*bindRotation[i].inverse)
  }
}

/// One pair of full player hands, shared by toss and chair. The original
/// digit weights, skin atlas and joint chains stay on the player's skeleton.
/// The official's jacket has its own sleeve cut on that same skeleton.
@MainActor final class OfficialArms {
  typealias V = CourtPoint3D
  typealias Joint = AnatomicalAthlete.Joint
  let entity = ModelEntity()
  private let bind: [Transform]
  private let index: [Joint:Int]
  private let fingers: [AnatomicalAthlete.Finger]
  private let bases: [simd_quatf]
  private var previous: [OfficialFit.Arm] = []

  @available(iOS 18.0, *)
  init?(source: ModelComponent, slot: Int, names: [String], rest: [Transform], joints: [Joint:Int],
        digits: [AnatomicalAthlete.Finger], color: UIColor, woman: Bool) {
    bind = rest
    index = joints
    fingers = digits
    let points = rest.map(\.translation)
    var handAxes = [simd_quatf]()
    for side in 0...1 {
      let knuckles = digits.filter { $0.side == side && $0.segment == 1 && $0.digit > 1 }
        .sorted { $0.digit < $1.digit }.map { points[$0.index] }
      guard knuckles.count == 4 else { return nil }
      handAxes.append(OfficialFit.basis(knuckles.reduce(.zero,+),knuckles[0]-knuckles[3]).inverse)
    }
    bases = handAxes
    var contents = source.mesh.contents
    let skeletons = contents.skeletons
    var complete = false
    let models = contents.models.compactMap { model -> MeshResource.Model? in
      guard !complete, var skin = model.parts.first(where:{ $0.materialIndex == slot }),
            let rig = skeletons.first(where:{ $0.id == skin.skeletonID }) ?? (skeletons.count == 1 ? skeletons.first : nil),
            let triangles = skin.triangleIndices, let weights = skin.jointInfluences else { return nil }
      let ids = rig.joints.map { String($0.name.split(separator:"/").last ?? "") }
      // Imported influence indices refer to the mesh skeleton. RealityKit
      // may expose its animation channels in a different order.
      var bonesByName = [Joint:Int]()
      for (slot,name) in ids.enumerated() {
        if let key = Joint(rawValue:name) { bonesByName[key] = slot }
      }
      guard bonesByName.count == Joint.allCases.count else { return nil }
      var values = Array(weights.influences)
      let width = values.count / max(1,skin.positions.count)
      var keep = [Bool](repeating:false,count:skin.positions.count)
      var seen = [false,false]
      for (i,p) in skin.positions.enumerated() where abs(p.x) > 0.30 {
        let right = p.x > 0
        let wrist = joints[right ? .handR : .handL]!
        let elbow = joints[right ? .forearmR : .forearmL]!
        let axis = simd_normalize(points[wrist]-points[elbow])
        guard simd_dot(p-points[wrist],axis) > -0.048 else { continue }
        keep[i] = true
        seen[right ? 1 : 0] = true
        // End the cut inside the cuff. The original bare forearm and
        // twist bones are now occupied by cloth, so carry this lip with the wrist.
        for k in (i*width)..<((i+1)*width) where !ids[values[k].jointIndex].hasPrefix("digit") {
          values[k] = .init(jointIndex:bonesByName[right ? .handR : .handL]!,weight:values[k].weight)
        }
      }
      let original = Array(triangles)
      var faces = [UInt32]()
      for i in stride(from:0,to:original.count,by:3) {
        let a = original[i], b = original[i+1], c = original[i+2]
        if keep[Int(a)] && keep[Int(b)] && keep[Int(c)] { faces += [a,b,c] }
      }
      guard seen.allSatisfy({ $0 }), !faces.isEmpty else { return nil }
      skin.triangleIndices = .init(faces)
      skin.jointInfluences = .init(influences:.init(values),influencesPerVertex:width)
      skin.materialIndex = 0
      var parts = [skin]
      for cuff in [false,true] {
        var cloth = MeshResource.Part(id:skin.id+(cuff ? "-cuffs" : "-jacket"),materialIndex:cuff ? 2 : 1)
        cloth.skeletonID = skin.skeletonID
        var positions = [V](), normals = [V](), indices = [UInt32]()
        var influences = [MeshJointInfluence]()
        for right in [false,true] {
          let bones: [Joint] = right ? [.upperArmR,.elbowCapInnerR,.elbowCapR,.elbowCapOuterR,.forearmR]
                                     : [.upperArmL,.elbowCapInnerL,.elbowCapL,.elbowCapOuterL,.forearmL]
          let cut = OfficialFit.sleeve(woman:woman,cuff:cuff)
          let start = UInt32(positions.count)
          for v in cut.vertices {
            let joint = joints[bones[v.bone]]!
            positions.append(points[joint]+v.offset)
            normals.append(v.normal)
            influences.append(.init(jointIndex:bonesByName[bones[v.bone]]!,weight:1))
          }
          indices += cut.triangles.map { $0+start }
        }
        cloth.positions = .init(positions)
        cloth.normals = .init(normals)
        cloth.triangleIndices = .init(indices)
        cloth.jointInfluences = .init(influences:.init(influences),influencesPerVertex:1)
        parts.append(cloth)
      }
      complete = true
      return MeshResource.Model(id:model.id,parts:parts)
    }
    guard complete, let model = models.first else { return nil }
    contents.models = .init(models)
    contents.instances = .init(contents.instances.filter { $0.model == model.id })
    guard let mesh = try? MeshResource.generate(from:contents) else { return nil }
    entity.model = ModelComponent(mesh:mesh,materials:[source.materials[slot],
      SimpleMaterial(color:color,roughness:0.75,isMetallic:false),
      SimpleMaterial(color:.init(white:0.92,alpha:1),roughness:0.82,isMetallic:false)])
    guard entity.jointNames == names else { return nil }
    entity.name = "official-arms"
  }

  func apply(left: OfficialFit.Arm, right: OfficialFit.Arm, to figure: Entity) {
    if entity.parent !== figure { figure.addChild(entity) }
    let arms = [left,right]
    guard previous != arms else { return }
    previous = arms
    var pose = bind
    for (i,a) in arms.enumerated() {
      let bones: [Joint] = i == 1 ? [.upperArmR,.elbowCapInnerR,.elbowCapR,.elbowCapOuterR,.forearmR,.handR]
                                  : [.upperArmL,.elbowCapInnerL,.elbowCapL,.elbowCapOuterL,.forearmL,.handL]
      let frames = a.frames
      for (k,bone) in bones.enumerated() {
        let slot = index[bone]!
        pose[slot].translation = k == 5 ? a.wrist : k == 0 ? a.shoulder : a.elbow
        pose[slot].rotation = k == 5 ? OfficialFit.basis(a.forward,a.thumb)*bases[i] : frames[k]*bind[slot].rotation
      }
    }
    for digit in fingers {
      let arm = arms[digit.side]
      var turn = simd_quatf(angle:digit.bend*arm.curl,axis:digit.axis)
      if digit.digit == 1 {
        turn = simd_slerp(turn,digit.fist,arm.curl*0.42+arm.snap*0.39)
      }
      pose[digit.index].rotation = turn*bind[digit.index].rotation
    }
    entity.jointTransforms = pose
  }
}

/// The portrait can turn independently of the official's arm skeleton.
@MainActor final class OfficialPortrait {
  typealias Joint = AnatomicalAthlete.Joint
  let entity: ModelEntity
  private let indices: [Joint:Int]
  private let bind: [Transform]
  private let woman: Bool
  private var last = SIMD4<Float>(repeating:-1)

  let arms: OfficialArms?
  init?(_ model: AthleteModel, coat: UIColor) {
    let kit = AthleteKit(preferredSkort:false,skinTone:AvatarWardrobe.tour(model).skinTone,
                         model:model,shirt:.crew,color:.navy,prop:.plain)
    guard let fitted = AnatomicalAthlete(kit:kit,side:0,officialCoat:coat) else { return nil }
    arms = fitted.officialArms
    let face = fitted.entity
    var slots = [Joint:Int]()
    for (i,path) in face.jointNames.enumerated() {
      if let name = path.split(separator:"/").last, let joint = Joint(rawValue:String(name)) { slots[joint] = i }
    }
    guard let neck = slots[.neck], slots.count == Joint.allCases.count else { return nil }
    indices = slots
    bind = face.jointTransforms
    woman = model.isWoman
    entity = face
    // Uniform head size within each chair build, independent of player height.
    face.scale = SIMD3(repeating:model.isWoman ? 0.965 : 1)
    face.position = -bind[neck].translation*face.scale
  }

  // Called once on the private copy, never on a cached player or match kit.
  static func trim(_ component: inout ModelComponent, labels: [String], neck: CourtPoint3D,
                   head: CourtPoint3D, woman: Bool) -> Bool {
    let facial: Set<String> = ["Skin","CrewSkin","HairRoots","Eyes","Lashes","Brows","Teeth"]
    // Keep loose fringe off the bridge of the nose in both official poses.
    let hair: Set<String> = ["GroomBase","GroomStrands","LooseLayers","LockBody",
                             "HairlineFibres","SweepFibres","PonyCore","PonyElastic","Braids"]
    var contents = component.mesh.contents
    var slots = [Int]()
    var found = Set<String>()
    let models = contents.models.compactMap { model -> MeshResource.Model? in
      var parts = [MeshResource.Part]()
      for var part in model.parts {
        let slot = part.materialIndex
        guard labels.indices.contains(slot) else { continue }
        let name = labels[slot]
        if hair.contains(name) {
          part.positions = .init(part.positions.map { OfficialFit.groom($0,head:head,woman:woman) })
        } else if name == "Skin" || name == "CrewSkin" {
          guard let triangles = part.triangleIndices else { continue }
          let source = Array(triangles)
          let keep = part.positions.map { OfficialFit.aboveCollar($0,neck:neck) }
          var face = [UInt32]()
          for i in stride(from:0,to:source.count,by:3) {
            let a = source[i], b = source[i+1], c = source[i+2]
            if keep[Int(a)] && keep[Int(b)] && keep[Int(c)] { face += [a,b,c] }
          }
          guard !face.isEmpty else { continue }
          part.triangleIndices = .init(face)
          part.positions = .init(part.positions.map { OfficialFit.neckline($0,neck:neck) })
        } else if !facial.contains(name) { continue }
        found.insert(name)
        if let i = slots.firstIndex(of:slot) { part.materialIndex = i }
        else { part.materialIndex = slots.count; slots.append(slot) }
        parts.append(part)
      }
      return parts.isEmpty ? nil : MeshResource.Model(id:model.id,parts:parts)
    }
    guard found.contains("Eyes"), found.contains("GroomBase"),
          found.contains(woman ? "CrewSkin" : "Skin") else { return false }
    contents.models = .init(models)
    let ids = Set(models.map(\.id))
    contents.instances = .init(contents.instances.filter { ids.contains($0.model) })
    guard let mesh = try? MeshResource.generate(from:contents) else { return false }
    component.mesh = mesh
    component.materials = slots.map { component.materials[$0] }
    return true
  }

  // Both camera setups use this same mesh. Update only the small facial
  // joint palette on a blink, line or greeting. Head tracking is on the parent.
  func express(blink:Float, speech:Float, smile:Float, look:Float) {
    let state = SIMD4(blink,speech,smile,look)
    guard last != state else { return }
    last = state
    var pose = bind
    func move(_ joint:Joint, _ offset:CourtPoint3D = .zero, pitch:Float = 0) {
      guard let i = indices[joint] else { return }
      pose[i].translation += offset
      pose[i].rotation = simd_quatf(angle:pitch,axis:[1,0,0])*bind[i].rotation
    }
    move(.jaw,pitch:0.035-0.21*speech)
    move(.upperLip,[0,-0.0013+0.0017*speech,0])
    for right in [false,true] {
      let sign: Float = right ? 1 : -1
      let lift = smile*(right ? 0.92 : 1)
      move(right ? .eyeR : .eyeL,pitch:look*0.14)
      move(right ? .browR : .browL,[0,0.003*look+0.0018*speech,0])
      move(right ? .cheekR : .cheekL,[sign*0.001*lift,0.0025*lift,0])
      move(right ? .lipCornerR : .lipCornerL,[sign*0.003*lift,0.004*lift-0.001*speech,0])
      for upper in [true,false] {
        let lid: Joint = upper ? (right ? .lidTopR : .lidTopL) : (right ? .lidBottomR : .lidBottomL)
        let rest: Float = (woman ? 0.19 : 0.155)+0.045*lift-0.05*look
        let closure = rest+(1-rest)*blink+(woman ? 0.15 : 0)*blink*blink
        let angle = (upper ? -0.46 : 0.10)*closure
        let pivot = CourtPoint3D(0,woman ? -0.015 : -0.020,0)
        let rotation = simd_quatf(angle:angle,axis:[1,0,0])
        move(lid,(pivot-rotation.act(pivot))*blink,pitch:angle)
      }
    }
    entity.jointTransforms = pose
  }
}
