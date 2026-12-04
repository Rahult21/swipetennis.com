import SwiftUI

struct ClubSpectatorView: View {
  let title: String
  @StateObject private var session: CupMatchSession
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @State private var cheer = ""

  init(cup: QuickCup, match: CupMatch, identity: CoachIdentity, onCup: @escaping (QuickCup) -> Void) {
    title = match.title
    _session = StateObject(wrappedValue: CupMatchSession(cup: cup, match: match, identity: identity,
                                                         watching: true, onCup: onCup))
  }

  private var message: String { cheer.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
  private var wordCount: Int { message.split(separator: " ").count }
  private var canSend: Bool { session.canCheer && (1...10).contains(wordCount) && message.unicodeScalars.count <= 100 }

  var body: some View {
    ZStack {
      LiveCourt(scene: session.scene).ignoresSafeArea().allowsHitTesting(false)
        .accessibilityLabel("Live tournament court")
        .accessibilityValue(session.game.scoreSummary)
      VStack(spacing: 8) {
        HStack {
          Button("Draw", systemImage: "chevron.left") { dismiss() }
          Spacer()
          Text(session.result == nil ? title : "Match complete").font(.headline)
          Spacer()
          Text(session.connection).font(.caption).foregroundStyle(.secondary)
        }
        Text(session.game.scoreSummary).font(.subheadline.bold()).monospacedDigit()
        if let notice = session.networkNotice { Text(notice).font(.caption.bold()) }
      }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12).padding(.top, 4)
        .frame(maxHeight: .infinity, alignment: .top)

      VStack(alignment: .leading, spacing: 5) {
        HStack {
          TextField("Cheer for the players", text: $cheer).textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("clubCheerText").submitLabel(.send)
            .onSubmit { if canSend { session.sendCheer(message) } }
          Button("Send", systemImage: "paperplane.fill") { session.sendCheer(message) }
            .labelStyle(.iconOnly).buttonStyle(.borderedProminent).disabled(!canSend)
            .accessibilityIdentifier("sendClubCheer")
        }
        let point = session.game.scoring.points.reduce(0, +)
        Text(session.sentCheerForPoint == point ? "Cheer sent to the court."
          : session.canCheer ? "\(wordCount)/10 words · Shown on the court billboard"
          : "Cheers open after each point.")
          .font(.caption).foregroundStyle(wordCount > 10 || message.unicodeScalars.count > 100 ? .red : .secondary)
        if let error = session.error { Text(error).font(.caption).foregroundStyle(.red) }
      }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .frame(maxWidth: 520).padding(.horizontal, 12).padding(.bottom, 4)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
    .statusBarHidden(true)
    .onAppear { session.connect() }
    .onDisappear { session.close() }
    .onChange(of: phase) { _, phase in
      if phase == .active { session.resume() }
      else { session.suspend() }
    }
    .onChange(of: session.sentCheerForPoint) { _, point in if point != nil { cheer = "" } }
  }
}
