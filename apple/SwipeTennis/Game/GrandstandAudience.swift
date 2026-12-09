import RealityKit
import UIKit

/// The curved corner rows join the baseline gallery to the side stands.
struct TerraceCorner {
  let x, z: Float
  var baseline: Int { z < 0 ? 0 : 1 }
  var center: CourtPoint3D { [4.115+x*15.115,0,11.885+z*21.885] }
  func outward(_ angle: Float) -> CourtPoint3D { [x*cos(angle),0,z*sin(angle)] }
  func seatPositions(row: Int) -> [CourtPoint3D] {
    let radius = 0.90+Float(row)*0.89
    let count = max(2,Int(radius * .pi / (2*0.74)))
    return (0..<count).compactMap { index in
      let angle = (Float(index)+0.5) * (.pi/2)/Float(count)
      // Leave a stair aisle through the centre of each fan.
      guard abs(angle - .pi/4)*radius > 0.52 else { return nil }
      return center+outward(angle)*radius+[0,2.77+Float(row)*0.48,0]
    }
  }
  static let all = [TerraceCorner(x:-1,z:-1),TerraceCorner(x:1,z:-1),
                    TerraceCorner(x:-1,z:1),TerraceCorner(x:1,z:1)]
}

/// Each three-dimensional seating section selects the corresponding view of
/// sixteen individual spectators. One mesh holds a section's entire audience.
@MainActor final class GrandstandAudience {
  private static let appearances = 16
  /// A stand can extend into view while its middle is outside the picture.
  /// Test its full seating bounds against the five camera planes.
  struct ViewCone {
    let forward: CourtPoint3D
    let slopes: SIMD2<Float>
    let planes: [CourtPoint3D]
    init(rotation: simd_quatf, verticalFOV: Float, aspect: Float) {
      let front = rotation.act([0,0,-1]), right = rotation.act([1,0,0]), up = rotation.act([0,1,0])
      let y = tan(verticalFOV * .pi/360), x = y*aspect
      forward = front
      slopes = [x,y]
      planes = [front,front*x+right,front*x-right,front*y+up,front*y-up]
    }
    func sees(_ offset: CourtPoint3D, halfSize: CourtPoint3D) -> Bool {
      for n in planes where simd_dot(n,offset)+simd_dot(simd_abs(n),halfSize) < 0 { return false }
      return true
    }
  }

  private struct Seat {
    let center: CourtPoint3D
    let appearance: Int
    let scale: Float
    let lean: Float
  }
  @MainActor private final class Section {
    let entity = ModelEntity()
    let seats: [Seat]
    let middle, boundsCenter, halfSize: CourtPoint3D
    let facing: Float
    var bearing = -1
    let end: Int
    let id: Int
    init(seats: [Seat], facing: Float, id: Int, end: Int) {
      self.end = end
      self.id = id
      self.seats = seats
      self.middle = seats.reduce(.zero) { $0+$1.center }/Float(seats.count)
      var lo = seats[0].center, hi = lo
      for seat in seats { lo = simd_min(lo,seat.center); hi = simd_max(hi,seat.center) }
      boundsCenter = (lo+hi)*0.5+[0,0.62,0]
      halfSize = (hi-lo)*0.5+[1.3,1.48,1.3]
      self.facing = facing
    }
  }

  private static let map: TextureResource? = {
    guard let image = UIImage(named:"grandstand-spectators")?.cgImage else { return nil }
    return try? TextureResource.generate(from:image,options:.init(semantic:.color))
  }()
  private static let standingMap: TextureResource? = {
    guard let image = UIImage(named:"grandstand-ovation")?.cgImage else { return nil }
    return try? TextureResource.generate(from:image,options:.init(semantic:.color))
  }()
  private static let lifeMap: TextureResource? = {
    guard let image = UIImage(named:"grandstand-life")?.cgImage else { return nil }
    return try? TextureResource.generate(from:image,options:.init(semantic:.color))
  }()
  private static let riseMap: TextureResource? = {
    guard let image = UIImage(named:"grandstand-rise")?.cgImage else { return nil }
    return try? TextureResource.generate(from:image,options:.init(semantic:.color))
  }()
  private static let meshes: NSCache<NSNumber, MeshResource> = {
    let cache = NSCache<NSNumber, MeshResource>()
    cache.countLimit = 480
    cache.totalCostLimit = 24*1024*1024
    return cache
  }()
  let root = Entity()
  private let material: UnlitMaterial
  private lazy var ovationMaterial: UnlitMaterial = {
    var standing = material
    standing.color.texture = Self.standingMap.map { .init($0) }
    return standing
  }()
  private lazy var lifeMaterial: UnlitMaterial = {
    var seated = material
    seated.color.texture = Self.lifeMap.map { .init($0) }
    return seated
  }()
  private lazy var riseMaterial: UnlitMaterial = {
    var rising = material
    rising.color.texture = Self.riseMap.map { .init($0) }
    return rising
  }()
  private var sections: [Section] = []
  private var lastEye: CourtPoint3D?
  private var lastView: ViewCone?
  private var hiddenEnd: Int?
  private var lastBeat = -1
  private var lastTrackingTick = -1
  private var lastGallerySeed: UInt32?

