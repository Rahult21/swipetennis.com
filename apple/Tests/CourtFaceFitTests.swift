import simd
import XCTest
@testable import TennisCore

final class CourtFaceFitTests: XCTestCase {
  func testMandibleBlendFollowsTheJawAndReleasesTheCollarAndFace() {
    for sign: Float in [-1,1] {
      for p: CourtPoint3D in [[0.050,1.591,-0.042],[0.046,1.580,-0.060],[0.041,1.575,-0.068]] {
        let q = SaraFaceFit.fitted(p*CourtPoint3D(sign,1,1))
        XCTAssertGreaterThan(JawBlend.sara(q),0.94)
      }
      for p: CourtPoint3D in [[0.050,1.636,0.009],[0.055,1.618,0.037],[0.047,1.607,0.052]] {
        let q = p*CourtPoint3D(sign,1,1)
        let head = RaulPortraitFit.napeSurface(q,skull:true)
        let neck = RaulPortraitFit.napeSurface(q,skull:false)
        XCTAssertEqual(JawBlend.raul(head).y,-2)
        XCTAssertEqual(JawBlend.raul(neck),JawBlend.raul(head))
      }
    }
    let underJaw = JawBlend.raul([0.052,1.634,0.006])
    let lowerNeck = JawBlend.raul([0.052,1.613,0.006])
    XCTAssertLessThan(underJaw.x,lowerNeck.x)
    for p: CourtPoint3D in [[0,1.515,0],[0,1.57,-0.124],[0,1.665,-0.041]] {
      XCTAssertEqual(JawBlend.sara(p),0)
    }
    for p: CourtPoint3D in [[0,1.54,0],[0,1.61,0.115],[0,1.70,0.04]] {
      XCTAssertEqual(JawBlend.raul(p).y,-1)
    }
  }

  func testSaraJawAndNeckShareLightingBelowBothEars() {
    for sign: Float in [-1,1] {
      for point: CourtPoint3D in [[0.050,1.591,-0.042],[0.046,1.580,-0.060],[0.041,1.575,-0.068]] {
        let p = point*CourtPoint3D(sign,1,1)
        let q = SaraFaceFit.fitted(p)
        XCTAssertLessThan(simd_distance(p,q),0.005)
        let jaw = SaraFaceFit.normal(at:q,normal:[0,-1,0])
        let neck = SaraFaceFit.normal(at:q,normal:[sign,0,0])
        XCTAssertGreaterThan(simd_dot(jaw,neck),0.99)
        XCTAssertGreaterThan(neck.x*sign,0.3)
        XCTAssertLessThan(jaw.y,0)
      }
    }
  }

  func testSaraTracksContactThroughAnIdleBlinkAndServiceToss() {
    for frame in 0...20 {
      let blink = Float(frame)/20
      XCTAssertEqual(SaraFaceFit.closure(blink:blink,contact:0,serve:0),blink)
      XCTAssertEqual(SaraFaceFit.closure(blink:blink,contact:1,serve:0),0)
      XCTAssertEqual(SaraFaceFit.closure(blink:blink,contact:0,serve:1),0)
      XCTAssertEqual(SaraFaceFit.closure(blink:blink,contact:0.5,serve:0),blink*0.5,accuracy:0.00001)
    }
  }

  func testMaraSoftensSkinCreasesWithoutFlippingEitherWinding() {
    for point: CourtPoint3D in [[0,1.582,-0.164],[0,1.612,-0.173],
                                [0.022,1.631,-0.164],[-0.031,1.689,-0.156]] {
      let n = CourtPoint3D(0,-0.8,-0.6)
      let a = TourPortrait.maraCheekNormal(at:point,normal:n)
      let b = TourPortrait.maraCheekNormal(at:point,normal:-n)
      for v in [a,b] {
        XCTAssertEqual(simd_length(v),1,accuracy:0.0001)
        XCTAssertLessThan(abs(v.y),abs(n.y))
      }
      XCTAssertLessThan(a.z,0)
      XCTAssertGreaterThan(b.z,0)
    }
  }

  func testMaraCheekShadingPreservesTheLipsEyesAndNeck() {
    let n = CourtPoint3D(0,0,-1)
    for p: CourtPoint3D in [[0.012,1.595,-0.159],[0.04,1.666,-0.148],[0.036,1.54,-0.070]] {
      XCTAssertEqual(TourPortrait.maraCheekNormal(at:p,normal:n),n)
    }
    for sign: Float in [-1,1] {
      let cheek = TourPortrait.maraCheekNormal(at:[sign*0.049,1.62,-0.148],normal:n)
      XCTAssertEqual(simd_length(cheek),1,accuracy:0.0001)
      XCTAssertGreaterThan(sign*cheek.x,0.3)
      XCTAssertLessThan(cheek.z,-0.8)
    }
  }

  func testSaraFrontLiftIsAsymmetricAndPreservesKnotsAndRoots() {
    for point: CourtPoint3D in [[0,1.735,-0.122],[0,1.811,0.054],[-0.095,1.77,-0.04],
                               [0.05,1.647,0.02],[0.01,1.740,-0.12]] {
      XCTAssertEqual(SaraHairFit.lifted(point,covered:false),point)
    }
    let crest = CourtPoint3D(0.016,1.786,-0.092)
    let raised = SaraHairFit.lifted(crest,covered:false)
    let part = SaraHairFit.lifted([-0.024,1.786,-0.092],covered:false)
    XCTAssertGreaterThan(raised.y-crest.y,0.015)
    XCTAssertLessThan(raised.y-crest.y,0.023)
    XCTAssertGreaterThan(raised.y-part.y,0.006)
    XCTAssertLessThan(raised.z,crest.z)
  }

  func testSaraFrontSweepClearsBothHeadwearMeshes() {
    for y: Float in [1.717,1.745,1.756,1.771] {
      let point = CourtPoint3D(0.01,y,-0.12)
      XCTAssertEqual(SaraHairFit.lifted(point,covered:true),point)
    }
    let crest = CourtPoint3D(0.016,1.791,-0.095)
    let covered = SaraHairFit.lifted(crest,covered:true)
    XCTAssertGreaterThan(covered.y,crest.y)
    XCTAssertLessThan(covered.y,SaraHairFit.lifted(crest,covered:false).y)
  }

