import SwiftUI

struct ClubNightHub: Decodable {
  struct Champion: Decodable, Identifiable {
    let code, title: String
    let player: String?
    let completed: Double
    var id: String { code }
  }
  struct Report: Decodable, Identifiable {
    let id, author, message: String
  }
  struct Night: Decodable, Identifiable {
    struct Row: Decodable, Identifiable {
      let id: String
      let wins, played, points, difference: Int
    }
    struct Fixture: Decodable, Identifiable {
      let slot: Int
      let a, b: String
      let surface, proposer: String?
      let starts: Double?
      let accepted: Int?
      let score: [Int]?
      let code: String?
      var id: Int { slot }
    }
    let id, surface: String
    let host: String?
    let created: Double
    let table: [Row]
    let four,tied: Bool?
    let votes: [String]?
    let leaders: [String]
    let fixtures: [Fixture]
    var series: Bool { table.count == 2 }
  }
  let starts: Double?
  let remind: Bool
  let available: [String]
  let nights: [Night]
  let champions: [Champion]
  let reports: [Report]
}

struct ClubNightsView: View {
  private let opponent: String?
  init(detail:ClubDetails,opponent:String? = nil,surface:String = "hard") {
    self.detail = detail
    self.opponent = opponent
    _surface = State(initialValue:surface)
  }
  let detail: ClubDetails
  @EnvironmentObject private var account: CoachAccountStore
  @EnvironmentObject private var clubs: ClubStore
  @State private var hub: ClubNightHub?
  @State private var selected = Set<String>()
  @State private var start = Date.now.addingTimeInterval(86400)
  @State private var surface = "hard"
  @State private var request = UUID()
  @State private var busy = false
  @State private var error: String?
  @State private var draw: String?
  @State private var tournament = false
  @State private var tournamentError: String?
  @State private var nextCourt: String?
  @State private var closeID: String?
  @State private var refreshID = UUID()
  @State private var expanded: String?
  @State private var fixtureDate = Date.now.addingTimeInterval(3600)
  private var me: String { account.identity?.userID ?? "" }
  private var id: String { detail.club.id }
  private var path: String { "clubs/" + id + "/nights" }
  private func name(_ key: String) -> String {
    detail.members.first { $0.id == key }?.name ?? "Former member"
  }
  private func date(_ ms: Double) -> String {
    Date(timeIntervalSince1970:ms/1000).formatted(date:.abbreviated,time:.shortened)
  }

  var body: some View {
    CourtMenu(.list) {
      if let error {
        Text(error).foregroundStyle(.red)
        Button("Refresh") { Task { await load() } }
      }
      if let hub {
        if !hub.nights.isEmpty {
          Section("Your club nights") {
            ForEach(hub.nights) { night in
              DisclosureGroup(isExpanded:Binding(get:{ expanded == night.id },set:{ expanded = $0 ? night.id : nil })) {
                standings(night)
              } label: {
                VStack(alignment:.leading,spacing:4) {
                  Label(night.four == true ? "Four Courts" : night.series ? "Best of three" : "\(night.table.count)-player rotation",
                        systemImage:night.leaders.isEmpty ? "tennis.racket" : "rosette")
                  Text(night.table.map { name($0.id) }.joined(separator:" · ")).font(.subheadline)
                  Text(date(night.created) + " · " + night.surface.capitalized).font(.caption).foregroundStyle(.secondary)
                }
              }
            }
          }
        }
        weekly(hub)
        setup(hub)
        Section("Club Champions") {
          ForEach(hub.champions) { win in
            Label {
              Text(win.player.map(name) ?? "Deleted player").font(.headline)
              Text(win.title + " · " + date(win.completed)).font(.caption)
            } icon: { Image(systemName:"trophy.fill") }
          }
          Text("An all-human singles tournament needs at least four players and a played final. Series and doubles have their own records.")
            .font(.footnote).foregroundStyle(.secondary)
        }
      } else if error == nil { ProgressView("Loading club nights…") }
    }
    .disabled(busy)
    .navigationTitle("Club Nights")
    .task(id:account.owner) {
      selected = Set([me,opponent].compactMap { $0 })
      while !Task.isCancelled {
        if !busy && draw == nil && !tournament { await load() }
        do { try await Task.sleep(for:.seconds(15)) } catch { return }
      }
    }
    .refreshable { await load() }
    .confirmationDialog("Close this club night? Completed matches stay in club history.",
      isPresented:Binding(get:{ closeID != nil },set:{ if !$0 { closeID = nil } }),presenting:closeID) { key in
      Button("Close event",role:.destructive) { send(["action":"close","id":key]) }
    }
    .sheet(isPresented:$tournament,onDismiss:{ draw = nextCourt; nextCourt = nil }) {
      NavigationStack {
        ClubTournamentForm(error:$tournamentError,familySize:selected.count,suggestedSurface:surface) { fields in
          do {
            var body = fields
            body["requestID"] = request.uuidString
            body["invited"] = selected.filter { $0 != me }.sorted()
            let cup: QuickCup = try await account.clubWrite("clubs/\(id)/draw",body)
            request = UUID()
            nextCourt = cup.code
            tournament = false
          } catch { tournamentError = error.localizedDescription }
        }
      }
    }
    .sheet(isPresented:Binding(get:{ draw != nil },set:{ if !$0 { draw = nil } }),onDismiss:{
      Task { await load(); try? await clubs.refresh(account) }
    }) {
      if let draw { ClubCupSheet(code:draw) }
    }
  }

