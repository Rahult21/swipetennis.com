import XCTest
import simd
@testable import TennisCore

final class MatchFlyoverTests: XCTestCase {
  func testGroundsAndCamera() {
    XCTAssertEqual(MatchFlyover.courts.count,20)
    for a in MatchFlyover.courts {
      let d = a - MatchFlyover.center
      XCTAssertTrue(abs(d.x) >= 31 || abs(d.z) >= 49)
      for b in MatchFlyover.courts where a != b {
        XCTAssertTrue(abs(a.x-b.x) >= 18.5 || abs(a.z-b.z) >= 36)
      }
    }
    XCTAssertEqual(MatchFlyover.duration,15)
    for aspect: Float in [0.43,0.75,1.7] {
      let end = MatchFlyover.camera(seconds:15,aspect:aspect,reduceMotion:false)
      XCTAssertEqual(end.target,MatchFlyover.center)
      XCTAssertGreaterThan(end.eye.y,30)
      let still = MatchFlyover.camera(seconds:0,aspect:aspect,reduceMotion:true)
      XCTAssertEqual(still.eye,MatchFlyover.camera(seconds:15,aspect:aspect,reduceMotion:true).eye)
      var last = MatchFlyover.camera(seconds:0,aspect:aspect,reduceMotion:false)
      for frame in 1...900 {
        let next = MatchFlyover.camera(seconds:Double(frame)/60,aspect:aspect,reduceMotion:false)
        XCTAssertLessThan(simd_distance(last.eye,next.eye),0.5)
        last = next
      }
    }
  }

  func testTrackRotation() {
    for previous in 0...4 {
      for _ in 0..<50 {
        let selected = MatchFlyover.track(excluding:previous)
        XCTAssertTrue((1...4).contains(selected))
        XCTAssertNotEqual(selected,previous)
      }
    }
  }
}
