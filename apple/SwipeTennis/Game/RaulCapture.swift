#if DEBUG
import SwiftUI
import RealityKit
import Darwin

/// Development launch only. Capture the game's 3D surfaces without menus or account data.
struct RaulCapture: UIViewControllerRepresentable {
  let id: UUID
  static let runID = ProcessInfo.processInfo.environment["SWIPETENNIS_RAUL_RUN"].flatMap(UUID.init)
  func makeUIViewController(context: Context) -> Controller { Controller(id:id) }
  func updateUIViewController(_ controller: Controller, context: Context) {}

  @MainActor final class Controller: UIViewController {
    private let folder: URL
    private let pair: RaulBaseline.Pair
    private var job: Task<Void,Never>?
    private let status = UILabel()
    private var stage: ARView?
    private let rosterOnly = ProcessInfo.processInfo.environment["SWIPETENNIS_REVIEW_ROSTER"] == "1"
    private var captureFrame: CGRect {
      guard rosterOnly else { return view.bounds }
      let side = view.bounds.width
      return CGRect(x:0,y:(view.bounds.height-side)*0.5,width:side,height:side)
    }
    private var captures: [String] = []
    private var metrics: [[String:Any]] = []
    private var link: CADisplayLink?
    private var animate: ((Double)->Void)?
    private var stamps: [Double] = []
    private var touches: [Double] = []
    private var pendingTouch: Double?
    private var footprint: [UInt64] = []
    private var interrupted = false

    init(id: UUID) {
      let requested = ProcessInfo.processInfo.environment["SWIPETENNIS_REVIEW_PLAYER"] ?? "Raul"
      pair = .init(player:AthleteModel(rawValue:requested) ?? .raul)
      folder = URL.cachesDirectory.appending(path:"Raul-"+id.uuidString)
      super.init(nibName:nil,bundle:nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      guard job == nil else { return }
      view.backgroundColor = .darkGray
      status.backgroundColor = UIColor.black.withAlphaComponent(0.8)
      status.textColor = .white
      status.textAlignment = .center
      status.numberOfLines = 0
      status.font = .preferredFont(forTextStyle:.subheadline)
      view.addSubview(status)
      NotificationCenter.default.addObserver(self,selector:#selector(pauseRun),
        name:UIApplication.willResignActiveNotification,object:nil)
      job = Task { await run() }
    }
    @objc private func pauseRun() { interrupted = true }
    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      stage?.frame = captureFrame
      status.frame = CGRect(x:0,y:view.safeAreaInsets.top,width:view.bounds.width,height:64)
    }
    private func mount(_ surface: ARView) async throws {
      stage?.scene.anchors.removeAll()
      stage?.removeFromSuperview()
      stage = surface
      surface.isUserInteractionEnabled = false
      surface.frame = captureFrame
      view.insertSubview(surface,belowSubview:status)
      surface.layoutIfNeeded()
      try await Task.sleep(for:.milliseconds(800))
    }
    private func save(_ name: String) async throws {
      guard let stage else { throw Failure.noSurface }
      status.text = "\(pair.player.displayName)  •  " + name
      for _ in 0..<5 {
        try await Task.sleep(for:.milliseconds(180))
        try checkSession()
        let image: UIImage? = await withCheckedContinuation { next in
          stage.snapshot(saveToHDR:false) { next.resume(returning:$0) }
        }
        guard let image, let cg = image.cgImage, CourtReplayView.hasCourtPixels(cg),
              let data = image.pngData() else { continue }
        try data.write(to:folder.appending(path:name+".png"),options:.atomic)
        captures.append(name)
        return
      }
      throw Failure.emptySnapshot(name)
    }
    private enum Failure: Error { case noSurface, emptySnapshot(String), invalidClip, interrupted, missingSamples }
    private func checkSession() throws {
      guard !interrupted, UIApplication.shared.applicationState == .active,
            view.bounds.height > view.bounds.width else { throw Failure.interrupted }
    }
    // Square render targets keep the entire head in the draw thumbnail.
    // Use the locker camera, neutral kit and a repeatable point in the idle loop.
    private func rosterPortraits() async throws {
      for model in AthleteModel.selectionOrder(women:true) + AthleteModel.selectionOrder(women:false) {
        let kit = AthleteKit.tour(model)
        let locker = CourtReplayView(surface:.grass,studio:true,previewKit:kit)
        guard locker.hasFittedPlayers else { throw Failure.invalidClip }
        try await mount(locker)
        KitPreview.draw(locker,kit:kit,base:AthletePose.lockerBase(for:model),time:RaulBaseline.lockerTime,closeUp:true)
        locker.portraitCamera(azimuth:0,closeUp:true)
        try await save("Tour"+model.rawValue)
      }
    }

