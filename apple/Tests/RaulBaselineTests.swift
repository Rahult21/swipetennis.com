#if DEBUG
import XCTest
import simd
@testable import TennisCore

final class RaulBaselineTests: XCTestCase {
  func testSleeveFollowsBothUpperArmsAndKeepsTrimClear() {
    for sign: Float in [-1,1] {
      let axis = simd_normalize(CourtPoint3D(sign*0.0635,-0.210,0))
      let center = CourtPoint3D(sign*0.191,1.46,0.003)+axis*0.122
      let across = CourtPoint3D(-sign*axis.y,abs(axis.x),0)
      for i in 0..<32 {
        let a = Float(i) * .pi/16
        let p = center + across*(0.076*cos(a)) + CourtPoint3D(0,0,0.047*sin(a))
        func radius(_ q: CourtPoint3D) -> Float { simd_length(simd_cross(q-center,axis)) }
        let cloth = radius(RaulPortraitFit.sleeve(p,upperWeight:1))
        let trim = radius(RaulPortraitFit.sleeve(p,upperWeight:1,binding:true))
        let skin = radius(RaulPortraitFit.sleeve(p,upperWeight:1,skin:true))
        XCTAssertTrue((0.046...0.055).contains(cloth))
        XCTAssertGreaterThan(trim,cloth+0.001)
        XCTAssertLessThan(skin,cloth-0.002)
        XCTAssertEqual(RaulPortraitFit.sleeve(p,upperWeight:0),p)
      }
    }
  }

  func testFullBodyTapCameraKeepsShoesAndFloorBouncesInFrame() {
    for aspect: Float in [0.45,0.63,0.72,0.82,1.2] {
      let shot = RaulLobbyMotion.camera(aspect:aspect,move:.racketTaps)
      for point: CourtPoint3D in [[0,1.91,0],[0,0,0],[0.83,1,-0.18],[-0.40,1,-0.14],
                                  [0.298,0,-0.481],[0.483,0,-0.553],[0.530,0,-0.537]] {
        let xy = shot.projected(point,aspect:aspect)
        XCTAssertLessThan(max(abs(xy.x),abs(xy.y)),1,"\(aspect) \(point)")
      }
    }
  }

  func testPortraitExtendsThroughShortcutsWithoutMovingFace() {
    let scale = RaulLobbyMotion.portraitScale
    for move: LobbyMove in [.interview,.autograph] {
      let base = RaulLobbyMotion.camera(aspect:0.72,move:move)
      let tall = RaulLobbyMotion.camera(aspect:0.72/scale,move:move,heightScale:scale)
      let face = CourtPoint3D(0,1.7,-0.08)
      let before = 1-base.projected(face,aspect:0.72).y
      let after = scale*(1-tall.projected(face,aspect:0.72/scale).y)
      XCTAssertEqual(before,after,accuracy:0.012)
      let calf = tall.projected([0.13,0.23,0],aspect:0.72/scale)
      XCTAssertGreaterThan(calf.y,-1)
      XCTAssertGreaterThan(scale*(1-calf.y),2)
    }
  }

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

  func testRaulWalkLiftsEachFootAndRollsContinuouslyThroughBothTurns() {
    for leader in 0...1 {
      let scene = MatchHandshake(afterFinalPointAt:[Vec(x:0.4,y:22),Vec(x:0.2,y:1)],
        ball:.zero,venue:.harbor,startTime:0,firstSpeaker:leader,models:[.raul,.raul])
      for side in 0...1 {
        let exit = scene.arrival+scene.greetingRange(.reply).upperBound+(side == leader ? 0 : 0.51)
        let feet: [BodyJoint] = [.leftShoe,.rightShoe]
        var height = SIMD2<Float>.zero
        var approach = [Float](), departure = [Float]()
        var last: AthletePose?
        var roll: Float = 0, heelStrike: Float = 0
        for tick in 0...Int(scene.duration*120) {
          let time = Double(tick)/120
          let frame = scene.frame(at:time)
          let pose = side == 0 ? frame.near : frame.far
          for (i,foot) in feet.enumerated() {
            let lift = pose[foot].y-0.060
            height[i] = max(height[i],lift)
            if lift < 0.0001 && height[i] > 0.001 {
              if time < exit { approach.append(height[i]) } else { departure.append(height[i]) }
              height[i] = 0
            }
            if let last {
              XCTAssertLessThan(abs(pose.footRoll[i]-last.footRoll[i]),0.06)
              if max(last[foot].y,pose[foot].y) < 0.060001 {
                XCTAssertLessThan(simd_distance(last[foot],pose[foot]),0.0002)
              }
            }
            if (scene.arrival...exit).contains(time) {
              XCTAssertEqual(lift,0,accuracy:0.00001)
              XCTAssertEqual(pose.footRoll[i],0,accuracy:0.0001)
            }
            if lift < 0.0001 {
              roll = max(roll,pose.footRoll[i])
              heelStrike = min(heelStrike,pose.footRoll[i])
            }
          }
          XCTAssertLessThanOrEqual(min(pose[.leftShoe].y,pose[.rightShoe].y),0.0601)
          last = pose
        }
        for steps in [approach,departure] {
          XCTAssertGreaterThan(steps.count,5)
          XCTAssertGreaterThan(steps.min() ?? 0,0.035)
          XCTAssertGreaterThan(steps.max() ?? 0,0.098)
          XCTAssertLessThan(steps.max() ?? 1,0.110)
        }
        XCTAssertGreaterThan(roll,0.50)
        XCTAssertLessThan(heelStrike,-0.13)
      }
    }
  }