  static var available: Bool { map != nil }

  init?(night: Bool) {
    guard let map = Self.map else { return nil }
    var fabric = UnlitMaterial()
    fabric.color = .init(tint:UIColor(white:night ? 0.73 : 0.90,alpha:1),texture:.init(map))
    fabric.opacityThreshold = 0.46
    if #available(iOS 18, *) { fabric.faceCulling = .none }
    material = fabric
    var seed: UInt32 = 93
    func sample() -> UInt32 {
      seed = (1664525 &* seed) &+ 1013904223
      return seed >> 8
    }
    for end in 0..<4 {
      let along = end >= 2
      let outward: CourtPoint3D = along ? [end == 2 ? -1 : 1,0,0] : [0,0,end == 0 ? -1 : 1]
      let across: CourtPoint3D = along ? [0,0,1] : [1,0,0]
      let edge = CourtPoint3D(4.115,0,11.885)+outward*(along ? 15.115 : 21.885)
      let count = along ? 58 : 40, yaw = atan2(outward.x,outward.z)
      for first in stride(from:0,to:count,by:12) {
        var people: [Seat] = []
        var previousRow = [Int:Int]()
        for row in 0..<7 {
          var rowLooks = [Int:Int]()
          var previous = -1
          let center = edge+outward*(0.9+Float(row)*0.89)+[0,2.35+Float(row)*0.48+0.42,0]
          for i in (first+1)..<min(first+12,count) {
            let x = (Float(i)+0.5-Float(count)*0.5)*0.74
            let excluded = [previous,rowLooks[i-2],rowLooks[i-3],previousRow[i-1],previousRow[i],previousRow[i+1]].compactMap { $0 }
            let choices = (0..<Self.appearances).filter { !excluded.contains($0) }
            let appearance = choices[Int(sample())%choices.count]
            previous = appearance
            rowLooks[i] = appearance
            let seat = Seat(center:center+across*x,appearance:appearance,
                            scale:0.88+Float(sample()%24)*0.01,lean:Float(Int(sample()%9)-4)*0.011)
            if sample()%100 >= 6 { people.append(seat) }
          }
          previousRow = rowLooks
        }
        guard !people.isEmpty else { continue }
        let section = Section(seats:people,facing:yaw,id:sections.count,end:end)
        sections.append(section)
        if #available(iOS 18, *) { section.entity.components.set(DynamicLightShadowComponent(castsShadow:false)) }
        root.addChild(section.entity)
      }
    }
    for corner in TerraceCorner.all {
      let seats = (0..<7).flatMap { row in corner.seatPositions(row:row).map { center in
        Seat(center:center,appearance:Int(sample()%UInt32(Self.appearances)),scale:0.88+Float(sample()%24)*0.01,
             lean:Float(Int(sample()%9)-4)*0.011)
      } }
      let section = Section(seats:seats,facing:atan2(corner.x,corner.z),id:sections.count,end:corner.baseline)
      if #available(iOS 18, *) { section.entity.components.set(DynamicLightShadowComponent(castsShadow:false)) }
      sections.append(section)
      root.addChild(section.entity)
    }
    face(camera:[4.115,3,28])
  }

  func hideBaselineStand(_ end: Int?) {
    guard end != hiddenEnd else { return }
    hiddenEnd = end
    lastEye = nil
    for section in sections { section.entity.isEnabled = section.end != end }
  }

