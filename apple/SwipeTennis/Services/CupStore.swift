import Foundation
import SwiftUI

@MainActor final class CupStore: ObservableObject {
  @Published private(set) var cups: [QuickCup] = []
  @Published var selectedCode: String?
  @Published var pendingInvite: String?
  @Published var error: String?
  @Published private(set) var busy = false
  private var requestID = UUID().uuidString
  private var owner: String?
  var selected: QuickCup? { cups.first { $0.code == selectedCode } }
  func reset(owner: String?) {
    guard self.owner != owner else { return }
    self.owner = owner; cups = []; selectedCode = nil; error = nil
  }
  func update(_ cup: QuickCup) {
    if let old = cups.first(where: { $0.code == cup.code }), old.version > cup.version { return }
    cups.removeAll { $0.code == cup.code }; cups.append(cup)
    cups.sort { $0.createdAt > $1.createdAt }
  }
  func refresh(_ account: CoachAccountStore) async {
    guard let id = account.identity?.userID else { return }
    reset(owner: id)
    do {
      struct Result: Decodable { let cups: [QuickCup] }
      let result: Result = try await account.request("cups", authenticated: true)
      guard account.identity?.userID == id else { return }
      for cup in result.cups { update(cup) }
      error = nil
    } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
  }
  func create(_ account: CoachAccountStore, title: String, name: String, level: CupLevel,
              surface: CourtSurface, size: Int = 4, format: CupFormat = .elimination, adaptive: Bool = true) async {
    var fields: [String: Any] = ["requestID": requestID, "title": title, "name": name,
      "adaptive": adaptive, "avatarBots": true, "size": size, "level": level.rawValue, "surface": surface.rawValue.lowercased(),
      "avatar": AthleteModel.selected.rawValue]
    if size == 4 { fields["format"] = format.rawValue }
    await perform(account, path: "cups", payload: fields)
    if error == nil { requestID = UUID().uuidString }
  }
  func rankedAvatar(_ account: CoachAccountStore, level: CupLevel, surface: CourtSurface) async {
    await perform(account, path: "cups", payload: [
      "requestID": requestID, "rankedAvatar": true, "level": level.rawValue,
      "surface": surface.rawValue.lowercased(), "avatar": AthleteModel.selected.rawValue
    ])
    if error == nil { requestID = UUID().uuidString }
  }
  func openDraw(_ account: CoachAccountStore, code: String, select: Bool = true) async -> QuickCup? {
    guard let owner = account.identity?.userID else { return nil }
    do {
      let cup: QuickCup = try await account.request("cups/\(code)", authenticated: true)
      guard account.identity?.userID == owner, !Task.isCancelled else { return nil }
      update(cup)
      if select { selectedCode = cup.code }
      error = nil
      return cup
    } catch {
      if !Task.isCancelled { self.error = error.localizedDescription }
      return nil
    }
  }
  func join(_ account: CoachAccountStore, text: String, name: String) async {
    guard let code = QuickCup.inviteCode(from: text) else { error = "Enter an eight-character cup code or a SwipeTennis invite link."; return }
    await perform(account, path: "cups/\(code)/join",
                  payload: ["name": name, "avatar": AthleteModel.selected.rawValue, "avatarBots": true])
  }
  func action(_ action: String, cup: QuickCup, account: CoachAccountStore, ready: Bool = true) async {
    await perform(account, path: "cups/\(cup.code)/\(action)", payload: ["ready": ready])
    if action == "leave", error == nil {
      selectedCode = nil
      if cup.status == "lobby" { cups.removeAll { $0.code == cup.code } }
    }
  }
  func find(_ account: CoachAccountStore, weekly: Bool, name: String) async {
    await perform(account,path:"cups/find",payload:["mode":weekly ? "weekly" : "duel","name":name])
  }
  func rematch(_ account: CoachAccountStore, cup: QuickCup, match: CupMatch) async {
    await perform(account,path:"cups/rematch",payload:["code":cup.code,"match":match.id])
  }
  private func perform(_ account: CoachAccountStore, path: String, payload: [String: Any]) async {
    guard !busy, let id = account.identity?.userID else { return }
    busy = true; error = nil
    defer { busy = false }
    do {
      let cup: QuickCup = try await account.request(path, method: "POST",
        body: JSONSerialization.data(withJSONObject: payload), authenticated: true)
      guard account.identity?.userID == id else { return }
      update(cup); selectedCode = cup.code
    } catch { self.error = error.localizedDescription }
  }
}