  func testRaulArrivesOnCueWithoutMovingTheOtherPlayer() {
    for side in 0...1 {
      func ceremony(_ player: AthleteModel) -> MatchHandshake {
        MatchHandshake(starts:[Vec(x:4,y:16),Vec(x:4,y:7)],ball:.zero,
                       models:side == 0 ? [player,.sara] : [.sara,player])
      }
      let scene = ceremony(.raul), control = ceremony(.nico)
      XCTAssertEqual(scene.arrival,control.arrival)
      XCTAssertEqual(scene.duration,control.duration)
      for t in stride(from:0.0,through:scene.duration,by:1.0/30) {
        let f = scene.frame(at:t), c = control.frame(at:t)
        let other = side == 0 ? f.far : f.near
        let original = side == 0 ? c.far : c.near
        for joint in BodyJoint.allCases { XCTAssertEqual(other[joint],original[joint]) }
        if (0.38...1.02).contains(t-scene.arrival) {
          XCTAssertLessThan(simd_distance(f.near[.grip],f.far[.grip]),0.0001)
        }
      }
    }
  }

  func testPortraitShouldersChestAndThighBalance() {
    XCTAssertEqual(RaulPortraitFit.shoulderSpread,-0.001,accuracy:0.0001)
    let chest = RaulPortraitFit.top([0.10,1.377,0.132])
    XCTAssertLessThan(chest.z,0.128)
    XCTAssertGreaterThan(chest.z,0.119)
    let shoulder = RaulPortraitFit.top([0.222,1.48,0.062])
    XCTAssertLessThan(shoulder.x,0.222)
    for sign: Float in [1,-1] {
      let knee = CourtPoint3D(sign*0.143,0.52,0.08)
      XCTAssertEqual(knee,RaulPortraitFit.thigh(knee))
      let mid = CourtPoint3D(sign*0.18,0.657,0.062)
      let quad = RaulPortraitFit.thigh(mid)
      XCTAssertGreaterThan(abs(quad.x)-abs(mid.x),0.011)
      XCTAssertGreaterThan(quad.z-mid.z,0.010)
    }
    // Imported outer bounds at the opening on Raúl's asymmetric rig.
    for (edge,leg) in [(Float(-0.241),Float(-0.196)),(0.222,0.168)] {
      let hem = RaulPortraitFit.shorts(CourtGarmentFit.raulShorts([edge,0.713,0]))
      let thigh = RaulPortraitFit.thigh(CourtGarmentFit.raulLeg([leg,hem.y,0]))
      XCTAssertTrue((0.005...0.022).contains(abs(hem.x)-abs(thigh.x)))
    }
  }

  func testRearSkullAndNeckShareDepthAndLightingAtJoin() {
    for x: Float in [-0.031,0,0.031] {
      let head = RaulPortraitFit.napeSurface([x,1.636,-0.022],skull:true)
      let neck = RaulPortraitFit.napeSurface([x,1.636,-0.019],skull:false)
      XCTAssertLessThan(simd_distance(head,neck),0.0006)
      let a = RaulPortraitFit.napeNormal(head,[0,-0.85,-0.53])
      let b = RaulPortraitFit.napeNormal(neck,[0,0.3,-0.95])
      XCTAssertGreaterThan(simd_dot(a,b),0.999)
    }
    for p: CourtPoint3D in [[0,1.61,0.11],[0.08,1.65,0],[0,1.70,-0.07]] {
      XCTAssertEqual(RaulPortraitFit.napeSurface(p,skull:true),p)
    }
  }

