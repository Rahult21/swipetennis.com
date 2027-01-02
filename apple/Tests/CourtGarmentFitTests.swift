import XCTest
import simd
@testable import TennisCore

final class CourtGarmentFitTests: XCTestCase {
  func testHomeLobbyUsesRaulFramingForAllEightPlayers() {
    let players = AthleteModel.selectionOrder(women:true)+AthleteModel.selectionOrder(women:false)
    XCTAssertEqual(players.count,8)
    for player in players {
      for move in LobbyMove.allCases {
        for width: Float in [0.45,0.72,1.25] {
          let scale = RaulLobbyMotion.stageScale(move:move,landscape:width > 1)
          XCTAssertEqual(scale,move == .racketTaps || width > 1 ? 1 : 1.26)
          let aspect = width/scale
          let baseline = RaulLobbyMotion.camera(aspect:aspect,move:move,heightScale:scale)
          let view = RaulLobbyMotion.camera(aspect:aspect,move:move,heightScale:scale,leftHanded:player.leftHanded)
          let side: Float = player.leftHanded && move == .racketTaps ? -1 : 1
          for p: CourtPoint3D in [[0,1.91,0],[0,1.7,-0.08],[0.15,0,0],[0.53,0,-0.537],[0.83,1,-0.18]] {
            let expected = baseline.projected(p,aspect:aspect)
            let actual = view.projected([p.x*side,p.y,p.z],aspect:aspect)
            XCTAssertEqual(actual.x*side,expected.x,accuracy:0.00001)
            XCTAssertEqual(actual.y,expected.y,accuracy:0.00001)
            if move == .racketTaps { XCTAssertLessThan(max(abs(actual.x),abs(actual.y)),1) }
          }
        }
      }
    }
  }

  func testSaraAthleticSilhouetteIsBilateralAndPreservesSeams() {
    let leg = SaraAthleticFit.leg
    let top = SaraAthleticFit.upperBody
    for p: CourtPoint3D in [[0.21,0.65,-0.05],[0.216,0.507,-0.06],[0.20,0.37,0.011],
                            [0.132,1.14,-0.014],[0.24,1.39,-0.057],[0.28,1.30,-0.066]] {
      let q = leg(top(p))
      XCTAssertEqual(leg(top([-p.x,p.y,p.z])),[-q.x,q.y,q.z])
      XCTAssertGreaterThan(simd_distance(p,q),0.001)
      if p.y == 1.14 {
        XCTAssertEqual(q.x,0.143,accuracy:0.0005)
      } else {
        XCTAssertLessThan(simd_distance(p,q),0.009)
      }
    }
    XCTAssertGreaterThan(top([0.134,1.14,0]).x,0.141)
    XCTAssertGreaterThan(leg([0.21,0.65,-0.05]).x,0.215)
    XCTAssertLessThan(leg([0.216,0.507,-0.06]).x,0.216)
    XCTAssertGreaterThan(leg([0.20,0.37,0.011]).z,0.013)
    for p: CourtPoint3D in [[0.09,1.72,0],[0.09,1.53,-0.04],[0.15,1.01,0],[0.17,0.76,0],[0.18,0.14,0]] {
      XCTAssertEqual(leg(top(p)),p)
    }
  }

  func testSaraWaistRelaxesAcrossBothSidesWithoutPinchingOrHeavyFolds() {
    let fit = SaraAthleticFit.upperBody
    // Half-widths sampled at the side seam of CourtSara's dress.
    let rows: [(Float,Float)] = [(1.085,0.138),(1.11,0.134),(1.135,0.132),
                                  (1.16,0.129),(1.185,0.137),(1.21,0.134)]
    var previous: Float = 0.144
    for (y,x) in rows {
      let q = fit([x,y,-0.014])
      XCTAssertEqual(fit([-x,y,-0.014]),[-q.x,y,q.z])
      XCTAssertTrue((0.142...0.150).contains(q.x))
      XCTAssertLessThan(abs(q.x-previous),0.004)
      previous = q.x
      let n = SaraAthleticFit.shirtNormal(at:q,original:simd_normalize([1,0.45,0]))
      XCTAssertEqual(simd_length(n),1,accuracy:0.00001)
      XCTAssertLessThan(abs(n.y),0.23)
    }
    let crease = fit([0,1.12,-0.093])
    let ridge = fit([0,1.14,-0.105])
    XCTAssertLessThan(abs(crease.z-ridge.z),0.002)
  }

  func testSaraWristIsFullerOnBothArmsAndFadesBeforeTheKnuckles() {
    for sign: Float in [-1,1] {
      let w = CourtPoint3D(sign*0.4834,1.0724,-0.1887)
      let arm = SaraAthleticFit.Forearm(elbow:[sign*0.3526,1.2201,-0.0279],wrist:w)
      let normal = simd_normalize(simd_cross(arm.axis,[0,0,1]))
      let inside = arm.fitted(w+normal*0.017)
      let outside = arm.fitted(w-normal*0.017)
      XCTAssertEqual(simd_distance(inside,outside),0.0515,accuracy:0.0005)
      let underneath = w+arm.axis*0.05+normal*0.025
      let ring = arm.cuff(w+arm.axis*0.0645+normal*0.025)
      let projected = arm.fitted(underneath)-w
      XCTAssertGreaterThan(simd_length(simd_cross(ring-w,arm.axis)),
                           simd_length(simd_cross(projected,arm.axis))+0.002)
      XCTAssertEqual(arm.twistShare(at:underneath),1)
      let palm = w-arm.axis*0.064+normal*0.022
      XCTAssertEqual(arm.fitted(palm),palm)
      XCTAssertEqual(arm.twistShare(at:palm),0)
      XCTAssertEqual(arm.twistShare(at:w+arm.axis*0.145),0)
    }
  }

