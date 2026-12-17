import Foundation
import CryptoKit
import Compression

struct CareerArchive: Codable {
  enum Failure: LocalizedError {
    case invalid, stale, large
    var errorDescription: String? {
      switch self {
      case .invalid: return "This backup is damaged, belongs to another account or requires an app update."
      case .stale: return "Your progress changed. Refresh and choose again."
      case .large: return "This career exceeds the backup limit. Your device save is unchanged."
      }
    }
  }
  private let version: Int
  private let owner: String
  private let career: SoloCareer
  static func hash(_ value:String) -> String {
    SHA256.hash(data:Data(value.utf8)).map { String(format:"%02x",$0) }.joined()
  }
  static func pack(_ career:SoloCareer, owner:String) throws -> String {
    guard owner != DemoProgressArchive.guest else { throw Failure.invalid }
    let raw = try JSONEncoder().encode(Self(version:1,owner:owner,career:career))
    guard raw.count < 16_777_216 else { throw Failure.large }
    let payload = try (raw as NSData).compressed(using:.lzfse).base64EncodedString()
    guard payload.utf8.count <= 1_600_000 else { throw Failure.large }
    return payload
  }
  static func unpack(_ payload:String, checksum:String, owner:String) throws -> SoloCareer {
    guard owner != DemoProgressArchive.guest, payload.utf8.count <= 1_600_000,
          hash(payload) == checksum, let input = Data(base64Encoded:payload), !input.isEmpty else { throw Failure.invalid }
    let limit = 16_777_216
    var raw = Data(count:limit)
    let size = raw.withUnsafeMutableBytes { (dst:UnsafeMutableRawBufferPointer) in
      input.withUnsafeBytes { (src:UnsafeRawBufferPointer) in
        compression_decode_buffer(dst.bindMemory(to:UInt8.self).baseAddress!,limit,
          src.bindMemory(to:UInt8.self).baseAddress!,input.count,nil,COMPRESSION_LZFSE)
      }
    }
    guard size > 0, size < limit else { throw Failure.invalid }
    raw.count = size
    let archive = try JSONDecoder().decode(Self.self,from:raw)
    guard archive.version == 1, archive.owner == owner else { throw Failure.invalid }
    let career = archive.career
    for case let game? in [career.active,career.tour?.active,career.slam?.active] {
      guard game.players.count == 2, game.scoring.points.count == 2 else { throw Failure.invalid }
    }
    if let season = career.tour {
      guard let format = TourFormat(rawValue:season.version), season.division == (season.player.isWoman ? .women : .men),
            format != .full || (season.seasonYear ?? 0)>0 else { throw Failure.invalid }
      let order = format.calendar(season.division,year:season.seasonYear ?? 1)
      let roster = Set(season.field.map(\.id))
      guard season.calendar.map(\.id) == order.map(\.id),
        season.calendar.allSatisfy({ $0.points.count == 5 && $0.target > 0 }),
        roster.count == 10, season.field.count == 10, roster.contains(season.player),
        season.draws.count <= order.count, season.draws.count == season.receipts.count + (season.complete ? 0 : 1)
      else { throw Failure.invalid }
      for (i,draw) in season.draws.enumerated() {
        guard draw.stop.id == order[i].id, draw.stop.points == season.calendar[i].points,
          draw.stop.host == season.calendar[i].host, draw.stop.target == season.calendar[i].target,
          draw.stop.venue == season.calendar[i].venue, draw.receipt == nil || draw.receipt?.id == draw.stop.id,
          (draw.stop.isFinals ? [4] : [9,10]).contains(draw.seeds.count),
          Set(draw.seeds).isSubset(of:roster), Set(draw.seeds).count == draw.seeds.count,
          draw.matches.enumerated().allSatisfy({ index,match in
            match.id == index && roster.contains(match.left) && roster.contains(match.right) &&
              (match.score == nil || match.score?.count == 2)
          }) else { throw Failure.invalid }
        let unresolved = draw.matches.filter { $0.winner == nil }
        guard draw.receipt != nil ? unresolved.isEmpty :
          (i == season.draws.count-1 && unresolved.count == 1 && unresolved[0].includes(season.player))
          else { throw Failure.invalid }
      }
    }
    return career
  }
}