  func testBothSidesOfJawShareContourAndTangent() {
    for sign: Float in [-1,1] {
      for z: Float in [-0.008,0,0.012,0.024] {
        let t = max(0,z/0.046)
        let y = 1.641-0.022*t*t*(3-2*t)
        let h = RaulPortraitFit.napeSurface([sign*0.050,y,z],skull:true)
        let n = RaulPortraitFit.napeSurface([sign*0.055,y,z],skull:false)
        XCTAssertLessThan(simd_distance(h,n),0.0001)
        let a = RaulPortraitFit.napeNormal(h,[sign*0.6,-0.8,0])
        let b = RaulPortraitFit.napeNormal(n,[sign*0.8,0.6,0])
        XCTAssertGreaterThan(simd_dot(a,b),0.999)
        XCTAssertGreaterThan(a.x*sign,0.7)
        let mirror = CourtPoint3D(-1,1,1)
        XCTAssertEqual(h*mirror,RaulPortraitFit.napeSurface([-sign*0.050,y,z],skull:true))
      }
    }
    for p: CourtPoint3D in [[0,1.605,0.07],[0.061,1.57,0],[0.06,1.68,0.005]] {
      XCTAssertEqual(RaulPortraitFit.napeSurface(p,skull:false),p)
    }
  }

  func testPoloStandRollsAboveShouldersAndJoinsAtNape() throws {
    let cut = RaulPortraitFit.Collar()
    let nape = cut.points.indices.filter { cut.points[$0].x == 0 && cut.points[$0].z < 0 }
    let crest = try XCTUnwrap(nape.max { cut.points[$0].y < cut.points[$1].y })
    let edge = try XCTUnwrap(nape.min { cut.points[$0].z < cut.points[$1].z })
    let rise = cut.points[crest].y-cut.points[edge].y
    XCTAssertTrue((0.045...0.058).contains(rise))
    XCTAssertTrue((0.022...0.036).contains(cut.points[crest].z-cut.points[edge].z))
    XCTAssertTrue(nape.allSatisfy { abs(cut.normals[$0].x) < 0.0001 })
    for i in stride(from:0,to:cut.indices.count,by:3) {
      let a = cut.points[Int(cut.indices[i])]
      let b = cut.points[Int(cut.indices[i+1])]
      let c = cut.points[Int(cut.indices[i+2])]
      XCTAssertGreaterThan(simd_length(simd_cross(b-a,c-a)),1e-8)
    }
  }

  func testPoloFitsAbovePlacketAndKeepsFrontOpeningSymmetric() throws {
    let cut = RaulPortraitFit.Collar()
    // Short vertical drop, with points spread outwards over the chest.
    let tip = try XCTUnwrap(cut.points.filter { $0.z > 0.1 && $0.y < 1.505 }.max { $0.x < $1.x })
    XCTAssertTrue((0.078...0.092).contains(tip.x))
    XCTAssertTrue((1.490...1.505).contains(tip.y))
    XCTAssertTrue(cut.points.allSatisfy { $0.y > 1.475 && abs($0.x) < 0.112 })

    let fit = RaulPortraitFit.poloOpening
    let rim = CourtPoint3D(0,1.519,0.070)
    XCTAssertEqual(fit(rim).y,1.497,accuracy:0.0001)
    XCTAssertGreaterThan(fit(rim).z,rim.z)
    let mirror = CourtPoint3D(-1,1,1)
    var previous = fit(rim).y
    for i in 1...43 {
      let p = rim+CourtPoint3D(Float(i)*0.001,0,0)
      XCTAssertEqual(fit(p)*mirror,fit(p*mirror))
      XCTAssertGreaterThanOrEqual(fit(p).y,previous)
      previous = fit(p).y
    }
    // The front panel must not fold back on itself under the V.
    previous = 1.429
    for i in 0...90 {
      let p = CourtPoint3D(0,1.430+Float(i)*0.001,0.090)
      XCTAssertGreaterThan(fit(p).y,previous)
      previous = fit(p).y
    }
    for p: CourtPoint3D in [[0,1.55,-0.07],[0.05,1.52,0.08],[0,1.40,0.10]] {
      XCTAssertEqual(fit(p),p)
    }
  }

