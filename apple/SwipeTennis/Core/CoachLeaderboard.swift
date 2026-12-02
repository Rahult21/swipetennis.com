import Foundation

struct PlayerProfile: Codable, Equatable {
  var firstName = ""
  var lastName = ""
  var city = ""
  var state = ""
  var country = ""
  var displayName: String { [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ") }

  private enum CodingKeys: String, CodingKey { case firstName, lastName, city, state, country }

  init(firstName: String = "", lastName: String = "", city: String = "", state: String = "", country: String = "") {
    self.firstName = firstName
    self.lastName = lastName
    self.city = city
    self.state = state
    self.country = country
  }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    firstName = try values.decode(String.self, forKey: .firstName)
    lastName = try values.decodeIfPresent(String.self, forKey: .lastName) ?? ""
    city = try values.decodeIfPresent(String.self, forKey: .city) ?? ""
    state = try values.decodeIfPresent(String.self, forKey: .state) ?? ""
    country = try values.decodeIfPresent(String.self, forKey: .country) ?? ""
  }

  var normalized: Self? {
    let parts = [firstName, lastName, city, state, country].map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
    }
    guard !parts[0].isEmpty, parts.allSatisfy({ $0.unicodeScalars.count <= 60 &&
      $0.unicodeScalars.allSatisfy { ![.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) } }) else { return nil }
    return Self(firstName: parts[0], lastName: parts[1], city: parts[2], state: parts[3], country: parts[4])
  }
}

enum CoachMetric: String, CaseIterable, Identifiable, Codable {
  case point, game, set
  var id: String { rawValue }
  var title: String { "Per " + rawValue }
}
struct CoachLeader: Codable, Identifiable {
  let id: String
  let emailMask: String
  var displayName: String?
  let score: Int
}
struct CoachLeaderboard: Codable {
  let metric: CoachMetric
  let isDemo: Bool
  let entries: [CoachLeader]
  static func example(_ metric: CoachMetric) -> Self {
    let names = ["alice", "benny", "carla", "diego", "elena", "finns", "ginaa", "harry", "ivory", "joann"]
    let scores = metric == .point ? [4,4,3,3,3,2,2,2,1,1]
      : metric == .game ? [10,10,9,9,8,8,7,7,6,6] : [31,30,29,28,27,26,25,24,22,21]
    return Self(metric: metric, isDemo: true, entries: names.enumerated().map {
      CoachLeader(id: "example-\($0.offset)", emailMask: $0.element, score: scores[$0.offset])
    })
  }
}
