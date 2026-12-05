import SwiftUI

struct SoloCareerLink: View {
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var store: SoloCareerStore
  private var owner: String { account.owner }
  var body: some View {
    NavigationLink { SlamCareerView(owner: owner) } label: {
      let run = store.progress(for:owner).slam
      LobbyShortcut("Career") { FourSlamIcon() }
        .overlay(alignment:.bottom) {
          if let run {
            ProgressView(value:Double(run.wins),total:Double(run.rounds.count))
              .tint(TennisTheme.lime).padding(.horizontal,12).accessibilityHidden(true)
          }
        }
        .accessibilityValue(run.map { "\($0.event.rawValue), \($0.wins) wins" } ?? "")
    }.accessibilityIdentifier("soloCareer")
  }
}

struct SoloCareerView: View {
  @EnvironmentObject private var store: SoloCareerStore
  let owner: String
  @EnvironmentObject private var demos: ShotDemoStore
  @State private var drill: DemoLesson?
  @State private var match: SavedPracticeMatch?
  @State private var error: String?
  var body: some View {
    let career = store.progress(for: owner)
    CourtMenu(.list) {
      Section {
        VStack(alignment: .leading, spacing: 8) {
          Label("Chapter 1", systemImage: "flag.checkered").font(.subheadline.weight(.semibold))
          Text("Club debut").font(.largeTitle.weight(.semibold))
          Text("Meet three club rivals, then beat each in a rematch to earn the club’s regional entry. Each match is a tiebreak to 10. Win by two.")
            .font(.subheadline)
          ProgressView(value: Double(career.completedCount), total: Double(ClubEncounter.allCases.count))
            .tint(.white).accessibilityLabel("Chapter progress")
          Text("\(career.completedCount) of \(ClubEncounter.allCases.count) encounters complete")
            .font(.caption.monospacedDigit())
        }.padding(.vertical, 8).foregroundStyle(.white)
      }.listRowBackground(Color(red: 0.07, green: 0.25, blue: 0.18))
      if let next = career.next {
        Section {
          LabeledContent("Opponent", value: "\(next.rival.rawValue) · \(next.rival.style.rawValue)")
          Text(next.cue)
          if let previous = career.meetings(with: next.rival).last {
            Text(previous.won ? "You won your last meeting with \(next.rival.rawValue)." : "\(next.rival.rawValue) won your last meeting.")
              .font(.subheadline).foregroundStyle(.secondary)
          }
          if let active = career.active, active.phase != .ready {
            LabeledContent("Saved score", value: "\(active.scoring.pointLabel(0))–\(active.scoring.pointLabel(1))")
          }
          Button {
            do { match = try store.enter(owner: owner); error = nil }
            catch { self.error = error.localizedDescription }
          } label: {
            Label(career.active.map { $0.phase != .ready } == true
              ? "Resume game" : "Play \(next.rival.rawValue)", systemImage: "play.fill")
          }.accessibilityIdentifier("playCareerGame").disabled(store.loadError != nil)
        } header: { Text(next.title) } footer: { Text(next.stakes) }
      } else {
        Section {
          Label("Regional entry earned", systemImage: "rosette").font(.headline)
          Text("You won all three selection matches. Your club debut is complete.")
        }.accessibilityIdentifier("careerComplete")
      }
      if let last = career.results.last {
        Section("Last result") {
          Label(last.won ? "You beat \(last.encounter.rival.rawValue)" : "\(last.encounter.rival.rawValue) won the match",
            systemImage: last.won ? "trophy" : "tennisball")
          if let review = last.review { Text(review).font(.subheadline) }
          LabeledContent("Coachability", value: "\(last.coachPoints > 0 ? "+" : "")\(last.coachPoints) CP")
          let lesson = last.encounter.practiceLesson
          if !demos.progress.mastery(lesson).isMastered {
            Button { drill = lesson } label: { Label("Practice " + lesson.title.lowercased(), systemImage: "figure.tennis") }
          }
        }
      }
      Section("Club rivals") {
        ForEach(TourRival.allCases) { rival in
          let matches = career.meetings(with: rival)
          let wins = matches.filter(\.won).count
          LabeledContent {
            Text(matches.isEmpty ? "First meeting ahead" : "\(wins) W · \(matches.count - wins) L").monospacedDigit()
          } label: { VStack(alignment: .leading) {
            Text(rival.rawValue)
            Text(rival.style.rawValue).font(.caption).foregroundStyle(.secondary)
          } }
        }
      }
      if let message = error ?? store.loadError { Text(message).foregroundStyle(.red) }
    }.navigationTitle("Club debut").navigationBarTitleDisplayMode(.inline)
      .onChange(of: owner, initial: true) { _, id in
        do { try store.claimGuest(for: id) }
        catch { self.error = error.localizedDescription }
      }
      .fullScreenCover(item: $match) { match in PracticeGameView(match: match) }
      .fullScreenCover(item: $drill) { lesson in ShotDemoFlowView(first: lesson) }
  }
}

private extension GrandSlam {
  func drawTrophy(in context: GraphicsContext) {
    func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
      Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
    }

