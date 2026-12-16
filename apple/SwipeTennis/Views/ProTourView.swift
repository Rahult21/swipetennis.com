import SwiftUI

struct ProTourLink: View {
  let owner: String
  @EnvironmentObject private var store: SoloCareerStore
  var body: some View {
    let tour = store.progress(for:owner).tour
    NavigationLink { ProTourView(owner:owner) } label: {
      HStack(spacing:14) {
        Image(systemName:"globe.americas.fill").font(.title).foregroundStyle(TennisTheme.lime)
        VStack(alignment:.leading,spacing:4) {
          Text(tour == nil ? "Start Pro Tour" : tour?.complete == true ? "Pro Tour recap" : "Continue Pro Tour")
            .font(.headline)
          if let tour {
            Text("\(tour.current?.stop.title ?? "Season complete") · #\(tour.rank) · \(tour.receipts.last?.total ?? 0) pts")
              .font(.subheadline).monospacedDigit()
          } else {
            Text("Two stops. A loss moves you to the next draw.").font(.subheadline)
          }
        }
      }.padding(.vertical,4)
    }.accessibilityIdentifier("proTour").disabled(store.loadError != nil)
  }
}

private struct ProTourView: View {
  let owner: String
  @EnvironmentObject private var store: SoloCareerStore
  @State private var player = AthleteModel.selected
  @State private var pickingPlayer = false
  @State private var difficulty = Difficulty.medium
  @State private var match: SavedPracticeMatch?
  @State private var message: String?
  @State private var restarting = false
  private var career: SoloCareer { store.progress(for:owner) }

  var body: some View {
    CourtMenu(.list) {
      if let problem = message ?? store.loadError {
        Label(problem,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
      }
      if let tour = career.tour, !restarting {
        season(tour)
      } else {
        setup
      }
      if let history = career.pastTours, !history.isEmpty {
        Section("Past seasons") {
          ForEach(history) { season in
            DisclosureGroup("\(season.player.displayName) · \(season.difficulty.rawValue) · \(season.receipts.last?.total ?? 0) pts") {
              ForEach(season.receipts) { receipt($0) }
            }
          }
        }
      }
    }
    .navigationTitle("Pro Tour").navigationBarTitleDisplayMode(.inline)
    .onChange(of:owner,initial:true) { _, id in perform { try store.claimGuest(for:id) } }
    .sheet(isPresented:$pickingPlayer) { CareerPlayerPicker(player:$player,pickingPlayer:$pickingPlayer) }
    .fullScreenCover(item:$match) { saved in PracticeGameView(match:saved) }
  }

  private func perform(_ action: () throws -> Void) {
    do { try action(); message = nil } catch { message = error.localizedDescription }
  }

  @ViewBuilder private var setup: some View {
    Section {
      VStack(alignment:.leading,spacing:8) {
        Text("SUMMER  /  HARD COURTS").font(.caption.bold()).tracking(1).foregroundStyle(.cyan)
        Text("South Coast 250").font(.title.bold())
        Text("Then Melbourne Major").font(.headline)
        Text("One chance per draw. A loss ends the event. Keep your points and move on.").font(.subheadline)
      }.padding(.vertical,12).foregroundStyle(.white).listRowBackground(GrandSlam.australian.invitationArt)
      Button { pickingPlayer = true } label: {
        HStack {
          DrawPortrait(player:player,size:52)
          VStack(alignment:.leading) {
            Text(player.displayName).font(.headline)
            Text(player.isWoman ? "Women’s singles" : "Men’s singles").font(.subheadline)
          }
          Spacer()
          Text("Change").foregroundStyle(TennisTheme.lime)
        }.foregroundStyle(.white)
      }.accessibilityIdentifier("tourPlayer")
      Picker("Difficulty",selection:$difficulty) {
        ForEach(Difficulty.allCases,id:\.self) { level in Text(level.rawValue).tag(level) }
      }.pickerStyle(.segmented)
      Text("Your avatar, draw and difficulty stay fixed for both stops. Six players enter directly. Four play for the last two spots.").font(.subheadline)
    }
    Section {
      Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:9) {
        GridRow {
          Text("Finish")
          Text("Coast").gridColumnAlignment(.trailing)
          Text("Melbourne").gridColumnAlignment(.trailing)
        }.font(.subheadline.bold()).foregroundStyle(TennisTheme.lime)
        ForEach((0..<5).reversed(),id:\.self) { i in
          GridRow {
            Text(["Qualifying loss","Quarterfinal loss","Semifinal loss","Final loss","Champion"][i])
            Text("\(ProTourStop.coast.points[i])")
            Text("\(ProTourStop.melbourne.points[i])")
          }
        }
      }.font(.subheadline).monospacedDigit().padding(.vertical,4)
      Text("First to 7 on the Coast and 10 in Melbourne. Win by two. Only your best finish counts at each stop. Club H2H and online STR stay separate.").font(.footnote)
      Button {
        perform {
          try store.startTour(owner:owner,player:player,difficulty:difficulty)
          restarting = false
        }
      } label: {
        Label("Enter South Coast 250",systemImage:"arrow.right.circle.fill").font(.headline).frame(maxWidth:.infinity,minHeight:32)
      }.buttonStyle(.borderedProminent).tint(TennisTheme.lime).foregroundStyle(TennisTheme.courtside)
        .accessibilityIdentifier("enterProTour").disabled(store.loadError != nil)
      if restarting { Button("Back to season recap") { restarting = false } }
    } header: { Text("Season points") }
  }