  @ViewBuilder private func weekly(_ hub: ClubNightHub) -> some View {
    Section("Weekly meetup") {
      if let starts = hub.starts {
        let attending = hub.available.contains(me)
        Text(date(starts)).font(.headline)
        Text(hub.available.isEmpty ? "No replies yet" : hub.available.map(name).joined(separator:", "))
          .font(.subheadline)
        Button(attending ? "I can’t make it" : "I’m available") {
          send(["action":"rsvp","starts":Int64(starts),"available":!attending])
        }
        if attending {
          Toggle("Remind me in My Clubs 30 minutes before",isOn:Binding(get:{ hub.remind },set:{
            send(["action":"rsvp","starts":Int64(starts),"available":true,"remind":$0])
          }))
        }
      } else { Text("No meetup scheduled").foregroundStyle(.secondary) }
      if detail.club.adminID == me {
        DisclosureGroup(hub.starts == nil ? "Set weekly time" : "Change weekly time") {
          DatePicker("Next meetup",selection:$start,in:Date.now...Date.now.addingTimeInterval(604800))
          Text("Repeats every seven days at the same UTC time. Shown in local time. Changes clear replies.")
            .font(.caption)
          Button("Save weekly time") { send(["action":"weekly","starts":Int64(start.timeIntervalSince1970*1000)]) }
          if hub.starts != nil {
            Button("Stop weekly meetup",role:.destructive) { send(["action":"weekly","starts":NSNull()]) }
          }
        }
      }
    }
  }

  @ViewBuilder private func setup(_ hub: ClubNightHub) -> some View {
    Section("Who’s playing? · \(selected.count) of 8") {
      if !hub.available.isEmpty {
        Button("Use available players") { selected = Set(([me] + hub.available.filter { $0 != me }).prefix(8)) }
      }
      ForEach(detail.members) { person in
        Button {
          if selected.contains(person.id) { selected.remove(person.id) } else { selected.insert(person.id) }
        } label: {
          Label(person.name,systemImage:selected.contains(person.id) ? "checkmark.circle.fill" : "circle")
        }.disabled(person.id == me || (selected.count == 8 && !selected.contains(person.id)))
      }
      if selected.count > 1 {
        Picker("Court",selection:$surface) {
          Text("Hard").tag("hard")
          Text("Clay").tag("clay")
          Text("Grass").tag("grass")
        }.pickerStyle(.segmented)
        if selected.count >= 4 {
          Button(selected.count == 4 ? "Family Cup · Round robin" : "Eight-seat tournament") {
            tournamentError = nil
            tournament = true
          }
          Text("Selected players get a My Clubs invitation and join individually. AI fills open spots when the host starts.")
            .font(.caption).foregroundStyle(.secondary)
          if selected.count == 4 {
            CourtMenuLink("Doubles · Confirm partners") {
              ClubDoublesView(clubID:id,members:detail.members)
            }
          }
        }
        if selected.count == 2 {
          Button("Start Four Courts") {
            send(["action":"create","players":selected.sorted(),"id":request.uuidString,"surface":surface,"four":true])
          }
          Text("Hard, clay, grass and hard. At 2–2 both players can agree to a decider on your selected surface. Only played matches affect H2H.").font(.caption)
        }
        Button(selected.count == 2 ? "Start best of three" : "Start human rotation") {
          send(["action":"create","players":selected.sorted(),"id":request.uuidString,"surface":surface])
        }.accessibilityIdentifier("createClubNight")
        Text(selected.count == 2 ? "First to two wins. Come back another day for the next match. Each played match counts once toward H2H." :
          "Everyone plays every other selected member once. Ties go to point difference, then points won. Remaining ties share first.")
          .font(.footnote).foregroundStyle(.secondary)
      } else { Text("Select at least one other member.").font(.footnote) }
    }
  }

