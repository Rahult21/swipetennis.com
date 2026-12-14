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
        } else if scanner != nil {
          VStack(spacing:16) {
            Image(systemName:count == 3 ? "checkmark.circle" : "faceid")
              .font(.system(size:60,weight:.light)).accessibilityHidden(true)
            Text(instruction).font(.headline).multilineTextAlignment(.center)
            ProgressView(value:Double(count),total:3)
            Text("\(count) of 3 views captured").font(.subheadline)
          }
          .frame(maxWidth:.infinity).padding(.vertical).accessibilityElement(children:.combine)
          Button("Cancel scan",role:.cancel) { discard() }
        } else if let draft {
          preview(draft)
          Button("Save Custom Avatar",systemImage:"checkmark") { save(draft) }
            .accessibilityIdentifier("saveCustomAvatar")
          Button("Scan again",systemImage:"arrow.clockwise") { begin() }
          Button("Discard preview",role:.destructive) { discard() }
        } else {
          Text("Hold your phone at eye level in even light. Look straight ahead, then turn slightly to each side. Hold each pose until the prompt changes.")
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
