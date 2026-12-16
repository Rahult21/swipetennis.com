import Foundation
import simd

/// Art is selected at display time, so even older trophies keep their original identity.
enum AwardDesign: String, CaseIterable {
  case sunrise = "Harbor Sunrise", bloom = "Clay Blossom", braid = "Garden Braid", beacon = "Midnight Beacon"
  case wave = "Southern Swell", comet = "Solar Orbit", arches = "Terrace Arches", helix = "Copper Helix"
  case meadow = "Meadow Fan", diamond = "Linden Knot", rivers = "River Bend", skyline = "Night Skyline"
  case summit = "Four Peaks"

  static func journey(_ event: GrandSlam) -> Self {
    switch event {
    case .australian: .sunrise
    case .french: .bloom
    case .wimbledon: .braid
    case .us: .beacon
    }
  }

  static func tour(_ id: String) -> Self? {
    if let major = GrandSlam(rawValue:id) {
      switch major {
      case .australian: return .comet
      case .french: return .helix
      case .wimbledon: return .diamond
      case .us: return .skyline
      }
    }
    switch id {
    case ProTourStop.coast.id: return .wave
    case ProTourStop.rome.id: return .arches
    case ProTourStop.meadow.id: return .meadow
    case ProTourStop.ohio.id: return .rivers
    case ProTourStop.finals.id: return .summit
    default: return nil
    }
  }

  var enamel: SIMD3<Float> {
    switch self {
    case .sunrise, .comet: [0.03,0.78,0.81]
    case .bloom, .helix: [0.97,0.33,0.15]
    case .braid, .diamond: [0.04,0.65,0.44]
    case .beacon, .skyline: [0.24,0.40,0.98]
    case .wave: [0.06,0.62,0.95]
    case .arches: [0.88,0.22,0.12]
    case .meadow: [0.52,0.79,0.18]
    case .rivers: [0.03,0.69,0.74]
    case .summit: [0.62,0.33,0.95]
    }
  }

