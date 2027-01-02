import SpriteKit
import SwiftUI

struct ShotDemoLink: View {
  @EnvironmentObject private var demos: ShotDemoStore
  var body: some View {
    CourtMenuLink { ShotDemoHub() } label: {
      Label {
        VStack(alignment: .leading, spacing: 3) {
          Text("Tennis academy").font(.headline)
          Text(demos.progress.remaining.isEmpty ? "All lessons complete"
            : demos.progress.unlocksCourt ? "Watch a shot, then try it yourself" : "Finish five lessons to unlock custom matches")
            .font(.subheadline).foregroundStyle(.secondary)
        }
      } icon: { Image(systemName: "figure.tennis").foregroundStyle(TennisTheme.accent) }
    }.accessibilityIdentifier("guidedShotDemo")
  }
}

struct ShotDemoHub: View {
  @EnvironmentObject private var demos: ShotDemoStore
  @State private var selected: DemoLesson?
  private var count: Int { DemoLesson.allCases.count - demos.progress.remaining.count }
  var body: some View {
    CourtMenu(.list) {
      Section {
        Label("Learn every skill", systemImage: "figure.tennis").font(.title2.bold())
        Text("Watch first. One successful try finishes a lesson. After three tries you can move on either way.")
          .font(.subheadline).foregroundStyle(.secondary)
        ProgressView(value: Double(count), total: Double(DemoLesson.allCases.count))
        Text("\(count) of \(DemoLesson.allCases.count) lessons complete").font(.subheadline.weight(.semibold))
      } footer: {
        Text("Progress saves on this iPhone. You can replay a lesson anytime. Practice doesn’t affect your score.")
      }
      Section {
        Label(demos.progress.unlocksCourt ? "Custom matches unlocked" : "Finish lessons 1–5 to unlock custom matches",
          systemImage: demos.progress.unlocksCourt ? "lock.open.fill" : "lock.fill").font(.headline)
        Text("\(demos.progress.requiredCompletedCount) of 5 foundations complete")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      if let error = demos.storageError { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) } }
      if let next = demos.progress.next {
        Section {
          Button { selected = next } label: {
            Label("Continue with \(next.title.lowercased())", systemImage: "play.fill").font(.headline)
          }.accessibilityIdentifier("continueShotDemo")
        }
        Section("Up next") {
          ForEach(demos.progress.remaining) { lesson in
            Button { selected = lesson } label: {
              HStack(spacing: 12) {
                Image(systemName: lesson.symbol).frame(width: 26).foregroundStyle(TennisTheme.accent)
                VStack(alignment: .leading, spacing: 3) {
                  Text("\(lesson.number). \(lesson.title)").foregroundStyle(.primary)
                  if DemoLesson.courtEntrySkills.contains(lesson) {
                    Text("Required to take the court").font(.caption).foregroundStyle(.secondary)
                  }
                }
                Spacer()
                if demos.progress.mastery(lesson).attempts > 0 {
                  Text("Try \(demos.progress.mastery(lesson).attempts + 1) of \(DemoMastery.attemptLimit)")
                    .font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
              }.padding(.vertical, 4)
            }.accessibilityIdentifier("demoLesson_\(lesson.rawValue)")
          }
        }
      }
      if count > 0 {
        Section("Practice again") {
          ForEach(DemoLesson.allCases.filter { demos.progress.mastery($0).isComplete }) { lesson in
            Button { selected = lesson } label: {
              Label(lesson.title, systemImage: demos.progress.mastery(lesson).isMastered ? "checkmark.circle" : "arrow.clockwise")
            }.accessibilityIdentifier("reviewLesson_\(lesson.rawValue)")
          }
        }
      }
      AcademyRecommendation(owner:demos.profile) { selected = $0 }.id(demos.profile)
    }.listStyle(.insetGrouped).navigationTitle("Tennis academy")
      .onChange(of: demos.profile) { _, _ in selected = nil }
      .fullScreenCover(item: $selected) { lesson in
        ShotDemoFlowView(first: lesson)
      }
  }
}

