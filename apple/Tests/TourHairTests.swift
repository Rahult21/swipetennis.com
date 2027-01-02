import XCTest
import simd
@testable import TennisCore

final class TourHairTests: XCTestCase {
  typealias Point = SIMD3<Float>
  typealias UV = SIMD2<Float>

  private func chart(tail: Bool = false) -> ([Point],[UV]) {
    let columns = tail ? 28 : 96, rows = tail ? 19 : 22
    var points = [Point](), uv = [UV]()
    for r in 0...rows {
      let t = Float(r)/Float(rows)
      for c in 0..<columns {
        let u = Float(c)/Float(columns), a = u*2*Float.pi
        if tail {
          let center = Point(0.02*t,1.745-0.21*t,0.061+0.11*sin(t*1.8))
          points.append(center+Point(0.012*cos(a),0,0.012*sin(a)))
        } else {
          let b = t*(1.55-0.34*cos(a))
          points.append([0.09*sin(a)*sin(b),1.69+0.13*cos(b),-0.045-0.11*cos(a)*sin(b)])
        }
        uv.append([u,t])
      }
    }
    return (points,uv)
  }

  private func check(_ surface: TourHair.Surface) {
    XCTAssertFalse(surface.vertices.isEmpty)
    XCTAssertTrue(surface.indices.count.isMultiple(of:3))
    XCTAssertTrue(surface.indices.allSatisfy { Int($0) < surface.vertices.count })
    XCTAssertTrue(surface.vertices.allSatisfy {
      simd_length_squared($0.point).isFinite && abs(simd_length($0.normal)-1) < 0.001 &&
      (0...1).contains($0.weight) && (0...1).contains($0.uv.x) && (0...1).contains($0.uv.y)
    })
  }

  func testAllSharedCutsKeepTheirRootsAndCloseTheCrown() throws {
    let (points,uv) = chart()
    for model in AthleteModel.allCases {
      let hair = TourHair(model,points:points,uv:uv)
      if model == .sara || model == .raul {
        XCTAssertNil(hair)
        continue
      }
      let cut = try XCTUnwrap(hair)
      let base = cut.foundation()
      check(base)
      XCTAssertTrue(base.vertices.allSatisfy { $0.weight == 0 })
      for row in 0...22 {
        XCTAssertEqual(base.vertices[row*97].point,base.vertices[row*97+96].point)
      }
      let sweep = cut.sweep()
      if model == .luca || model == .zuri { XCTAssertTrue(sweep.vertices.isEmpty) }
      else {
        check(sweep)
        XCTAssertTrue(sweep.vertices.filter { $0.uv.y == 1 }.allSatisfy { $0.weight == 0 })
      }
    }
  }

  func testVertexOrderAndFlippedVDoNotChangeTheFit() throws {
    let (points,uv) = chart()
    let a = try XCTUnwrap(TourHair(.emil,points:points,uv:uv))
    let b = try XCTUnwrap(TourHair(.emil,points:points.reversed(),uv:uv.reversed().map { [$0.x,1-$0.y] }))
    XCTAssertEqual(a.foundation().vertices.map(\.point),b.foundation().vertices.map(\.point))
    check(a.nape())
    check(a.fringe())
    XCTAssertNil(TourHair(.emil,points:Array(points.dropLast()),uv:Array(uv.dropLast())))
    XCTAssertNil(a.pony(points:points,uv:[]))
  }

  func testPonyMovesFromTheTieToTheTipWithoutChangingGuides() throws {
    let (p,u) = chart(), (tail,uv) = chart(tail:true)
    let hair = try XCTUnwrap(TourHair(.faye,points:p,uv:u))
    let pony = try XCTUnwrap(hair.pony(points:tail,uv:uv))
    XCTAssertNil(hair.pony(points:Array(repeating:.zero,count:tail.count),uv:uv))
    check(pony)
    XCTAssertTrue(pony.vertices.allSatisfy { $0.bone == "tailTip" })
    XCTAssertTrue(pony.vertices.filter { $0.uv.y > 0.8 }.allSatisfy { $0.weight == 0 })
    XCTAssertTrue(pony.vertices.filter { $0.uv.y == 0 }.allSatisfy { $0.weight == 1 })
    let root = Point(0,1.745,0.061)
    for v in pony.vertices where v.uv.y == 1 {
      XCTAssertLessThan(simd_distance(root,v.point),0.022)
    }
  }