  func testSaraFrontFibresAreTaperedAndIndependentlyBounded() {
    let (vertices,indices) = SaraHairFit.strands
    let stride = (SaraHairFit.steps+1)*2
    let underlayer = (SaraHairFit.columns+1)*(SaraHairFit.steps+1)
    XCTAssertEqual(vertices.count,stride*SaraHairFit.count+underlayer)
    XCTAssertEqual(indices.count,6*SaraHairFit.steps*(SaraHairFit.count+SaraHairFit.columns))
    XCTAssertTrue(indices.allSatisfy { $0 < vertices.count })
    XCTAssertLessThan(indices.count/3,9000)
    for i in 0..<SaraHairFit.count {
      let start = i*stride
      let middle = start+SaraHairFit.steps
      let last = start+stride-2
      func width(_ index: Int) -> Float {
        simd_distance(vertices[index].point,vertices[index+1].point)
      }
      XCTAssertLessThan(width(start),width(middle)*0.1)
      XCTAssertLessThan(width(last),width(middle)*0.1)
      XCTAssertLessThan(width(middle),0.00065)
      XCTAssertLessThan(vertices[start].point.y,1.75)
      XCTAssertGreaterThan(vertices[middle].point.y,1.77)
      let base = i*6*SaraHairFit.steps
      XCTAssertTrue(indices[base..<(base+6*SaraHairFit.steps)].allSatisfy { Int($0)/stride == i })
    }
    XCTAssertTrue(vertices.allSatisfy { abs(simd_length_squared($0.normal)-1)<0.0001 &&
      abs($0.point.x)<0.075 && $0.point.z < 0 && $0.point.y<1.83 })
  }

  func testSaraMidfaceBlendsTheCheekAndBridgeWithoutFlatteningTheProfile() {
    let a = simd_normalize(CourtPoint3D(0.9,0.45,-1))
    let b = simd_normalize(CourtPoint3D(-0.15,-0.39,-1))
    for p: CourtPoint3D in [[0.007,1.651,-0.144],[0.035,1.644,-0.134],[0.05,1.647,-0.124]] {
      let n = SaraFaceFit.normal(at:p,normal:a)
      let opposite = CourtPoint3D(-1,1,1)
      XCTAssertEqual(n,SaraFaceFit.normal(at:p*opposite,normal:a*opposite)*opposite)
      XCTAssertEqual(simd_length(n),1,accuracy:0.00001)
      XCTAssertLessThan(simd_distance(n,SaraFaceFit.normal(at:p,normal:b)),0.70*simd_distance(a,b))
      XCTAssertGreaterThan(n.x,0.1)
    }
    for p: CourtPoint3D in [[0.035,1.671,-0.128],[0,1.61,-0.14],[0.08,1.65,-0.1],[0.02,1.65,0.04]] {
      XCTAssertEqual(SaraFaceFit.normal(at:p,normal:a),a)
    }
  }

  func testSaraCenterColumnFacesOutWithoutFlippingAdjacentSkin() {
    for p: CourtPoint3D in [[0,1.67975,-0.13668],[0,1.55183,-0.07809],[0,1.63775,-0.15548]] {
      let n = simd_normalize(CourtPoint3D(0,0.09,1))
      let fixed = SaraFaceFit.normal(at:p,normal:n)
      XCTAssertLessThan(fixed.z,-0.95)
      XCTAssertEqual(fixed,SaraFaceFit.normal(at:p,normal:-n))
    }
    XCTAssertEqual(SaraFaceFit.normal(at:[0.04,1.67,-0.124],normal:[0,0,1]),[0,0,1])
  }

  func testSaraNapeAndSkullPreserveCollarAndEars() {
    for p: CourtPoint3D in [[0,1.518,0.02],[0,1.548,-0.078],[0.088,1.64,-0.04],[0,1.785,0]] {
      XCTAssertEqual(SaraFaceFit.fitted(p),p)
    }
    let rear = CourtPoint3D(0,1.594,0.007)
    XCTAssertGreaterThan(SaraFaceFit.fitted(rear).z,rear.z)
    XCTAssertLessThan(simd_distance(SaraFaceFit.fitted(rear),rear),0.005)
    let neck = SaraFaceFit.normal(at:rear,normal:simd_normalize([0,-0.13,0.99]))
    let head = SaraFaceFit.normal(at:rear,normal:simd_normalize([0,-0.88,0.47]))
    XCTAssertGreaterThan(simd_dot(neck,head),0.98)
    XCTAssertLessThan(SaraFaceFit.fitted([0,1.72,-0.12]).z,-0.12)
  }

  func testSaraGazeStaysInsideLidsAndRespondsBeyondOldLimit() {
    XCTAssertEqual(SaraFaceFit.gaze(yaw:0,pitch:0),.zero)
    let far = SaraFaceFit.gaze(yaw:0.42,pitch:0.27)
    XCTAssertGreaterThan(far.x,SaraFaceFit.gaze(yaw:0.24,pitch:0.27).x)
    XCTAssertLessThan(far.x,0.0032*4.9)
    XCTAssertLessThan(abs(far.y),0.0015*4.9)
    XCTAssertEqual(far,-SaraFaceFit.gaze(yaw:-0.42,pitch:-0.27))
  }

  func testSaraBlinkClosesMonotonicallyAcrossExpressions() {
    for smile: Float in [0,1] {
      for focus: Float in [0,1] {
        for pitch: Float in [-0.27,0.27] {
          var last: Float = 1.025
          for frame in 0...20 {
            let opening = SaraFaceFit.aperture(blink:Float(frame)/20,focus:focus,smile:smile,pitch:pitch)
            XCTAssertLessThanOrEqual(opening,last)
            XCTAssertGreaterThan(opening,0)
            last = opening
          }
          XCTAssertEqual(last,0.002)
        }
      }
    }
  }

  func testSaraMouthCorrectionLeavesHandsAndForearmsLitOnBothSides() {
    for side: Float in [-1,1] {
      let n = simd_normalize(CourtPoint3D(side*0.41,0.09,0.91))
      for p: CourtPoint3D in [[side*0.544,0.971,-0.252],[side*0.480,1.061,-0.259],
                               [side*0.453,1.112,-0.139],[0,1.58,-0.132]] {
        XCTAssertEqual(SaraFaceFit.mouthNormal(at:p,normal:n),n)
        XCTAssertEqual(SaraFaceFit.mouthNormal(at:p,normal:-n),-n)
      }
      let lip = CourtPoint3D(0,1.608,-0.137)
      XCTAssertEqual(SaraFaceFit.mouthNormal(at:lip,normal:n),SaraFaceFit.mouthNormal(at:lip,normal:-n))
    }
  }

