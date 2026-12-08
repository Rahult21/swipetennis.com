import XCTest

@testable import TennisCore

final class StrokeAnimationTests: XCTestCase {
  func testBaselineForehandUsesRacketHalfAndLeavesDefensiveReachAlone() {
    func stance(_ ball: Double, _ player: Double, side: Int = 0, leftHanded: Bool = false,
                style: TennisStrokeStyle = .groundstroke, defensive: Bool = false) -> StrokeStance? {
      StrokeAnimation.baselineStance(ballX:ball,playerX:player,courtSide:side,
        leftHanded:leftHanded,style:style,defensive:defensive)
    }

    XCTAssertEqual(stance(6.5,6.0),.forehand)
    XCTAssertEqual(stance(6.5,6.65),.forehand)
    XCTAssertEqual(stance(5.6,6.7),.backhand)
    XCTAssertEqual(stance(1.73,1.58,side:1),.forehand)
    XCTAssertEqual(stance(1.73,1.58,leftHanded:true),.forehand)
    XCTAssertNil(stance(6.5,6.65,style:.volley))
    XCTAssertNil(stance(6.5,6.65,defensive:true))
  }

  func testRallyDriveWingFollowsTheHittersCourtHalfOnBothEndsAndHands() {
    for side in 0...1 {
      for athlete in [AthleteModel.raul, .nico] {
        var game = PracticeEngine(settings:.init(local:true,allCourtTraining:false))
        game.playerModels = [athlete,athlete]
        let hand = (side == 0) != athlete.leftHanded ? 1.0 : -1.0
        let middle = PracticeEngine.width/2
        let y = side == 0 ? 22.0 : PracticeEngine.length-22.0
        let beyondWaist = Vec(x:middle+hand*1.3,y:y).world(height:0.95)
        let backhandHalf = Vec(x:middle-hand*1.3,y:y).world(height:0.95)
        let incoming = BallFlight(from:Vec(x:middle,y:PracticeEngine.length-y),
                                  landing:Vec(x:middle,y:y),contact:Vec(x:middle,y:y),
                                  elapsed:1.2,duration:1.5,hitter:1-side,explanation:"",loft:1)
        game.players[side].pos = Vec(x:middle,y:y)
        game.players[side].destination = game.players[side].pos
        XCTAssertEqual(game.rallyDriveStance(side,incoming:incoming,contact:beyondWaist),.forehand)
        XCTAssertEqual(game.rallyDriveStance(side,incoming:incoming,contact:backhandHalf),.backhand)
      }
    }
  }

  func testRunaroundNeedsTimeAndSpaceAfterAWhiteCircleReset() {
    var game = PracticeEngine(settings:.init(local:true,allCourtTraining:false))
    game.playerModels = [.raul,.nico]
    let contact = Vec(x:2.8,y:22)
    let eligible = contact.world(height:0.95)
    var incoming = BallFlight(from:Vec(x:2.8,y:1.8),landing:Vec(x:2.8,y:20.2),
                              contact:contact,elapsed:1.2,duration:1.5,hitter:1,explanation:"",loft:1)
    game.players[0].pos = Vec(x:2.68,y:22)
    game.players[0].destination = game.players[0].pos
    XCTAssertEqual(game.rallyDriveStance(0,incoming:incoming,contact:eligible),.forehand)
    incoming.receiverResetAtWhite = true
    XCTAssertEqual(game.rallyDriveStance(0,incoming:incoming,contact:eligible),.backhand)

    game.players[0].pos.x -= 0.20
    game.players[0].destination = game.players[0].pos
    XCTAssertEqual(game.rallyDriveStance(0,incoming:incoming,contact:eligible),.forehand)
    incoming.duration = 0.86
    incoming.elapsed = 0.80
    XCTAssertEqual(game.rallyDriveStance(0,incoming:incoming,contact:eligible),.backhand)

    incoming.duration = 1.5
    incoming.elapsed = 1.2
    game.players[0].velocity = Vec(x:3,y:0)
    XCTAssertEqual(game.rallyDriveStance(0,incoming:incoming,contact:eligible),.backhand)
    incoming.serve = true
    XCTAssertEqual(game.rallyDriveStance(0,incoming:incoming,contact:eligible),.backhand)
    game.players[0].velocity = .zero
    XCTAssertEqual(game.rallyDriveStance(0,incoming:incoming,contact:eligible),.forehand)
  }

