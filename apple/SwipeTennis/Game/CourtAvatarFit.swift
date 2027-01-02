import RealityKit
import simd

/// Fit Court models in bind space, preserving the imported material slots
/// and skeleton. Sara also has local cloth UVs and separate facial controls.
@MainActor enum CourtAvatarFit {
  static func apply(_ model: ModelEntity, rig: UniversalRig) {
    guard let component = model.model else { return }
    var contents = component.mesh.contents
    var moved = 0
    contents.models = .init(contents.models.map { mesh in
      let parts = mesh.parts.map { original in
        var part = original
        if reshape(&part,using:rig.fitted) { moved += 1 }
        return part
      }
      return MeshResource.Model(id:mesh.id,parts:parts)
    })
    guard moved > 0 else { return }
    install(contents,on:model)
  }

  /// Reshape the cloned skin in bind space, before the jaw and eyes animate.
  static func personalize(_ model: ModelEntity, shape: PlayerFaceShape,
                          left: CourtPoint3D, right: CourtPoint3D) {
    guard let component = model.model else { return }
    let names = model.children.map(\.name).filter { $0 != "Rig" }
    // The women's heads are part of both shirt variants. Their "Skin"
    // part only contains the lower body.
    let skin = component.materials.indices.filter { index in
      let name: String
      if #available(iOS 18, *), let label = component.materials[index].name { name = label }
      else if names.indices.contains(index) { name = names[index] }
      else { return false }
      return ["Skin","TankSkin","CrewSkin"].contains(name)
    }
    guard !skin.isEmpty else { return }
    let eyes = (left+right)*0.5, spacing = simd_distance(left,right)
    var contents = component.mesh.contents
    contents.models = .init(contents.models.map { mesh in
      let parts = mesh.parts.map { original in
        guard skin.contains(original.materialIndex) else { return original }
        let tip = original.positions.lazy.filter { point in
          let down = eyes.y-point.y
          return abs(point.x-eyes.x) < spacing*0.16 && down > spacing*0.20 && down < spacing*0.84
        }.min { $0.z < $1.z }
        guard let tip, tip.z < eyes.z else { return original }
        var part = original
        _ = reshape(&part) { shape.fitted($0,eyes:eyes,spacing:spacing,tip:tip) }
        return part
      }
      return MeshResource.Model(id:mesh.id,parts:parts)
    })
    install(contents,on:model)
  }

