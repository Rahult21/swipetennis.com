import XCTest
import simd
@testable import TennisCore

final class RaulExpressionTests: XCTestCase {
  func testCheekContourEasesTheHollowAndPreservesAdjacentFeatures() {
    for sign: Float in [-1,1] {
      let ridge = CourtPoint3D(sign*0.039,1.687,0.106)
      let hollow = CourtPoint3D(sign*0.038,1.666,0.100)
      let top = RaulExpression.fitCheek(ridge)
      let bottom = RaulExpression.fitCheek(hollow)
      XCTAssertLessThan(top.z-bottom.z,0.003)
      XCTAssertGreaterThan(top.z,bottom.z)
      XCTAssertEqual(top.y,ridge.y)
      XCTAssertEqual(bottom.y,hollow.y)
      for point: CourtPoint3D in [[sign*0.035,1.711,0.095], [sign*0.010,1.670,0.115],
                                 [sign*0.028,1.637,0.107], [sign*0.082,1.681,0.008]] {
        XCTAssertEqual(RaulExpression.fitCheek(point),point)
      }
    }
  }
  func testSpeechAndBreathPreserveBothCornersAndTheEyes() {
    for portrait in [true,false] {
      for open: Float in [0,0.03,0.36,0.74,1] {
        for round: Float in [0,0.20,0.55,1] {
          var p = AthletePose()
          p.smile = [0.78,0.27]
          p.focus = 0.63
          p.jawOpen = open
          p.lipRound = round
          let f = RaulExpression(p,portrait:portrait)
          for skinned in [false,true] {
            for glance: Float in [-4136,-8,0,10,4136] {
              let v = f.material(blink:0.96,skinned:skinned,glance:glance,sweat:0.81)
              // Decode with precisely the lane boundaries used in TourSkin.
              let x = v.x-(skinned ? 256 : 0)
              XCTAssertEqual(v.x >= 256,skinned)
              XCTAssertEqual(floor(x/2)/64,p.focus,accuracy:0.008)
              XCTAssertEqual(x.truncatingRemainder(dividingBy:2),0.96,accuracy:0.008)
              XCTAssertEqual(floor(v.y/2)/64,round,accuracy:0.008)
              XCTAssertEqual(floor(v.z/2)/64,open,accuracy:0.008)
              XCTAssertEqual(v.y.truncatingRemainder(dividingBy:2),f.smile.x,accuracy:0.008)
              XCTAssertEqual(v.z.truncatingRemainder(dividingBy:2),f.smile.y,accuracy:0.008)
              XCTAssertEqual(floor(v.w),glance)
              XCTAssertEqual((v.w-floor(v.w))*2,0.81,accuracy:0.032)
            }
          }
          XCTAssertGreaterThan(f.offset(.cheekL).y,f.offset(.cheekR).y)
          XCTAssertGreaterThan(f.offset(.mouthL).y,f.offset(.mouthR).y)
        }
      }
    }
  }

  func testRoundAndOpenAreIndependentAndReplayable() {
    var p = AthletePose()
    p.smile = [0.55,0.4]
    let rest = RaulExpression(p,portrait:true)
    p.jawOpen = 0.85
    let open = RaulExpression(p,portrait:true)
    XCTAssertLessThan(open.offset(.lowerLip).y,-0.005)
    XCTAssertLessThan(open.offset(.chin).y,-0.004)
    XCTAssertLessThan(abs(open.offset(.upperLip).y-rest.offset(.upperLip).y),0.002)
    p.lipRound = 0.88
    let rounded = RaulExpression(p,portrait:true)
    XCTAssertGreaterThan(rounded.offset(.upperLip).z,open.offset(.upperLip).z)
    XCTAssertGreaterThan(rounded.offset(.lowerLip).z,open.offset(.lowerLip).z)
    XCTAssertLessThan(rounded.offset(.mouthR).x,open.offset(.mouthR).x)
    XCTAssertGreaterThan(rounded.offset(.mouthL).x,open.offset(.mouthL).x)
    var neutral = p
    neutral.jawOpen = 0
    neutral.lipRound = 0
    let mid = RaulExpression(neutral.blended(to:p,by:0.5),portrait:true)
    XCTAssertEqual(mid.jaw,0.425,accuracy:0.0001)
    XCTAssertEqual(mid.round,0.44,accuracy:0.0001)
    for c in RaulExpression.Control.allCases {
      XCTAssertEqual(RaulExpression(neutral,portrait:true).offset(c),rest.offset(c))
    }
  }

