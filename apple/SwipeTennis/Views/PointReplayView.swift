import SwiftUI

struct ReplayReview: Identifiable {
  let id = UUID()
  let clip: PointReplay
  let additionalSmash: PointReplay?
  let surface: CourtSurface
  let side: Int
  let venue: TennisVenue?
  let tourStop: ProTourStop?
  let winner: Int
  let models: [AthleteModel]
  let names: [String]
  let score: PracticeScore
  let round: String?
  let broadcast: PointBroadcast
  let automatic: Bool
  let speaksHandshake: Bool
  let official: MatchOfficial
  let stadium: CourtReplayView?
  @MainActor init(clip: PointReplay, game: PracticeEngine, side: Int = 0,
       automatic: Bool = false, stadium: CourtReplayView? = nil) {
    official = game.matchOfficial
    self.stadium = stadium
    tourStop = game.settings.tourStop
    score = game.scoring
    round = game.settings.slamRound
    models = [game.athleteModel(0), game.athleteModel(1)]
    names = [game.name(0), game.name(1)]
    winner = MatchHandshake.reviewWinner(match:game.scoring.winner,point:game.coach.records.last?.winner,
                                         hitter:clip.strikes.last?.hitter)
    let recording = clip.canPlay ? clip : PointReplay.restoredFlight(from:game)
    additionalSmash = recording.additionalSmash(for:winner)
    var shot = recording.winningShot(for:winner)
    let hit = recording.strikes.last
    let cleanWinner = automatic && hit?.hitter == winner && hit?.fault == false
    let matchVictory = automatic && game.phase == .finished && models[winner].isWoman
    broadcast = PointBroadcast(shot, celebration: matchVictory ? .matchWin : cleanWinner ? game.pointResolution?.celebration : nil)
    if game.phase == .finished, game.scoring.winner != nil {
      let greeting = Immersion.shared.handshake(for:game.coach.sessionID,automatic:automatic)
      speaksHandshake = greeting.speaks
      shot.appendHandshake(from:game.players.map(\.pos),finalFrame:recording.frames.last,venue:game.settings.matchVenue,
                           winner:winner,models:models,dialogue:greeting.dialogue ?? .firstExchange)
    } else { speaksHandshake = false }
    self.clip = shot
    surface = game.settings.surface
    venue = game.settings.matchVenue
    self.side = side
    self.automatic = automatic
  }
}

struct PointReplayView: View {
  let review: ReplayReview
  let close: () -> Void
  @State private var finishedSmash = false

  var body: some View {
    if review.automatic, let smash = review.additionalSmash, !finishedSmash {
      ReplayPlayback(review:review, clip:smash, broadcast:PointBroadcast(smash, celebration:nil),
        isSmash:true, close:{ finishedSmash = true })
    } else {
      ReplayPlayback(review:review, clip:review.clip, broadcast:review.broadcast,
        isSmash:review.clip.strikes.last?.jumpingSmash == true, close:close)
    }
  }
}

private struct ReplayPlayback: View {
  let clip: PointReplay
  let broadcast: PointBroadcast
  let isSmash: Bool
  let close: () -> Void
  @Environment(\.scenePhase) private var phase
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let review: ReplayReview
  @State private var angle = ReplayAngle.stroke
  @State private var offset: Double
  @State private var anchor: TimeInterval?
  @State private var resumeAfterScrub = false
  @State private var playbackID = 0
  @State private var decision = false
  @State private var looping = false
  @State private var quarterSpeed = false
  @State private var hasStarted = false
  @State private var highlight: Image?

  init(review: ReplayReview, clip: PointReplay, broadcast: PointBroadcast, isSmash: Bool, close: @escaping () -> Void) {
    self.close = close
    self.clip = clip
    self.broadcast = broadcast
    self.isSmash = isSmash
    self.review = review
    _offset = State(initialValue: 0)
  }
  private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
  private var shotDuration: Double { clip.canPlay ? broadcast.duration : 0 }
  private var length: Double { review.automatic ? shotDuration + (clip.handshake?.duration ?? 0) : clip.duration }
  private var cursor: Double {
    let elapsed = offset + (anchor.map { max(0, clock - $0) * (review.automatic ? 1 : quarterSpeed ? 0.25 : PointReplay.speed) } ?? 0)
    if looping, let window = clip.contactWindow { return PointReplay.loopTime(elapsed,in:window) }
    return min(length,elapsed)
  }
  private func pause() { offset = cursor; anchor = nil; Immersion.shared.stopGreeting() }
  private func play() {
    if offset >= length { offset = 0 }
    playbackID += 1; anchor = clock
  }
  private func seek(_ value: Double) {
    let playing = anchor != nil
    offset = value; anchor = playing ? clock : nil; playbackID += 1
  }
  private func inspect(_ time: Double) {
    pause()
    looping = false
    seek(time)
  }
  private func timeText(_ time: Double) -> String {
    String(format: "%d:%04.1f", Int(time) / 60, time.truncatingRemainder(dividingBy: 60))
  }

