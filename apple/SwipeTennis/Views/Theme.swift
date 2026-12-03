import SwiftUI

enum TennisTheme {
  static let ink = Color(uiColor: .label)
  static let green = Color(red: 0.15, green: 0.31, blue: 0.23)
  static let cream = Color(uiColor: .systemGroupedBackground)
  static let lime = Color(red: 0.85, green: 0.91, blue: 0.48)
  static let muted = Color(uiColor: .secondaryLabel)
  static let sage = Color(uiColor: .tertiarySystemFill)
  static let accent = Color(uiColor: UIColor { traits in
    traits.userInterfaceStyle == .dark
      ? UIColor(red: 0.43, green: 0.85, blue: 0.62, alpha: 1)
      : UIColor(red: 0.12, green: 0.43, blue: 0.28, alpha: 1)
  })
}
// Matchday menus use the same clay court as the lobby, under shaded green panels.
extension TennisTheme {
  static let courtside = Color(red: 0.055, green: 0.15, blue: 0.11)
  static let panel = Color(red: 0.08, green: 0.19, blue: 0.15)
  static let clay = Color(red: 0.92, green: 0.54, blue: 0.34)
  static let ball = Color(red: 0.84, green: 0.98, blue: 0.33)
}

private struct CourtMenuBackground: View {
  var body: some View {
    GeometryReader { frame in
      Image("MatchdayClay").resizable().scaledToFill()
        .frame(width:frame.size.width, height:frame.size.height).clipped()
        .overlay {
          LinearGradient(colors:[TennisTheme.courtside.opacity(0.84),
                                 TennisTheme.courtside.opacity(0.92), .black.opacity(0.66)],
                         startPoint:.topLeading, endPoint:.bottomTrailing)
        }
    }.ignoresSafeArea().accessibilityHidden(true).allowsHitTesting(false)
  }
}

struct CourtMenuButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    let accent = configuration.role == .destructive ? TennisTheme.clay : TennisTheme.ball
    return configuration.label
      .fontWeight(.semibold)
      .padding(.horizontal,12).padding(.vertical,6)
      .frame(minHeight:44)
      .foregroundStyle(enabled ? accent : Color.secondary)
      .background {
        RoundedRectangle(cornerRadius:11).fill(accent.opacity(configuration.isPressed ? 0.25 : 0.08))
      }
      .overlay {
        RoundedRectangle(cornerRadius:11).strokeBorder(accent.opacity(enabled ? 0.40 : 0.14))
      }
      .contentShape(RoundedRectangle(cornerRadius:11))
  }
}

/// Native navigation keeps the disclosure indicator and accessibility action.
struct CourtMenuLink<Destination: View, Row: View>: View {
  @ViewBuilder let destination: () -> Destination
  @ViewBuilder let label: () -> Row

  var body: some View {
    NavigationLink(destination: destination) {
      label().courtMenuLinkLabel()
    }
  }
}

extension CourtMenuLink where Row == Text {
  init(_ title: LocalizedStringKey, @ViewBuilder destination: @escaping () -> Destination) {
    self.init(destination:destination, label:{ Text(title) })
  }
}

extension View {
  func courtMenuLinkLabel() -> some View {
    self
      .fontWeight(.semibold)
      .foregroundStyle(TennisTheme.ball)
      .padding(.leading,14).padding(.trailing,8).padding(.vertical,6)
      .frame(maxWidth:.infinity, minHeight:44, alignment:.leading)
      .background(TennisTheme.ball.opacity(0.075), in: RoundedRectangle(cornerRadius:10))
      .overlay(alignment:.leading) {
        Capsule().fill(TennisTheme.clay).frame(width:3, height:22)
          .accessibilityHidden(true)
      }
  }

  func courtMenuSurface() -> some View {
    self.background { CourtMenuBackground() }
      .buttonStyle(CourtMenuButtonStyle())
      .tint(TennisTheme.ball).environment(\.colorScheme,.dark)
      .preferredColorScheme(.dark)
      .toolbarBackground(TennisTheme.courtside, for:.navigationBar)
      .toolbarBackground(.visible, for:.navigationBar)
      .toolbarColorScheme(.dark, for:.navigationBar)
  }
}

struct CourtMenu<Content: View>: View {
  enum Layout { case list, form }
  let layout: Layout
  let content: Content
  init(_ layout: Layout, @ViewBuilder content: () -> Content) {
    self.layout = layout
    self.content = content()
  }
  var body: some View {
    Group {
      switch layout {
      case .list: List { rows }
      case .form: Form { rows }
      }
    }.scrollContentBackground(.hidden).courtMenuSurface()
  }
  private var rows: some View {
    content.listRowBackground(TennisTheme.panel.opacity(0.96))
      .listRowSeparatorTint(TennisTheme.clay.opacity(0.32))
  }
}

struct Eyebrow: View {
  var text: String
  var body: some View {
    Text(text).font(.subheadline.weight(.semibold))
      .foregroundStyle(TennisTheme.muted)
  }
}
struct CourtDrawing: View {
  var path: [CourtPoint] = []
  var landings: [CourtPoint] = []
  var progress: Double = 1
  var body: some View {
    Canvas { context, size in
      func pt(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x / 100 * size.width, y: y / 160 * size.height)
      }
      context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(TennisTheme.green))
      let rect = CGRect(
        x: size.width * 0.04, y: size.height * 0.05, width: size.width * 0.92,
        height: size.height * 0.9)
      context.fill(Path(rect), with: .color(Color(red: 0.37, green: 0.51, blue: 0.39)))
      for coordinates in [
        [4.0, 8, 96, 8], [4, 152, 96, 152], [4, 8, 4, 152], [96, 8, 96, 152], [12, 8, 12, 152],
        [88, 8, 88, 152], [12, 45, 88, 45], [12, 115, 88, 115], [50, 45, 50, 115],
      ] {
        var line = Path()
        line.move(to: pt(coordinates[0], coordinates[1]))
        line.addLine(to: pt(coordinates[2], coordinates[3]))
        context.stroke(line, with: .color(.white.opacity(0.7)), lineWidth: 1.2)
      }
      var net = Path()
      net.move(to: pt(0, 80))
      net.addLine(to: pt(100, 80))
      context.stroke(net, with: .color(.white), lineWidth: 3)
      let shown = Array(path.prefix(max(0, Int(Double(path.count) * progress))))
      if let first = shown.first {
        var trace = Path()
        trace.move(to: pt(first.x, first.y))
        for p in shown.dropFirst() { trace.addLine(to: pt(p.x, p.y)) }
        context.stroke(
          trace, with: .color(TennisTheme.lime),
          style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        if let end = shown.last {
          let p = pt(end.x, end.y)
          context.fill(
            Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)),
            with: .color(TennisTheme.lime))
        }
      }
      for landing in landings {
        let p = pt(landing.x, landing.y)
        context.stroke(
          Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)),
          with: .color(TennisTheme.lime), lineWidth: 2)
      }
    }.clipShape(RoundedRectangle(cornerRadius: 18)).accessibilityLabel(
      "Tennis court with \(landings.count) recorded bounces")
  }
}
