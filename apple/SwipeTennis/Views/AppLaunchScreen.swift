import SwiftUI

struct AppLaunchScreen: View {
  let onFinish: () -> Void
  @State private var start = Date.now
  private let duration = 1.8

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
      let fraction = tick.date.timeIntervalSince(start) / duration
      LaunchArtwork(progress: Float(min(1, max(0, fraction))))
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

/// Use the same layout for the system snapshot and the first live frame.
private struct LaunchArtwork: UIViewControllerRepresentable {
  let progress: Float

  func makeUIViewController(context: Context) -> UIViewController {
    UIStoryboard(name: "CourtLaunch", bundle: .main).instantiateInitialViewController()!
  }

  func updateUIViewController(_ controller: UIViewController, context: Context) {
    let bar = controller.view.viewWithTag(1) as? UIProgressView
    bar?.setProgress(progress, animated: false)
  }
}