struct ShotDemoFlowView: View {
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var demos: ShotDemoStore
  @State private var flow: DemoLessonFlow
  init(first: DemoLesson) { _flow = State(initialValue: DemoLessonFlow(first: first)) }
  var body: some View {
    NavigationStack {
      if let lesson = flow.current {
        ShotDemoLessonView(lesson: lesson, store: demos, onNext: { [completed = lesson] in
          guard flow.advance(after: completed, progress: demos.progress) else { return }
          if flow.current == nil { dismiss() }
        }).id(lesson.id)
      }
    }
  }
}

struct ShotDemoLessonView: View {
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @EnvironmentObject private var demos: ShotDemoStore
  @StateObject private var session: ShotDemoSession
  let onNext: () -> Void
  init(lesson: DemoLesson, store: ShotDemoStore, onNext: @escaping () -> Void) {
    _session = StateObject(wrappedValue: ShotDemoSession(lesson: lesson, store: store))
    self.onNext = onNext
  }
  private var run: ShotDemoRun? { session.snapshot.demo }
  private var watching: Bool { run?.demonstration == true }
  var body: some View {
    VStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 9) {
        HStack {
          Label(watching ? "Watch the motion" : session.completed ? "Lesson complete" : "Your turn",
            systemImage: watching ? "eye" : session.completed ? "checkmark.circle" : "hand.draw")
            .font(.subheadline.weight(.semibold)).foregroundStyle(TennisTheme.accent)
          Spacer()
          if !watching && !session.completed {
            let number = session.progress.attempts + (run?.result == nil ? 1 : 0)
            Text("Try \(number) of \(DemoMastery.attemptLimit)").font(.subheadline).monospacedDigit()
          }
        }
        if run?.result == nil {
          Text(session.snapshot.lessonCue).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
        if session.lesson.isFootwork {
          Text("\(run?.completedExchanges ?? 0) of \(ShotDemoRun.exchangesPerAttempt) returns and recoveries")
            .font(.caption.weight(.semibold)).monospacedDigit()
            .accessibilityIdentifier("demoExchangeProgress")
        }
        if let error = demos.storageError { Text(error).font(.caption).foregroundStyle(.red) }
      }.padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
      ZStack {
        LiveCourt(scene:session.scene,paused:session.paused)
          .accessibilityLabel("Demo court. \(session.snapshot.lessonCue)")
          .accessibilityAction(named: "Move to yellow") {
            session.input { engine in if let point = engine.contactGuide(0) { engine.tapCourt(0, at: point) } }
          }
          .accessibilityAction(named: "Return to white") {
            session.input { engine in if let point = engine.recoveryGuide(0) { engine.tapCourt(0, at: point) } }
          }
          .accessibilityAction(named: "Split step") { session.input { $0.beginSplit(0) } }
          .accessibilityAction(named: "Select the lesson shot") { selectAccessibleShot() }
          .accessibilityAction(named: "Follow the ball to the net") { session.input { $0.swipeCourt(0, delta: Vec(x: 0, y: -3)) } }
          .accessibilityAction(named: "Aim serve at the target") {
            session.input { engine in if let target = engine.demo?.target { engine.aimServe(at: target, side: 0) } }
          }
          .accessibilityAction(named: "Set blue target") { session.input { $0.requestServe(0) } }
          .accessibilityAction(named: "Swing toward blue") {
            session.input { $0.swingServe(Vec(x: 0, y: 82), side: 0, tossID: $0.servePreparation?.tossID) }
          }
        if session.paused {
          Color.black.opacity(0.3)
          Button("Resume demo", systemImage: "play.fill") { session.resume() }
            .buttonStyle(.borderedProminent).controlSize(.large)
        } else if let result = run?.result {
          VStack {
            Spacer()
            VStack(spacing: 6) {
              Label(session.completed && !result.success ? "Ready to move on" : result.message,
                systemImage: result.success ? "checkmark.circle.fill" : "lightbulb")
                .font(.headline).multilineTextAlignment(.center)
              Text(session.completed ? (result.success ? "Well played!" : "You can practice this skill again anytime.")
                : watching ? "Start when you’re ready. Watching doesn’t count as a try."
                : "Watch again or take another turn when you’re ready.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding(16).frame(maxWidth: .infinity).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
              .padding(16).accessibilityElement(children: .combine)
          }.allowsHitTesting(false)
        }
      }
    }.courtMenuSurface().navigationTitle(session.lesson.title).navigationBarTitleDisplayMode(.inline)
      .safeAreaInset(edge: .bottom) {
        HStack(spacing: 12) {
          if !session.completed {
            Button("Watch demo", systemImage: "eye") { session.begin(demonstration: true) }
              .buttonStyle(.bordered).accessibilityIdentifier("watchShotDemo")
          }
          if session.completed {
            Button(session.reviewing || demos.progress.next == nil ? "Finish" : "Next skill", systemImage: "arrow.right") {
              if session.reviewing { dismiss() } else { onNext() }
            }
              .buttonStyle(.borderedProminent).accessibilityIdentifier("nextDemoLesson")
          } else if watching || run?.result != nil {
            Button(watching ? "Your turn" : "Try again", systemImage: "play.fill") { session.begin(demonstration: false) }
              .buttonStyle(.borderedProminent).accessibilityIdentifier("tryDemoShot")
          } else {
            Text("Take your time").font(.subheadline).foregroundStyle(.secondary)
          }
        }.controlSize(.large).frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.vertical, 10).background(.bar)
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        ToolbarItem(placement: .topBarTrailing) {
          Button(session.paused ? "Resume" : "Pause", systemImage: session.paused ? "play.fill" : "pause.fill") {
            if session.paused { session.resume() } else { session.pause() }
          }.labelStyle(.iconOnly)
        }
      }
      .onAppear {
        session.scene.engine.settings.playerName = account.displayName
        session.scene.reduceMotion = reduceMotion
        UIApplication.shared.isIdleTimerDisabled = true
      }
      .onDisappear { session.stop(); UIApplication.shared.isIdleTimerDisabled = false }
      .onChange(of: scenePhase) { _, phase in
        if phase != .active { session.pause(); UIApplication.shared.isIdleTimerDisabled = false }
        else { UIApplication.shared.isIdleTimerDisabled = true }
      }
      .onChange(of: reduceMotion) { _, value in session.scene.reduceMotion = value }
      .sensoryFeedback(.success, trigger: session.progress.isMastered)
  }
  private func selectAccessibleShot() {
    session.input { engine in
      let opposite = engine.players[0].pos.x < PracticeEngine.width / 2 ? 1.0 : -1.0
      switch session.lesson.shot {
      case .cross: engine.selectShotSwipe(Vec(x: 40 * opposite, y: -40), side: 0)
      case .line: engine.selectShotSwipe(Vec(x: 0, y: -50), side: 0)
      case .angle: engine.selectShotSwipe(Vec(x: 50 * opposite, y: 0), side: 0)
      case .lob: engine.selectShotSwipe(Vec(x: 0, y: 50), side: 0)
      case .drop, .slice: engine.selectTouchShot(session.lesson.shot, side: 0, epoch: engine.shotGestureEpoch(0))
      }
    }
  }
}