  func testPortraitNapeAndCollar() {
    let nape = CourtPoint3D(0.032,1.596,-0.040)
    let fitted = RaulPortraitFit.neck(nape)
    XCTAssertGreaterThan(fitted.x,nape.x)
    XCTAssertLessThan(fitted.z,nape.z)
    // Tuck the end of the neck shell inside the head, even at the back.
    let rim = RaulPortraitFit.neck([0.068,1.653,-0.067])
    XCTAssertGreaterThan(rim.z,-0.067)
    XCTAssertLessThan(rim.x,0.068)
    let collar = RaulPortraitFit.Collar()
    XCTAssertFalse(collar.indices.isEmpty)
    XCTAssertEqual(collar.indices.count % 3,0)
    XCTAssertEqual(collar.points.count,collar.uv.count)
    XCTAssertEqual(collar.normals.count,collar.points.count)
    XCTAssertTrue(collar.indices.allSatisfy { Int($0) < collar.points.count })
    let surface = Set(collar.points)
    for (p,n) in zip(collar.points,collar.normals) {
      XCTAssertTrue(surface.contains(p*CourtPoint3D(-1,1,1)))
      XCTAssertEqual(simd_length(n),1,accuracy:0.0001)
    }
  }

  func testPortraitFitProtectsKneesEquipmentAndShortsClearance() {
    for sign: Float in [-1,1] {
      let knee = CourtPoint3D(sign*0.14,0.51,0.05)
      XCTAssertEqual(RaulPortraitFit.thigh(knee),knee)
      let quad = CourtPoint3D(sign*0.182,0.747,0.069)
      let cuff = CourtPoint3D(sign*0.191,0.747,0.080)
      let fitted = RaulPortraitFit.thigh(quad)
      let opening = RaulPortraitFit.shorts(cuff)
      XCTAssertGreaterThan(abs(fitted.x),abs(quad.x))
      XCTAssertGreaterThan(abs(opening.x)-abs(fitted.x),0.006)
      XCTAssertGreaterThan(opening.z-fitted.z,0.006)
    }
    for other: CourtPoint3D in [[0,1.8,0],[0.1,0.1,0],[-0.32,0.81,0]] {
      XCTAssertFalse(RaulPortraitFit.isShorts(other))
      XCTAssertEqual(RaulPortraitFit.shorts(other),other)
    }
  }

  func testLobbyBuildRetainsLengthsAndReducesSectionArea() {
    for side: Float in [-1,1] {
      for arm in [false,true] {
        let samples: [Float] = arm ? [1.10,1.25,1.35] : [0.30,0.52,0.76]
        for y in samples {
          let center = CourtPoint3D(side*(arm ? 0.25 : 0.14),y,0)
          func fit(_ offset: CourtPoint3D) -> CourtPoint3D {
            RaulPortraitFit.lobbyLimb(center+offset,arm:arm)
          }
          let width = simd_distance(fit([0.05,0,0]),fit([-0.05,0,0]))
          let depth = simd_distance(fit([0,0,0.05]),fit([0,0,-0.05]))
          XCTAssertEqual(fit(.zero).y,y)
          XCTAssertEqual(width,depth,accuracy:0.00001)
          XCTAssertEqual(width*depth,0.008,accuracy:0.000001)
        }
      }
    }
  }

  func testLobbyHemOverlapsShortsWithoutMovingChestOrCuffHeight() {
    for side: Float in [-1,1] {
      let hem = CourtPoint3D(-0.016+side*0.190,1.030,0)
      let fitted = RaulPortraitFit.lobbyShirt(hem)
      XCTAssertEqual(hem.y-fitted.y,0.0381+0.0508,accuracy:0.0001)
      let shorts = RaulPortraitFit.lobbyTrunks([hem.x,fitted.y,0])
      XCTAssertGreaterThan(side*(fitted.x-shorts.x),0.008)
      let center = CourtPoint3D(-0.016,1.030,side*0.124)
      let rim = RaulPortraitFit.lobbyShirt(center)
      XCTAssertEqual(rim.y,fitted.y,accuracy:0.0001)
      let waist = RaulPortraitFit.lobbyTrunks([center.x,rim.y,center.z])
      XCTAssertGreaterThan(side*(rim.z-waist.z),0.006)
      let chest = CourtPoint3D(side*0.180,1.35,0.12)
      let cuff = CourtPoint3D(side*0.180,0.76,0.06)
      XCTAssertEqual(RaulPortraitFit.lobbyShirt(chest).y,chest.y)
      XCTAssertEqual(RaulPortraitFit.lobbyWaist(cuff),cuff)
    }
  }