private struct CupMessage: Decodable {
  let type: String
  var cup: QuickCup?
  var snapshot: PracticeEngine?
  var side: Int?
  var authority: Bool?
  var input: CupInput?
  var ready: Bool?
  var deadline: Double?
  var epoch: Int?
  var restartPoint: Int?
  var point: Int?
  var message: String?
  var text: String?
  var watching: Bool?
  var cheerID: String?
}

@MainActor final class CupMatchSession: ObservableObject {
  @Published var game: PracticeEngine
  @Published private(set) var connection = "Connecting to the court…"
  @Published private(set) var connected = false
  @Published private(set) var ready = false
  @Published private(set) var waitingForNext = false
  @Published private(set) var result: CupMatch? {
    didSet {
      if !watching, result?.reason == "played" { ClubInvitePilot.record(.saved,code:cupCode) }
    }
  }
  @Published private(set) var error: String?
  @Published private(set) var reconnectDeadline: Date?
  @Published private(set) var sentCheerForPoint: Int?
  @Published private(set) var spectatorBoard: String?
  @Published private(set) var cheerID: String?
  @Published var muted = false {
    didSet { scene.setCheer(muted ? nil : spectatorBoard) }
  }
  let clubID: String?
  @Published private(set) var networkNotice: String?
  let scene: TennisScene
  let watching: Bool
  let side: Int
  let isAuthority: Bool
  let cupCode: String
  let matchID: String
  private let identity: CoachIdentity
  private let onCup: (QuickCup) -> Void
  private var socket: URLSessionWebSocketTask?
  private var receiveTask: Task<Void, Never>?
  private var heartbeat: Task<Void, Never>?
  private var reconnectTask: Task<Void, Never>?
  private var generation = UUID()
  private var active = true
  private var retries = 0
  private var guestHasTossControls = false
  private var pointEpoch = 0
  private var notifiedEpoch: Int?
  private var appliedRestart: Int?
  private var lastReceived = ContinuousClock.now
  private var nextRequest: Task<Void, Never>?
  private var netNoticeTask: Task<Void, Never>?
  private enum Outgoing {
    case control(Data, replaceable: Bool), snapshot(PracticeEngine, Int)

    /// Preserve scoring, toss and stroke transitions. Only an unsent position
    /// update for the same flight may be replaced by a newer one.
    func supersedes(_ other: Self) -> Bool {
      if case .control(_, true) = self, case .control(_, true) = other { return true }
      guard case .snapshot(let next, let epoch) = self,
            case .snapshot(let previous, let oldEpoch) = other, epoch == oldEpoch else { return false }
      return next.phase == previous.phase && next.contactSerial == previous.contactSerial
        && next.bounceSerial == previous.bounceSerial && next.matchToss == previous.matchToss
        && next.scoring.points == previous.scoring.points && next.scoring.games == previous.scoring.games
        && next.servePreparation?.tossID == previous.servePreparation?.tossID
    }

    func text() async throws -> String {
      switch self {
      case .control(let data, _): return String(decoding:data,as:UTF8.self)
      case .snapshot(let state, let epoch):
        struct Envelope: Encodable {
          let type = "snapshot"
          let epoch: Int
          let snapshot: PracticeEngine
        }
        return try await Task.detached(priority:.userInitiated) {
          let data = try JSONEncoder().encode(Envelope(epoch:epoch,snapshot:state))
          return String(decoding:data,as:UTF8.self)
        }.value
      }
    }
  }
  private var outbox: [Outgoing] = []
  private var sending = false
  private var lastAimSent = Date.distantPast

