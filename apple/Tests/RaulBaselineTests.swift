#if DEBUG
import XCTest
import simd
@testable import TennisCore

final class RaulBaselineTests: XCTestCase {
  func testUnmodifiedSelectionAndRepeatableContact() throws {
    let original = AthleteModel.selected
    for stroke in RaulBaseline.strokes {
      let a = try XCTUnwrap(RaulBaseline(stroke),stroke.rawValue)
      let b = try XCTUnwrap(RaulBaseline(stroke))
      XCTAssertEqual(a.contact, b.contact)
      XCTAssertTrue(a.offsets.contains(0))
      XCTAssertEqual(a.clip.recording.avatarAppearance?.model,.raul)
      XCTAssertEqual(a.frames[a.contact].ball,try XCTUnwrap(a.clip.recording.strikes.last).point)
      for offset in a.offsets {
        let index = a.contact + offset
        let live = a.frames[index]
        let replay = try XCTUnwrap(a.clip.recording.frame(at:Double(index)*PointReplay.tick))
        for joint in BodyJoint.allCases {
          XCTAssertTrue(simd_length(replay.near[joint]).isFinite)
          XCTAssertLessThan(simd_distance(live.near[joint],b.frames[index].near[joint]),0.00001)
        }
      }
      print("Baseline",stroke.rawValue,"contact tick",a.contact,"frames",a.frames.count)
    }
    XCTAssertEqual(AthleteModel.selected,original)
  }

  func testOrbitAndGreeting() {
    XCTAssertEqual(Set(RaulBaseline.orbit).count,24)
    for angle in [0,90,180,270] { XCTAssertTrue(RaulBaseline.orbit.contains(angle)) }
    for venue in [TennisVenue.harbor,.night] {
      let scene = RaulBaseline.greeting(venue)
      for offset in RaulBaseline.greetingOffsets {
        let time = scene.arrival + offset
        let frame = scene.frame(at:time)
        XCTAssertTrue(simd_length(frame.near[.head]).isFinite)
        XCTAssertTrue(simd_length(scene.camera(at:time,aspect:0.46,reduceMotion:false).eye).isFinite)
      }
    }
  }
}
#endif