  @discardableResult
  static func refine(_ model: ModelEntity, athlete: AthleteModel, personal: Bool = false, tourPortrait: Bool = true, shirt: TennisKit = .crew, speakingSara: Bool = false, headwear: KitProp = .plain, raulShowcase: Bool = false) -> ModelEntity {
    guard #available(iOS 18, *), let component = model.model else { return model }
    var contents = component.mesh.contents
    guard !contents.skeletons.isEmpty else { return model }
    let thigh = model.jointNames.firstIndex { $0.split(separator:"/").last == "thighR" }
    let hipHeight = thigh.map { model.jointTransforms[$0].translation.y } ?? 0.9145
    func bind(_ name: String) -> CourtPoint3D? {
      guard let i = model.jointNames.firstIndex(where:{ $0.split(separator:"/").last == Substring(name) }) else { return nil }
      return model.jointTransforms[i].translation
    }
    let arms = ["L","R"].compactMap { suffix -> (CourtPoint3D,CourtPoint3D)? in
      guard let shoulder = bind("upperArm"+suffix), let elbow = bind("forearm"+suffix) else { return nil }
      return (shoulder,elbow)
    }
    let limbs = ["L","R"].compactMap { side -> CourtLimbMap? in
      guard let shoulder = bind("upperArm"+side), let elbow = bind("forearm"+side),
            let wrist = bind("hand"+side), let knee = bind("shin"+side) else { return nil }
      return CourtLimbMap(shoulder:shoulder,elbow:elbow,wrist:wrist,knee:knee)
    }
    let legs = ["L","R"].compactMap { side -> CourtLowerLeg? in
      guard let knee = bind("shin"+side), let ankle = bind("foot"+side) else { return nil }
      return CourtLowerLeg(knee:knee,ankle:ankle,forward:athlete.avatar.forward)
    }
    let forearms: [SaraAthleticFit.Forearm] = athlete.usesFittedStance ? ["L","R"].compactMap { side in
      guard let wrist = bind("hand"+side), let elbow = bind("forearm"+side) else { return nil }
      return SaraAthleticFit.Forearm(elbow:elbow,wrist:wrist)
    } : []
    let digits = athlete.usesFittedStance ? SaraAthleticFit.digits(
      joints:model.jointNames.map { String($0.split(separator:"/").last ?? "") },
      translations:model.jointTransforms.map(\.translation)) : [:]
    let separates: CourtGarmentFit.AthleticSeparates? = {
      guard athlete.usesAthleticSeparates, let shoulder = bind("upperArmR"),
            let elbow = bind("forearmR"), let wrist = bind("handR"),
            let hip = bind("thighR"), let knee = bind("shinR"), let ankle = bind("footR") else { return nil }
      return .init(shoulder:shoulder,elbow:elbow,wrist:wrist,hip:hip,knee:knee,ankle:ankle)
    }()
    let cut = CourtGarmentFit.MensCut(athlete)
    let garments = !athlete.avatar.mensTourFit ? nil : MensGarments(
      fit:.init(athlete:athlete,hip:hipHeight))
    let panels = ShirtPanels(mensFit:garments?.fit,polo:shirt == .polo)
    let joints = contents.skeletons.first?.joints.map { String($0.name.split(separator:"/").last ?? "") } ?? []
    // CrewSkin and TankSkin share atlas coordinates but have different
    // vertex orders. Match only arm vertices, before any fitting or scaling.
    var bareArms = [SIMD2<Float>:CourtPoint3D]()
    if shirt != .sleeveless, athlete.isWoman, athlete != .sara, arms.count == 2,
       let tank = component.materials.firstIndex(where:{ $0.name == "TankSkin" }) {
      for mesh in contents.models {
        for part in mesh.parts where part.materialIndex == tank {
          guard let uv = part.textureCoordinates else { continue }
          for (key,p) in zip(uv,part.positions) where abs(p.x) > 0.15 && (1.15...1.42).contains(p.y) {
            bareArms[key] = p
          }
        }
      }
    }
    var changed = false
    // Raúl's dedicated fit already includes his facial landmarks.
    let portrait = tourPortrait && !personal && athlete != .raul ? TourPortrait(athlete) : nil
    let twist = ["twistL","twistR"].compactMap { joints.firstIndex(of:$0) }
    // Sara has both an accessory band and older cuff triangles in her
    // fabric atlas. Replace the latter only when both arm anchors exist.
    let nativeBands = forearms.count == 2 && twist.count == 2 && contents.models.contains { mesh in
      mesh.parts.contains { part in
        let slot = part.materialIndex
        return component.materials.indices.contains(slot) && component.materials[slot].name == "Wristband"
          && part.skeletonID != nil && part.positions.count > 0
      }
    }
    var socketSkin = [SocketTriangle]()
    contents.models = .init(contents.models.map { mesh in
      let parts = mesh.parts.map { original in
        let slot = original.materialIndex
        guard component.materials.indices.contains(slot),
              let material = component.materials[slot].name else { return original }
        // A new shirt gets a different cached mesh. The other cut is
        // invisible and its original points have already supplied bareArms.
        if athlete.avatar.surface == .tour,
           material == (shirt == .sleeveless ? "CrewSkin" : "TankSkin") {
          return original
        }
        if nativeBands, material == "Wristband" {
          var band = original
          _ = reshape(&band,using:{ forearms[$0.x < 0 ? 0 : 1].cuff($0) })
          let weights = band.positions.map { MeshJointInfluence(jointIndex:twist[$0.x < 0 ? 0 : 1],weight:1) }
          band.jointInfluences = .init(influences:.init(weights),influencesPerVertex:1)
          changed = true
          return band
        }
        if athlete == .raul, material.split(separator:"_").first == "Palms" {
          var palm = original
          if closeRaulPalm(&palm) { changed = true }
          return palm
        }
        if material == "Shorts", let shorts = garments?.shorts(original,joints:joints) {
          changed = true
          return shorts
        }
        if athlete != .sara, athlete != .raul,
           ["Collar","Placket","PoloButtons"].contains(material),
           let panel = panels.panel(original,material:material,joints:joints) {
          changed = true
          return panel
        }
        guard let fit = sculpt(athlete:athlete,material:material,hipHeight:hipHeight,personal:personal,lobbySara:speakingSara,showcase:raulShowcase && athlete == .raul) else {
          // Brows and lashes are separate from the skin on shared rigs.
          guard let portrait, portrait.includes(material) else { return original }
          var detail = original
          if reshape(&detail,using:portrait.fitted) { changed = true }
          return detail
        }
        var part = original
        // Project both sleeve variants before tailoring so the pattern stays
        // attached to the limb even as the silhouette or pose changes.
        if #available(iOS 27, *), athlete != .sara, limbs.count == 2,
           let source = material.split(separator:"_").first,
           ["Skin","TankSkin","CrewSkin","Arms","Legs"].contains(source) {
          let rightSide: Float = athlete == .raul ? -1 : 1
          part.textureCoordinates1 = .init(original.positions.map { p in
            limbs[p.x*rightSide > 0 ? 1 : 0].coordinates(p)
          })
          changed = true
        }
        if material == "CrewSkin", !bareArms.isEmpty, let uv = original.textureCoordinates,
           uv.count == original.positions.count {
          part.positions = .init(zip(uv,original.positions).map { key,p in
            guard abs(p.x) > 0.15, (1.15...1.42).contains(p.y), let exposed = bareArms[key] else { return p }
            let (socket,elbow) = arms[p.x < 0 ? 0 : 1]
            return CourtGarmentFit.womensBiceps(p,exposed:exposed,socket:socket,elbow:elbow)
          })
          changed = true
        }
        if athlete == .sara, material == "Fabric" || material == "SaraFabric" {
          // The garment, liner, socks and shoes share a plain ivory atlas
          // tile. Map it in bind space so the trim follows the skinned hem.
          part.textureCoordinates = .init(part.positions.map { point in
            SIMD2<Float>(0.125+0.20*point.x,0.010+0.15*point.y)
          })
          changed = true
        }
        if #available(iOS 27, *), athlete == .sara, material == "Skin" || material == "SaraSkin" {
          // The arms and legs reuse the same atlas tile. Carry their masks
          // through skinning without changing the original pigment UVs.
          part.textureCoordinates1 = .init(part.positions.map { p in
            // Sara's neck, legs and hands reuse the same pigment tile.
            // Mark the throat below the scalp so only it takes the jaw tint.
            if p.y > 1.51 && p.y < 1.624 && abs(p.x) < 0.10 {
              return SIMD2<Float>(0,-1-JawBlend.sara(SaraFaceFit.fitted(p)))
            }
            if p.y > 1.575 {
              // Keep the scalp UV registered to the skin through the head pose.
              let root = saraRootUV(p)
              // Leave the limb-mask channel zero over the lower face. Interpolating
              // across the head/neck boundary must not introduce an arm tint.
              return SIMD2<Float>(min(7,max(0,root.y+1)),5+root.x)
            }
            // Keep the entire hand on the arm palette, including the low
            // fingertips. Reserve values above 1 for a soft palm fill.
            let hand: Float = forearms.count == 2 && abs(p.x) > 0.385
              ? forearms[p.x < 0 ? 0 : 1].handCoverage(at:p) : 0
            let arm = max(hand,min(1,max(0,(abs(p.x)-0.15)/0.092))*min(1,max(0,(p.y-0.90)/0.10)))
            let leg = min(1,max(0,(0.95-p.y)/0.12))
            let elbow = falloff(abs(p.x),at:0.353,radius:0.094)*falloff(p.y,at:1.22,radius:0.11)
            let knee = falloff(p.y,at:0.531,radius:0.096)
            return SIMD2<Float>(arm-leg*(1-hand)+hand,arm*elbow+leg*knee*(1-hand))
          })
          changed = true
        }
        if athlete == .sara, material == "Skin" || material == "SaraSkin" || material.hasSuffix("Lips") {
          refineSaraFeatures(&part,lips:material.hasSuffix("Lips"))
        }
        // Only the shared roster heads need contour correction. Sara's
        // dedicated mesh already carries the natural cheek and jaw profile.
        let faceSkin = material == "TankSkin" || material == "CrewSkin"
        let contour = faceSkin && !personal ? CheekContour.profile(for:athlete) : nil
        let armPanel = !athlete.isWoman && athlete != .raul && arms.count == 2 &&
          ["Skin","CrewSkin","TankSkin","Tank","TankBinding","Shirt","SidePanel","Sleeves","SleeveEdge"].contains(material)
        let exposedArm = material == "TankSkin" || material == "CrewSkin"
        let biceps = armPanel && shirt != .sleeveless && (material == "CrewSkin" || material == "Skin")
        let lowerLeg = legs.count == 2 && (material == "Skin" || material == "SaraSkin" ||
          material.split(separator:"_").first == "Legs")
        if reshape(&part, using:{ p in
          if let contour, p.y > 1.55 { return contour.fitted(fit(p)) }
          if lowerLeg, p.y < 0.72 {
            let right = athlete == .raul ? p.x < 0 : p.x > 0
            return legs[right ? 1 : 0].fitted(fit(p))
          }
          guard armPanel, abs(p.x) > 0.134, p.y > 1.06 else { return fit(p) }
          let (socket,elbow) = arms[p.x < 0 ? 0 : 1]
          let fitted = fit(CourtGarmentFit.upperArm(p,socket:socket,elbow:elbow,cut:cut))
          let shoulder = exposedArm
            ? CourtGarmentFit.shoulderSurface(p,fitted:fitted,socket:socket,elbow:elbow,cut:cut)
            : fitted
          guard biceps else { return shoulder }
          return CourtGarmentFit.mensBiceps(p,fitted:shoulder,shortSleeve:material == "CrewSkin",
                                            socket:socket,elbow:elbow,cut:cut)
        }) { changed = true }
        // Use bind-space lengths from each imported wrist and finger chain.
        // Keep the separate tour panels and their original body silhouettes.
        let handPanel = athlete.usesTourPolish && (faceSkin || material == "Skin")
          && part.positions.contains { abs($0.x) > 0.385 }
        if handPanel || (athlete == .sara && (material == "Skin" || material == "SaraSkin")) {
          if athlete == .sara, let triangles = part.triangleIndices {
            let indices = Array(triangles)
            let loose = SaraAthleticFit.wristIslands(points:Array(original.positions),triangles:indices)
            if !loose.isEmpty {
              // All three corners of an island face belong to the same island.
              part.triangleIndices = .init(indices.filter { !loose.contains($0) })
              changed = true
            }
          }
          let weights = part.jointInfluences.map { Array($0.influences) } ?? []
          let stride = weights.count/max(1,part.positions.count)
          if reshape(&part,indexed:{ i,p in
            if p.y < 0.76 {
              if athlete == .sara { return SaraAthleticFit.leg(p) }
              return p
            }
            if abs(p.x) < 0.385 { return athlete == .sara ? SaraAthleticFit.upperBody(p) : p }
            guard forearms.count == 2 else { return p }
            var q = forearms[p.x < 0 ? 0 : 1].fitted(p)
            if abs(p.x) > 0.42 && p.y < 1.09 {
              for slot in (i*stride)..<((i+1)*stride) where weights[slot].weight > 0 {
                let influence = weights[slot]
                if let digit = digits[influence.jointIndex] {
                  q += digit.offset(p)*influence.weight
                }
              }
            }
            return q
          }) { changed = true }
          if forearms.count == 2, twist.count == 2, stride > 0 {
            var fitted = weights
            let fore = ["forearmL","forearmR"].map { joints.firstIndex(of:$0) }
            for (i,p) in original.positions.enumerated() where abs(p.x) > 0.39 && p.y < 1.20 {
              let side = p.x < 0 ? 0 : 1
              let share = forearms[side].twistShare(at:p)
              guard share > 0, let elbow = fore[side] else { continue }
              let row = (i*stride)..<((i+1)*stride)
              guard let source = row.first(where:{ weights[$0].jointIndex == elbow && weights[$0].weight > 0 }) else { continue }
              if let target = row.first(where:{ weights[$0].jointIndex == twist[side] }) {
                let amount = weights[source].weight*share
                fitted[source].weight -= amount
                fitted[target].weight += amount
              } else if let free = row.first(where:{ weights[$0].weight == 0 }) {
                let amount = weights[source].weight*share
                fitted[source].weight -= amount
                fitted[free] = .init(jointIndex:twist[side],weight:amount)
              }
            }
            part.jointInfluences = .init(influences:.init(fitted),influencesPerVertex:stride)
            changed = true
          }
        }
        // Soften the shading across the mouth corners without changing
        // expression weights or extending the cheek into the lips.
        if !personal, material == "TankSkin" || material == "CrewSkin",
           WomensCheekFit(athlete) != nil, let normals = part.normals {
          part.normals = .init(zip(part.positions,normals).map { p,n in
            let x = abs(p.x)
            guard x > 0.026, x < 0.074, p.y > 1.566, p.y < 1.635, p.z < -0.09 else { return n }
            let blend = falloff(x,at:0.039,radius:0.031)*falloff(p.y,at:1.598,radius:0.036)
              * smoothRamp(-p.z,0.09,0.13)*smoothRamp(x,0.026,0.035)*0.76
            let round = simd_normalize(CourtPoint3D(12*p.x,9*(p.y-1.623),-1))
            return simd_normalize(n*(1-blend)+round*blend)
          })
        }
        if let contour, let normals = part.normals {
          part.normals = .init(zip(part.positions,normals).map { p,n in
            p.y > 1.58 && p.y < 1.67 ? contour.normal(n,at:p) : n
          })
        }
        if athlete == .sara, material.hasSuffix("Skin") || material.hasSuffix("Eye") ||
           material.contains("LidMargin") || material.contains("Brows_9") {
          // Translate the row through the socket without re-tilting its
          // painted lid and cheek normals at the edge of the displacement.
          part.positions = .init(zip(part.positions,original.positions).map { fitted,bind in
            fitted+CourtPoint3D(0,saraSocketHeight(bind),0)
          })
        }
        // Apply the same continuous deformation to the eye and its margins
        // before projecting the iris and rebuilding the moving eyelid.
        if let portrait, portrait.includes(material), reshape(&part,using:portrait.fitted) {
          changed = true
        }
        if athlete == .sara, material == "Skin" || material == "SaraSkin", let normals = part.normals {
          part.normals = .init(zip(part.positions,normals).map { SaraFaceFit.normal(at:$0,normal:$1) })
        }
        if athlete == .raul, let name = material.split(separator:"_").first,
           name == "Head" || name == "Neck", let normals = part.normals {
          if #available(iOS 27, *) {
            // As on Sara, the negative range below -1 in UV1 carries
            // the shared jaw falloff rather than a texture coordinate.
            part.textureCoordinates1 = .init(part.positions.map(JawBlend.raul))
          }
          part.normals = .init(zip(part.positions,normals).map { p,n in
            let jaw = RaulExpression.jawNormal(at:p,normal:n)
            return RaulPortraitFit.napeNormal(p,jaw,blendSides:raulShowcase)
          })
          changed = true
        }
        if athlete.avatar.surface == .tour, !personal, faceSkin || material == "Skin", let normals = part.normals {
          part.normals = .init(zip(part.positions,normals).map { p,n in
            TourPortrait.surfaceNormal(at:p,normal:n,model:athlete)
          })
          changed = true
        }
        if athlete == .sara, material == "Eye" || material == "SaraEye" {
          // Sample a round iris in the fitted socket. The shipping mesh
          // has the equivalent UV projection for its original bind shape.
          part.textureCoordinates = .init(part.positions.map { p in
            let centerX: Float = p.x < 0 ? -0.0335 : 0.0335
            return SIMD2<Float>(0.125-4.9*(p.x-centerX),0.375+4.9*(p.y-1.6716))
          })
        }
        if armPanel,
           let rig = contents.skeletons.first(where:{ $0.id == part.skeletonID }) ?? contents.skeletons.first,
           let chest = rig.joints.firstIndex(where:{ $0.name.split(separator:"/").last == "chest" }) {
          steadyArmhole(&part,chest:chest)
        }
        if !athlete.isWoman, ["Shirt","Tank","SidePanel"].contains(material),
           let source = part.normals, source.count == part.positions.count {
          // Original normals retain two round highlights even where the
          // mesh is flat. Shade the jersey along the fitted chest arc.
          part.normals = .init(zip(part.positions,source).map { p,n in
            let mix = CourtGarmentFit.chestBlend(p)*0.94
            let arc = simd_normalize(CourtPoint3D(2.44*p.x,0.90*(p.y-1.373),-1))
            return simd_normalize(n*(1-mix)+arc*mix)
          })
        }
        let tankShoulder = athlete.isWoman && athlete.avatar.surface == .tour
          && arms.count == 2 && (faceSkin || material == "TankBinding")
        if armPanel || tankShoulder, let normals = part.normals, normals.count == part.positions.count {
          // Blend the split panel normals toward one rounded shoulder.
          // The centre travels down the humerus, so the cap transitions
          // into the arm without a circular highlight around the joint.
          part.normals = .init(zip(part.positions,normals).map { p,n in
            guard p.y > (biceps ? 1.20 : 1.27), abs(p.x) > 0.132 else { return n }
            let (socket,elbow) = arms[p.x < 0 ? 0 : 1]
            let axis = simd_normalize(elbow-socket)
            let d = p-socket
            let along = simd_dot(d,axis)
            let radial = d-axis*max(0,along)
            let weight = falloff(along,at:0.044,radius:0.145)
              * falloff(abs(p.x),at:abs(socket.x)+0.047,radius:0.116)
            guard weight > 0 || biceps, simd_length_squared(radial) > 0.0004 else { return n }
            let target = simd_normalize(radial)
            var blend = exposedArm
              ? smoothRamp(abs(p.x),abs(socket.x)-0.038,abs(socket.x)+0.024)
                * smoothRamp(along,-0.065,0.010) * (1-smoothRamp(along,0.112,0.180))
              : weight * 0.68
            // Carry the same shading across the split above the elbow.
            if biceps {
              let arm = smoothRamp(along,0.060,0.098)*(1-smoothRamp(along,0.182,0.235))
              blend = max(blend,arm)
            }
            if tankShoulder { blend *= 0.65 }
            return simd_normalize(n*(1-blend)+target*blend)
          })
        }
        if let separates {
          switch material {
          case "Skin":
            part.positions = .init(part.positions.map { $0.y < 0.9 ? separates.leg($0) : separates.arm($0) })
            changed = true
          case "Skort","Shorts","Liner":
            part.positions = .init(part.positions.map { separates.hem($0,skort:material == "Skort") })
            changed = true
          case "TankSkin","CrewSkin","Tank","TankBinding","Shirt","SidePanel","Sleeves","SleeveEdge":
            part.positions = .init(part.positions.map(separates.arm))
            changed = true
          default: break
          }
          if ["Tank","Shirt","SidePanel"].contains(material), let normals = part.normals {
            part.normals = .init(zip(part.positions,normals).map {
              CourtGarmentFit.womensShirtNormal(at:$0,original:$1,hip:hipHeight)
            })
          }
        }
        let dress = athlete == .sara && ["Fabric","SaraFabric","Piping","SaraPiping"].contains(material)
        if dress {
          if nativeBands, let triangles = part.triangleIndices {
            let points = Array(part.positions), indices = Array(triangles)
            var retained = [UInt32]()
            retained.reserveCapacity(indices.count)
            for j in stride(from:0,to:indices.count,by:3) {
              let face = indices[j...j+2]
              let cuff = face.allSatisfy { index in
                let point = points[Int(index)]
                return abs(point.x)>0.39 && (1.04...1.18).contains(point.y)
              }
              if !cuff { retained.append(contentsOf:face) }
            }
            if retained.count != indices.count { part.triangleIndices = .init(retained); changed = true }
          }
          if reshape(&part,using:SaraAthleticFit.upperBody) {
            if let normals = part.normals {
              part.normals = .init(zip(part.positions,normals).map {
                SaraAthleticFit.shirtNormal(at:$0,original:$1)
              })
            }
            changed = true
          }
        }
        if dress, material.hasSuffix("Fabric") {
          drapeSaraSleeves(&part,joints:joints,onCourt:!speakingSara)
        }
        if athlete.isWoman, dress || ["Tank","Shirt","SidePanel"].contains(material),
           let pelvis = joints.firstIndex(of:"pelvis") {
          anchorShirtHem(&part,hip:hipHeight,pelvis:pelvis,dress:dress)
        }
        garments?.drape(&part,material:material,arms:arms)
        if athlete.isWoman && material == "Shorts" {
          // Place compression folds relative to each player's hip, clear
          // of the waistband. UV1 retains the existing pockets and marks.
          part.textureCoordinates = .init(part.positions.map { [$0.x,$0.y-hipHeight+0.983] })
        }
        if athlete == .raul, material.hasPrefix("Jersey") || material == "Shorts" || material.hasPrefix("Shorts_") {
          // His native mesh faces +Z and has separate piping. Leave its
          // artwork in UV1, remapping only the metric fold coordinates.
          let offset: Float = material.hasPrefix("Shorts") ? 0.014 : 0
          part.textureCoordinates = .init(part.positions.map { [-$0.x,$0.y+offset] })
        }
        if material == "Skort", athlete.isWoman,
           let rig = contents.skeletons.first(where:{ $0.id == part.skeletonID }) ?? contents.skeletons.first,
           let pelvis = rig.joints.firstIndex(where:{ $0.name.split(separator:"/").last == "pelvis" }) {
          anchorWaistband(&part,hip:hipHeight,pelvis:pelvis)
        }
        if material == "Shorts", !athlete.usesRefinedCourtModel,
           let rig = contents.skeletons.first(where:{ $0.id == part.skeletonID }) ?? contents.skeletons.first {
          softenShortsRise(&part,hip:hipHeight)
          bindShorts(&part,joints:rig.joints.map { String($0.name.split(separator:"/").last ?? "") })
        }
        if athlete == .raul, refineRaulHair(&part,material:material) {
          changed = true
        }
        if athlete == .sara, material.contains("DetailBrows_9") {
          groomBrows(&part)
        }
        if athlete == .sara, material == "Hair" || material == "SaraHair",
           groomSaraHair(&part,covered:headwear != .plain) { changed = true }
        if speakingSara && (material.hasSuffix("Lips") || material.contains("LipSeam")),
           let rig = contents.skeletons.first(where:{ $0.id == part.skeletonID }) ?? contents.skeletons.first,
           bindSaraSpeech(&part,seam:material.contains("LipSeam"),
                          joints:rig.joints.map { String($0.name.split(separator:"/").last ?? "") }) {
          changed = true
          return part
        }
        if athlete == .sara, material.contains("LidMargin_5") || material.contains("LidMargin_6") || material.contains("LipSeam") || material.hasSuffix("Lips"),
           let rig = contents.skeletons.first(where:{ $0.id == part.skeletonID }) ?? contents.skeletons.first,
           bindExpression(&part, material:material, joints:rig.joints.map { String($0.name.split(separator:"/").last ?? "") }) {
          changed = true
        }
        if athlete == .sara, material == "Skin" || material == "SaraSkin" {
          socketSkin += socketTriangles(part)
        }
        return part
      }
      if athlete == .sara, headwear == .plain,
         let hair = parts.first(where:{ part in
           let slot = part.materialIndex
           guard component.materials.indices.contains(slot) else { return false }
           let name = component.materials[slot].name
           return name == "Hair" || name == "SaraHair"
         }),
         let rig = contents.skeletons.first(where:{ $0.id == hair.skeletonID }),
         let head = rig.joints.firstIndex(where:{ $0.name.split(separator:"/").last == "head" }) {
        let fibres = saraFrontStrands(hair,head:head)
        changed = true
        return MeshResource.Model(id:mesh.id,parts:parts+[fibres])
      }
      return MeshResource.Model(id:mesh.id,parts:parts)
    })
    if !socketSkin.isEmpty, let rig = contents.skeletons.first,
       let skin = component.materials.firstIndex(where:{ ["Skin","SaraSkin"].contains($0.name ?? "") }),
       let lash = component.materials.firstIndex(where:{ $0.name?.contains("LidMargin_5") == true }) {
      let joints = rig.joints.map { String($0.name.split(separator:"/").last ?? "") }
      contents.models = .init(contents.models.map { mesh in
        var parts = Array(mesh.parts)
        for part in mesh.parts {
          let name = component.materials[part.materialIndex].name ?? ""
          if name.contains("LidMargin") {
            parts += saraLids(part,upper:name.contains("LidMargin_5"),skin:skin,lash:lash,
                              joints:joints,socket:socketSkin)
          }
        }
        return MeshResource.Model(id:mesh.id,parts:parts)
      })
    }
    let stock = tourPortrait && !personal
    let layout = CurlDynamics.Layout(athlete)
    let slots = component.materials.map { $0.name ?? "" }
    if stock && layout.count > 0 {
      // Some older runtimes keep the imported joint table. Rebuild with
      // the original guides if extra joints cannot be installed.
      var moving = contents
      if fitHair(&moving,athlete:athlete,stock:true,headwear:headwear,labels:slots,joints:joints,layout:layout),
         let fitted = curlModel(moving,from:model,layout:layout) { return fitted }
    }
    if fitHair(&contents,athlete:athlete,stock:stock,headwear:headwear,labels:slots,joints:joints) {
      changed = true
    }
    if changed {
      let labels = raulShowcase && athlete == .raul
        ? portraitKit(&contents,labels:component.materials.map { $0.name ?? "" },joints:joints) : []
      install(contents,on:model,adding:labels)
    }
    return model
  }

  // Imported material names are read-only. Carry the new names with
  // each clone even when a hair material is appended to the rig later.
  struct PortraitSlots: Component {
    let names: [Int:String]
  }

  /// Refine each stock Raúl rig once, before it is animated. The
  /// cached Avatar Select template and the shared equipment stay intact.
  @available(iOS 18, *)
  static func raulGarments(_ model: ModelEntity, supportJoints: Bool, signing: Bool) -> MeshResource? {
    guard let component = model.model else { return nil }
    let extra = model.components[PortraitSlots.self]?.names
    var contents = component.mesh.contents
    let joints = contents.skeletons.first?.joints.map { String($0.name.split(separator:"/").last ?? "") } ?? []
    let names = model.jointNames.map { String($0.split(separator:"/").last ?? "") }
    let transforms = model.jointTransforms
    let bind = joints.compactMap { name -> CourtPoint3D? in
      guard let i = names.firstIndex(of:name), transforms.indices.contains(i) else { return nil }
      return transforms[i].translation
    }
    // Append siblings so all imported joint indices, face controls and
    // inverse bind matrices remain valid. The hand weights use the original wrist joints.
    guard contents.skeletons.count == 1, var skeleton = contents.skeletons.first,
          bind.count == joints.count else { return nil }
    var hinges = [(upper:Int,lower:Int,support:Int)]()
    for side in ["R","L"] where supportJoints {
      guard let upper = joints.firstIndex(of:"upperArm"+side),
            let lower = joints.firstIndex(of:"forearm"+side) else { return nil }
      var helper = skeleton.joints[lower]
      helper.name = String(helper.name.dropLast("forearmR".count))+"elbow"+side
      hinges.append((upper,lower,skeleton.joints.count))
      skeleton.joints.append(helper)
    }
    contents.skeletons = .init([skeleton])
    func fitArms(_ part: inout MeshResource.Part, right: Int, left: Int) {
      guard let skin = part.jointInfluences, part.positions.count > 0 else { return }
      var weights = Array(skin.influences)
      let stride = weights.count/part.positions.count
      guard stride >= 2 else { return }
      for (i,p) in part.positions.enumerated() {
        // The imported distal rings mix the hand and forearm equally.
        // Keep skin covered by the cuff on the same bone as the terry.
        if p.y < 1.10 {
          let fore = p.x < 0 ? right : left
          for j in 0..<stride {
            weights[i*stride+j] = .init(jointIndex:fore,weight:j == 0 ? 1 : 0)
          }
          continue
        }
        guard supportJoints else { continue }
        let w = RaulPortraitFit.elbowSupport(p.y)
        guard w > 0 else { continue }
        let hinge = hinges[p.x < 0 ? 0 : 1]
        let bone = p.y > 1.25 ? hinge.upper : hinge.lower
        weights[i*stride] = .init(jointIndex:hinge.support,weight:w)
        weights[i*stride+1] = .init(jointIndex:bone,weight:1-w)
        for j in 2..<stride { weights[i*stride+j] = .init(jointIndex:bone,weight:0) }
      }
      part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:stride)
    }

    func surface(_ shape: RaulLobbyHands, _ source: MeshResource.Part) -> MeshResource.Part {
      let uv = source.textureCoordinates.flatMap { Array($0).first } ?? SIMD2<Float>(0.451,0.214)
      var mesh = MeshResource.Part(id:source.id,materialIndex:source.materialIndex)
      mesh.skeletonID = source.skeletonID
      mesh.positions = .init(shape.vertices.map(\.point))
      mesh.normals = .init(shape.vertices.map(\.normal))
      mesh.triangleIndices = .init(shape.indices)
      mesh.textureCoordinates = .init(Array(repeating:uv,count:shape.vertices.count))
      if #available(iOS 27, *) {
        // Preserve UV0 as the fallback atlas sample. UV1 carries the
        // bind height for skin shading through every finger pose.
        mesh.textureCoordinates1 = .init(shape.vertices.map { [$0.point.x,$0.point.y] })
      }
      // Match the four-weight layout of the imported skinned parts.
      // Zero-weight slots must never pull the cuff into the hand joint.
      var weights = [MeshJointInfluence]()
      for v in shape.vertices {
        weights.append(.init(jointIndex:v.joint,weight:1-v.blend))
        weights.append(.init(jointIndex:v.next,weight:v.blend))
        weights.append(.init(jointIndex:0,weight:0))
        weights.append(.init(jointIndex:0,weight:0))
      }
      mesh.jointInfluences = .init(influences:.init(weights),influencesPerVertex:4)
      return mesh
    }
    guard let palm = RaulLobbyHands.fingers(joints:joints,bind:bind,gripping:false),
          let grip = RaulLobbyHands.fingers(joints:joints,bind:bind,gripping:true,signing:signing),
          let bands = RaulLobbyHands.bands(joints:joints,bind:bind),
          let left = joints.firstIndex(of:"handL"), let right = joints.firstIndex(of:"handR"),
          let foreL = joints.firstIndex(of:"forearmL"), let foreR = joints.firstIndex(of:"forearmR") else { return nil }
    let leftWrist = RaulLobbyHands.Wrist(elbow:bind[foreL],hand:bind[left])
    let rightWrist = RaulLobbyHands.Wrist(elbow:bind[foreR],hand:bind[right])
    var replaced = Set<String>()
    contents.models = .init(contents.models.compactMap { mesh in
      let parts = mesh.parts.compactMap { original -> MeshResource.Part? in
        let index = original.materialIndex
        guard component.materials.indices.contains(index),
              let label = extra?[index] ?? component.materials[index].name else { return original }
        var part = original
        switch label.split(separator:"_").first {
        case "M202433":
          if let racket = joints.firstIndex(of:"racket"), bind.indices.contains(racket),
             let indices = original.triangleIndices {
            let cap = RaulLobbyHands.endCap(Array(original.positions),origin:bind[racket])
            if !cap.isEmpty { part.triangleIndices = .init(Array(indices)+cap) }
          }
        case "Arms","Legs":
          let arm = label.hasPrefix("Arms")
          if reshape(&part,using:arm ? RaulPortraitFit.lobbyElbow : RaulPortraitFit.lobbyQuad),
             let normals = part.normals, let triangles = part.triangleIndices {
            if arm { fitArms(&part,right:foreR,left:foreL) }
            if !arm { part.positions = .init(RaulPortraitFit.lobbyThighSections(Array(part.positions))) }
            _ = reshape(&part) { p in
              let q = RaulPortraitFit.lobbyLimb(p,arm:arm)
              guard arm else { return q }
              let upper = RaulPortraitFit.sleeve(q,upperWeight:1,skin:true)
              return (p.x < 0 ? rightWrist : leftWrist).forearm(upper)
            }
            part.normals = .init(RaulPortraitFit.lobbyNormals(Array(part.positions),Array(normals),
                                                            triangles:Array(triangles),arm:arm))
          }
        case "Wristbands":
          replaced.insert("Wristbands")
          return surface(bands,original)
        case "Fingers":
          replaced.insert("Fingers")
          return surface(grip,original)
        case "Palms":
          replaced.insert("Palms")
          return surface(palm,original)
        case "Thumbs":
          // Both thumbs now share edges with the corresponding palm.
          return nil
        case "Jersey","Cuffs":
          // The torso and sleeve share one material and overlap at the
          // armpit. Use skin weights to leave the torso completely alone.
          guard let skin = part.jointInfluences, part.positions.count > 0,
                let l = joints.firstIndex(of:"upperArmL"), let r = joints.firstIndex(of:"upperArmR") else {
            _ = reshape(&part,using:RaulPortraitFit.lobbyShirt)
            break
          }
          let weights = Array(skin.influences)
          let stride = weights.count/part.positions.count
          let binding = label.hasPrefix("Cuffs")
          _ = reshape(&part,indexed:{ i,p in
            let q = RaulPortraitFit.lobbyShirt(p)
            guard q.y > 1.24 else { return q }
            let joint = q.x < 0 ? r : l
            for k in (i*stride)..<(i*stride+stride) where weights[k].jointIndex == joint {
              return RaulPortraitFit.sleeve(q,upperWeight:weights[k].weight,binding:binding)
            }
            return q
          })
        case "FlankPiping","Hem","Crew":
          _ = reshape(&part,using:RaulPortraitFit.lobbyShirt)
        case "Shorts","ShortsTrim","MFFFFFF","MC37D4E":
          // Match kits share atlas slots with the racket and shoes.
          // lobbyTrunks leaves all vertices outside the shorts intact.
          _ = reshape(&part,using:RaulPortraitFit.lobbyTrunks)
        default: break
        }
        return part
      }
      return parts.isEmpty ? nil : MeshResource.Model(id:mesh.id,parts:parts)
    })
    guard replaced.count == 3 else { return nil }
    let models = Set(contents.models.map(\.id))
    contents.instances = .init(contents.instances.filter { models.contains($0.model) })
    return try? MeshResource.generate(from:contents)
  }

  /// The import shares materials across shorts, footwear, hair and racket.
  /// Split only the triangles in the shorts region, retaining skin weights.
  @available(iOS 18, *)
  private static func portraitKit(_ contents: inout MeshResource.Contents, labels: [String],
                                  joints: [String]) -> [String] {
    var additions = [String]()
    var collarAdded = false
    func slot(_ name: String) -> Int {
      if let i = additions.firstIndex(of:name) { return labels.count+i }
      additions.append(name)
      return labels.count+additions.count-1
    }
    contents.models = .init(contents.models.map { mesh in
      var parts = [MeshResource.Part]()
      for original in mesh.parts {
        guard labels.indices.contains(original.materialIndex) else { parts.append(original); continue }
        let name = labels[original.materialIndex].split(separator:"_").first
        if name == "Crew", !collarAdded, let chest = joints.firstIndex(of:"chest") {
          let cut = RaulPortraitFit.Collar()
          var collar = MeshResource.Part(id:original.id+"-polo",materialIndex:original.materialIndex)
          collar.skeletonID = original.skeletonID
          collar.positions = .init(cut.points)
          collar.normals = .init(cut.normals)
          collar.textureCoordinates = .init(cut.uv)
          if #available(iOS 27, *) { collar.textureCoordinates1 = .init(cut.uv) }
          collar.triangleIndices = .init(cut.indices)
          let weights = Array(repeating:MeshJointInfluence(jointIndex:chest,weight:1),count:cut.points.count)
          collar.jointInfluences = .init(influences:.init(weights),influencesPerVertex:1)
          parts.append(collar)
          collarAdded = true
        }
        guard name == "MFFFFFF" || name == "MC37D4E", let indices = original.triangleIndices else {
          parts.append(original)
          continue
        }
        let inside = original.positions.map(RaulPortraitFit.isShorts)
        let triangles = Array(indices)
        var keep = [UInt32](), selected = [UInt32]()
        for i in stride(from:0,to:triangles.count,by:3) {
          let face = triangles[i...i+2]
          if face.allSatisfy({ inside[Int($0)] }) { selected += face }
          else { keep += face }
        }
        guard !selected.isEmpty else { parts.append(original); continue }
        if !keep.isEmpty {
          var other = original
          other.triangleIndices = .init(keep)
          parts.append(other)
        }
        let index = slot(name == "MFFFFFF" ? "Shorts" : "ShortsTrim")
        var shorts = MeshResource.Part(id:original.id+"-shorts",materialIndex:index)
        shorts.skeletonID = original.skeletonID
        shorts.jointInfluences = original.jointInfluences
        shorts.positions = original.positions
        if let normals = original.normals, name == "MFFFFFF" {
          shorts.normals = .init(zip(original.positions,normals).map(RaulPortraitFit.shortsNormal))
        } else { shorts.normals = original.normals }
        shorts.triangleIndices = .init(selected)
        shorts.textureCoordinates = .init(original.positions.map { [-$0.x,$0.y+0.014] })
        if #available(iOS 27, *) { shorts.textureCoordinates1 = original.textureCoordinates1 }
        parts.append(shorts)
      }
      return MeshResource.Model(id:mesh.id,parts:parts)
    })
    return additions
  }

  /// MFFFFFF is shared by the hair, shoes, socks and shorts. Replace only
  /// triangles on the scalp and keep the original rig if the asset changes.
  @available(iOS 18, *)
  static func fitRaulHair(_ model: ModelEntity, material: CustomMaterial, showcase: Bool) {
    guard var component = model.model else { return }
    var contents = component.mesh.contents
    let labels = component.materials.map { $0.name?.split(separator:"_").first }
    guard contents.skeletons.count == 1, let rig = contents.skeletons.first,
          let head = rig.joints.firstIndex(where:{ $0.name.split(separator:"/").last == "head" }),
          let slot = labels.firstIndex(of:"Head"),
          let face = contents.models.flatMap({ $0.parts }).first(where:{ $0.materialIndex == slot }),
          let uv = face.textureCoordinates,
          let hair = RaulHair.make(points:Array(face.positions),uv:Array(uv),showcase:showcase) else { return }
    var cap = MeshResource.Part(id:face.id+"-swept-hair",materialIndex:component.materials.count)
    cap.skeletonID = face.skeletonID
    cap.positions = .init(hair.vertices.map(\.point))
    cap.normals = .init(hair.vertices.map(\.normal))
    cap.textureCoordinates = .init(hair.vertices.map(\.uv))
    cap.triangleIndices = .init(hair.indices)
    let weights = Array(repeating:MeshJointInfluence(jointIndex:head,weight:1),count:hair.vertices.count)
    cap.jointInfluences = .init(influences:.init(weights),influencesPerVertex:1)
    var removed = 0
    let models = contents.models.compactMap { mesh -> MeshResource.Model? in
      var parts = [MeshResource.Part]()
      for var part in mesh.parts {
        let index = part.materialIndex
        if part.id == face.id && index == slot { parts.append(cap) }
        guard labels.indices.contains(index), labels[index] == "MFFFFFF",
              let indices = part.triangleIndices else { parts.append(part); continue }
        let triangles = Array(indices)
        let scalp = part.positions.map { $0.y > 1.58 }
        var keep = [UInt32]()
        for i in stride(from:0,to:triangles.count,by:3) {
          if scalp[Int(triangles[i])] { removed += 1 }
          else { keep += [triangles[i],triangles[i+1],triangles[i+2]] }
        }
        if !keep.isEmpty {
          part.triangleIndices = .init(keep)
          parts.append(part)
        }
      }
      return parts.isEmpty ? nil : MeshResource.Model(id:mesh.id,parts:parts)
    }
    guard removed > 0 else { return }
    contents.models = .init(models)
    let ids = Set(contents.models.map(\.id))
    contents.instances = .init(contents.instances.filter { ids.contains($0.model) })
    guard let fitted = try? MeshResource.generate(from:contents) else { return }
    let original = component, names = model.jointNames, rest = model.jointTransforms
    component.mesh = fitted
    component.materials.append(material)
    model.model = component
    if model.jointNames != names { model.model = original }
    model.jointTransforms = rest
  }

  /// Add independent head-relative controls to Raúl's cached model once.
  /// His native joints are siblings under the root, all in model space.
  /// Reusing the head bind prevents a seam when he turns or looks down.
  @available(iOS 18, *)
  static func bindRaulFace(_ model: ModelEntity) {
    guard var component = model.model else { return }
    var contents = component.mesh.contents
    guard contents.skeletons.count == 1, var skeleton = contents.skeletons.first,
          let head = skeleton.joints.firstIndex(where:{ $0.name.split(separator:"/").last == "head" }),
          let slot = component.materials.firstIndex(where:{ $0.name?.split(separator:"_").first == "Head" })
    else { return }
    let original = component
    let names = model.jointNames
    let rest = model.jointTransforms
    let controls = RaulExpression.Control.allCases
    let headJoint = skeleton.joints[head]
    var indices: [RaulExpression.Control:Int] = [:]
    for control in controls {
      var joint = headJoint
      joint.name = String(headJoint.name.dropLast(4))+control.rawValue
      indices[control] = skeleton.joints.count
      skeleton.joints.append(joint)
    }
    contents.skeletons = .init([skeleton])
    var attached = Set<RaulExpression.Control>()
    contents.models = .init(contents.models.map { mesh in
      let parts = mesh.parts.map { original -> MeshResource.Part in
        guard original.materialIndex == slot, let uv = original.textureCoordinates,
              uv.count == original.positions.count, original.jointInfluences != nil else { return original }
        var part = original
        var weights = [MeshJointInfluence]()
        weights.reserveCapacity(4*uv.count)
        for t in uv {
          // RealityKit may expose the imported V coordinate either way.
          // The head is entirely inside the first 800 rows of the atlas.
          let pixel = SIMD2(t.x*1536,min(t.y,1-t.y)*3584)
          let influences = RaulExpression.weights(at:pixel)
          var support: Float = 1
          for (control,weight) in influences {
            guard let index = indices[control] else { continue }
            attached.insert(control)
            weights.append(.init(jointIndex:index,weight:weight))
            support -= weight
          }
          weights.append(.init(jointIndex:head,weight:support))
          while !weights.count.isMultiple(of:4) { weights.append(.init(jointIndex:head,weight:0)) }
        }
        part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:4)
        return part
      }
      return MeshResource.Model(id:mesh.id,parts:parts)
    })
    guard attached.count == controls.count,
          let fitted = try? MeshResource.generate(from:contents) else { return }
    component.mesh = fitted
    model.model = component
    // Retain every existing body transform. If the runtime cannot extend
    // the loaded skeleton, keep the fitted mesh and the surface animation.
    var transforms = [Transform]()
    guard let anchor = names.firstIndex(where:{ $0.split(separator:"/").last == "head" }),
          model.jointNames.count == names.count+controls.count else {
      model.model = original
      model.jointTransforms = rest
      return
    }
    for name in model.jointNames {
      if let i = names.firstIndex(of:name) { transforms.append(rest[i]) }
      else if let leaf = name.split(separator:"/").last,
              RaulExpression.Control(rawValue:String(leaf)) != nil { transforms.append(rest[anchor]) }
      else {
        model.model = original
        model.jointTransforms = rest
        return
      }
    }
    model.jointTransforms = transforms
  }

  /// Replace only complete fitted grooms. Missing charts, joints or slots
  /// leave the original skinned parts intact, including the original tail.
  @available(iOS 18, *)
  private static func fitHair(_ contents: inout MeshResource.Contents, athlete: AthleteModel, stock: Bool,
                              headwear: KitProp, labels: [String], joints: [String],
                              layout: CurlDynamics.Layout? = nil) -> Bool {
    guard !athlete.usesRefinedCourtModel,
          let head = joints.firstIndex(of:"head"), let tie = joints.firstIndex(of:"tailBase"),
          let slot = labels.firstIndex(of:"GroomBase") else { return false }
    let parts = contents.models.flatMap { $0.parts }
    guard let scalp = parts.first(where:{ $0.materialIndex == slot }),
          let uv = scalp.textureCoordinates,
          let hair = TourHair(athlete,points:Array(scalp.positions),uv:Array(uv),stock:stock) else { return false }
    let bones = Dictionary(uniqueKeysWithValues:joints.enumerated().compactMap { i,key in
      key.hasPrefix("groom") || key == "tailTip" || key == "head" ? (key,i) : nil
    })
    var surfaces = ["GroomBase":hair.foundation(), "GroomStrands":hair.sweep()]
    if labels.contains("LooseFringe"), headwear == .plain, athlete != .ellis, athlete != .tomas {
      surfaces["LooseFringe"] = hair.fringe()
    }
    if labels.contains("LooseLayers") { surfaces["LooseLayers"] = hair.nape() }
    if let pony = labels.firstIndex(of:"PonyCore") {
      guard let part = parts.first(where:{ $0.materialIndex == pony }),
            let chart = part.textureCoordinates,
            let tail = hair.pony(points:Array(part.positions),uv:Array(chart)) else { return false }
      surfaces["PonyCore"] = tail
    }
    let band: TourHair.Band?
    if headwear != .plain, let slot = labels.firstIndex(of:"Headband"),
       let strip = parts.first(where:{ $0.materialIndex == slot }) {
      band = TourHair.Band(Array(strip.positions))
    } else { band = nil }
    if let layout {
      guard contents.skeletons.count == 1, var rig = contents.skeletons.first,
            let tip = bones["tailTip"], rig.joints.count == joints.count else { return false }
      for i in 0..<layout.count {
        // Siblings inherit the source's bind matrix. Keep imported
        // indices stable for the racket, face, clothing and hands.
        var joint = rig.joints[i < layout.crown ? head : tip]
        let base = joint.name.split(separator:"/").last!
        joint.name = String(joint.name.dropLast(base.count))+CurlDynamics.Layout.name(i)
        rig.joints.append(joint)
      }
      contents.skeletons = .init([rig])
    }
    var replacements = [Int:MeshResource.Part]()
    for (name,surface) in surfaces where !surface.vertices.isEmpty {
      guard let index = labels.firstIndex(of:name),
            let source = parts.first(where:{ $0.materialIndex == index }) else { return false }
      var part = MeshResource.Part(id:source.id+"-tour-hair",materialIndex:index)
      part.skeletonID = source.skeletonID
      if let band, name != "PonyCore" {
        part.positions = .init(surface.vertices.map { band.tuck($0.point) })
      } else { part.positions = .init(surface.vertices.map(\.point)) }
      part.normals = .init(surface.vertices.map(\.normal))
      part.textureCoordinates = .init(surface.vertices.map(\.uv))
      part.triangleIndices = .init(surface.indices)
      var weights = [MeshJointInfluence]()
      weights.reserveCapacity(surface.vertices.count*2)
      let anchor = name == "PonyCore" ? tie : head
      for v in surface.vertices {
        guard let guide = bones[v.bone] else { return false }
        weights.append(.init(jointIndex:anchor,weight:1-v.weight))
        weights.append(.init(jointIndex:guide,weight:v.weight))
      }
      if let layout {
        for section in surface.sections {
          guard section.guide < layout.count else { return false }
          for i in section.range {
            let v = surface.vertices[i]
            // Compress the band zone and leave the tie and hair roots fixed.
            let clearance: Float = name == "PonyCore" || band == nil ? 1 :
              min(1,max(0,(v.point.y-1.747)/0.026))
            let amount = v.weight*clearance
            weights[2*i] = .init(jointIndex:anchor,weight:1-amount)
            weights[2*i+1] = .init(jointIndex:joints.count+section.guide,weight:amount)
          }
        }
      }
      part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:2)
      replacements[index] = part
    }
    // The new sweep carries the old undercoat and flyaways in a single
    // layer. Keep Zuri's three-strand plaits and every elastic and bow.
    let retired = ["HairlineFibres","LockBody","SweepFibres","GroomStrands"]
    contents.models = .init(contents.models.compactMap { mesh -> MeshResource.Model? in
      let fitted = mesh.parts.compactMap { original -> MeshResource.Part? in
        let index = original.materialIndex
        if let part = replacements.removeValue(forKey:index) { return part }
        guard labels.indices.contains(index) else { return original }
        let name = labels[index]
        if retired.contains(name) || surfaces[name] != nil { return nil }
        return original
      }
      return fitted.isEmpty ? nil : MeshResource.Model(id:mesh.id,parts:fitted)
    })
    let models = Set(contents.models.map(\.id))
    contents.instances = .init(contents.instances.filter { models.contains($0.model) })
    return true
  }

  @available(iOS 18, *)
  private static func curlModel(_ contents: MeshResource.Contents, from model: ModelEntity,
                                layout: CurlDynamics.Layout) -> ModelEntity? {
    guard let original = model.model, let mesh = try? MeshResource.generate(from:contents) else { return nil }
    // A loaded USD entity can retain its old pose table when only its
    // mesh changes. Create the template with the extended rig in place.
    let result = ModelEntity(mesh:mesh,materials:original.materials)
    let names = model.jointNames, rest = model.jointTransforms
    guard rest.count == names.count, result.jointNames.count == names.count+layout.count else { return nil }
    var bind = Dictionary(uniqueKeysWithValues:zip(names,rest))
    for i in 0..<layout.count {
      let source = i < layout.crown ? "head" : "tailTip"
      guard let path = names.first(where:{ $0.split(separator:"/").last == Substring(source) }) else { return nil }
      bind[String(path.dropLast(source.count))+CurlDynamics.Layout.name(i)] = bind[path]
    }
    let transforms = result.jointNames.compactMap { bind[$0] }
    guard transforms.count == result.jointNames.count else { return nil }
    result.name = model.name
    result.transform = model.transform
    result.jointTransforms = transforms
    return result
  }

  private static func install(_ contents: MeshResource.Contents, on model: ModelEntity, adding labels: [String] = []) {
    guard var component = model.model, let fitted = try? MeshResource.generate(from:contents) else { return }
    let original = component
    let joints = model.jointNames
    let transforms = model.jointTransforms
    component.mesh = fitted
    for _ in labels { component.materials.append(PhysicallyBasedMaterial()) }
    model.model = component
    guard model.jointNames == joints else {
      model.model = original
      return
    }
    model.jointTransforms = transforms
    if !labels.isEmpty {
      let pairs = labels.enumerated().map { (original.materials.count+$0.offset,$0.element) }
      model.components.set(PortraitSlots(names:Dictionary(uniqueKeysWithValues:pairs)))
    }
  }

  private struct SocketVertex {
    let p, n: CourtPoint3D
    let uv: SIMD2<Float>
  }

  private struct SocketTriangle {
    let a, b, c: SocketVertex
  }

  @available(iOS 18, *)
  private static func socketTriangles(_ part: MeshResource.Part) -> [SocketTriangle] {
    guard let indices = part.triangleIndices, let normal = part.normals, let texture = part.textureCoordinates
    else { return [] }
    let p = Array(part.positions), n = Array(normal), uv = Array(texture), triangles = Array(indices)
    var result = [SocketTriangle]()
    func vertex(_ i: Int) -> SocketVertex { .init(p:p[i],n:n[i],uv:uv[i]) }
    for i in stride(from:0,to:triangles.count,by:3) {
      let a = Int(triangles[i]), b = Int(triangles[i+1]), c = Int(triangles[i+2])
      guard (1.651...1.690).contains(p[a].y), (0.008...0.063).contains(abs(p[a].x)), p[a].z < -0.092 else { continue }
      result.append(.init(a:vertex(a),b:vertex(b),c:vertex(c)))
    }
    return result
  }

  // Locate the visible face surface directly under each outer lid row.
  // Interpolate the same depth, normals and skin texels as its triangle.
  private static func socketSurface(at p: CourtPoint3D, in triangles: [SocketTriangle]) -> SocketVertex? {
    var front: SocketVertex?
    for t in triangles {
      let a = t.a.p, ab = t.b.p-a, ac = t.c.p-a
      let d = ab.x*ac.y-ac.x*ab.y
      guard abs(d) > 1e-10 else { continue }
      let r = p-a
      let u = (r.x*ac.y-ac.x*r.y)/d, v = (ab.x*r.y-r.x*ab.y)/d
      guard u >= 0, v >= 0, u+v <= 1 else { continue }
      let z = a.z+ab.z*u+ac.z*v
      guard z < (front?.p.z ?? .infinity) else { continue }
      let w = 1-u-v
      front = .init(p:[p.x,p.y,z],n:t.a.n*w+t.b.n*u+t.c.n*v,uv:t.a.uv*w+t.b.uv*u+t.c.uv*v)
    }
    return front
  }

  // Build the lid fold out from the imported lash root, using the face
  // atlas for its skin. The upper fold travels with the lash during a blink.
  @available(iOS 18, *)
  private static func saraLids(_ margin: MeshResource.Part, upper: Bool, skin: Int, lash: Int,
                               joints: [String], socket: [SocketTriangle]) -> [MeshResource.Part] {
    guard let head = joints.firstIndex(of:"head") else { return [] }
    let source = Array(margin.positions)
    let direction: Float = upper ? 1 : -1
    var body = [CourtPoint3D](), normals = [CourtPoint3D](), texture = [SIMD2<Float>]()
    var triangles = [UInt32](), weights = [MeshJointInfluence]()
    var hairs = [CourtPoint3D](), hairNormals = [CourtPoint3D](), hairIndices = [UInt32]()
    var hairWeights = [MeshJointInfluence]()
    for sign: Float in [-1,1] {
      let side = source.filter { $0.x*sign > 0 }
      guard let joint = joints.firstIndex(of:sign < 0 ? "lidBottomL" : "lidBottomR"),
            let first = side.map({ abs($0.x) }).min(), let last = side.map({ abs($0.x) }).max()
      else { return [] }
      var rim = [CourtPoint3D]()
      var follicles = [Int]()
      func lashNoise(_ column: Float) -> Float {
        let seed = sin(column*37.23+sign)*938.17
        return seed-floor(seed)
      }
      let start = UInt32(body.count)
      for column in 0...64 {
        let u = Float(column)/64
        let x = first+(last-first)*u
        var center = CourtPoint3D.zero
        var total: Float = 0
        for p in side {
          let weight = falloff(abs(p.x),at:x,radius:0.00115)
          center += p*weight
          total += weight
        }
        guard total > 0 else { return [] }
        center /= total
        center.x = sign*x
        let taper = 0.12+0.88*sin(.pi*u)
        let height = (upper ? Float(0.0030) : 0.00235)*taper
        let outer = center+CourtPoint3D(0,direction*(height-0.00065*taper),0)
        let face = socketSurface(at:outer,in:socket)
        func profile(_ v: Float) -> CourtPoint3D {
          let y = direction*(height*v-0.00065*taper)
          let rolled = center.z-taper*(0.00076+0.00049*sin(.pi*v))
          let seated = (face?.p.z ?? center.z)+0.00018
          return [center.x,center.y+y,rolled+(seated-rolled)*smoothRamp(v,0.27,1)]
        }
        for row in 0...4 {
          let v = Float(row)/4
          // The round free edge overlaps the white. The outer row
          // ends under the socket skin to avoid a second outline.
          let point = profile(v)
          body.append(point)
          let normal = simd_normalize(CourtPoint3D(sign*(0.22+0.47*u),direction*(-0.30+0.44*v),-1))
          let blend = smoothRamp(v,0.12,0.96)
          normals.append(simd_normalize(normal*(1-blend)+(face?.n ?? normal)*blend))
          let uv = SIMD2<Float>(0.25-2.64*point.x,0.832+2.35*(point.y-1.668))
          texture.append(uv*(1-blend)+(face?.uv ?? uv)*blend)
          // The existing head mesh covers the closing socket. Fold the
          // whole upper trim with the lash to avoid stretching a skin card.
          let follow: Float = upper ? 1 : 0
          weights.append(.init(jointIndex:joint,weight:follow))
          weights.append(.init(jointIndex:head,weight:1-follow))
        }
        if column > 0 {
          let base = start+UInt32(column-1)*5
          for row: UInt32 in 0..<4 {
            let j = base+row
            if sign*direction > 0 { triangles += [j,j+1,j+5,j+1,j+6,j+5] }
            else { triangles += [j,j+5,j+1,j+1,j+5,j+6] }
          }
        }
        rim.append(profile(upper ? 0.10 : 0.38)+CourtPoint3D(0,0,-0.00018))
        if u > (upper ? 0.10 : 0.35), u < 0.98, lashNoise(Float(column)) > (upper ? 0.15 : 0.64) {
          follicles.append(column)
        }
      }
      // Keep each established lash and insert one along the same rim
      // before the next follicle. End the last pair inside the outer corner.
      for (index,column) in follicles.enumerated() {
        let next = index+1 < follicles.count ? Float(follicles[index+1]) : min(Float(column+1),0.98*64)
        let start = Float(column), half = (start+next)*0.5
        var stations = [start,half]
        if !upper {
          // Retain both existing roots and split alternate half intervals.
          stations.append(index.isMultiple(of:2) ? (start+half)*0.5 : (half+next)*0.5)
        }
        for station in stations {
          let step = Int(station)
          let root = rim[step]+(rim[step+1]-rim[step])*(station-Float(step))
          let u = station/64
          let noise = lashNoise(station)
          let size = (upper ? Float(0.0035) : 0.00205)*(0.45+0.55*sin(.pi*u*0.78))*(0.66+0.44*noise)
          // The outer upper lashes fan into small groups. Carry their
          // shafts forward of the convex lid so their tips show in portrait.
          let fan = upper ? smoothRamp(u,0.30,0.85) : 0
          let phase = 2*Float.pi*(7.4*u+0.14*sin(21*u))
          let plume = fan*pow(max(0,cos(phase)),2)
          let along = (u-0.23)*0.94+0.28*sin(station*1.93+sign)+fan*(0.23-0.23*sin(phase))
          let forward = 0.65+0.20*noise+(upper ? 0.16+0.28*fan : 0)
          let delta = CourtPoint3D(sign*along*size,direction*size,-size*forward)
          let mid = root+delta*0.49+CourtPoint3D(0,-direction*size*0.16,-size*0.24)
          let curl = upper ? size*(0.10+0.17*fan+0.24*plume) : 0
          let tip = root+delta+CourtPoint3D(sign*0.32*curl,curl,0.42*curl)
          let turn = mid+(tip-mid)*0.56+CourtPoint3D(0,-0.18*curl,-0.48*curl)
          let width: Float = upper ? 0.00019+0.00008*fan+0.00010*plume : 0.000105
          let edge = CourtPoint3D(width,0,0)
          let middleEdge = edge*(upper ? 0.76+0.07*fan : 0.70)
          let tipEdge = edge*(upper ? 0.36+0.05*plume : 0.31)
          let j = UInt32(hairs.count)
          hairs += [root-edge,root+edge,mid-middleEdge,mid+middleEdge,turn-tipEdge,turn+tipEdge,tip]
          let tris = [j,j+1,j+2,j+1,j+3,j+2,j+2,j+3,j+4,j+3,j+5,j+4,j+4,j+5,j+6]
          hairIndices += upper ? Array(tris.reversed()) : tris
          for _ in 0..<7 {
            hairNormals.append([0,0,-1])
            hairWeights.append(.init(jointIndex:upper ? joint : head,weight:1))
          }
        }
      }
    }
    var lid = MeshResource.Part(id:margin.id+"-fold",materialIndex:skin)
    lid.skeletonID = margin.skeletonID
    lid.positions = .init(body)
    lid.normals = .init(normals)
    lid.textureCoordinates = .init(texture)
    if #available(iOS 27, *) { lid.textureCoordinates1 = .init(Array(repeating:.zero,count:body.count)) }
    lid.triangleIndices = .init(triangles)
    lid.jointInfluences = .init(influences:.init(weights),influencesPerVertex:2)
    var lashes = MeshResource.Part(id:margin.id+"-lashes",materialIndex:lash)
    lashes.skeletonID = margin.skeletonID
    lashes.positions = .init(hairs)
    lashes.normals = .init(hairNormals)
    lashes.textureCoordinates = .init(Array(repeating:.zero,count:hairs.count))
    lashes.triangleIndices = .init(hairIndices)
    lashes.jointInfluences = .init(influences:.init(hairWeights),influencesPerVertex:1)
    return [lid,lashes]
  }

  // Several rows of the imported lip and chin mesh double back across
  // the centre, inverting triangles and their normals. Atlas U still runs
  // in order, so restore spacing there before applying the facial fit.
  private static func refineSaraFeatures(_ part: inout MeshResource.Part, lips: Bool) {
    guard let texture = part.textureCoordinates, let source = part.normals,
          texture.count == part.positions.count, source.count == part.positions.count else { return }
    var points = Array(part.positions)
    var normals = Array(source)
    // Each face-atlas row follows a horizontal section of the muzzle.
    // Sample beyond the pinched philtral columns to recover its broad arc
    // and the slope into the underside of the nose at that same height.
    var muzzleRows = [Float:SIMD3<Float>]()
    if !lips {
      for (i,uv) in texture.enumerated() {
        let p = points[i], x = abs(p.x)
        guard (1.609...1.627).contains(p.y), p.z < -0.125,
              x > 0.007, x < 0.012, abs(uv.x-0.25) < 0.045 else { continue }
        let n = normals[i].z > 0 ? -normals[i] : normals[i]
        muzzleRows[uv.y,default:.zero] += [p.z-12*x*x,n.y/max(0.35,-n.z),1]
      }
    }
    for (i,uv) in texture.enumerated() {
      let p = points[i]
      // The raised lid strip and the face underneath have discontinuous
      // normals, especially at the two pointed ends. Blend both toward
      // the same curved socket without moving skin across the eye patch.
      if !lips, p.z < -0.095, p.y > 1.663, p.y < 1.686 {
        let x = abs(p.x)
        let span = falloff(max(0,abs(x-0.0335)-0.016),at:0,radius:0.008)
        let height = falloff(max(0,abs(p.y-1.674)-0.004),at:0,radius:0.007)
        let blend = span*height
        if blend > 0 {
          let offset = (x-0.032)/0.023
          let slope = 0.27 + 0.38*offset*offset
          let down = min(0.16,max(-0.55,(1.672-p.y)*56))
          let socket = simd_normalize(CourtPoint3D(p.x < 0 ? -slope : slope,down,-1))
          let weight = blend*(0.82-0.23*falloff(x,at:0.0335,radius:0.015))
          normals[i] = simd_normalize(normals[i]*(1-weight)+socket*weight)
        }
        continue
      }
      if !lips {
        normals[i] = SaraFaceFit.mouthNormal(at:p,normal:normals[i])
      }
      if let row = muzzleRows[uv.y], p.z < -0.125, abs(uv.x-0.25) < 0.042 {
        let x = abs(p.x)
        let taper = (1-smoothRamp(x,0.0055,0.012))*smoothRamp(p.y,1.609,1.615)
          * (1-smoothRamp(p.y,1.622,1.626))
        let arc = row.x/row.z+12*x*x
        // Keep a shallow paired ridge above the two peaks of Cupid's bow.
        let column = falloff(x,at:0.0044,radius:0.0036)
        points[i].z += (arc-0.00027*column-points[i].z)*0.88*taper
        let surface = simd_normalize(CourtPoint3D(24*p.x,row.y/row.z,-1))
        let blend = 0.92*taper
        normals[i] = simd_normalize(normals[i]*(1-blend)+surface*blend)
      }
      if lips {
        // The rolled edge of the imported lip turns away from the key light.
        // Match the adjacent muzzle normal as we approach the outer margin.
        let x = min(1,abs(uv.x-0.375)/0.115)
        // Match the fade in saraLips so a dark rim cannot outline the bow.
        let distance = (x-0.245)/0.20
        let top = 0.083+0.010*exp(-distance*distance)-0.005*(1-smoothRamp(x,0,0.21))
        let height = max(0.006,(uv.y > 0.118 ? top : 0.104)*(1-pow(x,1.58)))
        let edge = smoothRamp(abs(uv.y-0.118)/height,0.30,0.94)
        let roll = min(1,max(-1,(uv.y-0.151)/0.032))
        let face = simd_normalize(CourtPoint3D(p.x*18,-0.05+0.12*roll,-1))
        let outward = normals[i].z > 0 ? -normals[i] : normals[i]
        let blend = 0.30+0.64*edge+0.18*(1-edge)*(1-smoothRamp(uv.y,0.055,0.115))
        normals[i] = simd_normalize(outward*(1-blend)+face*blend)
      }
      guard lips || (p.y >= 1.565 && p.y < 1.621 && p.z < -0.108) else { continue }
      let u = (lips ? Float(0.375) : Float(0.25))-uv.x
      let radius: Float = lips ? 0.036 : 0.024
      guard abs(u) < radius else { continue }
      let amount = falloff(max(0,abs(u)-0.010),at:0,radius:radius-0.010)
      let x = u*(lips ? 0.15 : 0.30)
      points[i].x += (x-p.x)*amount
      // The bottom ring faces down. The lip and front chin face -Z.
      let inverted = p.y < 1.566 ? normals[i].y > 0 : normals[i].z > 0
      if inverted { normals[i] = -normals[i] }
    }
    part.positions = .init(points)
    part.normals = .init(normals)
  }

  @available(iOS 18, *)
  private static func drapeSaraSleeves(_ part: inout MeshResource.Part, joints: [String], onCourt: Bool) {
    guard let skin = part.jointInfluences, let triangles = part.triangleIndices,
          skin.influences.count == 4*part.positions.count,
          let chest = joints.firstIndex(of:"chest") else { return }
    func panel(_ side: String) -> [Int] {
      [chest]+["clav","deltoid","upperArm"].compactMap { joints.firstIndex(of:$0+side) }
    }
    let left = panel("L"), right = panel("R")
    guard left.count == 4, right.count == 4 else { return }
    let points = Array(part.positions)
    var skinning = Array(skin.influences)
    var original = [SIMD4<Float>](repeating:.zero,count:points.count)
    for (i,p) in points.enumerated() where p.y > 1.21 && abs(p.x) > 0.05 {
      let bones = p.x > 0 ? right : left
      var row = SIMD4<Float>.zero
      for slot in (4*i)..<(4*i+4) where skinning[slot].weight > 0 {
        guard let k = bones.firstIndex(of:skinning[slot].jointIndex) else { row = .zero; break }
        row[k] += skinning[slot].weight
      }
      if abs(row.sum()-1) < 0.001 { original[i] = row }
    }
    let fitted = CourtGarmentFit.saraSleeveWeights(points,triangles:Array(triangles),original:original,onCourt:onCourt)
    for i in points.indices where fitted[i] != original[i] {
      let bones = points[i].x > 0 ? right : left
      for k in 0..<4 {
        skinning[4*i+k].jointIndex = bones[k]
        skinning[4*i+k].weight = fitted[i][k]
      }
    }
    part.jointInfluences = .init(influences:.init(skinning),influencesPerVertex:4)
  }

  // The lower armhole was almost entirely bound to the swinging arm.
  // Transfer a small share to the ribcage across all three sewn surfaces.
  @available(iOS 18, *)
  private static func steadyArmhole(_ part: inout MeshResource.Part, chest: Int) {
    guard let skin = part.jointInfluences, part.positions.count > 0 else { return }
    var weights = Array(skin.influences)
    guard !weights.isEmpty, weights.count.isMultiple(of:part.positions.count) else { return }
    let stride = weights.count/part.positions.count
    for (i,p) in part.positions.enumerated() {
      // Use one continuous attachment across the jersey, sleeve and
      // exposed shoulder. Leave the cuff free to follow the upper arm.
      let lower = 0.36*falloff(p.y,at:1.322,radius:0.095)*falloff(abs(p.x),at:0.188,radius:0.069)
      let cap = 0.22*falloff(p.y,at:1.442,radius:0.112)*falloff(abs(p.x),at:0.184,radius:0.086)
      let blend = lower + cap
      guard blend > 0.001 else { continue }
      let row = (i*stride)..<((i+1)*stride)
      let existing = row.first { weights[$0].jointIndex == chest }
      guard let anchor = existing ?? row.min(by:{ weights[$0].weight < weights[$1].weight }) else { continue }
      let share = weights[anchor].weight
      guard existing != nil || share < 0.012 else { continue }
      for slot in row { weights[slot].weight *= 1-blend }
      weights[anchor].jointIndex = chest
      weights[anchor].weight = share*(1-blend)+blend
    }
    part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:stride)
  }

  // Match the motion of the skirt yoke below the waist, fading back
  // to the original torso weights across the lower ribs.
  @available(iOS 18, *)
  private static func anchorShirtHem(_ part: inout MeshResource.Part, hip: Float, pelvis: Int, dress: Bool) {
    guard let skin = part.jointInfluences, part.positions.count > 0 else { return }
    var weights = Array(skin.influences)
    let count = weights.count/part.positions.count
    guard count > 0, weights.count == count*part.positions.count else { return }
    for (i,p) in part.positions.enumerated() where p.y < hip+0.19 {
      let range = i*count..<(i+1)*count
      var t = smoothRamp(p.y-hip,0.080,0.19)
      if dress {
        // The bodice and skirt use different joints. Join only the outer
        // waist rows and release the pleats back to their cloth guides.
        guard p.y > hip-0.015, abs(p.x) < 0.225,
              p.x*p.x+2*(p.z+0.021)*(p.z+0.021) > 0.114*0.114 else { continue }
        t = max(t,1-smoothRamp(p.y-hip,-0.015,0.060))
      }
      var anchor = range.first(where:{ weights[$0].jointIndex == pelvis })
        ?? range.first(where:{ weights[$0].weight == 0 })
      if dress, anchor == nil, count > 1 {
        // All four slots can be occupied by nearby skirt guides.
        // Transfer the weakest share before assigning the pelvis.
        let byWeight = range.sorted { weights[$0].weight < weights[$1].weight }
        let share = weights[byWeight[0]].weight
        weights[byWeight[1]].weight += share
        weights[byWeight[0]].weight = 0
        anchor = byWeight[0]
      }
      guard let slot = anchor else { continue }
      for j in range { weights[j].weight *= t }
      weights[slot].jointIndex = pelvis
      weights[slot].weight += 1-t
    }
    part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:count)
  }

  @available(iOS 18, *)
  private static func anchorWaistband(_ part: inout MeshResource.Part, hip: Float, pelvis: Int) {
    guard let skin = part.jointInfluences, part.positions.count > 0 else { return }
    var weights = Array(skin.influences)
    guard !weights.isEmpty, weights.count.isMultiple(of:part.positions.count) else { return }
    let stride = weights.count/part.positions.count
    for (i,p) in part.positions.enumerated() where p.y > hip+0.022 {
      let row = (i*stride)..<((i+1)*stride)
      guard let anchor = row.first(where:{ weights[$0].jointIndex == pelvis }) else { continue }
      let t = min(1,(p.y-hip-0.022)/0.055)
      let blend = t*t*(3-2*t)
      for slot in row { weights[slot].weight *= 1-blend }
      weights[anchor].weight += blend
    }
    part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:stride)
  }

  // On the inside of each panel the UV seam fans out from the fly
  // to the cuff. Shade across that diagonal as one curved surface,
  // keeping the folded lip and the underside of the saddle intact.
  @available(iOS 18, *)
  private static func softenShortsRise(_ part: inout MeshResource.Part, hip: Float) {
    guard let source = part.normals, source.count == part.positions.count else { return }
    part.normals = .init(zip(part.positions,source).map { p,n in
      let drop = hip-p.y
      guard drop > 0, p.z < -0.07 else { return n }
      let a = min(1,max(0,(drop-0.044)/0.17))
      let center = (p.x < 0 ? Float(-0.119) : Float(0.119))*a*a*(3-2*a)
      let side = (p.x-center)/0.108
      let arc = simd_normalize(CourtPoint3D(side,-0.08*a,-1))
      let front = min(1,(-p.z-0.07)/0.061)
      let inside = min(1,max(0,(0.17-abs(p.x))/0.077))
      let lip = min(1,max(0,(0.232-drop)/0.030))
      let blend = front*inside*lip*0.74
      return simd_normalize(n*(1-blend)+arc*blend)
    })
  }

  // The hem pivots share the thigh origins. Using them lets the shorts
  // swing with the leg without inheriting the full rotation of the knee.
  @available(iOS 18, *)
  private static func bindShorts(_ part: inout MeshResource.Part, joints: [String]) {
    guard let skin = part.jointInfluences, part.positions.count > 0,
          let pelvis = joints.firstIndex(of:"pelvis"),
          let left = joints.firstIndex(of:"thighL"), let right = joints.firstIndex(of:"thighR"),
          let hemL = joints.firstIndex(of:"hemL"), let hemR = joints.firstIndex(of:"hemR") else { return }
    var weights = Array(skin.influences)
    guard !weights.isEmpty, weights.count.isMultiple(of:part.positions.count) else { return }
    let stride = weights.count/part.positions.count
    for (vertex,p) in part.positions.enumerated() {
      let row = (vertex*stride)..<((vertex+1)*stride)
      for i in row {
        if weights[i].jointIndex == left { weights[i].jointIndex = hemL }
        else if weights[i].jointIndex == right { weights[i].jointIndex = hemR }
      }
      guard let anchor = row.first(where:{ weights[$0].jointIndex == pelvis }) else { continue }
      // Start the swing higher on the outside seam. Keep the shared
      // front and back rise centered and the waistband entirely fixed.
      let follow = 1-weights[anchor].weight
      guard follow > 0.001, follow < 0.999 else { continue }
      let outside = min(1,abs(p.x)/0.16)
      let extra = (1-follow)*outside*min(0.47,2.5*follow)
      weights[anchor].weight -= extra
      for i in row where weights[i].jointIndex == hemL || weights[i].jointIndex == hemR {
        weights[i].weight *= 1+extra/follow
      }
    }
    part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:stride)
  }

  // The two lip surfaces meet at the same height, so a Y cutoff attaches
  // the lower rim to the upper lip. Follow connected triangles instead.
  @available(iOS 18, *)
  private static func bindSaraSpeech(_ part: inout MeshResource.Part, seam: Bool, joints: [String]) -> Bool {
    guard let head = joints.firstIndex(of:"head"), let jaw = joints.firstIndex(of:"jaw"),
          let left = joints.firstIndex(of:"lipCornerL"), let right = joints.firstIndex(of:"lipCornerR")
    else { return false }
    var weights = [MeshJointInfluence]()
    func bind(_ x: Float, lower: Bool) {
      let corner = smoothRamp(abs(x),0.003,0.0215)
      weights.append(.init(jointIndex:lower ? jaw : head,weight:1-corner))
      weights.append(.init(jointIndex:x < 0 ? left : right,weight:corner))
    }
    if seam {
      // Span the gap with a matte inner surface. Both borders have
      // the same weights as the corresponding lip, even on rounded vowels.
      var strip = MeshResource.Part(id:part.id,materialIndex:part.materialIndex)
      strip.skeletonID = part.skeletonID
      var points = [CourtPoint3D](), triangles = [UInt32]()
      for i in 0...48 {
        let u = Float(i-24)/24
        let x = 0.0225*u
        let y = 1.60575+0.00035*sin(abs(u)*3.14)
        let z = -0.1405+0.0105*u*u
        for lower in [false,true] {
          let point = SaraFaceFit.fitted([x,y+(lower ? -0.00036 : 0.00036),z])
          points.append(point)
          bind(point.x,lower:lower)
        }
        if i > 0 {
          let k = UInt32(2*i)
          triangles += [k-2,k,k-1,k-1,k,k+1]
        }
      }
      strip.positions = .init(points)
      strip.normals = .init(Array(repeating:CourtPoint3D(0,0,-1),count:points.count))
      strip.textureCoordinates = .init(Array(repeating:.zero,count:points.count))
      strip.triangleIndices = .init(triangles)
      part = strip
    } else {
      let points = Array(part.positions)
      guard let indices = part.triangleIndices, indices.count.isMultiple(of:3),
            let bottom = points.indices.min(by:{ points[$0].y < points[$1].y }) else { return false }
      let triangles = Array(indices).map(Int.init)
      var neighbors = [[Int]](repeating:[],count:points.count)
      for i in stride(from:0,to:triangles.count,by:3) {
        let a = triangles[i], b = triangles[i+1], c = triangles[i+2]
        neighbors[a].append(b)
        neighbors[b].append(c)
        neighbors[c].append(a)
      }
      var lower = Set<Int>(), pending = [bottom]
      while let i = pending.popLast() {
        if lower.insert(i).inserted { pending += neighbors[i] }
      }
      guard lower.count == points.count/2 else { return false }
      for i in points.indices { bind(points[i].x,lower:lower.contains(i)) }
    }
    part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:2)
    return true
  }

  // Sara's imported lips and lash margins share their skinning with the
  // cheeks and eye whites. Use the spare facial joints for independent
  // articulation, leaving all other materials and the skeleton intact.
  @available(iOS 18, *)
  private static func bindExpression(_ part: inout MeshResource.Part, material: String, joints: [String]) -> Bool {
    let lash = material.contains("LidMargin_5")
    let lowerRim = material.contains("LidMargin_6")
    let seam = material.contains("LipSeam")
    guard let source = part.jointInfluences?.influences, part.positions.count > 0,
          let left = joints.firstIndex(of:"lidBottomL"), let right = joints.firstIndex(of:"lidBottomR"),
          let jaw = joints.firstIndex(of:"jaw"), let line = joints.firstIndex(of:"upperLip"),
          let head = joints.firstIndex(of:"head") else { return false }
    let points = Array(part.positions)
    var weights = Array(source)
    guard !weights.isEmpty, weights.count.isMultiple(of:points.count) else { return false }
    let stride = weights.count/points.count
    for i in weights.indices {
      let joint = weights[i].jointIndex
      guard joints.indices.contains(joint) else { return false }
      if lowerRim {
        // The lower strip already follows the edge of the socket in bind
        // space. Scaling it with the white buries it inside the cheek.
        if joints[joint] == "lidTopL" || joints[joint] == "lidTopR" { weights[i].jointIndex = head }
      } else if lash {
        if joints[joint] == "lidTopL" { weights[i].jointIndex = left }
        if joints[joint] == "lidTopR" { weights[i].jointIndex = right }
      } else if joints[joint] == "head" {
        if seam { weights[i].jointIndex = line }
        else if points[i/stride].y < 1.6056 { weights[i].jointIndex = jaw }
      }
    }
    if !lash && !lowerRim {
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
    reshape(&part,indexed:{ _,point in fit(point) })
  }

  private static func reshape(_ part: inout MeshResource.Part,
                              indexed fit: (Int,CourtPoint3D) -> CourtPoint3D) -> Bool {
    let positions = Array(part.positions)
    let fitted = positions.indices.map { fit($0,positions[$0]) }
    guard positions != fitted else { return false }
    if let original = part.normals, original.count == positions.count {
      let normals = Array(original)
      var adjusted = normals
      for i in positions.indices where positions[i] != fitted[i] {
        let p = positions[i], f = fitted[i], n = normals[i]
        let dx = fit(i,p+[0.001,0,0])-f
        let dy = fit(i,p+[0,0.001,0])-f
        let dz = fit(i,p+[0,0,0.001])-f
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
                             hipHeight: Float, personal: Bool, lobbySara: Bool, showcase: Bool = false) -> ((CourtPoint3D) -> CourtPoint3D)? {
    if athlete == .sara {
      switch material {
      case "Skin", "SaraSkin": return { CourtGarmentFit.hipVolume(SaraFaceFit.fitted(saraSkin(thighFit($0,hipHeight:hipHeight))),hip:hipHeight) }
      case "Hair", "SaraHair": return { saraSweep(saraCrown(hair($0, sara:true))) }
      case "DetailBrows_9", "SaraDetailBrows_9":
        return { p in
          let arch = falloff(abs(p.x),at:0.036,radius:0.023)
          let inner = falloff(abs(p.x),at:0.015,radius:0.019)
          return SaraFaceFit.fitted(p)+[0,-0.0023*arch-0.0007*inner,0.0012*arch]
        }
      case "Fabric", "SaraFabric", "Piping", "SaraPiping":
        return { saraSnugFabric($0,hipHeight:hipHeight,lobby:lobbySara) }
      case "Eye", "SaraEye": return SaraFaceFit.fitted
      case "Lips", "SaraLips": return SaraFaceFit.lipSurface
      case "DetailLidMargin_6", "SaraDetailLidMargin_6":
        return { p in
          // Seat the rounded margin just below the aperture. Retain the
          // authored taper and let the ends sink into the skin.
          let span = falloff(abs(p.x),at:0.0335,radius:0.018)
          return SaraFaceFit.fitted(p)+[0,-0.00018*span,0.00016-0.00030*span]
        }
      case _ where material.hasPrefix("Detail") || material.hasPrefix("SaraDetail"): return SaraFaceFit.fitted
      default: return nil
      }
    }
    if [.ellis,.remy,.tomas,.finn].contains(athlete),
       ["GroomBase","GroomStrands","HairlineFibres","SweepFibres","LockBody",
        "LooseLayers","LooseFringe","HairRoots"].contains(material) {
      return { p in
        // Preserve the hairline and headband. Shape the outer layers as
        // a group so that the fibres stay on the underlying cap.
        let crown = max(0,p.y-1.719)
        let lift = min(1,crown/0.105)
        switch athlete {
        case .ellis:
          let side = min(1,max(0,(abs(p.x)-0.058)/0.044))
          return [p.x*(1-0.13*side),p.y-0.29*crown,p.z+0.007*lift]
        case .remy:
          let sweep = lift*lift
          return [p.x+0.024*sweep,p.y+crown*(-0.045+1.21*p.x),p.z-0.006*sweep]
        case .tomas:
          return [p.x*(1-0.068*lift),p.y+0.105*crown,p.z+0.035*lift*lift]
        default:
          return [p.x-0.013*lift,p.y-0.09*crown,p.z+0.011*lift]
        }
      }
    }
    if athlete != .raul {
      switch material {
      case "Liner" where athlete.isWoman:
        // The lining sits inside the outer shell, with its own leg weights.
        // Applying the skirt's extra hip volume here can cover the hem logo.
        return { thighFit($0,hipHeight:hipHeight) }
      case "Skin" where athlete == .tessa:
        return { thighFit($0,hipHeight:hipHeight) }
      case "Skin" where athlete.isWoman:
        return { CourtGarmentFit.hipVolume(thighFit($0,hipHeight:hipHeight),hip:hipHeight) }
      case "Skin":
        let face = personal ? nil : CourtFaceFit.profile(for:athlete)
        return { p in
          if p.y > 1.57 { return face?.fitted(p) ?? p }
          return CourtGarmentFit.leanLeg(p,hip:hipHeight,athlete:athlete)
        }
      case "CrewSkin" where !athlete.isWoman, "TankSkin" where !athlete.isWoman:
        return { p in
          let fit = CourtGarmentFit.tourTop(p,hip:hipHeight,athlete:athlete)
          let blend = min(1,max(0,(p.y-1.19)/0.10))
          return p+(fit-p)*blend
        }
      case "TankSkin", "CrewSkin":
        // Both top variants include the head. Personal faces have their
        // own proportions and must retain the original scan surface.
        let cheeks = personal ? nil : WomensCheekFit(athlete)
        return { p in
          if p.y > 1.55 { return cheeks?.fitted(p) ?? p }
          return material == "TankSkin" ? CourtGarmentFit.tourTop(p,hip:hipHeight,athlete:athlete) : p
        }
      case "Tank", "Shirt", "SidePanel":
        if athlete.isWoman {
          return { CourtGarmentFit.womensShirt($0,hip:hipHeight,athlete:athlete) }
        }
        return { CourtGarmentFit.tourTop($0,hip:hipHeight,athlete:athlete) }
      case "TankBinding", "Placket", "Sleeves", "SleeveEdge":
        return { CourtGarmentFit.tourTop($0,hip:hipHeight,athlete:athlete) }
      case "Shorts":
        return { CourtGarmentFit.tourShorts($0,hip:hipHeight,athlete:athlete) }
      case "Skort" where athlete.isWoman:
        return { straightSkort($0,hipHeight:hipHeight,athlete:athlete) }
      case "Skort": return snugSkort
      default: return nil
      }
    }
    switch material.split(separator:"_").first {
    case "Jersey", "Crew", "Hem", "FlankPiping", "Cuffs":
      let trim = material.hasPrefix("Hem")
      let neckline = material.hasPrefix("Jersey") || material.hasPrefix("Crew")
      let joined = material.hasPrefix("Jersey") || material.hasPrefix("Cuffs")
      return { p in
        let sleeve: Float = joined ? smoothRamp(abs(p.x),0.199,0.241) : 0
        let fabric = showcase ? raulTorso(p) : raulFabric(p)
        var q = snugTop(fabric+nicoArmOffset(p,sleeve:true)*sleeve)
        // Keep the flank piping seated while flaring the shirt clear of
        // the shorts. Turn the existing narrow hem down over the seam.
        let flare = 1-smoothRamp(p.y,1.04,1.20)
        let bias: Float = showcase ? 0.011 : 0.008+0.033*p.x+0.002*sin(p.x*31)
        q.y -= flare*bias
        q.x *= 1+0.035*flare
        q.z *= 1+0.11*flare
        if trim {
          let rim = smoothRamp(p.y,1.037,1.046)
          q.y -= 0.004*(1-rim)
          q.x *= 1.018
          q.z *= 1.024
        }
        let panel = joined ? CourtGarmentFit.raulRightArm(q,sleeve:true) : q
        guard showcase else { return panel }
        let top = RaulPortraitFit.top(panel)
        return neckline ? RaulPortraitFit.poloOpening(top) : top
      }
    case "Shorts", "ShortsTrim":
      // Use the existing shorts pivots and retain the separate side tapes.
      return { p in
        let front = smoothRamp(p.z,0.032,0.11)
        if showcase { return RaulPortraitFit.shorts(CourtGarmentFit.raulShorts(p,trim:material.hasPrefix("ShortsTrim"))) }
        let dx = abs(p.x)-0.097
        let crease = p.y-0.910-2.5*dx*dx-0.042*p.x
        let fold = sin(112*crease)*exp(-108*crease*crease)
        return CourtGarmentFit.raulShorts(p+[0,0,0.004*front*fold],trim:material.hasPrefix("ShortsTrim"))
      }
    case "Arms":
      return { p in
        // Keep the waist adjustment off the forearm as it enters the band.
        let upper = smoothRamp(p.y,1.245,1.285)
        let arm = CourtGarmentFit.raulArm(p+(raulTorso(p)-p+nicoArmOffset(p))*upper)
        return showcase ? RaulPortraitFit.arm(arm) : arm
      }
    case "Legs":
      return { p in
        let leg = CourtGarmentFit.raulLeg(p)
        return showcase ? RaulPortraitFit.thigh(leg) : leg
      }
    case "Neck":
      return { p in
        let neck = RaulExpression.neck(raulFace(raulNeckline(p)))
        return RaulPortraitFit.neck(neck,blendSides:showcase)
      }
    case "Head":
      return { p in
        let head = RaulExpression.face(raulFace(p))
        return RaulPortraitFit.napeSurface(head,skull:true,blendSides:showcase)
      }
    case "Ears", "EarInset", "Helix": return { RaulExpression.ear(RaulExpression.profile(raulFace($0))) }
    case "MFFFFFF", "MC37D4E":
      return { p in
        if p.y >= 1.55 { return RaulExpression.profile(hair(p,sara:false),hair:true) }
        let cloth = CourtGarmentFit.raulShorts(p,trim:material.hasPrefix("MC37D4E"))
        return showcase ? RaulPortraitFit.shorts(cloth) : cloth
      }
    case "HairBase", "Waves", "Strands":
      return { RaulExpression.profile(RaulExpression.sweptHair(hair($0,sara:false)),hair:true) }
    default: return nil
    }
  }

  private static func falloff(_ value: Float, at center: Float, radius: Float) -> Float {
    let x = max(0,1-abs(value-center)/radius)
    return x*x*(3-2*x)
  }

  // Add volume around each leg axis without widening the stance. Fade
  // before the knee and at the pelvis, and keep the liner on the same curve.
  private static func thighFit(_ p: CourtPoint3D, hipHeight: Float) -> CourtPoint3D {
    let weight = falloff(p.y,at:hipHeight-0.133,radius:0.175)
    guard weight > 0, abs(p.x) < 0.30 else { return p }
    let center = max(-0.116,min(0.116,p.x*2))
    let outer = min(1,(0.30-abs(p.x))/0.065)
    return p + CourtPoint3D((p.x-center)*0.075,0,(p.z+0.024)*0.045)*(weight*outer)
  }

  private static func saraSkin(_ p: CourtPoint3D) -> CourtPoint3D {
    let collar = falloff(p.y,at:1.52,radius:0.035)*falloff(abs(p.x),at:0.073,radius:0.076)
    let shoulder = falloff(p.y,at:1.433,radius:0.070)*falloff(abs(p.x),at:0.178,radius:0.063)
    let delta = CourtPoint3D(p.x*0.037*shoulder,0,-0.0035*collar*falloff(p.z,at:-0.060,radius:0.086))
    let hip = falloff(p.y,at:0.850,radius:0.138)*falloff(abs(p.x),at:0.194,radius:0.100)
    let skirtClearance = p.x*0.174*hip
    return p+delta-[skirtClearance,0,0]
  }

  // The lateral canthus is 3 mm higher and 15 mm farther back than the
  // medial one. Level their projected heights and open the centre. Limit
  // the stretch to the actual lids and spread its return into the cheeks.
  private static func saraSocketHeight(_ p: CourtPoint3D) -> Float {
    guard p.y > 1.637, p.y < 1.702, p.z < -0.08 else { return 0 }
    let x = abs(p.x)
    let across = min(1,max(0,(x-0.0154)/0.0363))
    let height = p.y-(1.6687+0.0030*across)
    let span = smoothRamp(x,0.005,0.015)*(1-smoothRamp(x,0.052,0.069))
    let fade = 1-smoothRamp(abs(height),0.007,0.029)
    let stretch: Float = height > 0 ? 0.10 : 0.21
    let open = stretch*min(0.007,max(-0.007,height))
    return (0.0022-0.0044*across+open)*span*fade*smoothRamp(-p.z,0.080,0.110)
  }

  private static func raulFace(_ p: CourtPoint3D) -> CourtPoint3D {
    // The ear, inset and helix are separate surfaces. Shape all three
    // around the same concha without moving the attachment to the head.
    if abs(p.x) > 0.077, abs(p.z) < 0.024 {
      let r = simd_length(SIMD2((p.y-1.681)/0.032,(p.z+0.002)/0.019))
      let relief = 0.0015*falloff(r,at:0.82,radius:0.23)-0.0016*falloff(r,at:0,radius:0.58)
      return p+[(p.x < 0 ? -relief : relief)*smoothRamp(abs(p.x),0.077,0.084),0,0]
    }
    guard p.y > 1.59, p.y < 1.77, p.z > 0.025 else { return p }
    // Head_0 faces +Z. The atlas puts the iris at 1.711 m and the
    // lower lid at 1.705 m. Round the continuous mesh under the painted
    // eyes and ease the steep ledge above them into the forehead.
    let x = abs(p.x)
    let front = min(1, (p.z-0.025)/0.051)
    let face = front*front*(3-2*front)
    let orbit = falloff(x,at:0.035,radius:0.040)
    let ridge = falloff(p.y,at:1.723,radius:0.014)
    let lid = falloff(p.y,at:1.706,radius:0.018)
    let globe = falloff(x,at:0.035,radius:0.021)*falloff(p.y,at:1.710,radius:0.009)
    let cheek = falloff(p.y,at:1.685,radius:0.023)*falloff(x,at:0.040,radius:0.044)
    let forehead = falloff(p.y,at:1.744,radius:0.026)
    let upper = orbit*(0.0039*lid-0.0032*ridge+0.0017*forehead)+0.0014*globe
    // The final bind-space fit sets the bridge, nose and lip depths.
    // Do not flatten the nose a second time during atlas registration.
    let corner = falloff(x,at:0.032,radius:0.018)*falloff(p.y,at:1.637,radius:0.015)
    let lower = -0.0013*cheek-0.0016*corner
    return RaulExpression.refine(p+[p.x*0.026*cheek*face,0,(upper+lower)*face])
  }

  // Round the square temples into the crown. Lift the low swept fringe
  // clear of the brow, retaining the side part and the high knot.
  private static func saraCrown(_ p: CourtPoint3D) -> CourtPoint3D {
    let fringe = falloff(p.z,at:-0.145,radius:0.055)*falloff(p.y,at:1.707,radius:0.051)
    let side = falloff(abs(p.x),at:0.092,radius:0.065)
    let temple = side*falloff(p.y,at:1.777,radius:0.083)
    let front = falloff(p.z,at:-0.139,radius:0.078)*falloff(p.y,at:1.771,radius:0.064)
    // The two cap rows beneath the side part nearly meet the scalp.
    // Ease off the inward fit there so the curved scalp stays covered
    // between rows as the swept locks turn away from each other.
    let part = falloff(p.x,at:-0.017,radius:0.045)*falloff(p.y,at:1.758,radius:0.046)
    return p+[-0.087*p.x*temple,0.008*fringe-0.009*temple,0.009*front*(1-0.65*part)]
  }

  @available(iOS 18, *)
  private static func groomBrows(_ part: inout MeshResource.Part) {
    guard let skin = part.jointInfluences else { return }
    let original = Array(part.positions), bindings = Array(skin.influences)
    guard !original.isEmpty, bindings.count.isMultiple(of:original.count) else { return }
    let stride = bindings.count/original.count
    var points = [CourtPoint3D](), normals = [CourtPoint3D](), indices = [UInt32]()
    var weights = Array(bindings.prefix(0))
    var uv = [SIMD2<Float>]()
    for sign: Float in [-1,1] {
      let side = original.indices.filter { original[$0].x*sign > 0 }
      guard let jointSample = side.first,
            let first = side.map({ abs(original[$0].x) }).min(),
            let last = side.map({ abs(original[$0].x) }).max() else { return }
      let start = UInt32(points.count)
      for column in 0...64 {
        let u = Float(column)/64
        let x = first-0.0028+u*(last-first+0.0078)
        let sample = min(last,max(first,x))
        var center = CourtPoint3D.zero
        var total: Float = 0
        for j in side {
          let weight = falloff(abs(original[j].x),at:sample,radius:0.0038)
          center += original[j]*weight
          total += weight
        }
        guard total > 0 else { return }
        center /= total
        let overhang = max(0,x-last)
        let inner = max(0,first-x)
        center.y += 0.0012*falloff(u,at:0.59,radius:0.49)-0.40*overhang-0.16*inner
        center.z += 0.95*overhang-0.00165
        for row in 0...2 {
          let v = Float(row)/2, y = (v-0.5)*0.01128
          points.append([sign*x,center.y+y,center.z-0.12*y-(row == 1 ? 0.00020 : 0)])
          normals.append(simd_normalize(CourtPoint3D(sign*u*0.8,0.12,-1)))
          uv.append([u,v])
          weights.append(contentsOf:bindings[jointSample*stride..<(jointSample+1)*stride])
        }
        if column > 0 {
          let j = start+UInt32(column-1)*3
          for row: UInt32 in 0..<2 {
            let i = j+row
            if sign > 0 { indices += [i,i+1,i+3,i+1,i+4,i+3] }
            else { indices += [i,i+3,i+1,i+1,i+3,i+4] }
          }
        }
      }
    }
    // The alpha texture supplies the fine hairline and sparse tips.
    var groom = MeshResource.Part(id:part.id+"-brow-groom",materialIndex:part.materialIndex)
    groom.skeletonID = part.skeletonID
    groom.positions = .init(points)
    groom.normals = .init(normals)
    groom.textureCoordinates = .init(uv)
    groom.triangleIndices = .init(indices)
    groom.jointInfluences = .init(influences:.init(weights),influencesPerVertex:stride)
    part = groom
  }

  private static func saraRootUV(_ p: CourtPoint3D) -> SIMD2<Float> {
    let a = atan2(p.x,-(p.z+0.035))
    let edge: Float = 1.738 - 0.064*smoothRamp(abs(a),0.32,1.49)
                    + 0.003*sin(a*4.6) - 0.003*cos(a*2.8)
                    - 0.015*smoothRamp(abs(a),0.78,1.34) + 0.012*smoothRamp(abs(a),1.43,1.68)
    return [a,(p.y-edge)/0.016]
  }

  @available(iOS 18, *)
  private static func saraFrontStrands(_ hair: MeshResource.Part, head: Int) -> MeshResource.Part {
    let sweep = SaraHairFit.strands
    var part = MeshResource.Part(id:hair.id+"-sara-sweep",materialIndex:hair.materialIndex)
    part.skeletonID = hair.skeletonID
    part.positions = .init(sweep.vertices.map(\.point))
    part.normals = .init(sweep.vertices.map(\.normal))
    part.textureCoordinates = .init(sweep.vertices.map(\.uv))
    if #available(iOS 27, *) {
      part.textureCoordinates1 = .init(sweep.vertices.map { saraRootUV($0.point) })
    }
    part.triangleIndices = .init(sweep.indices)
    let weights = Array(repeating:MeshJointInfluence(jointIndex:head,weight:1),count:sweep.vertices.count)
    part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:1)
    return part
  }

  private static func groomSaraHair(_ part: inout MeshResource.Part, covered: Bool) -> Bool {
    guard let triangles = part.triangleIndices, triangles.count.isMultiple(of:3),
          let texture = part.textureCoordinates, texture.count == part.positions.count,
          let source = part.normals, source.count == part.positions.count else { return false }
    let uv = Array(texture)
    let indices = Array(triangles)
    var kept = [UInt32]()
    kept.reserveCapacity(indices.count)
    var previous = Array(repeating:-1,count:uv.count)
    var next = previous
    var bun = Array(repeating:false,count:uv.count)
    for i in stride(from:0,to:indices.count,by:3) {
      let a = Int(indices[i]), b = Int(indices[i+1]), c = Int(indices[i+2])
      let u = uv[a].x, v = uv[b].x, w = uv[c].x
      let pitch = max(u,v,w)-min(u,v,w)
      if abs(pitch-0.0078125) < 0.000001 { continue }
      kept.append(contentsOf:indices[i...i+2])
      if abs(pitch-0.005625) < 0.000001,
         abs(max(uv[a].y,uv[b].y,uv[c].y)-min(uv[a].y,uv[b].y,uv[c].y)-1.0/30) < 0.00001 {
        bun[a] = true
        bun[b] = true
        bun[c] = true
      } else if abs(pitch-0.011963) < 0.000001 {
        // A constant U edge runs along a lock, never across the part.
        let (j,k) = u == v ? (a,b) : (v == w ? (b,c) : (c,a))
        let (low,high) = uv[j].y < uv[k].y ? (j,k) : (k,j)
        previous[high] = low
        next[low] = high
      }
    }
    guard !kept.isEmpty, kept.count < indices.count else { return false }
    var points = Array(part.positions)
    var normals = Array(source)
    // Round the bends in the sweep while pinning both ends at their
    // original attachments. The longer back locks have much closer rows.
    for _ in 0..<3 {
      let before = points
      for i in points.indices where previous[i] >= 0 && next[i] >= 0 {
        let midpoint = (before[previous[i]]+before[next[i]])*0.5
        points[i] += (midpoint-before[i])*0.36
      }
    }
    for i in points.indices {
      let p = points[i]
      // Vary the fringe along the forehead and taper the change into the crown.
      if p.z < -0.048 && !bun[i] {
        let edge = falloff(p.y,at:1.711,radius:0.025)
        let temple = min(1,abs(p.x)*13)
        points[i].y += edge*(0.0018*sin(210*p.x+32*p.z)+0.0011*sin(382*p.x)-0.0025*temple)
      }
      if bun[i] {
        // Follow the spiral up from the gathered tie. Round both the
        // underside and the cap, pinning the first ring and closing the
        // pole to one position even where the atlas wraps.
        let h = min(1,max(0,(uv[i].y-0.10)/0.80))
        let blend = smoothRamp(h,0,0.32)
        let axis = 0.046+0.022*h+0.006*falloff(p.y,at:1.85,radius:0.106)
        let radial = SIMD2(p.x,p.z-axis)
        let direction = radial/max(0.00001,simd_length(radial))
        let latitude = -1.19+2.7607963*h
        let width = max(0,cos(latitude))
        let angle = atan2(direction.x,direction.y)
        let coil = sin(7*angle-8*h)+0.48*sin(13*angle+5*h)
        let radius = width*(0.056+0.0019*coil*width)
        let center = 0.049+0.018*h
        let wrap = CourtPoint3D(direction.x*radius,1.805+0.043*sin(latitude),
                                center+direction.y*radius*0.94)
        points[i] += (wrap-p)*blend
        let outward = simd_normalize(CourtPoint3D(direction.x*width,1.30*sin(latitude),direction.y*width/0.94))
        let weight = blend*(0.78+0.22*h)
        normals[i] = simd_normalize(normals[i]*(1-weight)+outward*weight)
      } else if previous[i] >= 0 || next[i] >= 0 {
        // Light adjacent locks as a single mass, keeping enough of their
        // local curvature to pick up fine highlights at grazing angles.
        let outward = simd_normalize(CourtPoint3D(p.x*1.32,p.y-1.697,p.z+0.035))
        normals[i] = simd_normalize(outward*0.79+normals[i]*0.21)
      }
    }
    if #available(iOS 27, *) {
      // The nape spans the angular seam. Use continuous head-space
      // coordinates there, above the depth range of the fringe and knot.
      // Overlapping lock ends then share a single sweep into the tie.
      let roots = points.indices.map { i -> SIMD2<Float> in
        let point = points[i]
        let uv = saraRootUV(point)
        let behind = smoothRamp(abs(uv.x),1.86,2.32)
        let root = SIMD2<Float>(uv.x,uv.y+max(0,5-uv.y)*behind)
        guard !bun[i], behind > 0 else { return root }
        let weight = smoothRamp(abs(uv.x),2.12,2.42)
        let rear = SIMD2<Float>(18*point.x,20+45*(point.y-1.69))
        return root+(rear-root)*weight
      }
      part.textureCoordinates1 = .init(roots)
      // Clipping cuts across some of the imported lock ribbons. Shade
      // their reattached ends along the scalp, including interpolated vertices.
      for i in points.indices {
        let front = (1-smoothRamp(abs(roots[i].x),1.50,1.80))*(1-smoothRamp(roots[i].y,2.30,4.55))
        let weight = max(front,0.88*smoothRamp(roots[i].y,12,16))
        guard weight > 0 else { continue }
        let p = points[i]
        let outward = simd_normalize(CourtPoint3D(p.x*1.32,p.y-1.697,p.z+0.035))
        normals[i] = simd_normalize(normals[i]*(1-0.98*weight)+outward*(0.98*weight))
      }
    }
    // Keep clipping coordinates in the original root space. Bend
    // normals with the lifted surface, preserving the imported knot.
    for i in points.indices where !bun[i] {
      let p = points[i]
      let q = SaraHairFit.lifted(p,covered:covered)
      guard p != q else { continue }
      points[i] = q
      let dx = SaraHairFit.lifted(p+[0.001,0,0],covered:covered)-q
      let dy = SaraHairFit.lifted(p+[0,0.001,0],covered:covered)-q
      let dz = SaraHairFit.lifted(p+[0,0,0.001],covered:covered)-q
      let n = normals[i]
      let adjusted = n.x*simd_cross(dy,dz)+n.y*simd_cross(dz,dx)+n.z*simd_cross(dx,dy)
      if simd_length_squared(adjusted) > 1e-14 { normals[i] = simd_normalize(adjusted) }
    }
    part.triangleIndices = .init(kept)
    part.positions = .init(points)
    part.normals = .init(normals)
    return true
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
    let drop = (0.018+0.009*ramp(side,0.25,0.95)+0.0015*cos(13*angle))*roots*back
    let y = p.y-drop
    let taper = (0.014+0.007*ramp(side,0.4,1.1))*roots*back*(1-ramp(y,1.59,1.64))
    // Gather the projecting lower layers into the upsweep, keeping a
    // little strand volume above the close-fitting undercoat.
    let base = 0.092-0.015*ramp(side,0.62,1.52)
    let bundle = max(0,radius-base)
    let gather = bundle*back*(0.86-0.46*ramp(p.y,1.64,1.72))*(1-ramp(p.y,1.72,1.79))
    // Turn the ends inward against the nape instead of leaving a
    // projecting shelf under the gathered locks.
    let height = y+0.24*gather
    let baseRadius = radius-taper-gather
    // Follow the rounded occipital profile through the last 5 cm.
    // Constrain both ways so ribbons cannot dive through the head and
    // emerge again as isolated patches below the hairline.
    let depth = max(0,1.650-height)
    let tuck = 0.002*(1-ramp(height,1.599,1.615))
    let scalp = 0.095-10.7*depth*depth-0.011*ramp(side,0.18,1.28)-tuck
    let fitted = min(scalp+0.003,max(scalp,baseRadius))
    let lower = baseRadius+(fitted-baseRadius)*back*(1-ramp(height,1.632,1.675))
    // Blend the short centre lock into the surrounding upsweep, below
    // the tie. Its upper edge otherwise protrudes when seen in profile.
    let crest = max(0,lower-0.113)*(1-ramp(side,0.20,0.68))
    let r = lower-0.92*crest*falloff(height,at:1.710,radius:0.052)
    let v = radial*(r/radius)
    return [v.x,height,v.y-0.045]
  }

  // HairBase, Waves and Strands can arrive merged with other MFFFFFF
  // surfaces. Only their shared atlas strip above the ears and nape is hair.
  private static func refineRaulHair(_ part: inout MeshResource.Part, material: String) -> Bool {
    guard let texture = part.textureCoordinates, let source = part.normals,
          texture.count == part.positions.count, source.count == part.positions.count,
          part.positions.contains(where: { $0.y > 1.59 }),
          texture.contains(where: { (0.45...0.70).contains($0.y) }) else { return false }
    // Accessory materials can use the same texture coordinates.
    let panel = material.split(separator:"_").first
    let strands = panel == "Strands"
    let groom = strands || panel == "HairBase" || panel == "Waves" ||
      panel == "MFFFFFF" || panel == "MC37D4E"
    var points = Array(part.positions)
    var normals = Array(source)
    var changed = false
    for (i,uv) in texture.enumerated() where (0.45...0.70).contains(uv.y) {
      var p = points[i]
      guard p.y > 1.59 else { continue }
      if strands {
        // Raul's individual hairs are tubes. Taper the temple fibres
        // along their original radial normals before smoothing the wave.
        let temple = smoothRamp(abs(p.x),0.040,0.078)*smoothRamp(p.z,0.012,0.066)
        let hairline = falloff(p.y,at:1.755,radius:0.067)
        p -= normals[i]*(0.000024*temple*hairline)
      }
      // Compress the flared ends beyond the undercoat. The same continuous
      // displacement applies to all layers, including each lock's fine fibres.
      let side = max(0,abs(p.x)-0.087)
      let back = max(0,-p.z-0.098)
      p.x -= (p.x < 0 ? -1 : 1)*0.58*side*side/(side+0.005)
      p.z += 0.51*back*back/(back+0.007)
      let fringe = falloff(p.x,at:0.026,radius:0.027)*falloff(p.z,at:0.10,radius:0.034)
      p.y += 0.007*fringe*falloff(p.y,at:1.778,radius:0.020)
      if groom { p = RaulExpression.haircut(p) }
      points[i] = p
      // Blend the individual tube normals into the volume of the sweep.
      // Keep more of the sculpted wave over the forehead than at the sides.
      let volume = simd_normalize(CourtPoint3D(1.55*p.x,p.y-1.724,p.z))
      let wave = falloff(p.z,at:0.095,radius:0.075)*falloff(p.y,at:1.804,radius:0.066)
      let detail = 0.27+0.12*wave
      normals[i] = simd_normalize(volume*(1-detail)+normals[i]*detail)
      changed = true
    }
    if changed {
      part.positions = .init(points)
      part.normals = .init(normals)
    }
    return changed
  }

  private static func hair(_ p: CourtPoint3D, sara: Bool) -> CourtPoint3D {
    let crown = falloff(p.y,at:sara ? 1.85 : 1.88,radius:0.106)
    let shape = sara ? -0.016 : -0.010
    let sweep = sin(p.x*38+p.z*12)*0.004
    return p+[0,(Float(shape)+sweep)*crown,(sara ? 0.006 : -0.005)*crown]
  }

  // Palms_24 ends in an uncapped ring just below the free knuckles.
  // Round its last two rows into the fingers, then close the convex rim
  // with the existing hand-weighted vertices. Leave the grip side alone.
  private static func closeRaulPalm(_ part: inout MeshResource.Part) -> Bool {
    guard let source = part.triangleIndices, let original = part.normals,
          original.count == part.positions.count else { return false }
    var points = Array(part.positions)
    var normals = Array(original)
    var rim = points.indices.filter { points[$0].x > 0 && abs(points[$0].y-0.9485) < 0.0001 }
    guard rim.count == 36 else { return false }
    let center = rim.reduce(CourtPoint3D.zero) { $0 + points[$1] } / Float(rim.count)
    func angle(_ i: Int) -> Float {
      let d = points[i]-center
      return atan2(d.x,d.z)
    }
    rim.sort { angle($0) < angle($1) }
    for i in points.indices where points[i].x > 0 && points[i].y < 0.955 {
      let edge = falloff(points[i].y,at:0.9485,radius:0.006)
      let offset = points[i]-center
      points[i].x -= offset.x*0.37*edge
      points[i].z -= offset.z*0.19*edge
      normals[i] = simd_normalize(normals[i]*(1-0.78*edge)+CourtPoint3D(0,-0.78*edge,0))
    }
    var indices = Array(source)
    for i in 2..<rim.count {
      indices.append(contentsOf:[UInt32(rim[0]),UInt32(rim[i]),UInt32(rim[i-1])])
    }
    part.positions = .init(points)
    part.normals = .init(normals)
    part.triangleIndices = .init(indices)
    return true
  }

  // Front of the crew, jersey and visible neck move together. Fade to
  // zero below the jaw and behind the clavicles, leaving the back rim high.
  private static func raulNeckline(_ p: CourtPoint3D) -> CourtPoint3D {
    let rim = falloff(p.y,at:1.523,radius:0.065)*falloff(p.z,at:0.080,radius:0.088)
    let scoop = rim*falloff(p.x,at:0,radius:0.131)
    return p+[0,-0.017*scoop,0.003*scoop]
  }

  // Outer radii at matching sections between the shoulder and elbow.
  // Measured from CourtRaul Arms and CourtNico CrewSkin in bind space, in metres.
  private typealias ArmSection = (t: Float, right: Float, left: Float, nico: Float)
  private static let upperArmSections: [ArmSection] = [
    (0.48, 0.073, 0.076, 0.043),
    (0.55, 0.083, 0.071, 0.043),
    (0.62, 0.078, 0.064, 0.042),
    (0.70, 0.070, 0.056, 0.042),
    (0.80, 0.061, 0.045, 0.041),
    (0.90, 0.056, 0.040, 0.039)
  ]
  private static let sleeveSections: [ArmSection] = [
    (0.15, 0.086, 0.092, 0.072),
    (0.30, 0.100, 0.094, 0.073),
    (0.40, 0.098, 0.091, 0.069),
    (0.48, 0.098, 0.089, 0.064),
    (0.55, 0.096, 0.085, 0.061),
    (0.62, 0.091, 0.079, 0.058)
  ]
  private static func nicoTaper(at t: Float, right: Bool, sections: [ArmSection]) -> Float {
    let next = sections.firstIndex { $0.t >= t } ?? sections.count-1
    let a = sections[max(0,next-1)], b = sections[next]
    let step = max(0,min(1,(t-a.t)/max(0.001,b.t-a.t)))
    let from = right ? a.right : a.left, to = right ? b.right : b.left
    let source = from+(to-from)*step
    return max(0,1-(a.nico+(b.nico-a.nico)*step)/source)
  }

  private static func nicoArmOffset(_ p: CourtPoint3D, sleeve: Bool = false) -> CourtPoint3D {
    guard abs(p.x) > 0.156, p.y > 1.220, p.y < (sleeve ? 1.51 : 1.43) else { return .zero }
    let side: Float = p.x < 0 ? -1 : 1
    let shoulder = CourtPoint3D(side*0.191,1.460,0)
    let upperArm = CourtPoint3D(side*0.0635,-0.21,0)
    let across = simd_normalize(CourtPoint3D(side*0.21,0.0635,0))
    let fromShoulder = p-shoulder
    let t = simd_dot(fromShoulder,upperArm)/simd_length_squared(upperArm)
    let radial = simd_dot(fromShoulder,across)
    let lead = sleeve ? smoothRamp(t,-0.11,0.40) : smoothRamp(t,0.33,0.55)
    let above = sleeve ? 1-smoothRamp(p.y,1.455,1.51) : 1-smoothRamp(p.y,1.400,1.43)
    let blend = lead*(1-smoothRamp(t,0.88,1.06))
      * smoothRamp(abs(p.x),0.156,0.205)*smoothRamp(p.y,1.220,1.25)*above
    guard blend > 0 else { return .zero }
    // Preserve the inner seam and shape the sleeve separately to allow it
    // to drape over the arm without a ridge above the cuff.
    let outer = smoothRamp(radial,-0.016,0.037)
    let shave = radial*nicoTaper(at:t,right:side<0,sections:sleeve ? sleeveSections : upperArmSections)*blend*outer
    return -across*shave+[0,0,-(sleeve ? 0.06 : 0.13)*blend*(p.z-0.004)]
  }

  private static func smoothRamp(_ p: Float, _ start: Float, _ end: Float) -> Float {
    let t = max(0,min(1,(p-start)/(end-start)))
    return t*t*(3-2*t)
  }

  private static func raulTorso(_ p: CourtPoint3D) -> CourtPoint3D {
    let side = abs(p.x)
    let cap = falloff(p.y,at:1.454,radius:0.119)*falloff(side,at:0.235,radius:0.135)
    let slope = falloff(p.y,at:1.520,radius:0.123)*falloff(side,at:0.224,radius:0.163)
    let shoulder = falloff(side,at:0.283,radius:0.107)*falloff(p.y,at:1.473,radius:0.092)
    let waist = falloff(p.y,at:1.163,radius:0.139)
    let chest = falloff(p.y,at:1.425,radius:0.124)*falloff(p.z,at:0.132,radius:0.103)
    let drape = chest*falloff(side,at:0.048,radius:0.156)
    return raulNeckline(p)+[
      -p.x*(0.030*cap+0.068*waist+0.027*shoulder),
      -0.017*slope-0.011*shoulder,
      -0.010*drape]
  }

  private static func raulFabric(_ p: CourtPoint3D) -> CourtPoint3D {
    let front = falloff(p.z,at:0.103,radius:0.074)
    let waist = falloff(p.y,at:1.171,radius:0.124)
    let fold = sin((p.y-0.10*p.x)*57)+0.45*sin((p.y+0.25*p.x)*95)
    return raulTorso(p)+[0,0,fold*front*waist*0.0056]
  }

  private static func saraFabric(_ p: CourtPoint3D) -> CourtPoint3D {
    // Ease the right side seam into the underside of the sleeve.
    // Leave the outer sleeve, shoulder cap and the arm itself untouched.
    if p.y > 1.275 && p.x > 0.110 {
      let side = falloff(p.x,at:0.159,radius:0.040) * falloff(p.y,at:1.344,radius:0.050)
      let seam = falloff(p.x,at:0.170,radius:0.036) * falloff(p.y,at:1.360,radius:0.047)
      return p+CourtPoint3D(0.025*side,-0.020*seam,0)*falloff(p.z,at:-0.031,radius:0.068)
    }
    return p
  }

  private static func saraSnugFabric(_ p: CourtPoint3D, hipHeight: Float, lobby: Bool) -> CourtPoint3D {
    if p.y < 1.0 { return straightSkort(p,hipHeight:hipHeight,athlete:.sara) }
    // The court seam correction pulls the right side down and out.
    // In portraits use a symmetric drape. The waist is fitted in upperBody.
    if lobby && p.y >= 1.275 { return CourtGarmentFit.saraLobbyDrape(snugTop(p)) }
    let fold = saraFabric(p)-p
    let ease = 0.028*falloff(p.y,at:0.995,radius:0.085)
    let top = p+fold*0.60+CourtPoint3D(p.x,0,p.z+0.024)*ease
    // The lower shirt and the waistband share the atlas. Keep the narrow
    // tucked rows inside the waistband as the pelvis rolls under the torso.
    let band = falloff(max(p.y,1.028),at:1.028,radius:0.044)
    let radial = SIMD2<Float>(p.x/0.142,(p.z+0.020)/0.106)
    let inner = min(1,max(0,(1.00-simd_length(radial))/0.10))
    // Keep the tucked layer inside the outer belt. The old 21 mm drop
    // over a 6 mm interval folded the front rows back through the skirt.
    let tuck = band*inner*inner*(3-2*inner)*smoothRamp(p.y,1.002,1.032)
    let tucked = top + SIMD3<Float>(-p.x*0.018,-0.008,-(p.z+0.020)*0.018)*tuck
    let dress = CourtGarmentFit.dressWaist(tucked,hip:hipHeight)
    return lobby ? CourtGarmentFit.saraLobbyDrape(dress) : dress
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
    let taper: Float = sara ? 0.198 : 0.17
    // A separate jersey overlaps the top rows of the roster’s skorts.
    let bandEase: Float = sara ? 0.028*falloff(y,at:0.995,radius:0.085) : 0
    let waist = sara ? 0 : min(1,max(0,(y-0.932)/0.077))
    let tuck = waist*waist*(3-2*waist)
    let skirt = CourtPoint3D(p.x*smooth*(1-taper*drape+0.076*sideEase)*(1+bandEase-0.095*tuck),p.y,
            radial.y*smooth*(1-0.126*drape)*(1+bandEase-0.23*tuck)-0.024)
    let fitted = sara ? skirt : CourtGarmentFit.skortWaist(
      CourtGarmentFit.womensHip(skirt,hip:hipHeight),hip:hipHeight,athlete:athlete)
    let shell = CourtGarmentFit.hipVolume(fitted,hip:hipHeight)
    let pleats = CourtGarmentFit.skirtDrape(shell,hip:hipHeight,dress:sara)
    return sara ? CourtGarmentFit.dressWaist(pleats,hip:hipHeight) : pleats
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
}

