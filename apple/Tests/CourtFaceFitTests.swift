import XCTest
@testable import TennisCore

final class CourtFaceFitTests: XCTestCase {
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