    private func portraits() async throws {
      for (move,time) in [(LobbyMove.racketTaps,RaulBaseline.tapsTime),(.interview,RaulBaseline.interviewTime),(.autograph,2.1)] {
        let lobby = MatchdayPlayer.Stage(model:pair.player,move:move,homeLobby:true,reviewKit:.tour(pair.player))
        guard lobby.hasFittedPlayer else { throw Failure.invalidClip }
        try await mount(lobby)
        lobby.reviewPose(at:time)
        try await save("lobby-"+move.rawValue)
      }
      let kit = AthleteKit.tour(pair.player)
      let base = AthletePose.lockerBase(for:pair.player)
      let locker = CourtReplayView(surface:.grass,studio:true,previewKit:kit)
      guard locker.hasFittedPlayers else { throw Failure.invalidClip }
      try await mount(locker)
      KitPreview.draw(locker,kit:kit,base:base,time:RaulBaseline.lockerTime)
      for degrees in RaulBaseline.orbit {
        locker.portraitCamera(azimuth:Float(degrees) * .pi / 180)
        try await save(String(format:"select-%03d",degrees))
      }
      KitPreview.draw(locker,kit:kit,base:base,time:RaulBaseline.lockerTime,closeUp:true)
      for degrees in [-90,0,45,90] {
        locker.portraitCamera(azimuth:Float(degrees) * .pi / 180,closeUp:true)
        try await save("face-\(degrees)")
      }
      KitPreview.draw(locker,kit:kit,base:base,time:RaulBaseline.lockerTime,garmentDetail:true)
      locker.portraitCamera(azimuth:0.12,garmentDetail:true)
      try await save("kit")
    }
    private func live(_ court: CourtReplayView,_ frame: RallyFrame,_ time: Double,_ serving: Bool) {
      let point = ((frame.near[.leftHip]+frame.near[.rightHip])*0.5).courtPosition
      court.liveCamera(side:0,intro:1,player:point,trackedX:Float(point.x),ball:frame.ball,
        contact:nil,recovery:nil,style:.baseline,freeze:false,reduceMotion:false,time:time,
        trackingBall:true,serving:serving)
      court.draw(frame,angle:.neutral,reduceMotion:false,powerBeat:nil,time:time,live:true)
    }
    private func courtReview(_ venue: TennisVenue,_ clips: [RaulBaseline]) async throws {
      let label = venue == .night ? "night" : "day"
      let court = CourtReplayView(surface:.hard,venue:venue,models:pair.models,reviewTourKit:true)
      guard court.hasFittedPlayers else { throw Failure.invalidClip }
      try await mount(court)
      let aspect = Float(view.bounds.width / view.bounds.height)
      for sample in clips {
        let stem = label+"-"+sample.clip.stroke.rawValue
        for offset in sample.offsets {
          let i = sample.contact + offset
          live(court,sample.frames[i],Double(i)*PointReplay.tick,sample.clip.stroke == .serve && offset<0)
          try await save(stem+"-live-\(offset)")
        }
        let impact = sample.frames[sample.contact]
        let equipment = pair.player.avatar.racket(AvatarWardrobe.tour(pair.player).racket)
        let grip = equipment.fitting(impact.near)[impact.near.racketHand]
        let side: Float = (sample.clip.stroke == .backhand) != pair.player.leftHanded ? -1 : 1
        let detail = PlayerCamera(eye:grip+[0.44*side,0.32,-1.25],target:grip,verticalFOV:36)
        court.draw(impact,angle:.stroke,reduceMotion:false,powerBeat:nil,strokeCamera:detail,time:sample.clip.impact)
        try await save(stem+"-grip")
        let clip = sample.clip
        guard let lens = ReplayStrokeCamera(clip.recording)?.frame(aspect:aspect) else { throw Failure.invalidClip }
        for offset in [-12,0,12] {
          let t = clip.impact + Double(offset)*PointReplay.tick
          guard let pose = clip.recording.frame(at:t) else { throw Failure.invalidClip }
          court.draw(pose,angle:.stroke,reduceMotion:false,powerBeat:nil,strokeCamera:lens,time:t)
          try await save(stem+"-replay-\(offset)")
        }
      }
      let greeting = RaulBaseline.greeting(venue,pair:pair)
      for (index,offset) in RaulBaseline.greetingOffsets.enumerated() {
        let time = greeting.arrival + offset
        court.draw(greeting.frame(at:time),angle:.neutral,reduceMotion:false,powerBeat:nil,handshake:true,
          time:time,ceremony:time,handshakeCamera:greeting.camera(at:time,aspect:aspect,reduceMotion:false))
        try await save(label+"-greeting-\(index)")
      }
      // Keep the original five greeting frames. Add the approach and
      // departure so a sliding foot can be checked against the court.
      let steps = [0.20*greeting.arrival,0.55*greeting.arrival,greeting.duration-1.5,greeting.duration-0.6]
      for (i,time) in steps.enumerated() {
        court.draw(greeting.frame(at:time),angle:.neutral,reduceMotion:false,powerBeat:nil,handshake:true,
          time:time,ceremony:time,handshakeCamera:greeting.camera(at:time,aspect:aspect,reduceMotion:false))
        try await save(label+"-walk-\(i)")
      }
      try await profile(court,clips,label)
      guard let serve = clips.first(where: { $0.clip.stroke == .serve }) else { throw Failure.invalidClip }
      try await compareServe(court,serve.clip.recording,serve.contact,label+"-player",aspect)
    }

