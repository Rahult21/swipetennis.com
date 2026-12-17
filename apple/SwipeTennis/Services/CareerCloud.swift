import SwiftUI

@MainActor final class CareerCloud: ObservableObject {
  struct Remote: Decodable {
    let revision, payload, checksum: String
    let updated: Double
  }
  struct Read: Decodable { let save: Remote? }
  struct Receipt: Decodable { let revision: String }
  struct Removal: Decodable { let removed: Bool }
  private let path = "me/career-backup"
  private let defaults = UserDefaults.standard
  @Published private(set) var busy = false
  @Published var message: String?
  private var active = ""
  func key(_ owner:String) -> String { "career.cloud."+CareerArchive.hash(owner) }
  func enabled(_ owner:String) -> Bool { defaults.bool(forKey:key(owner)+".auto") }
  func enable(_ owner:String,_ value:Bool) { defaults.set(value,forKey:key(owner)+".auto") }
  func clear(_ owner:String) {
    for suffix in [".auto",".base"] { defaults.removeObject(forKey:key(owner)+suffix) }
    message = nil
  }
  func select(_ owner:String) { active = owner; message = nil }
  private func remember(_ owner:String, _ revision:String, _ device:SoloCareer) {
    defaults.set(["revision":revision,"local":device.checkpointID?.uuidString ?? "legacy"],forKey:key(owner)+".base")
  }
  func read(_ account:CoachAccountStore) async throws -> Remote? {
    let response:Read = try await account.request(path,authenticated:true)
    return response.save
  }
  func automatic(_ account:CoachAccountStore,_ store:SoloCareerStore) async {
    let owner = account.owner
    guard enabled(owner), account.isSignedIn else { return }
    do { try await Task.sleep(for:.seconds(3)) } catch { return }
    guard account.owner == owner, enabled(owner), !busy, let local = store.snapshot(owner) else { return }
    let base = defaults.dictionary(forKey:key(owner)+".base") as? [String:String]
    guard base?["local"] != (local.checkpointID?.uuidString ?? "legacy") else { return }
    do { try await update(.upload,owner,account,store,local,base?["revision"] ?? "",automatic:true) }
    catch { if active == owner { message = "Backup paused. " + error.localizedDescription } }
  }
  enum Action: String, Identifiable {
    case upload = "Use this iPhone for backup", restore = "Restore from account"
    case undo = "Recover previous device save", delete = "Delete account backup"
    var id:String { rawValue }
  }
  func update(_ action:Action,_ owner:String,_ account:CoachAccountStore,_ store:SoloCareerStore,
              _ local:SoloCareer?,_ revision:String,automatic:Bool = false) async throws {
    guard !busy, owner == account.owner, account.isSignedIn, store.loadError == nil else { throw CareerArchive.Failure.stale }
    busy = true
    defer { busy = false }
    func check() throws {
      guard account.owner == owner, (store.snapshot(owner) == nil) == (local == nil),
        store.snapshot(owner)?.checkpointID == local?.checkpointID, !automatic || enabled(owner)
        else { throw CareerArchive.Failure.stale }
    }
    try check()
    switch action {
    case .upload:
      guard let local else { throw CareerArchive.Failure.stale }
      let payload = try await Task.detached(priority:.utility) { try CareerArchive.pack(local,owner:owner) }.value
      try check()
      let response:Receipt = try await account.clubWrite(path,["expected":revision,"payload":payload,"checksum":CareerArchive.hash(payload)])
      guard account.owner == owner else { return }
      remember(owner,response.revision,local)
    case .restore:
      guard let latest = try await read(account), latest.revision == revision else { throw CareerArchive.Failure.stale }
      let copy = try await Task.detached { try CareerArchive.unpack(latest.payload,checksum:latest.checksum,owner:owner) }.value
      try check()
      try store.restore(copy,owner:owner,replacing:local)
      remember(owner,revision,store.progress(for:owner))
    case .undo:
      guard let old = try store.recovery(owner) else { throw CareerArchive.Failure.invalid }
      enable(owner,false)
      try store.restore(old,owner:owner,replacing:local)
    case .delete:
      enable(owner,false)
      let _:Removal = try await account.clubWrite(path,["expected":revision,"remove":true])
      clear(owner)
    }
    if active == owner { message = nil }
  }
}