  /// Smooth lofts, sweeping ribbons and cut facets. Coordinates share a plinth at y = 0.
  func sculpture() -> [AwardMesh] {
    let metal = AwardMesh([1,0.76,0.34],metallic:0.78)
    let color = AwardMesh(enamel,metallic:0.34)
    let base = AwardMesh([0.075,0.111,0.18],metallic:0.42)
    base.turn([(0,0.24),(0.014,0.264),(0.03,0.264),(0.11,0.238),(0.124,0.228)])
    metal.turn([(0.012,0.264),(0.018,0.269),(0.032,0.269),(0.037,0.263)])
    metal.turn([(0.097,0.244),(0.108,0.247),(0.127,0.236),(0.14,0.18),(0.14,0.001)])
    color.turn([(0.048,0.261),(0.062,0.257)])
    let pi = Float.pi
    let sides: [Float] = [-1,1]
    switch self {
    case .sunrise:
      for s in sides {
        metal.stroke(0.056,0.009) { t in
          [s*(0.045+0.26*sin(2.8*t)),0.13+0.86*t,0.07*s*t]
        }
      }
      metal.turn([(0.13,0.10),(0.32,0.038),(0.47,0.10)])
      color.gem([0,0.64,0],0.208)
      metal.orbit([0,0.64,0],0.212,0.016,tilt:0.32,depth:0.96)
    case .bloom:
      // Seven folded petals open at different heights around a pollen bead.
      metal.turn([(0.13,0.14),(0.24,0.07),(0.47,0.05),(0.61,0.10)])
      metal.gem([0,0.68,0],0.13)
      for i in 0..<7 {
        let a = Float(i)*2*pi/7
        let height: Float = i.isMultiple(of:2) ? 0.71 : 0.61
        color.blade(angle:a,twist:0.68,start:0.22,height:height,spread:0.34,width:0.134,rim:metal)
      }
    case .braid:
      for i in 0..<3 {
        color.blade(angle:Float(i)*2*pi/3,twist:3.2,start:0.13,height:0.91,
                    spread:0.224,width:0.114,rim:metal,closed:true)
      }
      metal.gem([0,1.008,0],0.052)
    case .beacon:
      // Octagonal lantern with a deep waist and contrasting ridges.
      for i in 0..<8 {
        let a = Float(i)*pi/4
        let o = SIMD3<Float>(cos(a),0,sin(a))
        color.spire(x:0.145*o.x,z:0.145*o.z,bottom:0.13,top:0.80,
                    width:0.086,drift:0.075*o.x,depth:0.075*o.z)
        metal.stroke(0.022,0.012) { t in o*(0.233+0.062*t)+[0,0.14+0.59*t,0] }
        metal.stroke(0.018,0.010) { t in o*(0.295*(1-t))+[0,0.73+0.326*t,0] }
      }
      metal.turn([(0.13,0.065),(0.75,0.046),(0.81,0.11)])
      metal.gem([0,0.864,0],0.104)
    case .wave:
      for i in 0..<3 {
        let f = Float(i)
        let m = i == 1 ? metal : color
        m.stroke(0.092,0.012) { t in
          let a = t*4.35
          return [0.075-0.32*sin(a),0.173+(0.35-0.052*f)*(1-cos(a)),(f-1)*0.11]
        }
      }
      metal.gem([0.328,0.684,-0.11],0.064)
    case .comet:
      metal.turn([(0.12,0.13),(0.27,0.06),(0.43,0.023),(0.52,0.09)])
      color.gem([0,0.59,0],0.172)
      for s in sides {
        (s < 0 ? color : metal).orbit([0,0.59,0],0.419,0.029,tilt:s*0.53,depth:0.81)
      }
      // A crossbar through the small of both tilted rings ties them to the stem.
      metal.stroke(0.019,0.019) { t in [0,0.235,0.184-0.368*t] }
      metal.gem([0.206,0.95,0],0.058)
    case .arches:
      for i in 0..<3 {
        let f = Float(i)
        let w: Float = 0.215-0.041*f
        let h: Float = 0.62-0.092*f
        (i == 1 ? metal : color).stroke(0.049,0.049) { t in
          let a = pi*min(1,max(0,(t-0.33)/0.34))
          return [-w*cos(a),0.134+h*min(1,min(t,1-t)/0.33)+w*sin(a),0.10*(1-f)]
        }
      }
      metal.gem([0,0.785,-0.005],0.071)
    case .helix:
      metal.turn([(0.12,0.12),(0.26,0.034),(0.82,0.028),(0.89,0.08)])
      for i in 0..<2 {
        let phase = Float(i)*pi
        color.blade(angle:phase,twist:6.05,start:0.13,height:0.8,spread:0.266,width:0.153,rim:metal,closed:true)
      }
      metal.gem([0,0.954,0],0.097)
    case .meadow:
      for i in -2...2 {
        let f = Float(i)
        (i.isMultiple(of:2) ? color : metal).stroke(0.056,0.007) { t in
          [f*(0.055+0.125*t)+0.046*sin(pi*t),0.124+t*(0.875-0.092*abs(f)),0.065*cos(pi*f)]
        }
      }
    case .diamond:
      for s in sides {
        let m = s > 0 ? color : metal
        for side in sides {
          m.stroke(0.052,0.021) { t in
            let width = 1-abs(2*t-1)
            return [side*0.313*width,0.138+0.89*t,0.11*s*cos(2*pi*t)]
          }
        }
      }
      metal.stroke(0.014,0.014) { t in [0,0.13+0.89*t,-0.094] }
      color.spire(x:0,z:-0.10,bottom:0.41,top:0.755,width:0.116)
    case .rivers:
      for s in sides {
        (s < 0 ? color : metal).stroke(0.10,0.023) { t in
          let bend = sin(1.7*pi*t+0.74)
          return [s*(0.12+0.19*t)*bend,0.132+0.854*t,0.09*s]
        }
      }
      metal.stroke(0.018,0.012) { t in [0,0.56+0.15*t,0] }
      color.gem([0,0.724,0],0.12)
    case .skyline:
      for i in -2...2 {
        let f = Float(i)
        let heights: [Float] = [0.59,0.80,1.055,0.714,0.50]
        let top = heights[i+2]
        color.spire(x:f*0.083,z:0,bottom:0.13,top:top,width:0.079,drift:f*0.054)
        metal.stroke(0.013,0.006) { t in
          let depth: Float = t <= 0.69 ? 0.046+0.033*t : 0.069*(1-t)/0.31
          return [f*(0.083+0.054*t),0.13+(top-0.13)*t,-depth]
        }
      }
    case .summit:
      for i in 0..<4 {
        let a = Float(i)*pi/2+0.58
        metal.blade(angle:a,twist:0.86,start:0.13,height:0.84,spread:0.364,width:0.115,rim:color)
      }
      color.spire(x:0,z:0,bottom:0.134,top:1.052,width:0.141)
    }
    return [base,metal,color]
  }
}