    // Hold the inspection camera fixed between each recorded and replayed
    // pose. A cut to a different lens can otherwise conceal deformation.
    private func compareServe(_ court: CourtReplayView,_ clip: PointReplay,_ contact: Int,
                              _ label: String,_ aspect: Float) async throws {
      guard let lens = ReplayStrokeCamera(clip)?.frame(aspect:aspect) else { throw Failure.invalidClip }
      for offset in RaulBaseline.serveOffsets {
        let tick = contact+offset
        let time = Double(tick)*PointReplay.tick
        guard let replay = clip.frame(at:time) else { throw Failure.invalidClip }
        court.draw(clip.frames[tick],angle:.stroke,reduceMotion:false,powerBeat:nil,strokeCamera:lens,time:time)
        try await save(label+"-recorded-\(offset)")
        court.draw(replay,angle:.stroke,reduceMotion:false,powerBeat:nil,strokeCamera:lens,time:time)
        try await save(label+"-replay-\(offset)")
      }
    }

    private func opponentReview(_ venue: TennisVenue,_ recording: PointReplay,_ contact: Int) async throws {
      let court = CourtReplayView(surface:.hard,venue:venue,models:pair.opponentModels,reviewTourKit:true)
      guard court.hasFittedPlayers else { throw Failure.invalidClip }
      try await mount(court)
      let aspect = Float(view.bounds.width / view.bounds.height)
      try await compareServe(court,recording,contact,venue == .night ? "night-bot" : "day-bot",aspect)
    }

