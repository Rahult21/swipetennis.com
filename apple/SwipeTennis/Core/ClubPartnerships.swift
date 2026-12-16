import Foundation

/// Room event IDs and match IDs are scoped to one club. Captain IDs alone are not team IDs.
struct ClubPartnerships {
  struct Record: Identifiable {
    let id: [String]
    var wins = 0
    var losses = 0
    var points = 0
    var against = 0
  }
  private var seen = Set<[String]>()
  private var totals: [[String]:Record] = [:]
  var records: [Record] {
    totals.values.sorted {
      $0.wins == $1.wins ? $0.id.lexicographicallyPrecedes($1.id) : $0.wins > $1.wins
    }
  }

  mutating func add(event: String, match: String, seats: [String], winner: Int,
                    reason: String?, score: [Int]) {
    guard reason == "played", seats.count == 4, Set(seats).count == 4,
          score.count == 2, (0...1).contains(winner), score[winner] > score[1-winner],
          seen.insert([event,match]).inserted else { return }
    for i in 0...1 {
      let key = Array(seats[(2*i)..<(2*i+2)]).sorted()
      var record = totals[key] ?? Record(id:key)
      if i == winner { record.wins += 1 } else { record.losses += 1 }
      record.points += score[i]
      record.against += score[1-i]
      totals[key] = record
    }
  }
}
