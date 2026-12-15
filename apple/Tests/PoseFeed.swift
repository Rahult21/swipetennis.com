import XCTest
@testable import TennisCore

/// Historical animation inputs from 8d4b67c5. A seed alone cannot reproduce
/// a particular stroke once court tactics change. Only ball and player state
/// are stored. The current rigs, foot plants, IK and replay all run live.
enum PoseFeed {
  struct Run: Decodable {
    let state: PracticeEngine
    let ticks: [[Int]]
  }

  static let rallies: [String:[Run]] = {
    var result: [String:[Run]] = [:]
    do {
      let archives = Bundle.module.urls(forResourcesWithExtension:"deflate",subdirectory:nil) ?? []
      XCTAssertFalse(archives.isEmpty)
      for url in archives {
        let data = try NSData(contentsOf:url).decompressed(using:.zlib)
        let runs = try JSONDecoder().decode([String:[Run]].self,from:data as Data)
        result.merge(runs) { first,_ in first }
      }
    } catch { XCTFail("Could not decode animation inputs \(error)") }
    return result
  }()

  static func replay(_ runs: [Run], models: [AthleteModel]) -> PointReplay {
    var pickups = [Int:NetEffort]()
    for run in runs {
      for player in run.state.players {
        if let effort = player.netEffort, effort.stroke == .dive, effort.afterBounce == true,
           effort.fullExtension != true { pickups[effort.serial] = effort }
      }
    }
    var game = runs[0].state
    game.playerModels = models
    var motion = CourtPerformance(game:game,recordedPickups:pickups)
    for (i,run) in runs.enumerated() {
      game = run.state
      game.playerModels = models
      if i != 0 { motion.update(game:game,dt:PointReplay.tick) }
      // Between changes of shot, gesture or phase, store just the deltas
      // in micrometres and nanoseconds. Negative optional values mean nil.
      var row = Array(repeating:0,count:25)
      func vector(_ index: Int) -> Vec {
        Vec(x:Double(row[index])/1e6,y:Double(row[index+1])/1e6)
      }
      func seconds(_ index: Int) -> Double { Double(row[index])/1e9 }
      for delta in run.ticks {
        for j in row.indices { row[j] += delta[j] }
        game.time = seconds(0)
        game.ball = vector(1)
        for side in 0...1 {
          let j = 3+side*8
          game.players[side].pos = vector(j)
          game.players[side].velocity = vector(j+2)
          // Preserve exact waypoint identity while the target is unchanged.
          let destination = vector(j+4)
          if game.players[side].destination.distance(to:destination) > 0.000001 {
            game.players[side].destination = destination
          }
          game.players[side].settled = Double(row[j+6])/1e6
          game.players[side].energy = row[j+7] < 0 ? nil : Double(row[j+7])/1e6
        }
        game.flight?.elapsed = seconds(19)
        game.servePreparation?.elapsed = seconds(20)
        game.pointResolution?.elapsed = seconds(21)
        game.serveLanding?.elapsed = seconds(22)
        game.servePreparation?.settled = seconds(23)
        game.servePreparation?.tossElapsed = row[24] < 0 ? nil : seconds(24)
        motion.update(game:game,dt:PointReplay.tick)
      }
    }
    return motion.replay
  }
}