  @ViewBuilder private func standings(_ night: ClubNightHub.Night) -> some View {
    if night.tied == true && night.fixtures.count == 4 {
      Label("Draw · 2–2",systemImage:"equal.circle")
      if night.table.contains(where:{ $0.id == me }), !(night.votes ?? []).contains(me) {
        Button("Agree to a decider") { send(["action":"vote","id":night.id]) }
      } else if night.votes?.count == 1 { Text("Waiting for the other player") }
    }
    if !night.leaders.isEmpty {
      Label(night.leaders.map(name).joined(separator:" & ") + (night.series ? " · Series winner" : " · First place"),systemImage:"rosette")
        .font(.headline)
    }
    ForEach(night.table) { row in
      LabeledContent(name(row.id),value:"\(row.wins) W · \(row.difference > 0 ? "+" : "")\(row.difference) diff · \(row.points) pts")
        .font(.caption)
    }
    ForEach(night.fixtures) { game in
      let title = (game.surface ?? night.surface).capitalized + " · " + name(game.a) + " vs " + name(game.b)
      if let score = game.score {
        CourtMenuLink { ClubRivalry(clubID:id,left:game.a,right:game.b) } label: {
          LabeledContent(title,value:score.map(String.init).joined(separator:"–"))
        }
      } else if me == game.a || me == game.b {
        if game.code == nil {
          if let ms = game.starts {
            Text((game.accepted == 1 ? "Confirmed · " : "Proposed · ") + date(ms)).font(.subheadline)
            if game.proposer != me && game.accepted != 1 {
              Button("Accept time") { send(["action":"confirm","id":night.id,"slot":game.slot,"starts":Int64(ms)]) }
            }
            Button("Clear time") { send(["action":"unschedule","id":night.id,"slot":game.slot,"starts":Int64(ms)]) }
          }
          DisclosureGroup(game.starts == nil ? "Schedule match" : "Suggest another time") {
            DatePicker("Local time",selection:$fixtureDate,in:Date.now...Date.now.addingTimeInterval(2592000))
            Button("Propose") { send(["action":"plan","id":night.id,"slot":game.slot,"starts":Int64(fixtureDate.timeIntervalSince1970*1000)]) }
          }
        }
        Button((game.code == nil ? "Play · " : "Open court · ") + title) {
          send(["action":"open","id":night.id,"slot":game.slot,"avatar":AthleteModel.selected.rawValue])
        }.disabled(game.code == nil && game.starts != nil && (game.accepted != 1 || (game.starts ?? 0)/1000 > Date.now.timeIntervalSince1970+600))
      } else { Text(title + " · Pending").font(.caption) }
    }
    if night.host == me && night.leaders.isEmpty {
      Button("Close event",role:.destructive) { closeID = night.id }
    }
  }

  private func load() async {
    let token = UUID(), owner = me
    refreshID = token
    do {
      let next: ClubNightHub = try await account.request(path,authenticated:true)
      guard owner == me, token == refreshID, !Task.isCancelled else { return }
      hub = next
    } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
  }

  private func send(_ fields: [String:Any]) {
    guard !busy else { return }
    busy = true
    error = nil
    Task {
      defer { busy = false }
      do {
        struct Response: Decodable { let code: String? }
        let reply: Response = try await account.clubWrite(path,fields)
        if fields["action"] as? String == "create" {
          expanded = request.uuidString
          request = UUID()
        }
        draw = reply.code
        await load()
        try? await clubs.refresh(account)
      } catch { self.error = error.localizedDescription }
    }
  }
}