  func testSaraHandTintCoversTheThumbAndFadesUnderBothCuffs() {
    for side: Float in [-1,1] {
      let wrist = CourtPoint3D(side*0.4834,1.0724,-0.1887)
      let arm = SaraAthleticFit.Forearm(elbow:[side*0.3526,1.2201,-0.0279],wrist:wrist)
      for p: CourtPoint3D in [[side*0.438,1.034,-0.250],[side*0.524,0.958,-0.304],wrist] {
        XCTAssertEqual(arm.handCoverage(at:p),1)
      }
      let edge = simd_normalize(simd_cross(arm.axis,[0,0,1]))*0.025
      var previous: Float = 1
      for mm in 0...90 {
        let center = wrist+arm.axis*(Float(mm)/1000)
        let coverage = arm.handCoverage(at:center+edge)
        XCTAssertEqual(coverage,arm.handCoverage(at:center-edge),accuracy:0.00001)
        XCTAssertLessThanOrEqual(coverage,previous)
        previous = coverage
      }
      XCTAssertEqual(previous,0)
    }
  }

  func testSaraTwistedRacketWristRetainsThickness() {
    // Skin at the wrist has roughly 40% hand and 60% twist influence.
    let fraction = SaraAthleticFit.Forearm.rollFraction(0.5)
    let radius = CourtPoint3D(0.02575,0,0)
    let axis = CourtPoint3D(0,0,1)
    for angle: Float in [-1.4,-0.75,0,0.75,1.4] {
      let hand = simd_quatf(angle:angle,axis:axis).act(radius)
      let twist = simd_quatf(angle:angle*fraction,axis:axis).act(radius)
      let width = 2*simd_length(0.4*hand+0.6*twist)
      XCTAssertGreaterThan(width,0.050)
      XCTAssertLessThanOrEqual(width,0.05151)
    }
  }

  func testSaraWaistOverlapUsesConsistentOutwardNormals() {
    for p: CourtPoint3D in [[0,1.007,-0.1237],[0.142,1.012,-0.021],[0,1.026,0.082]] {
      let outward = simd_normalize(CourtPoint3D(p.x,0,p.z+0.021))
      let n = SaraAthleticFit.shirtNormal(at:p,original:-outward)
      XCTAssertGreaterThan(simd_dot(n,outward),0.97)
      XCTAssertEqual(n,SaraAthleticFit.shirtNormal(at:p,original:outward))
    }
  }

  func testSaraWristCleanupPreservesConnectedForearm() {
    let points: [CourtPoint3D] = [[0.43,1.11,-0.12],[0.42,1.1,-0.11],[0.416,1.11,-0.128],
                                 [0.46,1.12,-0.11],[0.45,1.11,-0.125],[0.43,1.13,-0.11],
                                 [0.38,1.18,-0.07]]
    let triangles: [UInt32] = [0,1,2,3,4,5,5,4,6]
    XCTAssertEqual(SaraAthleticFit.wristIslands(points:points,triangles:triangles),[0,1,2])
  }

  func testSaraCuffRollsInAtBothEdgesAndRetainsWidthDuringTwist() {
    let wrist = CourtPoint3D(0.4834,1.0724,-0.1887)
    let arm = SaraAthleticFit.Forearm(elbow:[0.3526,1.2201,-0.0279],wrist:wrist)
    let radial = simd_normalize(simd_cross(arm.axis,[0,0,1]))
    for angle: Float in [-1.1,0,1.2] {
      let rotation = simd_quatf(angle:angle,axis:arm.axis)
      var previous: Float = 0
      for i in 0...4 {
        let p = wrist+arm.axis*(0.044+Float(i)*0.01025)+radial*0.024
        let delta = rotation.act(arm.cuff(p)-wrist)
        let distance = simd_dot(delta,arm.axis)
        let radius = simd_length(delta-arm.axis*distance)
        XCTAssertGreaterThan(distance,previous)
        previous = distance
        if i == 0 || i == 4 { XCTAssertLessThan(radius,0.019) }
        else { XCTAssertTrue((0.028...0.033).contains(radius)) }
      }
      XCTAssertEqual(previous,0.076,accuracy:0.00001)
    }
    XCTAssertEqual(arm.fitted(wrist),wrist)
  }

  func testSaraFingerOffsetsFollowLocalBonesWithoutMovingJoints() {
    let names = ["handL","digit21L","digit22L","digit23L","digit11R"]
    let p: [CourtPoint3D] = [[-0.5,1,-0.2],[0,0,-0.06],[0,0,-0.035],[0,0,-0.02],.zero]
    let digits = SaraAthleticFit.digits(joints:names,translations:p)
    XCTAssertEqual(digits.count,3)
    guard let tip = digits[3] else { return XCTFail("Missing index fingertip") }
    XCTAssertEqual(tip.base,p[0]+p[1]+p[2]+p[3])
    XCTAssertEqual(tip.offset(tip.base),.zero)
    XCTAssertGreaterThan(tip.offset(tip.base+[0.007,0,0]).x,0)
    XCTAssertLessThan(tip.offset(tip.base+tip.bone+[0.007,0,0]).x,0)
    XCTAssertTrue(SaraAthleticFit.digits(joints:names,translations:[]).isEmpty)
  }