  func face(camera: CourtPoint3D, view: ViewCone? = nil, ovation: Double? = nil, reduceMotion: Bool = false, fullOvation: Bool = false,
            netGreeting: Bool = false, longRally: Bool = false, ball: CourtPoint3D? = nil, clock: Double = 0,
            gallery: MatchFlyover.Gallery? = nil) {
    let beat = ovation.map { reduceMotion ? 0 : Int($0 * 7) } ?? -1
    let displayBeat = beat < 0 ? -1 : beat*4+(netGreeting ? 3 : fullOvation ? 2 : longRally ? 1 : 0)
    let track = !reduceMotion && ball != nil && beat < 0 && Self.lifeMap != nil
    let cheering = reduceMotion ? nil : gallery
    let tick = cheering != nil ? Int(clock*7) : track ? Int(clock*4) : -1
    let sameView: Bool
    if let view, let lastView {
      sameView = simd_dot(view.forward,lastView.forward)>0.9998 && simd_distance_squared(view.slopes,lastView.slopes)<0.00002
    } else { sameView = view == nil && lastView == nil }
    if sameView, lastGallerySeed == cheering?.seed, tick == lastTrackingTick, displayBeat == lastBeat, let previous = lastEye,
       simd_distance_squared(camera,previous)<0.16 { return }
    lastGallerySeed = cheering?.seed
    lastBeat = displayBeat
    lastTrackingTick = tick
    lastEye = camera
    lastView = view
    for section in sections where section.entity.isEnabled {
      if let view, !view.sees(section.boundsCenter-camera,halfSize:section.halfSize) { continue }
      let toEye = camera-section.middle
      let toLocal = simd_quatf(angle:-section.facing,axis:[0,1,0])
      let local = toLocal.act(toEye)
      let radians = atan2(local.x,-local.z)
      let angle = (Int((radians/(.pi/4)).rounded())+8)%8
      var pose = 0
      let delay = section.id % 4
      // At the highest altitude a fan is only a few pixels tall. Keep the
      // camera-facing seats but defer the animated atlas until the descent.
      if let cheering, camera.y < 108, Self.standingMap != nil {
        let offset = section.middle - MatchFlyover.center
        let bearing = atan2(Double(offset.x),Double(offset.z))
        switch cheering.response(section:section.id,bearing:bearing,seconds:clock) {
        case .watching: break
        case .applause(let frame): pose = 1+frame
        case .wave(let stage):
          // Reuse a small sequence of seated, rising and standing meshes.
          let frames = [0,4,8,12,15,18,21,24,27,30,33]
          pose = 33+frames[min(frames.count-1,stage/3)]
        }
      } else if beat >= 0, Self.standingMap != nil, reduceMotion || beat >= delay {
        let stage = reduceMotion ? 2 : min(2,max(0,(beat-delay)/3))
        if netGreeting {
          pose = 9+stage*8+(beat+section.id)%8
        } else if longRally && !fullOvation {
          // Start with nearby hands, fill adjacent rows, then let people
          // settle independently while some of the seated fans keep clapping.
          let age = reduceMotion ? 14 : beat-delay
          pose = 33+min(33,max(0,age))
        } else {
          pose = (fullOvation ? 5 : 1)+(beat+section.id)%4
        }
      } else if track, let ball {
        let gaze = toLocal.act(ball-section.middle)
        let yaw = atan2(-gaze.x,-gaze.z)
        if abs(yaw) > 0.19+Float(section.id%3)*0.055 { pose = yaw < 0 ? 67 : 68 }
      }
      let pitch = atan2(toEye.y,max(0.001,hypot(toEye.x,toEye.z)))
      let tier = pitch < 0.39 ? 0 : pitch < 0.98 ? 1 : 2
      let poseCount = 69
      let bearing = (tier*8+angle)*poseCount+pose
      if section.bearing == bearing { continue }
      let key = NSNumber(value:section.id*24*poseCount+bearing)
      let cached = Self.meshes.object(forKey:key)
      if let mesh = cached ?? mesh(section,angle:angle,pose:pose,tier:tier) {
        if cached == nil { Self.meshes.setObject(mesh,forKey:key,cost:section.seats.count*128) }
        section.entity.model = .init(mesh:mesh,materials:[material,ovationMaterial,lifeMaterial,riseMaterial])
        section.bearing = bearing
      }
    }
  }

