// Appended to CourtAvatarFit in the disposable simulator target so it shares
// the game's normal transport, joint-order checks and mesh installation.
struct RigProfile {
  let name: String
  // Kit slots provide pigments, wardrobe, handedness and playing height only.
  let slot: AthleteModel
  var base: AthleteModel { slot.isWoman ? .woman : .man }

  // Surface deltas in millimetres from each base's neutral bind pose.
  let cheek, jaw, chin, brow, tilt: Float
  let noseWidth, noseLength, noseDepth: Float
  let lipWidth, upperLip, bow: Float
  let shoulders, waist, hips, crown, sweep: Float

  static let players = [
    Self(name:"Kai", slot:.remy, cheek:3, jaw:-6, chin:-4, brow:-2, tilt:2,
         noseWidth:2, noseLength:-3, noseDepth:-3, lipWidth:-4, upperLip:0.5, bow:1,
         shoulders:-10, waist:-12, hips:-6, crown:-9, sweep:26),
    Self(name:"Dorian", slot:.ellis, cheek:5, jaw:4, chin:2, brow:2, tilt:-1,
         noseWidth:4, noseLength:-2, noseDepth:-4, lipWidth:4, upperLip:2, bow:-0.5,
         shoulders:12, waist:4, hips:6, crown:-24, sweep:0),
    Self(name:"Leon", slot:.finn, cheek:-5, jaw:-4, chin:7, brow:-3, tilt:0,
         noseWidth:-3, noseLength:4, noseDepth:5, lipWidth:-2, upperLip:-2, bow:-1,
         shoulders:3, waist:-4, hips:-8, crown:-12, sweep:-12),
    Self(name:"Ines", slot:.faye, cheek:-3, jaw:0, chin:1, brow:3, tilt:1,
         noseWidth:-2, noseLength:3, noseDepth:4, lipWidth:1, upperLip:0, bow:2,
         shoulders:-6, waist:-9, hips:6, crown:-18, sweep:4),
    Self(name:"Amara", slot:.zuri, cheek:2, jaw:8, chin:-3, brow:1, tilt:-1,
         noseWidth:4, noseLength:-3, noseDepth:-2, lipWidth:3, upperLip:2, bow:0.5,
         shoulders:10, waist:1, hips:10, crown:-8, sweep:-3),
    Self(name:"Liv", slot:.sylvie, cheek:-1, jaw:4, chin:3, brow:-2, tilt:2.5,
         noseWidth:-3, noseLength:-1, noseDepth:-3, lipWidth:-3, upperLip:-1.8, bow:-0.7,
         shoulders:-4, waist:-6, hips:-5, crown:-26, sweep:-6)
  ]

  func fitted(_ point: CourtPoint3D) -> CourtPoint3D {
    guard point.y > 0.58, abs(point.x) < 0.36 else { return point }
    let p = point*1000
    let x = abs(p.x), y = p.y
    let sign: Float = p.x < 0 ? -1 : 1
    func ramp(_ v: Float, _ a: Float, _ b: Float) -> Float {
      let t = min(1,max(0,(v-a)/(b-a)))
      return t*t*(3-2*t)
    }
    func bell(_ v: Float, _ center: Float, _ width: Float) -> Float {
      ramp(abs(v-center),width,0)
    }

    // Fit body and kit together. The hands, grip, shoes and elbow stay at
    // their bind coordinates so the common stroke solver owns contact.
    var d = CourtPoint3D.zero
    if y < 1550 {
      let lateral = ramp(x,0,148)*ramp(x,345,204)
      let shoulder = shoulders*bell(y,1430,120)
      let middle = waist*bell(y,1160,225)
      let seat = hips*bell(y,925,250)
      d.x = sign*lateral*(shoulder+middle+seat)
      d.z = p.z*0.004*(middle+seat)*ramp(x,226,130)
    }
    if y > 1510 && x < 155 {
      // One displacement field across skin, eyelids, lashes, teeth, hair
      // and accessories. The two meshes have different lip and tip landmarks.
      let front = ramp(-p.z,40,145)
      let side = ramp(x,18,65)*ramp(x,120,82)
      let cheekBand = bell(y,1636,45)
      let jawBand = bell(y,1592,56)
      d.x += sign*side*front*(cheek*cheekBand + jaw*jawBand)
      // Soften the sharp corner below the temples and continue the cheek
      // surface to the corners of the mouth, including on the shirt split.
      let female = slot.isWoman
      let hollow = bell(x,44,34)*bell(y,1607,38)
      d.z += front*((female ? 7 : 3)*bell(x,59,32)*cheekBand - 4*hollow)
      d.x -= sign*front*(female ? 3.2 : 1.8)*side*cheekBand
      if female {
        d.y -= (y-1670)*0.17*bell(y,1670,25)*bell(x,33,33)*front
        d.z += 2.8*bell(x,14,40)*bell(y,1600,33)*front
      } else {
        d.x -= sign*front*4*side*bell(y,1570,32)
      }
      d.y -= chin*bell(y,1560,45)*bell(x,0,60)*front
      let orbit = bell(y,1669,21)
      d.y += front*(tilt*orbit*ramp(x,29,54)*ramp(x,78,53)
        + brow*bell(y,1690,18)*bell(x,35,36))
      let h = y - (slot.isWoman ? 1631 : 1625)
      let tip = ramp(h,-17,-7)*ramp(h,24,2)*ramp(x,24,3)
      d.x += (p.x/16)*noseWidth*ramp(x,36,15)*bell(h,-2,20)*front
      d.y -= noseLength*tip*front
      d.z -= noseDepth*(tip+0.42*bell(h,21,24)*bell(x,0,15))*front
      let dy = y - (slot.isWoman ? 1598 : 1592)
      let span: Float = slot.isWoman ? 26 : 30
      let mouth = ramp(x,span+17,span-3)*bell(dy,1,19)*front
      let pad = bell(dy,8,8)*ramp(x,span,6)*front
      d.x += p.x/span*lipWidth*mouth
      d.y += (upperLip+bow*bell(x,7,6))*pad
      d.z -= 0.62*upperLip*pad
      let corner = bell(x,span,span*0.72)*bell(dy,2,21)
      d.y += (female ? 1.5 : 2.8)*corner*front
      // Round the squared-off crown and bend the ponytail behind the neck.
      let top = ramp(y,1706,1828)*ramp(x,150,100)
      if female {
        d.x += sweep*2*ramp(p.z,55,111)*ramp(y,1780,1570)*ramp(y,1370,1490)*ramp(x,142,94)
        d.y -= 12*top*ramp(x,12,79)
      }
      d.x += sweep*top
      d.y += crown*top
    }
    return point + d*0.001
  }
}

extension CourtAvatarFit {
  static func rigLab(_ model: ModelEntity, profile: RigProfile) {
    guard let component = model.model else { preconditionFailure("Missing base mesh") }
    let joints = model.jointNames
    var contents = component.mesh.contents
    var moved = 0
    contents.models = .init(contents.models.map { mesh in
      let parts = mesh.parts.map { original in
        var part = original
        if reshape(&part,using:profile.fitted) { moved += 1 }
        return part
      }
      return MeshResource.Model(id:mesh.id,parts:parts)
    })
    precondition(moved > 0 && !joints.isEmpty)
    install(contents,on:model)
    precondition(model.jointNames == joints)
  }
}
