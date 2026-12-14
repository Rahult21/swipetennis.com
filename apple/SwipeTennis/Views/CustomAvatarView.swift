import ARKit
import AVFoundation
import SwiftUI

struct CustomAvatarView: View {
  let selected: AthleteModel
  let onSaved: (AthleteModel) -> Void
  @State private var alternative: AthleteModel?
  private var model: AthleteModel? { selected.usesRefinedCourtModel ? alternative : selected }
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
  @State private var snapshot: UIImage?
  @State private var angle = 0

  private var supported: Bool {
    #if targetEnvironment(simulator)
    false
    #else
    ARFaceTrackingConfiguration.isSupported
    #endif
  }

  var body: some View {
    CourtMenu(.form) {
      Section {
        if selected.usesRefinedCourtModel, scanner == nil, draft == nil {
          Text("\(selected.displayName) has a fixed face. Choose another player for your scan. Your player changes only when you save.")
          Picker("Player",selection:$alternative) {
            Text("Choose a player").tag(AthleteModel?.none)
            ForEach([selected.isWoman, !selected.isWoman],id:\.self) { women in
              Section(women ? "Women" : "Men") {
                ForEach(AthleteModel.selectionOrder(women:women).filter { !$0.usesRefinedCourtModel },id:\.self) { player in
                  Text(player.displayName).tag(Optional(player))
                }
              }
            }
          }
          .pickerStyle(.menu)
          .disabled(requestID != nil)
          .accessibilityLabel("Player")
          .accessibilityValue(alternative?.displayName ?? "Choose a player")
          .accessibilityIdentifier("faceScanPlayer")
        } else if let model {
          LabeledContent("Body",value:model.displayName)
        }
        if !supported {
          Text("3D capture requires a device with ARKit face tracking.")
            .accessibilityIdentifier("faceCaptureUnavailable")
        } else if let scanner {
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
          Button("Cancel scan",role:.cancel) { discard() }
        } else if let draft {
          preview(draft)
          Button("Save Custom Avatar",systemImage:"checkmark") { save(draft) }
            .accessibilityIdentifier("saveCustomAvatar")
          Button("Scan again",systemImage:"arrow.clockwise") { begin() }
          Button("Discard preview",role:.destructive) { discard() }
        } else {
          Text("Hold your phone at eye level in even light. Line your nose up with the green dot for each view. The camera captures automatically.")
          if denied {
            Link("Open Camera Settings",destination:URL(string:UIApplication.openSettingsURLString)!)
          }
          Button("Start 3D scan",systemImage:"faceid") { begin() }
            .disabled(model == nil || requestID != nil).accessibilityIdentifier("startFaceScan")
        }
        if let error { Text(error).foregroundStyle(.red) }
      }
      Section("Face privacy") {
        Text("SwipeTennis uses the front camera to fit your face on this device. Camera images and the raw 3D scan stay in memory only and are discarded after fitting or cancellation.")
        Text("Saving keeps one avatar skin and shape on this device, excluded from backups. Saving again replaces it. Remove it in Avatars → Remove custom face. Each new face needs a fresh scan.")
      }
    }
    .navigationTitle("Custom avatar")
    .navigationBarTitleDisplayMode(.inline)
    .onChange(of: account.owner) { _, _ in discard(); dismiss() }
    .onChange(of: phase) { _, next in
      if next == .background || (next == .inactive && scanner != nil) { discard() }
      if next == .active, let requestID, AVCaptureDevice.authorizationStatus(for:.video) == .authorized {
        startIfReady(requestID)
      }
    }
    .onDisappear { discard() }
  }

  @ViewBuilder private func preview(_ asset: CustomFaceAsset) -> some View {
    KitPreview(azimuth:[Float(-0.55),0,0.55][angle+1],closeUp:true,windTime:nil,previewKit:kit(asset)) { image in
      if draft?.id == asset.id { snapshot = image }
    }
    .id(asset.id)
    .frame(height:245)
    .overlay {
      if let snapshot { Image(uiImage:snapshot).resizable().scaledToFit().accessibilityHidden(true) }
    }
    .accessibilityLabel("Custom face preview")
    Picker("Preview angle",selection:$angle) {
      Text("Left").tag(-1)
      Text("Front").tag(0)
      Text("Right").tag(1)
    }.pickerStyle(.segmented)
  }

  private func kit(_ asset: CustomFaceAsset) -> AthleteKit {
    var kit = AthleteKit.current(side:0,localSide:0,modelOverride:asset.model)
    kit.customFace = asset
    return kit
  }

  private func discard() {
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

  private func begin() {
    discard()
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
        error = "Allow camera access in Settings to scan your face."
      }
    }
  }

  private func startIfReady(_ id: UUID) {
    guard let model, requestID == id, phase == .active, owner == account.owner else { return }
    requestID = nil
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
    if let nose { place(noseRing,nose,radius:bounds.width*0.047) }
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