  func testSaraFingerBonesClearTheGripBetweenKnuckles() {
    for digit in 2...5 {
      var start: Float = 0.039
      for (index,chord) in [Float(0.034),0.024,0.022].enumerated() {
        let end = SaraAthleticFit.gripRadius(from:start,chordSquared:chord*chord,digit:digit,segment:index+1)
        let along = (start*start+chord*chord-end*end)/(2*chord)
        let minimum = sqrt(max(0,start*start-along*along))
        XCTAssertGreaterThan(minimum,0.027)
        XCTAssertLessThan(end,0.036)
        start = end
      }
    }
  }

  func testSaraInterviewFingersClearTheMicrophoneAndBottomBand() {
    typealias Mic = SaraAthleticFit.Microphone
    // CourtSara knuckles in the grip frame, in millimetres.
    let rows: [[Float]] = [[32.96,5.39,26.44,23.61], [39.50,-20.75,35.00,28.73],
                           [39.30,-41.16,30.72,25.76], [32.98,-61.52,22.10,16.24]]
    let scale = AthleteModel.sara.avatar.scale
    var previous: Float = 1
    for (i,row) in rows.enumerated() {
      var radius = row[0]/1000, height = row[1]/1000
      for segment in 1...3 {
        let length = row[min(segment+1,3)]/1000
        let slide = Mic.slide(digit:i+2,segment:segment,height:height)
        height += slide
        let square = length*length-slide*slide
        let end = SaraAthleticFit.gripRadius(from:radius,chordSquared:square,
          digit:i+2,segment:segment,handleRadius:Mic.radius/scale)
        let chord = sqrt(square)
        XCTAssertGreaterThan(chord,abs(end-radius))
        XCTAssertLessThan(chord,end+radius)
        let along = max(0,min(chord,(radius*radius+square-end*end)/(2*chord)))
        let clearance = sqrt(max(0,radius*radius-along*along))
        XCTAssertGreaterThan(clearance,Mic.radius/scale+0.009)
        XCTAssertGreaterThan((height-0.009)*scale,-Mic.extensionBelowGrip-0.053)
        radius = end
      }
      XCTAssertGreaterThan(previous-height,0.017)
      previous = height
    }
  }

  func testSaraLobbyDressHasRoomAcrossChestAndInsideSleeves() {
    let fit = CourtGarmentFit.saraLobbyDrape
    for p: CourtPoint3D in [[0,1.35,-0.14],[0.12,1.314,-0.117],[0.195,1.37,-0.067]] {
      let q = fit(p)
      XCTAssertLessThan(q.z,p.z-0.002)
      XCTAssertLessThan(simd_distance(q,p),0.011)
      XCTAssertEqual(fit([-p.x,p.y,p.z]),[-q.x,q.y,q.z])
    }
    for p: CourtPoint3D in [[0.102,1.48,-0.05],[0.204,1.336,-0.029],
                            [0.242,1.362,-0.081],[0.125,1.14,-0.1],[0.15,0.89,0]] {
      XCTAssertEqual(fit(p),p)
    }
  }

  func testSaraSleeveBlendsAcrossUVSplitWithoutLockingChestOrMovingCuff() {
    let seam = CourtPoint3D(0.133,1.357,-0.104)
    let points: [CourtPoint3D] = [[0.055,1.36,-0.14],seam,[0.134,1.34,-0.101],
                                  seam,[0.164,1.396,-0.087],[0.204,1.336,-0.029]]
    // Imported influence order here is chest, clavicle, deltoid, arm.
    let original: [SIMD4<Float>] = [[1,0,0,0],[0.49,0,0.07,0.44],[0.6,0,0.05,0.35],
                                    [0.49,0,0.07,0.44],[0.22,0.05,0.49,0.24],[0,0,0,1]]
    func fit(_ points: [CourtPoint3D], court: Bool) -> [SIMD4<Float>] {
      CourtGarmentFit.saraSleeveWeights(points,triangles:[0,1,2,3,4,2,2,4,5],original:original,onCourt:court)
    }
    let lobby = fit(points,court:false), court = fit(points,court:true)
    XCTAssertLessThan(court[1].x,lobby[1].x)
    XCTAssertGreaterThan(court[1].z+court[1].w,lobby[1].z+lobby[1].w)
    XCTAssertEqual(court,fit(points.map { [-$0.x,$0.y,$0.z] },court:true))
    for result in [lobby,court] {
      XCTAssertEqual(result[0],original[0])
      XCTAssertEqual(result[1],result[3])
      XCTAssertEqual(result[5],original[5])
      XCTAssertGreaterThan(result[1].x,original[1].x)
      XCTAssertGreaterThan(result[1].z+result[1].w,0.08)
      for row in result {
        XCTAssertEqual(row.sum(),1,accuracy:0.00001)
        XCTAssertGreaterThanOrEqual(row.min(),0)
      }
    }
  }

  func testDressPanelsMeetAtWaistWithoutChangingLinerOrPleats() {
    let hip: Float = 0.9145
    func fit(_ p: CourtPoint3D) -> CourtPoint3D { CourtGarmentFit.dressWaist(p,hip:hip) }
    for p: CourtPoint3D in [[0.096,0.949,-0.024],[0.210,0.743,-0.021],[0.136,1.14,-0.03]] {
      XCTAssertEqual(fit(p),p)
    }
    for y: Float in [0.955,0.98,1.0,1.025] {
      let a = fit([0.145,y,-0.021])
      let b = fit([0.176,y,-0.021])
      XCTAssertEqual(a.y,y)
      XCTAssertGreaterThan(b.x,a.x)
      XCTAssertLessThan(b.x-a.x,0.003)
    }
  }

