import SwiftUI
import Combine
import RealityKit

#if !targetEnvironment(simulator)
#error("Rig Lab is for the simulator only")
#endif

@main struct SwipeTennisApp: App {
  init() { CourtVisualAids.register() }
  var body: some SwiftUI.Scene {
    WindowGroup { RigStudio().preferredColorScheme(.dark).statusBarHidden(true) }
  }
}

private enum RigShot: String, CaseIterable {
  case face = "Front", angle = "Turn", shape = "Shape", stance = "Stance", motion = "Warmup"
  var close: Bool { self == .face || self == .angle || self == .shape }
}

private struct RigChoice {
  let title: String
  let model: AthleteModel
  let label: String

  static let options = RigProfile.players.map {
    RigChoice(title:$0.name,model:$0.slot,label:$0.slot.isWoman ? "Female base" : "Male base")
  } + [
    Self(title:"Raul",model:.raul,label:"Benchmark"),
    Self(title:"Sara",model:.sara,label:"Benchmark"),
    Self(title:"Base M",model:.man,label:"Male base"),
    Self(title:"Base F",model:.woman,label:"Female base")
  ]
}

private struct RigStudio: View {
  @State private var index = 0
  @State private var shot = RigShot.face
  @State private var ready = false
  private let accent = Color(red:0.76,green:0.96,blue:0.47)
  private var choice: RigChoice { RigChoice.options[index] }
  private var key: String { choice.title + "-" + shot.rawValue }
  private let capture = CommandLine.arguments.contains("-rigCapture")
  private let docs = URL.documentsDirectory

  var body: some View {
    VStack(spacing:16) {
      Spacer(minLength:0)
      HStack {
        Text("SWIPETENNIS").fontWeight(.black)
        Spacer()
        Text("RIG LAB    /    01").foregroundStyle(accent)
      }.font(.caption.monospaced()).tracking(2).padding(.horizontal,18)
      ZStack {
        RadialGradient(colors:[Color(red:0.34,green:0.46,blue:0.48),Color(red:0.10,green:0.18,blue:0.22)],
                       center:.center,startRadius:10,endRadius:300)
        RigView(choice:choice,shot:shot,capture:capture) { [key] in
          guard self.key == key else { return }
          ready = true
          if capture {
            try? key.write(to:docs.appendingPathComponent("ready"),atomically:true,encoding:.utf8)
          }
        }.id(key)
        if !ready { ProgressView().tint(accent) }
      }.aspectRatio(1,contentMode:.fit).clipped()
      VStack(spacing:15) {
        HStack(alignment:.firstTextBaseline) {
          Text(choice.title).font(.largeTitle.bold())
          Spacer()
          Text("\(choice.label)  ·  \(choice.model.heightCM) cm").font(.subheadline).foregroundStyle(.secondary)
        }
        Picker("View",selection:$shot) {
          ForEach(RigShot.allCases,id:\.self) { shot in Text(shot.rawValue).tag(shot) }
        }.pickerStyle(.segmented)
        LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:3),spacing:8) {
          ForEach(0..<6,id:\.self) { button($0) }
        }
        HStack(spacing:8) { ForEach(6..<10,id:\.self) { button($0) } }
      }.padding(.horizontal,16)
      Spacer(minLength:0)
    }
    .onChange(of:key) { ready = false }
    .background(Color(red:0.043,green:0.087,blue:0.118).ignoresSafeArea())
    .task {
      guard capture else { return }
      // Each request names the desired pose. Acknowledge only after RealityKit
      // has presented the new player, including the custom material passes.
      while !Task.isCancelled {
        try? await Task.sleep(for:.milliseconds(140))
        guard let request = try? String(contentsOf:docs.appendingPathComponent("request"),encoding:.utf8),
              let i = RigChoice.options.firstIndex(where:{ request.hasPrefix($0.title+"-") }),
              let view = RigShot.allCases.first(where:{ request == RigChoice.options[i].title+"-"+$0.rawValue })
        else { continue }
        index = i
        shot = view
      }
    }
  }

  func button(_ i: Int) -> some View {
    Button { index = i } label: {
      Text(RigChoice.options[i].title).font(.subheadline.weight(.semibold))
        .foregroundStyle(index == i ? Color.black : Color.white)
        .frame(maxWidth:.infinity,minHeight:42)
        .background(index == i ? accent : Color.white.opacity(0.09),in:RoundedRectangle(cornerRadius:11))
    }.buttonStyle(.plain)
  }
}

