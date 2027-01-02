import PDFKit
import SwiftUI

struct CourtGuideView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var page = 0
  @State private var pageCount = 1
  @State private var showRankingHelp = false
  private var url: URL? { Bundle.main.url(forResource: "CourtGuide", withExtension: "pdf") }
  init(initialPage: Int = 0) { _page = State(initialValue: initialPage) }
  var body: some View {
    NavigationStack {
      Group {
        if let url {
          CourtGuidePDF(url: url, page: $page, pageCount: $pageCount)
            .accessibilityIdentifier("illustratedCourtGuide")
        } else {
          ContentUnavailableView("Guide unavailable", systemImage: "doc.richtext",
            description: Text("Swipe toward yellow to receive and white to recover. Tap in position for a split step, volley, or overhead."))
        }
      }.courtMenuSurface().navigationTitle("How to play").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") { dismiss() }.accessibilityIdentifier("closeCourtGuide")
          }
          ToolbarItem(placement: .topBarLeading) {
            if let url {
              ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                .accessibilityLabel("Share illustrated guide PDF")
            }
          }
          ToolbarItem(placement: .topBarLeading) {
            NavigationLink { ShotDemoHub() } label: { Image(systemName: "figure.tennis") }
              .accessibilityLabel("Practice shots in the guided demo")
          }
          ToolbarItem(placement: .topBarLeading) {
            Button { showRankingHelp = true } label: { Image(systemName: "info.circle") }
              .accessibilityLabel("About Swipe Tennis Ranking")
              .accessibilityIdentifier("courtGuideSTR")
          }
          ToolbarItemGroup(placement: .bottomBar) {
            Button("Previous", systemImage: "chevron.left") { page = max(0, page - 1) }
              .labelStyle(.iconOnly).disabled(page == 0)
            Spacer()
            Text("\(page + 1) of \(pageCount)").font(.subheadline.monospacedDigit())
              .accessibilityLabel("Page \(page + 1) of \(pageCount)")
            Spacer()
            Button("Next", systemImage: "chevron.right") { page = min(pageCount - 1, page + 1) }
              .labelStyle(.iconOnly).disabled(page + 1 >= pageCount).accessibilityIdentifier("nextGuidePage")
          }
        }
    }.presentationDragIndicator(.visible)
      .sheet(isPresented: $showRankingHelp) { STRankingHelp() }
  }
}

struct CourtGuideCard: View {
  @State private var isExpanded = false
  @State private var showFullGuide = false
  @State private var showFilm = false
  @State private var showRankingHelp = false
  @State private var page = 0
  private let topics = ["Move, serve & split", "Choose your shot", "Combine your moves", "Attack the short ball",
    "Earn Coachability Points", "Read your opponent", "Scores & a fresh start", "Court markings & out balls"]
  var body: some View {
    DisclosureGroup(isExpanded: $isExpanded) {
      Button { showFilm = true } label: {
        Label("Watch quick start",systemImage:"play.rectangle")
      }.accessibilityIdentifier("rewatchQuickStart")
      VStack(alignment: .leading, spacing: 10) {
        Label("Serve · Drag blue to aim, lift, then swipe up when prompted.", systemImage: "scope")
        Label("Move · Swipe toward yellow and lift your finger.", systemImage: "figure.run")
        Label("Hit · Swipe again. Go straight up for the line or diagonally to hit across the court.", systemImage: "arrow.up.left")
        Label("Recover · After you hit, move toward white to get ready for the next ball.", systemImage: "arrow.uturn.backward")
      }.font(.subheadline).foregroundStyle(.secondary)
      DisclosureGroup("More match tips") {
        Text("A longer swipe sends the ball deeper. Finish by the bounce for clean contact. The ribbon tip shows your aim. Gold marks a short ball. After your shot, flick forward to follow it to the net. You can change the camera under Pause and adjust the court markings in Controls.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      ForEach(topics.indices, id: \.self) { index in
        Button {
          page = index
          showFullGuide = true
        } label: {
          HStack {
            Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 22)
            Text(topics[index])
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
          }
        }.accessibilityIdentifier(index == 0 ? "openHomeCourtGuide" : "guideTopic\(index)")
      }
      Button { showRankingHelp = true } label: {
        Label("Swipe Tennis Ranking (STR)", systemImage: "info.circle")
      }.accessibilityIdentifier("courtGuideTopicSTR")
    } label: { Label("How to play", systemImage: "hand.draw").courtMenuLinkLabel() }
      .accessibilityIdentifier("howToPlay")
      .sheet(isPresented: $showFilm) { QuickStartFilm() }
      .sheet(isPresented: $showRankingHelp) { STRankingHelp() }
      .sheet(isPresented: $showFullGuide) { CourtGuideView(initialPage: page).id(page) }
  }
}

private struct CourtGuidePDF: UIViewRepresentable {
  let url: URL
  @Binding var page: Int
  @Binding var pageCount: Int

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> PDFView {
    let view = PDFView()
    view.backgroundColor = UIColor(TennisTheme.cream)
    view.displayMode = .singlePage
    view.displayDirection = .horizontal
    view.usePageViewController(true, withViewOptions: nil)
    view.document = PDFDocument(url: url)
    view.autoScales = true
    context.coordinator.observe(view)
    DispatchQueue.main.async { pageCount = view.document?.pageCount ?? 1 }
    return view
  }

  func updateUIView(_ view: PDFView, context: Context) {
    context.coordinator.parent = self
    guard let document = view.document, let target = document.page(at: page), view.currentPage != target else { return }
    view.go(to: target)
  }

  final class Coordinator {
    var parent: CourtGuidePDF
    private var observer: NSObjectProtocol?
    init(_ parent: CourtGuidePDF) { self.parent = parent }
    func observe(_ view: PDFView) {
      observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak self, weak view] _ in
        guard let self, let view, let current = view.currentPage, let document = view.document else { return }
        let index = document.index(for: current)
        if parent.page != index { parent.page = index }
      }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
  }
}