  func testSaraPortraitLipsKeepTheirVolumeAndALowSmile() {
    let seam = SaraFaceFit.lipSurface([0,1.6057,-0.13971])
    let upper = SaraFaceFit.lipSurface([0,1.61028,-0.13711]).y-seam.y
    let lower = seam.y-SaraFaceFit.lipSurface([0,1.59911,-0.13459]).y
    XCTAssertGreaterThan(upper,0.0075)
    XCTAssertGreaterThan(lower,upper)
    XCTAssertLessThan(lower,0.0135)
    var last: Float = 0
    for step in 0...100 {
      let smile = Float(step)/100
      let lift = SaraFaceFit.portraitCornerLift(smile:smile,quiet:1-0.40*smile)
      XCTAssertGreaterThan(lift,last)
      XCTAssertLessThan(lift,0.0022)
      last = lift
    }
    XCTAssertEqual(SaraFaceFit.portraitCornerLift(smile:0,quiet:0),0)
  }

  func testSaraLipMarginsReturnToTheFaceInProfile() {
    // Centre column samples from the outer edges of the animated patch.
    for p: CourtPoint3D in [[0,1.61028,-0.13711],[0,1.59911,-0.13459]] {
      let edge = SaraFaceFit.lipSurface(p)
      let skin = SaraFaceFit.fitted([0,edge.y,edge.y > 1.6057 ? -0.13646 : -0.13270])
      XCTAssertEqual(edge.z,skin.z,accuracy:0.00085)
    }
  }

  func testSaraChinIsRoundedAndClearsTheLowerLip() {
    let base = SaraFaceFit.fitted([0,1.5653,-0.1116])
    let pad = SaraFaceFit.fitted([0,1.582,-0.1363])
    let underLip = SaraFaceFit.fitted([0,1.594,-0.1335])
    XCTAssertLessThan(base.y,1.563)
    XCTAssertGreaterThan(base.y,1.560)
    XCTAssertGreaterThan(pad.z,-0.135)
    XCTAssertLessThan(pad.z,underLip.z)
    for p: CourtPoint3D in [[0.041,1.589,-0.109],[0.010,1.568,-0.122],[0.019,1.581,-0.131]] {
      let q = SaraFaceFit.fitted(p)
      XCTAssertEqual(SaraFaceFit.fitted([-p.x,p.y,p.z]),[-q.x,q.y,q.z])
      XCTAssertLessThan(simd_distance(q,p),0.005)
      XCTAssertGreaterThan(simd_distance(q,p),0.0005)
      let n = SaraFaceFit.normal(at:q,normal:[0,0,-1])
      XCTAssertEqual(simd_length(n),1,accuracy:0.00001)
      XCTAssertLessThan(n.z,0)
    }
  }

  func testSaraCupidBowTapersWithoutMovingSpeechSeam() {
    let lip = SaraFaceFit.lipSurface
    let centre = lip([0,1.61051,-0.1346])
    let peak = lip([0.0055,1.61109,-0.13475])
    let side = lip([0.012,1.6094,-0.134])
    XCTAssertGreaterThan(peak.y,centre.y+0.001)
    XCTAssertLessThan(peak.y,centre.y+0.0028)
    XCTAssertLessThan(side.y,centre.y)
    XCTAssertEqual(lip([-0.0055,1.61109,-0.13475]),[-peak.x,peak.y,peak.z])
    for i in -22...22 {
      let p = CourtPoint3D(Float(i)*0.001,1.6057,-0.14)
      XCTAssertEqual(lip(p),SaraFaceFit.fitted(p))
    }
    let tip = CourtPoint3D(0.0225,1.606,-0.130)
    XCTAssertEqual(lip(tip),SaraFaceFit.fitted(tip))
  }

  func testSaraRetainsCheekbonesAndUpperJawOnBothSides() {
    XCTAssertNil(CheekContour.profile(for:.sara))
    XCTAssertNil(WomensCheekFit(.sara))
    // Preserve the cheekbone above the new lower jaw contour.
    for point: CourtPoint3D in [[0,1.582,-0.074],[0.059,1.606,-0.0934],
                               [0.055,1.6196,-0.1094],[0.0341,1.6402,-0.1343],
                               [0.0551,1.6404,-0.1199],[0.0556,1.6499,-0.1188]] {
      for sign: Float in [-1,1] {
        let p = point*CourtPoint3D(sign,1,1)
        for delta: CourtPoint3D in [.zero,[0.001,0,0],[0,0.001,0],[0,0,0.001]] {
          let sample = p+delta
          let q = SaraFaceFit.fitted(sample)
          XCTAssertEqual(q.x,sample.x)
          XCTAssertEqual(q.y,sample.y)
          // The highest sample crosses the socket fade by 0.9 mm.
          XCTAssertEqual(q.z,sample.z,accuracy:sample.y > 1.650 ? 0.000002 : 0)
        }
      }
    }
  }

  func testSaraPreservesFeatureAlignmentWithoutStretchingTheMouth() {
    for p: CourtPoint3D in [[0.033,1.671,-0.121],[0,1.658,-0.121],
                             [0.022,1.606,-0.132],[0,1.602,-0.14]] {
      let fitted = SaraFaceFit.fitted(p)
      XCTAssertEqual(fitted.x,p.x)
      XCTAssertEqual(fitted.y,p.y)
      XCTAssertNotEqual(fitted.z,p.z)
      XCTAssertLessThan(abs(fitted.z-p.z),0.003)
    }
  }

