import SwiftUI

extension GrandSlam {
  var colors: [Color] {
    switch self {
    case .australian: [Color(red:0.01,green:0.18,blue:0.46), Color(red:0.01,green:0.46,blue:0.73)]
    case .french: [Color(red:0.36,green:0.10,blue:0.06), Color(red:0.74,green:0.30,blue:0.15)]
    case .wimbledon: [Color(red:0.02,green:0.19,blue:0.20), Color(red:0.06,green:0.42,blue:0.39)]
    case .us: [Color(red:0.04,green:0.08,blue:0.25), Color(red:0.09,green:0.21,blue:0.60)]
    }
  }
  var accent: Color {
    switch self { case .australian: .cyan; case .french: .orange; case .wimbledon: Color(red:1,green:0.95,blue:0.79); case .us: .yellow }
  }
  var backdrop: LinearGradient { LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing) }

  var stadium: Image { Image(presentation.stadiumAsset) }

  var invitationArt: some View {
    GeometryReader { size in
      ZStack {
        backdrop
        stadium.resizable().scaledToFill()
          .frame(width:size.size.width*0.63,height:size.size.height)
          .clipped()
          .frame(width:size.size.width,alignment:.trailing)
          .mask(LinearGradient(stops:[.init(color:.clear,location:0.39),
            .init(color:.black,location:0.89)],startPoint:.leading,endPoint:.trailing))
        LinearGradient(colors:[colors[0].opacity(0.65),colors[0].opacity(0.44),.clear],
                       startPoint:.leading,endPoint:.trailing)
      }.frame(width:size.size.width,height:size.size.height).clipped()
    }.accessibilityHidden(true)
  }
}

struct DrawPortrait: View {
  let player: AthleteModel
  let size: CGFloat

  var body: some View {
    Image("Tour" + player.rawValue.replacingOccurrences(of:" ",with:""))
      .resizable().scaledToFill().frame(width:size,height:size).clipShape(Circle())
      .overlay(Circle().stroke(.white.opacity(0.24),lineWidth:1))
      .accessibilityHidden(true)
  }
}

private struct InvitedAthlete: View {
  let player: AthleteModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var presented = false

  var body: some View {
    MatchdayPlayer(model:player,move:.racketTaps,reduceMotion:reduceMotion) {
      presented = true
    }
    .frame(width:114,height:202)
    .overlay {
      DrawPortrait(player:player,size:90)
        .opacity(presented ? 0 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration:0.25),value:presented)
    }
    .accessibilityElement(children:.ignore).accessibilityLabel(player.displayName)
    .accessibilityValue(presented ? "Ready" : "Loading")
    .accessibilityIdentifier("invitedAthlete")
  }
}

struct SlamCareerView: View {
  let owner: String
  @Environment(\.dynamicTypeSize) private var typeSize
  @EnvironmentObject private var store: SoloCareerStore
  @State private var player = AthleteModel.selected
  @State private var pickingPlayer = false
  @State private var event = GrandSlam.australian
  @State private var length = SlamLength.short
  @State private var match: SavedPracticeMatch?
  @State private var drill: DemoLesson?
  @State private var scouting = false
  @State private var error: String?
  @State private var abandoning: UUID?
  @State private var celebration: SlamTrophy?
  @State private var playingFinal: UUID?
  private var career: SoloCareer { store.progress(for:owner) }

