import XCTest
import simd
@testable import TennisCore

final class RaulExpressionTests: XCTestCase {
  func testRaulMidfaceProjectsBeyondTheCheekHollowOnBothSides() {
    for sign: Float in [-1,1] {
      let p = CourtPoint3D(sign*0.038,1.661,0.091)
      let q = RaulExpression.face(p)
      XCTAssertGreaterThan(q.z,p.z+0.005)
      let upper = RaulExpression.face([sign*0.003,1.641,0.119])
      let chin = RaulExpression.face([sign*0.004,1.607,0.119])
      XCTAssertGreaterThan(upper.z-chin.z,0.006)
    }
  }

  func testRaulProfileHasRoomBelowTheLowerLipOnBothSides() {
    for sign: Float in [-1,1] {
      let lip = RaulExpression.face(RaulExpression.refine([sign*0.00316,1.633,0.12181]))
      let chin = RaulExpression.face([sign*0.004,1.60703,0.11933])
      XCTAssertGreaterThan(lip.y-chin.y,0.023)
      XCTAssertGreaterThan(lip.z-chin.z,0.003)
      let point = CourtPoint3D(sign*0.047,1.607,0.052)
      let head = RaulPortraitFit.napeNormal(point,[0,-1,0])
      let neck = RaulPortraitFit.napeNormal(point,[sign,0,0])
      XCTAssertGreaterThan(simd_dot(head,neck),0.96)
    }
  }

  func testContourPreservesLipSeamAndForeheadAndSoftensChin() {
    for point: CourtPoint3D in [[0,1.637,0.124],[0,1.723,0.118],[0.032,1.711,0.109]] {
      XCTAssertEqual(RaulExpression.contour(point),point)
    }
    let chin = CourtPoint3D(0,1.600,0.119)
    let fitted = RaulExpression.contour(chin)
    XCTAssertGreaterThan(fitted.y,chin.y)
    XCTAssertLessThan(fitted.z,chin.z)
    for x: Float in [-0.060,-0.030,0,0.030,0.060] {
      for z: Float in [-0.04,0.04,0.11] {
        var last = -Float.infinity
        for mm in 1590...1835 {
          let p = RaulExpression.contour([x,Float(mm)/1000,z])
          XCTAssertGreaterThan(p.y,last)
          last = p.y
        }
      }
    }
  }

  func testBothEarRimsTuckInAndHairClearsTheNape() {
    for sign: Float in [-1,1] {
      let rim = CourtPoint3D(sign*0.095,1.665,0.020)
      let fitted = RaulExpression.ear(rim)
      XCTAssertLessThan(abs(fitted.x),abs(rim.x))
      XCTAssertGreaterThan(fitted.y,rim.y)
      XCTAssertEqual(fitted.z,rim.z)
      let end = CourtPoint3D(sign*0.030,1.621,-0.043)
      XCTAssertGreaterThan(RaulExpression.haircut(end).y,end.y+0.009)
      let wisp = CourtPoint3D(sign*0.094,1.755,-0.063)
      XCTAssertLessThan(abs(RaulExpression.haircut(wisp).x),abs(wisp.x))
    }
  }

  func testRaulInterviewSettlesChinWithoutMovingEyeTargetOrChangingSpeech() {
    var pose = AthletePose()
    pose.gaze = [0.11,0.031]
    pose.eyeTarget = [0.16,0.037]
    pose.jawOpen = 0.28
    pose.lipRound = 0.2
    var result = pose
    TourPortrait.interview(&result,athlete:.raul,time:4,afterLineSmile:1)
    XCTAssertLessThan(result.gaze.y,pose.gaze.y)
    XCTAssertEqual(result.eyeTarget,pose.eyeTarget)
    XCTAssertEqual(result.jawOpen,pose.jawOpen)
    XCTAssertEqual(result.lipRound,pose.lipRound)
    var mara = pose
    TourPortrait.interview(&mara,athlete:.mara,time:4,afterLineSmile:1)
    XCTAssertEqual(mara.gaze,pose.gaze)
  }

  func testForeheadMeetsFringeWithoutAdvancingBrowOrCrown() {
    let brow = CourtPoint3D(0,1.720,0.118)
    for p: CourtPoint3D in [brow,[0,1.700,0.120],[0,1.822,0.060],[0.078,1.760,0.061]] {
      XCTAssertEqual(RaulExpression.forehead(p),p)
    }
    for sign: Float in [-1,1] {
      let hairline = RaulExpression.forehead([sign*0.01,1.765,0.101])
      XCTAssertGreaterThan(hairline.z,brow.z-0.005)
      XCTAssertLessThan(hairline.z,brow.z)
      var previous = -Float.infinity
      for mm in 45...125 {
        let p = CourtPoint3D(sign*0.042,1.770,Float(mm)/1000)
        let fitted = RaulExpression.forehead(p)
        XCTAssertGreaterThan(fitted.z,previous)
        XCTAssertEqual(fitted.x,p.x)
        XCTAssertEqual(fitted.y,p.y)
        previous = fitted.z
      }
    }
  }