final class AwardMesh {
  typealias Point = SIMD3<Float>
  let tint: Point
  let metallic: Float
  private(set) var vertices = [Point]()
  private(set) var normals = [Point]()
  private(set) var indices = [UInt32]()
  init(_ tint: Point, metallic: Float) { self.tint = tint; self.metallic = metallic }

  // Join successive cross sections with a shared seam and continuous normals.
  private func ring(_ row: Int, _ count: Int, _ sample: (Float) -> (Point,Point)) {
    let first = UInt32(vertices.count), n = UInt32(count)
    for i in 0..<count {
      let (p,normal) = sample(2 * .pi * Float(i) / Float(count))
      vertices.append(p)
      normals.append(simd_normalize(normal))
      if row > 0 {
        let a = first+UInt32(i), b = first+UInt32((i+1)%count)
        indices += [a-n,a,b,b,b-n,a-n]
      }
    }
  }

  func turn(_ profile: [(Float,Float)]) {
    for (i,(h,r)) in profile.enumerated() {
      let lo = profile[max(0,i-1)], hi = profile[min(profile.count-1,i+1)]
      ring(i,48) { a in
        let radial = Point(cos(a),0,sin(a))
        return (radial*r+[0,h,0],radial*(hi.0-lo.0)+[0,lo.1-hi.1,0])
      }
    }
  }

  func gem(_ center: Point, _ radius: Float) {
    for i in 0...22 {
      let b = Float.pi*(Float(i)/22-0.5)*0.999
      ring(i,36) { a in
        let normal = Point(cos(a)*cos(b),sin(b),sin(a)*cos(b))
        return (center+radius*normal,normal)
      }
    }
  }

  func stroke(_ start: Float, _ end: Float, path: (Float) -> Point) {
    let steps = 64
    let centers = (0...steps).map { path(Float($0)/Float(steps)) }
    let open = simd_distance(centers[0],centers[steps]) > 0.0001
    var u = Point(0,0,1)
    for (i,p) in centers.enumerated() {
      let t = Float(i)/Float(steps)
      let axis = simd_normalize(centers[min(i+1,steps)]-centers[max(0,i-1)])
      if abs(simd_dot(axis,u)) > 0.999 { u = [1,0,0] }
      let v = simd_normalize(simd_cross(u,axis))
      u = simd_cross(axis,v)
      let radius = start+(end-start)*t
      if open && i == 0 {
        ring(0,12) { a in (p-axis*0.001+(u*cos(a)+v*sin(a))*0.0001,-axis) }
      }
      ring(i+(open ? 1 : 0),12) { a in
        let normal = u*cos(a)+v*sin(a)
        return (p+normal*radius,normal)
      }
      if open && i == steps {
        ring(i+2,12) { a in (p+axis*0.001+(u*cos(a)+v*sin(a))*0.0001,axis) }
      }
    }
  }