  func testMaraCurlsStayAttachedAtBandAndTie() throws {
    let (p,u) = chart(), (tail,uv) = chart(tail:true)
    let hair = try XCTUnwrap(TourHair(.mara,points:p,uv:u))
    let sweep = hair.sweep()
    check(sweep)
    XCTAssertTrue(sweep.vertices.filter { $0.uv.y == 1 }.allSatisfy { $0.weight == 0 })
    let pony = try XCTUnwrap(hair.pony(points:tail,uv:uv))
    check(pony)
    for root in pony.vertices where root.uv.y == 1 {
      XCTAssertEqual(root.weight,0)
      XCTAssertLessThan(simd_distance(root.point,[0,1.745,0.061]),0.022)
    }
    XCTAssertTrue(pony.vertices.filter { $0.uv.y == 0 }.allSatisfy { $0.weight == 1 })
  }

  func testEllipticalBandOnlyTucksHairNearTheFabric() throws {
    let strip: [Point] = (0..<48).map { i in
      let a = Float(i)*2*Float.pi/48
      return [0.093*sin(a),1.704,-0.045-0.12*cos(a)]
    }
    let band = try XCTUnwrap(TourHair.Band(strip))
    XCTAssertLessThan(band.tuck([0.101,1.71,-0.045]).x,0.092)
    let crown = Point(0.09,1.79,-0.045)
    XCTAssertEqual(band.tuck(crown),crown)
    XCTAssertNil(TourHair.Band([]))
  }
}

extension TourHairTests {
  func testCurlDetailUsesParentGuidesAndLeavesOtherCutsIntact() throws {
    let (p,u) = chart(), (tail,uv) = chart(tail:true)
    for model in [AthleteModel.mara,.nico,.bea,.tessa,.luca,.remy] {
      let style = try XCTUnwrap(TourHair(model,points:p,uv:u))
      let original = try XCTUnwrap(TourHair(model,points:p,uv:u,stock:false))
      let sweep = style.sweep(), base = original.sweep()
      let count = model == .mara ? 58 : model == .nico ? 46 : 0
      if count == 0 {
        XCTAssertEqual(base.vertices.map(\.point),sweep.vertices.map(\.point))
        XCTAssertEqual(base.indices,sweep.indices)
        continue
      }
      XCTAssertEqual(style.foundation().vertices.map(\.point),original.foundation().vertices.map(\.point))
      XCTAssertEqual(sweep.vertices.map(\.point),style.sweep().vertices.map(\.point))
      let hairs = model == .mara ? 290 : 322
      let layout = CurlDynamics.Layout(model)
      XCTAssertEqual(Set(sweep.sections.map(\.guide)),Set(0..<layout.crown))
      // Two ridges, individual strips and round, tapered loops per parent.
      let loopIndices = 16*5*6
      XCTAssertEqual(sweep.indices.count-base.indices.count,(count*8+hairs)*12*6+count*3*loopIndices)
      XCTAssertEqual(Set(sweep.vertices.map(\.bone)),Set(base.vertices.map(\.bone)))
      let stride = 7*29+13*(10+2*hairs/count)+3*17*6
      XCTAssertEqual(sweep.vertices.count,count*stride)
      for k in 0..<count {
        let start = k*stride
        XCTAssertEqual(sweep.sections[k].range,start..<(start+stride))
        let firstLoop = start+stride-3*17*6
        for index in (start+7*29)..<(start+stride) {
          let v = sweep.vertices[index]
          let t = (1-v.uv.y)*28, r = min(27,Int(t))
          let a = sweep.vertices[start+7*r+3], b = sweep.vertices[start+7*r+10]
          XCTAssertEqual(v.bone,a.bone)
          XCTAssertEqual(v.weight,a.weight+(b.weight-a.weight)*(t-Float(r)),accuracy:0.000001)
          let axis = a.point+(b.point-a.point)*(t-Float(r))
          XCTAssertLessThan(simd_distance(v.point,axis),index >= firstLoop ? 0.025 : 0.020)
          if index >= firstLoop {
            let row = (index-firstLoop)/6%17
            if row == 0 || row == 16 {
              XCTAssertLessThan(simd_distance(v.point,axis),0.007)
            }
          }
        }
      }
      if model == .mara {
        let pony = try XCTUnwrap(style.pony(points:tail,uv:uv))
        let old = try XCTUnwrap(original.pony(points:tail,uv:uv))
        XCTAssertEqual(pony.indices.count-old.indices.count,(15*8+90)*12*6+15*2*loopIndices)
        XCTAssertEqual(pony.sections.map(\.guide),Array(layout.crown..<layout.count))
        XCTAssertEqual(pony.vertices.filter { $0.uv.y == 1 }.map(\.point),
                       old.vertices.filter { $0.uv.y == 1 }.map(\.point))
        XCTAssertTrue(pony.vertices.allSatisfy { $0.bone == "tailTip" && (0...1).contains($0.weight) })
      }
    }
  }
}