private struct RigView: UIViewRepresentable {
  let choice: RigChoice
  let shot: RigShot
  let capture: Bool
  let ready: () -> Void

  func makeUIView(context: Context) -> Stage {
    Stage(model:choice.model,shot:shot,capture:capture,ready:ready)
  }
  func updateUIView(_ view: Stage, context: Context) {}
  static func dismantleUIView(_ view: Stage, coordinator: ()) { view.stop() }

  final class Stage: ARView {
    private var frames: Cancellable?
    private let player: ReplayAthlete
    private let camera = PerspectiveCamera()
    private let shot: RigShot
    private let model: AthleteModel
    private var elapsed = 0.0
    private var count = 0

    init(model: AthleteModel, shot: RigShot, capture: Bool, ready: @escaping () -> Void) {
      self.model = model
      self.shot = shot
      var outfit = AvatarWardrobe.tour(model)
      if model == .faye { outfit.shirt = .crew }
      if model == .zuri { outfit.headwear = .band }
      let neutral = shot == .shape && RigProfile.players.contains { $0.slot == model }
      if neutral { outfit = .tour(model.isWoman ? .woman : .man) }
      var kit = AthleteKit.dressed(model,outfit)
      kit.rigNeutral = neutral
      player = ReplayAthlete(side:0,sphere:.generateSphere(radius:1),
        shadow:CourtReplayView.shadowStamp(),kitOverride:kit,portrait:true)
      precondition(player.usesAnatomicalMesh,"Missing common player skeleton")
      super.init(frame:.zero,cameraMode:.nonAR,automaticallyConfigureSession:false)
      isOpaque = false
      backgroundColor = .clear
      environment.background = .color(.clear)
      renderOptions.formUnion([.disableGroundingShadows,.disableMotionBlur,.disableDepthOfField])
      let anchor = AnchorEntity(world:.zero)
      scene.addAnchor(anchor)
      anchor.addChild(player.root)
      anchor.addChild(camera)
      lightPortrait(anchor,softDaylight:true,shadowFill:!neutral && [.ellis,.zuri].contains(model) ? 560 : 100)
      player.setRacketVisible(!shot.close)
      camera.camera.fieldOfViewInDegrees = 27
      render(time:shot == .motion ? 1.05 : 0)
      frames = scene.subscribe(to:SceneEvents.Update.self) { [weak self] event in
        guard let self, window != nil, !bounds.isEmpty else { return }
        count += 1
        if count == 16 { ready() }
        if shot == .motion && !capture {
          elapsed += min(0.1,event.deltaTime)
          render(time:elapsed)
        } else if count >= 16 { stop() }
      }
    }
    @available(*, unavailable) required init(frame: CGRect) { fatalError() }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func stop() { frames?.cancel(); frames = nil }

    private func render(time: Double) {
      var pose = AthletePose()
      pose.lockerWarmup(model:model,at:time)
      if shot.close {
        pose.smile = [0.54,0.49]
        pose.gaze = .zero
        pose.eyeTarget = SIMD2<Float>.zero
        pose.focus = 0
      }
      player.draw(pose,plantedPortrait:true)
      if shot.close {
        guard let eye = player.eyeCenter else { preconditionFailure("Missing eyes") }
        let target = eye + CourtPoint3D(0,-0.020,0)
        let angle: Float = shot == .angle ? 0.77 : 0
        let radius = 0.82*Float(model.heightCM)/180
        camera.look(at:target,from:target+[sin(angle)*radius,0.018,-cos(angle)*radius],relativeTo:nil)
      } else {
        camera.look(at:[0,0.97,0],from:[0,1.13,-5.25],relativeTo:nil)
      }
    }
  }
}
