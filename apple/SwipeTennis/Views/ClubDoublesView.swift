import SwiftUI

struct ClubDoublesEvent: Decodable, Identifiable {
  struct Team: Decodable, Identifiable {
    let id: String
    let players: [String]
    let avatars: [String?]
    let confirmed: Bool
  }
  struct Match: Decodable, Identifiable {
    let id: String
    let teams, seats: [String]
    let score: [Int]
    let winner, reason: String?
    var title: String { id == "final" ? "Final" : "Semifinal " + String(id.suffix(1)) }
  }
  let id, title, status, host: String
  let size: Int
  let teams: [Team]
  let matches: [Match]
  let champion: String?
}

struct ClubDoublesView: View {
  @EnvironmentObject private var account: CoachAccountStore
  let clubID: String
  let members: [ClubPerson]
  @State private var events = [ClubDoublesEvent]()
  @State private var selected: String?
  @State private var creating = false
  @State private var partner = ""
  @State private var title = ""
  @State private var size = 2
  @State private var requestID = UUID()
  @State private var problem: String?
  @State private var busy = false
  @State private var court: ClubDoublesEvent.Match?
  @State private var removing: ClubDoublesEvent.Team?
  @State private var conceding: ClubDoublesEvent.Match?
  private var path: String { "clubs/\(clubID)/doubles" }
  private var me: String { account.identity?.userID ?? "" }
  private var event: ClubDoublesEvent? { events.first { $0.id == selected } }
  private func name(_ id: String) -> String { members.first { $0.id == id }?.name ?? "Club member" }
  private func team(_ id: String, in e: ClubDoublesEvent) -> String {
    e.teams.first { $0.id == id }?.players.map(name).joined(separator: " & ") ?? "Team"
  }

  private var partnerships: [ClubPartnerships.Record] {
    var book = ClubPartnerships()
    for event in events {
      for game in event.matches {
        guard let winner = game.winner, let side = game.teams.firstIndex(of:winner) else { continue }
        book.add(event:event.id,match:game.id,seats:game.seats,winner:side,reason:game.reason,score:game.score)
      }
    }
    return book.records
  }