  func testIncomingDriveRecordsWhetherTheReceiverReachedTheWhiteCircle() throws {
    for receivedInTime in [false,true] {
      var game = PracticeEngine(settings:.init(local:true,allCourtTraining:false))
      game.phase = .live
      game.launch(0,aim:Vec(x:4,y:2),kind:.cross)
      let white = try XCTUnwrap(game.recoveryGuide(0))
      game.recoverFromRing(0)
      game.players[0].pos = receivedInTime ? white : Vec(x:white.x+2,y:white.y)
      game.launch(1,aim:Vec(x:3,y:21),kind:.cross)
      XCTAssertEqual(game.flight?.receiverResetAtWhite == true,receivedInTime)
    }
  }

  func testServeReadAccountsForTheLastStepIntoBackhandContact() {
    var game = PracticeEngine(settings:.init(local:true,allCourtTraining:false))
    game.playerModels = [.raul,.nico]
    let contact = Vec(x:2.8,y:22)
    var serve = BallFlight(from:Vec(x:2.8,y:1.8),landing:Vec(x:2.8,y:18.5),
                           contact:contact,elapsed:0.7,duration:0.9,hitter:1,explanation:"",loft:1)
    serve.serve = true
    game.players[0].pos = Vec(x:2.66,y:22)
    game.players[0].destination = Vec(x:2.775,y:22)
    game.players[0].velocity = Vec(x:1,y:0)
    XCTAssertEqual(game.rallyDriveStance(0,incoming:serve,contact:contact.world(height:0.95),arrival:0.12),.backhand)

    game.players[0].pos = game.players[0].destination
    game.players[0].velocity = .zero
    XCTAssertEqual(game.rallyDriveStance(0,incoming:serve,contact:contact.world(height:0.95)),.backhand)
  }

  func testQuickIncomingBallFlowsOutOfRecoveryWithoutPoseJump() {
    var animation = StrokeAnimation()
    animation.hit(style: .groundstroke)
    animation.update(delta: 0.24, lateralBall: 1, arrival: nil, incomingStyle: .groundstroke)
    let previous = animation.pose
    animation.update(delta: 0, lateralBall: -1, arrival: 0.24, incomingStyle: .groundstroke)
    XCTAssertNil(animation.timeAfterContact)
    XCTAssertEqual(animation.pose.grip, previous.grip)
    XCTAssertEqual(animation.pose.racketAngle, previous.racketAngle)
    animation.update(delta: 0.24, lateralBall: -1, arrival: 0, incomingStyle: .groundstroke)
    XCTAssertEqual(animation.pose.grip, animation.contactPose.grip)
  }

  func testContactAnimationUsesElapsedPhysicsTimeWithinTheRenderedFrame() {
    var animation = StrokeAnimation()
    animation.hit(style: .groundstroke, elapsed: 1 / 120)
    XCTAssertEqual(animation.timeAfterContact, 1 / 120)
    XCTAssertNotEqual(animation.pose.grip, animation.contactPose.grip)
  }

  func testBackhandUsesPlayerRelativeLeftForBothEnds() {
    XCTAssertLessThan(StrokeAnimation.lateralBallOffset(ballX: 2, playerX: 4, courtSide: 0), 0)
    XCTAssertLessThan(StrokeAnimation.lateralBallOffset(ballX: 6, playerX: 4, courtSide: 1), 0)
    for side in 0...1 {
      var animation = StrokeAnimation()
      animation.update(
        delta: 0,
        lateralBall: StrokeAnimation.lateralBallOffset(
          ballX: side == 0 ? 2 : 6, playerX: 4, courtSide: side), arrival: 0.4,
        incomingStyle: .groundstroke)
      XCTAssertEqual(animation.stance, .backhand)
      XCTAssertTrue(animation.contactPose.supportHandOnGrip)
      XCTAssertLessThan(animation.contactPose.racketCentre.x, 0)
    }
  }

  func testDeadBandAndStrokeCommitPreventRacketFlips() {
    var animation = StrokeAnimation()
    animation.update(delta: 0, lateralBall: -0.4, arrival: 0.4, incomingStyle: .groundstroke)
    animation.update(delta: 0, lateralBall: 0.06, arrival: 0.3, incomingStyle: .groundstroke)
    XCTAssertEqual(animation.stance, .backhand)
    animation.update(delta: 0, lateralBall: -0.3, arrival: 0.10, incomingStyle: .groundstroke)
    animation.update(delta: 0, lateralBall: 1, arrival: 0.05, incomingStyle: .groundstroke)
    XCTAssertEqual(animation.stance, .backhand)
    animation.hit(style: .groundstroke)
    animation.update(delta: 0.15, lateralBall: 1, arrival: 0.5, incomingStyle: .groundstroke)
    XCTAssertEqual(animation.stance, .backhand)
    animation.update(delta: 0.6, lateralBall: 1, arrival: 0.5, incomingStyle: .groundstroke)
    XCTAssertEqual(animation.stance, .forehand)
  }

