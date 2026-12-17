import SwiftUI

struct SoloCareerLink: View {
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var store: SoloCareerStore
  private var owner: String { account.owner }
  var body: some View {
    NavigationLink { SlamCareerView(owner: owner) } label: {
      let run = store.progress(for:owner).slam
      let tour = store.progress(for:owner).tour
      let upcoming = tour?.scouting.map { "vs " + $0.opponent.displayName } ?? run?.next.map { run?.rounds[$0].title ?? "" }
      LobbyShortcut(upcoming.map { "Solo Career\n" + $0 } ?? "Solo Career") { FourSlamIcon() }
        .overlay(alignment:.bottom) {
          if let run {
            ProgressView(value:Double(run.wins),total:Double(run.rounds.count))
              .tint(TennisTheme.lime).padding(.horizontal,12).accessibilityHidden(true)
          }
        }
        .accessibilityValue(run.map { "\($0.event.title), \($0.wins) wins" } ?? "")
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
        ProTourLink(owner:owner)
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
    let style = StrokeStyle(lineWidth:1.55,lineCap:.round,lineJoin:.round)
    var path = Path()
    path.move(to:CGPoint(x:4,y:14.5))
    path.addLine(to:CGPoint(x:12,y:14.5))
    switch self {
    case .australian:
      for x: CGFloat in [2,14] {
        path.move(to:CGPoint(x:8,y:14))
        path.addQuadCurve(to:CGPoint(x:x,y:1),control:CGPoint(x:x == 2 ? -1 : 17,y:9))
      }
      context.fill(Path(ellipseIn:CGRect(x:5.6,y:3.1,width:4.8,height:4.8)),with:.foreground)
    case .french:
      path.move(to:CGPoint(x:8,y:14))
      path.addLine(to:CGPoint(x:8,y:10))
      path.addQuadCurve(to:CGPoint(x:2,y:2),control:CGPoint(x:2,y:10))
      path.addLine(to:CGPoint(x:14,y:2))
      path.addQuadCurve(to:CGPoint(x:8,y:10),control:CGPoint(x:14,y:10))
      path.move(to:CGPoint(x:3,y:5))
      path.addLine(to:CGPoint(x:13,y:5))
    case .wimbledon:
      for x: CGFloat in [1.5,8,14.5] {
        path.move(to:CGPoint(x:8,y:14))
        path.addCurve(to:CGPoint(x:8,y:1),control1:CGPoint(x:x,y:10),control2:CGPoint(x:x,y:5))
      }
    case .us:
      path.move(to:CGPoint(x:8,y:1))
      for point in [CGPoint(x:14,y:5),CGPoint(x:11,y:14),CGPoint(x:5,y:14),CGPoint(x:2,y:5)] {
        path.addLine(to:point)
      }
      path.closeSubpath()
      path.move(to:CGPoint(x:2,y:5))
      path.addLine(to:CGPoint(x:14,y:5))
      path.move(to:CGPoint(x:8,y:1))
      path.addLine(to:CGPoint(x:8,y:14))
    }
    context.stroke(path,with:.foreground,style:style)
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
