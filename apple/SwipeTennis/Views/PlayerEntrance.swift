import SwiftUI

/// The native launch image includes the empty track. SwiftUI fills that same
/// track during launch and subsequent screen changes.
private struct PlayerLoading: View {
  let start: Date
  static let duration = 1.4

  var body: some View {
    ZStack {
      Color("LoadingCourt")
      Image("LoadingPlayer").resizable().frame(width:144,height:172)
        .overlay(alignment:.bottomLeading) {
          TimelineView(.animation(minimumInterval:1.0/30)) { tick in
            let fraction = min(1,max(0,tick.date.timeIntervalSince(start)/Self.duration))
            Capsule().fill(Color(red:0.83,green:0.96,blue:0.34))
              .frame(width:96*fraction,height:3)
              .frame(width:96,alignment:.leading)
          }.padding(.leading,24).padding(.bottom,4)
        }
    }.ignoresSafeArea().accessibilityElement(children:.ignore)
      .accessibilityLabel("Loading").accessibilityIdentifier("playerLoading")
  }
}

extension View {
  func playerEntrance(deferPlayback: Bool = false) -> some View {
    modifier(PlayerEntrance(deferPlayback:deferPlayback))
  }
}

private struct PlayerEntrance: ViewModifier {
  let deferPlayback: Bool
  @State private var ready = false
  @State private var start = Date.now

  func body(content: Content) -> some View {
    ZStack {
      if ready || !deferPlayback {
        content.accessibilityHidden(!ready)
      }
      if !ready { PlayerLoading(start:start).contentShape(Rectangle()).accessibilityAddTraits(.isModal) }
    }
    .task {
      guard !ready else { return }
      start = .now
      do { try await Task.sleep(for:.seconds(PlayerLoading.duration)) } catch { return }
      ready = true
    }
    .onDisappear { if !deferPlayback { ready = false } }
  }
}
