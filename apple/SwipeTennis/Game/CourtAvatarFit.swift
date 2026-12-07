import RealityKit
import simd

extension AthleteModel {
  var usesRefinedCourtModel: Bool { self == .sara || self == .raul }
}

/// Fit Court models in bind space, preserving the imported material slots
/// and skeleton. Sara also has local cloth UVs and separate facial controls.
@MainActor enum CourtAvatarFit {
  static func refine(_ model: ModelEntity, athlete: AthleteModel) {
    guard #available(iOS 18, *), var component = model.model else { return }
    var contents = component.mesh.contents
    guard !contents.skeletons.isEmpty else { return }
    let thigh = model.jointNames.firstIndex { $0.split(separator:"/").last == "thighR" }
    let hipHeight = thigh.map { model.jointTransforms[$0].translation.y } ?? 0.9145
    var changed = false
    contents.models = .init(contents.models.map { mesh in
      MeshResource.Model(id:mesh.id,parts:mesh.parts.map { original in
        let slot = original.materialIndex
        guard component.materials.indices.contains(slot),
              let material = component.materials[slot].name,
              let fit = sculpt(athlete:athlete,material:material,hipHeight:hipHeight) else { return original }
        var part = original
        if athlete == .sara, material == "Fabric" || material == "SaraFabric" {
          // The garment, liner, socks and shoes share a plain ivory atlas
          // tile. Map it in bind space so the trim follows the skinned hem.
          part.textureCoordinates = .init(part.positions.map { point in
            SIMD2<Float>(0.125+0.20*point.x,0.010+0.15*point.y)
          })
          changed = true
        }
        if reshape(&part, using:fit) { changed = true }
        if athlete == .sara, material.contains("LidMargin_5") || material.contains("LipSeam") || material.hasSuffix("Lips"),
           let rig = contents.skeletons.first(where:{ $0.id == part.skeletonID }) ?? contents.skeletons.first,
           bindExpression(&part, material:material, joints:rig.joints.map { String($0.name.split(separator:"/").last ?? "") }) {
          changed = true
        }
        return part
      })
    })
    guard changed, let fitted = try? MeshResource.generate(from:contents) else { return }
    let original = component
    let joints = model.jointNames
    let transforms = model.jointTransforms
    component.mesh = fitted
    model.model = component
    guard model.jointNames == joints else {
      model.model = original
      return
    }
    model.jointTransforms = transforms
  }

