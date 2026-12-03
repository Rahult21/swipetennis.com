import RealityKit
import UIKit

/// Batched court architecture inspired by open-air tennis venues.
@MainActor enum ArenaPromenade {
  static func build(in scenery: Entity, venue: TennisVenue) {
    let coastal = venue == .harbor || venue == .night
    let night = venue == .night
    let trim: UIColor
    switch venue {
    case .harbor: trim = UIColor(red: 0.025, green: 0.47, blue: 0.51, alpha: 1)
    case .mesa: trim = UIColor(red: 0.66, green: 0.33, blue: 0.21, alpha: 1)
    case .lawn: trim = UIColor(red: 0.16, green: 0.37, blue: 0.27, alpha: 1)
    case .night: trim = UIColor(red: 0.25, green: 0.31, blue: 0.58, alpha: 1)
    }

    let concrete = ReplayMeshLines(), rails = ReplayMeshLines(), accent = ReplayMeshLines()
    let foliage = ReplayMeshLines(), shadedLeaves = ReplayMeshLines(), trunks = ReplayMeshLines()
    let fabric = ReplayMeshLines(), water = ReplayMeshLines(), spray = ReplayMeshLines()
    let center: CourtPoint3D = [4.115, 0, 11.885]
    for end in 0..<4 {
      let side = end >= 2
      let sign: Float = end.isMultiple(of: 2) ? -1 : 1
      let outward: CourtPoint3D = side ? [sign, 0, 0] : [0, 0, sign]
      let across: CourtPoint3D = side ? [0, 0, 1] : [1, 0, 0]
      let wall = center + outward * (side ? 15.115 : 21.885)
      let count = side ? 58 : 40
      let width = Float(count) * 0.74
      func size(_ w: Float, _ h: Float, _ d: Float) -> CourtPoint3D { side ? [d, h, w] : [w, h, d] }
      func at(_ depth: Float, _ y: Float, _ x: Float = 0) -> CourtPoint3D {
        wall + outward * depth + across * x + [0, y, 0]
      }
      // Real stair aisles, walkway rails and a coloured fascia cap the seating bowl.
      for lane in stride(from: 12, to: count, by: 12) {
        let x = (Float(lane) + 0.5) * 0.74 - width / 2
        for tread in 0..<13 {
          let v = Float(tread) / 2
          let y = 2.43 + v * 0.48
          concrete.box(center: at(0.67 + v * 0.89, y, x), size: size(0.66, 0.15, 0.47))
          if tread.isMultiple(of: 2) {
            let p = at(0.64 + v * 0.89, y + 0.08, x - 0.31)
            rails.line(p, p + [0, 0.84, 0], radius: 0.022)
            if tread < 12 { rails.line(p + [0, 0.84, 0], p + outward * 0.89 + [0, 1.32, 0], radius: 0.026) }
          }
        }
      }
      for station in stride(from: -width / 2, through: width / 2, by: 1.68) {
        rails.line(at(6.98, 5.40, station), at(6.98, 6.37, station), radius: 0.033)
      }
      for y: Float in [5.56, 6.36] { rails.line(at(6.98, y, -width / 2), at(6.98, y, width / 2), radius: 0.034) }
      accent.box(center: at(7.15, 5.17), size: size(width, 0.31, 0.22))

      // Low planting beds frame the entries without covering the court signs.
      for x: Float in [-11.6, 11.6] {
        let pot = at(side ? -1.4 : 8.8, 0.32, x)
        concrete.box(center: pot, size: size(3.3, 0.64, 0.83))
        accent.box(center: pot + [0, 0.29, 0], size: size(3.37, 0.10, 0.90))
        for i in 0..<8 {
          let d = Float(i)
          let r = 0.32 + 0.06 * sin(d * 2.7)
          foliage.oval(pot + across * (d * 0.40 - 1.41) + [0, 0.51 + 0.10 * cos(d), 0],
                       radii: [r, r * 0.73, r])
        }
      }
      if !side {
        // Mast and cables behind the canopies leave the seats and open sky visible.
        if venue == .harbor {
          for x: Float in [-10.5, 10.5] {
            let top = at(9.35, 12.5, x)
            rails.line(at(9.35, 1, x), top, radius: 0.101)
            for anchor: Float in [-4.65, 0.65, 4.4] {
              rails.line(top, at(6.92, 7.8, x + anchor), radius: 0.021)
            }
          }
        }
        for x: Float in [-9.2, -5.35, 5.35, 9.2] {
          let hub = at(10.35, 2.40, x)
          rails.line(hub - [0, 2.33, 0], hub + [0, 0.26, 0], radius: 0.043)
          accent.oval(hub - [0, 1.53, 0], radii: [0.73, 0.035, 0.73])
          for sector in 0..<8 {
            let a = Float(sector) * .pi / 4, b = Float(sector + 1) * .pi / 4
            let p = hub + [1.62 * cos(a), 0, 1.62 * sin(a)]
            let q = hub + [1.62 * cos(b), 0, 1.62 * sin(b)]
            let apex = hub + [0, 0.43, 0]
            let canopy = sector.isMultiple(of: 2) ? fabric : accent
            canopy.panel(apex, p, q, apex, facing: [0, 1, 0])
            canopy.panel(q, p, apex, q, facing: [0, -1, 0])
          }
        }
        if coastal {
          let pool = at(13.25, 0.09)
          concrete.box(center: pool, size: size(10.8, 0.18, 2.55))
          water.box(center: pool + [0, 0.10, 0], size: size(10.25, 0.02, 2.04))
          for jet: Float in [-3.8, -1.9, 0, 1.9, 3.8] {
            let base = pool + across * jet + [0, 0.13, 0]
            spray.line(base, base + [0, 0.61 + 0.19 * cos(jet), 0], radius: 0.021)
            spray.oval(base, radii: [0.28, 0.016, 0.20])
          }
        }
      }
    }

    if coastal {
      for x: Float in [-15.5, 23.7] { for z: Float in [-15.4, -10.9, 33.8, 39.1] {
        let top = CourtPoint3D(x + 0.26 * sin(z), 5.75 + 0.48 * cos(z), z)
        let base = CourtPoint3D(x, 0, z)
        for segment in 0..<6 {
          let t = Float(segment) / 6
          let p = base + (top - base) * t
          let q = base + (top - base) * (t + 1 / 6)
          trunks.line(p, q, radius: 0.19 - t * 0.10)
        }
        for layer in 0..<2 { for frond in 0..<8 {
          let angle = (Float(frond) + Float(layer) * 0.5) * .pi / 4 + z * 0.23
          let direction: CourtPoint3D = [cos(angle), 0, sin(angle)]
          let tangent: CourtPoint3D = [-sin(angle), 0, cos(angle)]
          let length: Float = layer == 0 ? 2.36 : 1.79
          func spine(_ t: Float) -> CourtPoint3D {
            top + direction * (t * length) + [0, (layer == 0 ? 0.56 : 0.95) * sin(.pi * t * 0.87) - t*t*0.23, 0]
          }
          let leaf = frond.isMultiple(of: 2) ? foliage : shadedLeaves
          for i in 0..<6 {
            let a = Float(i) / 6, b = Float(i + 1) / 6
            let p = spine(a), q = spine(b)
            let breadth = tangent * (0.28 * sin(.pi * b))
            leaf.panel(p - breadth, q - breadth * 0.74, q + breadth * 0.74, p + breadth, facing: [0, 1, 0])
            leaf.panel(p + breadth, q + breadth * 0.74, q - breadth * 0.74, p - breadth, facing: [0, -1, 0])
          }
        } }
      } }
    }
    scenery.addChild(concrete.model(color: night ? UIColor(white: 0.32, alpha: 1) : UIColor(white: 0.74, alpha: 1)))
    scenery.addChild(rails.model(color: night ? UIColor(white: 0.64, alpha: 1) : .lightGray))
    scenery.addChild(accent.model(color: trim))
    scenery.addChild(foliage.model(color: UIColor(red: 0.19, green: 0.35, blue: 0.135, alpha: 1)))
    scenery.addChild(fabric.model(color: UIColor(white: 0.89, alpha: 1)))
    if coastal {
      scenery.addChild(shadedLeaves.model(color: UIColor(red: 0.12, green: 0.27, blue: 0.10, alpha: 1)))
      scenery.addChild(trunks.model(color: UIColor(red: 0.38, green: 0.32, blue: 0.22, alpha: 1)))
      scenery.addChild(water.model(color: UIColor(red: 0.11, green: 0.41, blue: 0.51, alpha: 1)))
      scenery.addChild(spray.model(color: .white))
    }
  }
}