  func testRearJawTaperAndCheekLightingAreBilateral() {
    for sign: Float in [-1,1] {
      let jaw = CourtPoint3D(sign*0.053,1.64,-0.02)
      let fitted = RaulExpression.jaw(jaw)
      XCTAssertLessThan(abs(fitted.x),abs(jaw.x))
      XCTAssertGreaterThan(fitted.z,jaw.z)
      let ear = CourtPoint3D(sign*0.084,1.683,0.012)
      XCTAssertEqual(RaulExpression.jaw(ear),ear)
      let p = CourtPoint3D(sign*0.066,1.669,0.049)
      let normal = RaulExpression.jawNormal(at:p,normal:[0,-1,0])
      XCTAssertEqual(simd_length(normal),1,accuracy:0.0001)
      XCTAssertGreaterThan(normal.x*sign,0.8)
    }
  }

  func testJawAndNeckMeetWithCommonLightingAndFixedLandmarks() {
    let lip = CourtPoint3D(0.003,1.641,0.124)
    let collar = CourtPoint3D(0.064,1.526,0.059)
    XCTAssertEqual(RaulExpression.jaw(lip),lip)
    XCTAssertEqual(RaulExpression.neck(collar),collar)
    for sign: Float in [-1,1] {
      let join = CourtPoint3D(sign*0.052,1.640,0.016)
      let head = RaulExpression.jawNormal(at:join,normal:[0,-1,0])
      let neck = RaulExpression.jawNormal(at:join,normal:[sign,0,0])
      XCTAssertLessThan(simd_distance(head,neck),0.000001)
      XCTAssertEqual(simd_length(neck),1,accuracy:0.0001)
      XCTAssertGreaterThan(head.x*sign,0.8)
      XCTAssertLessThan(head.y,0)
      let side = CourtPoint3D(sign*0.061,1.624,0.006)
      XCTAssertLessThan(abs(RaulExpression.neck(side).x),0.056)
    }
  }

  func testNeckTapersContinuouslyWithoutFolding() {
    for y: Float in [1.54,1.57,1.59,1.596,1.60,1.61,1.63,1.65] {
      for x: Float in [0,0.024,0.052] {
        var last = -Float.infinity
        for z in -70...90 {
          let p = CourtPoint3D(x,y,Float(z)/1000)
          let q = RaulExpression.neck(p)
          XCTAssertGreaterThan(q.z,last)
          XCTAssertEqual(q.y,p.y)
          last = q.z
        }
      }
    }
  }

  func testProfileShortensBothSidesWithoutMovingTheFaceOrCollar() {
    for side: Float in [-1,1] {
      for point: CourtPoint3D in [[side*0.038,1.71,0.098], [0,1.67,0.133],
                                 [side*0.02,1.637,0.107], [side*0.05,1.55,-0.045]] {
        XCTAssertEqual(RaulExpression.profile(point),point)
      }
      let temple = CourtPoint3D(side*0.073,1.70,0.062)
      let ear = CourtPoint3D(side*0.084,1.681,-0.002)
      let rear = CourtPoint3D(side*0.030,1.70,-0.118)
      let fitted = RaulExpression.profile(ear)
      XCTAssertEqual(fitted,RaulExpression.profile(ear,hair:true))
      XCTAssertEqual(fitted.x,ear.x)
      XCTAssertEqual(fitted.y,ear.y)
      // The extra compression stops in front of the ear, preserving
      // the ear's own depth and the spacing to the posterior hair.
      let span = RaulExpression.profile(temple).z-fitted.z
      XCTAssertEqual(span,0.043,accuracy:0.001)
      let rim = CourtPoint3D(side*0.084,1.681,0.016)
      XCTAssertEqual(RaulExpression.profile(rim).z-fitted.z,0.78*(rim.z-ear.z),accuracy:0.0001)
      XCTAssertEqual(fitted.z-RaulExpression.profile(rear,hair:true).z,0.78*(ear.z-rear.z),accuracy:0.001)
    }
  }

  func testBothLipsProjectPastTheSeamInProfile() {
    // Sample the central Head_0 rows from the base of the nose to the chin.
    for side: Float in [-1,1] {
      func depth(_ y: Float, _ z: Float) -> Float {
        let point = CourtPoint3D(side*0.003,y,z)
        let fitted = RaulExpression.mouthProfile(point)
        XCTAssertEqual(point.x,fitted.x)
        XCTAssertEqual(point.y,fitted.y)
        return fitted.z
      }
      let upper = depth(1.6411,0.1202)
      let seam = depth(1.6368,0.1227)
      let lower = depth(1.6330,0.1235)
      XCTAssertGreaterThan(upper,lower)
      XCTAssertLessThan(upper-lower,0.002)
      XCTAssertGreaterThan(lower-seam,0.0008)
      XCTAssertLessThan(upper-seam,0.003)
      XCTAssertGreaterThan(upper,depth(1.653,0.113))
      XCTAssertLessThan(depth(1.620,0.120),depth(1.605,0.120))
    }
  }