  func testLobbyContoursRespectJointAndGarmentBoundaries() throws {
    for side: Float in [-1,1] {
      let pivot = CourtPoint3D(0.2545*side,1.25,0)
      XCTAssertEqual(RaulPortraitFit.lobbyElbow(pivot),pivot)
      for h: Float in [1.03,1.09,1.38,1.48] {
        let p = CourtPoint3D(side*0.26,h,0.036)
        XCTAssertEqual(RaulPortraitFit.lobbyElbow(p),p)
      }
      let arm = try XCTUnwrap(RaulLobbyAction(move:.autograph,time:6.18).arm(right:side > 0,rest:0))
      let bend = acos(simd_dot(arm.upper,arm.lower))*180/Float.pi
      XCTAssertTrue((7...13).contains(bend))
      XCTAssertLessThan(abs(arm.upper.x-arm.lower.x),0.01)

      func relief(_ x: Float, _ h: Float) -> Float {
        let axis: Float = side < 0 ? 0.139-0.074*h : 0.152-0.192*h
        let p = CourtPoint3D(side*(axis+x),0.52+h,0.078)
        return RaulPortraitFit.lobbyQuad(p).z-p.z
      }
      XCTAssertEqual(relief(0,0),0)
      XCTAssertEqual(relief(0.04,0.231),0)
      XCTAssertGreaterThan(relief(-0.033,0.056),relief(0,0.056)+0.005)
      XCTAssertGreaterThan(relief(0.044,0.107),relief(0,0.107)+0.004)
      XCTAssertGreaterThan(relief(-0.033,0.056),relief(-0.033,0.107))
      XCTAssertGreaterThan(relief(0.044,0.107),relief(0.044,0.056))
      let cuff = CourtPoint3D(side*0.191,0.747,0.080)
      let quad = CourtPoint3D(side*0.182,0.747,0.069)
      let opening = RaulPortraitFit.lobbyShorts(RaulPortraitFit.shorts(cuff))
      let thigh = RaulPortraitFit.lobbyQuad(RaulPortraitFit.thigh(quad))
      XCTAssertGreaterThan(abs(opening.x)-abs(thigh.x),0.004)
      XCTAssertGreaterThan(opening.z-thigh.z,0.005)
      let belt = CourtPoint3D(side*0.145,1.02,0.04)
      XCTAssertEqual(RaulPortraitFit.lobbyShorts(belt),RaulPortraitFit.lobbyWaist(belt))
    }
  }

  func testLobbySurfaceNormalsStayOutwardAndHandleEmptyFaces() {
    let points: [CourtPoint3D] = [[0,1.25,0],[0.02,1.25,0],[0,1.27,0],[0,1.44,0]]
    let normals = Array(repeating:simd_normalize(CourtPoint3D(0,0.2,1)),count:4)
    let fit = RaulPortraitFit.lobbyNormals(points,normals,triangles:[0,2,1,1,1,1],arm:true)
    XCTAssertEqual(fit[3],normals[3])
    XCTAssertGreaterThan(fit[0].z,0.999)
    XCTAssertEqual(RaulPortraitFit.lobbyNormals(points,normals,triangles:[0,2,6],arm:true),normals)
  }

  func testLobbyGestureLengthsAndLoopContinuity() throws {
    for move in LobbyMove.allCases {
      for right in [false,true] {
        func sample(_ time: Float) -> RaulLobbyAction.Arm? {
          RaulLobbyAction(move:move,time:time).arm(right:right,rest:0)
        }
        if right && move != .autograph {
          XCTAssertNil(sample(0)) // racket and microphone keep their authored grip
          continue
        }
        let start = try XCTUnwrap(sample(0))
        var previous = start
        for frame in 1...Int((move.duration*60).rounded()) {
          let arm = try XCTUnwrap(sample(Float(frame)/60))
          XCTAssertEqual(simd_length(arm.upper),1,accuracy:0.00001)
          XCTAssertEqual(simd_length(arm.lower),1,accuracy:0.00001)
          XCTAssertLessThan(simd_distance(previous.upper,arm.upper),0.05)
          XCTAssertLessThan(simd_distance(previous.lower,arm.lower),0.09)
          XCTAssertLessThan(abs(previous.supination-arm.supination),0.06)
          previous = arm
        }
        XCTAssertLessThan(simd_distance(start.upper,previous.upper),0.0001)
        XCTAssertLessThan(simd_distance(start.lower,previous.lower),0.0001)
        XCTAssertEqual(start.supination,previous.supination,accuracy:0.0001)
      }
    }
    func cup(_ t: Float) -> Float {
      RaulLobbyAction(move:.autograph,time:t).autographCup(release:4.58)
    }
    XCTAssertEqual(cup(0),cup(Float(LobbyMove.autograph.duration)))
    XCTAssertEqual(cup(4.58),0)
    XCTAssertLessThan(abs(cup(7.2)-cup(7.2-1.0/60)),0.003)
  }

