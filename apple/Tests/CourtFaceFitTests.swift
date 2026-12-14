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

  func testScanRequiresNoseAlignmentAndSustainedCorrectTurn() {
    var scan = FaceScanSequence()
    for (index,yaw) in [Float(0),-0.42,0.42].enumerated() {
      let start = Double(index)*3
      let target = scan.target
      XCTAssertEqual(scan.count,index)
      XCTAssertFalse(scan.accept(yaw:yaw,nose:target,time:start))
      XCTAssertFalse(scan.accept(yaw:yaw,nose:target,time:start+0.6))
      XCTAssertFalse(scan.accept(yaw:yaw,nose:.zero,time:start+0.7))
      XCTAssertFalse(scan.accept(yaw:index == 0 ? 0.4 : -yaw,nose:target,time:start+0.8))
      for frame in 0...4 {
        XCTAssertEqual(scan.accept(yaw:yaw,nose:target,time:start+1+Double(frame)*0.1),frame == 4)
      }
    }
    XCTAssertEqual(scan.count,3)
    XCTAssertFalse(scan.accept(yaw:0,nose:scan.target,time:11))
    XCTAssertEqual(FaceScanSequence().count,0)
  }

  func testCameraPigmentFadesAtJawAndProtectsMovingFeatures() {
    for (x,down): (Float,Float) in [(0.50,0),(0.14,0.64),(0.25,1.0),(0,1.20),(0.5,1.54),(1,0.4)] {
      XCTAssertEqual(FacePigment.coverage(x:x,down:down),0)
      XCTAssertEqual(FacePigment.coverage(x:-x,down:down),0)
    }
    XCTAssertEqual(FacePigment.coverage(x:0.56,down:0.5),1)
    XCTAssertGreaterThan(FacePigment.coverage(x:0.72,down:0.5),FacePigment.coverage(x:0.86,down:0.5))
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
    let tip = eyes + SIMD3<Float>(0,-0.044,-0.045)
    let fitted = shape.fitted(tip,eyes:eyes,spacing:0.067,tip:tip)
    XCTAssertGreaterThan(fitted.y,tip.y)
    XCTAssertLessThanOrEqual(fitted.y-tip.y,0.0041)
    XCTAssertGreaterThan(fitted.z,tip.z)
  }
}
