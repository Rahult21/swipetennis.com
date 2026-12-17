import AVFoundation
import SwiftUI

/// The scene and the matchup graphic sample the same clock, even on a slow frame.
@MainActor final class EntranceClock: ObservableObject {
  @Published private var completed: UUID?
  private var current: UUID?
  private var start: TimeInterval?
  private var held = 0.0
  private var music: AVAudioPlayer?
  private var tossID: UUID?
  private var tossHeld = 0.0
  private var tossStart: TimeInterval?

  func tossSeconds(for id: UUID) -> Double {
    guard tossID == id else { return 0 }
    let elapsed = tossStart.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
    return min(MatchCoinToss.revealDuration,tossHeld + elapsed)
  }

  func startToss(_ id: UUID) {
    prepareMusic(for:id)
    if tossID != id {
      tossID = id
      tossHeld = 0
    }
    guard tossStart == nil, tossHeld < MatchCoinToss.revealDuration else { return }
    tossStart = ProcessInfo.processInfo.systemUptime
    playMusic(at:tossHeld,volume:tossHeld < MatchCoinToss.revealTime ? 0.7 : 0.36)
  }

  func duckTossMusic() {
    music?.setVolume(Immersion.shared.volume*0.36,fadeDuration:0.22)
  }

  func stopToss() {
    guard let tossID, tossStart != nil else { return }
    tossHeld = tossSeconds(for:tossID)
    tossStart = nil
    music?.pause()
  }

  private func prepareMusic(for id: UUID) {
    guard current != id else { return }
    stopToss()
    current = id
    held = 0
    start = nil
    music = nil
    if Immersion.shared.soundEnabled, MatchFlyover.musicEnabled(),
       let url = Bundle.main.url(forResource:MatchFlyover.nextTrack(),withExtension:"m4a") {
      music = try? AVAudioPlayer(contentsOf:url)
      music?.prepareToPlay()
    }
  }

  private func playMusic(at position: Double, volume: Float) {
    guard Immersion.shared.soundEnabled, MatchFlyover.musicEnabled(), let music, position < music.duration else { return }
    music.currentTime = position
    music.volume = Immersion.shared.volume*volume
    music.play()
  }

  var seconds: Double {
    guard let start else { return held }
    return min(MatchFlyover.duration,held + ProcessInfo.processInfo.systemUptime - start)
  }

  func pending(_ game: PracticeEngine) -> Bool {
    guard let toss = game.openingToss else { return false }
    return toss.server == nil && toss.call == nil && completed != game.coach.sessionID
  }

  func run(_ id: UUID) async {
    guard !Task.isCancelled, completed != id else { return }
    prepareMusic(for:id)
    start = ProcessInfo.processInfo.systemUptime
    playMusic(at:held,volume:1)
    do { try await Task.sleep(for:.seconds(MatchFlyover.duration-held)) } catch { return }
    guard !Task.isCancelled, current == id else { return }
    finish(id)
  }

  func finish(_ id: UUID) {
    guard current == id, completed != id else { return }
    stop()
    completed = id
  }

  func stop() {
    guard start != nil else { return }
    held = seconds
    start = nil
    music?.pause()
  }
}

struct MatchIntroduction: View {
  let game: PracticeEngine
  let clock: EntranceClock
  let wins: [Int]
  let recordTitle: String
  let cup: QuickCup?
  let ids: [String]
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var journal: AppStore
  @EnvironmentObject private var solo: SoloCareerStore
  private struct Stats {
    let record: MatchFlyover.Record?
    let rating: String
    let clubs, slams: Int?
  }

