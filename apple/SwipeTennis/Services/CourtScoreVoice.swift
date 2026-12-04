import AVFoundation

@MainActor final class CourtScoreVoice: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
  private enum Cue {
    case voice(String)
    case count(String)
    case recording(URL, fallback: String)
  }

  private let speech = AVSpeechSynthesizer()
  private var player: AVAudioPlayer?
  private var utterance: AVSpeechUtterance?
  private var pending: [Cue] = []
  private var volume: Float = 1

  override init() {
    super.init()
    speech.delegate = self
  }

  func announce(_ call: CourtScoreCall, names: [String], localSide: Int, recording: URL?, volume: Float) {
    stop()
    self.volume = volume
    if let recording {
      if call.gameScore { pending.append(.voice("Games.")) }
      for side in call.order {
        pending.append(side == localSide ? .recording(recording, fallback: names[side]) : .voice(names[side]))
        pending.append(call.numeric || call.words[side] == "love" ? .count(call.words[side]) : .voice(call.words[side] + "."))
      }
      if call.deuce { pending.append(.voice("Deuce.")) }
    } else if let cue = call.recording {
      if call.gameScore { pending.append(.voice("Games.")) }
      let phrase = cue == .loveAll ? "Love all." : "One-love."
      if let url = Bundle.main.url(forResource:cue.rawValue, withExtension:"wav") {
        pending.append(.recording(url, fallback:phrase))
      } else { pending.append(.voice(phrase)) }
    } else if call.numeric {
      if call.gameScore { pending.append(.voice("Games.")) }
      pending.append(.count(call.words[call.server]))
      pending.append(call.words[0] == call.words[1] ? .count("all") : .count(call.words[1 - call.server]))
    } else {
      pending = [.voice(call.unnamed)]
    }
    playNext()
  }

  func stop() {
    pending.removeAll()
    utterance = nil
    speech.stopSpeaking(at: .immediate)
    player?.stop()
    player = nil
  }

  private func playNext() {
    guard !pending.isEmpty else { return }
    switch pending.removeFirst() {
    case .voice(let text):
      say(text)
    case .count(let word):
      let resource = word == "love" ? RefereeCall.love.rawValue
        : word == "all" ? RefereeCall.all.rawValue : "Count-" + word
      play(Bundle.main.url(forResource: resource, withExtension: "wav"), fallback: word)
    case .recording(let url, let fallback):
      play(url, fallback: fallback)
    }
  }

  private func play(_ url: URL?, fallback: String) {
    if let url, let clip = try? AVAudioPlayer(contentsOf: url) {
      clip.delegate = self
      clip.volume = volume
      if clip.play() { player = clip; return }
    }
    say(fallback)
  }

  private func say(_ text: String) {
    let phrase = AVSpeechUtterance(string: text)
    phrase.voice = AVSpeechSynthesisVoice(language: "en-GB")
    phrase.rate = 0.46
    phrase.volume = volume
    utterance = phrase
    speech.speak(phrase)
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor [weak self] in
      guard let self, self.player === player else { return }
      self.player = nil
      playNext()
    }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    Task { @MainActor [weak self] in
      guard let self, self.utterance === utterance else { return }
      self.utterance = nil
      playNext()
    }
  }
}
