import AVFoundation
import CoreHaptics
import CoreMotion
import GameController
import OSLog
import UIKit

@MainActor final class Immersion {
  static let shared = Immersion()
  private let playback = CourtFeedbackPlayback()
  private var impacts: (racket: UIImpactFeedbackGenerator, bounce: UIImpactFeedbackGenerator)?
  private var hapticEngine: CHHapticEngine?
  private var greetingPlayer: AVAudioPlayer?
  private var matchVoices = MatchVoiceRotation()
  private let scoreVoice = CourtScoreVoice()
  private var lastOvation: (time: Double, playing: Bool, longRally: Bool)?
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
    scoreVoice.onPlaybackChanged = { [playback] speaking in
      playback.queue.async { playback.setScoreSpeaking(speaking) }
    }
  }

  private var voiceGeneration = 0
  private var speaker: AthleteModel?
  private var voiceMouth: LobbyMouth?
  private var finishedAt: Double?

  func isSpeaking(inLobby athlete: AthleteModel) -> Bool {
    speaker == athlete && voiceMouth != nil
  }

  func lobbyExpression(for athlete: AthleteModel, elapsed: Double) -> LobbyExpression {
    let current = speaker == athlete
    let end = current ? finishedAt.map { ProcessInfo.processInfo.systemUptime - $0 } : nil
    return .sample(elapsed:elapsed,mouth:current ? voiceMouth : nil,afterLine:end)
  }

  func playLobbyVoice(for athlete: AthleteModel) {
    let level = soundEnabled ? volume : 0
    voiceGeneration += 1
    let generation = voiceGeneration
    speaker = athlete
    voiceMouth = nil
    finishedAt = nil
    playback.queue.async { [playback] in
      playback.playLobbyVoice(for:athlete,volume:level) { mouth in
        Task { @MainActor in
          let audio = Immersion.shared
          guard audio.voiceGeneration == generation else { return }
          audio.voiceMouth = mouth
          if mouth == nil { audio.finishedAt = ProcessInfo.processInfo.systemUptime }
        }
      }
    }
  }

  func setLobbyVoiceVolume(_ gain: Float) {
    playback.queue.async { [playback] in playback.setLobbyVoiceVolume(gain) }
  }

  func stopLobbyVoice() {
    voiceGeneration += 1
    speaker = nil
    voiceMouth = nil
    finishedAt = nil
    playback.queue.async { [playback] in playback.stopLobbyVoice() }
  }

  func setLobbyGain(_ gain: Float) {
    let level = soundEnabled ? gain : 0
    playback.queue.async { [playback] in playback.setLobbyGain(level) }
  }

  private func impactGenerators(in view: UIView?) -> (racket: UIImpactFeedbackGenerator, bounce: UIImpactFeedbackGenerator) {
    let host = view?.window ?? view
    if let impacts {
      if #available(iOS 17.5, *), let host, impacts.racket.view !== host {
        host.addInteraction(impacts.racket)
        host.addInteraction(impacts.bounce)
      }
      return impacts
    }
    let pair: (racket: UIImpactFeedbackGenerator, bounce: UIImpactFeedbackGenerator)
    if #available(iOS 17.5, *), let host {
      pair = (.init(style:.light,view:host), .init(style:.light,view:host))
    } else {
      pair = (.init(style:.light), .init(style:.light))
    }
    impacts = pair
    return pair
  }

  func prepareCourtFeedback(in view: UIView) {
    if hapticsEnabled {
      let impacts = impactGenerators(in:view)
      if CHHapticEngine.capabilitiesForHardware().supportsHaptics {
        do { try courtHapticEngine().start() } catch { hapticEngine = nil }
      }
      impacts.racket.prepare()
      impacts.bounce.prepare()
    }
    guard soundEnabled else { return }
    playback.queue.async { [playback] in playback.prepareAudio() }
  }

  private func playHit(x: Double, gain: Double, blocked: Bool) {
    guard soundEnabled else { return }
    let level = volume
    playback.queue.async { [playback] in playback.playHit(x:x,gain:gain,volume:level,blocked:blocked) }
  }

  private func courtHapticEngine() throws -> CHHapticEngine {
    if let hapticEngine { return hapticEngine }
    let engine = try CHHapticEngine()
    engine.playsHapticsOnly = true
    engine.isAutoShutdownEnabled = true
    hapticEngine = engine
    return engine
  }

  private func racketImpact(_ intensity: Double, in view: UIView?) {
    if CHHapticEngine.capabilitiesForHardware().supportsHaptics {
      do {
        let engine = try courtHapticEngine()
        try engine.start()
        let event = CHHapticEvent(eventType: .hapticTransient, parameters: [
          .init(parameterID: .hapticIntensity, value: Float(intensity)),
          .init(parameterID: .hapticSharpness, value: 0.48),
        ], relativeTime: 0)
        let pattern = try CHHapticPattern(events: [event], parameters: [])
        try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        return
      } catch { hapticEngine = nil }
    }
    let generator = impactGenerators(in: view).racket
    generator.impactOccurred(intensity: intensity)
    generator.prepare()
  }

  func hit(bounce: Bool = false, x: Double = 4.115, gain: Double = 1, blocked: Bool = false,
           hapticIntensity: Double? = nil, in view: UIView? = nil) {
    if hapticsEnabled {
      if bounce {
        let generator = impactGenerators(in: view).bounce
        generator.impactOccurred(intensity: 0.14)
        generator.prepare()
      } else if let hapticIntensity {
        racketImpact(hapticIntensity, in: view)
      }
    }
    if !bounce { playHit(x:x,gain:gain,blocked:blocked) }
  }

  func announce(_ cue: RefereeCall, official: CourtOfficial = .woman) {
    guard soundEnabled else { return }
    let level = cue == .out ? volume * 0.72 : volume
    let recording = cue.recording(for:official)
    let sequential = cue != .out && cue != .doubleFault
    playback.queue.async { [playback] in playback.announce(recording, volume:level, sequential:sequential) }
  }

  func skipTossAudio() {
    playback.queue.async { [playback] in playback.stopOpeningCalls() }
  }

  func announceWelcome(for match: UUID) {
    guard let recording = matchVoices.opening(for:match) else { return }
    let official = MatchOfficial(session:match)
    let welcome = official.welcome(recording)
    if official.voice == .woman {
      guard soundEnabled, scoreVoiceEnabled else { return }
      let level = volume
      playback.queue.async { [playback] in
        playback.announce(welcome,volume:level,sequential:true)
      }
    } else { announceMatchOpening(welcome) }
  }

  func announceMatchOpening(_ recording: String) {
    guard soundEnabled, scoreVoiceEnabled else { return }
    let level = volume
    playback.queue.async { [playback] in
      playback.announce(recording, volume:level, sequential:true, subdirectory:"MatchVoices")
    }
  }

  func handshake(for match: UUID, automatic: Bool) -> (dialogue: HandshakeDialogue?, speaks: Bool) {
    matchVoices.handshake(for:match,automatic:automatic)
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

  func updateOvation(at seconds: Double?, playing: Bool, longRally: Bool = false) {
    guard let seconds, seconds >= 0, soundEnabled else {
      guard lastOvation != nil else { return }
      lastOvation = nil
      playback.queue.async { [playback] in playback.updateOvation(at:nil,playing:false,volume:0) }
      return
    }
    // The audio device keeps its own playhead. Check drift ten times a second
    // and send pause, resume and seeks immediately.
    if let last = lastOvation, last.playing == playing, last.longRally == longRally,
       seconds >= last.time, seconds-last.time < 0.10 { return }
    lastOvation = (seconds,playing,longRally)
    let level = volume
    playback.queue.async { [playback] in playback.updateOvation(at:seconds,playing:playing,volume:level,longRally:longRally) }
  }

  func point(_ match: TennisMatch? = nil) {
    if hapticsEnabled { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    if let match, UserDefaults.standard.bool(forKey: "voice") {
      scoreVoice.play(ScoreAudio.manual(match), volume: 1)
    }
  }
  var scoreVoiceEnabled: Bool { UserDefaults.standard.object(forKey: "matchScoreVoice") as? Bool ?? true }

  func announceScore(_ game: PracticeEngine, localSide: Int) {
    guard soundEnabled, volume > 0, scoreVoiceEnabled else { return }
    let recording = UserDefaults.standard.bool(forKey:"usePersonalScoreRecording")
      ? LocalPlayerMedia.shared.nameRecording : nil
    scoreVoice.announce(CourtScoreCall(game.scoring), localSide:localSide, recording:recording, volume:volume)
  }

  func speakGreeting(_ recording: String, offset: TimeInterval) {
    stopGreeting()
    guard soundEnabled, scoreVoiceEnabled, volume > 0,
          let url = Bundle.main.url(forResource:recording, withExtension:"wav", subdirectory:"MatchVoices"),
          let clip = try? AVAudioPlayer(contentsOf: url), offset < clip.duration else { return }
    clip.currentTime = max(0, offset)
    clip.volume = volume
    if clip.play() {
      greetingPlayer = clip
      let remaining = clip.duration-clip.currentTime
      playback.queue.async { [playback] in playback.duckCrowd(for:remaining) }
    }
  }

  func stopGreeting() {
    greetingPlayer?.stop()
    greetingPlayer = nil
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
    scoreVoice.stop()
    stopGreeting()
    lastOvation = nil
    playback.queue.async { [playback] in playback.stop() }
  }
}

/// The audio session and sample players are owned by
/// one serial queue. Starting hardware or opening a clip never holds a court tick.
private final class CourtFeedbackPlayback: @unchecked Sendable {
  let queue = DispatchQueue(label:"com.swipetennis.court-feedback",qos:.userInitiated)
  private var audio: [AVAudioPlayer] = []
  private var textures: [String:[AVAudioPlayer]] = [:]
  private var audioActive = false
  private func texture(_ file: String, subdirectory: String? = nil) -> AVAudioPlayer? {
    if textures[file] == nil, let url = Bundle.main.url(forResource:file,withExtension:"wav",subdirectory:subdirectory) {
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

  // AVAudioPlayer's averaged meter holds peaks across consonants. Read
  // short windows once on the audio queue and use the actual playback
  // position to follow syllables even if rendering skips a frame.
  private static func speechPower(_ url: URL) -> [Float] {
    guard let file = try? AVAudioFile(forReading:url) else { return [] }
    let frames = AVAudioFrameCount(file.processingFormat.sampleRate/40)
    guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:frames),
          let channel = buffer.floatChannelData?[0] else { return [] }
    var samples: [Float] = []
    while file.framePosition < file.length {
      do { try file.read(into:buffer,frameCount:frames) } catch { return [] }
      let count = Int(buffer.frameLength)
      guard count > 0 else { break }
      var energy: Float = 0
      for i in 0..<count { energy += channel[i]*channel[i] }
      samples.append(10*log10(max(1e-9,energy/Float(count))))
    }
    return samples
  }

  private var lobbyVoice: AVAudioPlayer?
  private var voiceMeter: DispatchSourceTimer?
  private var lobbyQuotes = LobbyQuotes()

  func playLobbyVoice(for athlete: AthleteModel, volume: Float, report: @escaping @Sendable (LobbyMouth?) -> Void) {
    stopLobbyVoice()
    var resource = lobbyQuotes.next(for:athlete)
    #if targetEnvironment(simulator)
    if ProcessInfo.processInfo.environment["SWIPETENNIS_TEST_VOICE"] == "YES" {
      resource = athlete.isWoman ? "lobby-female-3" : "lobby-male-3"
    }
    #endif
    guard volume > 0,
          let url = Bundle.main.url(forResource:resource,withExtension:"wav"),
          let clip = try? AVAudioPlayer(contentsOf: url) else { return }
    activateAudio()
    clip.volume = volume
    let levels = Self.speechPower(url)
    let track = LobbySpeechTrack(recording:resource,duration:clip.duration)
    clip.isMeteringEnabled = levels.isEmpty
    guard clip.play() else { return }
    lobbyVoice = clip
    let meter = DispatchSource.makeTimerSource(queue:queue)
    meter.schedule(deadline:.now(),repeating:.milliseconds(16),leeway:.milliseconds(2))
    meter.setEventHandler { [weak self] in
      guard let self, let player = self.lobbyVoice else { return }
      guard player.isPlaying else {
        self.stopLobbyVoice()
        report(nil)
        return
      }
      // Lead by one display frame plus lip smoothing. Always read the
      // playback clock so a slow frame never shifts the rest of the quote.
      let time = player.currentTime+0.035
      let power: Float
      if levels.isEmpty {
        player.updateMeters()
        power = player.averagePower(forChannel:0)
      } else {
        let index = Int(time*40)
        power = levels.indices.contains(index) ? levels[index] : -100
      }
      report(track?.sample(at:time,power:power) ?? .metered(power))
    }
    voiceMeter = meter
    meter.resume()
  }

  func setLobbyVoiceVolume(_ gain: Float) { lobbyVoice?.volume = gain }

  func stopLobbyVoice() {
    voiceMeter?.cancel()
    voiceMeter = nil
    lobbyVoice?.stop()
    lobbyVoice = nil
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

  private let refereeLog = Logger(subsystem:"com.swipetennis.app",category:"Referee")
  func stopOpeningCalls() {
    for (name, players) in textures where name.hasPrefix("toss-") || name.hasPrefix("match-open-") || name == "umpire-good-luck-both" {
      players.forEach { $0.stop() }
    }
    refereeEnd = 0
  }

  private var refereeEnd: TimeInterval = 0

  func announce(_ recording: String, volume: Float, sequential: Bool, subdirectory: String? = nil) {
    guard volume > 0 else { return }
    activateAudio()
    guard let call = texture(recording,subdirectory:subdirectory) else { return }
    call.volume = volume
    call.currentTime = 0
    let now = call.deviceCurrentTime
    let start = sequential && refereeEnd > now ? refereeEnd + 0.07 : now
    let started = start == now ? call.play() : call.play(atTime:start)
    if started {
      if sequential { refereeEnd = start + call.duration }
      duckCrowd(for:start-now+call.duration)
      refereeLog.debug("Playing \(recording,privacy:.public)")
    }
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

  private var audiencePlayer: AVAudioPlayer?
  private var ovationPlayer: AVAudioPlayer?
  private var playingLongRally = false
  private var pointCrowdGain: Float = 0
  private var ovationGain: Float = 0
  private var scoreSpeaking = false
  private var speechEndsAt = DispatchTime.now()
  private var restoreCrowd: DispatchWorkItem?
  private var crowdFactor: Float { scoreSpeaking || DispatchTime.now() < speechEndsAt ? 0.54 : 1 }

  private func mixCrowd() {
    let factor = crowdFactor
    let fade = factor < 1 ? 0.08 : 0.26
    audiencePlayer?.setVolume(pointCrowdGain*factor,fadeDuration:fade)
    ovationPlayer?.setVolume(ovationGain*factor,fadeDuration:fade)
  }

  func setScoreSpeaking(_ speaking: Bool) {
    scoreSpeaking = speaking
    mixCrowd()
  }

  func duckCrowd(for duration: TimeInterval) {
    speechEndsAt = max(speechEndsAt,.now()+duration)
    mixCrowd()
    restoreCrowd?.cancel()
    let restore = DispatchWorkItem { [weak self] in self?.mixCrowd() }
    restoreCrowd = restore
    queue.asyncAfter(deadline:speechEndsAt,execute:restore)
  }

  func applaudPoint(volume: Float) {
    activateAudio()
    audiencePlayer?.stop()
    audiencePlayer = texture("point-applause")
    pointCrowdGain = volume * 0.50
    audiencePlayer?.volume = pointCrowdGain*crowdFactor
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
  func updateOvation(at seconds: Double?, playing: Bool, volume: Float, longRally: Bool = false) {
    guard let seconds, seconds >= 0 else {
      ovationPlayer?.stop()
      ovationPlayer = nil
      return
    }
    guard playing else { ovationPlayer?.pause(); return }
    if ovationPlayer == nil || longRally != playingLongRally {
      activateAudio()
      ovationPlayer?.stop()
      playingLongRally = longRally
      audiencePlayer?.stop()
      ovationPlayer = texture(longRally ? "rally-applause" : "match-ovation")
    }
    guard let player = ovationPlayer else { return }
    guard seconds < player.duration else { if player.isPlaying { player.stop() }; return }
    if !player.isPlaying || abs(player.currentTime - seconds) > 0.45 {
      player.currentTime = seconds
      ovationGain = volume * 0.83
      player.volume = ovationGain*crowdFactor
      player.play()
    }
  }

  func stop() {
    refereeEnd = 0
    scoreSpeaking = false
    speechEndsAt = .now()
    restoreCrowd?.cancel()
    restoreCrowd = nil
    endApplause()
    audio.forEach { $0.stop() }
    textures.values.forEach { $0.forEach { $0.stop() } }
    if audioActive && lobby?.isPlaying != true {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      audioActive = false
    }
  }
}