    func stroke(_ width: CGFloat = 1.55, _ draw: (inout Path) -> Void) {
      context.stroke(Path(draw), with: .foreground,
                     style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    func handles(_ draw: (inout Path, (CGFloat) -> CGFloat) -> Void) {
      for direction in [-1.0, 1.0] {
        stroke(1.4) { path in draw(&path) { 8 + direction * $0 } }
      }
    }

    switch self {
    case .wimbledon:
      context.stroke(oval(1.6, 1.6, 12.8, 12.8), with: .foreground, lineWidth: 1.65)
      context.stroke(oval(4.5, 4.5, 7, 7), with: .foreground, lineWidth: 1)
      context.fill(oval(7, 7, 2, 2), with: .foreground)

    case .australian:
      context.fill(oval(7.15, 0.8, 1.7, 1.7), with: .foreground)
      stroke { path in
        path.move(to: CGPoint(x: 4.1, y: 4.7))
        path.addQuadCurve(to: CGPoint(x: 11.9, y: 4.7), control: CGPoint(x: 8, y: 1.1))
        path.closeSubpath()
        path.move(to: CGPoint(x: 4.1, y: 4.7))
        path.addQuadCurve(to: CGPoint(x: 8, y: 11.1), control: CGPoint(x: 4.3, y: 11.1))
        path.addQuadCurve(to: CGPoint(x: 11.9, y: 4.7), control: CGPoint(x: 11.7, y: 11.1))
        path.move(to: CGPoint(x: 8, y: 11.1))
        path.addLine(to: CGPoint(x: 8, y: 14.6))
        path.move(to: CGPoint(x: 5.7, y: 14.6))
        path.addLine(to: CGPoint(x: 10.3, y: 14.6))
      }
      handles { path, x in
        path.move(to: CGPoint(x: x(3.8), y: 5.4))
        path.addCurve(to: CGPoint(x: x(3.1), y: 9), control1: CGPoint(x: x(6.5), y: 3.7), control2: CGPoint(x: x(7.3), y: 7))
      }

    case .french:
      context.fill(oval(7.2, 1.9, 1.6, 1.6), with: .foreground)
      stroke { path in
        path.move(to: CGPoint(x: 3.5, y: 5.7))
        path.addQuadCurve(to: CGPoint(x: 12.5, y: 5.7), control: CGPoint(x: 8, y: 2.5))
        path.closeSubpath()
        path.move(to: CGPoint(x: 3.5, y: 5.7))
        path.addQuadCurve(to: CGPoint(x: 8, y: 11.3), control: CGPoint(x: 3.1, y: 11.3))
        path.addQuadCurve(to: CGPoint(x: 12.5, y: 5.7), control: CGPoint(x: 12.9, y: 11.3))
      }
      context.fill(Path(roundedRect: CGRect(x: 4.2, y: 12.6, width: 7.6, height: 2.1), cornerRadius: 0.45),
                   with: .foreground)
      handles { path, x in
        path.move(to: CGPoint(x: x(4), y: 9.6))
        path.addCurve(to: CGPoint(x: x(4.7), y: 5.5), control1: CGPoint(x: x(7.7), y: 9.2), control2: CGPoint(x: x(7.7), y: 4.3))
      }

    case .us:
      context.fill(oval(7.2, 0.8, 1.6, 1.6), with: .foreground)
      stroke { path in
        path.move(to: CGPoint(x: 4.7, y: 4.5))
        path.addQuadCurve(to: CGPoint(x: 11.3, y: 4.5), control: CGPoint(x: 8, y: 1.3))
        path.closeSubpath()
        path.move(to: CGPoint(x: 4.7, y: 4.5))
        path.addQuadCurve(to: CGPoint(x: 6.4, y: 11.5), control: CGPoint(x: 3.5, y: 9.4))
        path.addLine(to: CGPoint(x: 5.1, y: 14.5))
        path.addLine(to: CGPoint(x: 10.9, y: 14.5))
        path.addLine(to: CGPoint(x: 9.6, y: 11.5))
        path.addQuadCurve(to: CGPoint(x: 11.3, y: 4.5), control: CGPoint(x: 12.5, y: 9.4))
      }
      handles { path, x in
        path.move(to: CGPoint(x: x(3.8), y: 5.4))
        path.addCurve(to: CGPoint(x: x(3.4), y: 10), control1: CGPoint(x: x(8), y: 4.2), control2: CGPoint(x: x(7), y: 9.3))
      }
    }
  }
}

private struct FourSlamIcon: View {
  @ScaledMetric(relativeTo: .caption) private var width = 24.0

  var body: some View {
    Canvas { context, size in
      let scale = min(size.width / 33, size.height / 32.5)
      for (index, trophy) in GrandSlam.allCases.enumerated() {
        let x = (size.width - 33 * scale) / 2 + (index.isMultiple(of: 2) ? 0 : 17 * scale)
        let y = (size.height - 32.5 * scale) / 2 + (index < 2 ? 0 : 16.5 * scale)
        var cell = context
        cell.translateBy(x: x, y: y)
        cell.scaleBy(x: scale, y: scale)
        trophy.drawTrophy(in: cell)
      }
    }
    .frame(width: width, height: width * 32.5 / 33)
  }
}