private struct AcademyRecommendation: View {
  @AppStorage private var strength: String
  @AppStorage private var style: String
  let launch: (DemoLesson) -> Void
  init(owner: String, launch: @escaping (DemoLesson) -> Void) {
    _strength = AppStorage(wrappedValue:"Choose", "academy.strength."+owner)
    _style = AppStorage(wrappedValue:"Choose", "academy.style."+owner)
    self.launch = launch
  }
  private var drills: [DemoLesson] {
    let strengthDrill: DemoLesson
    switch strength {
    case "Serve": strengthDrill = .serveWide
    case "Return": strengthDrill = .secondReturn
    case "Split step": strengthDrill = .recoverySplit
    case "Backhand": strengthDrill = .downLine
    default: strengthDrill = .crosscourt
    }
    let styleDrill: DemoLesson = style == "Net play" ? .approachVolley : style == "Patient rallies" ? .rallyRecovery : .shortAngle
    return [strengthDrill,styleDrill]
  }
  var body: some View {
    Section("Practice for your game") {
      Picker("Strongest skill",selection:$strength) {
        ForEach(["Choose","Serve","Return","Split step","Forehand","Backhand"],id:\.self) { Text($0) }
      }
      Picker("Preferred style",selection:$style) {
        ForEach(["Choose","Net play","Patient rallies","Attacking baseline"],id:\.self) { Text($0) }
      }
      if strength != "Choose" && style != "Choose" {
        ForEach(drills) { drill in Button("Practice " + drill.title.lowercased()) { launch(drill) } }
      }
    }
  }
}