  func testLobbyThighsMaintainMatchingWidthToBothHems() {
    var last: Float = 0
    for y: Float in [0.61,0.64,0.665,0.693,0.722,0.75,0.77] {
      let ring: [CourtPoint3D] = [
        [-0.21,y,0], [0.19,y,0], [-0.133,y,0.094], [0.042,y,0], [-0.034,y,0]
      ]
      let fitted = RaulPortraitFit.lobbyThighSections(ring)
      let width = fitted[4].x-fitted[0].x
      XCTAssertEqual(width,fitted[1].x-fitted[3].x,accuracy:0.0001)
      XCTAssertGreaterThan(width,last)
      XCTAssertLessThan(width,0.185)
      XCTAssertEqual(fitted.map(\.z),ring.map(\.z))
      XCTAssertEqual(fitted.map(\.y),ring.map(\.y))
      last = width
    }
    let outside: [CourtPoint3D] = [[-0.15,0.52,0],[0.13,0.84,0]]
    XCTAssertEqual(RaulPortraitFit.lobbyThighSections(outside),outside)
  }

  func testLobbyElbowHoldsCenterAndReleasesBeforeCuffAndSleeve() {
    let pivot: Float = 1.25
    XCTAssertEqual(RaulPortraitFit.elbowSupport(pivot),1)
    var last: Float = 1
    for millimeters in 1...90 {
      let offset = Float(millimeters)*0.001
      let weight = RaulPortraitFit.elbowSupport(pivot-offset)
      XCTAssertEqual(weight,RaulPortraitFit.elbowSupport(pivot+offset),accuracy:0.00001)
      XCTAssertTrue((0...last).contains(weight))
      XCTAssertLessThan(last-weight,0.023)
      last = weight
    }
    XCTAssertEqual(last,0)
    for side: Float in [-1,1] {
      let point = CourtPoint3D(0.2545*side,pivot,0)
      let a = RaulPortraitFit.lobbyElbow(point+[0.036,0,0])
      let b = RaulPortraitFit.lobbyElbow(point-[0.036,0,0])
      XCTAssertGreaterThan(a.x-b.x,0.08)
    }
  }

  func testRaulMarkerPivotPreservesBarrelAndInkContact() {
    typealias Marker = RaulLobbyHands.Marker
    let bind = CourtPoint3D(-0.3168,1.03,0.036)
    let pivot = CourtPoint3D(0.11,1.22,-0.29)
    let axis = simd_normalize(CourtPoint3D(0.08,0.21,-0.92))
    for tick in 0...80 {
      let u = Float(tick)/80
      let rotation = simd_quatf(angle:u*3-1.5,axis:axis)
      let pen = Marker.pinch-bind+Marker.direction*(0.025+0.048*u)
      let target = pivot+rotation.act(pen)
      for contact: Float in [0,0.25,0.75,1] {
        let pose = Marker.place(wrist:pivot,rest:bind,rotation:simd_quatf(real:1,imag:.zero),
                                target:target,contact:contact)
        let pad = pivot+pose.rotation.act(Marker.pinch-bind)
        let projection = simd_dot(pad-pose.tip,pose.shaft)
        XCTAssertEqual(simd_length(pose.shaft),1,accuracy:0.00001)
        XCTAssertTrue((0.021...0.081).contains(projection))
        XCTAssertLessThan(simd_distance(pad,pose.tip+pose.shaft*projection),0.00001)
        if contact == 1 { XCTAssertLessThan(simd_distance(pose.tip,target),0.00001) }
      }
    }
  }

  func testRaulHandAndCuffShareForearmCenterline() {
    for right in [false,true] {
      let hand = CourtPoint3D(right ? -0.3168 : 0.2845,1.03,0.036)
      let elbow = CourtPoint3D(right ? -0.2545 : 0.2545,1.25,0)
      let frame = RaulLobbyHands.Wrist(elbow:elbow,hand:hand)
      for h: Float in [0.036,0.047,0.059,0.070] {
        let center = hand+frame.axis*h
        var mean = CourtPoint3D.zero
        for i in 0..<36 {
          let a = Float(i)*Float.pi/18
          let p = frame.forearm(center+[0.035*cos(a),0,0.035*sin(a)])
          mean += p/36
          XCTAssertEqual(simd_dot(p-hand,frame.axis),h,accuracy:0.00001)
          XCTAssertLessThan(simd_distance(p,center),0.031)
        }
        XCTAssertLessThan(simd_distance(mean,center),0.00001)
      }
    }
  }

