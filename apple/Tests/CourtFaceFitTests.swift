import XCTest
@testable import TennisCore

final class CourtFaceFitTests: XCTestCase {
  func testOnlySharedMensHeadsChange() {
    let men: Set<AthleteModel> = [.man,.nico,.ellis,.finn,.midnightBlue,.remy,.ilan,.luca,.emil,.tomas,.anton]
    var lips = Set<CourtPoint3D>()
    var noses = Set<CourtPoint3D>()
    for athlete in AthleteModel.allCases {
      let face = CourtFaceFit.profile(for:athlete)
      XCTAssertEqual(face != nil,men.contains(athlete),athlete.rawValue)
      guard let face else { continue }
      let lip = CourtPoint3D(0.008,1.598,-0.174)
      let nose = CourtPoint3D(0.009,1.625,-0.176)
      XCTAssertGreaterThan(face.fitted(lip).y,lip.y,athlete.rawValue)
      XCTAssertNotEqual(face.fitted(nose),nose)
      lips.insert(face.fitted(lip))
      noses.insert(face.fitted(nose))
      for p in [CourtPoint3D(0.031,1.666,-0.150), [0,1.565,-0.150], [0,1.60,0.03], [0.064,1.62,-0.145]] {
        XCTAssertEqual(face.fitted(p),p,athlete.rawValue)
      }
    }
    XCTAssertEqual(lips.count,men.count)
    XCTAssertEqual(noses.count,men.count)
  }

  func testProfileDoesNotFoldAcrossBowOrNostrils() {
    for face in AthleteModel.allCases.compactMap(CourtFaceFit.profile) {
      // Walk one-millimetre intervals across the front of the bind mesh.
      for x in 0...50 {
        for y in 1570...1680 {
          let p = CourtPoint3D(Float(x),Float(y),-166)*0.001
          let q = face.fitted(p)
          let right = face.fitted(p+[0.001,0,0])-q
          let up = face.fitted(p+[0,0.001,0])-q
          XCTAssertGreaterThan(right.x*up.y-right.y*up.x,1e-7)
          XCTAssertEqual(face.fitted([-p.x,p.y,p.z]),[-q.x,q.y,q.z])
        }
      }
    }
  }
}
