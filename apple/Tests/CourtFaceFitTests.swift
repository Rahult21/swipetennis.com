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

  func testScanRequiresStableFrontAndOppositeCheeks() {
    for turn: Float in [-0.4,0.4] {
      var scan = FaceScanSequence()
      XCTAssertFalse(scan.accept(yaw:turn,time:0))
      XCTAssertFalse(scan.accept(yaw:0,time:0.5))
      scan.resetHold()
      XCTAssertFalse(scan.accept(yaw:0,time:1))
      XCTAssertTrue(scan.accept(yaw:0,time:1.5))
      XCTAssertFalse(scan.accept(yaw:0,time:2))
      XCTAssertFalse(scan.accept(yaw:-turn,time:2.5))
      XCTAssertFalse(scan.accept(yaw:turn,time:3))
      XCTAssertTrue(scan.accept(yaw:turn,time:3.5))
      XCTAssertFalse(scan.accept(yaw:turn,time:4))
      XCTAssertFalse(scan.accept(yaw:turn,time:5))
      XCTAssertFalse(scan.accept(yaw:-turn,time:5.5))
      XCTAssertTrue(scan.accept(yaw:-turn,time:6))
      XCTAssertEqual(scan.count,3)
      XCTAssertFalse(scan.accept(yaw:turn,time:7))
      XCTAssertEqual(FaceScanSequence().count,0)
    }
  }

  func testPersonalShapePreservesEyesMouthAndBody() throws {
    XCTAssertNil(PlayerFaceShape(vertices:[]))
    let shape = try XCTUnwrap(PlayerFaceShape(vertices:[
      [1.21,-0.45,0],[0.98,-1.15,0],[0,-1.75,0],[0,-0.45,0.67]
    ]))
    let eyes = SIMD3<Float>(0,1.66,-0.14)
    func adjusted(_ offset: SIMD3<Float>) -> SIMD3<Float> {
      shape.fitted(eyes+offset,eyes:eyes,spacing:0.062)-(eyes+offset)
    }
    for point: SIMD3<Float> in [[0.031,0,0],[0,-0.066,-0.02],[0,-1,0],[0,-0.04,0.12]] {
      XCTAssertEqual(adjusted(point),.zero)
    }
    XCTAssertEqual(adjusted([0,-0.028,-0.04]).z,-0.004,accuracy:0.0001)
    XCTAssertGreaterThan(adjusted([0.064,-0.03,0]).x,0)
    XCTAssertLessThan(adjusted([-0.06,-0.072,0]).x,0)
    XCTAssertLessThan(adjusted([0,-0.097,0]).y,0)
  }
}
