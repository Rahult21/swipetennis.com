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
            Text("\(tour.current?.stop.displayTitle ?? "Season complete") · #\(tour.rank) · \(tour.receipts.last?.total ?? 0) pts")
              .font(.subheadline).monospacedDigit()
          } else {
            Text("Choose Pilot, Express or the 16-stop Full Tour.").font(.subheadline)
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
  @State private var format = TourFormat.pilot
  @State private var archiveFormat: TourFormat?
  @State private var retire = false
  @State private var warmup: SavedPracticeMatch?
  @State private var confirmingSkip = false
  private var career: SoloCareer { store.progress(for:owner) }

  var body: some View {
    CourtMenu(.list) {
      if let problem = message ?? store.loadError {
        Label(problem,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
      }
      if store.loadError != nil {
        Button("Retry opening career") { store.reloadAfterFailure(); message = nil }
      } else if let tour = career.tour, !restarting {
        season(tour)
      } else {
        setup
      }
      if let history = career.pastTours, !history.isEmpty {
        Section("Past seasons") {
          let selected = archiveFormat ?? history[0].format
          Picker("Show",selection:Binding(get:{ selected },set:{ archiveFormat = $0 })) {
            ForEach(TourFormat.allCases.filter { kind in history.contains { $0.format == kind } }) { kind in
              Text(kind.title).tag(kind)
            }
          }
          ForEach(history.filter { $0.format == selected }) { season in
            DisclosureGroup("\(career.seasonLabel(season.id)) · \(season.player.displayName) · \(season.difficulty.rawValue) · \(season.receipts.last?.total ?? 0) pts") {
              if season.sweep { Label("Season Sweep",systemImage:"trophy.fill").foregroundStyle(TennisTheme.lime) }
              if let order = season.finalOrder {
                DisclosureGroup("Final standings") {
                  ForEach(Array(order.enumerated()),id:\.offset) { i, athlete in
                    Text("#\(i+1)   \(athlete.displayName)").foregroundStyle(athlete == season.player ? TennisTheme.lime : Color.primary)
                  }
                }
              }
              if let meetings = season.meetings, let peak = season.peak {
                let wins = meetings.filter(\.won).count
                Text("Peak #\(peak) · \(wins)–\(meetings.count-wins) · \(season.receipts.filter(\.wonTitle).count) titles")
                ForEach(Array(Set(meetings.map(\.surface))).sorted { $0.rawValue < $1.rawValue },id:\.self) { surface in
                  let games = meetings.filter { $0.surface == surface }
                  let won = games.filter(\.won).count
                  LabeledContent(surface.rawValue,value:"\(won)–\(games.count-won)")
                }
              }
              ForEach(season.receipts) { receipt($0,seasonID:season.id) }
            }
          }
        }
      }
    }
    .navigationTitle("Pro Tour").navigationBarTitleDisplayMode(.inline)
    .onChange(of:owner,initial:true) { _, id in perform { try store.claimGuest(for:id) } }
    .sheet(isPresented:$pickingPlayer) { CareerPlayerPicker(player:$player,pickingPlayer:$pickingPlayer) }
    .fullScreenCover(item:$warmup) { saved in PracticeGameView(match:saved,startImmediately:true,exhibition:true) }
    .fullScreenCover(item:$match) { saved in PracticeGameView(match:saved) }
  }

  private func perform(_ action: () throws -> Void) {
    do { try action(); message = nil } catch { message = error.localizedDescription }
  }

  @ViewBuilder private var setup: some View {
    Section {
      Picker("Season",selection:$format) {
        ForEach(TourFormat.allCases) { kind in Text(kind.title).tag(kind) }
      }.pickerStyle(.segmented).accessibilityIdentifier("tourFormat")
      switch format {
      case .pilot:
        Text("2 stops · South Coast and Melbourne").font(.subheadline)
      case .express:
        Text("9 stops · Four warm-ups, four majors and the Finals").font(.subheadline)
      case .full:
        Text("16 stops · Nine Elite 1000 events, four majors, a 250, a 500 and the Finals").font(.subheadline)
        Text(player.isWoman ? "Your route includes the Gulf, Beijing and Seoul." : "Your route includes the Riviera, Shanghai and indoor Paris.").font(.footnote)
      }
      if format != .pilot {
        let prior = career.previousSeasons(format,player:player)
        let route = format.calendar(player.isWoman ? .women : .men,year:prior.count+1)
        Text("Season \(prior.count+1) · Up to \(route.reduce(0) { $0 + ($1.points.last ?? 0) }) pts").font(.headline)
        Text("The top four qualify for the Finals. Each new season resets points and retains titles and rivalries.").font(.footnote)
        calendar(nil)
      }
    }
    Section {
      VStack(alignment:.leading,spacing:8) {
        Text("SUMMER  /  HARD COURTS").font(.caption.bold()).tracking(1).foregroundStyle(.cyan)
        Text("South Coast 250").font(.title.bold())
        Text("Then \(ProTourStop.melbourne.title)").font(.headline)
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
      Text("Your avatar, draw and difficulty stay fixed for the season. Six players enter directly. Four play for the last two spots.").font(.subheadline)
    }
    Section {
      Grid(alignment:.leading,horizontalSpacing:9,verticalSpacing:9) {
        GridRow {
          Text("Finish")
          Text("250").gridColumnAlignment(.trailing)
          if format != .pilot {
            Text("500").gridColumnAlignment(.trailing)
            Text("1000").gridColumnAlignment(.trailing)
          }
          Text("Major").gridColumnAlignment(.trailing)
        }.font(.subheadline.bold()).foregroundStyle(TennisTheme.lime)
        ForEach((0..<5).reversed(),id:\.self) { i in
          GridRow {
            Text(["Qualifying","QF loss","SF loss","Final loss","Champion"][i])
            Text("\(ProTourStop.coast.points[i])")
            if format != .pilot {
              Text("\(ProTourStop.meadow.points[i])")
              Text("\(ProTourStop.rome.points[i])")
            }
            Text("\(ProTourStop.melbourne.points[i])")
          }
        }
      }.font(.footnote).monospacedDigit().minimumScaleFactor(0.75).padding(.vertical,4)
      Text("First to 7 at supporting events and 10 at majors and Finals. Win by two. Only your best finish counts at each stop. Club H2H and online STR stay separate.").font(.footnote)
      Button {
        perform {
          try store.startTour(owner:owner,player:player,difficulty:difficulty,format:format)
          archiveFormat = nil
          restarting = false
        }
      } label: {
        Label("Enter South Coast 250",systemImage:"arrow.right.circle.fill").font(.headline).frame(maxWidth:.infinity,minHeight:32)
      }.buttonStyle(.borderedProminent).tint(TennisTheme.lime).foregroundStyle(TennisTheme.courtside)
        .accessibilityIdentifier("enterProTour").disabled(store.loadError != nil)
      if restarting { Button("Back to season recap") { restarting = false } }
    } header: { Text("Season points") }
  }

  private func calendar(_ tour: ProTourSeason?) -> some View {
    let route = tour?.calendar ?? format.calendar(player.isWoman ? .women : .men,
      year:career.previousSeasons(format,player:player).count+1)
    return DisclosureGroup("\((tour?.format ?? format).title) calendar") {
      ForEach(route) { stop in
        VStack(alignment:.leading,spacing:4) {
          HStack {
            if tour?.current?.stop.id == stop.id {
              Image(systemName:"play.fill").foregroundStyle(TennisTheme.lime)
            }
            if let design = AwardDesign.tour(stop.id) {
              CabinetSilverware(design:design).frame(width:36,height:40)
            }
            Text(stop.displayTitle).font(.subheadline.bold())
            Spacer()
            Text(stop.indoor ? "Indoor hard" : stop.surfaceName).font(.caption)
          }
          if stop.elite { Text("\(stop.venueLabel) · Elite 1000").font(.caption.bold()).foregroundStyle(.cyan) }
          if let result = tour?.receipts.first(where:{ $0.id == stop.id }) {
            Text("\(result.finish) · +\(result.points) pts").font(.caption)
          } else if stop.isFinals {
            Text("Top four · Trophy only").font(.caption)
          } else {
            Text("QF \(stop.points[1])  ·  SF \(stop.points[2])  ·  Final \(stop.points[3])  ·  Title \(stop.points[4])")
              .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          }
        }.padding(.vertical,3)
      }
    }
  }

  private func artwork(_ tour: ProTourSeason) -> GrandSlam {
    switch tour.current?.stop.venue ?? tour.calendar.last?.venue ?? .harbor {
    case .harbor: .australian
    case .mesa: .french
    case .lawn: .wimbledon
    case .night: .us
    }
  }

  @ViewBuilder private func recap(_ tour: ProTourSeason) -> some View {
    VStack(alignment:.leading,spacing:7) {
      if let old = career.pastTours?.first(where:{ $0.player == tour.player && $0.format == tour.format && $0.difficulty == tour.difficulty }) {
        let prior = old.receipts.last?.total ?? 0
        let delta = (tour.receipts.last?.total ?? 0) - prior
        Text("Previous \(tour.format.title) at this level · \(prior) pts (\(delta >= 0 ? "+" : "")\(delta) this season)").font(.footnote)
      }
      Text("Peak rank #\(tour.peakRank) · \(tour.receipts.filter(\.wonTitle).count) titles").font(.headline)
      if tour.sweep { Label("Season Sweep · All four majors",systemImage:"trophy.fill").foregroundStyle(TennisTheme.lime) }
      if let winner = tour.receipts.last?.champion {
        Text("Season Finals champion · \(winner.displayName)")
      }
      let best = tour.played.filter { $0.winner == tour.player }.min { a,b in
        let order = tour.standings.map(\.id)
        return (order.firstIndex(of:a.other(tour.player)) ?? 10) < (order.firstIndex(of:b.other(tour.player)) ?? 10)
      }
      if let best {
        Text("Best win · \(best.other(tour.player).displayName)  \(best.result(for:tour.player) ?? "")")
      }
      if let close = tour.played.min(by:{ a,b in
        abs((a.score?[0] ?? 0)-(a.score?[1] ?? 0)) < abs((b.score?[0] ?? 0)-(b.score?[1] ?? 0))
      }) {
        Text("Closest match · \(close.other(tour.player).displayName)  \(close.result(for:tour.player) ?? "")")
      }
      if let last = tour.played.last(where:{ $0.winner != tour.player }) {
        Text("Rival to watch · \(last.other(tour.player).displayName)")
      }
    }.font(.subheadline).padding(.vertical,6)
  }

  @ViewBuilder private func season(_ tour: ProTourSeason) -> some View {
    Section {
      VStack(alignment:.leading,spacing:9) {
        Text(career.seasonLabel(tour.id)).font(.subheadline.bold())
        Text(tour.complete ? "SEASON COMPLETE" : "STOP \(tour.draws.count) OF \(tour.calendar.count)")
          .font(.caption.bold()).tracking(1).foregroundStyle(.cyan)
        Text(tour.current?.stop.displayTitle ?? "Season recap").font(.title.bold())
        HStack {
          DrawPortrait(player:tour.player,size:46)
          VStack(alignment:.leading) {
            Text("\(tour.player.displayName) · #\(tour.rank) · \(tour.receipts.last?.total ?? 0) pts").font(.headline)
            Text("\(tour.player.isWoman ? "Women’s" : "Men’s") singles · \(tour.difficulty.rawValue)").font(.subheadline)
          }
        }
      }.padding(.vertical,9).foregroundStyle(.white).listRowBackground(artwork(tour).invitationArt)
      if let last = tour.receipts.last {
        receipt(last,seasonID:tour.id)
        if let stop = ProTourStop.named(last.id) { ChallengeFromSolo(surface:stop.surfaceName) }
      }
      if let round = tour.scouting, let stop = tour.current?.stop {
        opponent(tour,round,stop)
        if tour.canSkip {
          Button("Skip \(stop.displayTitle)",role:.destructive) { confirmingSkip = true }
            .accessibilityIdentifier("skipTourStop")
            .confirmationDialog("Skip \(stop.displayTitle)?",isPresented:$confirmingSkip,titleVisibility:.visible) {
              Button("Skip this event",role:.destructive) {
                perform { try store.skipTourStop(owner:owner,id:tour.id,stopID:stop.id) }
              }
              Button("Cancel",role:.cancel) {}
            } message: {
              Text("You’ll earn zero points and give up a chance at \(stop.points[4]) points. The other nine players will finish this draw.")
            }
        }
        if !tour.canSkip || tour.active != nil {
          Button("Withdraw from event",role:.destructive) { retire = true }
            .confirmationDialog("Withdraw from \(stop.displayTitle)?",isPresented:$retire,titleVisibility:.visible) {
              Button("Withdraw for zero points",role:.destructive) {
                perform { try store.withdraw(owner:owner,season:tour.id,stop:stop.id,match:round.id) }
              }
              Button("Cancel",role:.cancel) {}
            } message: { Text("Your opponent advances by walkover. Your saved match ends and no played loss is added.") }
        }
      } else if tour.complete {
        if tour.hasFinals {
          recap(tour).onAppear { PilotLog.shared.record("review",tour.id,owner:owner) }
          if PilotLog.shared.enabled(owner) { SeasonPulse(id:tour.id,owner:owner) }
        } else {
          VStack(alignment:.leading,spacing:6) {
            Text("NEXT IN EXPRESS").font(.caption.bold()).foregroundStyle(.orange)
            Text(ProTourStop.rome.title).font(.headline)
            Text("Clay · 1,000 points. Start an Express season to play Rome after Melbourne.").font(.subheadline)
          }.padding(.vertical,6).listRowBackground(GrandSlam.french.backdrop)
        }
        Button("Set up another season") {
          player = tour.player.playableSelection
          difficulty = tour.difficulty
          format = tour.format == .pilot ? .express : tour.format
          restarting = true
        }
      }
    }
    if tour.hasFinals {
      Section("Race to the Finals") {
        if let projection = tour.projection { Text(projection).font(.subheadline.bold()) }
        let fourth = tour.standings[3]
        LabeledContent("Fourth place · \(fourth.id.displayName)",value:"\(fourth.points) pts")
        if tour.current?.stop.isFinals == true || tour.complete {
          Text("Rankings are final. The top four play for the trophy.").font(.footnote)
        } else {
          let cutoff = tour.calendar[tour.calendar.count-2]
          Text("The top four after \(cutoff.displayTitle) qualify. Ties use major titles, total titles, then opening rank.").font(.footnote)
        }
        calendar(tour)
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
        DisclosureGroup(draw.stop.displayTitle) {
          if let result = draw.receipt { receipt(result,seasonID:tour.id) }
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
      if stop.elite || stop.isFinals {
        Label(stop.venueLabel + (stop.indoor ? " · Indoor hard" : " · Elite 1000"),systemImage:stop.indoor ? "light.panel.fill" : "sportscourt")
          .font(.headline).foregroundStyle(.cyan)
      }
      let history = career.meetings(player:tour.player,rival:round.opponent)
      if !history.isEmpty {
        let here = history.filter { $0.surface == stop.venue.surface }
        let wins = history.filter(\.won).count
        let surfaceWins = here.filter(\.won).count
        Text("Tour H2H \(wins)–\(history.count-wins) · \(stop.surfaceName) \(surfaceWins)–\(here.count-surfaceWins)").font(.subheadline)
      }
      if let previous = tour.played.last(where:{ $0.includes(round.opponent) }) {
        Text("Rematch · You \(previous.winner == tour.player ? "won" : "lost") \(previous.result(for:tour.player) ?? "") last time.")
          .font(.subheadline.bold()).foregroundStyle(TennisTheme.lime)
      }
      Text("\(stop.surfaceName) · \(stop.reward)").font(.subheadline.bold())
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
      Button("Practice returns against a big server",systemImage:"tennisball") {
        let rival: AthleteModel = tour.player.isWoman ? .faye : .emil
        var settings = PracticeSettings(difficulty:tour.difficulty,style:rival.playStyle.baseStyle,
          surface:stop.venue.surface,allCourtTraining:false,scoring:.tiebreak,
          playerName:tour.player.displayName,opponentName:rival.displayName)
        settings.opponentSpecialty = .bigServer
        settings.venue = stop.venue
        var drill = PracticeEngine(settings:settings)
        drill.playerModels = [tour.player,rival]
        drill.scoring = PracticeScore(format:.tiebreak,firstServer:1)
        warmup = SavedPracticeMatch(owner:owner,engine:drill)
      }.buttonStyle(.borderless)
      Text("Unrated warm-up · Leave anytime without changing your draw.").font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical,6)
  }

  private func receipt(_ result: ProTourSeason.Receipt, seasonID: UUID) -> some View {
    VStack(alignment:.leading,spacing:5) {
      if result.wonTitle, let award = AwardDesign.tour(result.id) {
        TourAwardButton(design:award,result:result,seasonID:seasonID,seasonLabel:career.seasonLabel(seasonID))
      } else {
        Label("\(result.displayTitle) · +\(result.points) pts",systemImage:"checkmark.circle")
          .font(.headline).foregroundStyle(TennisTheme.lime)
      }
      if let host = result.host { Text(host).foregroundStyle(.cyan) }
      if let opponent = result.opponent {
        Text("\(result.finish) · \(result.score) vs \(opponent.displayName)")
      } else { Text(result.finish) }
      Text("Rank #\(result.before) → #\(result.after) · \(result.total) season pts").monospacedDigit()
      if !result.wonTitle { Text("Champion · \(result.champion.displayName)").foregroundStyle(.secondary) }
    }.font(.subheadline).padding(.vertical,4)
  }
}

struct ProTourCabinet: View {
  let career: SoloCareer
  var body: some View {
    let current = career.tour?.summary
    let seasons = [current].compactMap { $0 } + (career.pastTours ?? [])
    if seasons.contains(where:{ $0.receipts.contains(where:\.wonTitle) }) {
      Section("Pro Tour titles") {
        ForEach(seasons) { season in
          if season.sweep {
            Label("Season Sweep · " + career.seasonLabel(season.id),systemImage:"star.circle.fill").foregroundStyle(TennisTheme.lime)
          }
          ForEach(season.receipts.filter(\.wonTitle)) { result in
            VStack(alignment:.leading,spacing:5) {
              if let award = AwardDesign.tour(result.id) {
                TourAwardButton(design:award,result:result,seasonID:season.id,seasonLabel:career.seasonLabel(season.id))
              } else { Text(result.displayTitle).font(.headline) }
              Text("\(season.player.displayName) · \(result.score) vs \(result.opponent?.displayName ?? "Opponent")").font(.subheadline)
              Text("\(season.difficulty.rawValue) · \(result.date.formatted(date:.abbreviated,time:.omitted))")
                .font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }
    }
  }
}

private struct TourAwardButton: View {
  let design: AwardDesign
  let result: ProTourSeason.Receipt
  let seasonID: UUID
  let seasonLabel: String
  private var edition: AwardEdition { AwardEdition(series:"PRO",event:result.id,run:seasonID) }
  @State private var presenting = false

  var body: some View {
    Button { presenting = true } label: {
      HStack(spacing:10) {
        CabinetSilverware(design:design).frame(width:56,height:66).accessibilityHidden(true)
        VStack(alignment:.leading,spacing:3) {
          Text([result.displayTitle,result.host].compactMap { $0 }.joined(separator:" · ")).font(.headline).foregroundStyle(TennisTheme.lime)
          Text(design.rawValue).font(.subheadline.bold()).foregroundStyle(.primary)
          Text(seasonLabel).font(.caption)
          Text(edition.shortID).font(.caption2.monospaced()).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
          if result.points > 0 { Text("+\(result.points) pts").font(.caption).monospacedDigit() }
        }
        Spacer(minLength:0)
        Image(systemName:"view.3d").foregroundStyle(.secondary)
      }.contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHint("View trophy in 3D")
    .sheet(isPresented:$presenting) {
      NavigationStack {
        ScrollView {
          VStack(spacing:12) {
            Text([result.displayTitle,result.host].compactMap { $0 }.joined(separator:" · ")).font(.headline).foregroundStyle(TennisTheme.lime)
            Text(design.rawValue).font(.largeTitle.bold())
            Text(seasonLabel).font(.subheadline)
            Text(edition.id).font(.caption.monospaced()).textSelection(.enabled)
            SlamSilverware(design:design).frame(height:300)
              .accessibilityLabel(design.rawValue+" trophy")
            Text(result.champion.displayName).font(.title2.bold())
            if let host = result.host { Text(host).foregroundStyle(.cyan) }
      if let opponent = result.opponent { Text("\(result.score) vs \(opponent.displayName)") }
            Text(result.date.formatted(date:.long,time:.omitted)).foregroundStyle(.secondary)
          }.padding().frame(maxWidth:.infinity).multilineTextAlignment(.center)
        }
        .navigationTitle("Pro Tour champion")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement:.confirmationAction) { Button("Done") { presenting = false } }
        }
      }.preferredColorScheme(.dark)
    }
  }
}

private struct SeasonPulse: View {
  let id: UUID
  let owner: String
  @State private var voted = false
  var body: some View {
    if voted || UserDefaults.standard.bool(forKey:"pulse."+id.uuidString) { Text("Thanks for your feedback.") }
    else {
      Text("Would you play another season?")
      Button("Yes, one more") { vote("more") }
      Button("That’s enough for now") { vote("enough") }
    }
  }
  private func vote(_ response:String) {
    PilotLog.shared.record(response,id,owner:owner)
    UserDefaults.standard.set(true,forKey:"pulse."+id.uuidString)
    voted = true
  }
}