  init(cup: QuickCup, match: CupMatch, identity: CoachIdentity, watching: Bool = false, onCup: @escaping (QuickCup) -> Void) {
    self.identity = identity; self.onCup = onCup; self.watching = watching
    clubID = cup.clubID
    cupCode = cup.code; matchID = match.id
    side = match.playerIDs.firstIndex(of: identity.userID) ?? 0
    isAuthority = !watching && match.authorityID == identity.userID
    var engine = cup.engine(for: match)
    if !watching && side == 0 { engine.settings.scoreboardFirstName = identity.profile?.firstName }
    if isAuthority && engine.settings.local { engine.legacyGuestServe = true }
    var roster = AthleteModel.roster(localSide: side, selected: .selected)
    if watching {
      roster = match.playerIDs.enumerated().map { index, id in cup.player(id).flatMap { cup.avatar(for: $0) } ?? (index == 0 ? .woman : .man) }
    } else if let opponent = cup.player(match.playerIDs[1-side]), let model = cup.avatar(for: opponent) {
      roster[1-side] = model
      if opponent.isBot { engine.settings.opponentSpecialty = model.playStyle }
    }
    engine.playerModels = roster
    game = engine
    scene = TennisScene(settings: engine.settings)
    scene.engine = engine; scene.controlledSide = side; scene.perspectiveSide = side
    scene.announcesScores = !watching
    scene.spectating = watching
    scene.isReplica = !isAuthority; scene.suspended = true
    scene.resetRallyPresentation()
    scene.publish = { [weak self] engine in
      guard let self else { return }
      if !watching || game.phase != engine.phase || game.scoring.points != engine.scoring.points ||
          game.settings.playerName != engine.settings.playerName ||
          game.settings.opponentName != engine.settings.opponentName {
        game = engine
      }
    }
    scene.onCupInput = { [weak self] input in self?.input(input) }
    scene.onCupFrame = { [weak self] engine in self?.sendSnapshot(engine) }
  }
  func connect() {
    guard active, result == nil else { return }
    stopConnection()
    let current = generation
    guard let base = CupAPI.url,
      var url = URLComponents(url: base, resolvingAgainstBaseURL: true) else {
      error = "The cup service is not configured."; return
    }
    url.scheme = CupAPI.localTestURL != nil ? "ws" : "wss"
    url.path += "cups/\(cupCode)/matches/\(matchID)/" + (watching ? "watch" : "socket")
    guard let socketURL = url.url else { return }
    var request = URLRequest(url: socketURL)
    request.setValue("Bearer \(identity.token)", forHTTPHeaderField: "Authorization")
    request.setValue("1", forHTTPHeaderField: "X-Cup-Net")
    lastReceived = .now
    let task = URLSession.shared.webSocketTask(with: request)
    task.maximumMessageSize = 128000
    socket = task; connection = retries == 0 ? "Connecting to the court…" : "Reconnecting…"
    task.resume()
    receiveTask = Task { [weak self] in
      do {
        while !Task.isCancelled {
          let received = try await task.receive()
          guard let self, generation == current else { return }
          let message = try await Task.detached(priority:.userInitiated) { () -> CupMessage? in
            let data: Data
            switch received {
            case .data(let value): data = value
            case .string(let value): data = Data(value.utf8)
            @unknown default: return nil
            }
            return try JSONDecoder().decode(CupMessage.self, from:data)
          }.value
          guard generation == current else { return }
          lastReceived = .now
          if let message { handle(message) }
        }
      } catch {
        guard let self, generation == current, !Task.isCancelled else { return }
        lostConnection()
      }
    }
    heartbeat = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(10)) } catch { return }
        guard let self, generation == current else { return }
        guard lastReceived.duration(to: .now) < .seconds(24) else { lostConnection(); return }
        send(["type": "ping"])
      }
    }
  }
  private func handle(_ message: CupMessage) {
    if let cup = message.cup {
      onCup(cup)
      if let match = cup.matches.first(where: { $0.id == matchID }), match.playerIDs.count == 2 {
        scene.engine.settings.playerName = cup.player(match.playerIDs[0])?.name ?? "Player"
        scene.engine.settings.opponentName = cup.player(match.playerIDs[1])?.name ?? "Opponent"
        game = scene.engine
      }
      if let finished = cup.matches.first(where: { $0.id == matchID && $0.complete }) {
        result = finished; ready = false
        if !watching { scene.suspended = true }
        connection = "Match complete"
      } else if cup.isClosed {
        ready = false; scene.suspended = true; error = cup.closureMessage + " Return to the draw."
      }
    }
    switch message.type {
    case "welcome":
      guard message.side == side, message.authority == isAuthority else { error = "The court assignment changed. Return to the draw."; stopConnection(); return }
      connected = true; retries = 0; error = nil
      pointEpoch = message.epoch ?? 0
      appliedRestart = nil
      scene.resetCupPlayback()
      if var snapshot = message.snapshot {
        if isAuthority {
          if snapshot.settings.rallyRatings == nil {
            snapshot.settings.rallyRatings = scene.engine.settings.rallyRatings
          }
          if side == 0 { snapshot.settings.scoreboardFirstName = identity.profile?.firstName }
          snapshot.restoreCourtFootwork()
          scene.engine = snapshot
          scene.restorePresentation()
          game = snapshot
        } else { scene.receiveCupSnapshot(snapshot) }
      }
    case "presence":
      let wasReady = ready
      if let epoch = message.epoch, epoch != pointEpoch {
        pointEpoch = epoch
        outbox.removeAll()
        scene.resetCupPlayback()
      }
      ready = message.ready == true && result == nil
      reconnectDeadline = message.deadline.map { Date(timeIntervalSince1970: $0 / 1000) }
      scene.suspended = !ready
      if wasReady != ready { scene.resetClock() }
      if ready && !watching { ClubInvitePilot.record(.ready,code:cupCode) }
      connection = ready ? (watching ? "Live match" : "Connected")
        : (watching ? "Waiting for players…" : "Waiting for your opponent…")
      if ready, message.restartPoint != nil, notifiedEpoch != pointEpoch {
        notifiedEpoch = pointEpoch
        networkNotice = "Restarting point due to Net"
        if !watching, Immersion.shared.scoreVoiceEnabled { Immersion.shared.announce(.networkRestart) }
        netNoticeTask?.cancel()
        netNoticeTask = Task { [weak self] in
          do { try await Task.sleep(for: .seconds(4)) } catch { return }
          self?.networkNotice = nil
        }
      }
      if ready && isAuthority, var checkpoint = message.snapshot, message.restartPoint != nil,
         appliedRestart != pointEpoch {
        appliedRestart = pointEpoch
        waitingForNext = false
        checkpoint.restartNetworkPoint()
        scene.engine = checkpoint
        scene.resetForNetworkPoint()
        game = checkpoint
      }
      if ready && !watching { announceTossControls(); sendSnapshot(scene.engine); finishOpeningTossWhenReady() }
    case "snapshot":
      if !isAuthority, (message.epoch ?? pointEpoch) == pointEpoch, let snapshot = message.snapshot {
        if snapshot.openingToss != nil || (snapshot.phase != .point && snapshot.phase != .ready) {
          nextRequest?.cancel()
          waitingForNext = false
        }
        if watching { scene.queueSpectatorFrame(snapshot) }
        else {
          if snapshot.phase == .point { ClubInvitePilot.record(.firstPoint,code:cupCode) }
          scene.receiveCupSnapshot(snapshot)
        }
      }
    case "spectator-board":
      if message.text != spectatorBoard || message.watching != true { cheerID = nil }
      setSpectatorBoard(message.watching == true ? message.text ?? "Spectators are watching" : nil)
    case "cheer":
      cheerID = message.cheerID
      if let text = message.text { setSpectatorBoard(text) }
    case "cheer-sent":
      sentCheerForPoint = message.point
    case "input":
      if isAuthority, ready, let input = message.input, let side = message.side, side != self.side {
        if input.kind == CupInput.tossCapability {
          guestHasTossControls = true
          if input.gestureFirstServe == true {
            scene.engine.legacyGuestServe = false
            game = scene.engine
            sendSnapshot(scene.engine)
          }
          if scene.engine.phase == .ready, let avatar = input.tourAvatar ?? input.avatar, avatar != scene.engine.athleteModel(side) {
            var roster = [scene.engine.athleteModel(0),scene.engine.athleteModel(1)]
            roster[side] = avatar
            scene.engine.playerModels = roster
            game = scene.engine
            sendSnapshot(scene.engine)
          }
        }
        else { applyInput(input, from: side) }
      }
    case "advance":
      nextRequest?.cancel()
      waitingForNext = !isAuthority
      if isAuthority, ready, message.point == scene.engine.scoring.points.reduce(0, +), [.ready, .point].contains(scene.engine.phase) {
        if scene.engine.phase == .ready {
          scene.engine.beginCoinToss(guestDefers:scene.engine.settings.local && !guestHasTossControls)
          if scene.engine.openingToss?.server != nil {
            finishOpeningTossWhenReady()
            return
          }
        }
        scene.engine.start(); scene.resetRallyPresentation(); scene.resetClock()
        game = scene.engine; sendSnapshot(scene.engine)
      }
    case "error": error = message.message
    default: break
    }
  }
  private func setSpectatorBoard(_ text: String?) {
    guard spectatorBoard != text else { return }
    spectatorBoard = text
    scene.setCheer(muted ? nil : text)
  }
  var canCheer: Bool {
    let point = game.scoring.points.reduce(0, +)
    return watching && connected && point > 0 && sentCheerForPoint != point && [.point, .finished].contains(game.phase)
  }
  func sendCheer(_ text: String) {
    guard canCheer else { return }
    error = nil
    send(["type": "cheer", "point": game.scoring.points.reduce(0, +), "text": text])
  }
  func input(_ input: CupInput) {
    guard !watching, ready, result == nil else { return }
    if !isAuthority, input.kind == "serveAim", input.finished == false {
      guard Date().timeIntervalSince(lastAimSent) >= 1 / 30 else { return }
      lastAimSent = Date()
    }
    if isAuthority { applyInput(input, from: side) }
    else if let value = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) {
      send(["type": "input", "input": value], replaceable: input.kind == "serveAim" && input.finished == false)
    }
  }
  private var openingTossTask: Task<Void,Never>?

  private func applyInput(_ input: CupInput, from side: Int) {
    let previous = scene.engine.openingToss
    input.apply(to: &scene.engine, side: side)
    if previous != scene.engine.openingToss {
      sendSnapshot(scene.engine)
      finishOpeningTossWhenReady()
    }
    game = scene.engine
  }
  private func finishOpeningTossWhenReady() {
    guard isAuthority, ready, scene.engine.openingToss?.server != nil else { return }
    if scene.engine.openingToss?.skipped == true {
      openingTossTask?.cancel()
      openingTossTask = nil
      startAfterToss()
      return
    }
    guard openingTossTask == nil else { return }
    openingTossTask = Task { [weak self] in
      do { try await Task.sleep(for:MatchCoinToss.welcomeDuration) } catch { return }
      guard let self else { return }
      openingTossTask = nil
      startAfterToss()
    }
  }

  private func startAfterToss() {
    guard ready, result == nil, scene.engine.openingToss?.server != nil else { return }
    scene.engine.start()
    scene.resetRallyPresentation()
    scene.resetClock()
    waitingForNext = false
    game = scene.engine
    sendSnapshot(scene.engine)
  }

  private func announceTossControls() {
    if !isAuthority {
      send(["type":"input", "input":["kind":CupInput.tossCapability,"avatar":AthleteModel.selected.template.rawValue,"tourAvatar":AthleteModel.selected.rawValue,"gestureFirstServe":true]])
    }
  }
  func next() {
    guard !watching, ready, result == nil, !waitingForNext else { return }
    waitingForNext = true
    // The room relays inputs in socket order. Older guests only send "next".
    announceTossControls()
    let point = scene.engine.scoring.points.reduce(0, +)
    send(["type": "next", "point": point])
    nextRequest?.cancel()
    nextRequest = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard let self, ready, waitingForNext, result == nil,
              scene.engine.scoring.points.reduce(0, +) == point,
              [.ready, .point].contains(scene.engine.phase) else { return }
        send(["type": "next", "point": point])
      }
    }
  }
  func forfeit() { send(["type": "forfeit"]) }
  private func sendSnapshot(_ engine: PracticeEngine) {
    guard isAuthority, ready, connected, result == nil else { return }
    if engine.phase == .point { ClubInvitePilot.record(.firstPoint,code:cupCode) }
    var state = engine
    state.history = []; state.coach = engine.coach.cupSnapshot
    enqueue(.snapshot(state, pointEpoch))
  }
  private func send(_ value: [String: Any], replaceable: Bool = false) {
    var envelope = value
    envelope["epoch"] = pointEpoch
    guard let data = try? JSONSerialization.data(withJSONObject: envelope) else { return }
    enqueue(.control(data, replaceable: replaceable))
  }
  private func enqueue(_ message: Outgoing) {
    guard let socket else { return }
    if let last = outbox.last, message.supersedes(last) {
      outbox[outbox.count-1] = message
      return
    }
    // Preserve ordering, including point changes, while bounding slow-connection queues.
    if outbox.count > 100 { lostConnection(); return }
    outbox.append(message)
    guard !sending else { return }
    sending = true
    let current = generation
    Task { [weak self] in
      guard let self else { return }
      do {
        while !outbox.isEmpty && generation == current {
          let next = outbox.removeFirst()
          let text = try await next.text()
          guard generation == current else { return }
          try await socket.send(.string(text))
        }
        if generation == current { sending = false }
      } catch { if generation == current { sending = false; lostConnection() } }
    }
  }
  private func lostConnection() {
    stopConnection()
    guard active, result == nil else { return }
    if retries == 0 { PilotLog.shared.record("disconnect") }
    connection = "Connection lost. Reconnecting…"
    retries += 1
    if retries > 7 { error = "Could not reconnect. Return to the draw to check the result."; return }
    let delay = min(8, retries)
    reconnectTask = Task { [weak self] in
      guard let self else { return }
      if await checkResult() { return }
      do { try await Task.sleep(for: .seconds(delay)) } catch { return }
      connect()
    }
  }
  private func checkResult() async -> Bool {
    guard let base = CupAPI.url, let url = URL(string: "cups/\(cupCode)", relativeTo: base) else { return false }
    var request = URLRequest(url: url); request.timeoutInterval = 5
    request.setValue("Bearer \(identity.token)", forHTTPHeaderField: "Authorization")
    do {
      let (data, response) = try await URLSession.shared.data(for: request)
      if (response as? HTTPURLResponse)?.statusCode == 401 {
        error = "Your sign-in expired. Return to the draw and sign in again."; return true
      }
      let cup = try JSONDecoder().decode(QuickCup.self, from: data)
      onCup(cup)
      if let finished = cup.matches.first(where: { $0.id == matchID && $0.complete }) {
        result = finished; connection = "Match complete"; return true
      }
      if cup.isClosed { error = cup.closureMessage + " Return to the draw."; return true }
    } catch { }
    return false
  }
  private func stopConnection() {
    generation = UUID(); receiveTask?.cancel(); heartbeat?.cancel()
    openingTossTask?.cancel(); openingTossTask = nil
    nextRequest?.cancel(); nextRequest = nil
    socket?.cancel(with: .goingAway, reason: nil); socket = nil
    outbox = []; sending = false; connected = false; ready = false
    waitingForNext = false; scene.suspended = true; scene.resetClock()
  }
  func suspend() { active = false; reconnectTask?.cancel(); stopConnection() }
  func resume() {
    guard !active else { return }
    active = true; retries = 0; connect()
  }
  func close() {
    suspend()
    netNoticeTask?.cancel()
    scene.discardReplay()
    scene.onCupFrame = nil
    scene.onCupInput = nil
  }
}
