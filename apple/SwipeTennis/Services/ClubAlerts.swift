import SwiftUI
import UserNotifications

private struct ClubAlert: Codable, Identifiable {
  let id: Int
  let clubID, clubName, code, title, kind, matchID: String
  let name0, name1: String?
  var live: Bool { kind == "live" }
  var message: String {
    if kind == "challenge" { return "You have a new singles challenge." }
    if live { return (name0 ?? "Player") + " vs " + (name1 ?? "Player") + " is live." }
    return title + (kind == "started" ? " starts now." : " is open.")
  }
  var action: String { kind == "challenge" ? "View challenge" : live ? "Watch & cheer" : "View tournament" }
}

@MainActor final class ClubAlertDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  private var deviceToken: String?
  private var registered: String?
  private var tapped: (String,[ClubAlert])?
  private var monitorID = UUID()
  private var openTapped: (() -> Void)?
  private weak var banner: UIView?
  private struct Feed: Decodable { let cursor: Int; let events: [ClubAlert] }
  private struct Ack: Decodable { let ok: Bool }

  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.setNotificationCategories(Set([("CLUB_MATCH","Watch & cheer"),("CLUB_DRAW","View tournament")].map {
      UNNotificationCategory(identifier:$0.0,actions:[UNNotificationAction(identifier:$0.0,title:$0.1,options:.foreground)],intentIdentifiers:[])
    }))
    Task {
      let settings = await center.notificationSettings()
      if settings.authorizationStatus == .authorized { application.registerForRemoteNotifications() }
    }
    return true
  }

  static func requestDelivery() async {
    if (try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])) == true {
      UIApplication.shared.registerForRemoteNotifications()
    }
  }

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
    deviceToken = token.map { String(format:"%02x",$0) }.joined()
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [] }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    let info = response.notification.request.content.userInfo
    guard let owner = info["owner"] as? String, let payload = info["events"] as? [[String:Any]],
          let data = try? JSONSerialization.data(withJSONObject:payload),
          let events = try? JSONDecoder().decode([ClubAlert].self,from:data), !events.isEmpty else { return }
    tapped = (owner,events)
    openTapped?()
  }

  private var presenter: UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
    var controller = scene?.keyWindow?.rootViewController
    while let next = controller?.presentedViewController { controller = next }
    return controller
  }

  func monitor(owner: String, account: CoachAccountStore, store: AppStore) async {
    let run = UUID()
    monitorID = run
    let key = "clubAlertCursor." + owner
    var cursor = UserDefaults.standard.object(forKey:key) as? Int
    let open: ([ClubAlert]) -> Void = { [weak self] events in
      guard let self, account.identity?.userID == owner, let controller = self.presenter else { return }
      self.banner?.removeFromSuperview()
      let view = ClubAlertDestination(events:events)
        .environmentObject(account).environmentObject(store).environmentObject(CupStore())
      controller.present(UIHostingController(rootView:view),animated:true)
    }
    openTapped = { [weak self] in
      guard let self, let (recipient,events) = self.tapped, self.presenter != nil else { return }
      self.tapped = nil
      if recipient == owner { open(events) }
    }
    defer { if monitorID == run { banner?.removeFromSuperview(); openTapped = nil } }
    while !Task.isCancelled && account.identity?.userID == owner {
      openTapped?()
      if let token = deviceToken, registered != account.identity?.token.appending(token) {
        let result: Ack? = try? await account.clubWrite("club-alert-device",["token":token])
        if result?.ok == true { registered = account.identity?.token.appending(token) }
      }
      let path = "club-alerts" + (cursor.map { "?after=" + String($0) } ?? "")
      if let feed: Feed = try? await account.request(path,authenticated:true), !Task.isCancelled, account.identity?.userID == owner {
        var pending = feed.events
        while let first = pending.first, !Task.isCancelled {
          let group = first.live ? pending.filter { $0.live && $0.clubID == first.clubID } : [first]
          let ids = Set(group.map(\.id))
          pending.removeAll { ids.contains($0.id) }
          show(group,open:open)
          if !pending.isEmpty { try? await Task.sleep(for:.seconds(6)) }
        }
        if !Task.isCancelled {
          cursor = feed.cursor
          UserDefaults.standard.set(feed.cursor,forKey:key)
        }
      }
      do { try await Task.sleep(for:.seconds(12)) } catch { return }
    }
  }

  private func show(_ events: [ClubAlert], open: @escaping ([ClubAlert]) -> Void) {
    guard let first = events.first, let view = presenter?.view else { return }
    banner?.removeFromSuperview()
    let button = UIButton(type:.system)
    var style = UIButton.Configuration.filled()
    style.title = first.clubName + " · " + first.action
    style.subtitle = events.count == 1 ? first.message : "\(events.count) matches are live."
    style.image = UIImage(systemName:first.live ? "play.rectangle" : "trophy")
    style.imagePadding = 10
    style.cornerStyle = .large
    button.configuration = style
    button.addAction(UIAction { _ in open(events) },for:.touchUpInside)
    view.addSubview(button)
    button.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      button.leadingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.leadingAnchor,constant:12),
      button.trailingAnchor.constraint(equalTo:view.safeAreaLayoutGuide.trailingAnchor,constant:-12),
      button.topAnchor.constraint(equalTo:view.safeAreaLayoutGuide.topAnchor,constant:6)
    ])
    banner = button
    Task { [weak button] in try? await Task.sleep(for:.seconds(6)); button?.removeFromSuperview() }
  }
}

private struct ClubAlertDestination: View {
  let events: [ClubAlert]
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.dismiss) private var dismiss
  @State private var selected: ClubAlert?
  @State private var court: CupCourt?
  @State private var error: String?
  var body: some View {
    Group {
      if let court {
        ClubSpectatorView(cup:court.cup,match:court.match,identity:court.identity,onCup:{ _ in })
      } else if let target = selected ?? (events.count == 1 ? events.first : nil), !target.live {
        ClubCupSheet(code:target.code,autoJoin:false)
      } else {
        NavigationStack {
          Group {
            if let error { Text(error).padding() }
            else if selected != nil || events.count == 1 { ProgressView("Opening live court…") }
            else { List(events) { event in Button(event.message) { selected = event } } }
          }
          .navigationTitle(events.count == 1 ? "Watch & cheer" : "Live now")
          .toolbar { Button("Close") { dismiss() } }
        }
      }
    }
    .task(id:selected?.id) {
      guard let event = selected ?? (events.count == 1 ? events.first : nil), event.live, let identity = account.identity else { return }
      do {
        let cup: QuickCup = try await account.request("cups/"+event.code,authenticated:true)
        guard cup.clubID == event.clubID, cup.status == "playing",
              let match = cup.matches.first(where:{ $0.id == event.matchID && $0.status == "live" }) else {
          error = "This match is no longer live."
          return
        }
        court = CupCourt(cup:cup,match:match,identity:identity,watching:true)
      } catch { self.error = error.localizedDescription }
    }
  }
}