  func testForwardSwingArrivesAtContactWithoutDiscontinuity() {
    for lateral in [-1.0, 1.0] {
      var animation = StrokeAnimation()
      animation.update(delta: 0, lateralBall: lateral, arrival: 0.12, incomingStyle: .groundstroke)
      let prepared = animation.pose
      animation.update(delta: 0, lateralBall: lateral, arrival: 0, incomingStyle: .groundstroke)
      let impact = animation.pose
      XCTAssertNotEqual(prepared.racketAngle, impact.racketAngle)
      animation.hit(style: .groundstroke)
      XCTAssertEqual(animation.pose.grip, impact.grip)
      XCTAssertEqual(animation.pose.racketAngle, impact.racketAngle)
      animation.update(delta: 0.2, lateralBall: lateral, arrival: nil, incomingStyle: .groundstroke)
      XCTAssertEqual(animation.pose.grip, animation.finishPose.grip)
      animation.update(delta: 1, lateralBall: lateral, arrival: nil, incomingStyle: .groundstroke)
      XCTAssertEqual(animation.pose.grip, animation.readyPose.grip)
    }
  }

  func testContactReachKeepsBallOnStringsForCentredAndStretchedContacts() {
    for reach in [0.0, 7, 20, 35] {
      for lateral in [-1.0, 1.0] {
        var animation = StrokeAnimation()
        animation.update(
          delta: 0, lateralBall: lateral, arrival: 0.3, incomingStyle: .groundstroke, reach: reach)
        XCTAssertEqual(animation.contactPose.racketCentre.x, reach * lateral, accuracy: 0.0001)
        XCTAssertEqual(animation.contactPose.racketCentre.y, 31, accuracy: 0.0001)
      }
    }
  }

  func testVolleyIsCompactAndServeIsOverhead() {
    var volley = StrokeAnimation()
    var ground = StrokeAnimation()
    var serve = StrokeAnimation()
    volley.update(delta: 0, lateralBall: 1, arrival: 0.15, incomingStyle: .volley)
    ground.update(delta: 0, lateralBall: 1, arrival: 0.15, incomingStyle: .groundstroke)
    XCTAssertLessThan(abs(volley.preparedPose.shoulderTurn), abs(ground.preparedPose.shoulderTurn))
    XCTAssertLessThan(volley.recoveryDuration, ground.recoveryDuration)
    serve.hit(style: .serve)
    XCTAssertGreaterThan(serve.contactPose.racketCentre.y, 55)
    XCTAssertFalse(serve.contactPose.supportHandOnGrip)
  }

  func testVolleySwingAnticipatesReachInsteadOfWaitingForBallAtBody() {
    for side in 0...1 {
      let from = Vec(x: 4, y: side == 0 ? 1 : 23)
      let landing = Vec(x: 4, y: side == 0 ? 23 : 1)
      let player = Vec(x: 4, y: side == 0 ? 17 : 7)
      var flight = BallFlight(
        from: from, landing: landing, contact: landing, duration: 2, hitter: 1 - side,
        fault: nil, explanation: "", loft: 1, serve: false)
      let progress = StrokeAnimation.volleyContactProgress(
        flight: flight, player: player, side: side)
      XCTAssertNotNil(progress)
      if let progress {
        let contactY = from.y + (landing.y - from.y) * progress / 0.8
        XCTAssertEqual(abs(contactY - player.y), 0.9, accuracy: 0.0001)
      }
      XCTAssertNil(
        StrokeAnimation.volleyContactProgress(
          flight: flight, player: Vec(x: 6, y: player.y), side: side))
      flight.serve = true
      XCTAssertNil(
        StrokeAnimation.volleyContactProgress(flight: flight, player: player, side: side))
      flight.serve = false
      flight.loft = 2.5
      XCTAssertNil(
        StrokeAnimation.volleyContactProgress(flight: flight, player: player, side: side))
    }
  }
}