  var body: some View {
    CourtMenu(.list) {
      if let e = event {
        Button("All doubles tournaments") { selected = nil; problem = nil }
        Section("\(e.size) teams · First to 7, win by 2") {
          ForEach(e.teams) { t in
            LabeledContent(team(t.id, in: e), value: t.confirmed ? "Entered" : "Invited")
              .swipeActions {
                if e.host == me && e.status == "lobby" {
                  Button("Remove",role:.destructive) { removing = t }
                }
              }
          }
        }
        if e.status == "lobby" { registration(e) }
        ForEach(e.matches) { m in
          Section(m.title) {
            ForEach(m.teams.indices, id: \.self) { i in
              LabeledContent(team(m.teams[i], in: e), value: String(m.score[i]))
            }
            if let winner = m.winner {
              Text((m.reason == "conceded" ? "Won by concession · " : "Winner · ") + team(winner, in:e))
            }
            else if m.seats.contains(me) {
              Button("Play doubles", systemImage: "tennis.racket") { court = m }
              Button("Concede match", role: .destructive) { conceding = m }
            }
          }
        }
        if let winner = e.champion { Label("Champions · " + team(winner, in: e), systemImage: "trophy.fill") }
      } else {
        Button("Create doubles tournament", systemImage: "person.2.fill") {
          partner = ""; title = ""; requestID = UUID(); problem = nil; creating = true
        }
        Section("Partnership records") {
          ForEach(partnerships) { pair in
            LabeledContent {
              Text("\(pair.wins)–\(pair.losses)").monospacedDigit()
            } label: {
              Text(pair.id.map(name).joined(separator:" & "))
              Text("\(pair.points)–\(pair.against) points").font(.caption)
            }
          }
          Text("Played doubles only. Concessions and older matches with an unknown finish are excluded.")
            .font(.caption).foregroundStyle(.secondary)
        }
        ForEach(events) { e in
          Button { selected = e.id; partner = ""; problem = nil } label: {
            VStack(alignment: .leading) {
              Text(e.title)
              Text(e.teams.contains { !$0.confirmed && $0.players.last == me } ? "Partner invitation" :
                    "\(e.teams.filter(\.confirmed).count)/\(e.size) teams · \(e.status.capitalized)")
                .font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }
      if let problem { Text(problem).foregroundStyle(.red) }
    }
    .disabled(busy)
    .navigationTitle(event?.title ?? "Doubles tournaments")
    .sheet(isPresented: $creating) {
      NavigationStack {
        Form {
          TextField("Tournament name", text: $title)
          Picker("Teams", selection: $size) { Text("2").tag(2); Text("4").tag(4) }
          partnerPicker(excluding: [me])
          Button("Create and invite partner") {
            submit("", ["requestID": requestID.uuidString,"title":title,"size":size,"partner":partner])
          }.disabled(busy || partner.isEmpty || title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
          if let problem { Text(problem).foregroundStyle(.red) }
        }.navigationTitle("Doubles tournament")
      }
    }
    .confirmationDialog("Remove this team from the draw?", isPresented: Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }), presenting:removing) { t in
      Button("Remove team",role:.destructive) { if let event { submit("/\(event.id)/remove",["team":t.id]) } }
    }
    .confirmationDialog("Concede this match for your team?", isPresented: Binding(get:{ conceding != nil },set:{ if !$0 { conceding = nil } }), presenting:conceding) { m in
      Button("Concede",role:.destructive) { if let event { submit("/\(event.id)/concede/\(m.id)",[:]) } }
    }
    .fullScreenCover(item:$court, onDismiss:{ Task { await refresh() } }) { m in
      if let e = event, let identity = account.identity {
        ClubDoublesCourt(path:path+"/\(e.id)/court/\(m.id)", identity:identity, event:e, match:m, names:m.seats.map(name))
      }
    }
    .refreshable { await refresh() }
    .task {
      while !Task.isCancelled {
        if !busy && !creating && court == nil { await refresh() }
        do { try await Task.sleep(for:.seconds(3)) } catch { return }
      }
    }
  }

  private func partnerPicker(excluding taken: Set<String>) -> some View {
    Picker("Partner", selection:$partner) {
      Text("Choose a club member").tag("")
      ForEach(members.filter { !taken.contains($0.id) }) { Text($0.name).tag($0.id) }
    }
  }
  @ViewBuilder private func registration(_ e: ClubDoublesEvent) -> some View {
    if let current = e.teams.first(where:{ $0.players.contains(me) }) {
      Section("Your team") {
        if !current.confirmed && current.players.last == me {
          Button("Accept partner invitation") { submit("/\(e.id)/confirm",[:]) }
        }
        if current.players.first == me {
          DisclosureGroup("Change partner") {
            let taken = Set(e.teams.flatMap(\.players))
            partnerPicker(excluding:taken)
            Button("Send a new partner invitation") {
              submit("/\(e.id)/swap",["partner":partner,"previous":current.players.last ?? ""])
            }.disabled(busy || partner.isEmpty || taken.contains(partner))
            Text("Your original partner is released and the new partner must confirm.").font(.caption)
          }
        }
        Button(current.confirmed ? "Withdraw team" : "Cancel invitation",role:.destructive) {
          submit("/\(e.id)/withdraw",[:])
        }
      }
    } else if e.teams.count < e.size {
      Section("Enter as a team") {
        partnerPicker(excluding:Set(e.teams.flatMap(\.players)+[me]))
        Button("Invite partner") { submit("/\(e.id)/enter",["partner":partner]) }.disabled(partner.isEmpty)
      }
    }
    if e.host == me {
      Button("Start doubles draw") { submit("/\(e.id)/start",[:]) }
        .disabled(e.teams.filter(\.confirmed).count != e.size)
    }
  }
  private func refresh() async {
    do {
      let next: [ClubDoublesEvent] = try await account.request(path,authenticated:true)
      guard !Task.isCancelled, !busy else { return }
      events = next
    } catch { if !Task.isCancelled { problem = error.localizedDescription } }
  }
  private func submit(_ suffix:String,_ fields:[String:Any]) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        var body = fields
        body["avatar"] = AthleteModel.selected.rawValue
        let e: ClubDoublesEvent = try await account.clubWrite(path+suffix,body)
        events.removeAll { $0.id == e.id }; events.insert(e,at:0)
        selected = e.id; partner = ""; creating = false; problem = nil
      } catch { problem = error.localizedDescription }
    }
  }
}

