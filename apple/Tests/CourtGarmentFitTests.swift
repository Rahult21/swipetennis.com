import XCTest
@testable import TennisCore

final class CourtGarmentFitTests: XCTestCase {
  func testStandardMensChestAndHemAcrossHipHeights() {
    for hip: Float in [0.94,0.96,0.995] {
      func fit(_ x: Float, _ y: Float, _ z: Float) -> CourtPoint3D {
        CourtGarmentFit.mensTop([x,y,z],hip:hip)
      }
      for y: Float in [1.335,1.37] {
        let front = fit(0,y,-0.152), back = fit(0,y,0.105)
        XCTAssertEqual(fit(0.238,y,0).x,0.238*0.88,accuracy:0.00001)
        XCTAssertTrue((0.85...0.90).contains((back.z-front.z)/0.257))
        XCTAssertGreaterThan(front.z+0.152,0.105-back.z)
      }
      XCTAssertEqual(fit(-0.23,hip+0.035,-0.1).x,-0.207,accuracy:0.00001)
      XCTAssertEqual(fit(0.25,1.50,0.08),[0.25,1.50,0.08])
      XCTAssertEqual(fit(0.32,1.36,-0.10),[0.32,1.36,-0.10])
      XCTAssertEqual(fit(0.135,1.18,0.09),[0.135,1.18,0.09])
    }
  }

  func testSidePanelTipsSitJustOutsideTheShortsWithoutMovingTheSeam() {
    let hip: Float = 0.95
    for sign: Float in [-1,1] {
      let seam = CourtPoint3D(sign*0.18,hip+0.035,0.06)
      XCTAssertEqual(CourtGarmentFit.mensSidePanel(seam,hip:hip),CourtGarmentFit.mensTop(seam,hip:hip))
      let tip = CourtPoint3D(sign*0.237,hip+0.035,0)
      let edge = CourtGarmentFit.mensSidePanel(tip,hip:hip)
      XCTAssertEqual(abs(edge.x),0.1983,accuracy:0.0001)
    }
  }

  func testTankWaistFollowsSaraAcrossRoster() {
    // Narrowest tank widths in millimetres from the original fitted meshes.
    let widths: [AthleteModel:Float] = [.woman:217,.mara:238,.iconPlayer:226,.etta:218,
      .zuri:233,.lina:235,.bea:229,.sylvie:214,.tessa:235,.faye:232]
    for (athlete,width) in widths {
      let hip: Float = 0.915
      let waist = CourtGarmentFit.womensTop([width/2000,hip+0.22,0],hip:hip,athlete:athlete,tank:true)
      XCTAssertTrue((0.240...0.249).contains(2*waist.x),athlete.rawValue)
      let chest = CourtPoint3D(0.15,1.34,-0.12)
      XCTAssertEqual(CourtGarmentFit.womensTop(chest,hip:hip,athlete:athlete,tank:true),chest)
      XCTAssertGreaterThan(CourtGarmentFit.womensHip([0.17,hip,0],hip:hip).x,0.17)
      let hem = CourtPoint3D(0.19,hip-0.17,-0.1)
      XCTAssertEqual(CourtGarmentFit.womensHip(hem,hip:hip),hem)
    }
  }

  func testMensWaistbandUnderlapAcrossShirtCuts() {
    for athlete in AthleteModel.allCases where !athlete.isWoman && athlete != .raul {
      let hip: Float = 0.96
      let top = CourtPoint3D(0.19,hip+0.055,-0.15)
      let crew = CourtGarmentFit.mensShortsWaistband(top,hip:hip,athlete:athlete,tank:false)
      let tank = CourtGarmentFit.mensShortsWaistband(top,hip:hip,athlete:athlete,tank:true)
      XCTAssertEqual(crew.x,0.19*0.925,accuracy:0.00001,athlete.rawValue)
      XCTAssertLessThan(tank.x,crew.x,athlete.rawValue)
      XCTAssertGreaterThan(tank.z,crew.z,athlete.rawValue)
      XCTAssertEqual(tank.y,top.y)
      for cut in [false,true] {
        let cuff = CourtPoint3D(-0.22,hip-0.16,-0.05)
        XCTAssertEqual(CourtGarmentFit.mensShortsWaistband(cuff,hip:hip,athlete:athlete,tank:cut),cuff)
      }
    }
  }
}