  private func stats(_ side: Int) -> Stats {
    let progress = solo.progress(for: account.owner)
    let id = ids.indices.contains(side) ? ids[side] : nil
    let mine = cup == nil ? side == 0 : id != nil && id == account.identity?.userID
    let player = cup?.player(id)
    let rating = player?.stRating ?? (mine ? account.identity?.stRating : nil)
    let story = game.settings.slamRound != nil
    let bot = side == 1 && !game.settings.local
    var points = side == 0 ? game.settings.rallyRatings?.near : game.settings.rallyRatings?.far
    if bot { points = game.settings.botST ?? CupLevel(game.settings.difficulty).startingBotSTR }
    var label = rating.map { String($0.label.dropFirst(4)) } ?? points.map { $0.formatted(.number.precision(.fractionLength(0...2))) } ?? "—"
    var record: MatchFlyover.Record?
    if let cup, let id {
      if let rating, player?.isBot == false {
        record = .ranked(rating)
      } else {
        let played = cup.matches.filter { $0.complete && $0.winnerID != nil && $0.playerIDs.contains(id) }
        record = .init(wins: played.filter { $0.winnerID == id }.count, matches: played.count, scope: "Cup")
      }
    } else if game.settings.tourMatch {
      let athlete = game.athleteModel(side)
      let played = progress.tour?.played.filter { $0.includes(athlete) } ?? []
      record = .init(wins:played.filter { $0.winner == athlete }.count,matches:played.count,scope:"Pro Tour")
    } else if story, let draw = progress.slam {
      let rounds = draw.rounds.filter { mine || $0.opponent == game.athleteModel(side) }
      let played = rounds.reduce(0) { $0 + $1.attempts }
      let won = rounds.filter { $0.winningScore != nil }.count
      record = .init(wins: mine ? won : played - won, matches: played, scope: "Draw")
      if mine { label = "9.5" }
    } else if let encounter = game.settings.clubEncounter {
      let results = mine ? progress.results : progress.meetings(with: encounter.rival)
      record = .init(wins: results.filter { $0.won == mine }.count, matches: results.count, scope: "Club")
    } else if journal.storageError == nil {
      let entries = journal.data.practiceHistory ?? []
      if mine {
        record = .init(wins: entries.filter { $0.won }.count, matches: entries.count, scope: "Practice")
      } else if bot {
        let matches = entries.filter { $0.opponentModel == game.athleteModel(1) && $0.coaching != nil }
        record = .init(wins: matches.filter { !$0.won }.count, matches: matches.count, scope: "On device")
      } else if game.name(1) != "Opponent" {
        record = .init(wins: wins[1], matches: wins[0] + wins[1], scope: "On device")
      }
    }
    return Stats(record: record, rating: label, clubs: rating?.clubTitles ?? (mine ? account.identity?.stRating?.clubTitles : nil),
                 slams: mine ? (progress.slamTrophies?.count ?? 0) : nil)
  }

