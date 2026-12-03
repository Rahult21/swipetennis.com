import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct CustomAvatarView: View {
  let model: AthleteModel
  let onSaved: () -> Void
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.dismiss) private var dismiss
  @State private var photos: [FacePhotoAngle: Data] = [:]
  @State private var adjustment = FaceAlignment()
  @State private var building = false
  @State private var fitting: Task<Void, Never>?
  @State private var error: String?
  @State private var draft: CustomFaceAsset?
  @State private var draftOwner: String?
  @State private var snapshot: UIImage?

  var body: some View {
    CourtMenu(.form) {
      Section {
        LabeledContent("Body", value: model.displayName)
        ForEach(FacePhotoAngle.allCases, id: \.self) { angle in
          AvatarPhotoSlot(angle: angle, data: binding(for: angle))
        }
        if photos[.side] != nil {
          Picker("Face points toward", selection: $adjustment.sideFacesRight) {
            Text("Left").tag(false)
            Text("Right").tag(true)
          }
        }
      } footer: {
        Text("Choose a front-facing portrait or Ghibli illustration. Side and looking-up views are optional. For those views, keep both eyes visible.")
        Text("Your face is fitted to this player’s animated 3D head on your iPhone. You can keep using all the outfits and gear.")
      }
      if photos[.front] != nil {
        Section {
          Slider(value: $adjustment.x, in: -0.6...0.6) { Text("Horizontal position") }
          Slider(value: $adjustment.y, in: -0.6...0.6) { Text("Vertical position") }
          Slider(value: $adjustment.zoom, in: 0.65...1.4) { Text("Face scale") }
        } header: {
          Text("Fine alignment")
        } footer: {
          Text("Most portraits align automatically. Adjust these if a stylized face needs a closer fit.")
        }
      }
      if let error { Text(error).foregroundStyle(.red) }
      Section {
        if building { ProgressView("Fitting your face…") }
        else {
          Button("Preview on 3D Avatar", systemImage: "person.crop.square") { buildPreview() }
            .disabled(photos[.front] == nil).accessibilityIdentifier("applyCustomAvatar")
        }
      }
      if let draft {
        Section("3D preview") {
          KitPreview(azimuth: 0.22, closeUp: true, windTime: nil, previewKit: kit(for: draft)) { image in
            if self.draft?.id == draft.id { snapshot = image }
          }
          .id(draft.id)
          .frame(height: 245)
          .overlay {
            if let snapshot { Image(uiImage: snapshot).resizable().scaledToFit().accessibilityHidden(true) }
          }
          .accessibilityLabel("Custom face preview")
          Button("Save Custom Avatar", systemImage: "checkmark") { save(draft) }
            .accessibilityIdentifier("saveCustomAvatar")
        }
      }
    }
    .navigationTitle("Custom avatar")
    .navigationBarTitleDisplayMode(.inline)
    .disabled(building)
    .onChange(of: photos) { _, _ in invalidatePreview() }
    .onChange(of: adjustment) { _, _ in invalidatePreview() }
    .onChange(of: account.owner) { _, _ in dismiss() }
    .onDisappear { fitting?.cancel() }
  }

  private func binding(for angle: FacePhotoAngle) -> Binding<Data?> {
    Binding(get: { photos[angle] }, set: { photos[angle] = $0 })
  }

  private func kit(for draft: CustomFaceAsset) -> AthleteKit {
    var kit = AthleteKit.current(side: 0, localSide: 0, modelOverride: model)
    kit.customFace = draft
    return kit
  }

  private func invalidatePreview() {
    fitting?.cancel()
    draft = nil
    draftOwner = nil
    snapshot = nil
  }

  private func save(_ asset: CustomFaceAsset) {
    guard let draftOwner else { return }
    do {
      try LocalPlayerMedia.shared.saveFace(asset, owner: draftOwner)
      onSaved()
      dismiss()
    } catch { self.error = error.localizedDescription }
  }

  private func buildPreview() {
    let inputs = photos, placement = adjustment, owner = account.owner
    let selected = model
    invalidatePreview()
    building = true
    error = nil
    fitting = Task {
      defer { building = false }
      do {
        let atlas = try await Task.detached(priority: .userInitiated) {
          try CustomFaceFitting.makeTexture(model: selected, photos: inputs, adjustment: placement)
        }.value
        try Task.checkCancellation()
        draftOwner = owner
        draft = .init(id: UUID(), model: selected, texture: atlas)
      } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
  }
}

private struct AvatarPhotoSlot: View {
  let angle: FacePhotoAngle
  @Binding var data: Data?
  @State private var item: PhotosPickerItem?
  @State private var loading = false
  @State private var browsing = false
  @State private var preview: UIImage?
  @State private var error: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 12) {
        if let preview, data != nil {
          Image(uiImage: preview).resizable().scaledToFill()
            .frame(width: 48, height: 55).clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
        }
        VStack(alignment: .leading) {
          Text(angle.rawValue).font(.headline)
          Text(angle == .front ? "Required" : "Optional").font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        if loading { ProgressView() }
        if data != nil {
          Button("Remove", systemImage: "xmark.circle") {
            item = nil
            data = nil
            preview = nil
          }.labelStyle(.iconOnly).buttonStyle(.borderless)
          .accessibilityLabel("Remove \(angle.rawValue.lowercased()) photo")
        }
      }
      HStack {
        PhotosPicker(selection: $item, matching: .images) { Label("Photos", systemImage: "photo") }
          .accessibilityLabel("Choose \(angle.rawValue.lowercased()) from Photos")
          .accessibilityIdentifier("photo" + angle.rawValue)
        Button("Files", systemImage: "folder") { browsing = true }
          .accessibilityLabel("Choose \(angle.rawValue.lowercased()) from Files")
      }.buttonStyle(.borderless)
      if let error { Text(error).font(.caption).foregroundStyle(.red) }
    }
    .task(id: item) {
      guard let item else { loading = false; return }
      loading = true
      defer { loading = false }
      error = nil
      do {
        let imported = try await item.loadTransferable(type: Data.self)
        try Task.checkCancellation()
        try accept(imported)
      } catch is CancellationError {} catch { self.error = error.localizedDescription }
    }
    .fileImporter(isPresented: $browsing, allowedContentTypes: [.image]) { result in
      do {
        let file = try result.get()
        let secured = file.startAccessingSecurityScopedResource()
        defer { if secured { file.stopAccessingSecurityScopedResource() } }
        let count = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard count <= 40_000_000 else { throw ImportError.size }
        try accept(Data(contentsOf: file))
      } catch { self.error = error.localizedDescription }
    }
  }

  private func accept(_ data: Data?) throws {
    guard let data, data.count <= 40_000_000 else { throw ImportError.size }
    guard let image = CustomFaceFitting.image(from: data, limit: 160) else { throw ImportError.format }
    preview = UIImage(cgImage: image)
    self.data = data
    error = nil
  }

  private enum ImportError: LocalizedError {
    case size, format
    var errorDescription: String? {
      switch self {
      case .size: "Choose an image under 40 MB."
      case .format: "This image could not be opened."
      }
    }
  }
}
