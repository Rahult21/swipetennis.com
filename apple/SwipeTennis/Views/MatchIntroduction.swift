import AVFoundation
import SwiftUI

/// The scene and the matchup graphic sample the same clock, even on a slow frame.
@MainActor final class EntranceClock: ObservableObject {
  @Published private var completed: UUID?
  private var current: UUID?
  private var start: TimeInterval?
  private var held = 0.0
  private var music: AVAudioPlayer?

  var seconds: Double {
    guard let start else { return held }
    return min(MatchFlyover.duration,held + ProcessInfo.processInfo.systemUptime - start)
  }

  func pending(_ game: PracticeEngine) -> Bool {
    guard let toss = game.openingToss else { return false }
    return toss.call == nil && completed != game.coach.sessionID
  }

  func run(_ id: UUID) async {
    guard !Task.isCancelled, completed != id else { return }
    if current != id {
      current = id
      held = 0
      let defaults = UserDefaults.standard
      let track = MatchFlyover.track(excluding:defaults.integer(forKey:"lastEntranceTrack"))
      defaults.set(track,forKey:"lastEntranceTrack")
      if let url = Bundle.main.url(forResource:"entrance-\(track)",withExtension:"m4a") {
        music = try? AVAudioPlayer(contentsOf:url)
        music?.prepareToPlay()
      }
    }
    start = ProcessInfo.processInfo.systemUptime
    if Immersion.shared.soundEnabled {
      music?.currentTime = held
      music?.volume = Immersion.shared.volume
      music?.play()
    }
    do { try await Task.sleep(for:.seconds(MatchFlyover.duration-held)) } catch { return }
    guard !Task.isCancelled else { return }
    stop()
    completed = id
    music = nil
  }

  func stop() {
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
  @Environment(\.scenePhase) private var phase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    GeometryReader { geo in
      let diameter = min(114,geo.size.width*0.247,geo.size.height*0.24)
      TimelineView(.animation(minimumInterval:1/24)) { _ in
        let time = clock.seconds
        let fade = reduceMotion ? 1.0 : min(1,max(0,(time-0.6)/0.65),max(0,(14.5-time)/0.7))
        ZStack {
          LinearGradient(colors:[.black.opacity(0.48),.clear,.clear,.black.opacity(0.54)],
                         startPoint:.top,endPoint:.bottom).ignoresSafeArea()
          VStack(spacing:4) {
            Text(game.settings.matchVenue.rawValue).font(.title3.bold())
            Text(game.settings.surface.rawValue.uppercased() + " COURT").font(.caption2.bold()).tracking(2)
          }.shadow(radius:4).frame(maxHeight:.infinity,alignment:.top).padding(.top,14)
          VStack(spacing:10) {
            HStack(spacing:0) {
              portrait(0,diameter:diameter)
              Text("VS").font(.title2.bold().italic()).shadow(radius:3)
              portrait(1,diameter:diameter)
            }
            HStack(spacing:14) {
              Text("\(wins[0])")
              Text(recordTitle).font(.caption2.bold()).tracking(1)
              Text("\(wins[1])")
            }.font(.title3.bold().monospacedDigit()).padding(.horizontal,18).padding(.vertical,6)
              .background(.black.opacity(0.72),in:Capsule())
              .accessibilityElement(children:.combine).accessibilityIdentifier("introWins")
          }
          .frame(maxWidth:520).padding(.vertical,24)
          .background(LinearGradient(colors:[.clear,.black.opacity(0.4),.black.opacity(0.5),.clear],
                                     startPoint:.top,endPoint:.bottom))
          .opacity(fade)
          HStack(spacing:9) {
            ZStack {
              Circle().stroke(.white.opacity(0.3),lineWidth:3)
              Circle().trim(from:0,to:1-time/MatchFlyover.duration)
                .stroke(TennisTheme.lime,style:StrokeStyle(lineWidth:3,lineCap:.round)).rotationEffect(.degrees(-90))
            }.frame(width:17,height:17)
            Text("Coin toss in \(max(1,Int(ceil(MatchFlyover.duration-time))))s")
              .font(.subheadline.weight(.semibold).monospacedDigit())
          }.padding(.horizontal,16).padding(.vertical,10).background(.black.opacity(0.55),in:Capsule())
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
