import Foundation

@MainActor final class PilotLog {
  static let shared = PilotLog()
  private weak var account: CoachAccountStore?
  private var uploading = false
  private let defaults = UserDefaults.standard
  private struct Step: Codable, Hashable {
    let stage, run: String
    let stamp: Int64
  }
  private func key(_ owner:String) -> String { "pilot."+CareerArchive.hash(owner) }
  func enabled(_ owner:String) -> Bool { owner != DemoProgressArchive.guest && defaults.bool(forKey:key(owner)) }
  func set(_ owner:String,_ value:Bool) {
    defaults.set(value,forKey:key(owner))
    if !value { defaults.removeObject(forKey:key(owner)+".queue") }
  }
  func connect(_ account:CoachAccountStore) {
    self.account = account
    Task { await flush() }
  }
  private func pending(_ owner:String) -> [Step] {
    guard let data = defaults.data(forKey:key(owner)+".queue"),
      let values = try? JSONDecoder().decode([Step].self,from:data) else { return [] }
    let cutoff = Int64(Date.now.timeIntervalSince1970*1000) - 89*86_400_000
    return values.filter { $0.stamp > cutoff }
  }
  private func save(_ owner:String,_ values:[Step]) {
    defaults.set(try? JSONEncoder().encode(values.suffix(200)),forKey:key(owner)+".queue")
  }
  func record(_ stage:String,_ run:UUID = UUID(),owner:String? = nil) {
    guard let id = account?.identity?.userID, owner == nil || owner == id, enabled(id) else { return }
    var steps = pending(id)
    if steps.contains(where:{ $0.run == run.uuidString && $0.stage == stage }) { return }
    steps.append(Step(stage:stage,run:run.uuidString,stamp:Int64(Date.now.timeIntervalSince1970*1000)))
    save(id,steps)
    Task { await flush() }
  }
  func changed(_ owner:String,_ old:ProTourSeason?,_ next:ProTourSeason) {
    func note(_ stage:String) { record(stage,next.id,owner:owner) }
    if old?.id != next.id { note(next.format == .full ? "fullTour" : next.express ? "express" : "pilot"); return }
    if old?.receipts.count != next.receipts.count {
      let additions = next.receipts.dropFirst(old?.receipts.count ?? 0)
      if additions.contains(where:{ $0.finish == "Withdrew" }) { note("abandon") }
      if !next.complete && additions.contains(where:{ $0.finish.hasSuffix(" loss") }) { note("loss") }
    }
    if old?.active == nil && next.active != nil && next.receipts.contains(where:{ $0.finish.hasSuffix(" loss") }) {
      note("continued")
    }
  }
  func flush() async {
    guard let account, let id = account.identity?.userID, enabled(id), !uploading else { return }
    uploading = true; defer { uploading = false }
    struct Upload: Encodable { let steps:[Step] }
    struct Response: Decodable { let ok:Bool }
    while account.owner == id && enabled(id) {
      let batch = Array(pending(id).prefix(50))
      guard !batch.isEmpty else { return }
      do {
        let result:Response = try await account.request("me/pilot",method:"POST",body:JSONEncoder().encode(Upload(steps:batch)),authenticated:true)
        guard result.ok, enabled(id) else { return }
        save(id,pending(id).filter { !batch.contains($0) })
      } catch { return }
    }
  }
}
