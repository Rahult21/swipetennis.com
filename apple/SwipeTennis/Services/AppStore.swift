import SwiftUI

struct SavedData: Codable {
  var match: TennisMatch?
  var history: [TennisMatch] = []
  var player: TennisPlayer?
  var practice: PracticeSettings = .init()
}
@MainActor final class AppStore: ObservableObject {
  @Published var data = SavedData()
  @Published var storageError: String?
  private let directory: URL
  private var url: URL
  private var owner: String?
  init() {
    directory = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
        "SwipeTennis", isDirectory: true)
    url = directory.appendingPathComponent("matches.json")
    load()
  }

  func activate(userID: String?, profile: PlayerProfile?) {
    if owner != userID {
      owner = userID
      // The original archive predates account ownership and stays on this device under Guest.
      url = directory.appendingPathComponent(userID.map { "matches-" + Data($0.utf8).map { String(format: "%02x", $0) }.joined() + ".json" } ?? "matches.json")
      data = SavedData()
      storageError = nil
      load()
    }
    guard let profile else { return }
    let id = userID ?? DemoProgressArchive.guest
    var changed = data.match?.renamePlayer(owner: id, to: profile.displayName) == true
    for i in data.history.indices {
      if data.history[i].renamePlayer(owner: id, to: profile.displayName) { changed = true }
    }
    if changed { save() }
  }

  private func load() {
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: url.path) {
        data = try JSONDecoder().decode(SavedData.self, from: Data(contentsOf: url))
      }
    } catch {
      storageError =
        "Could not load saved matches. Your existing file has been kept. \(error.localizedDescription)"
    }
  }
  func save() {
    // Do not overwrite an unreadable archive until the user has recovered it.
    guard storageError == nil else { return }
    do { try JSONEncoder().encode(data).write(to: url, options: .atomic) } catch {
      storageError = "Could not save matches: \(error.localizedDescription)"
    }
  }
  func update(_ match: TennisMatch) {
    data.match = match
    data.history.removeAll { $0.id == match.id }
    if match.winner != nil { data.history.insert(match, at: 0) }
    save()
  }
  func edit(_ action: (inout TennisMatch) -> Void) {
    guard var match = data.match else { return }
    action(&match)
    update(match)
  }
}