struct CareerBackupView: View {
  let owner:String
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var store: SoloCareerStore
  @EnvironmentObject private var cloud: CareerCloud
  @State private var source: SoloCareer?
  @State private var remote: CareerCloud.Remote?
  @State private var preview: SoloCareer?
  @State private var action: CareerCloud.Action?
  @State private var ready = false
  @State private var recovery = false
  @State private var automatic = false
  @State private var metrics = false
  @State private var error: String?
  private func summary(_ career:SoloCareer?) -> String {
    guard let career else { return "No career saved" }
    var parts = ["\(career.slamTrophies?.count ?? 0) major trophies", "\(career.pastTours?.count ?? 0) past seasons"]
    if let tour = career.tour {
      parts.append("\(tour.receipts.count)/\(tour.calendar.count) stops · #\(tour.rank) · \(tour.receipts.last?.total ?? 0) pts")
      parts.append(career.seasonLabel(tour.id))
      parts.append(tour.current?.stop.displayTitle ?? "Season complete")
      if let game = tour.active { parts.append("In progress · \(game.scoring.points[0])–\(game.scoring.points[1])") }
    }
    if career.slam != nil { parts.append("Chase the Four saved") }
    return parts.joined(separator:"\n")
  }
  var body: some View {
    CourtMenu(.list) {
      if account.owner != owner || !account.isSignedIn {
        Text("Sign in to keep a private career backup. Guest progress stays on this device until you claim it.")
      } else {
        Section("This iPhone") { Text(summary(store.snapshot(owner))) }
        Section {
          if let remote {
            Text(Date(timeIntervalSince1970:remote.updated/1000),format:.dateTime.year().month().day().hour().minute())
            Text(summary(preview))
          } else if ready { Text("No backup yet") }
          if let issue = error ?? cloud.message ?? store.loadError { Text(issue).foregroundStyle(.orange) }
          Button("Refresh") { Task { await refresh() } }
          if ready {
            if source != nil { Button(CareerCloud.Action.upload.rawValue) { action = .upload } }
            if preview != nil { Button(CareerCloud.Action.restore.rawValue) { action = .restore } }
            if remote != nil { Button(CareerCloud.Action.delete.rawValue,role:.destructive) { action = .delete } }
          }
          if recovery { Button(CareerCloud.Action.undo.rawValue) { action = .undo } }
          Toggle("Back up automatically",isOn:$automatic).onChange(of:automatic) { _,on in
            guard owner == account.owner else { return }
            cloud.enable(owner,on)
            if on { Task { await cloud.automatic(account,store) } }
          }
        } header: { Text("Account backup") } footer: {
          Text("Includes your solo draws, titles and unfinished matches. Changes on another device pause uploads until you choose a save. Restoring keeps one previous copy on this phone. Saves are never combined.")
        }.disabled(cloud.busy)
        Section {
          Toggle("Share pilot diagnostics",isOn:$metrics).onChange(of:metrics) { _,on in
            PilotLog.shared.set(owner,on)
          }
        } footer: {
          Text("Send account-linked step times and random run IDs for invitations, seasons and connection problems. No names, scores or links. Deleted hourly after 90 days. Turning this off clears unsent events.")
        }
      }
    }.navigationTitle("Career backup")
    .task { await refresh() }
    .confirmationDialog(action?.rawValue ?? "",isPresented:Binding(get:{ action != nil },set:{ if !$0 { action = nil } }),presenting:action) { choice in
      Button(choice.rawValue,role:.destructive) {
        let snapshot = source, revision = remote?.revision ?? ""
        Task {
          do {
            try await cloud.update(choice,owner,account,store,snapshot,revision)
            await refresh()
          } catch { self.error = error.localizedDescription }
        }
      }
      Button("Cancel",role:.cancel) {}
    } message: { choice in
      Text(choice == .delete ? "Remove the online copy and turn off automatic backups? Your device save stays here." :
        choice == .upload ? "Replace the account copy with this device’s entire career?" :
        "Replace the career on this phone? Your current save will be kept as a recovery copy.")
    }
  }
  private func refresh() async {
    guard owner == account.owner, account.isSignedIn else { return }
    ready = false; source = store.snapshot(owner); remote = nil; preview = nil; error = nil
    recovery = (try? store.recovery(owner)) != nil
    automatic = cloud.enabled(owner)
    metrics = PilotLog.shared.enabled(owner)
    do {
      let result = try await cloud.read(account)
      guard owner == account.owner else { return }
      remote = result
      ready = true
      if let result {
        preview = try await Task.detached { try CareerArchive.unpack(result.payload,checksum:result.checksum,owner:owner) }.value
      }
    } catch { self.error = error.localizedDescription }
  }
}