  private func sourceTime(_ elapsed: Double) -> Double {
    guard review.automatic else { return elapsed }
    if elapsed >= shotDuration { return (clip.ceremonyStart ?? broadcast.end) + elapsed - shotDuration }
    return broadcast.sourceTime(at:elapsed)
  }

  private var viewport: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 60, paused: anchor == nil)) { _ in
      let elapsed = cursor
      let highContact = isSmash && angle == .stroke && !review.automatic
      let reacting = review.automatic && elapsed < broadcast.reactionDuration
      let time = sourceTime(elapsed)
      ReplayCourt(replay: clip, surface: review.surface, official:review.official, venue:review.venue, tourStop:review.tourStop, localSide:review.side, angle: review.side == 1 && (angle == .you || angle == .opponent) ? (angle == .you ? .opponent : .you) : angle, seconds: time,
        playing: anchor != nil, playbackID: playbackID, playbackStart:sourceTime(offset), reduceMotion: reduceMotion, automatic:review.automatic, reactionTime:reacting ? elapsed : nil, celebration:broadcast.celebration, winner:review.winner, liveStadium:review.stadium)
        .accessibilityLabel(reacting ? (review.winner == review.side ? "You celebrate on court" : "Opponent celebrates on court") : "\(angle.rawValue) camera")
        .overlay(alignment: highContact ? .bottomTrailing : .top) {
          if !review.automatic {
            PointScoreboard(score:review.score, names:review.names, round:review.round)
              .scaleEffect(highContact ? 0.8 : 1,anchor:.bottomTrailing).padding(8)
          }
        }
        .overlay(alignment: .bottom) {
          if let start = clip.ceremonyStart, let handshake = clip.handshake,
             let greeting = handshake.greeting(at:time-start) {
            VStack(spacing: 3) {
              HStack(spacing:5) {
                if greeting.speaker == review.winner {
                  Image(systemName:"trophy.fill").accessibilityHidden(true)
                }
                Text(review.names[greeting.speaker])
                Text(greeting.speaker == review.winner ? "· Winner" : "· Runner-up")
              }.font(.caption.bold()).foregroundStyle(.mint)
              Text(handshake.words(for:greeting.line))
                .font(.subheadline.weight(.semibold))
            }.multilineTextAlignment(.center).foregroundStyle(.white)
              .padding(.horizontal, 14).padding(.vertical, 8)
              .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 12))
              .padding(.bottom, 10).accessibilityElement(children:.combine)
              .accessibilityIdentifier(greeting.line == .thanks ? "netGreetingFirst" : "netGreetingReply")
          }
        }
        .onChange(of: elapsed >= length) { _, ended in if ended && !review.automatic { pause() } }
    }
  }

  private func controls(sideBySide: Bool) -> some View {
    VStack(spacing: 10) {
      let columns = Array(repeating:GridItem(.flexible(),spacing:4),count:sideBySide ? 2 : ReplayAngle.allCases.count)
      LazyVGrid(columns:columns,spacing:4) {
        ForEach(ReplayAngle.allCases, id: \.self) { view in
          Button { angle = view } label: {
            Text(view.rawValue).font(.subheadline.weight(.semibold))
              .frame(maxWidth: .infinity, minHeight: 44)
              .foregroundStyle(view == angle ? Color.white : Color.primary)
              .background(view == angle ? Color(red: 0.10, green: 0.38, blue: 0.29) : .clear, in: Capsule())
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(view == angle ? .isSelected : [])
          .accessibilityIdentifier("replayCamera\(view.rawValue)")
        }
      }
      .padding(3).background(.quaternary, in: RoundedRectangle(cornerRadius:sideBySide ? 18 : 28))
      TimelineView(.animation(minimumInterval: 0.1, paused: anchor == nil)) { _ in
        let time = cursor
        VStack(spacing: 10) {
          HStack(spacing: 12) {
            Button {
              if anchor != nil { pause() } else { play() }
            } label: {
              Image(systemName: anchor != nil ? "pause.fill" : time >= clip.duration ? "arrow.counterclockwise" : "play.fill")
                .frame(width: 44,height: 44)
            }.accessibilityLabel(anchor != nil ? "Pause replay" : "Play replay")
              .accessibilityIdentifier("replayPlay")
            if let window = clip.contactWindow {
              Button {
                if looping { let here = cursor; looping = false; seek(here) }
                else { looping = true; seek(window.lowerBound); play() }
              } label: {
                Image(systemName:"repeat.1").frame(minWidth:34,minHeight:44)
              }.foregroundStyle(looping ? Color.accentColor : Color.secondary)
                .accessibilityLabel(looping ? "Stop looping contact" : "Loop racket contact")
                .accessibilityAddTraits(looping ? .isSelected : [])
                .accessibilityIdentifier("loopContact")
            }
            Slider(value: Binding(get: { time }, set: { looping = false; seek($0) }), in: 0...max(PointReplay.tick,clip.duration)) { editing in
              if editing { resumeAfterScrub = anchor != nil; pause() }
              else if resumeAfterScrub { resumeAfterScrub = false; play() }
            }.accessibilityLabel("Point timeline").accessibilityValue(timeText(time))
            if clip.playerModels?.allSatisfy(\.usesFittedReplayPresentation) == true {
              Button {
                // Rebase the clock at the visible frame without seeking,
                // restarting the loop or triggering the strike sound twice.
                offset = cursor
                if anchor != nil { anchor = clock }
                quarterSpeed.toggle()
              } label: {
                Text(quarterSpeed ? "0.25×" : "0.5×")
                  .font(.subheadline.bold().monospacedDigit()).frame(minWidth:52,minHeight:44)
              }
              .accessibilityLabel("Replay speed")
              .accessibilityValue(quarterSpeed ? "Quarter speed" : "Half speed")
              .accessibilityIdentifier("replaySpeed")
            } else {
              Text("0.5×").font(.subheadline.bold().monospacedDigit())
            }
          }
          HStack {
            Text(timeText(time)).accessibilityIdentifier("replayTime")
            Spacer()
            if let contact = clip.strikes.last {
              Button("Contact", systemImage:"scope") { inspect(contact.time) }
                .frame(minHeight:44)
                .accessibilityLabel("Freeze at racket contact").accessibilityIdentifier("freezeContact")
            }
            if let bounce = clip.lastShotBounceTime {
              Button("Bounce", systemImage:"smallcircle.filled.circle") { inspect(bounce) }
                .frame(minHeight:44)
                .accessibilityLabel("Freeze at ball bounce").accessibilityIdentifier("freezeBounce")
            }
            Spacer()
            Text(timeText(clip.duration))
          }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
      }
    }.padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
  }

  var body: some View {
    GeometryReader { bounds in
      let sideBySide = !review.automatic && bounds.size.width > bounds.size.height
      VStack(spacing:0) {
        if review.automatic {
          VStack(spacing:0) {
            header
            replayScore
          }.background(Color(red:0.035,green:0.11,blue:0.12))
            .environment(\.colorScheme,.dark).tint(.mint)
        } else { header }
        GeometryReader { area in
          let layout = sideBySide ? AnyLayout(HStackLayout(spacing:0)) : AnyLayout(VStackLayout(spacing:0))
          layout {
            viewport.frame(maxWidth:.infinity,maxHeight:.infinity)
            if !review.automatic {
              controls(sideBySide:sideBySide)
                .frame(width:sideBySide ? min(318,area.size.width*0.37) : nil)
                .frame(maxHeight:sideBySide ? .infinity : nil)
                .background(.bar)
            }
          }.frame(width:area.size.width,height:area.size.height)
        }
      }.frame(width:bounds.size.width,height:bounds.size.height)
    }
    .frame(maxWidth:.infinity,maxHeight:.infinity)
    .contentShape(Rectangle())
    .accessibilityElement(children:.contain)
    .accessibilityAddTraits(.isModal)
    .sheet(isPresented:$decision) {
      if let moment = clip.decisions[review.side] {
        NavigationStack {
          DecisionReviewView(moment:moment)
            .safeAreaInset(edge:.bottom) {
              if let height = clip.heights[review.side] { Text(height.label + " · " + height.cue).font(.subheadline).padding() }
            }
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Done") { decision = false } } }
        }
      }
    }
    .task {
      guard !review.automatic else { return }
      let renderer = ImageRenderer(content: RallyHighlight(review:review))
      renderer.scale = 2
      if let graphic = renderer.uiImage { highlight = Image(uiImage:graphic) }
    }
    .onDisappear { pause() }
    .onChange(of: phase, initial: true) { _, phase in
      guard phase == .active else { pause(); return }
      if review.automatic && length <= 0 { close(); return }
      if review.automatic || (!hasStarted && !reduceMotion) { play() }
      hasStarted = true
    }
    .task(id: playbackID) {
      guard review.speaksHandshake, let handshake = clip.handshake, anchor != nil else { return }
      for line in MatchHandshake.Greeting.allCases {
        let range = handshake.greetingRange(line)
        let start = shotDuration + handshake.arrival + range.lowerBound
        if cursor >= shotDuration + handshake.arrival + range.upperBound { continue }
        do { try await Task.sleep(for: .seconds(max(0, start - cursor))) } catch { return }
        guard !Task.isCancelled, phase == .active, anchor != nil else { return }
        let speaker = handshake.speaker(for:line)
        let recording = handshake.recording(for:line,player:review.models[speaker])
        Immersion.shared.speakGreeting(recording,offset:max(0,cursor-start))
      }
    }
    .task(id: anchor) {
      // The automatic cut back to the match also runs when SwiftUI throttles frame updates.
      guard review.automatic, let start = anchor else { return }
      do { try await Task.sleep(for: .seconds(max(0, length - offset - (clock - start)))) }
      catch { return }
      guard !Task.isCancelled, anchor == start, phase == .active else { return }
      close()
    }
  }
  // Reserve a strip outside the image so a high contact or racket salute
  // can use the full height of the camera frame.
  private var replayScore: some View {
    HStack(spacing:10) {
      ForEach(0..<2) { side in
        if side == 1 {
          Text(review.round ?? (review.score.format == .tennis ? "Games · Points" : "Tiebreak"))
            .font(.caption2.bold()).foregroundStyle(.secondary)
        }
        HStack(spacing:6) {
          Text(review.names[side]).lineLimit(1)
          if review.score.format == .tennis { Text(String(review.score.games[side])).foregroundStyle(.secondary) }
          Text(review.score.pointLabel(side)).bold().foregroundStyle(side == review.winner ? Color.mint : .white)
        }.frame(maxWidth:.infinity,alignment:side == 0 ? .leading : .trailing)
          .accessibilityElement(children:.combine)
      }
    }.font(.subheadline.monospacedDigit()).foregroundStyle(.white)
      .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal,16).padding(.bottom,9)
      .accessibilityElement(children:.contain).accessibilityIdentifier("pointScoreboard")
  }

  private var header: some View {
    HStack(spacing:12) {
      if review.automatic {
        TimelineView(.animation(minimumInterval:0.1,paused:anchor == nil)) { _ in
          Text(clip.handshake != nil && cursor >= shotDuration ? "At the net" : cursor < broadcast.reactionDuration ? "Courtside" : "Shot replay")
            .font(.subheadline).accessibilityIdentifier("playingHighlight")
        }
      } else if let highlight {
        ShareLink(item:highlight,preview:SharePreview("SwipeTennis point",image:highlight)) {
          Label("Share highlight",systemImage:"square.and.arrow.up").labelStyle(.iconOnly)
        }
      }
      Spacer()
      Text(isSmash ? "Jump smash" : review.automatic ? "Point highlight" : "Point-ending shot").font(.headline)
      Spacer()
      if !review.automatic, clip.decisions[review.side] != nil {
        Button { pause(); decision = true } label: { Image(systemName:"scope") }
          .accessibilityLabel("Replay the decision")
      }
      Button(review.automatic ? "Skip" : "Done") {
        if review.automatic, clip.handshake != nil, cursor < shotDuration { seek(shotDuration) }
        else { close() }
      }.frame(minHeight:44)
    }.padding(.horizontal,16).background { if !review.automatic { Rectangle().fill(.regularMaterial) } }
  }

}

