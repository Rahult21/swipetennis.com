import XCTest
import simd
@testable import TennisCore

final class DefensiveMovementTests: XCTestCase {
  private func wideBall(receiver: Int, gap: Double, local: Bool, kind: ShotKind = .cross) -> PracticeEngine {
    var game = PracticeEngine(settings: .init(local: local, difficulty: .medium, style: .allcourt, surface: .hard))
    game.phase = .live
    let z = receiver == 0 ? 22.0 : 1.77
    game.players[1-receiver].pos = Vec(x: 4, y: PracticeEngine.length-z)
    game.launch(1-receiver, aim: Vec(x: 4, y: z), kind: kind)
    let f = game.flight!
    let impact = f.worldBall(at: 0.99).courtPosition
    game.players[receiver].pos = Vec(x: impact.x-gap,y: impact.y)
    game.players[receiver].destination = game.players[receiver].pos
    game.flight?.elapsed = f.time(at: 0.99)-0.78
    return game
  }

  func testFourMetreDefensiveJumpOnEitherEndUsesRealRacketContact() throws {
    for receiver in 0...1 {
      for dt in [1.0/120,1.0/60,1.0/30] {
        var game = wideBall(receiver: receiver,gap: 4,local: receiver == 0)
        let start = game.players[receiver].pos
        let original = try XCTUnwrap(game.flight)
        let target = original.worldBall(at:0.99)
        var last = start
        var jumped = false
        for _ in 0..<160 where game.flight?.hitter != receiver && game.phase == .live {
          game.step(dt,interactiveRally:true,random:{0.6})
          let here = game.players[receiver].pos
          XCTAssertLessThanOrEqual(here.distance(to:last),dt*10*0.44704+0.00001)
          last = here
          if game.players[receiver].netEffort?.stroke == .jumpLob { jumped = true }
        }
        let outgoing = try XCTUnwrap(game.flight)
        XCTAssertTrue(jumped)
        XCTAssertEqual(outgoing.hitter,receiver)
        XCTAssertTrue(outgoing.isDefensiveLob)
        XCTAssertNil(outgoing.fault)
        XCTAssertGreaterThan(start.distance(to:last),2.8)
        XCTAssertLessThan(last.distance(to:target.courtPosition),0.93)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(outgoing.strikeOrigin),target),0.002)
      }
    }
  }

  func testFourMetresIsMeasuredToTheInterceptionAndFaultsAreExcluded() {
    for side in 0...1 {
      for gap in [0.5,4.02] {
        var game = wideBall(receiver:side,gap:gap,local:true)
        game.prepareJumpLob(side,incoming:game.flight!,dt:1/120)
        XCTAssertNil(game.players[side].netEffort)
      }
      var fault = wideBall(receiver:side,gap:3.75,local:true)
      fault.flight?.serve = true
      fault.flight?.fault = "wide"
      fault.prepareJumpLob(side,incoming:fault.flight!,dt:1/120)
      XCTAssertNil(fault.players[side].netEffort)
    }
  }

  func testAnOrdinaryGroundstrokeWindowStillRequiresTheTimedSwipe() throws {
    var game = wideBall(receiver:0,gap:3.2,local:true)
    game.flight?.reboundDepth = 4.50
    let f = try XCTUnwrap(game.flight)
    game.players[0].pos = f.contact
    game.players[0].destination = f.contact
    let distance = f.worldBall(at:0.99).courtPosition.distance(to:f.contact)
    XCTAssertGreaterThan(distance,PracticeEngine.contactRadius+0.3)
    XCTAssertLessThan(distance,4)
    let time = f.time(at:0.99)-0.25
    game.flight?.elapsed = time
    XCTAssertNotNil(game.contactWindow(0))
    game.prepareJumpLob(0,incoming:game.flight!,dt:1/120)
    XCTAssertNil(game.players[0].netEffort)
    var motion = AthleteMotion()
    var last = motion.sample(game:game,side:0,hit:false,dt:0,reduceMotion:false)
    for _ in 0..<120 where game.phase == .live {
      game.step(1/120,interactiveRally:true,random:{0.61})
      let current = motion.sample(game:game,side:0,hit:false,dt:1/120,reduceMotion:false)
      if game.isResolvingPoint {
        XCTAssertLessThan(simd_distance(current[.grip],last[.grip]),0.09)
        XCTAssertLessThan(simd_distance(current[.leftHip],last[.leftHip]),0.045)
      }
      last = current
    }
    XCTAssertEqual(game.flight?.hitter,1)
    XCTAssertTrue(game.isResolvingPoint)
  }

  func testRunningSaveOnALowDropMeetsTheBallBeforeItDies() throws {
    for side in 0...1 {
      var game = wideBall(receiver:side,gap:3.7,local:true,kind:.drop)
      let incoming = try XCTUnwrap(game.flight)
      let ball = incoming.worldBall(at:0.91)
      let start = Vec(x:Double(ball.x)-3.7,y:Double(ball.z))
      game.players[side].pos = start
      game.players[side].destination = start
      game.flight?.elapsed = incoming.time(at:0.91)-0.75
      var motion = AthleteMotion(), hitPose: AthletePose?
      let serial = game.contactSerial
      for _ in 0..<160 where game.contactSerial == serial {
        game.step(1/120,interactiveRally:true,random:{0.65})
        let hit = game.contactSerial != serial
        let p = motion.sample(game:game,side:side,hit:hit,dt:1/120,reduceMotion:false)
        if hit { hitPose = p }
      }
      XCTAssertTrue(game.flight?.isDefensiveLob == true)
      XCTAssertEqual(game.flight?.hitter,side)
      let rescue = try XCTUnwrap(game.flight)
      let peak = (0...80).map { rescue.altitude(at: Double($0) / 100) }.max()!
      XCTAssertTrue((3.8...4.2).contains(peak))
      XCTAssertGreaterThan(ball.y,0.23)
      let hit = try XCTUnwrap(hitPose)
      XCTAssertLessThan(simd_distance(hit[.strings],ball),0.003)
      XCTAssertLessThan(hit[.rightHip].y,1.0)
      XCTAssertLessThan(min(hit[.leftShoe].y,hit[.rightShoe].y),0.079)
      XCTAssertLessThan(max(hit[.leftShoe].y,hit[.rightShoe].y),0.15)
      XCTAssertLessThan(hit[.leftElbow].y,hit[.leftShoulder].y-0.05)
    }
  }

  func testSavePreservesEntryVelocityAndCarriesMomentumThroughContact() throws {
    let entering = Vec(x:1.5,y:-0.4)
    let effort = NetEffort(stroke:.jumpLob,serial:3,startTime:1,impactTime:1.7,progress:0.99,
      from:Vec(x:0,y:2),landing:Vec(x:3,y:2),target:[3.7,1,2],reachable:true,
      afterBounce:true,entryVelocity:entering)
    let data = try JSONEncoder().encode(effort)
    let snapshot = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
    XCTAssertEqual(snapshot["stroke"] as? String,"volley")
    XCTAssertEqual(try JSONDecoder().decode(NetEffort.self,from:data).stroke,.jumpLob)
    let legacy = snapshot.filter { $0.key != "runningLob" && $0.key != "entryVelocity" }
    let old = try JSONDecoder().decode(NetEffort.self,from:JSONSerialization.data(withJSONObject:legacy))
    XCTAssertEqual(old.stroke,.volley)
    let dt = 0.0001
    func velocity(at time: Double) -> Vec {
      let a = effort.position(at:time), b = effort.position(at:time+dt)
      return Vec(x:(b.x-a.x)/dt,y:(b.y-a.y)/dt)
    }
    XCTAssertLessThan(velocity(at:1).distance(to:entering),0.01)
    XCTAssertLessThan(velocity(at:1.7-dt).distance(to:velocity(at:1.7)),0.01)
    XCTAssertGreaterThan(velocity(at:1.7).x,0.8)
    XCTAssertEqual(velocity(at:1.93),.zero)
    XCTAssertLessThan(effort.position(at:2).distance(to:effort.landing),0.25)
  }

  func testOpponentAbandonsAPassedAirContactAndChasesTheRebound() throws {
    var game = PracticeEngine(settings:.init(difficulty:.medium,style:.volley))
    game.phase = .live
    game.players[0].pos = Vec(x:2,y:23)
    game.players[1].pos = Vec(x:6.6,y:7)
    game.attacking[1] = true
    game.launch(0,aim:Vec(x:1.2,y:1.5),kind:.cross)
    let passed = game.flight!.time(at:0.83)
    game.flight?.elapsed = passed
    let flight = try XCTUnwrap(game.flight)
    XCTAssertEqual(game.intercept(1),flight.contact)
    game.step(1/120,interactiveRally:true,random:{0.62})
    XCTAssertLessThan(game.players[1].destination.distance(to:flight.contact),0.01)
  }

  func testOpponentCommitsToTheReboundWhenTheLobIsAlreadyPastItsOverheadReach() throws {
    var game = PracticeEngine(settings:.init(difficulty:.tough,style:.volley,surface:.grass,allCourtTraining:false))
    game.phase = .live
    game.players[0].pos = Vec(x:6.72,y:14.97)
    game.players[1].pos = Vec(x:4.08,y:7.91)
    game.players[1].destination = game.players[1].pos
    game.players[1].velocity = Vec(x:2.26,y:0.64)
    game.attacking[1] = true
    game.launch(0,aim:Vec(x:4.61,y:0.66),kind:.lob)
    game.flight?.setLaunchSpeed(kph:68)
    game.flight?.swingStrength = 0.75
    let incoming = try XCTUnwrap(game.flight)
    let overhead = try XCTUnwrap(BallContactWindow.overheadTarget(flight:incoming,side:1))
    game.step(1/120,interactiveRally:true,random:{0.72})
    let read = try XCTUnwrap(game.flight?.opponentIntercept)
    XCTAssertEqual(read.point,incoming.contact)
    XCTAssertGreaterThan(read.point.distance(to:overhead.point),3)
    for _ in 0..<240 where game.flight?.hitter == 0 && game.flight!.progress < overhead.progress {
      XCTAssertEqual(game.intercept(1),read.point)
      game.step(1/120,interactiveRally:true,random:{0.72})
    }
  }

  func testOpponentChasesFromContactAndMovementSpeedIsIndependentOfShotPace() {
    var game = wideBall(receiver:1,gap:4.5,local:false)
    game.flight?.elapsed = 0
    let feet = game.players[1].pos
    game.step(1/120,interactiveRally:true,random:{0.6})
    XCTAssertGreaterThan(game.players[1].pos.x,feet.x)
    XCTAssertGreaterThan(game.reactAt,game.time)
    XCTAssertEqual(game.settings.opponentRunSpeed(),clamp(0.69*game.settings.style.speed*game.settings.botSpeed,6*0.44704,10*0.44704),accuracy:1e-8)
  }

  func testFourOfFivePlayableLobSmashesLandAndTheMissIsARealFault() throws {
    // The solo opponent and both human court orientations use the live contact clock.
    for (side, local) in [(1,false), (0,false), (0,true), (1,true)] {
      for defensive in [true,false] {
        var made = 0
        for roll in [0.1,0.3,0.5,0.7,0.9] {
          var game = PracticeEngine(settings:.init(local:local))
          game.phase = .live
          let depth = side == 0 ? PracticeEngine.length-3 : 3
          game.launch(1-side,aim:Vec(x:5.5,y:depth),kind:.lob)
          game.flight?.jumpLob = defensive
          let mark = try XCTUnwrap(BallContactWindow.overheadTarget(flight:game.flight!,side:side))
          game.players[side].pos = mark.point
          game.players[side].destination = mark.point
          for _ in 0..<600 where game.flight?.hitter != side && game.phase == .live {
            game.step(1/120,interactiveRally:true,random:{roll})
          }
          XCTAssertEqual(game.flight?.hitter,side)
          XCTAssertEqual(game.flight?.stroke,.overhead)
          let shot = try XCTUnwrap(game.flight)
          XCTAssertGreaterThan(shot.launchPoint.y,2)
          XCTAssertEqual(shot.launchSpeedKPH,80)
          if shot.fault == nil { made += 1 } else { XCTAssertTrue(["net","wide","long"].contains(shot.fault!)) }
        }
        XCTAssertEqual(made,4)
      }
    }
  }
  func testDirectedSmashKeepsItsPaceAndUsesTheSwipedDepth() throws {
    for side in 0...1 {
      var depths: [Double] = []
      for length in [35.0,150.0] {
        var game = PracticeEngine(settings:.init(local:true))
        game.phase = .live
        game.players[side].pos = Vec(x:4, y:side == 0 ? 15.8 : 7.97)
        game.launch(1-side,aim:game.players[side].pos,kind:.lob)
        game.ball = game.players[side].pos
        game.flight!.elapsed = game.flight!.time(at:0.75)
        let gesture = Vec(x:0,y:-length)
        let target = try XCTUnwrap(game.swipeLanding(gesture,side:side))
        game.selectShotSwipe(gesture,side:side)
        game.returnBall(side,volley:true,overhead:true,random:{0.8})
        let smash = try XCTUnwrap(game.flight)
        XCTAssertEqual(smash.stroke,.overhead)
        XCTAssertEqual(smash.launchSpeedKPH,80)
        XCTAssertNil(smash.fault)
        XCTAssertEqual(smash.landing.y,target.y,accuracy:0.001)
        depths.append(side == 0 ? smash.landing.y : PracticeEngine.length-smash.landing.y)
      }
      XCTAssertLessThan(depths[1],depths[0])
    }
  }

  func testOverheadDefenseKeepsBothArmsConnectedInSlowMotion() throws {
    var game = PracticeEngine(settings:.init(difficulty:.medium,allCourtTraining:false))
    game.phase = .live
    game.players[0].pos = Vec(x:4,y:15.8)
    game.players[1].pos = Vec(x:2,y:0.6)
    game.launch(1,aim:game.players[0].pos,kind:.lob)
    game.ball = game.players[0].pos
    game.flight!.elapsed = game.flight!.time(at:0.75)
    game.returnBall(0,volley:true,overhead:true,random:{0.35})
    var performance = CourtPerformance(game:game)
    var samples = 0
    for _ in 0..<1200 where game.flight?.hitter == 0 {
      game.step(PointReplay.tick,interactiveRally:true,random:{0.35})
      performance.update(game:game,dt:PointReplay.tick)
      XCTAssertNotEqual(game.players[1].netEffort?.stroke,.dive)
      guard game.flight?.progress ?? 0 > 0.6 else { continue }
      let replay = performance.replay
      let pose = try XCTUnwrap(replay.frame(at:max(0,replay.duration-PointReplay.tick/2))).far
      for (shoulder,elbow,hand) in [(BodyJoint.rightShoulder,BodyJoint.rightElbow,BodyJoint.grip),
                                    (.leftShoulder,.leftElbow,.leftHand)] {
        XCTAssertEqual(simd_distance(pose[shoulder],pose[elbow]),0.34,accuracy:0.035)
        XCTAssertEqual(simd_distance(pose[elbow],pose[hand]),0.34,accuracy:0.035)
      }
      samples += 1
    }
    XCTAssertGreaterThan(samples,5)
    XCTAssertEqual(game.flight?.kind,.lob)
    let contact = performance.replay.duration
    for _ in 0..<24 {
      game.step(PointReplay.tick,interactiveRally:true,random:{0.35})
      performance.update(game:game,dt:PointReplay.tick)
    }
    // At and around contact the racket hand stays in front of the defender's
    // shirt, including the half-tick poses used in slow-motion playback.
    for halfTick in -18...38 {
      let pose = try XCTUnwrap(performance.replay.frame(at:contact+Double(halfTick)*PointReplay.tick/2)).far
      let shoulder = (pose[.leftShoulder]+pose[.rightShoulder])*0.5
      let pelvis = (pose[.leftHip]+pose[.rightHip])*0.5
      let front = simd_normalize(simd_cross(shoulder-pelvis,pose[.rightShoulder]-pose[.leftShoulder]))
      XCTAssertGreaterThan(simd_dot(pose[.grip]-shoulder,front),0.10)
    }
  }

  func testDefenderRunsAndReturnsTheSelectedNumberOfAttackLobs() throws {
    for firstVolley in [false,true] {
      for (roll,quota) in [(0.35,2),(0.58,3),(0.85,0)] {
        var game = PracticeEngine(settings:.init(difficulty:.medium,allCourtTraining:false))
        game.phase = .live
        game.players[0].pos = Vec(x:4,y:15.8)
        game.players[1].pos = Vec(x:2,y:0.6)
        game.launch(1,aim:game.players[0].pos,kind:.lob)
        game.ball = game.players[0].pos
        game.flight!.elapsed = game.flight!.time(at:0.75)
        game.returnBall(0,volley:true,overhead:!firstVolley,random:{roll})
        XCTAssertEqual(game.flight?.netExchange?.lobQuota,quota)
        var sawDive = false
        for count in 0..<quota {
          game = try JSONDecoder().decode(PracticeEngine.self,from:JSONEncoder().encode(game))
          XCTAssertNil(game.flight?.extendedReboundDuration)
          if game.flight?.stroke == .overhead { XCTAssertEqual(game.flight?.launchSpeedKPH,80) }
          for _ in 0..<1200 where game.phase == .live && game.flight?.hitter == 0 {
            game.step(1/120,interactiveRally:true,random:{roll})
            if game.players[1].netEffort?.stroke == .dive { sawDive = true }
          }
          let reply = try XCTUnwrap(game.flight)
          XCTAssertEqual(reply.hitter,1)
          XCTAssertEqual(reply.kind,.lob)
          XCTAssertNil(reply.fault)
          XCTAssertEqual(reply.ballisticLob,true)
          let apex = (0...80).map { reply.altitude(at: Double($0) / 100) }.max()!
          XCTAssertTrue((3.8...4.35).contains(apex))
          XCTAssertLessThan(reply.launchSpeedKPH, 81)
          XCTAssertTrue((PracticeEngine.net...(PracticeEngine.length - ServeGeometry.serviceLine)).contains(reply.landing.y))
          let t = reply.time(at:0.8)/4
          func height(at seconds:Double) -> Double {
            var sample = reply
            sample.elapsed = seconds
            return sample.height
          }
          let acceleration = (height(at:3*t)-2*height(at:2*t)+height(at:t))/(t*t)
          XCTAssertEqual(acceleration,-9.81,accuracy:0.0001)
          XCTAssertEqual(reply.netExchange?.lobsReturned,count+1)
          guard reply.hitter == 1 else { return }
          game.receiveAtGuide(0)
          for _ in 0..<1100 where game.phase == .live && game.flight?.hitter == 1 {
            game.step(1/120,interactiveRally:true,random:{roll})
          }
          XCTAssertEqual(game.flight?.hitter,0)
          XCTAssertEqual(game.flight?.stroke,.overhead)
          XCTAssertNil(game.flight?.fault)
        }
        if quota > 0 {
          XCTAssertFalse(sawDive)
          XCTAssertFalse(game.flight!.defendedAttack)
          for _ in 0..<900 where game.phase == .live { game.step(1/120,interactiveRally:true,random:{roll}) }
          XCTAssertEqual(game.coach.records.last?.winner,0)
          XCTAssertEqual(game.pointResolution?.celebration,.saluteCrowd)
          XCTAssertEqual(game.pointResolution?.highlightOvation,true)
          XCTAssertNil(game.pointResolution?.baselineWalk)
          for _ in 0..<20 { game.step(1/120) }
          XCTAssertTrue(game.showsPointResult)
          XCTAssertNil(game.arenaOvationTime)
        }
      }
    }
  }

  func testPlayableVolleyUsesOneTwentyPercentMissRoll() {
    for side in 0...1 {
      var faults = 0
      for roll in [0.0,0.2,0.4,0.6,0.8] {
        var game = PracticeEngine(settings:.init(local:true))
        game.phase = .live
        game.launch(1-side,aim:game.players[side].pos,kind:.cross)
        game.returnBall(side,volley:true,timing:.slightlyLate,random:{roll})
        XCTAssertEqual(game.flight?.hitter,side)
        if game.flight?.fault != nil { faults += 1 }
      }
      XCTAssertEqual(faults,1)
    }
  }

  func testGuidedAirContactEndsTheRunTowardTheOldBounce() {
    for side in 0...1 {
      var game = PracticeEngine(settings:.init(local:true))
      game.phase = .live
      let depth = side == 0 ? 16.7 : PracticeEngine.length-16.7
      let behind = side == 0 ? 4.0 : -4.0
      let feet = Vec(x:4,y:depth)
      game.players[side].pos = feet
      game.launch(1-side,aim:feet,kind:.lob)
      game.players[side].receiveFlight = game.contactSerial
      game.players[side].destination = Vec(x:feet.x,y:feet.y+behind)
      game.players[side].velocity = Vec(x:0,y:behind*0.10)
      game.ball = feet
      game.returnBall(side,volley:true,overhead:true,random:{0.85})
      XCTAssertEqual(game.players[side].destination,feet)
      XCTAssertNil(game.players[side].receiveFlight)
      XCTAssertEqual(game.players[side].velocity.y,behind*0.10,accuracy:0.001)
      for _ in 0..<30 { game.step(PointReplay.tick,interactiveRally:true,random:{0.85}) }
      XCTAssertLessThan(game.players[side].pos.distance(to:feet),0.10)
    }
  }

  func testPlannedSmashSaveLeadsTheDefendersCurrentStride() throws {
    var game = PracticeEngine(settings:.init(allCourtTraining:false))
    game.phase = .live
    game.players[0].pos = Vec(x:4,y:16)
    game.players[1].pos = Vec(x:4.7,y:1.5)
    game.launch(1,aim:game.players[0].pos,kind:.lob)
    game.players[1].velocity = Vec(x:3.0,y:-0.65)
    game.flight!.elapsed = game.flight!.time(at:0.75)
    game.ball = game.players[0].pos
    game.returnBall(0,volley:true,overhead:true,random:{0.35})
    let attack = try XCTUnwrap(game.flight)
    XCTAssertTrue(attack.defendedAttack)
    XCTAssertGreaterThan(attack.reboundEnd.x,game.players[1].pos.x)
    XCTAssertEqual(attack.launchSpeedKPH,80)
    for _ in 0..<240 where game.flight?.hitter == 0 {
      game.step(PointReplay.tick,interactiveRally:true,random:{0.35})
    }
    XCTAssertTrue(game.flight?.netExchangeLob == true)
  }

}