  func testRaulProfileDuringBothHandshakeLines() {
    // Central landmarks from the native Head_0 chart, in metres. Check
    // the combined fit and the actual speech weights, including the nod.
    func landmark(_ x: Float, _ y: Float, _ z: Float) -> CourtPoint3D {
      RaulExpression.face(RaulExpression.refine([x,y,z]))
    }
    let forehead = landmark(-0.00015,1.75468,0.10444)
    let brow = landmark(-0.00149,1.72226,0.11818)
    let root = landmark(-0.00141,1.70887,0.11576)
    let bridge = landmark(-0.00127,1.68955,0.12610)
    let tip = landmark(-0.00158,1.66822,0.13388)
    let base = landmark(-0.00186,1.65602,0.11482)
    let upper = landmark(-0.00260,1.64081,0.11865)
    let seam = landmark(-0.00288,1.63678,0.12068)
    let lower = landmark(-0.00316,1.63300,0.12181)
    let fold = landmark(-0.00396,1.62034,0.11904)
    let chin = landmark(-0.00400,1.60703,0.11933)
    XCTAssertGreaterThan(brow.z-forehead.z,0.005)
    XCTAssertTrue((0.002...0.006).contains(brow.z-root.z))
    XCTAssertTrue((0.018...0.026).contains(tip.z-root.z))
    XCTAssertTrue((0.016...0.022).contains(tip.z-base.z))
    let line = root.z+(tip.z-root.z)*(root.y-bridge.y)/(root.y-tip.y)
    XCTAssertEqual(bridge.z,line,accuracy:0.002)
    XCTAssertGreaterThan(upper.z,seam.z)
    XCTAssertGreaterThan(lower.z,seam.z)
    XCTAssertGreaterThan(chin.z,fold.z)
    let scene = MatchHandshake(starts:[Vec(x:4,y:16),Vec(x:4,y:7)],ball:.zero,models:[.raul,.raul])
    for tick in 0...190 {
      let frame = scene.frame(at:scene.arrival+Double(tick)/60)
      for pose in [frame.near,frame.far] {
        let expression = RaulExpression(pose)
        func posed(_ p: CourtPoint3D, row: Float) -> CourtPoint3D {
          let pixel = SIMD2<Float>(1536*79/159,(0.22257143-0.222*row/108)*3584)
          return RaulExpression.weights(at:pixel).reduce(p) { $0+expression.offset($1.0)*$1.1 }
        }
        let top = posed(upper,row:39), bottom = posed(lower,row:37)
        let projection = tip.z-max(top.z,bottom.z)
        XCTAssertTrue((0.010...0.017).contains(projection))
        XCTAssertGreaterThan(top.y,bottom.y)
        XCTAssertGreaterThan(bottom.z,posed(chin,row:26).z)
      }
    }
  }

  func testRaulProfilePreservesDepthOrderAcrossMidline() {
    for x: Float in [-0.035,-0.015,0,0.015,0.035] {
      for height in stride(from:1595,through:1755,by:2) {
        var last = -Float.infinity
        for mm in stride(from:40,through:140,by:2) {
          let p = CourtPoint3D(x,Float(height)/1000,Float(mm)/1000)
          let q = RaulExpression.face(RaulExpression.refine(p))
          XCTAssertGreaterThan(q.z,last)
          last = q.z
        }
      }
    }
  }

  func testMouthProfileLeavesCornersNoseAndJawAnchorsAlone() {
    for point: CourtPoint3D in [[0,1.667,0.133], [0.035,1.64,0.112], [-0.035,1.64,0.112],
                               [0,1.601,0.12], [0,1.64,-0.077]] {
      XCTAssertEqual(RaulExpression.mouthProfile(point),point)
    }
  }