  func testLobbyHandsUseForearmCuffsAndIndependentFingerJoints() throws {
    // Bind landmarks from CourtRaul, in metres.
    let joints: [(String,CourtPoint3D)] = [
      ("forearmR",[-0.2545,1.25,0]),
      ("handR",[-0.3168,1.03,0.036]),
      ("forearmL",[0.2545,1.25,0]),
      ("handL",[0.2845,1.03,0.036]),
      ("curl00",[0.287676,0.9709,0.073978]),
      ("curl01",[0.286084,0.940291,0.082114]),
      ("curl02",[0.273958,0.910009,0.089956]),
      ("curl10",[0.283477,0.9709,0.061028]),
      ("curl11",[0.279749,0.939416,0.066053]),
      ("curl12",[0.266333,0.904096,0.072456]),
      ("curl20",[0.279276,0.9709,0.048078]),
      ("curl21",[0.2738,0.940069,0.049993]),
      ("curl22",[0.25973,0.908508,0.054956]),
      ("curl30",[0.275076,0.9709,0.035128]),
      ("curl31",[0.268096,0.941689,0.033933]),
      ("curl32",[0.255162,0.919451,0.037456]),
      ("opposition",[0.271,1.010,0.061])
    ]
    let names = joints.map { $0.0 }, points = joints.map { $0.1 }
    let cuffs = try XCTUnwrap(RaulLobbyHands.bands(joints:names,bind:points))
    let fingers = try XCTUnwrap(RaulLobbyHands.fingers(joints:names,bind:points))
    XCTAssertEqual(Set(cuffs.vertices.map { names[$0.joint] }),["forearmL","forearmR"])
    XCTAssertTrue(cuffs.vertices.allSatisfy { $0.blend == 0 && $0.joint == $0.next })
    // The full rounded edge clears the wrist pivot. Every cross section
    // must remain circular and perpendicular to its own forearm.
    for fore in [0,2] {
      let wrist = points[fore+1]
      let axis = simd_normalize(points[fore]-wrist)
      let cuff = cuffs.vertices.filter { $0.joint == fore }
      XCTAssertEqual(cuff.count,16*32)
      for start in stride(from:0,to:cuff.count,by:32) {
        let height = simd_dot(cuff[start].point-wrist,axis)
        XCTAssertTrue((0.0039...0.0601).contains(height))
        let center = wrist+height*axis
        let radius = simd_distance(cuff[start].point,center)
        for v in cuff[start..<(start+32)] {
          XCTAssertEqual(simd_dot(v.point-wrist,axis),height,accuracy:0.00001)
          XCTAssertEqual(simd_distance(v.point,center),radius,accuracy:0.00001)
        }
      }
    }
    XCTAssertEqual(Set(fingers.vertices.map { names[$0.next] }),Set(names.dropFirst(4)).union(["handR","handL"]))
    XCTAssertTrue(fingers.vertices.contains { $0.joint == 3 && $0.blend > 0 && $0.blend < 1 })
    for mesh in [cuffs,fingers] {
      XCTAssertFalse(mesh.indices.isEmpty)
      XCTAssertEqual(mesh.indices.count % 3,0)
      XCTAssertTrue(mesh.indices.allSatisfy { mesh.vertices.indices.contains(Int($0)) })
      XCTAssertTrue(mesh.vertices.allSatisfy {
        abs(simd_length($0.normal)-1) < 0.001 && simd_length($0.point).isFinite && (0...1).contains($0.blend)
      })
    }
    for (grip,signing) in [(false,false),(true,false),(true,true)] {
      let hand = try XCTUnwrap(RaulLobbyHands.fingers(joints:names,bind:points,gripping:grip,signing:signing))
      if signing {
        // The index, middle and thumb pads should just compress on
        // the marker's 5.5 mm radius, without a visible air gap.
        let pitch = RaulLobbyHands.Marker.direction
        let palm = RaulLobbyHands.Marker.pinch
        let size = 12*16
        for section in [0..<size,size..<(2*size),(hand.vertices.count-16*9)..<hand.vertices.count] {
          let d = hand.vertices[section].map { v -> Float in
            let delta = v.point-palm
            return simd_length(delta-pitch*simd_dot(delta,pitch))
          }
          XCTAssertTrue((0.0045...0.0055).contains(try XCTUnwrap(d.min())))
        }
      }
      // The hidden wrist edge must stay centered under the terry even
      // at full forearm rotation or with a bent wrist.
      let fore = grip ? 0 : 2
      let origin = points[fore+1]
      let axis = simd_normalize(points[fore]-origin)
      for h: Float in [0,0.013,0.030,0.046] {
        let section = hand.vertices.filter { v in
          v.joint == fore && v.blend == 0 && abs(simd_dot(v.point-origin,axis)-h) < 0.00001
        }
        XCTAssertGreaterThan(section.count,30)
        let center = section.reduce(CourtPoint3D.zero) { $0+$1.point } / Float(section.count)
        XCTAssertLessThan(simd_distance(center,origin+axis*h),0.00001)
        XCTAssertTrue(section.allSatisfy { simd_distance($0.point,center)<0.031 })
      }
      // Every fingertip must reach the same wrist through shared edges.
      // Only the wrist under the cuff may have an open boundary.
      var edges = [SIMD2<UInt32>:Int]()
      var adjacent = [[Int]](repeating:[],count:hand.vertices.count)
      for t in stride(from:0,to:hand.indices.count,by:3) {
        let a = hand.vertices[Int(hand.indices[t])].point
        let b = hand.vertices[Int(hand.indices[t+1])].point
        let c = hand.vertices[Int(hand.indices[t+2])].point
        XCTAssertGreaterThan(simd_length(simd_cross(b-a,c-a)),1e-10)
        for j in 0..<3 {
          let x = hand.indices[t+j], y = hand.indices[t+(j+1)%3]
          edges[[min(x,y),max(x,y)],default:0] += 1
          adjacent[Int(x)].append(Int(y))
        }
      }
      var seen = Set<Int>(), pending = [0]
      while let i = pending.popLast() {
        if seen.insert(i).inserted { pending += adjacent[i] }
      }
      XCTAssertEqual(seen.count,hand.vertices.count)
      for (edge,count) in edges where count != 2 {
        XCTAssertEqual(count,1)
        XCTAssertGreaterThan(hand.vertices[Int(edge.x)].point.y,1.03)
        XCTAssertGreaterThan(hand.vertices[Int(edge.y)].point.y,1.03)
      }
    }
    XCTAssertNil(RaulLobbyHands.fingers(joints:names,bind:[]))
    XCTAssertNil(RaulLobbyHands.bands(joints:[],bind:[]))
  }