  @ViewBuilder private func season(_ tour: ProTourSeason) -> some View {
    Section {
      VStack(alignment:.leading,spacing:9) {
        Text(tour.complete ? "SEASON COMPLETE" : "STOP \(tour.draws.count) OF \(tour.calendar.count)")
          .font(.caption.bold()).tracking(1).foregroundStyle(.cyan)
        Text(tour.current?.stop.title ?? "Season recap").font(.title.bold())
        HStack {
          DrawPortrait(player:tour.player,size:46)
          VStack(alignment:.leading) {
            Text("\(tour.player.displayName) · #\(tour.rank) · \(tour.receipts.last?.total ?? 0) pts").font(.headline)
            Text("\(tour.player.isWoman ? "Women’s" : "Men’s") singles · \(tour.difficulty.rawValue)").font(.subheadline)
          }
        }
      }.padding(.vertical,9).foregroundStyle(.white).listRowBackground(GrandSlam.australian.invitationArt)
      if let last = tour.receipts.last { receipt(last) }
      if let round = tour.scouting, let stop = tour.current?.stop {
        opponent(tour,round,stop)
      } else if tour.complete {
        VStack(alignment:.leading,spacing:6) {
          Text("PREVIEW   /   ROME").font(.caption.bold()).foregroundStyle(.orange)
          Text(ProTourStop.rome.title).font(.headline)
          Text("Clay · 1,000 points. Give yourself room behind the baseline for a higher bounce. Playable in a future season.").font(.subheadline)
        }.padding(.vertical,6).listRowBackground(GrandSlam.french.backdrop)
        Button("Set up another season") {
          player = tour.player
          difficulty = tour.difficulty
          restarting = true
        }
      }
    }
    Section("Season standings") {
      DisclosureGroup("Rankings · \(tour.field.count) players") {
        ForEach(Array(tour.standings.enumerated()),id:\.element.id) { index, entry in
          HStack {
            Text("#\(index+1)").frame(width:38,alignment:.leading)
            Text(entry.id.displayName)
            Spacer()
            Text("\(entry.points) pts")
          }.monospacedDigit().foregroundStyle(entry.id == tour.player ? TennisTheme.lime : Color.primary)
        }
      }
    }
    Section("Draws and results") {
      ForEach(tour.draws.reversed(),id:\.stop.id) { draw in
        DisclosureGroup(draw.stop.title) {
          if let result = draw.receipt { receipt(result) }
          ForEach(draw.matches) { game in
            VStack(alignment:.leading,spacing:4) {
              Text(game.stage.title).font(.caption).foregroundStyle(.secondary)
              HStack {
                Text("\(game.left.displayName) v \(game.right.displayName)")
                Spacer()
                Text(game.result(for:game.left) ?? "Next").monospacedDigit()
              }.font(.subheadline).foregroundStyle(game.includes(tour.player) ? TennisTheme.lime : Color.primary)
            }
          }
        }
      }
    }
  }

