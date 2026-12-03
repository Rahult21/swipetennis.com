private let reviewModel:AthleteModel = ProcessInfo.processInfo.arguments.contains("-test") ? .nico:.ilan
struct RaulCourtPreview: UIViewRepresentable {
  func makeUIView(context: Context) -> CourtReplayView {
    let view = CourtReplayView(surface: .hard, venue: .harbor, models: AthleteModel.roster(localSide:0,selected:reviewModel))
    view.showRaul()
    return view
  }
  func updateUIView(_ view: CourtReplayView, context: Context) {}
}
