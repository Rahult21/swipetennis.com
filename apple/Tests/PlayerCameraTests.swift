import XCTest
import simd
@testable import TennisCore

final class PlayerCameraTests: XCTestCase {
  private func serviceView(side: Int, fromRight: Bool, aspect: Float, style: MatchViewpoint) -> PlayerCamera {
    let player = Vec(x:(side == 0) == fromRight ? 4.8 : 3.43,y:ServeGeometry.stanceDepth(side))
    return PlayerCamera.frame(side:side,player:player,trackedX:Float(player.x),receiver:nil,recovery:nil,
      ball:player.world(height:2.95),aspect:aspect,intro:1,reduceMotion:false,style:style,serving:true)
  }

  func testIncomingServesStayVisibleThroughTheBounce() throws {
    for seed in [0.25,0.5,0.85] {
      var game = PracticeEngine(settings:.init(surface:.hard,allCourtTraining:false))
      game.scoring = PracticeScore(format:.tennis,firstServer:1)
      game.start(random:{seed})
      var motion = CourtPerformance(game:game)
      var sawBounce = false
      for _ in 0..<900 {
        game.step(PointReplay.tick,random:{seed})
        guard game.receivingServe(0), !game.isResolvingPoint else { break }
        motion.update(game:game,dt:PointReplay.tick)
        let pose = try XCTUnwrap(motion.frame)
        if game.phase == .live && pose.ball.z > 18.4 { sawBounce = true }
        for aspect: Float in [0.46,2.17] {
          let lens = PlayerCamera.serveReturn(side:0,fromRight:true,player:game.players[0].pos,mark:game.contactGuide(0),
            ball:pose.ball,aspect:aspect,style:.baseline,reduceMotion:false)
          for point in [pose.ball,pose.near[.leftShoe],pose.near[.rightShoe],pose.near[.head]] {
            let screen = lens.projected(point,aspect:aspect)
            XCTAssertLessThan(max(abs(screen.x),abs(screen.y)),1)
          }
          let serve = serviceView(side:0,fromRight:true,aspect:aspect,style:.baseline)
          XCTAssertEqual(lens.eye.z,serve.eye.z)
          XCTAssertEqual(lens.eye.y,serve.eye.y)
        }
      }
      XCTAssertTrue(sawBounce)
    }
  }

  func testReceiveViewStartsBeforeTossAndEndsOnReturnHit() {
    var game = PracticeEngine(settings:.init(local:true))
    game.start()
    let server = game.scoring.server, receiver = 1-server
    XCTAssertTrue(game.receivingServe(receiver))
    XCTAssertFalse(game.receivingServe(server))
    game.phase = .serveFault
    XCTAssertTrue(game.receivingServe(receiver))
    game.phase = .live
    game.servePreparation = nil
    game.launch(server,aim:Vec(x:3,y:6.2),kind:.cross,serve:true,serveNumber:2)
    XCTAssertTrue(game.receivingServe(receiver))
    XCTAssertFalse(game.receivingServe(server))
    game.launch(receiver,aim:Vec(x:6,y:22),kind:.cross)
    XCTAssertFalse(game.receivingServe(receiver))
    XCTAssertFalse(game.receivingServe(server))
  }

  func testMatchingServeViewKeepsTheCourtInFrontAndBothEndsPlayable() {
    for side in 0...1 {
      let sign: Float = side == 0 ? 1 : -1
      let end = side == 0 ? Float(PracticeEngine.length) : 0
      for aspect: Float in [0.43,0.46,0.75,1,1.33,2.18] {
        for style in MatchViewpoint.allCases {
          for right in [true,false] {
            let x = right ? 6.1 : 2.13
            let player = Vec(x:x,y:Double(end+sign*0.83))
            let toss = CourtPoint3D(right ? 3.43 : 4.8,3.65,end-sign*24.6)
            for number in [1,2] {
              for lane in [4.4,6.1,9.38] {
                let mark = Vec(x:right ? lane : 8.23-lane,y:ServeGeometry.returnDepth(server:1-side,number:number))
                let lens = PlayerCamera.serveReturn(side:side,fromRight:(side == 0) == right,player:player,mark:mark,ball:toss,
                                                   aspect:aspect,style:style,reduceMotion:false)
                let setback = (lens.eye.z-end)*sign
                let serve = serviceView(side:side,fromRight:(side == 0) == right,aspect:aspect,style:style)
                XCTAssertEqual(lens.eye.z,serve.eye.z)
                XCTAssertEqual(lens.eye.y,serve.eye.y)
                XCTAssertEqual(lens.target.z,serve.target.z)
                XCTAssertEqual(lens.target.y,serve.target.y)
                if lane == 6.1 && style == .baseline {
                  XCTAssertEqual(lens.eye,serve.eye)
                  XCTAssertEqual(lens.target,serve.target)
                  XCTAssertEqual(lens.verticalFOV,serve.verticalFOV)
                }
                let pitch = atan2(lens.eye.y-lens.target.y,abs(lens.eye.z-lens.target.z))
                let lowerRay = pitch+lens.verticalFOV * .pi/360
                let floor = setback-lens.eye.y/tan(lowerRay)
                XCTAssertLessThan(floor,CourtRunoff.rearBoard)
                for p in [toss,player.world(),player.world(height:2.2),mark.world(),mark.world(height:1.4)] {
                  let screen = lens.projected(p,aspect:aspect)
                  XCTAssertLessThan(max(abs(screen.x),abs(screen.y)),0.99,"\(side) \(style) \(aspect) \(lane) \(p)")
                }
              }
            }
          }
        }
      }
    }
  }

