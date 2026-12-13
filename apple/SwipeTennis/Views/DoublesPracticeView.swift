import SwiftUI

struct DoublesPracticeView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @Environment(\.verticalSizeClass) private var verticalSize
  @State private var role = DoublesRole.net
  @State private var feed = DoublesFeed.drive
  @State private var drill = DoublesDrill(role: .net, feed: .drive)
  @State private var playing = false
  private let clock = Timer.publish(every: 1/30, on: .main, in: .common).autoconnect()

  var body: some View {
    VStack(spacing: 6) {
      HStack {
        Button("Done") { dismiss() }
        Spacer()
        Picker("Position and view", selection: $role) {
          ForEach(DoublesRole.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).frame(maxWidth: 205)
        Spacer()
        Button("Reset") { reset() }
      }
      GeometryReader { geo in
        let camera = DoublesCourtCamera(size: geo.size, role: role)
        DoublesMatchCourt(drill: drill, camera: camera.frame)
          .overlay(alignment: .topLeading) { DoublesOverview(players: drill.players).padding(6) }
          .contentShape(Rectangle())
          .gesture(DragGesture(minimumDistance: 0).onEnded { gesture in
            guard playing else { return }
            let d = gesture.translation
            if hypot(d.width, d.height) < 12 {
              if let point = camera.ground(gesture.location) { drill.move(to: point) }
            } else {
              drill.swing(across: d.width/max(35, geo.size.width*0.18),
                          deep: -d.height/max(45, geo.size.height*0.35))
            }
          })
          .accessibilityLabel("Doubles court")
      }
      HStack {
        Circle().fill(.mint).frame(width: 8, height: 8)
        Text(drill.winner.map { $0 == 0 ? "Your team wins the rally" : "Opponents win the rally" } ?? drill.cue)
          .font(.subheadline.weight(.semibold))
        Spacer()
        Text("\(drill.contacts) hits").font(.caption.monospacedDigit())
      }
      HStack {
        Picker("Opening feed", selection: $feed) {
          ForEach(DoublesFeed.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).frame(maxWidth: 220)
        Spacer()
        Button(playing ? "Pause" : (drill.winner != nil ? "Feed again" : drill.elapsed == 0 && drill.contacts == 0 ? "Feed ball" : "Resume")) {
          if drill.winner != nil { reset() }
          playing.toggle()
        }.buttonStyle(.borderedProminent)
      }
      Text("Tap your court to move. Swipe toward a target as the ball reaches you.")
        .font(.caption).foregroundStyle(.secondary)
    }
    .padding(.horizontal).padding(.vertical, verticalSize == .compact ? 2 : 8)
    .background(Color(red: 0.03, green: 0.09, blue: 0.13)).preferredColorScheme(.dark)
    .onChange(of: role) { _, _ in reset() }
    .onChange(of: feed) { _, _ in reset() }
    .onChange(of: phase) { _, value in if value != .active { playing = false } }
    .onReceive(clock) { _ in
      guard playing else { return }
      drill.tick(1/30)
      if drill.winner != nil { playing = false }
    }
  }

  private func reset() {
    playing = false
    drill = DoublesDrill(role: role, feed: feed)
  }

}

struct DoublesOverview: View {
  let players: [Vec]
  private let team = [Color.cyan, .mint, .orange, .orange]

  var body: some View {
    Canvas { ctx, sz in
      let box = CGRect(origin: .zero, size: sz).insetBy(dx: 3, dy: 4)
      ctx.stroke(Path(box), with: .color(.white.opacity(0.65)))
      var net = Path()
      net.move(to: CGPoint(x: box.minX, y: box.midY))
      net.addLine(to: CGPoint(x: box.maxX, y: box.midY))
      ctx.stroke(net, with: .color(.white.opacity(0.65)))
      for (i, p) in players.enumerated() {
        let x = box.midX + p.x * box.width/11
        let y = box.maxY - p.y * box.height/24
        ctx.fill(Path(ellipseIn: CGRect(x: x-2.7, y: y-2.7, width: 5.4, height: 5.4)), with: .color(team[i]))
      }
    }.frame(width: 58, height: 78).background(.black.opacity(0.45)).allowsHitTesting(false)
  }

}
