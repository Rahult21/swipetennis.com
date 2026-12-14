import ARKit
import AVFoundation
import PhotosUI
import SwiftUI

struct CustomAvatarView: View {
  let onSaved: (AthleteModel) -> Void
  @State private var model: AthleteModel
  @State private var photo: PhotosPickerItem?
  @State private var takingSelfie = false
  @State private var processing = false
  @State private var basicFit = false
  @State private var task: Task<Void,Never>?
  @State private var name = ""
  @State private var build = 0
  @State private var profile = 0
  @State private var lips = 0
  @State private var wantsScan = false
  @State private var replace = false

  init(selected: AthleteModel, onSaved: @escaping (AthleteModel) -> Void) {
    self.onSaved = onSaved
    _model = State(initialValue:selected.isWoman ? .woman : .man)
  }

  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @State private var scanner: FaceScanner?
  @State private var requestID: UUID?
  @State private var owner: String?
  @State private var instruction = ""
  @State private var count = 0
  @State private var error: String?
  @State private var denied = false
  @State private var draft: CustomFaceAsset?
  @State private var snapshot: (key:String, image:UIImage)?
  @State private var angle = 0

  private var supported: Bool {
    #if targetEnvironment(simulator)
    false
    #else
    ARFaceTrackingConfiguration.isSupported
    #endif
  }


  private var hasCamera: Bool {
    UIImagePickerController.isCameraDeviceAvailable(.front)
  }

