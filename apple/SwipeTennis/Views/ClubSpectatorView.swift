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
      if let message = session.spectatorBoard {
        ClubCheerSign(session:session,message:message,top:100)
      }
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
          Menu {
            ForEach(["Great shot!", "What a rally!", "Let’s go!", "Nice serve!"],id: \.self) { phrase in
              Button(phrase) { session.sendCheer(phrase) }
            }
          } label: { Image(systemName:"hands.clap.fill") }
            .disabled(!session.canCheer).accessibilityLabel("Quick cheers")
          TextField("Cheer for the players", text: $cheer).textFieldStyle(.roundedBorder)
            .accessibilityIdentifier("clubCheerText").submitLabel(.send)
            .onSubmit { if canSend { session.sendCheer(message) } }
          Button("Send", systemImage: "paperplane.fill") { session.sendCheer(message) }
            .labelStyle(.iconOnly).buttonStyle(.borderedProminent).disabled(!canSend)
            .accessibilityIdentifier("sendClubCheer")
        }
        let point = session.game.scoring.points.reduce(0, +)
        Text(session.sentCheerForPoint == point ? "Cheer sent to the court."
          : session.canCheer ? "\(wordCount)/10 words · Shown on the right wall"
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

/// A readable view of the wall sign when the live camera crops the sideline.
struct ClubCheerSign: View {
  @ObservedObject var session: CupMatchSession
  @EnvironmentObject private var account: CoachAccountStore
  @State private var notice: String?
  @State private var report: String?
  let message: String
  let top: CGFloat

  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(session.muted ? "CHEERS MUTED" : "CLUB STANDS")
          .font(.caption2.bold()).tracking(1).foregroundStyle(TennisTheme.lime)
        Menu {
          Button(session.muted ? "Unmute cheers" : "Mute cheers") { session.muted.toggle() }
          if let id = session.cheerID { Button("Report cheer",role:.destructive) { report = id } }
        } label: { Image(systemName:"ellipsis.circle").foregroundStyle(.white).padding(5) }
          .accessibilityLabel("Cheer options")
      }
      if !session.muted {
        Text(message)
        .font(.title3.weight(.heavy))
        .foregroundStyle(.white)
          .fixedSize(horizontal:false,vertical:true)
      }
      if let notice { Text(notice).font(.caption).foregroundStyle(.white) }
    }
    .padding(12)
    .frame(maxWidth: 240, alignment: .leading)
    .background(Color(red: 0.025, green: 0.07, blue: 0.082), in: RoundedRectangle(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8).strokeBorder(TennisTheme.lime.opacity(0.65))
    }
    .padding(.trailing, 12)
    .padding(.top, top)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    .confirmationDialog("Report this cheer to the club admin?",isPresented:Binding(
      get:{ report != nil },set:{ if !$0 { report = nil } }),titleVisibility:.visible,presenting:report) { key in
        Button("Report",role:.destructive) {
          guard let club = session.clubID else { return }
          Task {
            struct Ack: Decodable { let ok: Bool }
            do {
              let _: Ack = try await account.clubWrite("clubs/"+club+"/nights",["action":"report","id":key])
              notice = "Reported to the club admin."
              session.muted = true
            } catch { notice = error.localizedDescription }
          }
        }
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("clubCheerSign")
  }
}