  @Environment(\.scenePhase) private var phase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { geo in
      let compact = geo.size.height < 470
      let diameter = min(110, geo.size.width*0.235, geo.size.height*0.18)
      let players = [stats(0), stats(1)]
      TimelineView(.animation(minimumInterval:1/24)) { _ in
        let time = clock.seconds
        let head = MatchFlyover.showsHeadToHead(at: time)
        let fade = MatchFlyover.matchupOpacity(at:time,reduceMotion:reduceMotion)
        ZStack {
          LinearGradient(colors:[.black.opacity(0.48),.clear,.clear,.black.opacity(0.54)],
                         startPoint:.top,endPoint:.bottom).ignoresSafeArea()
          VStack(spacing:4) {
            Text(game.settings.venueLabel).font(.title3.bold())
            if let stop = game.settings.tourStop {
              Text(stop.displayTitle).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            }
            Text((game.settings.tourStop?.indoor == true ? "INDOOR " : "") + game.settings.surface.rawValue.uppercased() + " COURT").font(.caption2.bold()).tracking(2)
          }.shadow(radius:4).frame(maxHeight:.infinity,alignment:.top).padding(.top,14)
          if fade > 0 {
            VStack(spacing:compact ? 4 : 12) {
              HStack(spacing:0) {
                portrait(0,diameter:diameter)
                Text("VS").font(.title2.bold().italic()).shadow(radius:3)
                portrait(1,diameter:diameter)
              }
              if head {
                HStack(spacing:14) {
                  Text("\(wins[0])")
                  Text(recordTitle).font(.caption2.bold()).tracking(1)
                  Text("\(wins[1])")
                }.font(.title3.bold().monospacedDigit()).padding(.horizontal,18).padding(.vertical,6)
                  .background(.black.opacity(0.72),in:Capsule())
                  .accessibilityElement(children:.combine).accessibilityIdentifier("introWins")
              } else {
                comparison(players, compact: compact)
              }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration:0.25), value:head)
            .frame(maxWidth:520).padding(.vertical,compact ? 2 : 18)
            .background(LinearGradient(colors:[.clear,.black.opacity(0.4),.black.opacity(0.5),.clear],
                                       startPoint:.top,endPoint:.bottom))
            .opacity(fade)
          }
          HStack(spacing:9) {
            ZStack {
              Circle().stroke(.white.opacity(0.3),lineWidth:3)
              Circle().trim(from:0,to:1-time/MatchFlyover.duration)
                .stroke(TennisTheme.lime,style:StrokeStyle(lineWidth:3,lineCap:.round)).rotationEffect(.degrees(-90))
            }.frame(width:17,height:17)
            Text("Coin toss in \(max(1,Int(ceil(MatchFlyover.duration-time))))s")
              .font(.subheadline.weight(.semibold).monospacedDigit())
            Divider().frame(height:16).overlay(.white.opacity(0.45))
            Button { clock.finish(game.coach.sessionID) } label: {
              Label("Skip",systemImage:"forward.end.fill").font(.subheadline.bold())
                .frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("skipMatchIntro")
          }.padding(.horizontal,16).frame(minHeight:44).background(.black.opacity(0.65),in:Capsule())
            .frame(maxHeight:.infinity,alignment:.bottom).padding(.bottom,16)
        }.foregroundStyle(.white).frame(width:geo.size.width,height:geo.size.height)
      }
    }
    .contentShape(Rectangle())
    .task(id:phase) {
      if phase == .active { await clock.run(game.coach.sessionID) }
      else { clock.stop() }
    }
    .onDisappear { clock.stop() }
  }

  private func comparison(_ players: [Stats], compact: Bool) -> some View {
    VStack(spacing:compact ? 2 : 7) {
      line("Record", players.map { $0.record?.scope ?? "—" }, compact)
      line("Wins", players.map { $0.record.map { String($0.wins) } ?? "—" }, compact)
      line("Losses", players.map { $0.record.map { String($0.losses) } ?? "—" }, compact)
      line("STR", players.map { $0.rating }, compact, highlight:true)
      line("Club trophies", players.map { $0.clubs.map(String.init) ?? "—" }, compact)
      line("Major titles", players.map { $0.slams.map(String.init) ?? "—" }, compact)
    }
    .padding(.vertical,compact ? 5 : 13)
    .background(.black.opacity(0.72), in:RoundedRectangle(cornerRadius:16))
    .padding(.horizontal,16)
    .accessibilityElement(children:.contain).accessibilityIdentifier("introStats")
  }

  private func line(_ title: String, _ pair: [String], _ compact: Bool, highlight: Bool = false) -> some View {
    HStack(spacing:2) {
      Text(pair[0]).frame(maxWidth:.infinity)
      Text(title).font(compact ? .caption2.bold() : .caption.bold())
        .foregroundStyle(.white.opacity(0.8)).frame(width:104)
      Text(pair[1]).frame(maxWidth:.infinity)
    }
    .lineLimit(1).minimumScaleFactor(0.65)
    .font(compact ? .caption.bold() : .subheadline.bold()).monospacedDigit()
    .foregroundStyle(highlight ? TennisTheme.lime : Color.white)
    .accessibilityElement(children:.combine)
  }

  private func portrait(_ side: Int, diameter: CGFloat) -> some View {
    let tint = side == 0 ? Color.cyan : Color.orange
    return VStack(spacing:8) {
      Image("Tour" + game.athleteModel(side).rawValue.replacingOccurrences(of:" ",with:""))
        .resizable().scaledToFill().frame(width:diameter,height:diameter)
        .background(tint.gradient).clipShape(Circle())
        .overlay(Circle().stroke(.white,lineWidth:2))
        .shadow(color:tint,radius:12).accessibilityHidden(true)
      Text(side == 1 && game.name(1) == "Opponent" ? game.athleteModel(1).displayName : game.name(side)).font(.headline.bold().italic()).lineLimit(1).minimumScaleFactor(0.55)
        .shadow(color:.black,radius:3,y:2)
    }.padding(.horizontal,8).frame(maxWidth:.infinity)
  }
}