  func testReturnTrackingCannotRetreatThroughBoardsAndReducedMotionStaysStill() {
    for motion in [true,false] {
      var first: PlayerCamera?
      for x in [-1.1,4.1,9.33] {
        let player = Vec(x:x,y:24.6), mark = Vec(x:x,y:23.77)
        let lens = PlayerCamera.serveReturn(side:0,fromRight:true,player:player,mark:mark,ball:mark.world(height:1.2),
                                           aspect:0.46,style:.baseline,reduceMotion:motion)
        let ball = Vec(x:8.23-x,y:23.77).world(height:1.2)
        let fit = lens.fittingIncomingServe(ball,mark:mark,aspect:0.46)
        XCTAssertEqual(lens.eye.y,fit.eye.y)
        XCTAssertEqual(lens.eye.z,fit.eye.z)
        if motion { XCTAssertEqual(lens.eye,fit.eye) }
        XCTAssertLessThan(abs(fit.projected(mark.world(),aspect:0.46).x),1)
        let pitch = atan2(fit.eye.y-fit.target.y,fit.eye.z-fit.target.z)
        let floor = fit.eye.z-fit.eye.y/tan(pitch+fit.verticalFOV * .pi/360)
        XCTAssertLessThan(floor,Float(PracticeEngine.length)+CourtRunoff.rearBoard)
        XCTAssertLessThan(abs(fit.projected(ball,aspect:0.46).x),1)
        if motion, let first {
          XCTAssertEqual(first.eye,lens.eye)
          XCTAssertEqual(first.target,lens.target)
          XCTAssertEqual(first.verticalFOV,lens.verticalFOV)
        }
        first = lens
      }
    }
  }

  func testServiceCameraStaysHighAndFitsEitherBlueTarget() {
    for side in 0...1 {
      let sign: Float = side == 0 ? 1 : -1
      for aspect: Float in [0.43,0.62,1.3,2.18] {
        for x in [3.43,4.8] {
          let player = Vec(x:x,y:ServeGeometry.stanceDepth(side))
          let ball = player.world(height:2.95)
          let view = PlayerCamera.frame(side:side,player:player,trackedX:Float(x),receiver:nil,recovery:nil,
            ball:ball,aspect:aspect,intro:1,reduceMotion:false,style:.baseline,serving:true)
          if aspect < 1 {
            let rally = PlayerCamera.frame(side:side,player:player,trackedX:Float(x),receiver:nil,recovery:nil,
              ball:ball,aspect:aspect,intro:1,reduceMotion:false,style:.baseline)
            XCTAssertGreaterThan((view.eye-view.target).y/abs(view.eye.z-view.target.z),
                                 (rally.eye-rally.target).y/abs(rally.eye.z-rally.target.z))
          }
          for targetX: Float in [0,4.115,8.23] {
            for depth: Float in [0.25,Float(ServeGeometry.serviceLine)] {
              let screen = view.projected([targetX,0,Float(PracticeEngine.net)-sign*depth],aspect:aspect)
              XCTAssertLessThan(max(abs(screen.x),abs(screen.y)),0.98)
            }
          }
        }
      }
    }
  }