  func testTourCheekContoursProtectMovingFeaturesAndOtherPlayers() throws {
    let players: Set<AthleteModel> = [.bea,.zuri,.sylvie]
    XCTAssertEqual(Set(AthleteModel.allCases.filter { CheekContour.profile(for:$0) != nil }),players)
    for player in players {
      let fit = try XCTUnwrap(CheekContour.profile(for:player))
      for p: CourtPoint3D in [[0.022,1.606,-0.139],[0.034,1.665,-0.14],[0.015,1.64,-0.15],
                               [0.078,1.63,-0.043],[0.064,1.692,-0.11],[0,1.561,-0.091]] {
        XCTAssertEqual(fit.fitted(p),p)
        XCTAssertEqual(fit.normal([0,0,-1],at:p),[0,0,-1])
      }
      let high = CourtPoint3D(0.051,1.641,-0.139)
      let low = CourtPoint3D(0.060,1.603,-0.117)
      XCTAssertGreaterThan(fit.fitted(high).z,high.z)
      if player == .sylvie {
        XCTAssertEqual(fit.fitted(low),low)
        XCTAssertEqual(fit.fitted(high).x,high.x)
      } else {
        XCTAssertLessThan(fit.fitted(high).x,high.x)
        XCTAssertGreaterThan(fit.fitted(low).x,low.x)
        XCTAssertLessThan(fit.fitted(low).z,low.z)
      }
      let mirror = CourtPoint3D(-1,1,1)
      XCTAssertEqual(fit.fitted(high*mirror),fit.fitted(high)*mirror)
      for p in [high,low] {
        let n = fit.normal([0,-0.6,-0.8],at:p)
        XCTAssertEqual(n.x*n.x+n.y*n.y+n.z*n.z,1,accuracy:0.0001)
        XCTAssertEqual(fit.fitted(p).y,p.y)
      }
    }
  }

  func testCheekContourKeepsSkinOrderedThroughTheTaper() throws {
    for player: AthleteModel in [.bea,.zuri,.sylvie] {
      let fit = try XCTUnwrap(CheekContour.profile(for:player))
      for y in stride(from:1560,to:1670,by:4) {
        for x in stride(from:22,to:92,by:3) {
          for depth in stride(from:56,to:170,by:6) {
            let p = CourtPoint3D(Float(x),Float(y),-Float(depth))*0.001
            let q = fit.fitted(p)
            let dx = fit.fitted(p+[0.001,0,0])-q
            let dz = fit.fitted(p+[0,0,0.001])-q
            XCTAssertGreaterThan((dx.x*dz.z-dx.z*dz.x)*1e6,0.45)
          }
        }
      }
    }
  }

  func testWomensCheekFitPreservesBoneAndExpressionLandmarks() {
    let selected: Set<AthleteModel> = [.sylvie,.woman,.iconPlayer,.etta,.faye]
    for model in AthleteModel.allCases {
      let fit = WomensCheekFit(model)
      XCTAssertEqual(fit != nil,selected.contains(model))
      guard let fit else { continue }
      for p: CourtPoint3D in [[0.065,1.636,-0.143],[0.022,1.591,-0.169],[0.034,1.665,-0.146],
                               [0.015,1.557,-0.151],[0.068,1.715,-0.119],[0.082,1.615,-0.031]] {
        XCTAssertEqual(fit.fitted(p),p,model.rawValue)
      }
      let p = CourtPoint3D(fit.cheek/2000,1.605,-0.109)
      let right = fit.fitted(p)
      let left = fit.fitted([-p.x,p.y,p.z])
      XCTAssertEqual(right.x,-left.x,accuracy:0.00001)
      XCTAssertEqual(right.z,left.z,accuracy:0.00001)
      XCTAssertEqual(right.y,p.y)
      XCTAssertGreaterThan(right.x,p.x)
      let ratio = (right.x*2000-fit.chin)/(fit.forehead-fit.chin)
      XCTAssertTrue((0.72...0.81).contains(ratio),model.rawValue)
      let soft = CourtPoint3D(0.045,1.605,-0.146)
      let lift = soft.z-fit.fitted(soft).z
      XCTAssertTrue((0.005...0.013).contains(lift),model.rawValue)
    }
  }

  func testOnlySharedMensHeadsChange() {
    let men: Set<AthleteModel> = [.man,.nico,.ellis,.finn,.midnightBlue,.remy,.ilan,.luca,.emil,.tomas,.anton]
    var lips = Set<CourtPoint3D>()
    var noses = Set<CourtPoint3D>()
    for athlete in AthleteModel.allCases {
      let face = CourtFaceFit.profile(for:athlete)
      XCTAssertEqual(face != nil,men.contains(athlete),athlete.rawValue)
      guard let face else { continue }
      let lip = CourtPoint3D(0.008,1.598,-0.174)
      let nose = CourtPoint3D(0.009,1.625,-0.176)
      XCTAssertGreaterThan(face.fitted(lip).y,lip.y,athlete.rawValue)
      XCTAssertNotEqual(face.fitted(nose),nose)
      lips.insert(face.fitted(lip))
      noses.insert(face.fitted(nose))
      for p in [CourtPoint3D(0.031,1.666,-0.150), [0,1.565,-0.150], [0,1.60,0.03], [0.064,1.62,-0.145]] {
        XCTAssertEqual(face.fitted(p),p,athlete.rawValue)
      }
    }
    XCTAssertEqual(lips.count,men.count)
    XCTAssertEqual(noses.count,men.count)
  }

  func testProfileDoesNotFoldAcrossBowOrNostrils() {
    for face in AthleteModel.allCases.compactMap(CourtFaceFit.profile) {
      // Walk one-millimetre intervals across the front of the bind mesh.
      for x in 0...50 {
        for y in 1570...1680 {
          let p = CourtPoint3D(Float(x),Float(y),-166)*0.001
          let q = face.fitted(p)
          let right = face.fitted(p+[0.001,0,0])-q
          let up = face.fitted(p+[0,0.001,0])-q
          XCTAssertGreaterThan(right.x*up.y-right.y*up.x,1e-7)
          XCTAssertEqual(face.fitted([-p.x,p.y,p.z]),[-q.x,q.y,q.z])
        }
      }
    }
  }

  func testScanRequiresNoseAlignmentAndSustainedCorrectTurn() {
    var scan = FaceScanSequence()
    for (index,yaw) in [Float(0),-0.42,0.42].enumerated() {
      let start = Double(index)*3
      let target = scan.target
      XCTAssertEqual(scan.count,index)
      XCTAssertFalse(scan.accept(yaw:yaw,nose:target,time:start))
      XCTAssertFalse(scan.accept(yaw:yaw,nose:target,time:start+0.6))
      XCTAssertFalse(scan.accept(yaw:yaw,nose:.zero,time:start+0.7))
      XCTAssertFalse(scan.accept(yaw:index == 0 ? 0.4 : -yaw,nose:target,time:start+0.8))
      for frame in 0...4 {
        XCTAssertEqual(scan.accept(yaw:yaw,nose:target,time:start+1+Double(frame)*0.1),frame == 4)
      }
    }
    XCTAssertEqual(scan.count,3)
    XCTAssertFalse(scan.accept(yaw:0,nose:scan.target,time:11))
    XCTAssertEqual(FaceScanSequence().count,0)
  }