    // Separate from PNG encoding. These are display callback intervals and touch-to-next
    // CPU submission times, never GPU completion times or glass-to-glass input latency.
    override func touchesEnded(_ events: Set<UITouch>, with event: UIEvent?) {
      if link != nil { pendingTouch = events.first?.timestamp }
    }
    @objc private func tick(_ clock: CADisplayLink) {
      let stamp = CACurrentMediaTime()
      animate?(stamp - (stamps.first ?? stamp))
      stamps.append(stamp)
      if let pendingTouch {
        touches.append(1000*(CACurrentMediaTime()-pendingTouch))
        self.pendingTouch = nil
      }
      if stamps.count % 60 == 1 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/MemoryLayout<integer_t>.stride)
        let length = Int(count)
        let result = withUnsafeMutablePointer(to:&info) {
          $0.withMemoryRebound(to:integer_t.self,capacity:length) {
            task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
          }
        }
        if result == KERN_SUCCESS { footprint.append(info.phys_footprint) }
      }
    }
    private func profile(_ court: CourtReplayView,_ clips:[RaulBaseline],_ label:String) async throws {
      let cycle = clips.reduce(0) { $0+$1.frames.count }
      animate = { [weak self] t in
        var index = Int(t/PointReplay.tick) % cycle
        for sample in clips {
          if index < sample.frames.count {
            self?.live(court,sample.frames[index],t,sample.clip.stroke == .serve && index<sample.contact)
            return
          }
          index -= sample.frames.count
        }
      }
      try await measure(label)
    }

    // Exercise the actual doubles renderer and live pose coordinator, without
    // accounts, network play or substituting identical models for the team.
    private func doublesReview() async throws {
      let models: [AthleteModel] = [.mara,.nico,.sara,.raul]
      let team = DoublesMatchCourt.Coordinator(models:models,partnerName:nil)
      let court = CourtReplayView(surface:.hard,venue:.harbor,models:[models[0],models[3]],reviewTourKit:true)
      court.addDoublesPair(partner:models[1],opponent:models[2])
      guard court.hasFittedPlayers else { throw Failure.invalidClip }
      try await mount(court)
      let lens = DoublesCourtCamera(size:view.bounds.size,role:.baseline).frame
      var drill = DoublesDrill(role:.baseline,feed:.drive)
      var previous: Double = 0
      animate = { t in
        if drill.winner != nil { drill = DoublesDrill(role:.baseline,feed:.drive) }
        drill.tick(min(0.08,max(0,t-previous)))
        previous = t
        let poses = team.poses(drill,reduced:false)
        court.drawDoubles(poses,ball:drill.ball.doublesCourt.world(height:Float(drill.height)),
                          camera:lens,time:drill.time,reduced:false)
      }
      animate?(0)
      try await save("doubles")
      try await measure("doubles")
    }

    private func measure(_ label: String) async throws {
      status.text = "Timing • "+label+"\nTap the court repeatedly for input samples"
      stamps = []; touches = []; footprint = []; pendingTouch = nil
      let clock = CADisplayLink(target:self,selector:#selector(tick(_:)))
      link = clock
      clock.preferredFramesPerSecond = 60
      clock.add(to:.main,forMode:.common)
      defer { clock.invalidate(); link = nil; animate = nil }
      // Initial shader loading can delay the first display callback.
      // Count the sample window from that callback, with a bounded timeout.
      for _ in 0..<120 {
        try await Task.sleep(for:.milliseconds(500))
        try checkSession()
        if let first = stamps.first, let last = stamps.last, last-first >= 17 { break }
      }
      guard let first = stamps.first, let last = stamps.last, last-first >= 16, !footprint.isEmpty else {
        throw Failure.missingSamples
      }
      let steady = stamps.filter { $0 >= first+1 }
      guard steady.count >= 2 else { throw Failure.missingSamples }
      let gaps = zip(steady,steady.dropFirst()).map { ($1-$0)*1000 }
      let p95 = gaps.sorted()[Int(ceil(0.95*Double(gaps.count)))-1]
      metrics.append(["venue":label,"callbackIntervalsMS":gaps,"p95MS":p95,
                      "callbacksPerSecond":1000*Double(gaps.count)/gaps.reduce(0,+),
                      "touchToSubmissionMS":touches,"footprintBytes":footprint,
                      "thermalState":ProcessInfo.processInfo.thermalState.rawValue])
    }
    private func run() async {
      let app = UIApplication.shared
      let previous = app.isIdleTimerDisabled
      app.isIdleTimerDisabled = true
      defer {
        app.isIdleTimerDisabled = previous
        stage?.scene.anchors.removeAll()
        stage?.removeFromSuperview()
        stage = nil
      }
      do {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        if ProcessInfo.processInfo.environment["SWIPETENNIS_REVIEW_HAIR"] == "1" {
          for player in [AthleteModel.mara,.nico] {
            let pair = RaulBaseline.Pair(player:player)
            let clips = RaulBaseline.strokes.compactMap { RaulBaseline($0,pair:pair) }
            guard clips.count == RaulBaseline.strokes.count else { throw Failure.invalidClip }
            let court = CourtReplayView(surface:.hard,venue:.harbor,models:pair.models,reviewTourKit:true)
            guard court.hasFittedPlayers else { throw Failure.invalidClip }
            try await mount(court)
            try await profile(court,clips,player.rawValue)
          }
          let data = try JSONSerialization.data(withJSONObject:metrics,options:[.prettyPrinted,.sortedKeys])
          try data.write(to:folder.appending(path:"report.json"),options:.atomic)
          status.text = "Hair review saved"
          return
        }
        if rosterOnly {
          try await rosterPortraits()
          let data = try JSONEncoder().encode(captures)
          try data.write(to:folder.appending(path:"report.json"),options:.atomic)
          status.text = "Roster portraits saved"
          return
        }
        if ProcessInfo.processInfo.environment["SWIPETENNIS_REVIEW_DOUBLES"] == "1" {
          try await doublesReview()
          let data = try JSONSerialization.data(withJSONObject:metrics,options:[.prettyPrinted,.sortedKeys])
          try data.write(to:folder.appending(path:"report.json"),options:.atomic)
          status.text = "Doubles review saved"
          return
        }
        let clips = RaulBaseline.strokes.compactMap { RaulBaseline($0,pair:pair) }
        guard clips.count == RaulBaseline.strokes.count else { throw Failure.invalidClip }
        try await portraits()
        guard let bot = RaulBaseline.opponentServe(pair:pair) else { throw Failure.invalidClip }
        for venue in [TennisVenue.harbor,.night] {
          try await courtReview(venue,clips)
          try await opponentReview(venue,bot.recording,bot.contact)
        }
        #if targetEnvironment(simulator)
        let source = "simulator"
        #else
        let source = "iPhone"
        #endif
        let info = Bundle.main.infoDictionary ?? [:]
        let report: [String:Any] = ["schema":2,"player":pair.player.rawValue,"rival":pair.rival.rawValue,"source":source,"surface":"scripted RealityKit",
          "build":info["CFBundleVersion"] ?? "", "revision":info["SwipeTennisSourceRevision"] ?? "",
          "os":UIDevice.current.systemVersion,"captures":captures,"performance":metrics,
          "contactTicks":clips.map { $0.contact },"opponentContactTick":bot.contact]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
          .write(to:folder.appending(path:"report.json"),options:.atomic)
        status.text = "\(pair.player.displayName) • \(captures.count) views saved"
      } catch {
        status.text = "Capture stopped • \(error)"
        try? String(describing:error).write(to:folder.appending(path:"failed.txt"),atomically:true,encoding:.utf8)
      }
    }
  }
}
#endif