  // Sara's imported lips and lash margins share their skinning with the
  // cheeks and eye whites. Use the spare facial joints for independent
  // articulation, leaving all other materials and the skeleton intact.
  @available(iOS 18, *)
  private static func bindExpression(_ part: inout MeshResource.Part, material: String, joints: [String]) -> Bool {
    let lash = material.contains("LidMargin_5")
    let seam = material.contains("LipSeam")
    guard let source = part.jointInfluences?.influences, part.positions.count > 0,
          let left = joints.firstIndex(of:"lidBottomL"), let right = joints.firstIndex(of:"lidBottomR"),
          let jaw = joints.firstIndex(of:"jaw"), let line = joints.firstIndex(of:"upperLip") else { return false }
    let points = Array(part.positions)
    var weights = Array(source)
    guard !weights.isEmpty, weights.count.isMultiple(of:points.count) else { return false }
    let stride = weights.count/points.count
    for i in weights.indices {
      let joint = weights[i].jointIndex
      guard joints.indices.contains(joint) else { return false }
      if lash {
        if joints[joint] == "lidTopL" { weights[i].jointIndex = left }
        if joints[joint] == "lidTopR" { weights[i].jointIndex = right }
      } else if joints[joint] == "head" {
        if seam { weights[i].jointIndex = line }
        else if points[i/stride].y < 1.6056 { weights[i].jointIndex = jaw }
      }
    }
    if !lash {
      // Ease into the corner from a quiet centre. A linear ramp makes a
      // sharp V when both sides of the mouth lift together.
      for start in Swift.stride(from:0,to:weights.count,by:stride) {
        let slots = start..<(start+stride)
        guard let tip = slots.first(where:{ joints[weights[$0].jointIndex].hasPrefix("lipCorner") }),
              let middle = slots.first(where:{ weights[$0].weight > 0 && $0 != tip }) else { continue }
        let w = weights[tip].weight
        let shift = w*(1-w)*0.78
        weights[tip].weight -= shift
        weights[middle].weight += shift
      }
    }
    part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:stride)
    return true
  }

  private static func reshape(_ part: inout MeshResource.Part,
                              using fit: (CourtPoint3D) -> CourtPoint3D) -> Bool {
    let positions = Array(part.positions)
    let fitted = positions.map(fit)
    guard positions != fitted else { return false }
    if let original = part.normals, original.count == positions.count {
      let normals = Array(original)
      var adjusted = normals
      for i in positions.indices where positions[i] != fitted[i] {
        let p = positions[i], f = fitted[i], n = normals[i]
        let dx = fit(p+[0.001,0,0])-f
        let dy = fit(p+[0,0.001,0])-f
        let dz = fit(p+[0,0,0.001])-f
        // Transform the imported smooth normal by the local deformation.
        let normal = n.x*simd_cross(dy,dz)+n.y*simd_cross(dz,dx)+n.z*simd_cross(dx,dy)
        if simd_length_squared(normal) > 1e-14 { adjusted[i] = simd_normalize(normal) }
      }
      part.normals = .init(adjusted)
    }
    part.positions = .init(fitted)
    return true
  }

  private static func sculpt(athlete: AthleteModel, material: String,
                             hipHeight: Float) -> ((CourtPoint3D) -> CourtPoint3D)? {
    if athlete == .sara {
      switch material {
      case "Skin", "SaraSkin": return { saraFace(saraSkin($0)) }
      case "Hair", "SaraHair": return { saraSweep(hair($0, sara:true)) }
      case "Fabric", "SaraFabric", "Piping", "SaraPiping":
        return { saraSnugFabric($0,hipHeight:hipHeight) }
      case "Eye", "SaraEye", "Lips", "SaraLips": return saraFace
      case _ where material.hasPrefix("Detail") || material.hasPrefix("SaraDetail"): return saraFace
      default: return nil
      }
    }
    if athlete != .raul {
      switch material {
      case "Tank" where athlete == .tessa, "TankBinding" where athlete == .tessa:
        return { point in
          let p = snugTop(point)
          let overlap = 0.055*falloff(p.y,at:hipHeight+0.078,radius:0.086)
          return [p.x*(1+overlap),p.y,(p.z+0.024)*(1+overlap)-0.024]
        }
      case "Shirt", "SidePanel", "Tank", "TankBinding", "Collar", "CollarEdge", "Placket": return snugTop
      case "Skort" where athlete.isWoman:
        return { straightSkort($0,hipHeight:hipHeight,athlete:athlete) }
      case "Skort": return snugSkort
      case "Shorts" where athlete == .tessa:
        // The tank covers this band through the torso's walking twist.
        // Add room at the inner thigh separately, below the tucked band.
        return { point in
          let p = snugShorts(point)
          let band = min(1,max(0,(p.y-hipHeight+0.043)/0.076))
          let tuck = band*band*(3-2*band)
          let inner = falloff(abs(p.x),at:0.041,radius:0.054)
          let leg = falloff(p.y,at:hipHeight-0.133,radius:0.074)
          let center = max(-0.116,min(0.116,p.x*2))
          let cuff = 0.038*falloff(p.y,at:hipHeight-0.169,radius:0.078)
          return [p.x*(1-0.13*tuck-0.14*inner*leg)+(p.x-center)*cuff,
                  p.y,(p.z+0.024)*(1-0.23*tuck+cuff)-0.024]
        }
      case "Shorts": return snugShorts
      default: return nil
      }
    }
    switch material.split(separator:"_").first {
    case "Jersey", "Crew", "Hem", "FlankPiping", "ShoulderPiping", "Sleeves", "Cuffs":
      return { snugTop(raulFabric($0)) }
    case "Arms": return raulTorso
    case "Legs": return { leg($0, forward:1, knee:0.52) }
    case "Head", "Neck", "Ears", "EarInset", "Helix": return raulFace
    case "MFFFFFF", "MC37D4E":
      return { $0.y > 0.63 && $0.y < 1.08 ? snugShorts($0) : hair($0,sara:false) }
    case "HairBase", "Waves", "Strands": return { hair($0, sara:false) }
    default: return nil
    }
  }

  private static func falloff(_ value: Float, at center: Float, radius: Float) -> Float {
    let x = max(0,1-abs(value-center)/radius)
    return x*x*(3-2*x)
  }

  private static func saraSkin(_ p: CourtPoint3D) -> CourtPoint3D {
    let collar = falloff(p.y,at:1.52,radius:0.035)*falloff(abs(p.x),at:0.073,radius:0.076)
    let shoulder = falloff(p.y,at:1.433,radius:0.070)*falloff(abs(p.x),at:0.178,radius:0.063)
    let delta = CourtPoint3D(p.x*0.037*shoulder,0,-0.0035*collar*falloff(p.z,at:-0.060,radius:0.086))
    let hip = falloff(p.y,at:0.850,radius:0.138)*falloff(abs(p.x),at:0.194,radius:0.100)
    let skirtClearance = p.x*0.211*hip
    return leg(p+delta-[skirtClearance,0,0],forward:-1,knee:0.531)
  }

  private static func leg(_ p: CourtPoint3D, forward: Float, knee: Float) -> CourtPoint3D {
    let front = forward*p.z
    let kneecap = falloff(p.y,at:knee,radius:0.069)*falloff(front,at:0.096,radius:0.091)
    let calf = falloff(p.y,at:knee-0.143,radius:0.116)*falloff(front,at:-0.028,radius:0.095)
    return p+[0,0,forward*(0.0072*kneecap-0.0054*calf)]
  }

  private static func saraFace(_ p: CourtPoint3D) -> CourtPoint3D {
    let cheek = falloff(p.y,at:1.645,radius:0.042)*falloff(abs(p.x),at:0.045,radius:0.044)
    let plane = falloff(p.z,at:-0.116,radius:0.074)
    return p+[0.035*p.x*cheek*plane,0,-0.0042*cheek*plane]
  }

  private static func raulFace(_ p: CourtPoint3D) -> CourtPoint3D {
    let cheek = falloff(p.y,at:1.712,radius:0.047)*falloff(abs(p.x),at:0.047,radius:0.037)
    let brow = falloff(p.y,at:1.748,radius:0.032)*falloff(abs(p.x),at:0.038,radius:0.036)
    let plane = falloff(p.z,at:0.087,radius:0.075)
    // Ease the cheek ridge into the eye socket so side light does not
    // produce a hard band across the lower orbital area.
    let lowerOrbit = falloff(p.y,at:1.684,radius:0.028)*falloff(abs(p.x),at:0.042,radius:0.040)
    return p+[p.x*0.045*cheek*plane,0,(0.0048*cheek+0.0027*brow-0.0058*lowerOrbit)*plane]
  }

  // Work in head space around the centre of Sara's scalp. Keep the
  // imported hair UVs, skin weights, fringe and the tie at the crown.
  private static func saraSweep(_ p: CourtPoint3D) -> CourtPoint3D {
    let radial = SIMD2(p.x,p.z+0.045)
    let radius = simd_length(radial)
    guard radius > 0.001, p.y < 1.79 else { return p }
    func ramp(_ value: Float, _ low: Float, _ high: Float) -> Float {
      let t = min(1,max(0,(value-low)/(high-low)))
      return t*t*(3-2*t)
    }
    let angle = atan2(p.x,radial.y)
    let side = abs(angle)
    let back = 1-ramp(side,1.05,1.67)
    guard back > 0 else { return p }
    // Curve the edge down behind the ear. Narrow the lowest strands
    // along the base of the skull as it turns inward toward the neck.
    let edge = 1.614+0.034*ramp(side,0.12,1.08)+0.050*ramp(side,1.03,1.58)
    let roots = 1-ramp(p.y-edge,0,0.051)
    let drop = (0.021+0.011*ramp(side,0.25,0.95)+0.0015*cos(13*angle))*roots*back
    let y = p.y-drop
    let taper = (0.014+0.007*ramp(side,0.4,1.1))*roots*back*(1-ramp(y,1.59,1.64))
    // Gather the projecting lower layers into the upsweep, keeping a
    // little strand volume above the close-fitting undercoat.
    let base = 0.092-0.015*ramp(side,0.62,1.52)
    let bundle = max(0,radius-base)
    let gather = bundle*back*(0.86-0.46*ramp(p.y,1.64,1.72))*(1-ramp(p.y,1.72,1.79))
    let r = radius-taper-gather
    let v = radial*(r/radius)
    return [v.x,y+0.24*gather,v.y-0.045]
  }

  private static func hair(_ p: CourtPoint3D, sara: Bool) -> CourtPoint3D {
    let crown = falloff(p.y,at:sara ? 1.85 : 1.88,radius:0.106)
    let shape = sara ? -0.016 : -0.010
    let sweep = sin(p.x*38+p.z*12)*0.004
    return p+[0,(Float(shape)+sweep)*crown,(sara ? 0.006 : -0.005)*crown]
  }

  private static func raulTorso(_ p: CourtPoint3D) -> CourtPoint3D {
    let shoulder = falloff(p.y,at:1.431,radius:0.106)*falloff(abs(p.x),at:0.211,radius:0.124)
    let waist = falloff(p.y,at:1.163,radius:0.139)
    return p+[p.x*(0.052*shoulder-0.068*waist),0,0]
  }

  private static func raulFabric(_ p: CourtPoint3D) -> CourtPoint3D {
    let front = falloff(p.z,at:0.103,radius:0.074)
    let waist = falloff(p.y,at:1.171,radius:0.124)
    let fold = sin((p.y-0.10*p.x)*57)+0.45*sin((p.y+0.25*p.x)*95)
    return raulTorso(p)+[0,0,fold*front*waist*0.0056]
  }

  private static func saraFabric(_ p: CourtPoint3D) -> CourtPoint3D {
    let waist = falloff(p.y,at:1.145,radius:0.129)
    let cloth = falloff(p.z,at:-0.087,radius:0.114)
    let fold = sin((p.y+0.14*p.x)*67)+0.44*sin((p.y-0.21*p.x)*97)
    return p+[0,0,-fold*cloth*waist*0.0068]
  }

  private static func saraSnugFabric(_ p: CourtPoint3D, hipHeight: Float) -> CourtPoint3D {
    if p.y < 1.0 { return straightSkort(p,hipHeight:hipHeight,athlete:.sara) }
    let fold = saraFabric(p)-p
    let top = snugTop(p)+fold*0.70
    // The lower shirt and the waistband share the atlas. Keep the narrow
    // tucked rows inside the waistband as the pelvis rolls under the torso.
    let band = falloff(max(p.y,1.028),at:1.028,radius:0.044)
    let radial = SIMD2<Float>(p.x/0.142,(p.z+0.020)/0.106)
    let inner = min(1,max(0,(1.00-simd_length(radial))/0.10))
    let edge = min(1,max(0,(p.y-1.012)/0.006))
    let tuck = band*inner*inner*(3-2*inner)*edge*edge*(3-2*edge)
    return top + SIMD3<Float>(p.x*0.06,-0.021,(p.z+0.020)*0.06)*tuck
  }

  static func straightSkort(_ p: CourtPoint3D, hipHeight: Float, athlete: AthleteModel) -> CourtPoint3D {
    // Fit each skirt relative to its own hip height.
    let y = p.y-(hipHeight-0.9145)
    let height = min(1,max(0,(1-y)/0.25))
    // Sara’s baked material also contains the shoes and socks.
    let aboveLiner = min(1,max(0,(y-0.641)/0.048))
    let drape = height*height*(3-2*height)*aboveLiner*aboveLiner*(3-2*aboveLiner)
    let radial = SIMD2(p.x,p.z+0.024)
    let envelope = SIMD2(Float(0.164)+0.061*drape,0.108+0.050*drape)
    let radius = simd_length(radial/envelope)
    let outerCloth = min(1,max(0,(radius-0.78)/0.18))
    let smooth = radius > 0.01 ? 1+(1/radius-1)*outerCloth*drape*0.62 : 1
    let sideEase = falloff(y,at:0.833,radius:0.085)*min(1,abs(p.x)/0.18)
    let sara = athlete == .sara
    let taper: Float = sara ? 0.255 : 0.224
    // A separate jersey overlaps the top rows of the roster’s skorts.
    let waist = sara ? 0 : min(1,max(0,(y-0.932)/0.077))
    let tuck = waist*waist*(3-2*waist)
    return [p.x*smooth*(1-taper*drape+0.055*sideEase)*(1-0.13*tuck),p.y,
            radial.y*smooth*(1-0.16*drape)*(1-0.27*tuck)-0.024]
  }

  private static func snugTop(_ p: CourtPoint3D) -> CourtPoint3D {
    let waist = falloff(p.y,at:1.13,radius:0.20)*falloff(abs(p.x),at:0.10,radius:0.13)
    return [p.x*(1-0.075*waist),p.y,p.z*(1-0.060*waist)]
  }

  private static func snugSkort(_ p: CourtPoint3D) -> CourtPoint3D {
    let hem = falloff(p.y,at:0.725,radius:0.22)
    let z = p.z+0.024
    return [p.x*(1-0.15*hem),p.y,z*(1-0.10*hem)-0.024]
  }

  private static func snugShorts(_ p: CourtPoint3D) -> CourtPoint3D {
    let cuff = falloff(p.y,at:0.755,radius:0.16)
    let center = p.x < 0 ? Float(-0.116) : 0.116
    let outside = falloff(abs(p.x),at:0.165,radius:0.126)
    return [p.x-(p.x-center)*0.19*cuff*outside,p.y,p.z*(1-0.058*cuff)]
  }
}
