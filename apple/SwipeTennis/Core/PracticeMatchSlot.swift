import Foundation
import Combine

/// A gameplay autosave and a later explicit save or deletion must reach disk
/// in that order. Leaving the court waits for the last committed checkpoint.
@MainActor final class MatchSaveFile {
  private let url: URL
  private let writer = DispatchQueue(label: "com.swipetennis.match-save", qos: .utility)
  private var revision = 0
  init(_ url: URL) { self.url = url }

  private func perform(onBackgroundFailure: ((Error) -> Void)?, _ work: @escaping @Sendable () throws -> Void) throws {
    revision += 1
    guard let onBackgroundFailure else { return try writer.sync(execute: work) }
    let requested = revision
    writer.async { [weak self] in
      do { try work() }
      catch {
        Task { @MainActor [weak self] in
          if self?.revision == requested { onBackgroundFailure(error) }
        }
      }
    }
  }

  func save<T: Encodable>(_ value: T, onBackgroundFailure: ((Error) -> Void)? = nil) throws {
    let file = url
    try perform(onBackgroundFailure: onBackgroundFailure) {
      let data = try JSONEncoder().encode(value)
      try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
  }

  func remove() throws {
    let file = url
    try perform(onBackgroundFailure: nil) {
      do { try FileManager.default.removeItem(at: file) }
      catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }
  }
}

/// One on-device slot shared by the court screens. Only the owning account can resume it.
struct SavedPracticeMatch: Codable, Identifiable {
  let owner: String
  let engine: PracticeEngine
  static func quickPlay(owner: String, name: String, preferences: PracticeSettings,
                        difficulty: Difficulty = .easy, player: AthleteModel = .selected,
                        opponent: AthleteModel? = nil, profile: AvatarBotProfile? = nil,
                        playerRating: STRating? = nil) -> Self {
    let rival = profile?.avatar ?? opponent ?? AthleteModel.roster(localSide: 0, selected: player)[1]
    var settings = PracticeSettings(difficulty: difficulty, style: rival.playStyle.baseStyle,
                                    surface: preferences.surface, allCourtTraining: false, scoring: .tiebreak,
                                    playerName: name, opponentName: opponent?.displayName ?? "")
    settings.opponentSpecialty = rival.playStyle
    settings.avatarBot = opponent
    if let profile {
      profile.apply(to: &settings)
      if let playerRating, !playerRating.tentative { settings.avatarMatchPlayerSTR = playerRating.points }
    }
    settings.venue = preferences.matchVenue
    var engine = PracticeEngine(settings: settings)
    engine.playerModels = [player, rival]
    return Self(owner: owner, engine: engine)
  }

  var id: UUID { engine.coach.sessionID }
}

@MainActor final class PracticeMatchSlot: ObservableObject {
  @Published private(set) var saved: SavedPracticeMatch?
  @Published private(set) var loadError: String?
  private let storage: MatchSaveFile

  init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("SwipeTennis/practice-match.json")) {
    storage = MatchSaveFile(file)
    do {
      let data = try Data(contentsOf: file)
      saved = try JSONDecoder().decode(SavedPracticeMatch.self, from: data)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      // First launch, or the previous match finished.
    } catch {
      loadError = "Your saved match could not be opened. Starting a new match will replace it."
    }
  }

  func match(for owner: String?, displayName: String? = nil) -> SavedPracticeMatch? {
    guard let owner, let saved, saved.owner == owner else { return nil }
    guard let displayName, saved.engine.settings.playerName != displayName else { return saved }
    var engine = saved.engine
    engine.settings.playerName = displayName
    return SavedPracticeMatch(owner: owner, engine: engine)
  }

  func save(_ engine: PracticeEngine, owner: String, onBackgroundFailure: ((Error) -> Void)? = nil) throws {
    guard !engine.settings.isCareer, engine.phase != .finished, engine.demo == nil,
          engine.phase != .ready || engine.openingToss != nil else { return }
    let match = SavedPracticeMatch(owner: owner, engine: engine)
    try storage.save(match,onBackgroundFailure:onBackgroundFailure)
    saved = match
    loadError = nil
  }

  func discard(_ id: UUID, owner: String) throws {
    guard match(for: owner)?.id == id else { return }
    try storage.remove()
    saved = nil
  }
}
