import Foundation

struct Affirmation: Identifiable {
  let id, title, line, drill, question, answer: String
  let alternatives: [String]

  init(_ id: String, _ title: String, _ line: String, _ drill: String,
       _ question: String, _ answer: String, _ other: String, _ last: String) {
    self.id = id
    self.title = title
    self.line = line
    self.drill = drill
    self.question = question
    self.answer = answer
    alternatives = [answer, other, last]
  }

  static let deck: [Self] = [
    .init("control", "Controllables", "I can’t choose the wind. I can choose my target.",
      "Name one thing you can change. Into a headwind, aim deeper and keep your feet moving.",
      "A gust pushes two shots long. What can you adjust immediately?",
      "Give my next target more room inside the baseline.", "Keep aiming at the line until the wind shifts.", "Change my whole forehand technique."),
    .init("reset", "Between points", "One miss costs me one point. I start fresh on the next.",
      "Turn away, breathe out, lift your chin and pick a target. Rehearse the same reset after a winner.",
      "You miss an easy volley at deuce. What do you do before the next serve?",
      "Exhale, stand tall and choose a serve location.", "Replay the volley until I find every mistake.", "Serve quickly to put the miss behind me."),
    .init("integrity", "Fair play", "I make the same call whether I’m ahead or behind.",
      "Give your opponent the benefit of the doubt on a close call. Keep your posture open and play the next ball.",
      "At set point you can’t tell if a ball caught the line on your side. What’s your call?",
      "Treat it as in.", "Call it out if I think it probably missed.", "Ask to replay the point because it matters."),
    .init("fatigue", "Playing tired", "When my legs feel heavy, I give myself a bigger target.",
      "On a long rally, add net clearance, recover toward the middle of the likely replies and wait for a shorter ball.",
      "You’re tired and stretched wide behind the baseline. What buys recovery time?",
      "A high, deep crosscourt ball.", "A flat shot down the line.", "A low drop shot from behind the baseline."),
    .init("adapt", "Tactical courage", "I can change a losing pattern and keep competing.",
      "At the changeover, name how you lost two similar points. Try one adjustment for the next game and watch the reply.",
      "Your opponent keeps attacking your short backhand. What will you test first?",
      "Add height and depth to that backhand.", "Go for a winner on every backhand.", "Keep the same pattern until their timing slips."),
    .init("thoughts", "Self-talk", "I can hear a doubtful thought and still trust my swing.",
      "Let the thought pass. Replace a harsh verdict with one useful cue, then let your body play.",
      "You catch yourself thinking “I always double fault.” What helps on this serve?",
      "Pick a cue like “smooth toss” and begin my routine.", "Tell myself there’s no chance I’ll miss.", "Review every step of my motion during the toss."),
    .init("mentor", "Coachability", "I ask for feedback I can put into practice.",
      "Ask a mentor what they noticed on one specific point. Choose a drill together and check back after practice.",
      "You keep getting passed at the net. What question gives your coach the most to work with?",
      "Where did I split-step on that last approach?", "Do you think I’m a good volleyer?", "How long until I win more matches?"),
    .init("practice", "Match habits", "I bring my match feet to practice.",
      "Play a practice game starting at 30–30. Split-step as your partner strikes and recover after every shot.",
      "You move well in drills but freeze on break points. What’s a useful rehearsal?",
      "Play pressure points with a split-step cue.", "Hit more stationary feeds without keeping score.", "Save my footwork routine for tournament day."),
    .init("visualize", "Visualization", "I’ve pictured the hard part. I know my next move.",
      "Imagine the crowd, a missed first serve and the nerves that follow. See yourself reset, land the second serve and play the next shot.",
      "You’re rehearsing a tiebreak in your mind. What makes the image useful?",
      "Picture a setback and play through my response.", "Picture only the handshake after I win.", "Fast-forward past every difficult moment."),
    .init("belief", "Earned confidence", "I want this challenge. I’ve done the work to be here.",
      "Name one goal, one skill you’ve built and one piece of evidence from training. Take that evidence onto court.",
      "You doubt you belong in a stronger draw. What can you lean on?",
      "Recall the return pattern I practiced all week.", "Check the other players’ rankings again.", "Promise myself I’ll win in straight sets."),
    .init("motivation", "Daily motivation", "Inspiration gets me curious. My habits get me on court.",
      "Borrow one idea from a player you admire. Put ten minutes of it into your next practice and schedule the next session.",
      "A great match inspires you to improve your serve. What makes the idea stick?",
      "Schedule a short serving drill with a clear target.", "Watch more highlights until I feel ready.", "Wait for a match to try a new serve."),
    .init("joy", "Enjoying competition", "I can enjoy a challenge at any score.",
      "Mix practice partners above, near and below your level. Give each session a purpose and name one rally you enjoyed.",
      "You’re playing a less experienced partner today. How can you stay engaged?",
      "Respect each point and work on a specific pattern.", "Save my focus for a closer score.", "Only play people ranked above me next time."),
    .init("energy", "Pressure and pace", "I can feel the pressure and still choose my pace.",
      "If you’re rushing, loosen your grip and lengthen your exhale. If you feel flat, bounce lightly on your toes before the return.",
      "The crowd gets loud and you rush your service motion. What adjustment fits?",
      "Release my grip pressure and use my usual rhythm.", "Bounce faster and serve before I get nervous.", "Tighten my grip to control the racket."),
    .init("present", "Present focus", "The ball in front of me gets my full attention.",
      "When your mind jumps to the last game or the final score, watch the server’s toss and track the ball to the bounce.",
      "You’re a game from winning and already thinking about the next round. Where do you put your attention?",
      "On the toss and the first bounce.", "On the number of points left to win.", "On the toughest player left in the draw."),
    .init("senses", "Five senses", "I can find my way back to this court.",
      "During a break, notice five things you see, four you hear, three you feel, two you smell and one you taste. On court, use one cue, like the grip in your hand.",
      "During a delay you’re stuck replaying a bad game. How can you ground yourself?",
      "Notice the sounds, sights and sensations around me.", "Work out every possible final score.", "Try to force my mind completely blank.")
  ]
}

struct AffirmationProgress: Codable {
  struct Record: Codable {
    var attempts = 0
    var streak = 0
    var mastered: Bool { streak >= 2 }
  }
  private var records: [String: Record] = [:]
  var lastCard: String?

  subscript(_ card: Affirmation) -> Record { records[card.id] ?? Record() }
  var mastered: Int { Affirmation.deck.filter { self[$0].mastered }.count }

  mutating func record(_ card: Affirmation, correct: Bool) {
    var result = self[card]
    result.attempts += 1
    result.streak = correct ? result.streak + 1 : 0
    records[card.id] = result
  }

  func round() -> [Affirmation] {
    // Shuffle ties, then favor less practiced skills that still need work.
    Array(Affirmation.deck.shuffled().sorted {
      let a = self[$0], b = self[$1]
      return a.mastered == b.mastered ? a.attempts < b.attempts : !a.mastered
    }.prefix(5))
  }

  static func key(_ owner: String) -> String { "journal.affirmations.v1." + owner }

  static func load(_ owner: String, from defaults: UserDefaults = .standard) -> Self {
    guard let data = defaults.data(forKey: key(owner)),
          let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
    return saved
  }

  func save(_ owner: String, to defaults: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key(owner)) }
  }
}