  func testAthleticSeparatesFitPreservesReachAndFillsTheKnee() {
    XCTAssertEqual(Set(AthleteModel.allCases.filter(\.usesAthleticSeparates)),[.mara,.tessa,.bea])
    // Bind measurements from the three tour models, in metres.
    let rigs: [CourtGarmentFit.AthleticSeparates] = [
      .init(shoulder:[0.188,1.430,-0.025],elbow:[0.376,1.220,-0.028],wrist:[0.505,1.072,-0.187],
            hip:[0.127,0.910,-0.020],knee:[0.150,0.504,-0.054],ankle:[0.184,0.090,-0.034]),
      .init(shoulder:[0.186,1.432,-0.025],elbow:[0.379,1.228,-0.028],wrist:[0.512,1.086,-0.192],
            hip:[0.124,0.940,-0.020],knee:[0.150,0.522,-0.054],ankle:[0.184,0.091,-0.034]),
      .init(shoulder:[0.182,1.430,-0.024],elbow:[0.365,1.219,-0.028],wrist:[0.492,1.071,-0.184],
            hip:[0.124,0.899,-0.020],knee:[0.150,0.498,-0.054],ankle:[0.184,0.089,-0.034])
    ]
    let mirror = CourtPoint3D(-1,1,1)
    for rig in rigs {
      for joint in [rig.shoulder,rig.elbow,rig.wrist] {
        XCTAssertLessThan(simd_distance(rig.arm(joint),joint),0.00001)
      }
      let center = (rig.shoulder+rig.elbow)*0.5
      let arm = center+CourtPoint3D(0,0,0.051)
      let radius = simd_distance(rig.arm(arm),center)
      XCTAssertTrue((0.045...0.054).contains(radius))
      XCTAssertEqual(rig.arm(arm*mirror),rig.arm(arm)*mirror)
      for y: Float in [0,0.075,0.105] {
        let outer = rig.knee+CourtPoint3D(0.053,y,0)
        XCTAssertGreaterThan(rig.leg(outer).x,outer.x+0.004)
        XCTAssertEqual(rig.leg(outer*mirror),rig.leg(outer)*mirror)
      }
      for point in [rig.ankle,rig.hip,rig.knee+[0.05,0.296,0]] { XCTAssertEqual(rig.leg(point),point) }
      XCTAssertEqual(rig.hem([0.16,0.955,0],skort:true),[0.16,0.955,0])
      XCTAssertGreaterThan(rig.hem([0.18,0.73,0],skort:true).x,0.187)
    }

    // Inner and outer edges sampled from the fitted meshes in millimetres,
    // every 20 mm from 100 mm above the knee through the garment opening.
    let edges: [[(Float,Float)]] = [
      [(70.5,181.6),(66.8,184.6),(63.2,190.4),(60.0,197.4),(57.8,205.5),(56.5,209.5)],
      [(72.1,180.8),(68.4,182.4),(64.2,187.2),(60.2,192.4),(56.6,198.0),(53.8,200.7)],
      [(72.1,180.5),(68.1,183.6),(64.1,188.9),(60.2,195.7),(57.7,203.2),(56.8,206.0)]
    ]
    for (rig,rows) in zip(rigs,edges) {
      var lastWidth: Float = 0
      var lastInner: Float = 0.1
      for (i,row) in rows.enumerated() {
        let y = rig.knee.y+0.100+Float(i)*0.020
        let inner = CourtPoint3D(row.0/1000,y,-0.04)
        let outer = CourtPoint3D(row.1/1000,y,-0.04)
        let edge = rig.leg(inner), width = rig.leg(outer).x-edge.x
        XCTAssertGreaterThan(width,lastWidth+0.001)
        XCTAssertLessThan(edge.x,lastInner)
        XCTAssertEqual(rig.leg(inner*mirror),edge*mirror)
        XCTAssertEqual(edge.y,y)
        lastWidth = width
        lastInner = edge.x
      }
      XCTAssertTrue((0.158...0.173).contains(lastWidth))
      let centre = CourtPoint3D(0,rig.knee.y+0.19,-0.12)
      XCTAssertEqual(rig.hem(centre,skort:true).x,0)
      XCTAssertEqual(rig.hem(centre,skort:false).x,0)
    }
  }

  func testAthleticShirtSmoothsAlternatingFoldsAndKeepsTheNeckline() {
    for model in [AthleteModel.mara,.tessa,.bea] {
      let hip: Float = model == .tessa ? 0.940 : 0.910
      func fit(_ p: CourtPoint3D) -> CourtPoint3D {
        CourtGarmentFit.womensShirt(p,hip:hip,athlete:model)
      }
      let neck = CourtPoint3D(0.08,1.43,-0.08)
      XCTAssertEqual(fit(neck),neck)
      for y: Float in [1.08,1.14,1.20,1.24] {
        let a = fit([0,y,-0.110]), b = fit([0,y,-0.145])
        XCTAssertLessThan(abs(a.z-b.z),0.003)
        let n = CourtGarmentFit.womensShirtNormal(at:a,original:[0,0.4,-0.9],hip:hip)
        let m = CourtGarmentFit.womensShirtNormal(at:b,original:[0,-0.4,-0.9],hip:hip)
        XCTAssertGreaterThan(simd_dot(n,m),0.99)
        XCTAssertLessThan(n.z,-0.88)
      }
    }
  }

