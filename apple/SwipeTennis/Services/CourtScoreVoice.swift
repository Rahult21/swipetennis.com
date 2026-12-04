import AVFoundation

/// A score is assembled exclusively from George's bundled recordings.
/// The only external clip is the player's explicitly enabled name.
@MainActor final class CourtScoreVoice: NSObject, AVAudioPlayerDelegate {
  private var player: AVAudioPlayer?
  private var pending: [URL] = []
  private var volume: Float = 1

  func announce(_ call: CourtScoreCall, localSide: Int, recording: URL?, volume: Float) {
    guard let recording else {
      play(ScoreAudio.score(call), volume:volume)
      return
    }
    var namesAndPoints = call.gameScore ? ["umpire-games"] : []
    for side in call.order {
      namesAndPoints.append(ScoreAudio.player(side))
      namesAndPoints += ScoreAudio.word(call.words[side])
    }
    if call.deuce { namesAndPoints.append("umpire-deuce") }
    play(namesAndPoints, volume:volume, personalName:(ScoreAudio.player(localSide), recording))
  }

  func play(_ resources: [String], volume: Float, personalName: (String, URL)? = nil) {
    stop()
    self.volume = volume
    for name in resources {
      if let personalName, name == personalName.0, FileManager.default.isReadableFile(atPath:personalName.1.path) {
        pending.append(personalName.1)
      } else if let url = Bundle.main.url(forResource:name, withExtension:"wav") {
        pending.append(url)
      } else {
        // Never deliver a partial score or substitute a different speaker.
        stop()
        return
      }
    }
    playNext()
  }

  func stop() {
    pending.removeAll()
    player?.stop()
    player = nil
  }

  private func playNext() {
    guard !pending.isEmpty else { return }
    guard let clip = try? AVAudioPlayer(contentsOf:pending.removeFirst()) else { stop(); return }
    clip.delegate = self
    clip.volume = volume
    player = clip
    if !clip.play() { stop() }
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor [weak self] in
      guard let self, self.player === player else { return }
      self.player = nil
      if flag { playNext() } else { stop() }
    }
  }
}