// Fit once before caching. The raised hem and shorts follow the existing
// pelvis and leg joints, preserving the original animation and artwork.
@available(iOS 18, *)
private struct MensGarments {
  let fit: CourtGarmentFit.MensDrape
  typealias Point = SIMD3<Float>
  typealias UV = SIMD2<Float>

  func ease(_ x: Float,_ a: Float,_ b: Float) -> Float {
    let t = min(1,max(0,(x-a)/(b-a)))
    return t*t*(3-2*t)
  }

  func drape(_ part: inout MeshResource.Part, material: String, arms: [(Point,Point)]) {
    guard ["Shirt","Tank","SidePanel","Sleeves","SleeveEdge"].contains(material),
          let normals = part.normals else { return }
    var points = Array(part.positions), surface = Array(normals)
    var coords = [UV]()
    for i in points.indices {
      let p = points[i]
      var uv = UV(p.x,p.y)
      if material == "Shirt" || material == "Tank" || material == "SidePanel" {
        let blend = ease(p.y,1.29,1.16+fit.hipOffset)
        if blend > 0 {
          let angle = atan2((p.z+0.018)*1.40,p.x)
          let rise = (p.y-fit.hipOffset-1.0567)*1.10
          let q = fit.lower(angle,rise:rise)
          let tangent = fit.lower(angle+0.002,rise:rise)-fit.lower(angle-0.002,rise:rise)
          let up = fit.lower(angle,rise:rise+0.001)-fit.lower(angle,rise:rise-0.001)
          let n = simd_normalize(simd_cross(up,tangent))
          points[i] += blend*(q-p)
          surface[i] = simd_normalize(surface[i]*(1-blend)+n*blend)
        }
      } else if arms.count == 2 {
        let (socket, elbow) = arms[p.x < 0 ? 0 : 1]
        let axis = simd_normalize(elbow-socket)
        let distance = simd_dot(p-socket,axis)
        let radius = p-socket-axis*distance
        let length = simd_length(radius)
        let blend = ease(distance,0.066,0.129)
        if length > 0.001, blend > 0 {
          let direction = radius/length
          let band: Float = material == "SleeveEdge" ? 0.001 : 0
          points[i] += direction*((0.067*fit.cut.sleeveScale+band-length)*blend)
          surface[i] = simd_normalize(surface[i]*(1-blend)+direction*blend)
        }
        uv.y = distance
      }
      coords.append(uv)
    }
    part.positions = .init(points)
    part.normals = .init(surface)
    // Preserve UV1 artwork. UV0 carries metric coordinates for local
    // creases, independent of the split UV islands at the inseam.
    part.textureCoordinates = .init(coords)
  }

