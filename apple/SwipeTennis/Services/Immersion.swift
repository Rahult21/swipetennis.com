import AVFoundation
import CoreHaptics
import CoreMotion
import GameController
import OSLog
import UIKit

@MainActor final class Immersion {
  static let shared = Immersion()
  private let playback = CourtFeedbackPlayback()
  private var speech: AVSpeechSynthesizer?
  private var lastOvation: (time: Double, playing: Bool)?
  private let motion = CMMotionManager()
  private var neutral: (Double, Double)?
  var tilt = Vec.zero
  var motionAvailable: Bool { motion.isDeviceMotionAvailable }
  var soundEnabled: Bool { UserDefaults.standard.object(forKey: "sound") as? Bool ?? true }
  var hapticsEnabled: Bool { UserDefaults.standard.object(forKey: "haptics") as? Bool ?? true }
  var volume: Float { Float(UserDefaults.standard.object(forKey: "courtVolume") as? Double ?? 0.3) }

  private init() {
    // This update restores audible play once; later user mute/volume choices are retained.
    let defaults = UserDefaults.standard
    if !defaults.bool(forKey: "courtAudioV2") {
      defaults.set(true, forKey: "sound")
      defaults.set(0.3, forKey: "courtVolume")
      defaults.set(true, forKey: "courtAudioV2")
    }
    defaults.removeObject(forKey: "grunts")
  }

  func setLobbyGain(_ gain: Float) {
    let level = soundEnabled ? gain : 0
    playback.queue.async { [playback] in playback.setLobbyGain(level) }
  }

  func prepareAudio() {
    guard soundEnabled else { return }
    playback.queue.async { [playback] in playback.prepareAudio() }
  }

  func playHit(x: Double, gain: Double, blocked: Bool = false) {
    guard soundEnabled else { return }
    let level = volume
    playback.queue.async { [playback] in playback.playHit(x:x,gain:gain,volume:level,blocked:blocked) }
  }

  func hit(bounce: Bool = false, x: Double = 4.115, gain: Double = 1, blocked: Bool = false) {
    if !bounce { playHit(x:x,gain:gain,blocked:blocked) }
    if hapticsEnabled { playback.queue.async { [playback] in playback.haptic(bounce:bounce) } }
  }

  func callOut() {
    guard soundEnabled else { return }
    let level = volume
    playback.queue.async { [playback] in playback.callOut(volume:level) }
  }

  func applaudPoint() {
    guard soundEnabled else { return }
    let level = volume
    playback.queue.async { [playback] in playback.applaudPoint(volume:level) }
  }

  func endApplause() {
    lastOvation = nil
    playback.queue.async { [playback] in playback.endApplause() }
  }

  func updateOvation(at seconds: Double?, playing: Bool) {
    guard let seconds, seconds >= 0, soundEnabled else {
      guard lastOvation != nil else { return }
      lastOvation = nil
      playback.queue.async { [playback] in playback.updateOvation(at:nil,playing:false,volume:0) }
      return
    }
    // The audio device keeps its own playhead. Check drift ten times a second
    // and send pause, resume and seeks immediately.
    if let last = lastOvation, last.playing == playing,
       seconds >= last.time, seconds-last.time < 0.10 { return }
    lastOvation = (seconds,playing)
    let level = volume
    playback.queue.async { [playback] in playback.updateOvation(at:seconds,playing:playing,volume:level) }
  }

  func point(_ text: String, announce: Bool = true) {
    if hapticsEnabled { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    if announce && UserDefaults.standard.bool(forKey: "voice") {
      let speech = self.speech ?? AVSpeechSynthesizer()
      self.speech = speech
      speech.stopSpeaking(at: .immediate)
      let utterance = AVSpeechUtterance(string: text)
      utterance.rate = 0.48
      speech.speak(utterance)
    }
  }
  func startMotion() {
    guard motion.isDeviceMotionAvailable else { return }
    neutral = nil
    motion.deviceMotionUpdateInterval = 1 / 60
    motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
      guard let data else { return }
      Task { @MainActor [weak self] in
        guard let self else { return }
        let roll = data.attitude.roll
        let pitch = data.attitude.pitch
        if self.neutral == nil { self.neutral = (roll, pitch) }
        let n = self.neutral!
        self.tilt = Vec(x: clamp((roll - n.0) * 4, -1, 1), y: clamp((pitch - n.1) * 4, -1, 1))
      }
    }
  }
  func finishRally() {
    motion.stopDeviceMotionUpdates()
    tilt = .zero
    neutral = nil
  }
  func stop() {
    finishRally()
    speech?.stopSpeaking(at:.immediate)
    lastOvation = nil
    playback.queue.async { [playback] in playback.stop() }
  }
}

/// The audio session, sample players and Core Haptics transport are owned by
/// one serial queue. Starting hardware or opening a clip never holds a court tick.
private final class CourtFeedbackPlayback: @unchecked Sendable {
  let queue = DispatchQueue(label:"com.swipetennis.court-feedback",qos:.userInitiated)
  private lazy var supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
  private var haptics: CHHapticEngine?
  private var audio: [AVAudioPlayer] = []
  private var textures: [String:[AVAudioPlayer]] = [:]
  private var audioActive = false
  private func texture(_ file: String) -> AVAudioPlayer? {
    if textures[file] == nil, let url = Bundle.main.url(forResource:file,withExtension:"wav") {
      textures[file] = (0..<2).compactMap { _ in
        let player = try? AVAudioPlayer(contentsOf:url)
        player?.prepareToPlay()
        return player
      }
    }
    return textures[file]?.first(where:{ !$0.isPlaying }) ?? textures[file]?.first
  }