  func testRaulSharesSaraVowelsOnlyWhileSpeakingAtTheNet() {
    for side in 0...1 {
      func scene(_ player: AthleteModel) -> MatchHandshake {
        MatchHandshake(starts:[Vec(x:4,y:16),Vec(x:4,y:7)],ball:.zero,
                       firstSpeaker:side,models:[player,player])
      }
      let raul = scene(.raul), sara = scene(.sara)
      func speaker(_ scene: MatchHandshake, _ t: Double) -> AthletePose {
        let frame = scene.frame(at:scene.arrival+scene.greetingRange(.thanks).lowerBound+t)
        return side == 0 ? frame.near : frame.far
      }
      for t in [0.16,0.24,0.31,0.42] {
        let r = speaker(raul,t), s = speaker(sara,t)
        XCTAssertEqual(r.jawOpen,s.jawOpen,accuracy:0.0001)
        XCTAssertEqual(r.lipRound,s.lipRound,accuracy:0.0001)
      }
      let reply = raul.frame(at:raul.arrival+raul.greetingRange(.reply).lowerBound+0.24)
      let listener = side == 0 ? reply.near : reply.far
      XCTAssertEqual(listener.jawOpen,0)
      XCTAssertEqual(listener.lipRound,0)
    }
  }

  func testWeightsFitTheHeadAndKeepTheNoseAndEyesStill() {
    var attached = Set<RaulExpression.Control>()
    for row in 0...108 {
      for column in 0...159 {
        let pixel = SIMD2<Float>(1536*Float(column)/159,798-7.36*Float(row))
        let weights = RaulExpression.weights(at:pixel)
        XCTAssertLessThanOrEqual(weights.count,3)
        XCTAssertLessThanOrEqual(weights.reduce(Float(0)) { $0+$1.1 },0.941)
        for (c,w) in weights {
          attached.insert(c)
          XCTAssertGreaterThan(w,0)
        }
      }
    }
    XCTAssertEqual(attached,Set(RaulExpression.Control.allCases))
    for point: SIMD2<Float> in [[663,320],[880,323],[768,444],[768,750],[300,480]] {
      XCTAssertTrue(RaulExpression.weights(at:point).isEmpty)
    }
    XCTAssertEqual(RaulExpression.weights(at:[768,505]).first?.0,.upperLip)
    XCTAssertEqual(RaulExpression.weights(at:[768,529]).first?.0,.lowerLip)
    XCTAssertEqual(RaulExpression.weights(at:[673,514]).first?.0,.mouthL)
    XCTAssertEqual(RaulExpression.weights(at:[863,514]).first?.0,.mouthR)
  }

  func testLipAndNoseReliefStaysLocalAndDoesNotFold() {
    for p: CourtPoint3D in [[0,1.712,0.11],[0.05,1.64,0.10],[0,1.64,-0.08],[0,1.605,0.11]] {
      XCTAssertEqual(RaulExpression.refine(p),p)
    }
    for x in stride(from:Float(-0.045),through:0.045,by:0.001) {
      for y in stride(from:Float(1.624),through:1.705,by:0.001) {
        let p = CourtPoint3D(x,y,0.12)
        let q = RaulExpression.refine(p)
        XCTAssertLessThan(simd_distance(p,q),0.002)
        XCTAssertGreaterThan(RaulExpression.refine(p+[0,0.001,0]).y,q.y)
        XCTAssertGreaterThan(RaulExpression.refine(p+[0.001,0,0]).x,q.x)
      }
    }
  }
}