  func testCameraPigmentFadesAtJawAndProtectsMovingFeatures() {
    for (x,down): (Float,Float) in [(0.50,0),(0.14,0.64),(0.25,1.0),(0,1.20),(0.5,1.54),(1,0.4)] {
      XCTAssertEqual(FacePigment.coverage(x:x,down:down),0)
      XCTAssertEqual(FacePigment.coverage(x:-x,down:down),0)
    }
    XCTAssertEqual(FacePigment.coverage(x:0.56,down:0.5),1)
    XCTAssertGreaterThan(FacePigment.coverage(x:0.72,down:0.5),FacePigment.coverage(x:0.86,down:0.5))
  }

  func testPortraitRegistrationAnchorsFacialFeaturesOnBothMeshes() throws {
    let fit = try XCTUnwrap(FacePigment.Registration(brow:0.23,nose:[0.04,0.74],
      mouth:[0.07,1.10],chin:1.69,noseWidth:0.51,mouthWidth:0.82,cheek:1.04))
    XCTAssertEqual(fit.source(x:0.5,down:0),[0.5,0])
    XCTAssertEqual(fit.source(x:0,down:1.26,mirrored:true),[-0.07,1.10])
    XCTAssertEqual(fit.source(x:0,down:0.86,mirrored:true),[-0.04,0.74])
    XCTAssertEqual(fit.source(x:0,down:0.86),[0.04,0.74])
    XCTAssertEqual(fit.source(x:0,down:1.26),[0.07,1.10])
    XCTAssertEqual(fit.source(x:0.5,down:-0.22).y,-0.23,accuracy:0.001)
    XCTAssertEqual(fit.source(x:0,down:1.82).y,1.69,accuracy:0.001)
    let rows = (0...255).map(FacePigment.maleRow)
    XCTAssertEqual(rows,rows.sorted())
    XCTAssertEqual(rows[90],90)
    XCTAssertEqual(rows[172],185)
    XCTAssertEqual(rows.last,255)
    XCTAssertNil(FacePigment.Registration(brow:0.24,nose:[0,0.86],
      mouth:[0,0.88],chin:1.64,noseWidth:0.54,mouthWidth:0.82,cheek:1.04))
  }

  func testRegisteredPortraitKeepsBrowsAndBeardButAvoidsDoubleFeatures() {
    XCTAssertEqual(FacePigment.beardCoverage(u:0.95,v:0.48,jawDensity:0,upperDensity:1),0)
    XCTAssertEqual(FacePigment.beardCoverage(u:0.20,v:0.48,jawDensity:1,upperDensity:1),0)
    XCTAssertGreaterThan(FacePigment.beardCoverage(u:0.95,v:0.48,jawDensity:1,upperDensity:0),0.95)
    for side: Float in [-1,1] {
      for (x,y): (Float,Float) in [(0.5,0),(0.15,0.84),(0.30,1.26),(1.06,0.5),(0,1.8)] {
        XCTAssertEqual(FacePigment.Registration.coverage(x:side*x,down:y),0)
      }
      for (x,y): (Float,Float) in [(0.5,-0.30),(0.42,0.31),(0.19,1.09),(0.63,1.34)] {
        XCTAssertGreaterThan(FacePigment.Registration.coverage(x:side*x,down:y),0.90)
      }
    }
  }

  func testPersonalShapePreservesEyesMouthAndBody() throws {
    XCTAssertNil(PlayerFaceShape(vertices:[]))
    let shape = try XCTUnwrap(PlayerFaceShape(vertices:[
      [1.21,-0.45,0],[0.98,-1.15,0],[0,-1.75,0],[0,-0.45,0.67]
    ]))
    let eyes = SIMD3<Float>(0,1.66,-0.14)
    func adjusted(_ offset: SIMD3<Float>) -> SIMD3<Float> {
      shape.fitted(eyes+offset,eyes:eyes,spacing:0.062)-(eyes+offset)
    }
    for point: SIMD3<Float> in [[0.031,0,0],[0,-0.066,-0.02],[0,-1,0],[0,-0.04,0.12]] {
      XCTAssertEqual(adjusted(point),.zero)
    }
    XCTAssertEqual(adjusted([0,-0.028,-0.04]).z,-0.004,accuracy:0.0001)
    XCTAssertGreaterThan(adjusted([0.064,-0.03,0]).x,0)
    XCTAssertLessThan(adjusted([-0.06,-0.072,0]).x,0)
    XCTAssertLessThan(adjusted([0,-0.097,0]).y,0)
    let tip = eyes + SIMD3<Float>(0,-0.044,-0.045)
    let fitted = shape.fitted(tip,eyes:eyes,spacing:0.067,tip:tip)
    XCTAssertGreaterThan(fitted.y,tip.y)
    XCTAssertLessThanOrEqual(fitted.y-tip.y,0.0041)
    XCTAssertGreaterThan(fitted.z,tip.z)
  }

  func testNeutralHeadSeparatesWideFacesAndPreservesLegacyPlayers() throws {
    for female in [false,true] {
      func portrait(_ amount: Float) throws -> UniversalRig {
        try XCTUnwrap(UniversalRig.portrait(female:female,cheek:1.15,jaw:1.02+amount,
          chin:1.80+amount,brow:0.23,tilt:0,noseWidth:0.54,noseLength:0.60,
          mouth:0.86,lip:0.115,mouthHeight:1.12+amount,eyeSize:0.14,
          temple:1.10,chinWidth:0.60+amount))
      }
      let a = try portrait(0), b = try portrait(0.09)
      XCTAssertGreaterThan(b.jaw,a.jaw)
      XCTAssertGreaterThan(b.chin,a.chin)
      for p in [CourtPoint3D(0.05,1.592,-0.142),[0,1.566,-0.15],[0,1.596,-0.17]] {
        XCTAssertNotEqual(a.fitted(p),b.fitted(p))
      }
      for p in [CourtPoint3D(0.12,0.04,-0.06),[0.45,1.15,0],[0.2,1.45,0]] {
        XCTAssertEqual(a.fitted(p),p)
      }
      var old = a
      old.head = nil
      for rig in [old,b] {
        let data = try JSONEncoder().encode(rig)
        XCTAssertEqual(try JSONDecoder().decode(UniversalRig.self,from:data),rig)
      }
    }
  }