  func testPlayerViewContainsRacketAndFeetThroughWidePortraitFollowThrough() throws {
    let aspect: Float = 0.46
    for shot in [StudioStroke.forehand,.backhand,.serve,.volley] {
      let clip = try XCTUnwrap(StrokeStudioClip(shot))
      for k in 0...36 {
        let frame = try XCTUnwrap(clip.frame(clip.duration*Double(k)/36))
        let pose = frame.near
        let hip = (pose[.leftHip]+pose[.rightHip])*0.5
        let camera = PlayerCamera(eye:hip+[-0.88,1.4,3.65],target:hip+[-1.2,-0.2,-6.8],verticalFOV:58)
          .including(frame.ball,aspect:aspect).including(pose,aspect:aspect)
        for joint: BodyJoint in [.head,.leftHand,.grip,.strings,.racketEdge,.leftShoe,.rightShoe] {
          let p = camera.projected(pose[joint],aspect:aspect)
          XCTAssertLessThan(max(abs(p.x),abs(p.y)),1,"\(shot) at sample \(k), \(joint)")
        }
      }
    }
  }
  func testHandshakeOrbitReturnsOverTheStandsAndReduceMotionHoldsTheClasp() {
    for aspect: Float in [0.43,0.68,1.2,2.15] {
      let last = MatchCeremony.camera(seconds:MatchCeremony.duration,aspect:aspect,reduceMotion:false)
      let center = CourtPoint3D(4.115,0,11.885)
      for x: Float in [-22,22] { for z: Float in [-29.6,29.6] {
        let seat = last.projected(center+[x,8.5,z],aspect:aspect)
        XCTAssertLessThan(max(abs(seat.x),abs(seat.y)),1)
      } }
      var previous: Float?, rotation: Float = 0
      let still = MatchCeremony.camera(seconds:0,aspect:aspect,reduceMotion:true)
      for step in 0...20 {
        let seconds = Double(step)/20
        let depth = Float(MatchCeremony.distanceToNet(at:seconds))
        let tracking = MatchCeremony.camera(seconds:seconds,aspect:aspect,reduceMotion:false)
        for camera in [still,tracking] { for side: Float in [-1,1] { for shoulder: Float in [-0.27,0.27] {
          let headAndShoulders = center+[shoulder-side*0.14,1.78,side*depth]
          let p = camera.projected(headAndShoulders,aspect:aspect)
          XCTAssertLessThan(max(abs(p.x),abs(p.y)),0.99)
        } } }
      }
      for t in stride(from:0.0,through:MatchCeremony.duration,by:0.05) {
        let shot = MatchCeremony.camera(seconds:t,aspect:aspect,reduceMotion:false)
        let delta = shot.eye-shot.target, bearing = atan2(delta.x,delta.z)
        if let previous { rotation += atan2(sin(bearing-previous),cos(bearing-previous)) }
        previous = bearing
        XCTAssertEqual(still.eye,MatchCeremony.camera(seconds:t,aspect:aspect,reduceMotion:true).eye)
      }
      XCTAssertGreaterThan(abs(rotation),2 * .pi)
      XCTAssertLessThan(simd_distance(simd_normalize(last.eye-last.target),[0,1,0]),0.01)
    }
  }

  func testPlayerBallAndNextRingFitBothEndsAndOrientations() {
    for side in 0...1 { for aspect: Float in [0.43,0.68,1.2,2.15] {
      for nearX in [-0.6,4.115,8.83] { for depth in [15.2,22.7,25.1] {
        let feet = Vec(x:nearX,y:side == 0 ? depth : 23.77-depth)
        let ring = Vec(x:8.23-nearX,y:feet.y)
        let white = Vec(x:4.115,y:side == 0 ? 24.1 : -0.33)
        let ball = ring.world(height:1.6)
        for style in [MatchViewpoint.baseline, .close, .courtside] {
          let view = PlayerCamera.frame(side:side,player:feet,trackedX:Float(nearX),receiver:ring,recovery:white,
                                        ball:ball,aspect:aspect,intro:1,reduceMotion:false,style:style)
          for point in [feet.world(),feet.world(height:2.95),ball,ring.world(),white.world()] {
            let projected = view.projected(point,aspect:aspect)
            XCTAssertLessThan(max(abs(projected.x),abs(projected.y)),1)
          }
        }
      } }
    } }
  }
  func testLandscapeRailFramesBothBaselinesTheWallScoreAndTheChair() {
    for side in 0...1 {
      let aspect: Float = 2.17, base = side == 0 ? Float(23.77) : 0
      let sign: Float = side == 0 ? 1 : -1
      let feet = Vec(x:4.1,y:Double(base+sign*0.5))
      let camera = PlayerCamera.frame(side:side,player:feet,trackedX:4.1,receiver:nil,recovery:nil,
        ball:feet.world(height:1),aspect:aspect,intro:1,reduceMotion:false,style:.baseline)
      let near = camera.projected([4.115,0,base],aspect:aspect)
      let far = camera.projected([4.115,0,23.77-base],aspect:aspect)
      XCTAssertGreaterThan(far.y-near.y,1.18)
      XCTAssertLessThan(near.y,-0.58)
      for landmark: CourtPoint3D in [[4.115,2.78,23.77-base-sign*9.68],[11.1,3.1,11.8]] {
        let p = camera.projected(landmark,aspect:aspect)
        XCTAssertLessThan(max(abs(p.x),abs(p.y)),1)
      }
    }
  }

