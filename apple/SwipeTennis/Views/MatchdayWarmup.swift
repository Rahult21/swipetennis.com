import SwiftUI

private enum WarmupFeed: Int, CaseIterable {
  case serve, forehand, backhand
  var title: String {
    switch self { case .serve: "Place your serve"; case .forehand: "Deep forehand"; case .backhand: "Backhand" }
  }
  var cue: String {
    switch self {
    case .serve: "Drag blue until at least half of it is inside mint. Lift your finger. When prompted, swipe forward to serve."
    case .forehand: "Swipe toward yellow on your right. As you move, swipe long and diagonally left across the net."
    case .backhand: "Swipe toward yellow on your left. As you move, swipe diagonally right across the net."
    }
  }
  @MainActor func load(into session: PracticeSession) {
    session.scene.engine.beginShotDemo(self == .serve ? .serveWide : .crosscourt,
      attempt: self == .forehand ? 1 : 0, demonstration: false, quickStart: true)
    session.scene.resetRallyPresentation()
    session.snapshot = session.scene.engine
    session.resume()
  }
}

/// Free rehearsal uses academy feeds without recording mastery, scores, or a match checkpoint.
struct MatchdayWarmup: View {
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var feed: WarmupFeed = .serve
  @StateObject private var session = PracticeSession(engine: PracticeEngine(settings: .init(surface: .hard)))
  var required = false
  let finish: () -> Void
  var body: some View {
    ZStack {
      LiveCourt(scene: session.scene, paused: session.paused)
        .ignoresSafeArea().accessibilityLabel(feed.cue)
        .accessibilityAction(named: "Aim serve wide") {
          if let target = session.scene.engine.demo?.target { session.scene.engine.aimServe(at: target, side: 0) }
        }
        .accessibilityAction(named: "Set blue target") { session.scene.engine.requestServe(0) }
        .accessibilityAction(named: "Swing toward blue") {
          let id = session.scene.engine.servePreparation?.tossID
          session.scene.engine.swingServe(Vec(x: 0, y: 82), side: 0, tossID: id)
        }
        .accessibilityAction(named: "Move toward yellow") { session.scene.engine.receiveAtGuide(0) }
        .accessibilityAction(named: "Swing crosscourt") {
          session.scene.engine.selectShotSwipe(Vec(x: feed == .forehand ? -44 : 44, y: -44), side: 0)
        }
      if !session.paused {
        HStack(alignment: .top) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Quick Start · \(feed.rawValue + 1) of \(WarmupFeed.allCases.count)").font(.caption.bold())
            Text(feed.title).font(.caption.bold()).accessibilityIdentifier("warmupFeed")
            if feed == .serve && session.snapshot.servePreparation?.pickedBlue == true {
              Text(session.snapshot.instruction.title).font(.caption2.bold())
                .accessibilityIdentifier("serveControlStatus")
            } else {
              Text(feed.cue).font(.caption2).fixedSize(horizontal: false, vertical: true)
            }
          }.frame(maxWidth: 230, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(.white).background(.black.opacity(0.43), in: RoundedRectangle(cornerRadius: 10))
            .padding(.top, 8).allowsHitTesting(false)
          Spacer()
          Button { session.pause() } label: { CourtControlIcon(symbol: "pause.fill") }
            .buttonStyle(.plain).accessibilityLabel("Pause Quick Start")
        }.padding(.horizontal, 7).frame(maxHeight: .infinity, alignment: .top)
      }
      if session.paused || session.snapshot.demo?.result != nil {
        ViewThatFits(in: .vertical) {
          warmupOptions
          ScrollView { warmupOptions }
        }
        .frame(maxWidth: 430).padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .padding(12)
      }
    }.statusBarHidden(true)
    .onAppear {
      session.scene.engine.settings.playerName = account.displayName
      session.scene.reduceMotion = reduceMotion
      feed.load(into: session)
    }
    .onDisappear { session.pause() }
    .onChange(of: phase) { _, newPhase in
      if newPhase != .active { session.pause() }
    }
  }
  private var warmupOptions: some View {
    VStack(spacing: 10) {
      Text(session.snapshot.demo?.result?.message ?? feed.title).font(.headline)
      Text(feed.cue).font(.subheadline)
      if session.paused && session.snapshot.demo?.result == nil {
        Button("Resume Quick Start", systemImage: "play.fill") { session.resume() }
          .buttonStyle(.borderedProminent)
      }
      HStack {
        Button("Try again") { feed.load(into: session) }.buttonStyle(.bordered)
        if session.snapshot.demo?.result?.success == true {
          Button(feed == .backhand ? "Finish Quick Start" : "Next shot") {
            if let next = WarmupFeed(rawValue: feed.rawValue + 1) {
              feed = next
              next.load(into: session)
            } else { finish() }
          }.buttonStyle(.borderedProminent).accessibilityIdentifier("warmupNext")
        }
      }
      if !required { Button("Close Quick Start") { dismiss() } }
    }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
  }
}
