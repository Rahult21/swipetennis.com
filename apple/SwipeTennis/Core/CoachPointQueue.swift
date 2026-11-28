import Foundation

/// Owns the offline point log. Loading, deduplication and atomic writes run
/// outside the court's main actor, including when an old backlog is large.
actor CoachPointQueue {
  private struct Entry: Codable {
    let userID: String
    let point: CoachPointRecord
  }

  private let file: URL
  private var entries: [Entry]?
  private var unsaved = false

  init(file: URL) { self.file = file }

  private func load() throws -> [Entry] {
    if let entries { return entries }
    do { entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file)) }
    catch let error as CocoaError where error.code == .fileReadNoSuchFile { entries = [] }
    return entries ?? []
  }

  private func flush() throws {
    guard unsaved, let entries else { return }
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONEncoder().encode(entries).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    unsaved = false
  }

  func count(for owner: String) throws -> Int {
    try load().lazy.filter { $0.userID == owner }.count
  }

  func append(_ points: [CoachPointRecord], for owner: String) throws -> Int {
    var current = try load()
    var known = Set(current.lazy.filter { $0.userID == owner }.map { $0.point.id })
    let additions = points.filter { known.insert($0.id).inserted }
    if !additions.isEmpty {
      current.append(contentsOf: additions.map { Entry(userID: owner, point: $0) })
      entries = current
      unsaved = true
    }
    try flush()
    return known.count
  }

  func nextBatch(for owner: String) throws -> [CoachPointRecord] {
    let current = try load()
    try flush()
    return current.lazy.filter { $0.userID == owner }.prefix(50).map(\.point)
  }

  func remove(for owner: String, ids: Set<UUID>? = nil) throws -> Int {
    let current = try load()
    let updated = current.filter { entry in
      entry.userID != owner || !(ids?.contains(entry.point.id) ?? true)
    }
    if updated.count != current.count { entries = updated; unsaved = true }
    try flush()
    return updated.lazy.filter { $0.userID == owner }.count
  }
}