  private func mesh(_ section: Section, angle: Int, pose: Int, tier: Int) -> MeshResource? {
    let y = Float(angle)*Float.pi/4-section.facing
    let right = CourtPoint3D(-cos(y),0,-sin(y))
    let pitch:Float = [0.096,0.68,1.27][tier]
    let vertical = CourtPoint3D(-sin(y)*sin(pitch),cos(pitch),cos(y)*sin(pitch))
    var positions: [CourtPoint3D] = [], uv: [SIMD2<Float>] = [], indices: [UInt32] = []
    let inward = CourtPoint3D(-sin(section.facing),0,-cos(section.facing))
    var faceMaterials: [UInt32] = []
    for (index, seat) in section.seats.enumerated() {
      let seed = UInt32(index+section.id*97+1) &* 2654435761
      let share = Int((seed >> 19)%100)
      let long = (33...66).contains(pose), greeting = (9...32).contains(pose)
      let tracking = pose >= 67
      let standing: Bool
      var riseFrame: Int?
      let age = pose-33
      if long {
        let start = 1+Int((seed>>7)%8), end = 21+Int((seed>>13)%8)
        let rises = share < 55 && age >= start && age < end+3
        if rises, Self.riseMap != nil {
          if age < start+3 { riseFrame = age == start ? 0 : 1 }
          else if age >= end { riseFrame = age == end ? 1 : 0 }
        }
        standing = rises && riseFrame == nil
      }
      else if greeting { standing = share < [35,60,85][(pose-9)/8] }
      else { standing = (5...8).contains(pose) || ((1...4).contains(pose) && share < 14) }
      let uprightFrame = standing || riseFrame != nil
      let halfHeight:Float = uprightFrame ? 1.02 : 0.715
      let phase = (pose+seat.appearance+section.id)%4
      let bounce: Float = (5..<9).contains(pose) ? [0,0.09,0.18,0.09][phase] : 0
      // Upright spectators stand in the footwell in front of their chair.
      // Intersecting the billboard with the seat pan cut both legs in half.
      let towardCourt: Float = standing ? 0.47 : riseFrame == 1 ? 0.435 : riseFrame == 0 ? 0.388 : 0.35
      let centerHeight: Float = uprightFrame ? 0.94 : 0.65
      let center = seat.center+inward*towardCourt+[0,centerHeight*seat.scale-0.42+bounce,0]+right*seat.lean
      let w = right*(halfHeight*2/3*seat.scale), h = vertical*halfHeight*seat.scale
      let base = UInt32(positions.count)
      positions += [center-w-h,center+w-h,center+w+h,center-w+h]
      let tick = (pose+Int((seed >> 12)%8)) & 7
      let patterns = [0b00110011,0b00111000,0b10110010,0b10011000]
      let clap = patterns[Int((seed >> 23)%4)] & (1 << tick) != 0
      let count = Self.appearances
      var atlas = 0, tile = seat.appearance, columns = Float(count)
      if let riseFrame {
        atlas = 3; columns = Float(count*2); tile += riseFrame*count
      } else if standing {
        atlas = 1; columns = Float(count*2); tile += clap ? count : 0
      } else if Self.lifeMap != nil {
        if tracking && share < 78 {
          atlas = 2; columns = Float(count*4); tile += (pose-67)*count
        } else if !tracking && pose > 0 && share < (long ? min(94,max(12,min(age*22+16,(33-age)*15))) : greeting ? 92 : 36) {
          atlas = 2; columns = Float(count*4); tile += clap ? count*3 : count*2
        }
      }
      faceMaterials += [UInt32(atlas),UInt32(atlas)]
      let u = Float(tile)/columns, v = Float(tier*8+angle)/24
      let u0 = u+0.0005, u1 = u+1/columns-0.0005
      let v0 = 1-v-1.0/24+0.0006, v1 = 1-v-0.0006
      uv += [[u0,v0],[u1,v0],[u1,v1],[u0,v1]]
      indices += [base,base+1,base+2,base,base+2,base+3]
    }
    var data = MeshDescriptor()
    data.positions = .init(positions); data.textureCoordinates = .init(uv); data.primitives = .triangles(indices)
    data.materials = .perFace(faceMaterials)
    return try? MeshResource.generate(from:[data])
  }
}