  func testWomensShirtContinuesOverTheWaistWithoutFoldingBack() {
    for model in AthleteModel.allCases where model.isWoman && model != .sara {
      let hip: Float = 0.93
      let cut: Float = model == .tessa ? 0.093 : 0.081
      for step in 0..<64 {
        let a = 2*Float.pi*Float(step)/64
        func shirt(_ h: Float) -> CourtPoint3D {
          CourtGarmentFit.womensShirt([0.138*cos(a),hip+h,-0.026-0.090*sin(a)],hip:hip,athlete:model)
        }
        let hem = shirt(cut)
        XCTAssertTrue((0.030...0.046).contains(hem.y-hip),model.rawValue)
        let x = hem.x/0.178, z = (hem.z+0.026)/0.116
        XCTAssertGreaterThan(x*x+z*z,1,model.rawValue)
        var last = hem
        for row in 1...32 {
          let p = shirt(cut+Float(row)*0.005)
          XCTAssertGreaterThan(p.y,last.y)
          XCTAssertLessThan(p.y-last.y,0.010)
          last = p
        }
      }
    }
  }

  func testMensHemFollowsTheHipAndClearsTheWaistband() {
    // Sample the full turned edge on the standard tour rigs. Raúl has
    // separate, stitched-in piping and an independent bind pose.
    let hips: [AthleteModel:Float] = [.man:0.9909,.ilan:0.9724,.nico:0.9559,.emil:0.9837,
      .anton:0.9899,.luca:0.9404,.finn:0.9971,.remy:0.9394,.tomas:0.9827,.ellis:0.9456,.midnightBlue:0.9724]
    XCTAssertEqual(Set(hips.keys),Set(AthleteModel.allCases.filter { !$0.isWoman && $0 != .raul }))
    for (model,hip) in hips {
      let fit = CourtGarmentFit.MensDrape(athlete:model,hip:hip)
      for step in 0...96 {
        let a = 2*Float.pi*Float(step)/96
        let hem = fit.lower(a,rise:0)
        let shirt = fit.lower(a,rise:0.15)
        XCTAssertTrue((0.025...0.065).contains(hem.y-hip),model.rawValue)
        let x = hem.x/(0.179*fit.waistScale)
        let z = (hem.z+0.024)/(0.122*fit.waistScale)
        XCTAssertGreaterThan(x*x+z*z,1.04,model.rawValue)
        XCTAssertGreaterThan(hem.x*hem.x+hem.z*hem.z,shirt.x*shirt.x+shirt.z*shirt.z,model.rawValue)
      }
      let start = fit.lower(0,rise:0)
      let end = fit.lower(2 * .pi,rise:0)
      XCTAssertLessThan(((start-end)*(start-end)).sum(),1e-10)
    }
  }

  func testWomensPleatsReleaseBelowTheWaistAndKeepTheHemClosed() {
    for model in AthleteModel.allCases where model.isWoman {
      let dress = model == .sara
      for hip: Float in [0.899,0.9145,0.962] {
        let waist = CourtPoint3D(0.149,hip+0.119,-0.026)
        XCTAssertEqual(CourtGarmentFit.skirtDrape(waist,hip:hip,dress:dress),waist)
        XCTAssertEqual(CourtGarmentFit.gatheredTop(waist,hip:hip),waist)
        let center: Float = dress ? -0.021 : -0.026
        func ring(_ a: Float,_ drop: Float) -> CourtPoint3D {
          let p = CourtPoint3D(0.204*cos(a),hip-drop,center-0.14*sin(a))
          return CourtGarmentFit.skirtDrape(p,hip:hip,dress:dress)
        }
        for step in 0...96 {
          let a = 2*Float.pi*Float(step)/96
          let edge = ring(a,0.216), seat = ring(a,0.071)
          let dx = edge.x-seat.x, dz = edge.z-seat.z
          XCTAssertGreaterThan(dx*cos(a)-dz*sin(a),0.003,model.rawValue)
          XCTAssertTrue((0.211...0.225).contains(hip-edge.y))
        }
        let seam = ring(0,0.216)-ring(2 * .pi,0.216)
        XCTAssertLessThan((seam*seam).sum(),1e-10)
      }
    }
  }

  func testWomensDrapeLeavesSaraAccessoriesAndTuckedRowsInPlace() {
    let hip: Float = 0.9145
    for p: CourtPoint3D in [[0.19,0.12,0.16],[0.14,0.59,-0.089],[0.085,0.8,-0.032]] {
      XCTAssertEqual(CourtGarmentFit.skirtDrape(p,hip:hip,dress:true),p)
    }
    for h: Float in [0.081,0.10,0.305,0.40] {
      let p = CourtPoint3D(0,hip+h,-0.132)
      XCTAssertEqual(CourtGarmentFit.gatheredTop(p,hip:hip),p)
    }
    let jersey = CourtPoint3D(0.14,hip+0.15,-0.026)
    let draped = CourtGarmentFit.gatheredTop(jersey,hip:hip)
    XCTAssertGreaterThan(draped.x,jersey.x)
    XCTAssertLessThan(draped.x-jersey.x,0.010)
  }

  func testTessaHasStraightShortsWithoutChangingOtherWomensCuts() {
    let hip: Float = 0.940
    let seat = CourtPoint3D(0.220,hip-0.051,-0.031)
    let cuff = CourtPoint3D(0.230,hip-0.239,-0.031)
    let fitted = CourtGarmentFit.tourShorts(seat,hip:hip,athlete:.tessa)
    let hem = CourtGarmentFit.tourShorts(cuff,hip:hip,athlete:.tessa)
    XCTAssertTrue((0.201...0.208).contains(fitted.x))
    XCTAssertLessThan(abs(hem.x-fitted.x),0.012)
    XCTAssertGreaterThan(hem.x,0.202)
    for athlete in AthleteModel.allCases where athlete.isWoman && athlete != .tessa {
      XCTAssertEqual(CourtGarmentFit.tourShorts(seat,hip:hip,athlete:athlete),
                     CourtGarmentFit.tourShorts(seat,hip:hip,athlete:.woman))
    }
  }

