import SwiftUI

/// First launch remembers the current step. Replays from Practice have
/// their own attempt budget and never overwrite onboarding or match saves.
struct MatchdayWarmup: View {
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.scenePhase) private var phase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage("quickStartProgressV2") private var saved = Data()
  @State private var progress = WarmupProgress()
  @StateObject private var session = PracticeSession(engine: PracticeEngine(settings: .init(surface: .hard)))
  var required = false
  let finish: () -> Void

  private var feed: WarmupFeed { progress.feed }
  private var run: ShotDemoRun? { session.snapshot.demo }
  private var watching: Bool { run?.demonstration == true }
  private var nextTitle: String { feed.next == nil ? "Finish Quick Start" : "Next shot" }
  private var attempt: Int { min(progress.tries.attempts + 1, DemoMastery.attemptLimit) }
  private var tip: String {
    switch feed {
    case .serve: "Drag blue onto mint and lift. Then swipe up from your player."
    case .forehand: "Swipe right and lift. Make a new swipe up and left."
    case .backhand: "Swipe left and lift. Make a new swipe up and right."
    }
  }

  var body: some View {
    ZStack {
      LiveCourt(scene: session.scene, paused: session.paused)
        .ignoresSafeArea().accessibilityLabel(session.snapshot.lessonCue)
        .accessibilityHidden(session.paused || watching || run?.result != nil)
        .accessibilityAction(named: "Aim serve wide") {
          if let target = session.scene.engine.demo?.target { session.scene.engine.aimServe(at: target, side: 0) }
        }
        .accessibilityAction(named: "Swing toward blue") {
          let id = session.scene.engine.servePreparation?.tossID
          session.scene.engine.swingServe(Vec(x: 0, y: 82), side: 0, tossID: id)
        }
        .accessibilityAction(named: "Move toward yellow") { session.scene.engine.receiveAtGuide(0) }
        .accessibilityAction(named: "Swing crosscourt") {
          session.scene.engine.selectShotSwipe(Vec(x: feed == .forehand ? -44 : 44, y: -44), side: 0)
        }
      if session.paused || run?.result != nil {
        ViewThatFits(in: .vertical) {
          options
          ScrollView { options }
        }
        .frame(maxWidth: 400).padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(14)
      } else {
        VStack {
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
              Text("Quick Start · \(feed.rawValue + 1) of \(WarmupFeed.allCases.count)").font(.caption.bold())
              Text(feed.title).font(.headline).accessibilityIdentifier("warmupFeed")
              Text(session.snapshot.lessonCue).font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(feed == .serve ? "serveControlStatus" : "warmupCue")
            }.frame(maxWidth: 268, alignment: .leading).padding(12)
              .foregroundStyle(.white).background(.black.opacity(0.74), in: RoundedRectangle(cornerRadius: 14))
              .allowsHitTesting(false)
            Spacer()
            Button { session.pause() } label: { CourtControlIcon(symbol: "pause.fill") }
              .buttonStyle(.plain).accessibilityLabel("Pause Quick Start")
          }
          Spacer()
          HStack {
            if watching {
              Label("Watch first", systemImage: "eye.fill")
              Button("Your turn") { start(watch: false) }.buttonStyle(.borderedProminent)
                .accessibilityIdentifier("warmupPlay")
            } else {
              Text("Your turn · \(attempt) of \(DemoMastery.attemptLimit)")
              Button("Watch again") { start(watch: true) }.buttonStyle(.bordered)
            }
          }.font(.subheadline.bold()).padding(.horizontal, 14).padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
        }.padding(.horizontal, 10).padding(.vertical, 6)
      }
    }.statusBarHidden(true)
    .onAppear {
      guard run == nil else { return }
      if required, let restored = try? JSONDecoder().decode(WarmupProgress.self, from: saved) {
        progress = restored
        if progress.tries.isComplete { advance(); return }
      }
      start(watch: true)
    }
    .onChange(of: run?.result) { _, result in
      guard let result, result.id == run?.id, progress.record(result, for: feed) else { return }
      save()
    }
    .onDisappear { session.pause() }
    .onChange(of: phase) { _, newPhase in
      if newPhase != .active && run?.result == nil { session.pause() }
    }
    .onChange(of: reduceMotion) { _, value in session.scene.reduceMotion = value }
  }

  private var options: some View {
    VStack(spacing: 12) {
      Text(feed.title).font(.subheadline.bold()).accessibilityIdentifier("warmupFeed")
      if session.paused {
        Text(tip)
        Button("Resume Quick Start", systemImage: "play.fill") { session.resume() }.buttonStyle(.borderedProminent)
        Button("Skip this shot") { advance() }
      } else if watching {
        Text(tip).font(.headline)
        Text("Take your time. You can watch again whenever you need.").font(.subheadline)
        Button("Your turn") { start(watch: false) }.buttonStyle(.borderedProminent)
          .accessibilityIdentifier("warmupPlay")
        Button("Watch again") { start(watch: true) }
      } else if progress.tries.isComplete {
        Text(progress.tries.isMastered ? "Nice shot!" : "Let’s keep going.").font(.title2.bold())
        Text(progress.tries.isMastered ? (feed.next?.title ?? "You’re ready to play.") :
          "You can revisit this shot anytime in Practice → Quick Start.").font(.subheadline)
        Button(nextTitle) { advance() }.buttonStyle(.borderedProminent).accessibilityIdentifier("warmupNext")
      } else {
        Text(run?.result?.message ?? tip).font(.headline)
        Button("Try \(attempt) of \(DemoMastery.attemptLimit)") { start(watch: false) }
          .buttonStyle(.borderedProminent).accessibilityIdentifier("warmupRetry")
        HStack(spacing: 24) {
          Button("Watch again") { start(watch: true) }
          Button("Skip this shot") { advance() }
        }
      }
      if !required { Button("Close Quick Start", action: finish) }
    }.controlSize(.large).frame(maxWidth: .infinity).multilineTextAlignment(.center)
  }

  private func start(watch: Bool) {
    guard !progress.tries.isComplete else { return }
    session.scene.engine.settings.playerName = account.displayName
    session.scene.reduceMotion = reduceMotion
    session.scene.engine.beginShotDemo(feed.lesson, attempt: feed.feedSide, demonstration: watch, quickStart: true)
    session.scene.resetRallyPresentation()
    session.snapshot = session.scene.engine
    session.resume()
  }
  private func save() {
    if required, let data = try? JSONEncoder().encode(progress) { saved = data }
  }
  private func advance() {
    guard feed.next != nil else {
      if required { saved = Data() }
      finish()
      return
    }
    progress.advance()
    save()
    start(watch: true)
  }
}