  // Cut each leg from the same hip ring. The inner half of the first
  // course is shared at the saddle, then opens towards the leg hem.
  func shorts(_ source: MeshResource.Part, joints: [String]) -> MeshResource.Part? {
    guard let pelvis = joints.firstIndex(of:"pelvis"), let left = joints.firstIndex(of:"hemL"),
          let right = joints.firstIndex(of:"hemR") else { return nil }
    var part = MeshResource.Part(id:source.id,materialIndex:source.materialIndex)
    part.skeletonID = source.skeletonID
    var points = [Point](), normals = [Point](), coords = [UV](), atlas = [UV]()
    var indices = [UInt32](), weights = [MeshJointInfluence]()
    let count = 56
    for side: Float in [-1,1] {
      let base = points.count
      for row in -16...25 {
        let f = min(1,Float(max(0,row))/24)
        let rise = Float(max(0,-row))/16
        let lip: Float = row == 25 ? 0.005 : 0
        for i in 0...count {
          let u = Float(i)/Float(count)
          let angle = u*2*Float.pi
          let s: Float = i == count || i == count/2 ? 0 : sin(angle)
          let c = cos(angle)
          let outside = max(0,s)
          let saddle = 0.913-0.047*max(0,-s)
          let bottom = 0.734+0.006*pow(outside,12)+0.003*sin(3*angle+side)+0.005*max(0,-s)
          let y = saddle+(bottom-saddle)*f+(1.095-saddle)*rise+lip
          let hip = (0.211-0.032*ease(rise,0.14,0.90))*outside
          // Ease the outer thigh where a bent leg pulls away from the
          // pelvis. Taper back to the original width at the leg opening.
          let easeOut = outside*(0.011*sin(f*Float.pi)+0.006*(1-f)*(1-ease(rise,0,0.46)))
          let leg = 0.124+(0.095-lip)*s
          let inner = max(0,-s)
          let x = side*(hip+(leg-hip)*f+easeOut+0.010*inner*sin(f*Float.pi))
          let zCenter = -0.024-0.011*f
          let radius = 0.132-0.010*rise-0.009*f-lip+0.006*sin(f*Float.pi)
          let front = max(0,c)
          var z = zCenter-radius*c
          // Round the inner front and let a small amount of slack collect
          // above the thigh. The stripe stays straight at the outer seam.
          let d = y-0.946-1.8*(abs(x)-0.105)*(abs(x)-0.105)+0.03*x
          let slack = 0.004*sin(92*d)*exp(-105*d*d)*ease(abs(x),0,0.064)
          z -= front*front*(0.007*sin(f*Float.pi)+slack)
          let scale = fit.legScale+(fit.waistScale-fit.legScale)*ease(rise,0.2,1)
          points.append([x*scale,y+fit.hipOffset,(z-zCenter)*scale+zCenter])
          let normal = Point(side*(outside*(1-f)+s*sqrt(f)),0,-c)
          let n = simd_length_squared(normal) < 0.0001 ? Point(0,-1,0) : simd_normalize(normal)
          normals.append(n)
          coords.append([x,y])
          atlas.append([0.25-side*u,(y-0.732)/0.363])
          let follow = min(1,0.18*(1-rise)+1.24*f)
          let shared = 0.5*(1-outside)*ease(f,0.32,0)
          weights.append(.init(jointIndex:pelvis,weight:1-follow))
          weights.append(.init(jointIndex:side > 0 ? right : left,weight:follow*(1-shared)))
          weights.append(.init(jointIndex:side > 0 ? left : right,weight:follow*shared))
          if row == 25 || i == count || (row < 0 && i >= count/2) { continue }
          let a = UInt32(base+(row+16)*(count+1)+i), b = a+UInt32(count+1)
          indices += side > 0 ? [a,a+1,b,a+1,b+1,b] : [a,b,a+1,a+1,b,b+1]
        }
      }
    }
    part.positions = .init(points)
    part.normals = .init(normals)
    part.textureCoordinates = .init(coords)
    if #available(iOS 27, *) { part.textureCoordinates1 = .init(atlas) }
    part.triangleIndices = .init(indices)
    part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:3)
    return part
  }
}

