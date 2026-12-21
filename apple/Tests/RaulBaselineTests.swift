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

  func testSelectionPostureThroughoutBreathingLoop() {
    let start = RaulLocker.stance(phase:0)
    for frame in 0...432 {
      let pose = RaulLocker.stance(phase:2 * .pi * Float(frame)/432)
      let hips = (pose[.leftHip]+pose[.rightHip])*0.5
      let chest = (pose[.leftShoulder]+pose[.rightShoulder])*0.5
      XCTAssertLessThan(abs(chest.z-hips.z),0.005)
      XCTAssertLessThan(abs(pose[.head].z-hips.z),0.015)
      XCTAssertLessThan(abs(hips.x),0.010)
      for (hip,knee,foot) in [(BodyJoint.leftHip,BodyJoint.leftKnee,BodyJoint.leftShoe),
                              (.rightHip,.rightKnee,.rightShoe)] {
        XCTAssertEqual(pose[foot],start[foot])
        let thigh = pose[knee]-pose[hip], shin = pose[foot]-pose[knee]
        XCTAssertEqual(simd_length(thigh),0.465,accuracy:0.0001)
        XCTAssertEqual(simd_length(shin),0.445,accuracy:0.0001)
        let flex = acos(simd_dot(simd_normalize(thigh),simd_normalize(shin)))
        XCTAssertTrue((0.12...0.30).contains(flex))
        XCTAssertLessThan(pose[knee].z,pose[foot].z)
      }
    }
  }

  func testOpponentServeStartsWithRaulAndReplaysOnFarSide() throws {
    let a = try XCTUnwrap(RaulBaseline.opponentServe())
    let b = try XCTUnwrap(RaulBaseline.opponentServe())
    XCTAssertEqual(a.contact,b.contact)
    XCTAssertEqual(a.recording.playerModels,[.sara,.raul])
    XCTAssertEqual(a.recording.strikes.first?.hitter,1)
    for offset in RaulBaseline.serveOffsets {
      let tick = a.contact+offset
      let replay = try XCTUnwrap(a.recording.frame(at:Double(tick)*PointReplay.tick))
      for joint in BodyJoint.allCases {
        XCTAssertTrue(simd_length(replay.far[joint]).isFinite)
        XCTAssertEqual(a.recording.frames[tick].far[joint],b.recording.frames[tick].far[joint])
      }
    }
  }

  func testRibsKeepTurnAndLeanWhileShoulderRollIsShared() {
    let up = CourtPoint3D(0,1,0)
    for end in [Float.zero,Float.pi] {
      let lean = simd_quatf(angle:end,axis:up)*simd_quatf(angle:0.38,axis:[1,0,0])
      let spine = lean.act(up)
      let turn = lean*simd_quatf(angle:0.84,axis:up)
      for degree in -70...70 {
        let shoulder = turn*simd_quatf(angle:Float(degree) * .pi/180,axis:[0,0,1])
        let ribs = RaulTorso.ribs(chest:shoulder,spine:spine)
        XCTAssertEqual(simd_length(ribs.vector),1,accuracy:0.00001)
        XCTAssertLessThan(simd_distance(ribs.act([0,0,1]),turn.act([0,0,1])),0.00001)
        let tilt = simd_distance(ribs.act(up),spine)
        if degree == 0 { XCTAssertLessThan(tilt,0.00001) }
        else { XCTAssertLessThan(tilt,simd_distance(shoulder.act(up),spine)) }
        let scale = RaulTorso.waistWidth(hips:lean,ribs:ribs)
        XCTAssertTrue((1...1.055).contains(scale))
      }
    }
  }

  func testHingePreservesBothBoneAxesOnEitherSideOfTheNet() throws {
    let right = CourtPoint3D(1,0,0)
    let down = CourtPoint3D(0,-1,0)
    // The two measured rest chains have different lateral offsets.
    for (thigh,shin) in [(CourtPoint3D(0.0303,-0.41,-0.013),CourtPoint3D(0.0555,-0.43,0.003)),
                         ([-0.0787,-0.41,-0.013],[-0.0524,-0.43,0.003])] {
      XCTAssertNil(RaulLeg.frames(upper:down,lower:down,restUpper:thigh,restLower:shin))
      for yaw in [Float.zero,0.71,Float.pi] {
        let turn = simd_quatf(angle:yaw,axis:-down)
        for degrees in stride(from:10,through:120,by:5) {
          let flex = Float(degrees) * .pi/360
          let upper = turn.act(simd_quatf(angle:flex,axis:right).act(down))*simd_length(thigh)
          let lower = turn.act(simd_quatf(angle:-flex,axis:right).act(down))*simd_length(shin)
          let frame = try XCTUnwrap(RaulLeg.frames(upper:upper,lower:lower,restUpper:thigh,restLower:shin))
          for (rest,goal,rotation) in [(thigh,upper,frame.thigh),(shin,lower,frame.shin)] {
            XCTAssertLessThan(simd_distance(rotation.act(rest),goal),0.00001)
            let front = rotation.act([0,0,-1])
            XCTAssertGreaterThan(simd_dot(front,turn.act([0,0,-1])),0.44)
            XCTAssertLessThan(abs(simd_dot(front,turn.act(right))),0.01)
          }
        }
      }
    }
  }

  func testServeExtensionRespectsSupportAndCourtClearance() {
    let hip = CourtPoint3D(0,0.93,0)
    let ankle = CourtPoint3D(0.04,0.23,-0.03)
    for clearance: Float in [0,0.01,0.05,0.14] {
      let drop = RaulLeg.extensionDrop(hip:hip,ankle:ankle,length:0.85,clearance:clearance,drive:1)
      XCTAssertLessThanOrEqual(drop,max(0,clearance-0.015))
      if clearance > 0.015 { XCTAssertGreaterThan(drop,0) }
      XCTAssertEqual(RaulLeg.extensionDrop(hip:hip,ankle:ankle,length:0.85,clearance:clearance,drive:0),0)
    }
    XCTAssertEqual(RaulLeg.supportLift(span:0.8,length:0.85,clearance:0),0)
    XCTAssertEqual(RaulLeg.supportLift(span:0.5,length:0.85,clearance:0.11),0)
    XCTAssertGreaterThan(RaulLeg.supportLift(span:0.5,length:0.85,clearance:0),0.08)
  }

  func testSleeveRotationKeepsElbowFixedDuringTossAndRelease() {
    let axis = CourtPoint3D(0,-1,0)
    for angle in stride(from:Float.zero,through:.pi,by:0.05) {
      let arm = simd_quatf(angle:angle,axis:[1,0,0])*simd_quatf(angle:1.2,axis:axis)
      let ray = arm.act(axis)
      let sleeve = RaulTorso.serveSleeve(rotation:arm,ribs:simd_quatf(real:1,imag:.zero),
                                         rest:axis,direction:ray,weight:1)
      XCTAssertLessThan(simd_distance(sleeve.act(axis),ray),0.00001)
      if angle == 0 { XCTAssertLessThan(sleeve.angle,1.2) }
    }
  }

  func testBothServersLoadExtendAndKeepContactThroughReplaySeeks() throws {
    let player = try XCTUnwrap(RaulBaseline(.serve))
    let bot = try XCTUnwrap(RaulBaseline.opponentServe())
    for (clip,index,side) in [(player.clip.recording,player.contact,0),(bot.recording,bot.contact,1)] {
      func athlete(_ frame: RallyFrame) -> AthletePose { side == 0 ? frame.near : frame.far }
      let live = athlete(clip.frames[index])
      XCTAssertLessThan(simd_distance(live[.strings],clip.frames[index].ball),0.001)
      for tick in [-36,0,42,0,-36] {
        let p = athlete(try XCTUnwrap(clip.frame(at:Double(index+tick)*PointReplay.tick)))
        if tick == 0 {
          XCTAssertLessThan(simd_distance(p[.strings],live[.strings]),0.001)
          XCTAssertLessThan(simd_distance(p[.grip],live[.grip]),0.001)
        }
        for (a,b,c) in [(BodyJoint.rightHip,BodyJoint.rightKnee,BodyJoint.rightShoe),
                        (.leftHip,.leftKnee,.leftShoe)] {
          let guide = RaulLeg.guide(hip:p[a],ankle:p[c],recorded:p[b],forward:[0,0,side == 0 ? -1 : 1],service:p.serviceArmWeight)
          XCTAssertTrue(simd_length(guide).isFinite)
        }
      }
    }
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
