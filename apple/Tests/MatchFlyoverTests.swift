import XCTest
import AVFoundation
import simd
@testable import TennisCore

final class MatchFlyoverTests: XCTestCase {
  func testIntroTimingAndIndividualRecord() {
    XCTAssertFalse(MatchFlyover.showsHeadToHead(at: 0))
    XCTAssertFalse(MatchFlyover.showsHeadToHead(at: 11.99))
    XCTAssertTrue(MatchFlyover.showsHeadToHead(at: 12))
    XCTAssertTrue(MatchFlyover.showsHeadToHead(at: 16.49))
    XCTAssertFalse(MatchFlyover.showsHeadToHead(at:16.5))
    for reduced in [false,true] {
      for t in [0.0,3.99,16.5,17.99,18] {
        XCTAssertEqual(MatchFlyover.matchupOpacity(at:t,reduceMotion:reduced),0)
      }
      for t in [4.5,11.99,12,16] {
        XCTAssertEqual(MatchFlyover.matchupOpacity(at:t,reduceMotion:reduced),1)
      }
    }
    let row = MatchFlyover.Record.ranked(STRating(humanMatches: 13, wins: 8))
    XCTAssertEqual(row.wins, 8)
    XCTAssertEqual(row.losses, 5)
  }

  func testGroundsAndCamera() {
    XCTAssertEqual(MatchFlyover.courts.count,20)
    for a in MatchFlyover.courts {
      let d = a - MatchFlyover.center
      XCTAssertTrue(abs(d.x) >= 31 || abs(d.z) >= 49)
      for b in MatchFlyover.courts where a != b {
        XCTAssertTrue(abs(a.x-b.x) >= 18.5 || abs(a.z-b.z) >= 36)
      }
    }
    XCTAssertEqual(MatchFlyover.duration,18)
    for aspect: Float in [0.43,0.75,1.7] {
      let end = MatchFlyover.camera(seconds:18,aspect:aspect,reduceMotion:false)
      XCTAssertEqual(end.target,MatchFlyover.center)
      XCTAssertGreaterThan(end.eye.y,30)
      let still = MatchFlyover.camera(seconds:0,aspect:aspect,reduceMotion:true)
      XCTAssertEqual(still.eye,MatchFlyover.camera(seconds:18,aspect:aspect,reduceMotion:true).eye)
      var last = MatchFlyover.camera(seconds:0,aspect:aspect,reduceMotion:false)
      for frame in 1...1080 {
        let next = MatchFlyover.camera(seconds:Double(frame)/60,aspect:aspect,reduceMotion:false)
        XCTAssertLessThan(simd_distance(last.eye,next.eye),0.5)
        last = next
      }
    }
  }

  func testMatchMusicDefaultsOnAndIsIndependentOfLobby() throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: "lobbyMusic")
    XCTAssertTrue(MatchFlyover.musicEnabled(in: defaults))
    defaults.set(false, forKey: MatchFlyover.musicKey)
    defaults.set(true, forKey: "lobbyMusic")
    XCTAssertFalse(MatchFlyover.musicEnabled(in: defaults))
    defaults.set(true, forKey: MatchFlyover.musicKey)
    XCTAssertTrue(MatchFlyover.musicEnabled(in: defaults))
  }

  func testArenaFinishesBeforeCoinToss() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
    defer { defaults.removePersistentDomain(forName:suite) }
    var previous: String?
    for _ in 0..<64 {
      let name = MatchFlyover.nextTrack(in:defaults)
      XCTAssertNotEqual(name,previous)
      XCTAssertTrue(MatchFlyover.soundtracks.contains(name))
      previous = name
    }
    XCTAssertEqual(Set(MatchFlyover.soundtracks).count,4)
    for name in MatchFlyover.soundtracks {
      let url = root.appendingPathComponent("SwipeTennis/Audio/\(name).m4a")
      let audio = try AVAudioFile(forReading:url)
      let seconds = Double(audio.length)/audio.fileFormat.sampleRate
      XCTAssertEqual(seconds,MatchFlyover.duration,accuracy:0.03)
    }
  }

  func testGalleryCheersTravelAroundTheBowlAndSettleBeforeTheToss() {
    for seed: UInt32 in [0,1,371,UInt32.max] {
      let gallery = MatchFlyover.Gallery(seed:seed)
      var starts = Set<Int>()
      for section in 0..<22 {
        let angle = Double(section)*2*Double.pi/22
        var first: Int?
        var clapped = false
        for frame in 0...360 {
          let response = gallery.response(section:section,bearing:angle,seconds:Double(frame)/20)
          switch response {
          case .applause(let phase):
            XCTAssertTrue((0...3).contains(phase))
            clapped = true
          case .wave(let stage):
            XCTAssertTrue((0...33).contains(stage))
            if first == nil { first = frame }
          case .watching: break
          }
          if frame == 360 { XCTAssertEqual(response,.watching) }
        }
        XCTAssertTrue(clapped)
        if let first { starts.insert(first) } else { XCTFail("Section missed wave") }
      }
      XCTAssertGreaterThan(starts.count,12)
    }
  }
}
