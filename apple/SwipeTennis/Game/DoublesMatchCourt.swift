import SwiftUI
import RealityKit

extension Vec {
  /// The drill starts at our baseline. The stadium measures depth from the far baseline.
  var doublesCourt: Vec { Vec(x: x + PracticeEngine.width / 2, y: PracticeEngine.length - y) }
}

struct DoublesCourtCamera {
  let size: CGSize
  let role: DoublesRole
  private var aspect: Float { max(0.25, Float(size.width / max(1, size.height))) }

  var frame: PlayerCamera {
    let net = role == .net
    let centre = Float(PracticeEngine.width / 2)
    var view = PlayerCamera(eye: [centre, net ? 4.8 : 8.2, net ? 22.6 : 32.8],
                            target: [centre, 0.9, net ? 7.8 : 10.4], verticalFOV: net ? 46 : 42)
    // Use a fixed camera throughout a rally so the partner's lateral movement stays readable.
    for x: Float in [-1.38, 9.61] {
      view = view.including([x, 0, net ? 15.6 : 23.8], aspect: aspect, margin: 1.06)
      view = view.including([x, 2, 0], aspect: aspect, margin: 1.05)
    }
    return view
  }

  func ground(_ p: CGPoint) -> Vec? {
    guard size.width > 0, size.height > 0 else { return nil }
    let cam = frame
    let back = simd_normalize(cam.eye-cam.target)
    let right = simd_normalize(simd_cross([0,1,0], back)), up = simd_cross(back, right)
    let tanHalf = tan(cam.verticalFOV * .pi / 360)
    let x = Float(2*p.x/size.width-1), y = Float(1-2*p.y/size.height)
    let ray = -back + right*(x*aspect*tanHalf) + up*(y*tanHalf)
    guard ray.y < -0.001 else { return nil }
    let hit = cam.eye - ray*(cam.eye.y/ray.y)
    return Vec(x: Double(hit.x)-PracticeEngine.width/2, y: PracticeEngine.length-Double(hit.z))
  }
}

@MainActor struct DoublesMatchCourt: UIViewRepresentable {
  let drill: DoublesDrill
  let camera: PlayerCamera

  var models: [AthleteModel]?
  var partnerName: String?

  @MainActor final class Coordinator {
    let roster: [AthleteModel]
    var motion: [AthleteMotion]
    var game = PracticeEngine(settings: .init())
    var previous: DoublesDrill?
    let partner = UILabel()
    init(models: [AthleteModel]?, partnerName: String?) {
      let human = AthleteModel.selected
      roster = models ?? ([human] + [.bea, .anton, .luca, .zuri].filter { $0 != human }.prefix(3))
      motion = roster.map { var athlete = AthleteMotion(); athlete.model = $0; return athlete }
      game.phase = .live
      partner.font = .boldSystemFont(ofSize: 11)
      partner.text = partnerName.map { "  PARTNER · "+$0+"  " } ?? "  PARTNER  "
      partner.textColor = .white
      partner.backgroundColor = UIColor(red: 0.03, green: 0.34, blue: 0.28, alpha: 0.9)
      partner.layer.cornerRadius = 5
      partner.clipsToBounds = true
      partner.sizeToFit()
    }

    func poses(_ drill: DoublesDrill, reduced: Bool) -> [AthletePose] {
      let reset = previous == nil || drill.time < previous!.time || previous?.role != drill.role || previous?.feed != drill.feed
      if reset {
        motion = roster.map { var athlete = AthleteMotion(); athlete.model = $0; return athlete }
      }
      let dt = reset ? 0 : drill.time - (previous?.time ?? 0)
      let hit = !reset && drill.contacts > (previous?.contacts ?? 0)
      game.time = drill.time
      game.contactSerial = drill.contacts
      game.rally = drill.contacts
      game.phase = drill.winner == nil ? .live : .point
      defer { previous = drill }
      return roster.indices.map { i in
        let side = i < 2 ? 0 : 1
        let pos = drill.players[i].doublesCourt
        let last = previous?.players[i].doublesCourt ?? pos
        game.players[side].pos = pos
        game.players[side].destination = i == 0 ? drill.humanTarget.doublesCourt : i == 1 ? drill.partnerTarget.doublesCourt : pos
        game.players[side].velocity = dt > 0 ? Vec(x: (pos.x-last.x)/dt, y: (pos.y-last.y)/dt) : .zero
        game.players[1-side].pos = drill.players[side == 0 ? 3 : 0].doublesCourt
        game.flight = nil
        if i == drill.hitter {
          let from = drill.origin.doublesCourt, to = drill.landing.doublesCourt
          var flight = BallFlight(from: from, landing: to, contact: to,
                                  strikeOrigin: from.world(height: Float(drill.initialHeight)),
                                  elapsed: drill.elapsed, duration: drill.duration, hitter: side,
                                  explanation: "", loft: 1)
          flight.stroke = abs(from.y-PracticeEngine.net) < 5 ? .volley : .groundstroke
          game.flight = flight
        }
        return motion[i].sample(game: game, side: side, hit: hit && i == drill.hitter,
                                dt: dt, reduceMotion: reduced)
      }
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(models: models, partnerName: partnerName) }
  func makeUIView(context: Context) -> CourtReplayView {
    let team = context.coordinator
    let view = CourtReplayView(surface: .hard, venue: .harbor, models: [team.roster[0],team.roster[3]])
    view.addDoublesPair(partner: team.roster[1], opponent: team.roster[2])
    view.addSubview(team.partner)
    view.clipsToBounds = true
    return view
  }

  func updateUIView(_ view: CourtReplayView, context: Context) {
    let team = context.coordinator
    let reduced = context.environment.accessibilityReduceMotion
    let poses = team.poses(drill, reduced: reduced)
    view.drawDoubles(poses, ball: drill.ball.doublesCourt.world(height: Float(drill.height)),
                     camera: camera, time: drill.time, reduced: reduced)
    let label = team.partner
    let p = camera.projected(poses[1][.head] + [0,0.28,0],
                             aspect: Float(view.bounds.width/max(1, view.bounds.height)))
    label.isHidden = !p.x.isFinite || !p.y.isFinite || abs(p.x) > 0.93 || abs(p.y) > 0.94
    if !label.isHidden {
      label.center = CGPoint(x: (CGFloat(p.x)+1)*view.bounds.width/2, y: (1-CGFloat(p.y))*view.bounds.height/2)
    }
  }

  static func dismantleUIView(_ view: CourtReplayView, coordinator: Coordinator) {
    view.scene.anchors.removeAll()
  }
}
