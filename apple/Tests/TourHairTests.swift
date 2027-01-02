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
  func testNicoReducesOnlyTheCrestAndPreservesTheRootFit() throws {
    let (points,uv) = chart()
    let vertex = TourHair.Vertex([0.116,1.850,-0.192],[0,1,0],0.45,0.7,"groomCrownR",0.26)
    let nico = try XCTUnwrap(TourHair(.nico,points:points,uv:uv))
    let fit = nico.fittedCrest(vertex)
    XCTAssertEqual(fit.point.y,1.811,accuracy:0.00001)
    XCTAssertEqual(fit.point.x,0.110,accuracy:0.00001)
    XCTAssertEqual(fit.point.z,-0.186,accuracy:0.00001)
    XCTAssertEqual(fit.bone,vertex.bone)
    XCTAssertEqual(fit.weight,vertex.weight)
    XCTAssertEqual(fit.uv,vertex.uv)
    let root = TourHair.Vertex([-0.1,1.720,0.06],[0,1,0],0,1)
    XCTAssertEqual(nico.fittedCrest(root).point,root.point)
    for (model,stock) in [(AthleteModel.mara,true),(.nico,false)] {
      let style = try XCTUnwrap(TourHair(model,points:points,uv:uv,stock:stock))
      XCTAssertEqual(style.fittedCrest(vertex).point,vertex.point)
    }
    check(nico.fringe())
  }

  func testWavesStayOnTheirGuidesAndLeaveOtherCutsIntact() throws {
    let (p,u) = chart()
    for model in [AthleteModel.mara,.nico,.bea,.tessa,.luca,.remy] {
      let style = try XCTUnwrap(TourHair(model,points:p,uv:u))
      let original = try XCTUnwrap(TourHair(model,points:p,uv:u,stock:false))
      let sweep = style.sweep(), base = original.sweep()
      XCTAssertTrue(base.sections.isEmpty)
      let layout = CurlDynamics.Layout(model)
      if layout.count == 0 {
        XCTAssertEqual(base.vertices.map(\.point),sweep.vertices.map(\.point))
        XCTAssertEqual(base.indices,sweep.indices)
        continue
      }
      check(sweep)
      let fitted = style.foundation().vertices
      let initial = original.foundation().vertices
      if model == .nico {
        XCTAssertTrue(style.nape().vertices.isEmpty)
        // Undo the height change to check the liner still fills the crown.
        let unscaled = 1.720 + (fitted[0].point.y-1.720)/0.70
        XCTAssertGreaterThan(unscaled-initial[0].point.y,0.012)
        for (a,b) in zip(fitted,initial) where b.point.y < 1.720 {
          XCTAssertEqual(a.point,b.point)
        }
      } else {
        XCTAssertEqual(fitted.map(\.point),initial.map(\.point))
      }
      XCTAssertLessThan(sweep.indices.count/3,model == .nico ? 64000 : 34000)
      for section in sweep.sections {
        let roots = sweep.vertices[section.range].filter { $0.uv.y == 1 }
        XCTAssertEqual(roots.filter { $0.uv.x > 0.32 && $0.uv.x < 0.68 }.count,model == .nico ? 10 : 8)
        XCTAssertEqual(roots.filter { $0.uv.x > 0.68 }.count,model == .nico ? 6 : 4)
      }
      XCTAssertEqual(sweep.vertices.map(\.point),style.sweep().vertices.map(\.point))
      XCTAssertEqual(Set(sweep.sections.map(\.guide)),Set(0..<layout.crown))
      XCTAssertEqual(sweep.sections.flatMap(\.range),Array(sweep.vertices.indices))
      XCTAssertTrue(sweep.vertices.allSatisfy { $0.weight >= 0 && $0.weight <= 0.4 })
      // Each ribbon and all its finer hairs share the same bone and
      // continuous weight curve. No sliding during replay interpolation.
      for section in sweep.sections {
        let vertices = sweep.vertices[section.range]
        let rows = Dictionary(grouping:vertices,by:{ $0.uv.y })
        XCTAssertEqual(Set(vertices.map(\.bone)).count,1)
        XCTAssertTrue(rows.values.allSatisfy { Set($0.map(\.weight)).count == 1 })
        XCTAssertEqual(rows[1]?.first?.weight,0)
        XCTAssertGreaterThan(rows.count,20)
        XCTAssertGreaterThan(vertices.map(\.weight).max() ?? 0,0.10)
      }
    }
  }

  func testLoosePonySpreadsBelowElasticAndEndsInSeparateCurls() throws {
    let (p,u) = chart(), (tail,uv) = chart(tail:true)
    let style = try XCTUnwrap(TourHair(.mara,points:p,uv:u))
    let pony = try XCTUnwrap(style.pony(points:tail,uv:uv))
    let layout = CurlDynamics.Layout(.mara)
    XCTAssertLessThan(pony.indices.count/3,52000)
    XCTAssertEqual(pony.sections.map(\.guide),Array(layout.crown..<layout.count))
    XCTAssertEqual(pony.sections.flatMap(\.range),Array(pony.vertices.indices))
    XCTAssertTrue(pony.vertices.allSatisfy { $0.bone == "tailTip" && (0...1).contains($0.weight) })
    let middle = pony.vertices.filter { $0.uv.y == 0.5 }.map(\.point.x)
    let tips = pony.vertices.filter { $0.uv.y == 0 }.map(\.point.y)
    let width = try XCTUnwrap(middle.max()) - XCTUnwrap(middle.min())
    let variation = try XCTUnwrap(tips.max()) - XCTUnwrap(tips.min())
    XCTAssertGreaterThan(width,0.105)
    XCTAssertLessThan(width,0.20)
    XCTAssertGreaterThan(variation,0.025)
    XCTAssertGreaterThan(try XCTUnwrap(tips.min()),1.545)
    XCTAssertLessThan(try XCTUnwrap(tips.min()),1.57)
    XCTAssertNil(style.pony(points:Array(repeating:.zero,count:tail.count),uv:uv))
  }

  func testCurlInertiaSettlesAndResetsAcrossCuts() {
    for model in [AthleteModel.mara,.nico] {
      let count = model == .mara ? 48 : 36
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
