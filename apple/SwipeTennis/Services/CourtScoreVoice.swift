import AVFoundation

@MainActor final class CourtScoreVoice: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
  private enum Cue {
    case voice(String)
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
        pending.append(.voice(call.words[side] + "."))
      }
      if call.deuce { pending.append(.voice("Deuce.")) }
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
    case .recording(let url, let fallback):
      if let clip = try? AVAudioPlayer(contentsOf: url) {
        clip.delegate = self
        clip.volume = volume
        if clip.play() { player = clip; return }
      }
      say(fallback)
    }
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
