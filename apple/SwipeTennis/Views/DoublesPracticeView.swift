import SwiftUI

private struct DoublesCamera {
  let size: CGSize
  let role: DoublesRole
  var near: Double { role == .net ? 6 : -2.5 }
  var focal: Double { min(size.width / 13.6, size.height / 10.5) }
  func scale(_ y: Double) -> Double { focal / max(0.32, 1 + (y-near) * 0.048) }
  func project(_ p: Vec, height: Double = 0) -> CGPoint {
    let s = scale(p.y)
    let horizon = size.height * 0.09
    let floor = horizon + size.height * 0.80 * (1 - (p.y-near)/(28-near)) * s/focal
    return CGPoint(x: size.width/2 + p.x*s, y: floor-height*s*0.84)
  }
  func ground(_ point: CGPoint) -> Vec {
    let ratio = (point.y/size.height-0.09)/0.80
    let y = near + (1-ratio)/max(0.01, 0.048*ratio + 1/(28-near))
    return Vec(x: (point.x-size.width/2)/scale(y), y: y)
  }
}

struct DoublesPracticeView: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @Environment(\.verticalSizeClass) private var verticalSize
  @State private var role = DoublesRole.net
  @State private var feed = DoublesFeed.drive
  @State private var drill = DoublesDrill(role: .net, feed: .drive)
  @State private var playing = false
  private let clock = Timer.publish(every: 1/30, on: .main, in: .common).autoconnect()
  private let team = [Color.cyan, .mint, .orange, .orange]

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
        let camera = DoublesCamera(size: geo.size, role: role)
        Canvas { ctx, _ in draw(ctx, camera) }
          .overlay(alignment: .topLeading) { overview.padding(6) }
          .contentShape(Rectangle())
          .gesture(DragGesture(minimumDistance: 0).onEnded { gesture in
            guard playing else { return }
            let d = gesture.translation
            if hypot(d.width, d.height) < 12 {
              drill.move(to: camera.ground(gesture.location))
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

  private var overview: some View {
    Canvas { ctx, sz in
      let box = CGRect(origin: .zero, size: sz).insetBy(dx: 3, dy: 4)
      ctx.stroke(Path(box), with: .color(.white.opacity(0.65)))
      var net = Path()
      net.move(to: CGPoint(x: box.minX, y: box.midY))
      net.addLine(to: CGPoint(x: box.maxX, y: box.midY))
      ctx.stroke(net, with: .color(.white.opacity(0.65)))
      for (i, p) in drill.players.enumerated() {
        let x = box.midX + p.x * box.width/11
        let y = box.maxY - p.y * box.height/24
        ctx.fill(Path(ellipseIn: CGRect(x: x-2.7, y: y-2.7, width: 5.4, height: 5.4)), with: .color(team[i]))
      }
    }.frame(width: 44, height: 62).background(.black.opacity(0.45)).allowsHitTesting(false)
  }

  private func draw(_ ctx: GraphicsContext, _ c: DoublesCamera) {
    func point(_ x: Double, _ y: Double, _ z: Double = 0) -> CGPoint { c.project(Vec(x: x, y: y), height: z) }
    func polygon(_ points: [CGPoint]) -> Path {
      var p = Path()
      p.addLines(points)
      p.closeSubpath()
      return p
    }
    func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ width: Double = 1.4) {
      var p = Path()
      p.move(to: a)
      p.addLine(to: b)
      ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }
    func dot(_ p: CGPoint, _ r: Double, _ color: Color) {
      ctx.fill(Path(ellipseIn: CGRect(x:p.x-r, y:p.y-r, width:2*r, height:2*r)), with: .color(color))
    }
    ctx.fill(Path(CGRect(origin: .zero, size: c.size)), with: .color(Color(red:0.08,green:0.29,blue:0.26)))
    let width = DoublesDrill.halfWidth, end = DoublesDrill.length, net = DoublesDrill.netY
    let bounds = polygon([point(-width,0),point(width,0),point(width,end),point(-width,end)])
    ctx.fill(bounds, with: .color(Color(red:0.12,green:0.39,blue:0.59)))
    ctx.stroke(bounds, with: .color(.white), lineWidth: 2)
    for x in [-4.115,4.115] { line(point(x,0),point(x,end),.white) }
    for y in [net-6.4,net+6.4] { line(point(-4.115,y),point(4.115,y),.white) }
    line(point(0,net-6.4),point(0,net+6.4),.white)
    func player(_ i: Int) {
      let p = drill.players[i], s = c.scale(p.y)
      func joint(_ dx: Double, _ h: Double) -> CGPoint { point(p.x+dx,p.y,h) }
      let kit = team[i]
      line(joint(-0.23,0.03),joint(0,0.85),.indigo,s*0.15)
      line(joint(0.25,0.03),joint(0,0.85),.indigo,s*0.15)
      line(joint(0,0.83),joint(0,1.36),kit,s*0.42)
      line(joint(0,1.32),joint(0.46,0.98),kit,s*0.13)
      line(joint(-0.09,1.32),joint(-0.36,0.98),kit,s*0.13)
      line(joint(0.46,0.98),joint(0.71,1.26),.white,s*0.06)
      let racket = joint(0.78,1.43)
      ctx.stroke(Path(ellipseIn:CGRect(x:racket.x-s*0.13,y:racket.y-s*0.19,width:s*0.26,height:s*0.38)),with:.color(.white),lineWidth:max(1,s*0.045))
      dot(joint(0,1.66),s*0.15,Color(red:0.80,green:0.61,blue:0.48))
      if i < 2 { ctx.draw(Text(i == 0 ? "YOU" : "PARTNER").font(.caption2.bold()).foregroundColor(kit), at:joint(0,2.22)) }
    }
    for i in [3,2] { player(i) }
    ctx.fill(polygon([point(-6,net),point(6,net),point(6,net,0.98),point(-6,net,0.98)]),with:.color(.black.opacity(0.45)))
    line(point(-6,net,0.98),point(6,net,0.98),.white,2)
    let target = c.project(drill.humanTarget)
    ctx.stroke(Path(ellipseIn:CGRect(x:target.x-9,y:target.y-3,width:18,height:6)),with:.color(.cyan),lineWidth:2)
    for i in [0,1].sorted(by: { drill.players[$0].y > drill.players[$1].y }) { player(i) }
    dot(c.project(drill.ball),max(2,c.scale(drill.ball.y)*0.10),.black.opacity(0.35))
    let ball = c.project(drill.ball,height:drill.height)
    dot(ball,max(4,c.scale(drill.ball.y)*0.13),.black.opacity(0.6))
    dot(ball,max(3,c.scale(drill.ball.y)*0.105),.yellow)
  }
}
