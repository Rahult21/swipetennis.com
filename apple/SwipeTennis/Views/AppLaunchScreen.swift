import SwiftUI
import UIKit

struct AppLaunchScreen: View {
  let onFinish: () -> Void
  @State private var start = Date.now
  private let duration = 1.8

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
      .task {
        start = .now
        do { try await Task.sleep(for: .seconds(duration)) } catch { return }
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
      let landscape = size.width > size.height
      let original = landscape ? "CourtLaunchLandscape.jpg" : "CourtLaunchPortrait.jpg"
      let name = portrait == .alternate ? "CourtLaunchAlternate.png" : original
      if let image = UIImage(named: name) ?? UIImage(named: original) {
        let scale = max(size.width / image.size.width, size.height / image.size.height)
        let width = image.size.width * scale
        let height = image.size.height * scale
        // Keep both eyes in the alternate's crop on tall phones and in landscape.
        let anchor = portrait == .alternate ? UnitPoint(x: 0.73, y: 0.29) : .center
        Image(uiImage: image)
          .resizable()
          .frame(width: width, height: height)
          .position(x: width / 2 + (size.width - width) * anchor.x,
                    y: height / 2 + (size.height - height) * anchor.y)
      }
    }
    .background(Color(red: 0.035, green: 0.11, blue: 0.085))
    .clipped()
  }
}