  func testUniversalRigUsesBoundedMeasurementsAndPreservesContact() throws {
    let points: [CourtPoint3D] = [
      [1.13,-0.44,0],[0.94,-1.14,0],[0,-1.78,0],[0,-0.57,0.70],
      [-0.26,-0.6,0.54],[0.26,-0.6,0.54],[.nan,0,0]
    ]
    XCTAssertNil(UniversalRig.scan([],female:false))
    for female in [true,false] {
      var rig = try XCTUnwrap(UniversalRig.scan(points,female:female))
      XCTAssertEqual(rig.noseDepth,5)
      XCTAssertEqual(rig.chin,7)
      rig.setBuild(2)
      XCTAssertEqual(rig.shoulders,11)
      for p in [CourtPoint3D(0.48,1.13,-0.22),[-0.50,1.12,-0.21],[0.12,0.04,0]] {
        XCTAssertEqual(rig.fitted(p),p)
      }
      let cheek = CourtPoint3D(0.045,1.640,-0.152)
      XCTAssertNotEqual(rig.fitted(cheek),cheek)
      let saved = try JSONEncoder().encode(rig)
      XCTAssertEqual(try JSONDecoder().decode(UniversalRig.self,from:saved),rig)
    }
  }

  func testPhotoHasNeutralDepthAndSeparateMouthAndNoseWidths() throws {
    let fit = try XCTUnwrap(UniversalRig.fit(female:true,cheek:1.07,jaw:0.84,chin:1.63,
      brow:0.30,tilt:0.01,noseWidth:0.68,noseLength:0.54,depth:nil,mouth:0.70,lip:0.15))
    XCTAssertEqual(fit.noseDepth,0)
    XCTAssertGreaterThan(fit.noseWidth,0)
    XCTAssertLessThan(fit.lipWidth,0)
    XCTAssertGreaterThan(fit.upperLip,0)
    XCTAssertNil(UniversalRig.fit(female:true,cheek:.nan,jaw:0.84,chin:1.63,
      brow:0.30,tilt:0.01,noseWidth:0.68,noseLength:0.54,depth:nil,mouth:0.70,lip:0.15))
  }

  func testGuideTracksThreePosesAndResetsHoldForIncorrectDistance() {
    var scan = FaceScanSequence()
    let left = FaceScanGuide(step:1), right = FaceScanGuide(step:2)
    XCTAssertLessThan(left.oval.width,scan.guide.oval.width)
    XCTAssertEqual(left.oval,right.oval)
    XCTAssertEqual(left.target.x+right.target.x,1,accuracy:0.0001)
    for yaw: Float in [0,-0.42,0.42] {
      let target = scan.target
      XCTAssertTrue(scan.guide.oval.contains(target))
      XCTAssertEqual(scan.guide.oval.midX,0.5,accuracy:0.0001)
      XCTAssertEqual(scan.progress,0)
      XCTAssertFalse(scan.accept(yaw:yaw,nose:target,time:0,eyeSpan:0.20))
      XCTAssertFalse(scan.accept(yaw:yaw,nose:target,time:0.19,eyeSpan:0.20))
      XCTAssertEqual(scan.progress,0.5,accuracy:0.001)
      XCTAssertFalse(scan.accept(yaw:yaw,nose:target,time:0.30,eyeSpan:0.10))
      XCTAssertEqual(scan.instruction,.closer)
      XCTAssertEqual(scan.progress,0)
      XCTAssertFalse(scan.accept(yaw:yaw,nose:target,time:0.38,eyeSpan:0.34))
      XCTAssertEqual(scan.instruction,.farther)
      for i in 0...4 {
        XCTAssertEqual(scan.accept(yaw:yaw,nose:target,time:1+Double(i)/10,eyeSpan:0.20),i == 4)
      }
    }
    XCTAssertEqual(scan.count,3)
  }

  func testDepthAndFrontalFeaturesHaveSeparateSources() throws {
    for female in [false,true] {
      var rig = try XCTUnwrap(UniversalRig.fit(female:female,cheek:1.08,jaw:0.85,chin:1.65,
        brow:0.31,tilt:0,noseWidth:0.56,noseLength:0.57,depth:0.61,mouth:0.82,lip:0.115))
      let original = rig
      var portrait = rig
      portrait.lipWidth = -3
      portrait.upperLip = 2
      portrait.brow = 2
      portrait.noseDepth = 0
      rig.includeFrontalDetails(portrait)
      XCTAssertEqual(rig.noseDepth,original.noseDepth)
      var left = original
      left.jaw = 3
      left.noseDepth = -5
      rig.includeSide(left,previousViews:1)
      XCTAssertEqual(rig.noseDepth,original.noseDepth)
      XCTAssertEqual(rig.jaw,1.5)
      var right = original
      right.noseDepth = 0
      rig.includeSide(right,previousViews:2)
      XCTAssertEqual(rig.jaw,1)
      XCTAssertEqual(rig.noseDepth,2)
      XCTAssertEqual(rig.lipWidth,-3)
      XCTAssertEqual(rig.upperLip,2)
      XCTAssertEqual(rig.brow,2)
    }
  }

  private func scanFixture(_ width: Float, _ depth: Float, female: Bool) throws -> UniversalRig {
    var points: [CourtPoint3D] = [[0,-0.57,0.56],[0,-1.65,0.24]]
    for sign: Float in [-1,1] {
      points += [[sign*(1.06+width),0.22,0],[sign*(1.08+width),-0.44,0],
                 [sign*(0.91+width),-1.13,0],[sign*(0.62+width),-1.45,0],
                 [sign*0.28,-0.58,0.42]]
    }
    var rig = try XCTUnwrap(UniversalRig.scan(points,female:female))
    rig.head?.relief = UniversalRig.Relief { x,y in
      if abs(x) < 0.1 && y > -0.5 { return 0.49+depth }
      if abs(x) < 0.3 { return 0.43+depth }
      return 0.24+depth
    }
    return rig
  }