  var body: some View {
    CourtMenu(.list) {
      Section {
        ProTourLink(owner:owner)
      } footer: {
        Text("Chase the Four lets you retry any round for a trophy. Only Pro Tour awards season points.")
      }
      if let journey = career.slam { draw(journey) } else { invitation }
      if let message = error ?? store.loadError {
        Label(message,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
      }
      Section {
        if let latest = career.slamTrophies?.max(by:{ $0.wonAt < $1.wonAt }) {
          ChallengeFromSolo(surface:latest.event.venue.surface.rawValue)
        }
        NavigationLink { TourCareerView(trophiesOnly:true) } label: {
          HStack {
            Label("Trophy cabinet",systemImage:"trophy")
            Spacer()
            let collected = Set((career.slamTrophies ?? []).map(\.event)).count
            Text("\(collected) of 4 majors").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          }
        }.accessibilityIdentifier("slamCabinet")
        NavigationLink { CareerBackupView(owner:owner).id(owner) } label: {
          Label("Career backup & pilot settings", systemImage:"icloud")
        }
        NavigationLink { SoloCareerView(owner:owner) } label: {
          Label(career.active == nil && career.results.isEmpty ? "Club debut" : "Continue club debut",systemImage:"figure.tennis")
        }.accessibilityIdentifier("clubChapter")
      }
      if let journey = career.slam {
        Section {
          Button(journey.complete ? "Finish journey" : "Abandon journey", role:.destructive) {
            abandoning = journey.id
          }.accessibilityIdentifier("abandonJourney")
        } footer: {
          Text("Your draw and score stay on this device until you end this journey. Earned trophies stay in your cabinet.")
        }
      }
    }
    .navigationTitle(GrandSlam.journey).navigationBarTitleDisplayMode(.inline)
    .onChange(of:owner,initial:true) { _, id in perform { try store.claimGuest(for:id) } }
    .confirmationDialog("End this journey?",isPresented:Binding(get:{ abandoning != nil },set:{ if !$0 { abandoning = nil } }),
                        titleVisibility:.visible,presenting:abandoning) { id in
      Button("End journey",role:.destructive) { perform { try store.abandonSlam(owner:owner,id:id); scouting = false } }
      Button("Keep playing",role:.cancel) {}
    } message: { _ in Text("The draw and saved match will be removed. Your trophies and club career are safe.") }
    .sheet(isPresented:$pickingPlayer) {
      CareerPlayerPicker(player:$player,pickingPlayer:$pickingPlayer)
    }
    .fullScreenCover(item:$match,onDismiss:{
      if let id = playingFinal { celebration = career.slamTrophies?.first { $0.id == id } }
      playingFinal = nil
    }) { saved in PracticeGameView(match:saved) }
    .fullScreenCover(item:$drill) { ShotDemoFlowView(first:$0) }
    .fullScreenCover(item:$celebration) { trophy in SlamCelebration(trophy:trophy) }
  }

  private func perform(_ action: () throws -> Void) {
    do { try action(); error = nil } catch { self.error = error.localizedDescription }
  }

  private var journeyLengths: some View {
    Picker("Journey length",selection:$length) {
      ForEach(SlamLength.allCases,id:\.self) { size in
        Text(typeSize.isAccessibilitySize ? "\(size.title) · \(size.rawValue) matches" : "\(size.title) · \(size.rawValue)")
          .tag(size)
      }
    }
    .accessibilityIdentifier("journeyLength")
  }

  private var invitation: some View {
    Section {
      HStack(spacing:0) {
        VStack(alignment:.leading,spacing:8) {
          Text(GrandSlam.series.uppercased()).font(.caption2.bold()).tracking(1.1).foregroundStyle(event.accent)
          Text(event.title).font(.title.bold()).lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.70)
          Text("\(event.venue.rawValue) · \(event.venue.surface.rawValue)").font(.subheadline.weight(.medium))
          Text("\(player.displayName), you’ve reached STR 9.5. We’ve saved you a place in qualifying.")
            .font(.callout)
        }.frame(maxWidth:.infinity,alignment:.leading)
        InvitedAthlete(player:player).id(player)
      }.padding(.vertical,8).foregroundStyle(.white).listRowBackground(event.invitationArt)
      Button { pickingPlayer = true } label: {
        HStack {
          Text("Avatar").foregroundStyle(.white)
          Spacer()
          Text(player.displayName)
          Image(systemName:"chevron.up.chevron.down").font(.caption)
        }.contentShape(Rectangle())
      }.accessibilityIdentifier("slamAvatar")
      Picker("Major",selection:$event) {
        ForEach(GrandSlam.allCases,id:\.self) { Text($0.title).tag($0) }
      }.accessibilityIdentifier("slamEvent")
      VStack(alignment:.leading,spacing:8) {
        if typeSize.isAccessibilitySize {
          journeyLengths.pickerStyle(.menu)
        } else {
          Text("Journey length").font(.subheadline.bold())
          journeyLengths.pickerStyle(.segmented)
        }
        Text((length == .short ? "" : "\(length.rawValue-10) warm-ups, ") + "3 qualifiers and 7 main-draw matches. First to 10, win by two.")
          .font(.footnote).foregroundStyle(.white.opacity(0.8))
      }.padding(.vertical,4)
      Button {
        perform { try store.startSlam(owner:owner,player:player,event:event,length:length) }
      } label: {
        Label("Start journey",systemImage:"arrow.right.circle.fill").font(.headline)
          .frame(maxWidth:.infinity,minHeight:44).foregroundStyle(TennisTheme.courtside)
          .background(TennisTheme.lime,in:Capsule())
      }.buttonStyle(.plain).accessibilityIdentifier("startJourney").disabled(store.loadError != nil)
    } footer: {
      Text("STR 9.5 is your story rating. Your account STR stays separate. You choose how to play with every avatar.").foregroundStyle(.white.opacity(0.85))
    }
  }