  private func opponent(_ tour: ProTourSeason, _ round: SlamRound, _ stop: ProTourStop) -> some View {
    VStack(alignment:.leading,spacing:10) {
      HStack(spacing:12) {
        DrawPortrait(player:round.opponent,size:54)
        VStack(alignment:.leading,spacing:4) {
          Text("\(round.title) · \(round.opponent.displayName)").font(.headline)
          Text("\(round.opponent.specialty) · \(round.ratingLabel)").font(.subheadline).foregroundStyle(.secondary)
        }
      }
      if let previous = tour.played.last(where:{ $0.includes(round.opponent) }) {
        Text("Rematch · You \(previous.winner == tour.player ? "won" : "lost") \(previous.result(for:tour.player) ?? "") last time.")
          .font(.subheadline.bold()).foregroundStyle(TennisTheme.lime)
      }
      Text(round.scoutingTip).font(.callout)
      if !tour.nextOpponents.isEmpty {
        Text("Win to face \(tour.nextOpponents.map(\.displayName).joined(separator:" or ")).").font(.subheadline)
      }
      Text("First to \(stop.target) · Win by two").font(.footnote).foregroundStyle(.secondary)
      if let game = tour.active { Text("Saved score  \(game.scoring.points[0])–\(game.scoring.points[1])").monospacedDigit() }
      Button {
        perform { match = try store.enterTour(owner:owner,id:tour.id) }
      } label: {
        Label(tour.active == nil ? "Play match" : "Resume match",systemImage:"play.fill")
          .font(.headline).frame(maxWidth:.infinity,minHeight:32)
      }.buttonStyle(.borderedProminent).tint(TennisTheme.lime).foregroundStyle(TennisTheme.courtside)
        .accessibilityIdentifier("playTour")
    }.padding(.vertical,6)
  }

  private func receipt(_ result: ProTourSeason.Receipt) -> some View {
    VStack(alignment:.leading,spacing:5) {
      Label("\(result.title) · +\(result.points) pts",systemImage:result.wonTitle ? "trophy.fill" : "checkmark.circle")
        .font(.headline).foregroundStyle(TennisTheme.lime)
      Text("\(result.finish) · \(result.score) vs \(result.opponent.displayName)")
      Text("Rank #\(result.before) → #\(result.after) · \(result.total) season pts").monospacedDigit()
      if !result.wonTitle { Text("Champion · \(result.champion.displayName)").foregroundStyle(.secondary) }
    }.font(.subheadline).padding(.vertical,4)
  }
}

struct ProTourCabinet: View {
  let career: SoloCareer
  var body: some View {
    let current = career.tour.map { ProTourSummary(id:$0.id,player:$0.player,difficulty:$0.difficulty,receipts:$0.receipts) }
    let seasons = [current].compactMap { $0 } + (career.pastTours ?? [])
    if seasons.contains(where:{ $0.receipts.contains(where:\.wonTitle) }) {
      Section("Pro Tour titles") {
        ForEach(seasons) { season in
          ForEach(season.receipts.filter(\.wonTitle)) { result in
            VStack(alignment:.leading,spacing:5) {
              Label(result.title,systemImage:"trophy.fill").foregroundStyle(TennisTheme.lime).font(.headline)
              Text("\(season.player.displayName) · \(result.score) vs \(result.opponent.displayName)").font(.subheadline)
              Text("\(season.difficulty.rawValue) · \(result.date.formatted(date:.abbreviated,time:.omitted))")
                .font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }
    }
  }
}