  func testSpeedGunMeasuresInitialThreeDimensionalBallVelocity() throws {
    var game = PracticeEngine(settings:.init(local:true))
    game.phase = .live
    for kind: ShotKind in [.cross,.lob,.drop] {
      game.launch(0,aim:Vec(x:2.4,y:4.2),kind:kind)
      let flight = try XCTUnwrap(game.flight)
      let t = 0.001
      let distance = simd_distance(flight.worldBall(at:t),flight.launchPoint)
      let measured = Int((Double(distance)*3.6/flight.time(at:t)).rounded())
      XCTAssertEqual(flight.launchSpeedKPH,measured,accuracy:1)
    }
  }

  func testPortraitReturnFramesTheTwoBaselinesAndNearAthlete() {
    let aspect: Float = 0.46
    for end in 0...1 {
      let near = Vec(x: end == 0 ? 6.2 : 2.03, y: end == 0 ? 24.7 : -0.93)
      let camera = PlayerCamera.frame(side:end,player:near,trackedX:Float(near.x),receiver:near,recovery:nil,
        ball:near.world(),aspect:aspect,intro:1,reduceMotion:false,style:.baseline)
      let feet = camera.projected(near.world(),aspect:aspect)
      let far = camera.projected([4.115,0,end == 0 ? 0 : 23.77],aspect:aspect)
      XCTAssertLessThan(feet.y,-0.50)
      XCTAssertGreaterThan(far.y,0.44)
      XCTAssertGreaterThan(far.y-feet.y,0.99)
    }
  }

  func testBaselineViewMakesTheNearPlayerLargerAndReduceMotionKeepsItsWideFrame() {
    let feet = Vec(x:4.115,y:24.3)
    func view(_ kind: MatchViewpoint, motion: Bool = false) -> PlayerCamera {
      PlayerCamera.frame(side:0,player:feet,trackedX:4.115,receiver:nil,recovery:nil,ball:feet.world(height:2.7),
                         aspect:0.62,intro:1,reduceMotion:motion,style:kind)
    }
    func height(_ camera: PlayerCamera) -> Float {
      abs(camera.projected(feet.world(height:1.8),aspect:0.62).y-camera.projected(feet.world(),aspect:0.62).y)
    }
    XCTAssertGreaterThan(height(view(.baseline)),height(view(.wide))*1.5)
    XCTAssertEqual(view(.baseline,motion:true).eye,view(.wide,motion:true).eye)
  }
  func testCloserAnglesIncreasePlayerSizeOnBothEnds() {
    for side in 0...1 { for aspect: Float in [0.46,0.62,1.6,2.18] {
      let feet = Vec(x:4.115,y:side == 0 ? 24.3 : -0.53)
      for serving in [false,true] {
        func size(_ style: MatchViewpoint) -> Float {
          let view = PlayerCamera.frame(side:side,player:feet,trackedX:4.115,receiver:nil,recovery:nil,
            ball:feet.world(height:1),aspect:aspect,intro:1,reduceMotion:false,style:style,serving:serving)
          return abs(view.projected(feet.world(height:1.8),aspect:aspect).y-view.projected(feet.world(),aspect:aspect).y)
        }
        XCTAssertGreaterThan(size(.close),size(.baseline)*1.06)
        XCTAssertGreaterThan(size(.courtside),size(.close)*1.06)
      }
    } }
  }

  func testBaselineAndWideViewsFrameTheBallBehindEitherBaseline() {
    for aspect: Float in [0.43,2.18] { for side in 0...1 {
      let feet = Vec(x:5.8,y:side == 0 ? 23.2 : 0.57)
      for style in MatchViewpoint.allCases { for still in [true,false] {
        func camera(_ ball: CourtPoint3D) -> PlayerCamera {
          PlayerCamera.frame(side:side,player:feet,trackedX:5.8,receiver:nil,recovery:nil,
                             ball:ball,aspect:aspect,intro:1,reduceMotion:still,style:style)
        }
        for x: Float in [-3.5,11.7] { for z: Float in [-7.0,30.77] {
          let ball = CourtPoint3D(x,0.35,z)
          let view = camera(ball), p = view.projected(ball,aspect:aspect)
          XCTAssertLessThan(max(abs(p.x),abs(p.y)),1)
          if still { XCTAssertEqual(camera(feet.world()).eye,view.eye) }
        } }
      } }
    } }
  }

