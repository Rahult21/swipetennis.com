struct LobbyQuotes {
  private var previous: Int?

  mutating func next(for athlete: AthleteModel) -> String {
    // Exclude the same words even when switching between voices.
    let options = (1...7).filter { $0 != previous }
    let index = options.randomElement()!
    previous = index
    let voice = athlete.isWoman ? "female" : "male"
    return "lobby-\(voice)-\(index)"
  }
}