  var body: some View {
    CourtMenu(.form) {
      if let scanner {
        Section("3D scan") {
          VStack(spacing:12) {
            HStack {
              ForEach(Array(["Front","Left","Right"].enumerated()),id:\.offset) { index, label in
                HStack(spacing:4) {
                  if index < count { Image(systemName:"checkmark.circle.fill") }
                  Text(label)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(index <= count ? TennisTheme.ball : .secondary)
                .frame(maxWidth:.infinity)
              }
            }
            if count < 3 {
              ScanCamera(scanner:scanner)
                .aspectRatio(1,contentMode:.fit)
                .frame(maxWidth:340)
                .clipShape(RoundedRectangle(cornerRadius:18))
                .privacySensitive()
                .accessibilityHidden(true)
            } else { ProgressView() }
            Text(instruction).font(.headline).multilineTextAlignment(.center)
            if count < 3 {
              Text("Move the white ring on your nose over the green dot and hold still.")
                .font(.subheadline).multilineTextAlignment(.center)
            }
          }
          .padding(.vertical,6)

          if (1...2).contains(count) {
            Button("Use scan so far") { scanner.useFrontScan() }
          }
          Button("Cancel scan",role:.cancel) { discard() }
        }
      } else if processing {
        Section {
          ProgressView("Fitting your player…")
          Button("Cancel",role:.cancel) { discard() }
        }
      } else if let draft {
        Section("Your player") {
          preview(adjusted(draft))
          if basicFit {
            Text("Basic fit from your eyes and mouth. Adjust the features below or try a clearer photo for more detail.")
              .font(.footnote)
          }
          Button("Save My Player",systemImage:"checkmark") {
            if LocalPlayerMedia.shared.face != nil { replace = true }
            else { save(adjusted(draft)) }
          }.accessibilityIdentifier("saveCustomAvatar")
          .confirmationDialog("Replace your saved face on this device?",isPresented:$replace) {
            Button("Replace and save",role:.destructive) { save(adjusted(draft)) }
          }
          Button("Start over",role:.cancel) { discard() }
        }
        Section("Personalize") {
          TextField("Player name (optional)",text:$name).textContentType(.nickname)
          adjustment("Build",["Lean","Medium","Broad"],$build)
          adjustment("Nose profile",["Flatter","Fitted","Deeper"],$profile)
          adjustment("Upper lip",["Thinner","Fitted","Fuller"],$lips)
          Text("Change your skin tone, clothing and gear in Avatars after saving.")
            .font(.footnote)
        }
      } else {
        Section("Choose your base") {
          Picker("Body",selection:$model) {
            Text("Male").tag(AthleteModel.man)
            Text("Female").tag(AthleteModel.woman)
          }.pickerStyle(.segmented).accessibilityIdentifier("playerBase")
        }
        Section("Add your face") {
          Button("Take a Selfie",systemImage:"camera") { begin(scan:false) }
            .disabled(!hasCamera).accessibilityIdentifier("takeSelfie")
          PhotosPicker(selection:$photo,matching:.images) {
            Label("Choose a Photo",systemImage:"photo.on.rectangle")
          }.accessibilityIdentifier("choosePlayerPhoto")
          Button("Start 3D Scan",systemImage:"faceid") { begin(scan:true) }
            .disabled(!supported).accessibilityIdentifier("startFaceScan")
          if !supported {
            Text("Live 3D capture needs face tracking. You can still choose a photo.")
              .font(.footnote).accessibilityIdentifier("faceCaptureUnavailable")
          }
          if denied {
            Link("Open Camera Settings",destination:URL(string:UIApplication.openSettingsURLString)!)
          }
        }.disabled(requestID != nil)
        Section("For a closer likeness") {
          Text("Use one well-lit face, looking straight ahead without sunglasses. A photo estimates your features. A 3D scan also measures depth.")
        }
      }
      if let error { Section { Text(error).foregroundStyle(.red).accessibilityIdentifier("faceError") } }
      Section("Face privacy") {
        Text("SwipeTennis fits your face on this device. It doesn’t upload or save your source photos or raw scan.")
        Text("Saving keeps one custom face per profile on this device, excluded from backups. Remove it in Avatars → Remove custom face.")
      }
    }
    .navigationTitle("Create My Player")
    .navigationBarTitleDisplayMode(.inline)
    .fullScreenCover(isPresented:$takingSelfie) {
      SelfieCamera { image in
        takingSelfie = false
        guard let image else { return }
        guard let data = image.jpegData(compressionQuality:0.95) else {
          error = "Couldn’t read the selfie. Try again."
          return
        }
        fit { data }
      }.ignoresSafeArea()
    }
    .onChange(of:photo) { _, item in
      guard let item else { return }
      photo = nil
      fit { try await item.loadTransferable(type:Data.self) }
    }
    .onChange(of:account.owner) { _, _ in discard(); dismiss() }
    .onChange(of:phase) { _, next in
      if next == .background || (next == .inactive && scanner != nil) { discard() }
      if next == .active, let requestID, AVCaptureDevice.authorizationStatus(for:.video) == .authorized {
        startIfReady(requestID)
      }
    }
    .onDisappear { if !takingSelfie { discard() } }
  }

  private func adjustment(_ title: String, _ choices: [String], _ value: Binding<Int>) -> some View {
    VStack(alignment:.leading) {
      Text(title).font(.subheadline)
      Picker(title,selection:value) {
        ForEach(-1...1,id:\.self) { i in Text(choices[i+1]).tag(i) }
      }.pickerStyle(.segmented)
    }
  }

  private func adjusted(_ asset: CustomFaceAsset) -> CustomFaceAsset {
    var face = asset
    if var rig = face.rig {
      rig.setBuild(Float(build))
      rig.noseDepth = max(-5,min(5,rig.noseDepth+Float(profile)*3))
      rig.upperLip = max(-2,min(2,rig.upperLip+Float(lips)*1.5))
      face.rig = rig
    }
    let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
    face.playerName = title.isEmpty ? "My Player" : String(title.prefix(24))
    return face
  }

  private func fit(_ source: @escaping @Sendable () async throws -> Data?) {
    discard()
    let id = UUID(), selected = model, player = account.owner
    owner = player
    requestID = id
    processing = true
    task = Task {
      defer {
        if requestID == id { processing = false; requestID = nil; task = nil }
      }
      do {
        guard let data = try await source() else { throw CustomFaceFitting.PhotoError.invalid }
        try Task.checkCancellation()
        let worker = Task.detached(priority:.userInitiated) {
          try CustomFaceFitting.portrait(data,model:selected)
        }
        let result = try await withTaskCancellationHandler(operation:{ try await worker.value },
                                                          onCancel:{ worker.cancel() })
        guard requestID == id, account.owner == player else { return }
        basicFit = result.basic
        draft = result.asset
      } catch {
        guard requestID == id, !Task.isCancelled else { return }
        self.error = (error as? CustomFaceFitting.PhotoError)?.errorDescription
          ?? "Couldn’t fit that photo. Try a clearer, front-facing portrait."
      }
    }
  }

  @ViewBuilder private func preview(_ asset: CustomFaceAsset) -> some View {
    let key = "\(asset.id)-\(build)-\(profile)-\(lips)-\(angle)"
    KitPreview(azimuth:[Float(-0.55),0,0.55,0][angle+1],closeUp:angle != 2,windTime:nil,previewKit:kit(asset)) { image in
      if draft?.id == asset.id { snapshot = (key,image) }
    }
    .id(key)
    .frame(height:245)
    .overlay {
      if let snapshot, snapshot.key == key { Image(uiImage:snapshot.image).resizable().scaledToFit().accessibilityHidden(true) }
    }
    .accessibilityLabel("Custom face preview")
    Picker("Preview angle",selection:$angle) {
      Text("Left").tag(-1)
      Text("Front").tag(0)
      Text("Right").tag(1)
      Text("Body").tag(2)
    }.pickerStyle(.segmented)
  }

  private func kit(_ asset: CustomFaceAsset) -> AthleteKit {
    var kit = AthleteKit.current(side:0,localSide:0,modelOverride:asset.model)
    kit.customFace = asset
    return kit
  }

  private func discard() {
    task?.cancel()
    task = nil
    processing = false
    basicFit = false
    build = 0
    profile = 0
    lips = 0
    scanner?.viewfinder?.clear()
    scanner?.cancel()
    scanner = nil
    requestID = nil
    owner = nil
    draft = nil
    snapshot = nil
    angle = 0
    error = nil
  }

  private func begin(scan: Bool) {
    discard()
    wantsScan = scan
    let id = UUID()
    requestID = id
    owner = account.owner
    Task { @MainActor in
      let granted = await AVCaptureDevice.requestAccess(for:.video)
      guard requestID == id else { return }
      denied = !granted
      if granted { startIfReady(id) }
      else {
        discard()
        error = "Allow camera access in Settings to use the camera."
      }
    }
  }

  private func startIfReady(_ id: UUID) {
    guard !processing, requestID == id, phase == .active, owner == account.owner else { return }
    requestID = nil
    if !wantsScan { takingSelfie = true; return }
    count = 0
    instruction = "Starting camera…"
    let scan = FaceScanner()
    scanner = scan
    scan.start(model:model) { [weak scan] event in
      guard let scan, scanner === scan, owner == account.owner else { return }
      switch event {
      case .progress(let step,let message):
        count = step
        instruction = message
      case .finished(let asset):
        scanner = nil
        draft = asset
      case .failed(let message):
        discard()
        error = message
      }
    }
  }

  private func save(_ asset: CustomFaceAsset) {
    guard let owner, owner == account.owner else { discard(); return }
    do {
      try LocalPlayerMedia.shared.saveFace(asset,owner:owner)
      onSaved(asset.model)
      dismiss()
    } catch { self.error = error.localizedDescription }
  }
}


private struct SelfieCamera: UIViewControllerRepresentable {
  let picked: (UIImage?) -> Void
  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let picked: (UIImage?) -> Void
    init(_ picked: @escaping (UIImage?) -> Void) { self.picked = picked }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picked(nil) }
    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey:Any]) {
      picked(info[.originalImage] as? UIImage)
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(picked) }
  func makeUIViewController(context: Context) -> UIImagePickerController {
    let camera = UIImagePickerController()
    camera.sourceType = .camera
    camera.cameraDevice = .front
    camera.delegate = context.coordinator
    return camera
  }
  func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
}

