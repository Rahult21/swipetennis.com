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
    private var job: Task<Void,Never>?
    private let status = UILabel()
    private var stage: ARView?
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
      stage?.frame = view.bounds
      status.frame = CGRect(x:0,y:view.safeAreaInsets.top,width:view.bounds.width,height:64)
    }
    private func mount(_ surface: ARView) async throws {
      stage?.scene.anchors.removeAll()
      stage?.removeFromSuperview()
      stage = surface
      surface.isUserInteractionEnabled = false
      surface.frame = view.bounds
      view.insertSubview(surface,belowSubview:status)
      surface.layoutIfNeeded()
      try await Task.sleep(for:.milliseconds(800))
    }
    private func save(_ name: String) async throws {
      guard let stage else { throw Failure.noSurface }
      status.text = "Raúl  •  " + name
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
    private func portraits() async throws {
      for (move,time) in [(LobbyMove.racketTaps,RaulBaseline.tapsTime),(.interview,RaulBaseline.interviewTime)] {
        let lobby = MatchdayPlayer.Stage(model:.raul,move:move,homeLobby:true,reviewKit:.tour(.raul))
        try await mount(lobby)
        lobby.reviewPose(at:time)
        try await save("lobby-"+move.rawValue)
      }
      let locker = CourtReplayView(surface:.grass,studio:true,previewKit:.tour(.raul))
      try await mount(locker)
      locker.drawPortrait(RaulLocker.pose(at:RaulBaseline.lockerTime),planted:true)
      for degrees in [0,90] {
        locker.portraitCamera(azimuth:Float(degrees) * .pi / 180)
        try await save(String(format:"select-%03d",degrees))
      }
      for degrees in [0] {
        locker.portraitCamera(azimuth:Float(degrees) * .pi / 180,closeUp:true)
        try await save("face-\(degrees)")
      }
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
      let court = CourtReplayView(surface:.hard,venue:venue,models:RaulBaseline.models,reviewTourKit:true)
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
        let grip = RaulDriver.gripPose(impact.near)[.grip]
        let side: Float = sample.clip.stroke == .backhand ? -1 : 1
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
      let greeting = RaulBaseline.greeting(venue)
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
      let court = CourtReplayView(surface:.hard,venue:venue,models:RaulBaseline.opponentModels,reviewTourKit:true)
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
      status.text = "Timing • "+label+"\nTap the court repeatedly for input samples"
      stamps = []; touches = []; footprint = []; pendingTouch = nil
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
      let clock = CADisplayLink(target:self,selector:#selector(tick(_:)))
      link = clock
      clock.preferredFramesPerSecond = 60
      clock.add(to:.main,forMode:.common)
      defer { clock.invalidate(); link = nil; animate = nil }
      try await Task.sleep(for:.seconds(17))
      try checkSession()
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
    private func highlights(_ sample: RaulBaseline) async throws {
      let official = MatchOfficial(session:UUID(uuidString:"00000000-0000-4000-8000-000000000000")!)
      let court = CourtReplayView(surface:.hard,venue:.harbor,models:RaulBaseline.models,reviewTourKit:true,official:official)
      try await mount(court)
      let aspect = Float(view.bounds.width / view.bounds.height)
      let recording = sample.clip.recording
      let impact = sample.frames[sample.contact]
      live(court,impact,sample.clip.impact,false)
      try await save("live")
      guard let walk = WinnerWalk(shot:recording,winner:0,celebration:.risingFist),
            let lens = ReplayStrokeCamera(recording)?.frame(aspect:aspect) else { throw Failure.invalidClip }
      for n in [0,22,48,92] {
        court.drawWinner(walk,at:Double(n)/100,reduceMotion:false,ovation:nil)
        try await save("gesture-\(n)")
      }
      court.finishWinnerWalk()
      court.draw(impact,angle:.stroke,reduceMotion:false,powerBeat:nil,strokeCamera:lens.wideHighlight,time:sample.clip.impact)
      try await save("contact")
      if let cameras = ReplayFlightCameras(recording,aspect:aspect) {
        let t = recording.lastShotBounceTime ?? recording.duration
        if let frame = recording.frame(at:t) {
          court.draw(frame,angle:.stroke,reduceMotion:false,powerBeat:nil,strokeCamera:cameras.landing,time:t)
          try await save("landing")
        }
      }
      let h = RaulBaseline.greeting(.harbor)
      for (index,t) in [h.highlight.lowerBound,h.arrival,h.arrival+1.1].enumerated() {
        court.draw(h.frame(at:t),angle:.neutral,reduceMotion:false,powerBeat:nil,handshake:true,
                   time:t,ceremony:t,handshakeCamera:PlayerCamera.netExchange(aspect:aspect))
        try await save("net-\(index)")
      }
      court.showCoinToss(MatchCoinToss(),frame:impact,time:1,tossTime:0,reduceMotion:false)
      try await save("umpire")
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
        let clips = RaulBaseline.strokes.compactMap { RaulBaseline($0) }
        guard clips.count == RaulBaseline.strokes.count else { throw Failure.invalidClip }
        try await portraits()
        guard let clip = clips.first(where: { $0.clip.stroke == .forehand }) else { throw Failure.invalidClip }
        try await highlights(clip)
        #if targetEnvironment(simulator)
        let source = "simulator"
        #else
        let source = "iPhone"
        #endif
        let info = Bundle.main.infoDictionary ?? [:]
        let report: [String:Any] = ["schema":1,"source":source,"surface":"scripted RealityKit",
          "build":info["CFBundleVersion"] ?? "", "revision":info["SwipeTennisSourceRevision"] ?? "",
          "os":UIDevice.current.systemVersion,"captures":captures,"performance":metrics,
          "contactTicks":clips.map { $0.contact }]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
          .write(to:folder.appending(path:"report.json"),options:.atomic)
        status.text = "Raúl • \(captures.count) views saved"
      } catch {
        status.text = "Capture stopped • \(error)"
        try? String(describing:error).write(to:folder.appending(path:"failed.txt"),atomically:true,encoding:.utf8)
      }
    }
  }
}
#endif