  private func activateAudio() {
    guard !audioActive else { return }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
      audioActive = true
    } catch { audioActive = false }
  }

  private let lobbyLog = Logger(subsystem: "com.swipetennis.app", category: "LobbyAudio")
  private var lobby: AVAudioPlayer?
  private var lobbyFade: DispatchWorkItem?

  func setLobbyGain(_ gain: Float) {
    lobbyFade?.cancel()
    if gain > 0 {
      if lobby == nil, let url = Bundle.main.url(forResource: "lobby", withExtension: "wav") {
        lobby = try? AVAudioPlayer(contentsOf: url)
        lobby?.numberOfLoops = -1
      }
      guard let lobby else { return }
      activateAudio()
      if !lobby.isPlaying {
        lobby.volume = 0
        guard lobby.play() else { return }
        lobbyLog.debug("Lobby loop playing")
      }
      lobby.setVolume(gain, fadeDuration: 0.38)
    } else if let lobby, lobby.isPlaying {
      lobby.setVolume(0, fadeDuration: 0.32)
      let fade = DispatchWorkItem { [weak self] in
        lobby.pause()
        self?.lobbyLog.debug("Lobby fade complete, transport paused")
      }
      lobbyFade = fade
      queue.asyncAfter(deadline:.now() + .milliseconds(340),execute:fade)
    }
  }

  func prepareAudio() {
    guard audio.isEmpty else { return }
    guard let url = Bundle.main.url(forResource: "hit", withExtension: "wav") else { return }
    audio = (0..<3).compactMap { _ in
      guard let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
      player.prepareToPlay()
      return player
    }
  }

  private static let normalHitGain: Float = 0.5

  func callOut(volume: Float) {
    activateAudio()
    guard let call = texture("out-call") else { return }
    call.volume = volume * Self.normalHitGain * 0.5
    call.currentTime = 0
    call.play()
  }

  func playHit(x: Double, gain: Double, volume: Float, blocked: Bool) {
    activateAudio()
    prepareAudio()
    guard let player = blocked ? texture("block") : audio.first(where: { !$0.isPlaying }) ?? audio.first else { return }
    player.pan = Float(clamp(x / 4.115 - 1, -0.85, 0.85))
    player.volume = volume * Self.normalHitGain * Float(gain)
    player.currentTime = 0
    player.play()
  }

  func haptic(bounce: Bool) {
    if supportsHaptics {
      do {
        if haptics == nil {
          let engine = try CHHapticEngine()
          engine.isAutoShutdownEnabled = true
          engine.resetHandler = { [weak self, weak engine] in
            guard let self, let engine else { return }
            queue.async { if self.haptics === engine { self.haptics = nil } }
          }
          haptics = engine
        }
        try haptics?.start()
        let event = CHHapticEvent(eventType:.hapticTransient, parameters:[
          .init(parameterID:.hapticIntensity,value:bounce ? 0.25 : 0.75),
          .init(parameterID:.hapticSharpness,value:bounce ? 0.15 : 0.8)
        ],relativeTime:0)
        try haptics?.makePlayer(with:CHHapticPattern(events:[event],parameters:[])).start(atTime:0)
        return
      } catch { /* Fall back to a UIKit impact if the engine is interrupted. */ }
    }
    Task { @MainActor in UIImpactFeedbackGenerator(style:.light).impactOccurred() }
  }

  private var audiencePlayer: AVAudioPlayer?
  private var ovationPlayer: AVAudioPlayer?

  func applaudPoint(volume: Float) {
    activateAudio()
    audiencePlayer?.stop()
    audiencePlayer = texture("point-applause")
    audiencePlayer?.volume = volume * 0.50
    audiencePlayer?.currentTime = 0
    audiencePlayer?.play()
  }

  func endApplause() {
    audiencePlayer?.stop()
    audiencePlayer = nil
    ovationPlayer?.stop()
    ovationPlayer = nil
  }

  /// Follow the ceremony playhead, including pauses, scrubbing, and early dismissal.
  func updateOvation(at seconds: Double?, playing: Bool, volume: Float) {
    guard let seconds, seconds >= 0 else {
      ovationPlayer?.stop()
      ovationPlayer = nil
      return
    }
    guard playing else { ovationPlayer?.pause(); return }
    if ovationPlayer == nil {
      activateAudio()
      audiencePlayer?.stop()
      ovationPlayer = texture("match-ovation")
    }
    guard let player = ovationPlayer else { return }
    guard seconds < player.duration else { if player.isPlaying { player.stop() }; return }
    if !player.isPlaying || abs(player.currentTime - seconds) > 0.45 {
      player.currentTime = seconds
      player.volume = volume * 0.83
      player.play()
    }
  }

  func stop() {
    endApplause()
    audio.forEach { $0.stop() }
    textures.values.forEach { $0.forEach { $0.stop() } }
    if audioActive && lobby?.isPlaying != true {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      audioActive = false
    }
    haptics?.stop()
  }
}