@MainActor private final class ClubDoublesConnection: ObservableObject {
  struct Packet: Decodable {
    let frame: ClubDoublesFrame?
    let score: [Int]?
    let connected: Int?
    let epoch: String?
    let event: ClubDoublesEvent?
  }
  @Published var packet: Packet?
  @Published var failure: String?
  private var socket: URLSessionWebSocketTask?
  private var heartbeat: Task<Void,Never>?
  func run(path: String, identity: CoachIdentity) async {
    guard let base = CupAPI.url, var parts = URLComponents(url:base.appendingPathComponent(path),resolvingAgainstBaseURL:true) else { return }
    parts.scheme = base.scheme == "http" ? "ws" : "wss"
    guard let url = parts.url else { return }
    var req = URLRequest(url:url)
    req.setValue("Bearer "+identity.token,forHTTPHeaderField:"Authorization")
    let ws = URLSession.shared.webSocketTask(with:req)
    socket = ws; failure = nil; packet = nil
    ws.resume()
    heartbeat = Task {
      while !Task.isCancelled {
        do { try await ws.send(.string("{\"kind\":\"poll\"}")); try await Task.sleep(for:.milliseconds(80)) }
        catch { return }
      }
    }
    do {
      while !Task.isCancelled {
        let message = try await ws.receive()
        let data: Data
        switch message { case .string(let s): data = Data(s.utf8); case .data(let d): data = d; @unknown default: continue }
        let next = try JSONDecoder().decode(Packet.self,from:data)
        packet = next
        if next.event != nil { break }
      }
    } catch { if !Task.isCancelled && socket === ws { failure = "Court disconnected. Rejoin to resume the score." } }
    if socket === ws { close() }
  }
  func send(kind:String,x:Double,y:Double,lob:Bool) {
    guard let ws = socket, let packet, packet.connected == 4 else { return }
    let input: [String:Any] = ["kind":kind,"x":x,"y":y,"lob":lob,"point":packet.score?.reduce(0,+) ?? 0,"epoch":packet.epoch ?? ""]
    guard let data = try? JSONSerialization.data(withJSONObject:input) else { return }
    Task { try? await ws.send(.string(String(decoding:data,as:UTF8.self))) }
  }
  func close() {
    heartbeat?.cancel(); heartbeat = nil
    socket?.cancel(with:.normalClosure,reason:nil); socket = nil
  }
}

private struct ClubDoublesCourt: View {
  @Environment(\.dismiss) private var dismiss
  @StateObject private var connection = ClubDoublesConnection()
  @State private var role = DoublesRole.baseline
  @State private var lob = false
  @State private var attempt = 0
  let path: String
  let identity: CoachIdentity
  let event: ClubDoublesEvent
  let match: ClubDoublesEvent.Match
  let names: [String]
  private var seat: Int { match.seats.firstIndex(of:identity.userID) ?? 0 }
  private var roster: [AthleteModel] {
    let models = match.seats.enumerated().map { index,id in
      let team = event.teams.first { $0.players.contains(id) }
      let raw = team?.avatars[index%2] ?? nil
      return raw.flatMap(AthleteModel.init(rawValue:)) ?? [.iconPlayer,.bea,.anton,.luca][index]
    }
    return ClubDoublesFrame.order(for:seat).map { models[$0] }
  }
  var body: some View {
    VStack {
      HStack {
        Button("Back") { dismiss() }
        Spacer()
        Picker("Camera",selection:$role) { ForEach(DoublesRole.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
          .pickerStyle(.segmented).frame(maxWidth:200)
      }
      if let result = connection.packet?.event, let game = result.matches.first(where:{$0.id==match.id}) {
        Text(game.winner == game.teams[seat/2] ? "Your team won" : "Your team lost").font(.title)
        Text(game.score.map(String.init).joined(separator:"–"))
      } else if let failure = connection.failure {
        Text(failure)
        Button("Rejoin court") { attempt += 1 }
      } else if let p = connection.packet, let f = p.frame, let drill = DoublesDrill(frame:f,seat:seat,role:role) {
        GeometryReader { geo in
          let camera = DoublesCourtCamera(size:geo.size,role:role)
          DoublesMatchCourt(drill:drill,camera:camera.frame,models:roster,partnerName:names[seat ^ 1])
            .overlay(alignment:.topLeading) { DoublesOverview(players:drill.players).padding(6) }
            .contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onEnded { g in
              let d = g.translation
              if hypot(d.width,d.height) < 12 {
                if let target = camera.ground(g.location) { connection.send(kind:"move",x:target.x,y:target.y,lob:false) }
              } else { connection.send(kind:"swing",x:d.width/max(35,geo.size.width*0.18),y:-d.height/max(45,geo.size.height*0.35),lob:lob) }
            })
        }
        .onChange(of:p.score, initial:true) { _, _ in
          if f.waiting { role = drill.players[0].y > 6 ? .net : .baseline }
        }
        if let score = p.score { Text("Your team \(score[seat/2]) – \(score[1-seat/2])") }
        Text(p.connected != 4 ? "Waiting for players · \(p.connected ?? 0)/4" :
               (f.waiting ? (f.server == seat ? "Your serve · swipe forward" : names[f.server]+" to serve") : "Tap to move · swipe to return"))
        Toggle("Lob",isOn:$lob).fixedSize()
      } else { ProgressView("Connecting to court") }
    }.padding().task(id:attempt) { await connection.run(path:path,identity:identity) }
      .onDisappear { connection.close() }
  }
}