  func testScanCarriesIndependentOutlineAndProfileIntoSavedRig() throws {
    for female in [false,true] {
      let a = try scanFixture(0.11,-0.08,female:female)
      let b = try scanFixture(0.19,-0.08,female:female)
      XCTAssertGreaterThan(b.cheek,a.cheek)
      XCTAssertGreaterThan(b.jaw,a.jaw)
      XCTAssertGreaterThan(try XCTUnwrap(b.head?.chinWidth),try XCTUnwrap(a.head?.chinWidth))
      let deeper = try scanFixture(0.11,0.10,female:female)
      let data = try PropertyListEncoder().encode(deeper)
      let restored = try PropertyListDecoder().decode(UniversalRig.self,from:data)
      XCTAssertEqual(restored,deeper)
      for p in [CourtPoint3D(0,1.653,-0.17),[0.042,1.635,-0.156],
                [0.046,1.608,-0.15],[0,1.595,-0.17],[0,1.563,-0.16]] {
        XCTAssertLessThan(restored.fitted(p).z,a.fitted(p).z-0.002)
      }
      for p in [CourtPoint3D(0.032,1.669,-0.141),[0,1.590,0],[0.48,1.13,-0.22]] {
        XCTAssertEqual(a.fitted(p),restored.fitted(p))
      }
    }
  }

  func testScanRejectsDepthHolesAsymmetryAndSideOutliers() throws {
    let missing = UniversalRig.Relief { x,y in x < 0 ? 0.6 : .nan }
    XCTAssertNil(missing.cheek)
    XCTAssertNil(missing.chin)
    let asymmetric = UniversalRig.Relief { x,y in x > 0 ? 0.45 : 0.02 }
    XCTAssertNil(asymmetric.hollow)
    var rig = try scanFixture(0,0,female:false)
    let cheek = try XCTUnwrap(rig.head?.relief?.cheek)
    rig.includeSide(try scanFixture(0,0.04,female:false),previousViews:1)
    rig.includeSide(try scanFixture(0,0.19,female:false),previousViews:2)
    XCTAssertEqual(try XCTUnwrap(rig.head?.relief?.cheek),cheek+0.02*62,accuracy:0.01)
  }

  func testSurfaceFitRetainsAsymmetryButRejectsBadDepthAndClearsOnRescan() throws {
    var map = [UInt8]()
    for row in 0..<37 {
      for col in 0..<33 {
        let x = Float(col-16)*0.075, y = Float(row-11)*0.075
        map += [UInt8(((1.5-x)*85).rounded()),UInt8(((y+1.2)*75).rounded()),151,255]
      }
    }
    for female in [false,true] {
      var rig = try scanFixture(0,0,female:female)
      let capture = FittedHead.Capture()
      XCTAssertFalse(capture.include(yaw:0) { _,_ in .nan })
      XCTAssertFalse(capture.include(yaw:0) { x,_ in abs(x) < 0.2 ? 0.22 : nil })
      XCTAssertTrue(capture.include(yaw:0) { x,_ in x > 0.25 ? 0.35 : 0.14 })
      XCTAssertFalse(capture.include(yaw:0.32) { _,_ in 0.9 })
      for angle: Float in [-0.33,0.33] {
        XCTAssertTrue(capture.include(yaw:angle) { x,_ in x > 0.25 ? 0.36 : 0.15 })
      }
      let fit = try XCTUnwrap(capture.fit(rig:rig,rgba:map))
      XCTAssertEqual(fit.views,3)
      capture.clear()
      XCTAssertNil(capture.fit(rig:rig,rgba:map))
      let a = CourtPoint3D(-0.038,1.629,-0.153), b = CourtPoint3D(0.038,a.y,a.z)
      XCTAssertLessThan(fit.apply(to:a,rest:a,female:female).z,fit.apply(to:b,rest:b,female:female).z-0.003)
      for p: CourtPoint3D in [[0.032,1.669,-0.143],[0,1.65,0.042],[0.02,1.33,-0.13]] {
        let q = fit.apply(to:p,rest:p,female:female)
        XCTAssertLessThan(abs(q.z-p.z),0.0002)
      }
      let encoder = PropertyListEncoder()
      encoder.outputFormat = .binary
      let old = try PropertyListDecoder().decode(UniversalRig.self,from:encoder.encode(rig))
      XCTAssertNil(old.illustrated)
      XCTAssertNil(old.reconstruction)
      rig.reconstruction = fit
      let lid = CourtPoint3D(0.032,1.675,-0.150)
      let tour = rig.fitted(lid)
      rig.illustrated = true
      XCTAssertGreaterThan(rig.fitted(lid).y,tour.y+0.002)
      let saved = try PropertyListDecoder().decode(UniversalRig.self,from:encoder.encode(rig))
      XCTAssertEqual(saved,rig)
      XCTAssertEqual(saved.fitted(a),rig.fitted(a))
    }
  }

  func testScannedFaceRemainsContinuousAtExtremeSettings() throws {
    for female in [false,true] {
      let cases: [(Float,Float,Float)] = [(-1,-1,-1),(1,1,1),(-1,1,1),(1,-1,-1)]
      for (illustrated,values) in [false,true].flatMap({ style in cases.map { (style,$0) } }) {
        let (sign,nose,lip) = values
        var rig = try scanFixture(0.25*sign,0.18*sign,female:female)
        rig.head?.registeredPortrait = true
        rig.illustrated = illustrated
        rig.chin = 12*sign
        rig.noseLength = 7*nose
        rig.noseWidth = 5*sign
        rig.lipWidth = 7*sign
        rig.upperLip = 2*lip
        rig.head?.mouthHeight = 6*sign
        rig.head?.eyeSize = 2*sign
        rig.head?.browArch = 3*sign
        var smallest: Float = 1
        var location = CourtPoint3D.zero
        for x in stride(from:0,through:90,by:2) {
          for y in stride(from:1530,through:1706,by:2) {
            let p = CourtPoint3D(Float(x),Float(y),-160)*0.001
            let q = rig.fitted(p)
            let dx = rig.fitted(p+[0.001,0,0])-q
            let dy = rig.fitted(p+[0,0.001,0])-q
            let area = (dx.x*dy.y-dx.y*dy.x)*1e6
            if area < smallest { smallest = area; location = p }
          }
        }
        XCTAssertGreaterThan(smallest,0.10,"\(female), illustrated \(illustrated), point \(location)")
      }
    }
  }

