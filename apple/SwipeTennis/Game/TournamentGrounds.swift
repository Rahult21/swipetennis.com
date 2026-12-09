import RealityKit
import UIKit

/// Distant details share one mesh per material across the entire venue.
@MainActor enum TournamentGrounds {
  static func build(in scenery: Entity, base: UIColor, surround: UIColor, paving: UIColor) {
    let paths = ReplayMeshLines(), apron = ReplayMeshLines(), surface = ReplayMeshLines()
    let chalk = ReplayMeshLines(), mesh = ReplayMeshLines(), wood = ReplayMeshLines()
    let linen = ReplayMeshLines(), coral = ReplayMeshLines(), gold = ReplayMeshLines()
    let leaves = ReplayMeshLines(), shade = ReplayMeshLines()
    let origin = MatchFlyover.center
    for site in MatchFlyover.courts {
      apron.box(center:site + [0,-0.045,0],size:[18.5,0.08,36])
      surface.box(center:site,size:[10.97,0.025,23.77])
      for x: Float in [-5.485,-4.115,4.115,5.485] {
        chalk.box(center:site + [x,0.029,0],size:[0.11,0.025,23.8])
      }
      chalk.box(center:site + [0,0.029,0],size:[0.10,0.025,12.8])
      for sign: Float in [-1,1] {
        chalk.box(center:site + [0,0.029,sign*11.885],size:[11,0.025,0.13])
        chalk.box(center:site + [0,0.029,sign*6.4],size:[8.23,0.025,0.10])
        mesh.box(center:site + [0,1,sign*17.8],size:[18.5,2,0.12])
        mesh.box(center:site + [sign*9.1,0.54,0],size:[0.09,1.08,35.6])
        linen.box(center:site + [sign*7.7,0.38,2],size:[0.75,0.76,3.2])
      }
      mesh.box(center:site + [0,0.5,0],size:[12.8,1,0.09])
      chalk.box(center:site + [0,1.04,0],size:[12.8,0.09,0.13])
    }
    for sign: Float in [-1,1] {
      paths.box(center:origin + [sign*27,-0.10,0],size:[8,0.09,171])
      paths.box(center:origin + [0,-0.10,sign*42],size:[145,0.09,5])
      paths.box(center:origin + [sign*51.5,-0.10,0],size:[2.4,0.09,162])
      // Shop fronts, serving counters and striped pitched awnings on both avenues.
      for i in -7...7 where i != 0 && abs(i) != 5 {
        let p = origin + [sign*29,0,Float(i)*7.7]
        let fabric = i.isMultiple(of:2) ? coral : gold
        wood.box(center:p + [0,1,0],size:[2.7,2,4.5])
        linen.box(center:p + [-sign*1.65,0.54,0],size:[0.84,1.08,4.5])
        for j in 0..<6 {
          let ridge = p + [0,3.68,Float(j)*0.86-2.58]
          let stripe = j.isMultiple(of:2) ? fabric : linen
          for side: Float in [-1,1] {
            let edge = ridge + [side*2.25,-1.21,0]
            stripe.panel(ridge,edge,edge+[0,0,0.86],ridge+[0,0,0.86],facing:[side*0.47,0.88,0])
          }
        }
      }
      for i in -12...12 {
        for x: Float in [23.1,75,82] {
          let p = origin + [sign*x,0,Float(i)*7.1+sin(Float(i))]
          let r = (x < 25 ? 1.55 : 3.2) + 0.42*cos(Float(i)*3)
          wood.box(center:p + [0,1.6,0],size:[0.45,3.2,0.45])
          shade.oval(p + [0,3.2,0],radii:[r,r*0.94,r])
          leaves.oval(p + [-0.34,4,0.28],radii:[r*0.84,r*0.92,r*0.79])
        }
      }
    }
    scenery.addChild(paths.model(color:paving))
    scenery.addChild(apron.model(color:surround))
    scenery.addChild(surface.model(color:base))
    scenery.addChild(chalk.model(color:.white))
    scenery.addChild(mesh.model(color:UIColor(red:0.06,green:0.18,blue:0.19,alpha:1)))
    scenery.addChild(wood.model(color:.brown))
    scenery.addChild(linen.model(color:UIColor(white:0.96,alpha:1)))
    scenery.addChild(coral.model(color:.systemRed))
    scenery.addChild(gold.model(color:.systemOrange))
    scenery.addChild(shade.model(color:UIColor(red:0.08,green:0.25,blue:0.15,alpha:1)))
    scenery.addChild(leaves.model(color:UIColor(red:0.26,green:0.49,blue:0.18,alpha:1)))
  }
}