  @ViewBuilder private func draw(_ journey: SlamJourney) -> some View {
    Section {
      VStack(alignment:.leading,spacing:9) {
        Text("\(journey.event.venue.rawValue.uppercased())   /   \(journey.player.displayName.uppercased())   /   STR 9.5")
          .font(.caption.bold()).tracking(1).foregroundStyle(journey.event.accent)
        Text(journey.event.title).font(.title.bold())
        Text(journey.chapter).font(.subheadline)
        ProgressView(value:Double(journey.wins),total:Double(journey.rounds.count)).tint(.white)
        Text("\(journey.wins) of \(journey.rounds.count) won · \(journey.player.isWoman ? "Women’s" : "Men’s") singles")
          .font(.caption.monospacedDigit())
      }.foregroundStyle(.white).padding(.vertical,9).listRowBackground(journey.event.backdrop)
      if let index = journey.playing ?? journey.next {
        let round = journey.rounds[index]
        VStack(alignment:.leading,spacing:9) {
          HStack(spacing:12) {
            DrawPortrait(player:round.opponent,size:54)
            VStack(alignment:.leading,spacing:4) {
              Text("\(round.title) · \(round.opponent.displayName)").font(.headline)
              Text("\(round.opponent.specialty) · \(round.ratingLabel)").font(.subheadline).foregroundStyle(.secondary)
            }
          }
          if let game = journey.active {
            Text("Saved score  \(game.scoring.points[0])–\(game.scoring.points[1])").monospacedDigit()
          } else if let score = round.lastScore {
            Text("Last match  \(score) · Try again as often as you like.").font(.subheadline)
          }
          Button { play(journey,round:index) } label: {
            Label(journey.active != nil ? "Resume match" : round.attempts > 0 ? "Rematch" : "Play match",systemImage:"play.fill")
              .font(.headline).frame(maxWidth:.infinity,minHeight:32)
          }.buttonStyle(.borderedProminent).tint(TennisTheme.lime).foregroundStyle(TennisTheme.courtside)
            .accessibilityIdentifier("playSlam")
        }.padding(.vertical,5)
        if journey.active == nil {
          Button { scouting.toggle() } label: {
            HStack {
              Text(round.attempts > 0 ? "Rematch coaching" : "Scout your opponent")
              Spacer()
              Image(systemName:scouting ? "chevron.up" : "chevron.down").accessibilityHidden(true)
            }.font(.subheadline).frame(minHeight:32).contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityValue(scouting ? "Expanded" : "Collapsed")
          if scouting {
            VStack(alignment:.leading,spacing:9) {
              Text(round.opponent.playStyle.detail)
              if let focus = round.focus {
                Text("\(focus.rule.title) · \(focus.followed) of \(focus.total) last match").bold()
                Text(focus.rule.instruction)
              } else { Text(round.scoutingTip) }
              Button { drill = round.drill } label: {
                Label("Practise · " + round.drill.title,systemImage:round.drill.symbol)
              }.buttonStyle(.bordered).accessibilityIdentifier("slamDrill")
            }.font(.callout).padding(.vertical,5)
          }
        }
      }
      if let trophy = career.slamTrophies?.first(where:{ $0.id == journey.id }) {
        Button { celebration = trophy } label: {
          Label("Relive the trophy ceremony",systemImage:"trophy.fill").foregroundStyle(.yellow)
        }.accessibilityIdentifier("showCeremony")
      }
      Text("“\(journey.quote)”").font(.callout.italic()).foregroundStyle(TennisTheme.lime).padding(.vertical,3)
    }
    Section("Your draw · \(journey.rounds.count) matches") {
      ForEach(journey.rounds) { round in
        HStack(spacing:9) {
          let won = round.winningScore != nil
          Text("\(round.id+1)").font(.footnote.bold().monospacedDigit()).frame(width:29,height:29)
            .background(won ? TennisTheme.lime : Color.white.opacity(0.13),in:Circle())
            .foregroundStyle(won ? TennisTheme.courtside : .white)
          DrawPortrait(player:round.opponent,size:36)
          VStack(alignment:.leading,spacing:4) {
            Text(round.title).font(.subheadline.weight(.semibold))
            if round.attempts > 1 {
              Text("\(round.attempts) attempts").font(.caption2).foregroundStyle(.secondary)
            }
            Text("\(round.opponent.displayName) · \(round.difficulty.title) · \(round.ratingLabel)")
              .font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          if let score = round.winningScore {
            Button { play(journey,round:round.id) } label: {
              VStack { Text(score).monospacedDigit(); Text("Rematch").font(.caption2) }
            }.buttonStyle(.borderless).disabled(journey.active != nil)
          } else if round.id == journey.next {
            Image(systemName:"arrow.right.circle.fill").foregroundStyle(TennisTheme.lime).accessibilityLabel("Up next")
          } else { Image(systemName:"lock").font(.caption).foregroundStyle(.secondary) }
        }.padding(.vertical,4)
      }
    }
  }

  private func play(_ journey: SlamJourney, round: Int) {
    perform {
      scouting = false
      playingFinal = !journey.complete && round == journey.rounds.count-1 ? journey.id : nil
      match = try store.enterSlam(owner:owner,id:journey.id,round:round)
    }
  }
}

struct SlamCelebration: View {
  let trophy: SlamTrophy
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var start = Date.now
  @State private var trophyReady = false

  var body: some View {
    ZStack {
      trophy.event.colors[0].ignoresSafeArea()
      ScrollView {
        VStack(spacing:15) {
          VStack(spacing:12) {
            Text(trophy.event.title.uppercased()).font(.caption.bold()).tracking(4).foregroundStyle(trophy.event.accent)
            Text(trophy.event.victory).font(.title3.weight(.medium))
            Text("Champion").font(.system(size:48,weight:.bold,design:.serif)).minimumScaleFactor(0.64).lineLimit(1)
            SlamSilverware(trophy:trophy,ceremony:true) { _ in trophyReady = true }
              .frame(height:310).shadow(color:.black.opacity(0.40),radius:6,y:4)
              .accessibilityElement(children:.ignore)
              .accessibilityLabel(trophy.player.displayName + " with the " + trophy.event.title + " trophy")
              .accessibilityValue(trophyReady ? "Ready" : "Loading")
              .accessibilityIdentifier("championPresentation")
          }
          .padding(.horizontal,20).padding(.top,22).padding(.bottom,12)
          .frame(maxWidth:.infinity)
          .background {
            GeometryReader { geo in
              let tint = trophy.event.colors[0]
              trophy.event.stadium.resizable().scaledToFill()
                .frame(width:geo.size.width,height:geo.size.height+90)
                .clipped()
                .overlay {
                  LinearGradient(stops:[.init(color:tint,location:0),
                    .init(color:tint.opacity(0.85),location:0.31),
                    .init(color:tint.opacity(0.16),location:0.51),
                    .init(color:tint.opacity(0.12),location:0.82),
                    .init(color:tint,location:1)],startPoint:.top,endPoint:.bottom)
                }
                .offset(y:-90).accessibilityHidden(true)
            }
          }
          .padding(.horizontal,-24)
          Text(trophy.title).font(.title2.bold())
          Text("\(trophy.player.displayName)  ·  \(trophy.score) vs \(trophy.finalOpponent.displayName)").font(.headline.monospacedDigit())
          Text(trophy.inscription).font(.subheadline)
          Text(trophy.editionLabel).font(.caption)
          Text(trophy.edition.id).font(.caption2.monospaced()).textSelection(.enabled)
          Label("Saved in your trophy cabinet",systemImage:"checkmark.seal.fill").foregroundStyle(TennisTheme.lime)
          Button("Done") { dismiss() }.buttonStyle(.borderedProminent).controlSize(.large)
            .tint(.white).foregroundStyle(trophy.event.colors[0]).accessibilityIdentifier("closeCeremony")
        }.padding(.horizontal,24).padding(.bottom,24).frame(maxWidth:.infinity)
          .multilineTextAlignment(.center).foregroundStyle(.white)
      }
      if !reduceMotion {
        TimelineView(.animation(minimumInterval:1.0/30)) { tick in
          let seconds = tick.date.timeIntervalSince(start)
          Canvas { context,size in
            for i in 0..<85 {
              let drift = (seconds*0.23 + Double(i*31%89)/89).truncatingRemainder(dividingBy:1)
              let x = size.width*Double(i*23%83)/83 + 13*sin(seconds*2+Double(i))
              var piece = context
              piece.translateBy(x:x,y:(size.height+16)*drift-8)
              piece.rotate(by:.radians(seconds*2.7+Double(i)))
              let color: Color = [.white,trophy.event.accent,.yellow][i%3]
              piece.fill(Path(CGRect(x:-2,y:-4,width:4,height:8)),with:.color(color.opacity(0.76)))
            }
          }
        }.allowsHitTesting(false).ignoresSafeArea().accessibilityHidden(true)
      }
    }.sensoryFeedback(.success,trigger:start).onAppear { start = .now }
  }
}

struct CareerPlayerPicker: View {
  @Binding var player: AthleteModel
  @Binding var pickingPlayer: Bool
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment:.leading,spacing:18) {
          Text("Pick a look you like. You decide how to play. Your opponents come from the same singles draw.")
            .font(.callout).foregroundStyle(.secondary)
          ForEach([true,false],id:\.self) { women in
            Text(women ? "Women’s singles" : "Men’s singles").font(.headline)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:104),spacing:8)],spacing:8) {
              ForEach(AthleteModel.selectionOrder(women:women),id:\.self) { model in
                let selected = model == player
                Button {
                  player = model
                  pickingPlayer = false
                } label: {
                  VStack(spacing:6) {
                    DrawPortrait(player:model,size:68)
                    Text(model.displayName).font(.subheadline.weight(.semibold))
                      .lineLimit(2).minimumScaleFactor(0.84)
                  }
                  .padding(.vertical,10).frame(maxWidth:.infinity)
                  .foregroundStyle(selected ? TennisTheme.courtside : Color.white)
                  .background(selected ? TennisTheme.lime : Color.white.opacity(0.10),
                              in:RoundedRectangle(cornerRadius:16))
                  .overlay(alignment:.topTrailing) {
                    if selected {
                      Image(systemName:"checkmark.circle.fill").foregroundStyle(TennisTheme.courtside)
                        .padding(5).accessibilityHidden(true)
                    }
                  }
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
              }
            }
          }
        }.padding()
      }.courtMenuSurface()
        .navigationTitle("Choose your player").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { pickingPlayer = false } } }
    }
  }
}
