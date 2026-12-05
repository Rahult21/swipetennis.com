import CoreGraphics
import Foundation

struct TennisAffirmation: Codable, Equatable {
  let text: String
  var author: String? = nil
  var readingDuration: Double { 3 }
  static let all: [TennisAffirmation] = [
    .init(text: "Next point, fresh start."),
    .init(text: "I control my effort, my feet, and my attitude."),
    .init(text: "Make them earn every single point."),
    .init(text: "Pressure is a privilege."),
    .init(text: "Stay loose, breathe out."),
    .init(text: "It’s not over until the last ball bounces twice."),
    .init(text: "I will find a way!"),
    .init(text: "Heavy topspin, big targets."),
    .init(text: "Love the battle."),
    .init(text: "Split step, watch the contact."),
    .init(text: "She still has to close it out."),
    .init(text: "Trust the work I’ve put in."),
    .init(text: "Commit to the swing even when the score is tight."),
    .init(text: "Reset your feet and pick a target for the next point."),
    .init(text: "Regardless of how I feel on the inside, I have to look like a winner on the outside.", author: "Arthur Ashe"),
    .init(text: "When timing feels off, give yourself a bigger target."),
    .init(text: "Trust the shot you chose."),
    .init(text: "Find your balance and make the next return."),
    .init(text: "Release your grip between points and watch the toss."),
    .init(text: "Give your feet one more chance to get there."),
    .init(text: "It's those who can mentally cope with the most stressful moments who are the champions.", author: "Iga Świątek"),
    .init(text: "Use the simple patterns you can repeat under pressure."),
    .init(text: "Choose where to recover as soon as the ball leaves your strings."),
    .init(text: "Adjust your position when the same ball keeps getting past you."),
    .init(text: "Lighten up, look up, smile, and enjoy the opportunity—don't be fearful of the occasion.", author: "Ashleigh Barty"),
    .init(text: "There’s no right way, there’s no wrong way, there’s just my way.", author: "Ashleigh Barty")
  ]
}

struct PointReaction: Codable {
  static let smiles = ["🙂", "😊", "😄", "😁", "😌", "😎", "🤗", "☺️"]
  var affirmation: TennisAffirmation?
  var smile = "🙂"
  var frustration = 0
  var duration: Double { affirmation?.readingDuration ?? 2 }

  var displayText: String {
    guard let affirmation else { return "" }
    return affirmation.text + "\u{00a0}" + smile
  }

  func quoteOpacity(at elapsed: Double, reduceMotion: Bool = false) -> Double {
    guard affirmation != nil, elapsed >= 0, elapsed < duration else { return 0 }
    if reduceMotion { return 1 }
    let fraction = clamp(min(elapsed / 0.55, (duration - elapsed) / 0.65), 0, 1)
    return fraction * fraction * (3 - 2 * fraction)
  }
}

/// A readable rectangle inside the projected sidelines, net, baseline and viewport.
enum CourtQuoteLayout {
  static func area(corners: [CGPoint], viewport: CGRect) -> CGRect {
    guard corners.count == 4, corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
          let lowest = corners.map(\.y).min(), let highest = corners.map(\.y).max() else { return .zero }
    let bottom = max(lowest, viewport.minY), top = min(highest, viewport.maxY)
    guard top > bottom else { return .zero }
    let low = bottom + (top - bottom) * 0.17, high = top - (top - bottom) * 0.17
    var left = viewport.minX, right = viewport.maxX
    // A convex court can narrow at either end of this band. Both cross
    // sections must fit, including when the far player's side is mirrored.
    for y in [low, high] {
      var cuts: [CGFloat] = []
      for i in corners.indices {
        let a = corners[i], b = corners[(i + 1) % corners.count]
        if a.y != b.y && y >= min(a.y, b.y) && y <= max(a.y, b.y) {
          cuts.append(a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y))
        }
      }
      guard let first = cuts.min(), let last = cuts.max() else { return .zero }
      left = max(left, first)
      right = min(right, last)
    }
    guard right > left else { return .zero }
    let inset = (right - left) * 0.07
    return CGRect(x: left + inset, y: low, width: right - left - 2 * inset, height: high - low)
  }
}

struct PointMomentum: Codable {
  private(set) var winsInRow = 0
  private(set) var lossesInRow = 0
  private var affirmationGame: Int?
  private var lastAffirmationIndex: Int?
  private var lastSmileIndex: Int?
  // Optional for saved matches from before the opponent's cooldown was introduced.
  var gamesUntilReaction: Int?

  mutating func completedOpponentGame() {
    if let remaining = gamesUntilReaction { gamesUntilReaction = max(0, remaining - 1) }
  }

  mutating func finishPoint(winner: Int, game: Int, againstOpponent: Bool,
    random: () -> Double) -> PointReaction? {
    if winner == 0 {
      winsInRow += 1; lossesInRow = 0
      guard againstOpponent, winsInRow >= 2, (gamesUntilReaction ?? 0) == 0,
        random() < 0.5 else { return nil }
      gamesUntilReaction = random() < 0.5 ? 2 : 3
      return PointReaction(frustration: 1)
    }
    lossesInRow += 1; winsInRow = 0
    guard lossesInRow >= 2, affirmationGame != game else { return nil }
    let choices = TennisAffirmation.all.indices.filter { $0 != lastAffirmationIndex }
    let index = choices[Int(clamp(random(), 0, 0.999999) * Double(choices.count))]
    let smiles = PointReaction.smiles.indices.filter { $0 != lastSmileIndex }
    let smileIndex = smiles[Int(clamp(random(), 0, 0.999999) * Double(smiles.count))]
    affirmationGame = game
    lastAffirmationIndex = index
    lastSmileIndex = smileIndex
    return PointReaction(affirmation: TennisAffirmation.all[index], smile: PointReaction.smiles[smileIndex])
  }
}