  func testReplayEyeBacksUpAlongItsAxisForABallPassingTheReceiver() {
    for side: Float in [-1,1] { for aspect: Float in [0.43,2.18] {
      let aim = CourtPoint3D(4.1,0.7,11.885+side*6.0)
      let eye = aim+[side*0.9,1.65,side*10.45]
      let close = PlayerCamera(eye:eye,target:aim,verticalFOV:58)
      let ball = CourtPoint3D(-1.8,1.0,11.885+side*20)
      let pulledBack = close.including(ball,aspect:aspect)
      let projection = pulledBack.projected(ball,aspect:aspect)
      XCTAssertLessThan(max(abs(projection.x),abs(projection.y)),1)
      XCTAssertEqual(pulledBack.target,aim)
      XCTAssertGreaterThan(simd_dot(simd_normalize(eye-aim),simd_normalize(pulledBack.eye-aim)),0.99999)
      XCTAssertEqual(close.including(aim,aspect:aspect).eye,eye)
    } }
  }

  func testSpinTracksFlightDirectionAndReversesForSlice() throws {
    func spin(_ kind: ShotKind, _ hitter: Int, elapsed: Double = 0) -> simd_quatf {
      var game = PracticeEngine(settings:.init())
      game.phase = .live
      let from = Vec(x:4,y:hitter == 0 ? 23.0 : 1.0), to = Vec(x:4,y:24-from.y)
      game.flight = BallFlight(from:from,landing:to,contact:to,elapsed:elapsed,duration:1,hitter:hitter,
                               fault:nil,explanation:"",loft:1,kind:kind)
      var spin = BallRotation()
      spin.advance(game,dt:PointReplay.tick)
      return spin.orientation
    }
    let normal = spin(.cross,0), slice = spin(.slice,0), far = spin(.cross,1)
    XCTAssertLessThan(simd_dot(normal.axis,slice.axis),-0.99)
    XCTAssertLessThan(simd_dot(normal.axis,far.axis),-0.99)
    XCTAssertGreaterThan(normal.angle,spin(.cross,0,elapsed:0.85).angle)
    let clip = try XCTUnwrap(StrokeStudioClip(.serve))
    let shot = clip.recording, frame = try XCTUnwrap(shot.frame(at:clip.impact + 0.15))
    let trimmed = shot.suffix(from:12)
    let same = try XCTUnwrap(trimmed.frame(at:clip.impact+0.15-12*PointReplay.tick))
    XCTAssertGreaterThan(abs(simd_dot(frame.ballRotation.vector,same.ballRotation.vector)),0.9999)
  }

  func testContactReviewLoopsAcrossTheRecordedStrike() throws {
    let clip = try XCTUnwrap(StrokeStudioClip(.serve))
    let range = try XCTUnwrap(clip.recording.contactWindow)
    let strike = try XCTUnwrap(clip.recording.strikes.last)
    XCTAssertTrue(range.contains(strike.time))
    XCTAssertLessThan(range.lowerBound,strike.time)
    let lap = range.upperBound-range.lowerBound
    for turn in 0..<6 {
      XCTAssertEqual(PointReplay.loopTime(strike.time + lap*Double(turn),in:range),strike.time,accuracy:0.0001)
    }
    XCTAssertNil(PointReplay().contactWindow)
  }

  func testServeTossStaysInPalmAndDescendsOntoRacket() {
    for side in 0...1 { for power in [false,true] {
      let feet = Vec(x:3.11,y:side == 0 ? 24.4 : -0.63)
      func ball(_ t: Float) -> CourtPoint3D { ServiceToss.ball(feet:feet,side:side,progress:t,explosive:power) }
      for t in stride(from:Float(0),through:ServiceToss.release,by:0.02) {
        XCTAssertEqual(ball(t),ServiceToss.palm(feet:feet,side:side,progress:t))
      }
      XCTAssertGreaterThan(ball(0.7).y,ball(1).y)
      XCTAssertGreaterThan(ball(0.98).y,ball(1).y)
      XCTAssertLessThan(simd_distance(ball(1),serviceImpact(at:feet,side:side,explosive:power)),0.001)
    } }
  }
}
