import XCTest
@testable import TennisCore

final class CoachPointQueueTests: XCTestCase {
  private func points(_ count: Int) -> [CoachPointRecord] {
    let session = UUID()
    return (0..<count).map { i in
      CoachPointRecord(id: UUID(), sessionID: session, pointIndex: i, gameIndex: i / 6,
        winner: i % 2, format: "Tiebreak", events: [], gameCompleted: false, setCompleted: false)
    }
  }
  func testLegacyLogKeepsOrderAcrossUploadRetryAndAccountChange() async throws {
    struct OldEntry: Encodable { let userID: String; let point: CoachPointRecord }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let original = points(52)
    try JSONEncoder().encode(original.map { OldEntry(userID: "A", point: $0) }).write(to: file)
    let queue = CoachPointQueue(file: file)
    let appended = try await queue.append([original[0]], for: "A")
    XCTAssertEqual(appended, 52)
    _ = try await queue.append([original[0]], for: "B")
    let batch = try await queue.nextBatch(for: "A")
    XCTAssertEqual(batch.map(\.id), Array(original.prefix(50)).map(\.id))
    _ = try await queue.remove(for: "A", ids: Set(batch.map(\.id)))
    let reopened = CoachPointQueue(file: file)
    let remaining = try await reopened.nextBatch(for: "A")
    XCTAssertEqual(remaining.map(\.id), original.suffix(2).map(\.id))
    let other = try await reopened.nextBatch(for: "B")
    XCTAssertEqual(other.map(\.id), [original[0].id])
  }

  func testConcurrentEnqueuesRetainEveryUniquePoint() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let queue = CoachPointQueue(file: file)
    let records = points(320)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in stride(from: 0, to: records.count, by: 32) {
        let overlapping = Array(records[max(0,index-4)..<min(records.count,index+32)])
        group.addTask { _ = try await queue.append(overlapping, for: "A") }
      }
      try await group.waitForAll()
    }
    let reopened = CoachPointQueue(file: file)
    let stored = try await reopened.count(for: "A")
    XCTAssertEqual(stored, records.count)
  }
}
