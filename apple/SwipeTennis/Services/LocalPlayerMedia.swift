import Combine
import CryptoKit
import Foundation

/// Personal media is private to the signed-in player on this device.
@MainActor final class LocalPlayerMedia: ObservableObject {
  static let shared = LocalPlayerMedia()
  @Published private(set) var nameRecording: URL?
  @Published private(set) var face: CustomFaceAsset?
  private(set) var owner = DemoProgressArchive.guest
  private let root: URL

  init(root: URL = URL.applicationSupportDirectory.appending(path: "SwipeTennis/PlayerMedia", directoryHint: .isDirectory)) {
    self.root = root
    refresh()
  }

  func activate(_ owner: String) {
    guard self.owner != owner else { return }
    self.owner = owner
    refresh()
  }

  func saveName(from file: URL, owner: String) throws {
    try requireOwner(owner)
    try store(Data(contentsOf: file), as: "name.m4a")
    refresh()
  }

  func removeName(owner: String) throws {
    try requireOwner(owner)
    try remove("name.m4a")
    refresh()
  }

  func saveFace(_ asset: CustomFaceAsset, owner: String) throws {
    try requireOwner(owner)
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    try store(encoder.encode(asset), as: "avatar.plist")
    refresh()
  }

  func useFace(_ enabled: Bool, owner: String) throws {
    guard var face, face.enabled != enabled else { return }
    face.enabled = enabled
    try saveFace(face, owner: owner)
  }

  func removeFace(owner: String) throws {
    try requireOwner(owner)
    try remove("avatar.plist")
    refresh()
  }

  private func requireOwner(_ owner: String) throws {
    guard owner == self.owner else { throw MediaError.profileChanged }
  }

  func removeProfile(_ owner: String) throws {
    do { try FileManager.default.removeItem(at: directory(for: owner)) }
    catch let error as CocoaError where error.code == .fileNoSuchFile {}
    if owner == self.owner { refresh() }
  }

  private var directory: URL { directory(for: owner) }

  private func directory(for owner: String) -> URL {
    let token = SHA256.hash(data: Data(owner.utf8)).map { String(format: "%02x", $0) }.joined()
    return root.appending(path: token, directoryHint: .isDirectory)
  }

  private func refresh() {
    let clip = directory.appending(path: "name.m4a")
    nameRecording = FileManager.default.fileExists(atPath: clip.path) ? clip : nil
    let asset = directory.appending(path: "avatar.plist")
    face = (try? Data(contentsOf: asset)).flatMap { try? PropertyListDecoder().decode(CustomFaceAsset.self, from: $0) }
  }

  private func store(_ data: Data, as name: String) throws {
    var directory = directory
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var attributes = URLResourceValues()
    attributes.isExcludedFromBackup = true
    try directory.setResourceValues(attributes)
    try data.write(to: directory.appending(path: name), options: [.atomic, .completeFileProtection])
  }

  private func remove(_ name: String) throws {
    do { try FileManager.default.removeItem(at: directory.appending(path: name)) }
    catch let error as CocoaError where error.code == .fileNoSuchFile {}
  }

  enum MediaError: LocalizedError {
    case profileChanged
    var errorDescription: String? { "The active player changed. Reopen the editor for your current profile." }
  }
}

struct CustomFaceAsset: Identifiable, Codable, Equatable {
  let id: UUID
  let model: AthleteModel
  let texture: Data
  var shape: PlayerFaceShape?
  var rig: UniversalRig?
  var playerName: String?
  var enabled = true
}