  func testMensProfilesTaperTowardTheSameWaistband() {
    XCTAssertEqual(AthleteModel.man.heightCM,196)
    let hip: Float = 0.97
    for athlete in AthleteModel.allCases where !athlete.isWoman && athlete != .raul {
      let top = CourtGarmentFit.tourTop([0.184,hip+0.112,-0.018],hip:hip,athlete:athlete)
      let waist = CourtGarmentFit.tourShorts([0.210,hip+0.112,-0.018],hip:hip,athlete:athlete)
      XCTAssertTrue((0.003...0.014).contains(waist.x-top.x),athlete.rawValue)
      let front = CourtGarmentFit.tourTop([0,1.34,-0.154],hip:hip,athlete:athlete)
      let flank = CourtGarmentFit.tourTop([0.13,1.34,-0.158],hip:hip,athlete:athlete)
      XCTAssertGreaterThan(flank.z-front.z,0.01,athlete.rawValue)
      XCTAssertLessThan(-front.z,0.132)
    }
    let theo = CourtGarmentFit.tourTop([0.19,1.34,-0.102],hip:hip,athlete:.man)
    let nico = CourtGarmentFit.tourTop([0.19,1.34,-0.102],hip:hip,athlete:.nico)
    XCTAssertLessThan(theo.x,nico.x-0.01)
  }

  func testLucaHasALeanFrameAndTheFourTourBuildsAreDistinct() {
    let players: [AthleteModel] = [.finn,.ellis,.remy,.tomas]
    XCTAssertEqual(Set(players.map(\.heightCM)).count,4)
    XCTAssertEqual(Set(players.map { CourtGarmentFit.MensCut($0).width }).count,4)
    let hip: Float = 0.96
    let thigh = CourtPoint3D(0.20,0.77,-0.06)
    let luca = CourtGarmentFit.MensCut(.luca)
    for athlete in AthleteModel.allCases where !athlete.isWoman && athlete != .raul && athlete != .luca {
      let other = CourtGarmentFit.MensCut(athlete)
      XCTAssertLessThan(luca.waist,other.waist)
      XCTAssertLessThan(luca.width,other.width)
      XCTAssertLessThan(CourtGarmentFit.leanLeg(thigh,hip:hip,athlete:.luca).x,
                        CourtGarmentFit.leanLeg(thigh,hip:hip,athlete:athlete).x)
    }
    let ankle = CourtPoint3D(0.12,0.19,0)
    XCTAssertEqual(CourtGarmentFit.leanLeg(ankle,hip:hip,athlete:.luca),ankle)
  }

  func testRaulElbowsRoundOffWithoutChangingSleevesOrWrists() {
    for side: Float in [-1,1] {
      var previous: Float?
      for i in -4...3 {
        let h = Float(i)*0.01
        let x: Float = side < 0 ? -0.254+0.23*h : 0.245-0.16*h
        let center = CourtPoint3D(x,1.25+h,0.004-0.09*h+0.55*h*h)
        let outer = CourtGarmentFit.raulArm(center+[side*0.054,0,0])
        let front = CourtGarmentFit.raulArm(center+[0,0,0.046])
        let inner = CourtGarmentFit.raulArm(center-[side*0.035,0,0])
        let radius = simd_distance(outer,center)
        XCTAssertEqual(outer.y,center.y)
        XCTAssertEqual(radius,simd_distance(front,center),accuracy:0.0001)
        XCTAssertEqual(radius,simd_distance(inner,center),accuracy:0.0001)
        XCTAssertTrue((0.039...0.044).contains(radius/(side < 0 ? 1.18 : 1)))
        if let previous { XCTAssertLessThan(abs(radius-previous),0.001) }
        previous = radius
      }
      for p: CourtPoint3D in [[side*0.24,1.35,0.04],[side*0.29,1.055,0.035]] {
        XCTAssertEqual(CourtGarmentFit.raulArm(p),CourtGarmentFit.raulRightArm(p))
      }
    }
  }

  func testRaulForearmsTaperGraduallyIntoTheWristbands() {
    for right in [true,false] {
      let rim: Float = right ? 1.095 : 1.109
      let wristX: Float = right ? -0.306 : 0.282
      let startX: Float = right ? -0.290 : 0.271
      var previous: Float?
      for i in 0...12 {
        let t = Float(i)/12
        let y = 1.198+(rim-1.198)*t
        let center = CourtPoint3D(startX+(wristX-startX)*t,y,0.014+0.010*t)
        let a = CourtGarmentFit.raulArm(center+[0.04,0,0])
        let b = CourtGarmentFit.raulArm(center-[0.04,0,0])
        let radius = (a.x-b.x)*0.5
        XCTAssertEqual(a.y,y)
        if let previous {
          XCTAssertLessThanOrEqual(radius,previous+0.0001)
          XCTAssertLessThan(previous-radius,0.0021)
        }
        if i == 6 { XCTAssertGreaterThan(radius,right ? 0.040 : 0.037) }
        if i == 12 {
          XCTAssertEqual((a.x+b.x)*0.5,wristX,accuracy:0.001)
          XCTAssertTrue((0.033...0.035).contains(radius))
          let covered = center-[0,0.012,0]
          let skin = CourtGarmentFit.raulArm(covered+[0.034,0,0])
          XCTAssertLessThan(simd_distance(skin,covered),0.032)
        }
        previous = radius
      }
    }
  }