  func testNaturalTurnWithSmallDriftAndLostFrame() {
    var scan = FaceScanSequence()
    for yaw: Float in [0.14,-0.25,0.24] {
      var nose = scan.target
      nose.x += 0.055
      XCTAssertFalse(scan.accept(yaw:yaw,nose:nose,time:0))
      XCTAssertFalse(scan.accept(yaw:yaw,nose:nose,time:0.4))
      XCTAssertFalse(scan.accept(yaw:yaw,nose:nose,time:0.6))
      XCTAssertTrue(scan.accept(yaw:yaw,nose:nose,time:0.80))
    }
    XCTAssertEqual(scan.count,3)
  }
}

final class CourtLimbSkinTests: XCTestCase {
  func testEveryTourManHasArmAndLegHairOnly() {
    for player in AthleteModel.allCases {
      XCTAssertTrue((0...1).contains(player.limbHair))
      XCTAssertEqual(player.limbHair > 0,!player.isWoman,player.displayName)
    }
  }

  func testDirectionalCoordinatesForBothBindPoses() {
    for side: Float in [-1,1] {
      let shoulder = CourtPoint3D(0.206*side,1.44,-0.020)
      let elbow = CourtPoint3D(0.379*side,1.249,-0.016)
      let wrist = CourtPoint3D(0.520*side,1.12,-0.217)
      let knee = CourtPoint3D(0.156*side,0.549,-0.028)
      let map = CourtLimbMap(shoulder:shoulder,elbow:elbow,wrist:wrist,knee:knee)
      XCTAssertEqual(map.coordinates(elbow).x,1,accuracy:0.00001)
      XCTAssertEqual(map.coordinates(wrist).x,1.27,accuracy:0.00001)
      XCTAssertEqual(map.coordinates(knee).x,-1,accuracy:0.00001)
      XCTAssertEqual(map.coordinates(knee-[0,0.16,0]).x,-1.16,accuracy:0.00001)
      XCTAssertEqual(map.coordinates([0.045,1.61,-0.146]),.zero)
      XCTAssertEqual(map.coordinates([0.082,1.43,-0.056]),.zero)
      checkForearm(map,from:elbow,to:wrist)
    }
    let elbow = CourtPoint3D(-0.255,1.25,0)
    let wrist = CourtPoint3D(-0.317,1.03,0.036)
    let raul = CourtLimbMap(shoulder:[-0.191,1.46,0],elbow:elbow,wrist:wrist,knee:[-0.139,0.52,0.013])
    checkForearm(raul,from:elbow,to:wrist)
  }

  private func checkForearm(_ map: CourtLimbMap, from elbow: CourtPoint3D, to wrist: CourtPoint3D) {
    var last = map.coordinates(elbow)
    for i in 1...30 {
      let uv = map.coordinates(elbow+(wrist-elbow)*(Float(i)/30))
      XCTAssertGreaterThan(uv.x,last.x)
      XCTAssertLessThan(uv.x-last.x,0.015)
      XCTAssertTrue(uv.y.isFinite)
      last = uv
    }
  }
}

extension CourtFaceFitTests {
  func testInterviewFollowsTheSpeakerWithoutChangingBallTrackingOrOtherPlayers() {
    var input = AthletePose()
    input.gaze = [0.15,0.04]
    input.eyeTarget = [0.21,0.035]
    input.smile = [0.58,0.51]
    input.jawOpen = 0.4
    input.lipRound = 0.28
    input.portraitSpeech = 1
    for model in AthleteModel.allCases {
      var sample = input
      TourPortrait.interview(&sample,athlete:model,time:1.5)
      XCTAssertEqual(sample.jawOpen,input.jawOpen)
      XCTAssertEqual(sample.lipRound,input.lipRound)
      XCTAssertEqual(sample.blink,input.blink)
      if model.usesTourPolish || model == .raul {
        XCTAssertLessThan(sample.smile.x,input.smile.x)
        XCTAssertLessThan(sample.eyeTarget!.y,input.eyeTarget!.y)
        XCTAssertLessThan(simd_distance(sample.eyeTarget!,input.eyeTarget!),0.09)
        var repeatPose = input
        TourPortrait.interview(&repeatPose,athlete:model,time:1.5)
        XCTAssertEqual(sample.gaze,repeatPose.gaze)
        XCTAssertEqual(sample.eyeTarget,repeatPose.eyeTarget)
        var settled = input
        TourPortrait.interview(&settled,athlete:model,time:2.3)
        XCTAssertEqual(settled.gaze,input.gaze)
        XCTAssertEqual(settled.eyeTarget,input.eyeTarget)
      } else {
        XCTAssertEqual(sample.smile,input.smile)
        XCTAssertEqual(sample.eyeTarget,input.eyeTarget)
        XCTAssertEqual(sample.gaze,input.gaze)
      }
    }
  }

  func testPairFittingPreservesLipOrderAndHairAttachment() throws {
    for model in [AthleteModel.raul,.mara] {
      let fit = try XCTUnwrap(TourPortrait(model))
      let z: Float = model == .raul ? 0.113 : -0.162
      let seam: Float = model == .raul ? 1.637 : 1.595
      for x in stride(from:Float(-0.04),through:0.04,by:0.002) {
        for y in stride(from:seam-0.016,through:seam+0.016,by:0.001) {
          let p = CourtPoint3D(x,y,z)
          XCTAssertGreaterThan(fit.fitted(p+[0,0.001,0]).y,fit.fitted(p).y)
          XCTAssertGreaterThan(fit.fitted(p+[0.001,0,0]).x,fit.fitted(p).x)
        }
      }
    }
    let root = CourtPoint3D(0.074,1.71,0.065)
    XCTAssertEqual(RaulExpression.sweptHair(root),root)
    for x in stride(from:Float(-0.10),through:0.10,by:0.002) {
      let p = CourtPoint3D(x,1.844,0.072)
      XCTAssertLessThan(simd_distance(p,RaulExpression.sweptHair(p)),0.015)
    }
  }
}
