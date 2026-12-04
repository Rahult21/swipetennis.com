import AVFoundation
import SwiftUI

struct NamePronunciationView: View {
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.scenePhase) private var scenePhase
  @ObservedObject private var media = LocalPlayerMedia.shared
  @StateObject private var recording = PronunciationRecorder()
  @AppStorage("usePersonalScoreRecording") private var usePersonalRecording = false
  @State private var confirmRemoval = false

  var body: some View {
    CourtMenu(.form) {
      Section {
        LabeledContent("Player", value: account.displayName)
        Button(recording.isRecording ? "Stop and Save" : media.nameRecording == nil ? "Record My Name" : "Record Again",
               systemImage: recording.isRecording ? "stop.circle.fill" : "mic") {
          if recording.isRecording {
            recording.finish()
          } else {
            Task { await recording.start(owner: account.owner) }
          }
        }
        .disabled(recording.requesting)
        .accessibilityIdentifier("recordPronunciation")
        if let url = media.nameRecording {
          Toggle("Include my recording in score calls", isOn:$usePersonalRecording)
          Button(recording.isPlaying ? "Stop Preview" : "Play Recording", systemImage: recording.isPlaying ? "stop.fill" : "play.fill") {
            recording.preview(url)
          }.disabled(recording.isRecording).accessibilityIdentifier("playPronunciation")
          Button("Delete Recording", role: .destructive) { confirmRemoval = true }
            .disabled(recording.isRecording)
        }
      } footer: {
        Text("The umpire calls scores in one voice. Turn on your recording to hear your own voice for your name. The recording stays on this iPhone.")
      }
      if let error = recording.error {
        Text(error).foregroundStyle(.red)
      }
    }
    .navigationTitle("Name pronunciation")
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: account.owner) { _, _ in recording.cancel() }
    .onChange(of: scenePhase) { _, scene in if scene == .background { recording.cancel() } }
    .onDisappear { recording.cancel() }
    .confirmationDialog("Delete this pronunciation?", isPresented: $confirmRemoval, titleVisibility: .visible) {
      Button("Delete Recording", role: .destructive) { recording.remove(owner: account.owner) }
    }
  }
}

@MainActor private final class PronunciationRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
  @Published private(set) var isRecording = false
  @Published private(set) var isPlaying = false
  @Published private(set) var requesting = false
  @Published private(set) var error: String?
  private var recorder: AVAudioRecorder?
  private var player: AVAudioPlayer?
  private var previewClock: Task<Void, Never>?
  private var take: (file: URL, owner: String)?
  private var priorAudio: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
  private var requestID = UUID()

  func start(owner: String) async {
    guard !requesting, recorder == nil else { return }
    stopPreview()
    error = nil
    requesting = true
    let id = UUID()
    requestID = id
    let allowed = await AVAudioApplication.requestRecordPermission()
    guard requestID == id else { return }
    requesting = false
    guard allowed else {
      error = "Allow microphone access in iPhone Settings to record your name."
      return
    }

    let audio = AVAudioSession.sharedInstance()
    priorAudio = (audio.category, audio.mode, audio.categoryOptions)
    let url = FileManager.default.temporaryDirectory.appending(path: "pronunciation-\(id.uuidString).m4a")
    take = (url, owner)
    do {
      try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers])
      try audio.setActive(true)
      let input = try AVAudioRecorder(url: url, settings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 32_000,
        AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
      ])
      input.delegate = self
      guard input.prepareToRecord(), input.record(forDuration: 4) else { throw RecordingError.microphone }
      recorder = input
      isRecording = true
    } catch {
      cancel()
      self.error = error.localizedDescription
    }
  }

  func finish() { recorder?.stop() }

  func cancel() {
    requestID = UUID()
    requesting = false
    recorder?.delegate = nil
    recorder?.stop()
    clearTake()
    stopPreview()
  }

  private func clearTake() {
    recorder = nil
    isRecording = false
    if let take { try? FileManager.default.removeItem(at: take.file) }
    take = nil
    if let (category, mode, options) = priorAudio {
      try? AVAudioSession.sharedInstance().setCategory(category, mode: mode, options: options)
      priorAudio = nil
    }
  }

  func preview(_ url: URL) {
    if isPlaying { stopPreview(); return }
    error = nil
    do {
      let player = try AVAudioPlayer(contentsOf: url)
      guard player.play() else { throw RecordingError.unreadable }
      self.player = player
      isPlaying = true
      previewClock = Task { [weak self] in
        try? await Task.sleep(for: .seconds(player.duration + 0.15))
        if !Task.isCancelled { self?.stopPreview() }
      }
    } catch { self.error = error.localizedDescription }
  }

  private func stopPreview() {
    previewClock?.cancel()
    previewClock = nil
    player?.stop()
    player = nil
    isPlaying = false
  }

  func remove(owner: String) {
    stopPreview()
    do { try LocalPlayerMedia.shared.removeName(owner: owner); error = nil }
    catch { self.error = error.localizedDescription }
  }

  nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
    Task { @MainActor [weak self] in
      guard let self, self.recorder === recorder, let take else { return }
      defer { clearTake() }
      do {
        guard flag, try AVAudioPlayer(contentsOf: take.file).duration >= 0.25 else { throw RecordingError.unreadable }
        try LocalPlayerMedia.shared.saveName(from: take.file, owner: take.owner)
      } catch { self.error = error.localizedDescription }
    }
  }

  private enum RecordingError: LocalizedError {
    case microphone, unreadable
    var errorDescription: String? {
      switch self {
      case .microphone: "The microphone could not start. Try recording again."
      case .unreadable: "No usable recording was captured. Say your name before tapping Stop and Save."
      }
    }
  }
}