private struct RallyHighlight: View {
  let review: ReplayReview
  var body: some View {
    VStack(alignment:.leading,spacing:12) {
      Text("SwipeTennis").font(.headline)
      Text("Point replay").font(.largeTitle.bold())
      Canvas { context,size in
        func position(_ ball: CourtPoint3D) -> CGPoint {
          let x = CGFloat(ball.x) / PracticeEngine.width
          let y = CGFloat(ball.z) / PracticeEngine.length
          return CGPoint(x:12 + (review.side == 0 ? x : 1-x)*(size.width-24),
                         y:18 + (review.side == 0 ? y : 1-y)*(size.height-36))
        }
        let court = CGRect(origin:.zero,size:size).insetBy(dx:12,dy:18)
        context.stroke(Path(court),with:.color(.white),lineWidth:2)
        var net = Path(); net.move(to:CGPoint(x:0,y:court.midY)); net.addLine(to:CGPoint(x:size.width,y:court.midY))
        context.stroke(net,with:.color(.white.opacity(0.7)),style:StrokeStyle(lineWidth:2,dash:[4,4]))
        var path = Path()
        let frames = review.clip.frames, strideSize = max(1, frames.count/500)
        for index in stride(from:0,to:frames.count,by:strideSize) {
          let p = position(frames[index].ball)
          if index == 0 { path.move(to:p) } else { path.addLine(to:p) }
        }
        context.stroke(path,with:.color(.yellow),lineWidth:2)
        for hit in review.clip.strikes {
          let p = position(hit.point)
          context.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(.white))
        }
      }.frame(height:350)
      Text("\(review.clip.strikes.count) contacts · \(review.surface.rawValue) court").font(.subheadline)
    }.padding(24).frame(width:300).background(Color(red:0.06,green:0.29,blue:0.22)).foregroundStyle(.white)
  }
}