private struct ScanCamera: UIViewRepresentable {
  let scanner: FaceScanner
  func makeUIView(context: Context) -> FaceViewfinder {
    let view = FaceViewfinder()
    view.scanner = scanner
    scanner.viewfinder = view
    return view
  }
  func updateUIView(_ view: FaceViewfinder, context: Context) {}
  static func dismantleUIView(_ view: FaceViewfinder, coordinator: ()) { view.clear() }
}

final class FaceViewfinder: UIView {
  weak var scanner: FaceScanner?
  private let targetDot = CALayer()
  private let noseRing = CALayer()
  private var orientation: UIInterfaceOrientation = .unknown

  override init(frame: CGRect) {
    super.init(frame:frame)
    backgroundColor = .black
    clipsToBounds = true
    targetDot.backgroundColor = UIColor.systemGreen.cgColor
    targetDot.borderWidth = 2
    noseRing.borderWidth = 3
    for marker in [targetDot,noseRing] {
      marker.borderColor = UIColor.white.cgColor
      marker.shadowOpacity = 0.85
      marker.shadowOffset = .zero
      marker.shadowRadius = 3
      marker.isHidden = true
      layer.addSublayer(marker)
    }
  }

  required init?(coder: NSCoder) { fatalError() }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard let scene = window?.windowScene else { return }
    let current: UIInterfaceOrientation
    if #available(iOS 26, *) { current = scene.effectiveGeometry.interfaceOrientation }
    else { current = scene.interfaceOrientation }
    if orientation != current {
      orientation = current
      scanner?.orient(current)
    }
  }

  func show(_ image: CGImage?, nose: CGPoint?, target: CGPoint) {
    guard window != nil else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.contents = image
    func place(_ marker: CALayer, _ point: CGPoint, radius: CGFloat) {
      marker.bounds = CGRect(x:0,y:0,width:2*radius,height:2*radius)
      marker.position = CGPoint(x:bounds.width*point.x,y:bounds.height*point.y)
      marker.cornerRadius = radius
      marker.isHidden = false
    }
    place(targetDot,target,radius:8)
    if let nose { place(noseRing,nose,radius:bounds.width*FaceScanSequence.radius) }
    else { noseRing.isHidden = true }
    CATransaction.commit()
  }

  func clear() {
    layer.contents = nil
    targetDot.isHidden = true
    noseRing.isHidden = true
    scanner?.viewfinder = nil
  }
}