  func testLobbyShouldersAndLoweredRacketLoop() {
    let pause = RaulLobbyMotion.pause
    XCTAssertEqual(RaulLobbyMotion.restWeight(0),0)
    XCTAssertEqual(RaulLobbyMotion.restWeight(pause),0)
    XCTAssertEqual(RaulLobbyMotion.restWeight(pause/2),1)
    var p = RaulLocker.stance(phase:0.9)
    RaulLobbyMotion.lowerRacket(&p,by:1)
    XCTAssertEqual(p[.strings],.zero)
    p[.grip] = [0.29,1.01,-0.31]
    p[.strings] = p[.grip]+[0.33,0.03,-0.40]
    p[.racketEdge] = p[.strings]+[0.09,0,0.074]
    p.lobbyTap = LobbyTapArm(grip:p[.grip])
    let foot = p[.rightShoe]
    let length = simd_distance(p[.strings],p[.grip])
    p[.rightShoulder].z += 0.16
    RaulLobbyMotion.align(&p,move:.racketTaps)
    XCTAssertLessThanOrEqual(abs(p[.leftShoulder].z-p[.rightShoulder].z),0.0121)
    for step in 0...72 {
      let t = Double(step)/10
      let w = RaulLobbyMotion.restWeight(t)
      XCTAssertEqual(w,RaulLobbyMotion.restWeight(pause-t),accuracy:0.0001)
      var sample = p
      RaulLobbyMotion.lowerRacket(&sample,by:w)
      XCTAssertEqual(sample[.rightShoe],foot)
      XCTAssertEqual(simd_distance(sample[.strings],sample[.grip]),length,accuracy:0.0001)
      if w == 1 {
        let shaft = simd_normalize(sample[.strings]-sample[.grip])
        XCTAssertLessThan(shaft.y,0)
        XCTAssertGreaterThan(shaft.z,0.6,"Hoop should trail the relaxed wrist")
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