@available(iOS 18, *)
private struct ShirtPanels {
  typealias Point = SIMD3<Float>
  typealias UV = SIMD2<Float>
  let mensFit: CourtGarmentFit.MensDrape?
  let polo: Bool
  private func ease(_ x: Float,_ a: Float,_ b: Float) -> Float {
    let t = min(1,max(0,(x-a)/(b-a)))
    return t*t*(3-2*t)
  }

  func facing(_ y: Float) -> Float {
    guard let fit = mensFit else {
      // The women's placket follows the steeper neckline into the shirt.
      let drop = 1.51-y
      return -0.094-0.77*drop-6.8*drop*drop
    }
    return -0.143 + (0.122-fit.cut.front)*(1-ease(y,1.42,1.50)) + 0.035*ease(y,1.45,1.515)
  }

  func panel(_ source: MeshResource.Part, material: String, joints: [String]) -> MeshResource.Part? {
    guard polo || (material == "Placket" && mensFit != nil) else { return nil }
    let women = mensFit == nil
    guard let chest = joints.firstIndex(of:"chest"), let neck = joints.firstIndex(of:"neck"),
          let pelvis = joints.firstIndex(of:"pelvis") else { return nil }
    var part = MeshResource.Part(id:source.id,materialIndex:source.materialIndex)
    part.skeletonID = source.skeletonID
    var points = [Point](), normals = [Point](), uv = [UV]()
    var weights = [MeshJointInfluence](), indices = [UInt32]()
    func grid(_ columns: Int,_ rows: Int, reverse: Bool = false, hem: Bool = false,
              point: (Float,Float) -> Point) {
      let base = points.count, stride = columns+1
      for j in 0...rows {
        for i in 0...columns {
          let u = Float(i)/Float(columns), v = Float(j)/Float(rows)
          let p = point(u,v)
          points.append(p)
          uv.append([u,hem ? v-2 : v])
          let lift: Float = hem ? 0 : 0.32*ease(p.y,1.47,1.537)
          weights.append(.init(jointIndex:hem ? pelvis : chest,weight:1-lift))
          weights.append(.init(jointIndex:neck,weight:lift))
        }
      }
      for j in 0...rows {
        for i in 0...columns {
          let k = base+j*stride+i
          let dx = points[k+(i<columns ? 1 : 0)]-points[k-(i>0 ? 1 : 0)]
          let dy = points[k+(j<rows ? stride : 0)]-points[k-(j>0 ? stride : 0)]
          let n = simd_cross(dx,dy)
          normals.append(simd_length_squared(n) > 1e-18 ? simd_normalize(reverse ? -n : n) : [0,0,-1])
          if i < columns && j < rows {
            let a = UInt32(k), b = a+UInt32(stride)
            indices += reverse ? [a,b,a+1,a+1,b,b+1] : [a,a+1,b,a+1,b+1,b]
          }
        }
      }
    }
    switch material {
    case "Collar":
      // Loft each leaf from the roll at the neck to a pointed front and
      // sweep the back edge around the nape.
      for side: Float in [-1,1] {
        grid(40,10,reverse:side < 0) { u,v in
          let a = 0.20+u*(Float.pi-0.20)
          let b = 0.66+u*(Float.pi-0.66)
          let inner = Point(0.071*sin(a),1.552-0.053*pow(max(0,cos(a)),3),-0.017-0.077*cos(a))
          let tip = pow(max(0,1-u*4.3),1.65)
          let outer = Point(0.103*sin(b)+0.019*tip,1.513-0.029*tip-0.009*cos(b),-0.018-0.107*cos(b)-0.024*tip)
          var p = inner+(outer-inner)*v
          let roll = sin(v*Float.pi)
          p.y += 0.006*roll
          p.z -= 0.006*roll*cos(b)
          p.x = side*(p.x+0.004*roll*sin(b)-0.004*roll*tip)
          if women {
            p.x *= 0.94
            p.y -= 0.005
            p.z -= 0.017*max(0,cos(b))+0.006*v*sin(b)
          }
          return p
        }
      }
    case "Placket":
      // All shirt styles use this slot for the turned edge. Only the polo
      // adds a centre facing between the two collar leaves.
      if polo {
        grid(8,24,reverse:true) { u,v in
          let y: Float = women ? 1.448+0.061*v : 1.412+0.093*v
          let width: Float = (women ? 0.010 : 0.013)+0.003*ease(v,0.75,1)
          return [(2*u-1)*width,y,facing(y)-0.002*sin(u*Float.pi)]
        }
      }
      // The lip turns under the lower course, hiding the cut edge from
      // low replay angles. Both it and the jersey edge follow the pelvis.
      if let fit = mensFit {
        grid(96,10,hem:true) { u,v in
          let a = u*(2*Float.pi)
          let r = 0.005*sin(v*Float.pi)-0.004*ease(v,0.68,1)
          let rise = 0.010-0.013*sin(v*1.95)
          return fit.lower(a,rise:rise)+Point(cos(a)*r,0,sin(a)*r)
        }
      }
    default:
      for y: Float in women ? [1.46,1.483] : [1.437,1.472] {
        grid(20,6) { u,v in
          let a = u*2*Float.pi, r = 0.0049*(0.01+v)
          let h = y+r*sin(a)
          return [r*cos(a),h,facing(h)-0.0035-0.002*(1-v*v)]
        }
      }
    }
    part.positions = .init(points)
    part.normals = .init(normals)
    part.textureCoordinates = .init(uv)
    if #available(iOS 27, *) { part.textureCoordinates1 = .init(uv) }
    part.triangleIndices = .init(indices)
    part.jointInfluences = .init(influences:.init(weights),influencesPerVertex:2)
    return part
  }
}