  func testRaulWidensOnlyHisRightArmAndSleeveWithoutMovingTheGrip() {
    for y: Float in [1.15,1.20,1.25,1.30,1.35] {
      let a = CourtPoint3D(-0.30,y,-0.04), b = CourtPoint3D(-0.22,y,0.04)
      let section = CourtGarmentFit.raulRightArm(b)-CourtGarmentFit.raulRightArm(a)
      XCTAssertEqual(section.x,1.18*(b.x-a.x),accuracy:0.000001)
      XCTAssertEqual(section.z,1.18*(b.z-a.z),accuracy:0.000001)
      XCTAssertEqual(CourtGarmentFit.raulRightArm(a).y,y)
    }
    let cuff = CourtPoint3D(-0.29,1.335,0.02)
    XCTAssertEqual(CourtGarmentFit.raulRightArm(cuff,sleeve:true),CourtGarmentFit.raulRightArm(cuff))
    XCTAssertLessThan(CourtGarmentFit.raulRightArm(cuff).x,cuff.x)
    let seam = CourtPoint3D(-0.20,1.34,0.07)
    XCTAssertEqual(CourtGarmentFit.raulRightArm(seam,sleeve:true),seam)
    for p: CourtPoint3D in [[0.26,1.29,0.04],[-0.29,1.46,0],[-0.34,1.106,0.038],[-0.31,1.03,0.04]] {
      XCTAssertEqual(CourtGarmentFit.raulRightArm(p),p)
      XCTAssertEqual(CourtGarmentFit.raulRightArm(p,sleeve:true),p)
    }
  }

  func testMensBicepsFillEachSleeveAndStayJoinedAtTheElbow() {
    // Sample the narrow cuff ring and the earliest shared forearm edge.
    for player in AthleteModel.allCases where !player.isWoman && player != .raul {
      let cut = CourtGarmentFit.MensCut(player)
      for sign: Float in [-1,1] {
        let socket = CourtPoint3D(sign*0.205699,1.440103,-0.019755)
        let elbow = CourtPoint3D(sign*0.378596,1.249187,-0.016070)
        let axis = simd_normalize(elbow-socket)
        func fit(_ p: CourtPoint3D, sleeve: Bool) -> CourtPoint3D {
          CourtGarmentFit.mensBiceps(p,fitted:p,shortSleeve:sleeve,socket:socket,elbow:elbow,cut:cut)
        }
        let inner = CourtPoint3D(sign*0.277475,1.326286,-0.020270)
        let outer = CourtPoint3D(sign*0.303692,1.365712,-0.017569)
        for point in [inner,outer] {
          let q = fit(point,sleeve:true)
          let along = simd_dot(q-socket,axis)
          let radius = simd_length(q-socket-axis*along)
          XCTAssertLessThan(along,0.111,player.rawValue)
          XCTAssertTrue((0.70...0.80).contains(radius/(0.067*cut.sleeveScale)),player.rawValue)
        }
        let seam = socket+axis*0.163+CourtPoint3D(0,0,-0.040)
        XCTAssertEqual(fit(seam,sleeve:true),fit(seam,sleeve:false),player.rawValue)
        XCTAssertEqual(fit(elbow,sleeve:false),elbow)
        XCTAssertEqual(fit(inner,sleeve:false),inner)
      }
    }
  }

  func testWomensBicepsFollowTheBareArmInsideTheCuff() {
    // Matching points from Etta's short-sleeve and sleeveless panels.
    for sign: Float in [-1,1] {
      let socket = CourtPoint3D(sign*0.163,1.433,-0.023)
      let elbow = CourtPoint3D(sign*0.359,1.227,-0.028)
      let axis = simd_normalize(elbow-socket)
      let outer = simd_normalize(CourtPoint3D(-axis.y*sign,axis.x*sign,0))
      let p = CourtPoint3D(sign*0.246043,1.358883,-0.017522)
      let exposed = CourtPoint3D(sign*0.257465,1.366007,-0.015117)
      let q = CourtGarmentFit.womensBiceps(p,exposed:exposed,socket:socket,elbow:elbow)
      XCTAssertLessThan(simd_dot(q-p,axis),-0.008)
      XCTAssertGreaterThan(simd_dot(q-p,outer),0.007)
      XCTAssertGreaterThan(simd_dot(exposed-q,outer),0.002)
      XCTAssertEqual(CourtGarmentFit.womensBiceps(elbow,exposed:elbow,socket:socket,elbow:elbow),elbow)
      XCTAssertEqual(CourtGarmentFit.womensBiceps(p,exposed:-p,socket:socket,elbow:elbow),p)
    }
  }

  func testShoulderTaperDoesNotPinchAtTheBicepsOrMoveTheInnerSeam() {
    for player in AthleteModel.allCases where !player.isWoman && player != .raul {
      let cut = CourtGarmentFit.MensCut(player)
      for sign: Float in [-1,1] {
        let socket = CourtPoint3D(sign*0.18,1.44,-0.017)
        let elbow = socket+CourtPoint3D(sign*0.18,-0.24,0)
        let outer = CourtPoint3D(sign*0.8,0.6,0)
        func shaped(_ p: CourtPoint3D) -> CourtPoint3D {
          CourtGarmentFit.shoulderSurface(p,fitted:p,socket:socket,elbow:elbow,cut:cut)
        }
        let high = socket+(elbow-socket)*0.20
        let low = socket+(elbow-socket)*0.34
        let cap = ((shaped(high+outer*0.068)-high)*outer).sum()
        let arm = ((shaped(low+outer*0.041)-low)*outer).sum()
        XCTAssertLessThan(abs(cap-arm),0.014,player.rawValue)
        XCTAssertEqual(shaped(high-outer*0.055),high-outer*0.055)
        XCTAssertEqual(shaped(elbow),elbow)
      }
    }
  }