struct ClubAdminView: View {
  let detail: ClubDetails
  let changed: (Bool) -> Void
  @EnvironmentObject private var account: CoachAccountStore
  @Environment(\.dismiss) private var dismiss
  @State private var name: String
  @State private var city: String
  @State private var state: String
  @State private var country: String
  @State private var visibility: String
  @State private var confirmation = ""
  @State private var reports = [ClubNightHub.Report]()
  @State private var removing: ClubPerson?
  @State private var deleting = false
  @State private var saving = false
  @State private var busy = false
  @State private var error: String?
  private var base: String { "clubs/" + detail.club.id }
  private var valid: Bool {
    let fields = visibility == "public" ? [name,city,state,country] : [name]
    return fields.allSatisfy { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
      && [name,city,state,country].allSatisfy { $0.unicodeScalars.count <= 60 }
  }

  init(detail: ClubDetails, changed: @escaping (Bool) -> Void) {
    self.detail = detail
    self.changed = changed
    let club = detail.club
    _name = State(initialValue:club.name)
    _city = State(initialValue:club.city)
    _state = State(initialValue:club.state)
    _country = State(initialValue:club.country)
    _visibility = State(initialValue:club.visibility)
  }

  var body: some View {
    NavigationStack {
      CourtMenu(.form) {
        Section("Club details") {
          TextField("Club name",text:$name)
          Picker("Visibility",selection:$visibility) {
            Text("Private").tag("private")
            Text("Public").tag("public")
          }.pickerStyle(.segmented)
          TextField("City",text:$city)
          TextField("State or region",text:$state)
          TextField("Country",text:$country)
          Text(visibility == "public" ? "Public search shows your club’s name and location. All fields are required." :
            "Only invited players can join. Location is optional. Switching to private clears pending join requests.")
            .font(.caption).foregroundStyle(.secondary)
          Button("Save changes") { saving = true }.disabled(!valid).accessibilityIdentifier("saveClubSettings")
        }
        if !reports.isEmpty {
          Section("Reported cheers") {
            ForEach(reports) { report in
              Text(detail.members.first { $0.id == report.author }?.name ?? "Former member").font(.headline)
              Text(report.message)
              Button("Mark reviewed") { submit("nights",["action":"dismiss","id":report.id]) }
            }
          }
        }
        Section("Members") {
          ForEach(detail.members.filter { $0.id != detail.club.adminID }) { member in
            Button("Remove " + member.name,role:.destructive) { removing = member }
          }
          Text("Removing a player ends their club access and cancels their plans. Completed scores stay in club history.").font(.caption)
        }
        Section("Delete club") {
          Text("This permanently deletes club membership, invitations, plans, club history and awards for everyone. Type “\(detail.club.name)” to continue.")
          TextField("Current club name",text:$confirmation).autocorrectionDisabled().textInputAutocapitalization(.never)
          Button("Delete club",role:.destructive) { deleting = true }
            .disabled(confirmation != detail.club.name).accessibilityIdentifier("deleteClub")
        }
      }
      .disabled(busy)
      .navigationTitle("Manage club")
      .toolbar { Button("Close") { dismiss() } }
      .confirmationDialog("Save these club details?",isPresented:$saving,titleVisibility:.visible) {
        Button("Save changes") { submit("edit",["name":name,"city":city,"state":state,"country":country,"visibility":visibility]) }
      } message: { Text(visibility == "public" ? "Anyone will be able to find this club and request to join." : "The club will be invitation-only.") }
      .confirmationDialog("Remove this member?",isPresented:Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }),
                          titleVisibility:.visible,presenting:removing) { member in
        Button("Remove " + member.name,role:.destructive) { submit("remove",["player":member.id]) }
      }
      .confirmationDialog("Permanently delete \(detail.club.name) for everyone?",isPresented:$deleting,titleVisibility:.visible) {
        Button("Delete permanently",role:.destructive) { submit("delete",["confirm":confirmation]) }
      }
      .alert("Club management",isPresented:Binding(get:{ error != nil },set:{ if !$0 { error = nil } })) {
        Button("OK") { error = nil }
      } message: { Text(error ?? "") }
      .task {
        do {
          let result: ClubNightHub = try await account.request(base+"/nights",authenticated:true)
          reports = result.reports
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
      }
    }
  }

  private func submit(_ action: String, _ body: [String:Any]) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        struct Ack: Decodable { let ok: Bool }
        let _: Ack = try await account.clubWrite(base+"/"+action,body)
        if action == "nights" { reports.removeAll { $0.id == body["id"] as? String }; return }
        changed(action == "delete")
      } catch { self.error = error.localizedDescription }
    }
  }
}
