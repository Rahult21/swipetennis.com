import XCTest
@testable import TennisCore

final class CourtGarmentFitTests: XCTestCase {
  func testMensChestHasOneContinuousFrontAcrossShirtCuts() {
    for hip: Float in [0.94,0.96,0.997] {
      for y: Float in [1.335,1.37] {
        let center = CourtGarmentFit.tourTop([0,y,-0.149],hip:hip,women:false)
        for sign: Float in [-1,1] {
          let panel = CourtGarmentFit.tourTop([sign*0.10,y,-0.155],hip:hip,women:false)
          XCTAssertGreaterThan(panel.z,center.z)
          XCTAssertLessThan(abs(panel.x),0.10)
        }
        for p in [CourtPoint3D(0,y,0.105),[0.32,y,-0.10],[0,1.50,-0.11]] {
          XCTAssertEqual(CourtGarmentFit.tourTop(p,hip:hip,women:false),p)
        }
      }
    }
  }

  func testFinnDefaultTankAndShortsHaveOneWaistAndRoomAtTheCuff() {
    let hip: Float = 0.997
    let top = CourtGarmentFit.tourTop([0.184,hip+0.112,-0.018],hip:hip,women:false)
    let waist = CourtGarmentFit.tourShorts([0.209,hip+0.112,-0.018],hip:hip,women:false)
    XCTAssertGreaterThan(waist.x,top.x)
    XCTAssertLessThan(waist.x-top.x,0.014)
    for sign: Float in [-1,1] {
      let cuff = CourtGarmentFit.tourShorts([sign*0.232,hip-0.268,-0.030],hip:hip,women:false)
      XCTAssertTrue((0.213...0.220).contains(abs(cuff.x)))
      XCTAssertEqual(cuff.y,hip-0.246,accuracy:0.0001)
      let inside = CourtGarmentFit.tourShorts([sign*0.017,hip-0.268,-0.030],hip:hip,women:false)
      XCTAssertEqual(inside.x,sign*0.017)
    }
  }

  func testSkortsOverlapTuckedTopsAcrossAllWaistHeights() {
    let edges: [AthleteModel:Float] = [.sylvie:85,.mara:86,.faye:92,.lina:95,.bea:97,
      .woman:122,.zuri:117,.iconPlayer:118,.etta:118,.tessa:119]
    for (athlete,edge) in edges {
      let hip: Float = 0.93
      let band = CourtGarmentFit.skortWaist([0.127,hip+edge/1000,-0.026],hip:hip,athlete:athlete)
      let hem = CourtGarmentFit.tourTop([0.17,hip+(athlete == .tessa ? 0.093 : 0.081),-0.026],
                                       hip:hip,women:true)
      XCTAssertGreaterThan(band.y-hem.y,0.025,athlete.rawValue)
      XCTAssertGreaterThan(band.x-hem.x,0.01,athlete.rawValue)
      XCTAssertEqual(band.y,hip+0.119,accuracy:0.0001)
      // The back of the narrowest skorts originally sat only 26 mm
      // behind the origin, even before the legacy rear taper.
      let back = CourtGarmentFit.skortWaist([0,hip+edge/1000,0.015],hip:hip,athlete:athlete)
      let tail = CourtGarmentFit.tourTop([0,hip+0.081,0.029],hip:hip,women:true)
      XCTAssertGreaterThan(back.z-tail.z,0.012,athlete.rawValue)
    }
  }

  func testHipIncreasePreservesWaistAndKnees() {
    for hip: Float in [0.899,0.9145,0.962] {
      for x: Float in [-0.221,-0.18,0,0.18,0.221] {
        for h: Float in [-0.05,0] {
          let q = CourtGarmentFit.hipVolume([x,hip+h,-0.04],hip:hip)
          XCTAssertEqual(q.x,1.15*x,accuracy:0.00001)
          XCTAssertEqual(q.y,hip+h)
          XCTAssertEqual(q.z,-0.04)
        }
        for h: Float in [-0.37,0.119,0.20] {
          let p = CourtPoint3D(x,hip+h,-0.10)
          XCTAssertEqual(CourtGarmentFit.hipVolume(p,hip:hip),p)
        }
      }
    }
  }
}