  func testProfilePreservesDepthOrderAndTucksTheNape() {
    for y: Float in [1.55,1.57,1.59,1.61,1.646,1.68,1.75,1.84] {
      for hair in [false,true] {
        var last: Float = -.infinity
        for millimeters in -130...135 {
          let p = CourtPoint3D(0.054,y,Float(millimeters)/1000)
          let q = RaulExpression.profile(p,hair:hair)
          XCTAssertGreaterThan(q.z,last)
          last = q.z
        }
      }
    }
    let tip = CourtPoint3D(0.032,1.597,-0.116)
    let trimmed = RaulExpression.profile(tip,hair:true)
    XCTAssertGreaterThan(trimmed.y,tip.y)
    XCTAssertGreaterThan(trimmed.z,RaulExpression.profile([tip.x,1.7,tip.z],hair:true).z)
  }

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
    for effort: Float in [0,1] {
      for open: Float in [0,0.03,0.36,0.74,1] {
        for round: Float in [0,0.20,0.55,1] {
          var p = AthletePose()
          p.smile = [0.78,0.27]
          p.reactionFist = effort
          p.focus = 0.63
          p.jawOpen = open
          p.lipRound = round
          let f = RaulExpression(p)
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
    let rest = RaulExpression(p)
    p.jawOpen = 0.85
    let open = RaulExpression(p)
    XCTAssertLessThan(open.offset(.lowerLip).y,-0.005)
    XCTAssertLessThan(open.offset(.chin).y,-0.004)
    XCTAssertLessThan(abs(open.offset(.upperLip).y-rest.offset(.upperLip).y),0.002)
    p.lipRound = 0.88
    let rounded = RaulExpression(p)
    XCTAssertGreaterThan(rounded.offset(.upperLip).z,open.offset(.upperLip).z)
    XCTAssertGreaterThan(rounded.offset(.lowerLip).z,open.offset(.lowerLip).z)
    XCTAssertLessThan(rounded.offset(.mouthR).x,open.offset(.mouthR).x)
    XCTAssertGreaterThan(rounded.offset(.mouthL).x,open.offset(.mouthL).x)
    var neutral = p
    neutral.jawOpen = 0
    neutral.lipRound = 0
    let mid = RaulExpression(neutral.blended(to:p,by:0.5))
    XCTAssertEqual(mid.jaw,0.425,accuracy:0.0001)
    XCTAssertEqual(mid.round,0.44,accuracy:0.0001)
    for c in RaulExpression.Control.allCases {
      XCTAssertEqual(RaulExpression(neutral).offset(c),rest.offset(c))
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

final class RaulHomeLobbyTests: XCTestCase {
  func testHairlineTextureInterpolatesTheScalpRowsAcrossTheNape() {
    let rgba = RaulHair.rootPixels
    XCTAssertEqual(rgba.count,(RaulHair.columns+1)*4)
    func row(_ column: Int) -> Float {
      Float(rgba[column*4])+Float(rgba[column*4+1])/255
    }
    XCTAssertEqual(row(0),row(RaulHair.columns),accuracy:0.004)
    for c in 0..<RaulHair.columns {
      let mid = (row(c)+row(c+1))*0.5
      XCTAssertEqual(mid,(RaulHair.hairline[c]+RaulHair.hairline[c+1])*0.5,accuracy:0.002)
      XCTAssertTrue((32...84).contains(mid))
    }
    // The short sideburns descend below the temples, above the nape.
    XCTAssertLessThan(row(0),row(74))
    XCTAssertLessThan(row(74),row(100))
    XCTAssertLessThan(row(182),row(156))
  }

  func testRootMapFlagPreservesTheFaceWithAndWithoutSkinning() {
    var pose = AthletePose()
    pose.focus = 1
    pose.smile = [0.8,0.2]
    pose.jawOpen = 0.75
    pose.eyeTarget = [-0.3,0.4]
    let face = RaulExpression(pose)
    for skinned in [false,true] {
      for blink: Float in [0,0.45,1] {
        let original = face.material(blink:blink,skinned:skinned,glance:face.packedGlance,sweat:0.75)
        let rooted = face.material(blink:blink,skinned:skinned,glance:face.packedGlance,sweat:0.75,roots:true)
        XCTAssertLessThan(original.x,512)
        XCTAssertGreaterThanOrEqual(rooted.x,512)
        XCTAssertEqual(rooted-SIMD4<Float>(512,0,0,0),original)
      }
    }
  }

  func testScalpUsesChartOrderAndKeepsOneSeam() throws {
    var points = [CourtPoint3D](), uv = [SIMD2<Float>]()
    for row in 0...108 {
      let v = Float(row)/108
      for column in 0...159 {
        let u = Float(column)/159, angle = (u-0.5)*2*Float.pi
        let radius = 0.079*sqrt(1-v*v)
        points.append([radius*sin(angle),1.55+0.27*v,0.028+radius*cos(angle)])
        uv.append([u,0.77742857+v*0.222])
      }
    }
    let cap = try XCTUnwrap(RaulHair.make(points:points,uv:uv))
    let display = try XCTUnwrap(RaulHair.make(points:points,uv:uv,showcase:true))
    XCTAssertEqual(display.vertices.count,cap.vertices.count)
    XCTAssertEqual(display.indices.count,cap.indices.count)
    let line = RaulHair.portraitLine
    let roots = RaulHair.rootPixels(showcase:true)
    XCTAssertLessThan(line[0],RaulHair.hairline[0]-11)
    XCTAssertEqual(line[0],line[RaulHair.columns],accuracy:0.001)
    for c in line.indices {
      let row = Float(roots[c*4])+Float(roots[c*4+1])/255
      XCTAssertEqual(row,line[c],accuracy:0.002)
      XCTAssertGreaterThan(row,24)
      if (60...196).contains(c) { XCTAssertEqual(line[c],RaulHair.hairline[c]) }
    }
    for r in 0...64 {
      let left = display.vertices[r*257], right = display.vertices[r*257+256]
      XCTAssertLessThan(simd_distance(left.point,right.point),0.00001)
    }
    XCTAssertTrue(display.vertices.allSatisfy { simd_length_squared($0.point).isFinite })
    let flipped = uv.map { SIMD2<Float>($0.x,1-$0.y) }
    let shuffled = try XCTUnwrap(RaulHair.make(points:points.reversed(),uv:flipped.reversed()))
    XCTAssertGreaterThan(cap.indices.count,256*64*6)
    let layers = Dictionary(grouping:cap.vertices) { Int(floor($0.uv.x)) }
    XCTAssertEqual(layers[0]?.count,RaulHair.foundationCount)
    XCTAssertEqual(Set(layers.keys),[0,1,2,3,4])
    let fringe = try XCTUnwrap(layers[4])
    XCTAssertTrue(fringe.allSatisfy { $0.uv.y == 0 })
    XCTAssertLessThan(cap.vertices.count,32_000)
    XCTAssertGreaterThan(fringe.count,3_000)
    // Interpolated UVs must never switch treatment halfway through a lock.
    for i in stride(from:0,to:cap.indices.count,by:3) {
      let band = floor(cap.vertices[Int(cap.indices[i])].uv.x)
      XCTAssertEqual(floor(cap.vertices[Int(cap.indices[i+1])].uv.x),band)
      XCTAssertEqual(floor(cap.vertices[Int(cap.indices[i+2])].uv.x),band)
    }
    XCTAssertTrue(cap.vertices.allSatisfy { (0...1).contains($0.uv.y) })
    XCTAssertEqual(cap.indices,shuffled.indices)
    XCTAssertTrue(cap.indices.allSatisfy { Int($0) < cap.vertices.count })
    for (a,b) in zip(cap.vertices,shuffled.vertices) {
      XCTAssertEqual(simd_length(a.normal),1,accuracy:0.0001)
      XCTAssertLessThan(simd_distance(a.point,b.point),0.00001)
    }
    for row in 0...64 {
      XCTAssertLessThan(simd_distance(cap.vertices[row*257].point,cap.vertices[row*257+256].point),0.00001)
    }
    XCTAssertNil(RaulHair.make(points:Array(points.dropLast(500)),uv:Array(uv.dropLast(500))))
  }

  func testHairMotionIsBoundedAndReproducibleAfterAReplaySeek() {
    var pose = AthletePose()
    XCTAssertEqual(RaulHair.movement(pose),.zero)
    pose.hairWind = [0.4,-0.5]
    let recorded = RaulHair.movement(pose)
    XCTAssertGreaterThan(recorded.x,0)
    XCTAssertLessThan(recorded.y,0)
    var sprint = pose
    sprint.hairSway = [-8,5]
    sprint.hairTipWind = [1,1]
    XCTAssertLessThan(simd_length(RaulHair.movement(sprint)),0.00185)
    XCTAssertEqual(RaulHair.movement(pose),recorded)
  }

  func testUnifiedFitPinsEyesAndSoftensTheChin() {
    for x: Float in [-0.035,0.035] {
      let iris = CourtPoint3D(x,1.710,0.104)
      let old = RaulExpression.contour(RaulExpression.jaw(RaulExpression.profile(iris)))
      XCTAssertLessThan(simd_distance(RaulExpression.face(iris),old),0.0002)
    }
    let chin = CourtPoint3D(0,1.597,0.120)
    let old = RaulExpression.contour(RaulExpression.jaw(RaulExpression.profile(chin)))
    let new = RaulExpression.face(chin)
    XCTAssertLessThan(new.z,old.z)
    XCTAssertEqual(new.y,old.y)
  }

  func testWeightTransfersKeepFeetAndPropsStableAndLoopCleanly() {
    for (move,end) in [(LobbyMove.autograph,Float(7.2)),(.racketTaps,5.6),(.interview,6.5)] {
      var base = AthletePose()
      base[.grip] = [0.24,1.02,-0.2]
      base[.strings] = [0.31,0.90,-0.68]
      var last = base
      for frame in 0...Int((end*120).rounded()) {
        var p = base
        let t = Float(frame)/120
        RaulLobbyMotion.settle(&p,move:move,time:t)
        RaulLobbyMotion.look(&p,move:move,time:t,elapsed:0)
        for j in [BodyJoint.leftShoe,.rightShoe] { XCTAssertEqual(p[j],base[j]) }
        XCTAssertLessThan(simd_distance(p[.strings]-p[.grip],base[.strings]-base[.grip]),0.00001)
        XCTAssertLessThan(simd_distance(p[.leftShoulder],last[.leftShoulder]),0.0014)
        XCTAssertLessThan(simd_distance(p.gaze,last.gaze),0.009)
        last = p
      }
      XCTAssertLessThan(simd_distance(last[.rightHip],base[.rightHip]),0.00001)
      XCTAssertLessThan(simd_distance(last[.leftShoulder],base[.leftShoulder]),0.00001)
      XCTAssertLessThan(simd_distance(last.gaze,base.gaze),0.00001)
    }
  }

  func testEyesAnticipateTheOutsideBounceAndReturnToCatch() throws {
    func target(_ t: Float) throws -> SIMD2<Float> {
      var p = AthletePose()
      RaulLobbyMotion.look(&p,move:.racketTaps,time:t,elapsed:t)
      return try XCTUnwrap(p.eyeTarget)
    }
    let bounce = try target(1.94), lift = try target(3.03), catchBall = try target(4.90)
    XCTAssertLessThan(bounce.y,lift.y-0.22)
    XCTAssertLessThan(catchBall.x,bounce.x-0.22)
    XCTAssertLessThan(catchBall.y,lift.y-0.18)
  }
}

final class RaulLockerTests: XCTestCase {
  func testFullTurnKeepsDistanceAndFramingAcrossCrops() {
    let eyes = RaulLocker.mark+CourtPoint3D(0.01,1.71,-0.12)
    for (face,detail) in [(false,false),(false,true),(true,false)] {
      func shot(_ angle: Float) -> PlayerCamera {
        RaulLocker.camera(azimuth:angle,closeUp:face,detail:detail,eyes:eyes)
      }
      let first = shot(0)
      for i in -72...72 {
        let view = shot(Float(i) * .pi / 36)
        XCTAssertEqual(view.target,first.target)
        XCTAssertEqual(view.verticalFOV,first.verticalFOV)
        let ray = view.eye-view.target
        XCTAssertEqual(simd_length(SIMD2(ray.x,ray.z)), face ? 1.85 : PlayerCamera.lobbyDistance,accuracy:0.00001)
        XCTAssertGreaterThan(view.eye.y,view.target.y)
        if i.isMultiple(of:72) { XCTAssertLessThan(simd_distance(view.eye,first.eye),0.00001) }
        let height = 2*simd_length(ray)*tan(view.verticalFOV * .pi / 360)
        if face {
          XCTAssertEqual(view.target.z,eyes.z+0.086,accuracy:0.0001)
          XCTAssertTrue((0.40...0.45).contains(height))
        } else if detail {
          XCTAssertTrue((1.1...1.3).contains(height))
        } else {
          XCTAssertEqual(view.verticalFOV,PlayerCamera.lobbyFieldOfView)
          XCTAssertGreaterThan(height,2.30)
        }
      }
    }
  }

  func testMouthAndGazeStayRelaxedThroughTheWholeIdle() {
    var pose = AthletePose()
    for i in 0...864 {
      RaulLocker.expression(&pose,time:Float(i)/120)
      let face = RaulExpression(pose)
      let left = face.offset(.mouthL), right = face.offset(.mouthR)
      XCTAssertLessThan(abs(left.y-right.y),0.0002)
      XCTAssertLessThan(max(left.y,right.y),0.0015)
      XCTAssertEqual(pose.jawOpen,0)
      XCTAssertLessThan(simd_length(pose.gaze),0.06)
      XCTAssertLessThan(simd_length((pose.eyeTarget ?? .zero)-pose.gaze),0.02)
    }
  }
}

final class RaulEyeTests: XCTestCase {
  func testGazeFollowsTheTargetRelativeToTheHeadAndPacksBesideSweat() {
    var pose = AthletePose()
    pose.gaze = [0.3,-0.4]
    XCTAssertEqual(RaulExpression(pose).glance,.zero)
    for x: Float in [-3,-0.4,-0.15,0,0.1,0.3,3] {
      for y: Float in [-3,-0.2,0,0.05,0.2,3] {
        pose.eyeTarget = pose.gaze+[x,y]
        let face = RaulExpression(pose)
        XCTAssertLessThanOrEqual(abs(face.glance.x),7.5)
        XCTAssertLessThanOrEqual(abs(face.glance.y),5.25)
        XCTAssertGreaterThanOrEqual(face.glance.x*x,0)
        XCTAssertLessThanOrEqual(face.glance.y*y,0)
        let channel = face.material(blink:face.blink,skinned:true,glance:face.packedGlance,sweat:1).w
        let dy = (floor(channel)/128).rounded()
        let dx = floor(channel)-128*dy
        XCTAssertEqual(channel-floor(channel),0.5)
        XCTAssertEqual(dx/8,face.glance.x,accuracy:0.063)
        XCTAssertEqual(dy/8,face.glance.y,accuracy:0.063)
      }
    }
  }

  func testTrackingProtectsContactAndBrowRespondsToConcentration() {
    var pose = AthletePose()
    pose.blink = 1
    let idle = RaulExpression(pose)
    XCTAssertEqual(idle.blink,1)
    XCTAssertEqual(idle.smile,.zero)
    pose.focus = 1
    pose.contactWeight = 1
    let contact = RaulExpression(pose)
    XCTAssertEqual(contact.blink,0)
    XCTAssertLessThan(contact.offset(.browL).y,idle.offset(.browL).y)
    XCTAssertGreaterThan(contact.offset(.browL).x,0)
    XCTAssertLessThan(contact.offset(.browR).x,0)
    pose.contactWeight = 0
    pose.serviceArmWeight = 1
    XCTAssertEqual(RaulExpression(pose).blink,0)
    pose.serviceArmWeight = 0
    pose.focus = 0
    pose.blink = 0
    pose.smile = [0.7,0.3]
    let grin = RaulExpression(pose)
    for c in [RaulExpression.Control.cheekL,.browL,.mouthL] {
      XCTAssertGreaterThan(grin.offset(c).y,0)
    }
    XCTAssertGreaterThan(grin.offset(.browL).y,grin.offset(.browR).y)
    pose.focus = 1
    XCTAssertLessThan(RaulExpression(pose).smile.x,grin.smile.x)
  }

  func testLockerEyesLeadHeadAndBlinkSettlesBeforeSmile() {
    func sample(_ t: Float) -> AthletePose {
      var pose = AthletePose()
      RaulLocker.expression(&pose,time:t)
      return pose
    }
    let rest = sample(0), end = sample(Float(RaulLocker.period))
    XCTAssertEqual(rest.smile,.zero)
    XCTAssertEqual(rest.blink,0)
    XCTAssertEqual(rest.eyeTarget,rest.gaze)
    XCTAssertEqual(end.eyeTarget,end.gaze)
    XCTAssertLessThan(simd_distance(rest.gaze,end.gaze),0.000001)
    XCTAssertEqual(rest.smile,end.smile)
    XCTAssertEqual(rest.blink,end.blink)
    let first = sample(1.34), next = sample(1.8)
    XCTAssertGreaterThan(RaulExpression(first).glance.x,RaulExpression(next).glance.x)
    XCTAssertLessThan(first.gaze.x,next.gaze.x)
    XCTAssertEqual(sample(3.09).blink,1)
    XCTAssertEqual(sample(3.105).blink,1)
    XCTAssertEqual(sample(3.09).smile,.zero)
    XCTAssertGreaterThan(sample(3.9).smile.x,0.2)
    XCTAssertEqual(sample(3.9).blink,0)
    XCTAssertGreaterThan(RaulExpression(sample(6)).glance.y,0)
    XCTAssertEqual(sample(6.63).blink,0.96,accuracy:0.001)
    XCTAssertEqual(sample(6.9).blink,0)
  }
}

final class RaulMovementTests: XCTestCase {
  func testFittedLegsLeaveTheAnklesAndWaistFixed() {
    for p: CourtPoint3D in [[-0.1945,0.09,0.01],[0.2044,0.09,0.01],
                             [-0.1087,0.93,0],[0.0733,0.93,0]] {
      XCTAssertEqual(CourtGarmentFit.raulLeg(p),p)
    }
    for side: Float in [-1,1] {
      for (height,diameter,ratio) in [(Float(0.38),Float(0.14),Float(0.82)),(0.70,0.176,0.8255)] {
        let inside = CourtPoint3D(side*0.04,height,0.02)
        let outside = inside+CourtPoint3D(side*diameter,0,0)
        let a = CourtGarmentFit.raulLeg(inside), b = CourtGarmentFit.raulLeg(outside)
        XCTAssertEqual(a.y,height)
        XCTAssertEqual(b.y,height)
        XCTAssertEqual(abs(a.x-b.x)/diameter,ratio,accuracy:0.001)
      }
      let waist = CourtPoint3D(side*0.18,1.05,0.1)
      XCTAssertEqual(CourtGarmentFit.raulShorts(waist),waist)
      var last: Float = 0
      for mm in 707...1086 {
        let row = CourtGarmentFit.raulShorts([side*0.21,Float(mm)/1000,0.13])
        XCTAssertGreaterThan(row.y,last)
        last = row.y
      }
    }
  }

  func testRaulShortsTrimCannotPullTheGoldBandsOffTheRacket() {
    // Native racket rim and throat points use the same material as the piping.
    let rim: [CourtPoint3D] = [
      [-0.445301,0.685761,0.151098], [-0.459370,0.630986,0.174930],
      [-0.323776,0.589674,0.004660]
    ]
    for point in rim {
      XCTAssertEqual(CourtGarmentFit.raulShorts(point,trim:true),point)
    }
    let stripe = CourtPoint3D(-0.219,0.711,0.085)
    XCTAssertEqual(CourtGarmentFit.raulShorts(stripe,trim:true),CourtGarmentFit.raulShorts(stripe))
    XCTAssertNotEqual(CourtGarmentFit.raulShorts(stripe,trim:true),stripe)
  }

  func testRaulOuterThighTapersGraduallyIntoEachCuff() {
    // Consecutive outer edges of the imported thigh rings, in metres.
    let levels: [Float] = [0.640,0.665,0.693,0.723,0.750]
    let edges: [[Float]] = [[-0.217,-0.218,-0.214,-0.203,-0.196],
                            [0.204,0.200,0.191,0.177,0.168]]
    for edge in edges {
      let fitted = zip(edge,levels).map { x,y in CourtGarmentFit.raulLeg([x,y,0]).x }
      for (a,b) in zip(fitted,fitted.dropFirst()) {
        XCTAssertLessThan(abs(a-b),0.011)
      }
    }
  }

  func testRaulThighsWidenFromAboveTheKneeToTheHemInBothViews() {
    // Native cross-section bounds in mm, ordered from knee to cuff.
    // Each side has a different hip offset and a different inner edge.
    typealias Ring = (height: Int, minX: Int, maxX: Int, back: Int, front: Int)
    let right: [Ring] = [
      (570,-197,-79,-56,78), (601,-205,-71,-68,89), (619,-211,-65,-75,97),
      (640,-217,-56,-82,105), (665,-218,-50,-86,106), (693,-214,-40,-93,101),
      (723,-203,-30,-97,98), (750,-196,-28,-96,96)
    ]
    let left: [Ring] = [
      (570,84,203,-56,78), (601,69,204,-68,89), (619,59,204,-75,98),
      (640,46,204,-82,105), (665,34,200,-86,106), (693,23,191,-93,100),
      (723,8,177,-96,98), (750,3,168,-94,96)
    ]
    for leg in [right,left] {
      let sizes = leg.map { ring -> (width: Float, depth: Float) in
        func fit(_ x: Int, _ z: Int) -> CourtPoint3D {
          CourtGarmentFit.raulLeg([Float(x),Float(ring.height),Float(z)]/1000)
        }
        let width = fit(ring.maxX,0).x-fit(ring.minX,0).x
        let depth = fit(ring.minX,ring.front).z-fit(ring.minX,ring.back).z
        return (width,depth)
      }
      for (a,b) in zip(sizes,sizes.dropFirst()) {
        XCTAssertGreaterThan(b.width,a.width)
        XCTAssertGreaterThan(b.depth,a.depth)
      }
      XCTAssertTrue((0.150...0.160).contains(sizes.last!.width))
      XCTAssertGreaterThan(sizes.last!.width,sizes[4].width*1.15)
    }
  }

  func testRaulCuffsFitTheFittedThighsAndStayOpen() {
    // Native outer edges at the hem and the corresponding thigh ring
    // after the hem has been raised. Keep 5–14 mm of lateral clearance.
    for (edge,leg) in [(Float(-0.241),Float(-0.196)),(0.222,0.168)] {
      let cuff = CourtGarmentFit.raulShorts([edge,0.713,0])
      let thigh = CourtGarmentFit.raulLeg([leg,cuff.y,0])
      XCTAssertTrue((0.005...0.014).contains(abs(cuff.x)-abs(thigh.x)))
    }
    for height: Float in [0.71,0.76,0.82,0.89,0.99] {
      var previous: Float = -1
      for mm in -241...222 {
        let p = CourtGarmentFit.raulShorts([Float(mm)/1000,height,0.09])
        XCTAssertGreaterThan(p.x,previous)
        previous = p.x
      }
    }
    let hip = CourtPoint3D(-0.186,0.991,0.078)
    let tape = CourtGarmentFit.raulShorts(hip,trim:true)
    XCTAssertLessThan(abs(tape.x),abs(hip.x))
    XCTAssertLessThan(tape.z,hip.z)
    XCTAssertEqual(tape.y,CourtGarmentFit.raulShorts(hip).y)
  }

  func testCompactRunTurnsOverSoonerAndHoldsItsPlantsAtBothEnds() {
    for facing: Float in [-1,1] {
      for heading: Float in [-1.57,0,1.57] {
        let direction = CourtPoint3D(sin(heading)*facing,0,-cos(heading)*facing)
        func stride(compact: Bool) -> (steps: Int, peak: Float) {
          var feet = CourtFootwork(), centre = CourtPoint3D.zero
          let dt: Float = 1/120
          var steps = 0, plants = 0
          var peak: Float = 0
          for tick in 0..<600 {
            let previous = [feet.left,feet.right]
            let velocity = direction*min(5.6,Float(tick)*dt*12)
            centre += velocity*dt
            feet.advance(centre:centre,velocity:velocity,destination:centre+direction*4,
                         facing:facing,strideBias:.zero,dt:dt,compactRun:compact)
            guard tick >= 120 else { continue }
            for (shoe,prior) in zip([feet.left,feet.right],previous) {
              peak = max(peak,shoe.y)
              if prior.y > 0.015 && shoe.y <= 0.015 { steps += 1 }
              if prior.y < 0.0005 && shoe.y < 0.0005 {
                XCTAssertLessThan(simd_distance(prior,shoe),0.003)
                plants += 1
              }
            }
          }
          XCTAssertGreaterThan(plants,190)
          return (steps,peak)
        }
        let standard = stride(compact:false), compact = stride(compact:true)
        XCTAssertGreaterThan(compact.steps,standard.steps)
        XCTAssertLessThan(compact.peak,standard.peak*0.90)
        XCTAssertGreaterThan(compact.peak,standard.peak*0.75)
      }
    }
  }
}