  func orbit(_ center: Point, _ radius: Float, _ tube: Float, tilt: Float, depth: Float) {
    stroke(tube,tube) { t in
      let a = t*2*Float.pi
      let x = cos(a)*cos(depth)
      let y = sin(a)
      return center + Point(x*cos(tilt)-y*sin(tilt),x*sin(tilt)+y*cos(tilt),cos(a)*sin(depth))*radius
    }
  }

  func blade(angle: Float, twist: Float, start: Float, height: Float, spread: Float,
             width: Float, rim: AwardMesh, closed: Bool = false) {
    func section(_ t: Float) -> (Point,Point,Point,Float) {
      let a = angle+twist*t
      let n = Point(cos(a),0,sin(a)), side = Point(-sin(a),0,cos(a))
      let r = closed ? 0.034+spread*sin(t * .pi) : 0.054+spread*t*0.90
      return (n*r+[0,start+t*height,0],n,side,0.004+width*sin(t * .pi))
    }
    for row in 0...48 {
      let t = Float(row)/48
      let (p,n,side,w) = section(t)
      let axis = section(t+0.001).0-section(t-0.001).0
      let front = simd_normalize(simd_cross(axis,side))
      ring(row,16) { a in
        let normal = front*cos(a)+side*0.28*sin(a)
        return (p+n*(w*0.28*cos(a))+side*(w*sin(a)),normal)
      }
    }
    rim.stroke(0.011,0.008) { t in
      let (p,_,side,w) = section(t)
      return p+side*w
    }
  }

  func spire(x: Float,z: Float,bottom: Float,top: Float,width: Float,drift: Float = 0,depth: Float = 0) {
    let foot = Point(x,bottom,z)
    let tip = Point(x+drift,top,z+depth)
    let shoulder = foot+(tip-foot)*0.69
    for i in 0..<6 {
      func edge(_ j: Int) -> Point {
        let a = Float(j) * .pi/3
        return [width*cos(a),0,width*sin(a)]
      }
      let a = edge(i), b = edge(i+1)
      let l = foot+a*0.66, r = foot+b*0.66, p = shoulder+a, q = shoulder+b
      for points in [[l,p,q],[l,q,r],[p,tip,q]] {
        let normal = simd_normalize(simd_cross(points[1]-points[0],points[2]-points[0]))
        let first = UInt32(vertices.count)
        vertices += points
        normals += [normal,normal,normal]
        indices += [first,first+1,first+2]
      }
    }
  }
}

/// Stable across renames and app upgrades. Only the compact display label abbreviates the UUID.
struct AwardEdition {
  let series, event: String
  let run: UUID
  var id: String { "\(series)/\(event)/\(run.uuidString)" }
  var shortID: String { "\(series) · \(event.uppercased()) · \(run.uuidString.prefix(8))" }

  static func season(_ date: Date) -> String {
    var calendar = Calendar(identifier:.gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT:0)!
    return "\(calendar.component(.year,from:date)) · Season \((calendar.component(.month,from:date)-1)/3+1)"
  }
}

extension SlamTrophy {
  var edition: AwardEdition { AwardEdition(series:"MAJ",event:event.rawValue,run:id) }
  var editionLabel: String { "\(AwardEdition.season(wonAt)) · \(edition.shortID)" }
}

extension SoloCareer {
  func seasonLabel(_ id: UUID) -> String {
    let past = pastTours ?? []
    let index = past.firstIndex { $0.id == id }
    let number = past.count - (index ?? -1)
    let count = index.map { past[$0].receipts.count } ?? tour?.calendar.count ?? 0
    return "\(count > 2 ? "Express" : "Pilot") · Season \(number)"
  }
}
