import SwiftUI
import UIKit

struct AppLaunchScreen: View {
  let onFinish: () -> Void
  @State private var start = Date.now
  private let duration = 1.8
  @Environment(\.scenePhase) private var phase
  @AppStorage("lobbyMusic") private var music = true
  @AppStorage("sound") private var sound = true
  @AppStorage("courtVolume") private var volume = 0.3
  @AppStorage("completedQuickStartV1") private var completedQuickStart = false

  var body: some View {
    LaunchArtwork(portrait: LaunchPortrait.current)
      .overlay(alignment: .bottom) {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
          let fraction = min(1, max(0, tick.date.timeIntervalSince(start) / duration))
          Capsule()
            .fill(Color(white: 0.15).opacity(0.82))
            .overlay(alignment: .leading) {
              Capsule()
                .fill(Color(red: 0.83, green: 0.96, blue: 0.34))
                .frame(width: 96 * fraction)
            }
            .frame(width: 96, height: 4)
        }
        .padding(.bottom, 48)
      }
      .ignoresSafeArea()
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Loading")
      .accessibilityAddTraits(.isModal)
      .accessibilityIdentifier("playerLoading")
      .onChange(of: phase, initial: true) { _, state in
        let gain = state == .active && music && sound ? Float(volume * 0.4) : 0
        Immersion.shared.setLobbyGain(gain, launching: true)
      }
      .task {
        start = .now
        do { try await Task.sleep(for: .seconds(duration)) } catch { return }
        // The home screen takes over playback. Quick Start has its own court audio.
        if !completedQuickStart { Immersion.shared.setLobbyGain(0) }
        onFinish()
      }
  }
}

private enum LaunchPortrait {
  case original, alternate

  // A static choice stays fixed for this process, including scene rebuilds.
  // Persist the next slot so every five cold launches show both portraits.
  static let current: Self = {
    let defaults = UserDefaults.standard
    let key = "launchPortraitSlot"
    let cycle: [Self] = [.original, .original, .alternate, .original, .alternate]
    let stored = defaults.integer(forKey: key)
    let slot = cycle.indices.contains(stored) ? stored : 0
    defaults.set((slot + 1) % cycle.count, forKey: key)
    return cycle[slot]
  }()
}

private struct LaunchArtwork: View {
  let portrait: LaunchPortrait

  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let aspect = size.width / max(1, size.height)
      let landscape = aspect > 1
      let original = landscape ? "CourtLaunchLandscape.jpg" : "CourtLaunchPortrait.jpg"
      let alternateName = landscape ? "CourtLaunchAlternateLandscape.png"
        : aspect >= 0.67 ? "CourtLaunchAlternate.png" : "CourtLaunchAlternatePortrait.png"
      let alternate = portrait == .alternate ? UIImage(named: alternateName) : nil
      if let image = alternate ?? UIImage(named: original) {
        let imageAspect = image.size.width / image.size.height
        // In tablet and split-screen windows, extend the artwork behind the
        // composition when filling the window would cut away a court.
        let fillRatio = min(aspect / imageAspect, imageAspect / aspect)
        let extendEdges = fillRatio < (alternate == nil ? 0.89 : 0.90)
        ZStack {
          if extendEdges {
            Image(uiImage: image)
              .resizable()
              .scaledToFill()
              .frame(width: size.width, height: size.height)
              .scaleEffect(1.2)
              .blur(radius: min(size.width, size.height) * 0.045)
              .clipped()
          }
          Image(uiImage: image)
            .resizable()
            .aspectRatio(contentMode: extendEdges ? .fit : .fill)
            .frame(width: size.width, height: size.height,
                   alignment: alternate != nil && landscape && aspect > imageAspect ? .top : .center)
        }
      }
    }
    .background(Color(red: 0.035, green: 0.11, blue: 0.085))
    .clipped()
  }
}