  func testShoulderCapTapersWithoutMovingTheElbowOrArmAxis() {
    for player in [AthleteModel.ellis,.finn,.remy,.man,.luca,.tomas] {
      let cut = CourtGarmentFit.MensCut(player)
      for sign: Float in [-1,1] {
        let socket = CourtPoint3D(sign*0.19,1.42,-0.02)
        let elbow = CourtPoint3D(sign*0.36,1.19,-0.02)
        let p = socket+(elbow-socket)*0.11
        let edge = p+CourtPoint3D(0,0,-0.08)
        let q = CourtGarmentFit.upperArm(edge,socket:socket,elbow:elbow,cut:cut)
        XCTAssertGreaterThan(q.z-edge.z,0.007)
        XCTAssertLessThan(q.z-edge.z,0.018)
        XCTAssertEqual(CourtGarmentFit.upperArm(elbow,socket:socket,elbow:elbow,cut:cut),elbow)
        XCTAssertEqual(CourtGarmentFit.upperArm(socket,socket:socket,elbow:elbow,cut:cut),socket)
      }
    }
  }

  func testMensChestHasOneContinuousFrontAcrossShirtCuts() {
    for hip: Float in [0.94,0.96,0.997] {
      for y: Float in [1.335,1.37] {
        let center = CourtGarmentFit.tourTop([0,y,-0.149],hip:hip,athlete:.finn)
        for sign: Float in [-1,1] {
          let panel = CourtGarmentFit.tourTop([sign*0.10,y,-0.155],hip:hip,athlete:.finn)
          XCTAssertGreaterThan(panel.z,center.z)
          XCTAssertLessThan(abs(panel.x),0.10)
        }
        for p in [CourtPoint3D(0,y,0.105),[0.32,y,-0.10],[0,1.50,-0.11]] {
          XCTAssertEqual(CourtGarmentFit.tourTop(p,hip:hip,athlete:.finn),p)
        }
      }
    }
  }

  func testFinnDefaultTankAndShortsHaveOneWaistAndRoomAtTheCuff() {
    let hip: Float = 0.997
    let top = CourtGarmentFit.tourTop([0.184,hip+0.112,-0.018],hip:hip,athlete:.finn)
    let waist = CourtGarmentFit.tourShorts([0.209,hip+0.112,-0.018],hip:hip,athlete:.finn)
    XCTAssertGreaterThan(waist.x,top.x)
    XCTAssertLessThan(waist.x-top.x,0.014)
    for sign: Float in [-1,1] {
      let cuff = CourtGarmentFit.tourShorts([sign*0.232,hip-0.268,-0.030],hip:hip,athlete:.finn)
      XCTAssertTrue((0.213...0.220).contains(abs(cuff.x)))
      XCTAssertEqual(cuff.y,hip-0.246,accuracy:0.0001)
      let inside = CourtGarmentFit.tourShorts([sign*0.017,hip-0.268,-0.030],hip:hip,athlete:.finn)
      XCTAssertEqual(inside.x,sign*0.017)
    }
  }

  func testSkortsOverlapTuckedTopsAcrossAllWaistHeights() {
    let edges: [AthleteModel:Float] = [.sylvie:85,.mara:86,.faye:92,.lina:95,.bea:97,
      .woman:122,.zuri:117,.iconPlayer:118,.etta:118,.tessa:119]
    for (athlete,edge) in edges {
      let hip: Float = 0.93
      let band = CourtGarmentFit.skortWaist([0.127,hip+edge/1000,-0.026],hip:hip,athlete:athlete)
      let hem = CourtGarmentFit.tourTop([0.17,hip+(athlete == .tessa ? 0.093 : 0.081),-0.026],
                                       hip:hip,athlete:athlete)
      XCTAssertGreaterThan(band.y-hem.y,0.025,athlete.rawValue)
      XCTAssertGreaterThan(band.x-hem.x,0.01,athlete.rawValue)
      XCTAssertEqual(band.y,hip+0.119,accuracy:0.0001)
      // The back of the narrowest skorts originally sat only 26 mm
      // behind the origin, even before the legacy rear taper.
      let back = CourtGarmentFit.skortWaist([0,hip+edge/1000,0.015],hip:hip,athlete:athlete)
      let tail = CourtGarmentFit.tourTop([0,hip+0.081,0.029],hip:hip,athlete:athlete)
      XCTAssertGreaterThan(back.z-tail.z,0.012,athlete.rawValue)
    }
  }

  func testHipIncreasePreservesWaistAndKnees() {
    for hip: Float in [0.899,0.9145,0.962] {
      for x: Float in [-0.221,-0.18,0,0.18,0.221] {
        for h: Float in [-0.05,0] {
          let q = CourtGarmentFit.hipVolume([x,hip+h,-0.04],hip:hip)
          XCTAssertEqual(q.x,1.15*x,accuracy:0.00001)
          XCTAssertEqual(q.y,hip+h)
          XCTAssertEqual(q.z,-0.04)
        }
        for h: Float in [-0.37,0.119,0.20] {
          let p = CourtPoint3D(x,hip+h,-0.10)
          XCTAssertEqual(CourtGarmentFit.hipVolume(p,hip:hip),p)
        }
      }
    }
  }
}