extension TourHairTests {
  func testCurlInertiaSettlesAndResetsAcrossCuts() {
    for model in [AthleteModel.mara,.nico] {
      let count = model == .mara ? 31 : 23
      var curls = CurlDynamics()
      var pose = AthletePose.lockerBase(for:model)
      pose.sampleTime = 0
      let still = [Point](repeating:.zero,count:count)
      XCTAssertEqual(curls.sample(model:model,pose:pose,reduced:false),still)
      pose.sampleTime = 0.05
      pose.hairSway = [0.29,-0.08]
      let bent = curls.sample(model:model,pose:pose,reduced:false)
      XCTAssertEqual(Set(bent).count,count)
      XCTAssertEqual(curls.sample(model:model,pose:pose,reduced:false),bent)
      pose.hairSway = .zero
      pose.sampleTime = 0.1
      let released = curls.sample(model:model,pose:pose,reduced:false)
      XCTAssertNotEqual(released,bent)
      XCTAssertNotEqual(released,still)
      var settled = released
      for i in 3...82 {
        pose.sampleTime = Double(i)*0.05
        settled = curls.sample(model:model,pose:pose,reduced:false)
        XCTAssertTrue(settled.allSatisfy { simd_length($0) < 0.02201 })
      }
      XCTAssertTrue(settled.allSatisfy { simd_length($0) < 0.00001 })
      pose.sampleTime = 0.1
      pose.hairSway = [0.28,0.09]
      XCTAssertEqual(curls.sample(model:model,pose:pose,reduced:false),still)
      pose.sampleTime = 3
      XCTAssertEqual(curls.sample(model:model,pose:pose,reduced:false),still)
      XCTAssertTrue(curls.sample(model:model,pose:pose,reduced:true).isEmpty)
      XCTAssertTrue(curls.sample(model:.sara,pose:pose,reduced:false).isEmpty)
      XCTAssertTrue(curls.sample(model:.raul,pose:pose,reduced:false).isEmpty)
    }
  }

  func testCurlPlaybackIsIndependentOfPlaybackOrder() {
    var a = AthletePose.lockerBase(for:.mara)
    a.curlOffsets = [Point(0.005,0,0),Point(0,0.01,0)]
    var b = a
    b.curlOffsets = [.zero,.zero]
    let middle = a.curlOffsets.map { $0*0.5 }
    XCTAssertEqual(a.blended(to:b,by:0.5).curlOffsets,middle)
    XCTAssertEqual(b.blended(to:a,by:0.5).curlOffsets,middle)
    XCTAssertEqual(a.reflectedForLeftHand(across:0).curlOffsets,[Point(-0.005,0,0),Point(0,0.01,0)])
  }
}

#if DEBUG
extension TourHairTests {
  func testMatchRecordsIndependentLocksAtBothEnds() throws {
    for model in [AthleteModel.mara,.nico] {
      let pair = RaulBaseline.Pair(player:model)
      let near = try XCTUnwrap(RaulBaseline(.forehand,pair:pair))
      let far = try XCTUnwrap(RaulBaseline.opponentServe(pair:pair))
      for offsets in [near.frames[near.contact].near.curlOffsets,far.recording.frames[far.contact].far.curlOffsets] {
        XCTAssertEqual(Set(offsets).count,CurlDynamics.Layout(model).count,model.rawValue)
        XCTAssertTrue(offsets.allSatisfy { simd_length($0) <= 0.02201 })
      }
    }
  }
}
#endif
