import SwiftUI

struct SoloCareerLink: View {
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var store: SoloCareerStore
  private var owner: String { account.owner }
  var body: some View {
    NavigationLink { SlamCareerView(owner: owner) } label: {
      let run = store.progress(for:owner).slam
      LobbyShortcut("Career", symbol:run?.complete == true ? "trophy.fill" : "flag.checkered")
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
