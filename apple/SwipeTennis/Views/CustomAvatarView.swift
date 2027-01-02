import ARKit
import AVFoundation
import PhotosUI
import SwiftUI

struct CustomAvatarView: View {
  let onSaved: (AthleteModel) -> Void
  @State private var female = AthleteModel.selected.isWoman
  @State private var illustrated = true
  @State private var croppedHair = false
  @State private var tone = SkinTone.honey
  @State private var hair = PlayerHair.brown
  @State private var eyes = PlayerEyes.brown
  @State private var photos: [PhotosPickerItem] = []
  @State private var photo: PhotosPickerItem?
  @State private var takingSelfie = false
  @State private var processing = false
  @State private var basicFit = false
  @State private var task: Task<Void,Never>?
  @State private var name = ""
  @State private var build = 0
  @State private var profile = 0
  @State private var lips = 0
  @State private var shoulders = 0
  @State private var jaw = 0
  @State private var wantsScan = false
  @State private var replace = false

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
  @State private var options: PlayerDraft?
  private var draft: CustomFaceAsset? { female ? options?.woman : options?.man }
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
              Text("Keep your head in the oval. Align the white nose ring with the green dot and hold still until the oval fills.")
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
          Picker("Style",selection:$illustrated) {
            Text("Illustrated").tag(true)
            Text("Tour").tag(false)
          }.pickerStyle(.segmented).accessibilityIdentifier("playerStyle")
          if let head = draft.rig?.reconstruction {
            Text(head.views == 3 ? "3D face fitted from all three angles." : "Partial 3D fit. Scan all three angles for more detail.")
              .font(.footnote)
          } else if scanner == nil && !basicFit {
            Text(draft.rig?.head?.relief == nil ? "Photo fit · depth comes from the base model." :
              "Basic scan fit. Try again in even light to capture more of your face.")
              .font(.footnote)
          }
          Picker("Body",selection:$female) {
            Text("Male").tag(false)
            Text("Female").tag(true)
          }.pickerStyle(.segmented).accessibilityIdentifier("playerBody")
          Text(draft.model.leftHanded ? "Left-handed · Same as your selected player" : "Right-handed · Same as your selected player")
            .font(.footnote).foregroundStyle(.secondary)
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
          Picker("Skin tone",selection:$tone) {
            ForEach(SkinTone.allCases,id:\.self) { Text($0.rawValue).tag($0) }
          }
          if !female {
            Picker("Haircut",selection:$croppedHair) {
              Text("Natural").tag(false)
              Text("Close crop").tag(true)
            }.pickerStyle(.segmented)
          }
          if female || !croppedHair {
            Picker("Hair color",selection:$hair) {
              ForEach(PlayerHair.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }
          }
          Picker("Eye color",selection:$eyes) {
            ForEach(PlayerEyes.allCases,id:\.self) { Text($0.rawValue).tag($0) }
          }
          adjustment("Build",["Lean","Medium","Broad"],$build)
          adjustment("Shoulders",["Narrow","Fitted","Wide"],$shoulders)
          adjustment("Jaw",["Narrow","Fitted","Wide"],$jaw)
          adjustment("Nose profile",["Flatter","Fitted","Deeper"],$profile)
          adjustment("Upper lip",["Thinner","Fitted","Fuller"],$lips)
          Text("Change your clothing and gear in Avatar after saving.")
            .font(.footnote)
        }
      } else {
        Section("Create from your face") {
          Button("Take a Selfie",systemImage:"camera") { begin(scan:false) }
            .disabled(!hasCamera).accessibilityIdentifier("takeSelfie")
          PhotosPicker(selection:$photo,matching:.images) {
            Label("Choose a Photo",systemImage:"photo.on.rectangle")
          }.accessibilityIdentifier("choosePlayerPhoto")
          PhotosPicker(selection:$photos,maxSelectionCount:3,selectionBehavior:.ordered,matching:.images) {
            Label("Combine up to 3 Photos",systemImage:"photo.stack")
          }.accessibilityIdentifier("combinePlayerPhotos")
          Button("Start 3D Scan",systemImage:"faceid") { begin(scan:true) }
            .disabled(!supported).accessibilityIdentifier("startFaceScan")
          CourtMenuLink("How to scan") { FaceScanInstructions() }
            .accessibilityIdentifier("faceScanGuide")
          if !supported {
            Text("Live 3D capture needs face tracking. You can still choose a photo.")
              .font(.footnote).accessibilityIdentifier("faceCaptureUnavailable")
          }
          if denied {
            Link("Open Camera Settings",destination:URL(string:UIApplication.openSettingsURLString)!)
          }
        }.disabled(requestID != nil)
        Section("For a closer likeness") {
          Text("Use clear, front-facing photos of just you in even light. Keep the same relaxed expression in each photo. For depth, use the 3D scan. Preview the softer Illustrated style or the traditional Tour look before saving.")
        }
      }
      if let error { Section { Text(error).foregroundStyle(.red).accessibilityIdentifier("faceError") } }
      Section("Face privacy") {
        Text("SwipeTennis fits your face on this device. It doesn’t upload or save your source photos or raw scan.")
        Text("Saving keeps the fitted shape and appearance for one player per profile on this device, excluded from backups. Remove it in Avatars → Remove custom face.")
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
        fit(count:1) { _ in data }
      }.ignoresSafeArea()
    }
    .onChange(of:photo) { _, item in
      guard let item else { return }
      photo = nil
      fit(count:1) { _ in try await item.loadTransferable(type:Data.self) }
    }
    .onChange(of:photos) { _, items in
      guard !items.isEmpty else { return }
      photos = []
      fit(count:items.count) { index in try await items[index].loadTransferable(type:Data.self) }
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
      rig.illustrated = illustrated
      rig.setBuild(Float(build))
      rig.shoulders += Float(shoulders)*4
      rig.jaw = max(-8,min(8,rig.jaw+Float(jaw)*2.5))
      rig.noseDepth = max(-5,min(5,rig.noseDepth+Float(profile)*3))
      rig.upperLip = max(-2,min(2,rig.upperLip+Float(lips)*1.5))
      face.rig = rig
    }
    face.personalKit = AvatarWardrobe(shirt:.crew,color:.navy,bottoms:.white,skort:female,skinTone:tone)
    face.croppedHair = !female && croppedHair
    face.hair = hair
    face.eyes = eyes
    let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
    face.playerName = title.isEmpty ? "My Player" : String(title.prefix(24))
    return face
  }

  private func offer(_ result: PlayerDraft) {
    tone = result.tone
    if let light = result.man.rig?.head?.hairLight {
      hair = light < 54 ? .black : (light < 146 ? .brown : .blond)
    }
    basicFit = result.basic
    options = result
  }

  private func fit(count: Int, _ source: @escaping @Sendable (Int) async throws -> Data?) {
    discard()
    let id = UUID(), player = account.owner
    owner = player
    requestID = id
    processing = true
    task = Task {
      defer {
        if requestID == id { processing = false; requestID = nil; task = nil }
      }
      do {
        let worker = Task.detached(priority:.userInitiated) {
          let fitting = CustomFaceFitting()
          for index in 0..<count {
            try Task.checkCancellation()
            guard let data = try await source(index) else { throw CustomFaceFitting.PhotoError.invalid }
            try Task.checkCancellation()
            try autoreleasepool { try fitting.addPortrait(data) }
          }
          try Task.checkCancellation()
          return try fitting.finish()
        }
        let result = try await withTaskCancellationHandler(operation:{ try await worker.value },
                                                          onCancel:{ worker.cancel() })
        guard requestID == id, account.owner == player else { return }
        offer(result)
      } catch {
        guard requestID == id, !Task.isCancelled else { return }
        self.error = (error as? CustomFaceFitting.PhotoError)?.errorDescription
          ?? "Couldn’t fit that photo. Try a clearer, front-facing portrait."
      }
    }
  }

  @ViewBuilder private func preview(_ asset: CustomFaceAsset) -> some View {
    let key = "\(asset.id)-\(illustrated)-\(croppedHair)-\(build)-\(shoulders)-\(jaw)-\(profile)-\(lips)-\(angle)-\(tone)-\(hair)-\(eyes)"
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
    .dressed(asset.model,asset.personalKit ?? .tour(asset.model),face:asset)
  }

  private func discard() {
    task?.cancel()
    task = nil
    processing = false
    basicFit = false
    croppedHair = false
    build = 0
    profile = 0
    lips = 0
    shoulders = 0
    jaw = 0
    scanner?.viewfinder?.clear()
    scanner?.cancel()
    scanner = nil
    requestID = nil
    owner = nil
    options = nil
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
    scan.start { [weak scan] event in
      guard let scan, scanner === scan, owner == account.owner else { return }
      switch event {
      case .progress(let step,let message):
        count = step
        instruction = message
      case .finished(let asset):
        scanner = nil
        offer(asset)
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

private struct FaceScanInstructions: View {
  @State private var step = 0

  var body: some View {
    CourtMenu(.form) {
      Section {
        Picker("Scan angle",selection:$step) {
          Text("Front").tag(0)
          Text("Left").tag(1)
          Text("Right").tag(2)
        }.pickerStyle(.segmented)
        VStack(spacing:12) {
          ScanExample(step:step)
            .aspectRatio(1,contentMode:.fit)
            .frame(maxWidth:320)
            .clipShape(RoundedRectangle(cornerRadius:18))
            .accessibilityHidden(true)
          Label(["Look straight ahead","Turn slightly to your left","Turn slightly to your right"][step],
                systemImage:["face.smiling","arrow.left","arrow.right"][step])
            .font(.headline)
        }.frame(maxWidth:.infinity)
      }
      Section {
        Text("Hold your phone at eye level in even light. Fit your head inside the oval and relax your mouth.")
        Text("The white ring follows your nose. Line it up with the green dot and hold still until the oval fills.")
        Text("Keep the phone still as you turn. Capture all three angles for a closer fit.")
      }
    }
    .navigationTitle("How to scan")
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct ScanExample: UIViewRepresentable {
  let step: Int
  func makeUIView(context: Context) -> FaceViewfinder {
    let view = FaceViewfinder()
    view.backgroundColor = UIColor(red:0.10,green:0.23,blue:0.21,alpha:1)
    return view
  }
  func updateUIView(_ view: FaceViewfinder, context: Context) {
    let guide = FaceScanGuide(step:step)
    view.show(nil,nose:guide.target,guide:guide,progress:0)
  }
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
  private let shade = CAShapeLayer()
  private let oval = CAShapeLayer()
  private let hold = CAShapeLayer()
  private var guide = FaceScanGuide(step:0)
  private var nose: CGPoint?
  private let targetDot = CALayer()
  private let noseRing = CALayer()
  private var orientation: UIInterfaceOrientation = .unknown

  override init(frame: CGRect) {
    super.init(frame:frame)
    backgroundColor = .black
    clipsToBounds = true
    shade.fillRule = .evenOdd
    shade.fillColor = UIColor.black.withAlphaComponent(0.48).cgColor
    layer.addSublayer(shade)
    for outline in [oval,hold] {
      outline.fillColor = nil
      outline.lineCap = .round
      outline.lineWidth = outline === hold ? 5 : 2.5
      outline.strokeColor = outline === hold ? UIColor.systemGreen.cgColor : UIColor.white.cgColor
      layer.addSublayer(outline)
    }
    hold.strokeEnd = 0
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
    drawGuide()
    guard let scene = window?.windowScene else { return }
    let current: UIInterfaceOrientation
    if #available(iOS 26, *) { current = scene.effectiveGeometry.interfaceOrientation }
    else { current = scene.interfaceOrientation }
    if orientation != current {
      orientation = current
      scanner?.orient(current)
    }
  }

  func show(_ image: CGImage?, nose: CGPoint?, guide: FaceScanGuide, progress: CGFloat) {
    let changed = self.guide.step != guide.step
    self.guide = guide
    self.nose = nose
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.contents = image
    hold.strokeEnd = progress
    if changed { drawGuide() }
    else { placeMarkers() }
    CATransaction.commit()
  }

  private func drawGuide() {
    guard !bounds.isEmpty else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let box = guide.oval.applying(CGAffineTransform(scaleX:bounds.width,y:bounds.height))
    let path = UIBezierPath(arcCenter:.zero,radius:1,startAngle:-.pi/2,endAngle:1.5 * .pi,clockwise:true)
    path.apply(CGAffineTransform(a:box.width/2,b:0,c:0,d:box.height/2,tx:box.midX,ty:box.midY))
    oval.path = path.cgPath
    hold.path = path.cgPath
    let mask = UIBezierPath(rect:bounds)
    mask.append(path)
    shade.path = mask.cgPath
    placeMarkers()
    CATransaction.commit()
  }

  private func placeMarkers() {
    func place(_ marker: CALayer, _ point: CGPoint, radius: CGFloat) {
      marker.bounds = CGRect(x:0,y:0,width:2*radius,height:2*radius)
      marker.position = CGPoint(x:bounds.width*point.x,y:bounds.height*point.y)
      marker.cornerRadius = radius
      marker.isHidden = false
    }
    place(targetDot,guide.target,radius:8)
    if let nose { place(noseRing,nose,radius:bounds.width*FaceScanSequence.radius) }
    else { noseRing.isHidden = true }
  }

  func clear() {
    layer.contents = nil
    targetDot.isHidden = true
    noseRing.isHidden = true
    scanner?.viewfinder = nil
  }
}
