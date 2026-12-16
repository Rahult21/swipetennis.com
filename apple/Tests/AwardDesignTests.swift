import XCTest
import simd
@testable import TennisCore

final class AwardDesignTests: XCTestCase {
  func testEveryTitleHasItsOwnArt() throws {
    let journeys = GrandSlam.allCases.map(AwardDesign.journey)
    let tour = try ProTourStop.express.map { try XCTUnwrap(AwardDesign.tour($0.id)) }
    XCTAssertEqual(Set(journeys+tour).count,13)
    XCTAssertEqual(Set(journeys+tour),Set(AwardDesign.allCases))
    XCTAssertEqual(AwardDesign.tour(ProTourStop.rome.id),.arches)
    XCTAssertEqual(AwardDesign.tour(ProTourStop.ohio.id),.rivers)
    XCTAssertNil(AwardDesign.tour("future_event"))
  }

  func testAllAwardPartsFitTheCabinetAndHaveValidFaces() {
    for design in AwardDesign.allCases {
      let meshes = design.sculpture()
      XCTAssertEqual(meshes.count,3)
      let vertices = meshes.flatMap(\.vertices)
      XCTAssertLessThan(vertices.count,25000)
      XCTAssertGreaterThan(vertices.map(\.y).max() ?? 0,0.8)
      XCTAssertTrue(vertices.allSatisfy {
        $0.y >= -0.001 && $0.y < 1.1 && hypot($0.x,$0.z) < 0.45
      },design.rawValue)
      for mesh in meshes {
        XCTAssertFalse(mesh.indices.isEmpty)
        XCTAssertEqual(mesh.indices.count%3,0)
        XCTAssertEqual(mesh.normals.count,mesh.vertices.count)
        XCTAssertTrue(mesh.normals.allSatisfy { abs(simd_length($0)-1) < 0.001 },design.rawValue)
        XCTAssertTrue(mesh.indices.allSatisfy { Int($0) < mesh.vertices.count })
        for index in stride(from:0,to:mesh.indices.count,by:3) {
          let a = mesh.vertices[Int(mesh.indices[index])]
          let b = mesh.vertices[Int(mesh.indices[index+1])]
          let c = mesh.vertices[Int(mesh.indices[index+2])]
          if !(simd_length(simd_cross(b-a,c-a)) > 0) { XCTFail(design.rawValue); break }
        }
      }
    }
  }
}

extension AwardDesignTests {
  func testEditionsStayDistinctAcrossModesAndSeasons() {
    let run = UUID()
    let editions = GrandSlam.allCases.map { AwardEdition(series:"MAJ",event:$0.rawValue,run:run) }
      + ProTourStop.express.map { AwardEdition(series:"PRO",event:$0.id,run:run) }
    XCTAssertEqual(Set(editions.map(\.id)).count,13)
    XCTAssertEqual(Set(ProTourStop.express.map(\.title) + GrandSlam.allCases.map(\.title)).count,13)
    XCTAssertNotEqual(editions[0].id,AwardEdition(series:"MAJ",event:editions[0].event,run:UUID()).id)
    let boundary = ISO8601DateFormatter().date(from:"2027-01-01T00:00:00Z")!
    XCTAssertEqual(AwardEdition.season(boundary.addingTimeInterval(-1)),"2026 · Season 4")
    XCTAssertEqual(AwardEdition.season(boundary),"2027 · Season 1")
  }
}
